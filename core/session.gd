## One run at the game: the board and the dragon on it, from the first tick until the
## run ends. Rules that involve more than the dragon (food, score, what the dragon can
## run into) belong here, so Dragon stays about movement and app/ only draws.
class_name Session
extends RefCounted

signal ingredient_picked(kind: String)
signal order_delivered

enum Delivery { NONE, NEED_MORE, TOO_MANY, COMPLETE, TIMED_OUT, WRONG_RECIPE, DISCARDED }

const INGREDIENT := "Cucumber"
const SALMON := "Salmon"
const RICE := "Rice"
const NORI := "Nori"
const INGREDIENT_TYPES := [INGREDIENT, SALMON, RICE, NORI]
const STOCK_PER_TYPE := 2
const DELIVERY_BONUS := 5
const ORDER_TICKS := 100
const NO_CUSTOMER_CELL := Vector2i(-1, -1)

var board: Board
var dragon: Dragon
var score := 0
var ended := false
var collision_cell := Vector2i(-1, -1)
var ingredients: Dictionary[Vector2i, String] = {}
var customer_cell := NO_CUSTOMER_CELL
var waiting_customer_cell := NO_CUSTOMER_CELL
var customer_order: Dictionary[String, int] = {}
var cargo: Dictionary[String, int] = {}
var delivery_result := Delivery.NONE
var customer_ticks_left := 0
var _pending_empty_segments := 0
var _rng := RandomNumberGenerator.new()


func _init(grid_size: Vector2i, seed_value := 121, layout: Board = null) -> void:
	board = layout if layout != null else Board.bordered(grid_size)
	dragon = Dragon.new(board.size, 4, board.start)
	_rng.seed = seed_value
	var first_step := dragon.next_head()
	_stock_ingredients(first_step)
	_spawn_customer()
	_stock_ingredients(first_step)


func tick() -> void:
	if ended:
		return
	var next_head := dragon.next_head()
	var picked: String = ingredients.get(next_head, "")
	var picking_up := not picked.is_empty()
	var grows := picking_up or _pending_empty_segments > 0
	if _would_collide(next_head, grows):
		collision_cell = next_head
		ended = true
		return

	var old_tail: Vector2i = dragon.body.back()
	dragon.tick()
	if grows:
		dragon.body.append(old_tail)
	if not picking_up and _pending_empty_segments > 0:
		_pending_empty_segments -= 1
	if picking_up:
		score += 1
		cargo[picked] = cargo.get(picked, 0) + 1
		ingredients.erase(next_head)
		delivery_result = Delivery.NONE
		ingredient_picked.emit(picked)
	if next_head == customer_cell:
		_try_delivery()
		if delivery_result in [Delivery.COMPLETE, Delivery.WRONG_RECIPE]:
			_stock_ingredients()
			return
	_update_customer()
	_stock_ingredients()


func _update_customer() -> void:
	if customer_ticks_left > 0:
		customer_ticks_left -= 1
		if customer_ticks_left == 0:
			_pending_empty_segments += 1
			delivery_result = Delivery.TIMED_OUT
			_spawn_customer(customer_cell)
	elif customer_order.is_empty():
		_spawn_customer()

	if not customer_order.is_empty() and waiting_customer_cell == NO_CUSTOMER_CELL:
		waiting_customer_cell = _pick_customer_cell()


func _would_collide(next_head: Vector2i, grows: bool) -> bool:
	var occupied_count := dragon.body.size() - (0 if grows else 1)
	var body_index := dragon.body.find(next_head)
	var hits_body := body_index >= 0 and body_index < occupied_count
	return board.is_solid(next_head) or hits_body


func discard_cargo() -> void:
	if ended or cargo.is_empty():
		return
	cargo.clear()
	delivery_result = Delivery.DISCARDED
	_stock_ingredients()


func order_ready() -> bool:
	return not customer_order.is_empty() and cargo == customer_order


func _try_delivery() -> void:
	var required := _ingredient_count(customer_order)
	var collected := _ingredient_count(cargo)
	if collected < required:
		delivery_result = Delivery.NEED_MORE
		return
	var has_every_required_type := customer_order.keys().all(
		func(kind): return cargo.get(kind, 0) >= customer_order[kind]
	)
	var only_ordered_types := cargo.keys().all(func(kind): return customer_order.has(kind))
	if collected > required and has_every_required_type and only_ordered_types:
		delivery_result = Delivery.TOO_MANY
		return

	if not order_ready():
		cargo.clear()
		_pending_empty_segments += 1
		delivery_result = Delivery.WRONG_RECIPE
		_spawn_customer(customer_cell)
		return

	cargo.clear()
	dragon.body.resize(dragon.body.size() - required)
	score += DELIVERY_BONUS
	delivery_result = Delivery.COMPLETE
	_spawn_customer()
	order_delivered.emit()


func _ingredient_count(items: Dictionary[String, int]) -> int:
	var total := 0
	for count in items.values():
		total += count
	return total


func _stock_ingredients(reserved_cell := Vector2i(-1, -1)) -> void:
	if ingredients.size() == INGREDIENT_TYPES.size() * STOCK_PER_TYPE:
		return
	var needed: Array[String] = []
	for kind: String in customer_order:
		if cargo.get(kind, 0) < customer_order[kind]:
			needed.append(kind)
	var stocked := ingredients.values()
	var open_cells: Array[Vector2i] = []
	for y in board.size.y:
		for x in board.size.x:
			var cell := Vector2i(x, y)
			if cell == reserved_cell or cell == customer_cell or cell == waiting_customer_cell:
				continue
			if ingredients.has(cell) or cell in dragon.body:
				continue
			if not board.is_solid(cell):
				open_cells.append(cell)
	if not needed.is_empty() and not needed.any(func(kind): return kind in stocked):
		if open_cells.is_empty() and not ingredients.is_empty():
			var available_cell: Vector2i = ingredients.keys()[0]
			open_cells.append(available_cell)
			ingredients.erase(available_cell)
		_stock_ingredient(needed[0], open_cells)
	for kind: String in INGREDIENT_TYPES:
		var missing := STOCK_PER_TYPE - ingredients.values().count(kind)
		for _slot in mini(missing, open_cells.size()):
			_stock_ingredient(kind, open_cells)


func _stock_ingredient(kind: String, open_cells: Array[Vector2i]) -> void:
	if not open_cells.is_empty():
		var index := _rng.randi_range(0, open_cells.size() - 1)
		ingredients[open_cells[index]] = kind
		open_cells.remove_at(index)


func _spawn_customer(previous_cell := NO_CUSTOMER_CELL) -> void:
	customer_cell = NO_CUSTOMER_CELL
	customer_order.clear()
	customer_ticks_left = 0
	if waiting_customer_cell != NO_CUSTOMER_CELL and waiting_customer_cell not in dragon.body:
		customer_cell = waiting_customer_cell
	else:
		customer_cell = _pick_customer_cell(previous_cell)
	waiting_customer_cell = NO_CUSTOMER_CELL
	if customer_cell == NO_CUSTOMER_CELL:
		return
	for _index in _rng.randi_range(1, 3):
		var kind: String = INGREDIENT_TYPES[_rng.randi_range(0, INGREDIENT_TYPES.size() - 1)]
		customer_order[kind] = customer_order.get(kind, 0) + 1
	customer_ticks_left = ORDER_TICKS
	waiting_customer_cell = _pick_customer_cell(previous_cell)


func _pick_customer_cell(excluded_cell := NO_CUSTOMER_CELL) -> Vector2i:
	var candidates: Array[Vector2i] = []
	var neighbors := [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
	for y in board.size.y:
		for x in board.size.x:
			var cell := Vector2i(x, y)
			if cell == excluded_cell or cell == customer_cell:
				continue
			if ingredients.has(cell) or cell in dragon.body:
				continue
			if board.kind_at(cell) != "floor":
				continue
			for direction: Vector2i in neighbors:
				if board.kind_at(cell + direction) == "wall":
					candidates.append(cell)
					break
	if candidates.is_empty():
		return NO_CUSTOMER_CELL
	return candidates[_rng.randi_range(0, candidates.size() - 1)]
