extends "res://tests/test_case.gd"


func test_opening_move_does_not_pick_up_ingredients_on_any_restaurant_map() -> void:
	for path in Board.level_paths():
		var layout := Board.load_level(path)
		var session := Session.new(layout.size, 121, layout)
		assert_eq(
			session.ingredients.size(), Session.INGREDIENT_TYPES.size() * Session.STOCK_PER_TYPE
		)
		assert_true(not session.ingredients.has(session.dragon.next_head()))
		session.tick()
		assert_eq(session.score, 0)
		assert_true(session.cargo.is_empty())
		assert_eq(session.dragon.body.size(), 4)


func test_discard_clears_cargo_without_changing_the_order_or_belt() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {session.dragon.next_head(): Session.INGREDIENT}
	session.tick()
	var order := session.customer_order.duplicate()
	var customer := session.customer_cell
	var belt := session.dragon.body.duplicate()
	var ticks_left := session.customer_ticks_left
	session.discard_cargo()
	assert_true(session.cargo.is_empty())
	assert_eq(session.delivery_result, Session.Delivery.DISCARDED)
	assert_eq(session.score, 1)
	assert_eq(session.dragon.body, belt)
	assert_eq(session.customer_order, order)
	assert_eq(session.customer_cell, customer)
	assert_eq(session.customer_ticks_left, ticks_left)


func test_a_tick_moves_the_dragon_head() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.tick()
	assert_eq(session.dragon.body[0], Vector2i(6, 5))


func test_first_direction_moves_the_chef_on_the_first_tick() -> void:
	var session := Session.new(Vector2i(10, 10))
	var start := session.dragon.body[0]
	assert_eq(start, Vector2i(5, 5))

	session.dragon.turn(Vector2i.UP)
	session.tick()

	assert_eq(session.dragon.body[0], start + Vector2i.UP)


func test_the_dragon_starts_on_open_floor_inside_a_wall() -> void:
	var session := Session.new(Vector2i(10, 10))
	assert_true(session.board.is_solid(Vector2i(0, 0)))
	assert_true(not session.board.is_solid(session.dragon.body[0]))


func test_pickup_grows_the_belt_and_scores() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {Vector2i(6, 5): Session.INGREDIENT}
	var old_tail: Vector2i = session.dragon.body.back()
	assert_eq(session.dragon.body.size(), 4)
	assert_eq(session.score, 0)

	session.tick()

	assert_eq(session.dragon.body.size(), 5)
	assert_eq(session.score, 1)
	assert_eq(session.dragon.body.back(), old_tail)
	assert_eq(session.ingredients.values().count(Session.INGREDIENT), Session.STOCK_PER_TYPE)
	for cell: Vector2i in session.ingredients:
		assert_true(not session.board.is_solid(cell))
		assert_true(cell not in session.dragon.body and cell != session.customer_cell)


func test_same_seed_repeats_ingredient_placement() -> void:
	var first := Session.new(Vector2i(10, 10), 121)
	var second := Session.new(Vector2i(10, 10), 121)
	assert_eq(first.ingredients, second.ingredients)
	assert_eq(first.ingredients.values().count(Session.SALMON), Session.STOCK_PER_TYPE)
	first.ingredients = {Vector2i(6, 5): Session.INGREDIENT}
	second.ingredients = first.ingredients.duplicate()
	first.tick()
	second.tick()
	assert_eq(first.ingredients, second.ingredients)


func test_wall_collision_ends_the_run_before_moving() -> void:
	var session := Session.new(Vector2i(6, 6))
	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	session.tick()
	assert_eq(session.dragon.body[0], Vector2i(4, 3))
	session.tick()
	assert_true(session.ended)
	assert_eq(session.collision_cell, Vector2i(5, 3))
	session.dragon.turn(Vector2i.UP)
	session.tick()
	assert_eq(session.dragon.body[0], Vector2i(4, 3))
	assert_eq(session.score, 0)


func test_body_collision_ends_the_run() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	session.dragon.body = [
		Vector2i(5, 5),
		Vector2i(4, 5),
		Vector2i(4, 6),
		Vector2i(5, 6),
		Vector2i(6, 6),
	]
	session.dragon.turn(Vector2i.DOWN)
	session.tick()
	assert_true(session.ended)
	assert_eq(session.collision_cell, Vector2i(5, 6))
	assert_eq(session.dragon.body[0], Vector2i(5, 5))


func test_head_can_enter_the_tail_cell_as_it_moves_away() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	session.dragon.body = [Vector2i(5, 5), Vector2i(4, 5), Vector2i(4, 6), Vector2i(5, 6)]
	session.dragon.turn(Vector2i.DOWN)
	session.tick()
	assert_true(not session.ended)
	assert_eq(session.dragon.body[0], Vector2i(5, 6))


func test_customer_and_order_are_reproducible_on_open_floor_beside_a_wall() -> void:
	var first := Session.new(Vector2i(10, 10), 121)
	var second := Session.new(Vector2i(10, 10), 121)
	var cell := first.customer_cell
	assert_eq(cell, second.customer_cell)
	assert_eq(first.customer_order, second.customer_order)
	assert_true(not first.customer_order.is_empty())
	assert_eq(first.board.kind_at(cell), "floor")
	assert_true(cell not in first.dragon.body and not first.ingredients.has(cell))
	assert_true(cell.x in [1, 8] or cell.y in [1, 8])


func test_ingredient_respawn_reserves_the_customer_cell() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.board.tiles.clear()
	session.ingredients.clear()
	session.board.tiles[session.customer_cell] = "floor"
	session.ingredients = {session.dragon.next_head(): Session.INGREDIENT}
	session.board.tiles[session.dragon.next_head()] = "floor"
	session.tick()
	assert_eq(session.score, 1)
	assert_true(session.ingredients.is_empty())


func test_wrong_recipe_empties_cargo_and_adds_an_empty_segment() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {session.dragon.next_head(): Session.SALMON}
	session.tick()
	assert_eq(session.cargo[Session.SALMON], 1)
	assert_eq(session.dragon.body.size(), 5)

	session.ingredients = {Vector2i(1, 2): Session.SALMON}
	session.customer_cell = session.dragon.next_head()
	session.customer_order = {Session.INGREDIENT: 1}
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.WRONG_RECIPE)
	assert_true(session.cargo.is_empty())
	assert_eq(session.dragon.body.size(), 5)
	session.ingredients = {Vector2i(1, 2): Session.SALMON}
	session.tick()
	assert_eq(session.dragon.body.size(), 6)
	assert_eq(session.score, 1)


func test_overfilled_cargo_with_the_wrong_type_is_rejected() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {session.dragon.next_head(): Session.SALMON}
	session.tick()
	session.ingredients = {session.dragon.next_head(): Session.INGREDIENT}
	session.tick()
	session.ingredients = {Vector2i(1, 1): Session.SALMON}
	session.customer_cell = session.dragon.next_head()
	session.customer_order = {Session.INGREDIENT: 1}
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.WRONG_RECIPE)
	assert_true(session.cargo.is_empty())
	assert_eq(session.dragon.body.size(), 6)


func test_last_ingredient_cell_is_reserved_for_an_unmet_order() -> void:
	var session := Session.new(Vector2i(10, 10))
	var salmon_cell := Vector2i(3, 3)
	session.ingredients = {salmon_cell: Session.SALMON}
	session.customer_order = {Session.INGREDIENT: 1}
	session.board.tiles.clear()
	session.board.tiles[session.dragon.next_head()] = "floor"
	session.board.tiles[salmon_cell] = "floor"
	session.tick()
	assert_eq(session.ingredients, {salmon_cell: Session.INGREDIENT})


func test_entering_customer_cell_without_enough_cargo_preserves_the_order() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	var customer := session.dragon.next_head()
	session.customer_cell = customer
	session.customer_order.clear()
	session.customer_order[Session.INGREDIENT] = 2
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.NEED_MORE)
	assert_eq(session.customer_cell, customer)
	assert_eq(session.customer_order[Session.INGREDIENT], 2)
	assert_eq(session.dragon.body.size(), 4)
	assert_eq(session.score, 0)


func test_exact_delivery_consumes_cargo_awards_points_and_shrinks_belt() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {session.dragon.next_head(): Session.INGREDIENT}
	session.tick()
	assert_eq(session.cargo[Session.INGREDIENT], 1)
	assert_eq(session.dragon.body.size(), 5)

	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	var customer := session.dragon.next_head()
	session.customer_cell = customer
	session.customer_order.clear()
	session.customer_order[Session.INGREDIENT] = 1
	session.customer_ticks_left = 1
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.COMPLETE)
	assert_true(session.cargo.is_empty())
	assert_eq(session.dragon.body.size(), 4)
	assert_eq(session.score, 1 + Session.DELIVERY_BONUS)
	assert_true(session.customer_cell != customer)
	assert_true(not session.customer_order.is_empty())
	assert_eq(session.customer_ticks_left, Session.ORDER_TICKS)


func test_timeout_replaces_customer_and_adds_one_empty_segment() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.ingredients = {session.dragon.next_head(): Session.INGREDIENT}
	session.tick()
	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	var old_customer := session.customer_cell
	session.customer_ticks_left = 1
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.TIMED_OUT)
	assert_true(session.customer_cell != old_customer)
	assert_eq(session.customer_ticks_left, Session.ORDER_TICKS)
	session.ingredients = {Vector2i(1, 1): Session.INGREDIENT}
	var tail: Vector2i = session.dragon.body.back()
	session.tick()
	assert_eq(session.dragon.body.size(), 6)
	assert_eq(session.dragon.body.back(), tail)
	assert_eq(session.cargo[Session.INGREDIENT], 1)
	assert_eq(session.score, 1)


func test_multiple_ingredient_delivery_shrinks_belt() -> void:
	var session := Session.new(Vector2i(12, 12))
	session.customer_cell = Vector2i(1, 1)
	session.customer_ticks_left = Session.ORDER_TICKS
	for kind: String in [Session.INGREDIENT, Session.SALMON, Session.RICE]:
		session.ingredients = {session.dragon.next_head(): kind}
		session.tick()
	assert_eq(session.dragon.body.size(), 7)
	assert_eq(session.score, 3)
	session.ingredients.clear()
	session.customer_cell = session.dragon.next_head()
	session.customer_order = {
		Session.INGREDIENT: 1,
		Session.SALMON: 1,
		Session.RICE: 1,
	}
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.COMPLETE)
	assert_true(session.cargo.is_empty())
	assert_eq(session.dragon.body.size(), 4)
	assert_eq(session.score, 3 + Session.DELIVERY_BONUS)


func test_too_many_correct_ingredients_preserves_cargo() -> void:
	var session := Session.new(Vector2i(10, 10))
	session.customer_cell = Vector2i(1, 1)
	session.customer_order = {Session.SALMON: 1}
	session.customer_ticks_left = Session.ORDER_TICKS
	for _index in range(2):
		session.ingredients = {session.dragon.next_head(): Session.SALMON}
		session.tick()
	session.ingredients.clear()
	session.customer_cell = session.dragon.next_head()
	var customer := session.customer_cell
	session.tick()
	assert_eq(session.delivery_result, Session.Delivery.TOO_MANY)
	assert_eq(session.cargo[Session.SALMON], 2)
	assert_eq(session.customer_order[Session.SALMON], 1)
	assert_eq(session.customer_cell, customer)
	assert_eq(session.dragon.body.size(), 6)
	assert_eq(session.score, 2)
