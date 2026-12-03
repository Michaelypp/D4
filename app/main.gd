## Engine adapter: keeps the clock, passes keys to the Session, and draws what it holds.
## It never decides rules: those live in core/session.gd.
extends Node3D

const TICK_SECONDS := 0.2
const MOVE_SECONDS := 0.17
const HUD_TITLE_HEIGHT := 94.0
const HUD_TOP_SPACE := HUD_TITLE_HEIGHT + 52.0
const ROBOT_HINT_HEIGHT := 2.3
const HUD_MARGIN := 12.0
const HUD_PANEL_HEIGHT := 132.0
const HUD_PANEL_WIDTH := 560.0
const CAMERA_OFFSET := Vector3(0, 20, 10)
const ROUND_SEED := 121
const SCORES_PATH := "user://restaurant_scores.cfg"
const MUSIC_DIR := "res://assets/"
const MONEY_SOUND := "res://assets/delivery-cash.wav"
const MUSIC_TITLE := "Dave the Diver Soundtrack"
const MUSIC_TAIL := "데이브 더 다이버 사운드트랙.mp3"
const MUSIC_SUFFIX := MUSIC_TITLE + " - " + MUSIC_TAIL
const RESTAURANT_TRACKS := {
	"01 Sushi Bar": MUSIC_DIR + "6. Serve, Sushi, Serve! - " + MUSIC_TITLE + " " + MUSIC_TAIL,
	"02 Counter Loop": MUSIC_DIR + "5. Restaurant Prep - " + MUSIC_SUFFIX,
	"03 Dining Room": MUSIC_DIR + "10. Welcome to My Bistro - " + MUSIC_SUFFIX,
}
const RESTAURANT_COLORS := {
	"01 Sushi Bar": Color("b87a49"),
	"02 Counter Loop": Color("4e938c"),
	"03 Dining Room": Color("97709b"),
}
const PICKUP_VOICES := {
	Session.INGREDIENT: "res://assets/pickup-cucumber.wav",
	Session.SALMON: "res://assets/pickup-salmon.wav",
	Session.RICE: "res://assets/pickup-rice.wav",
	Session.NORI: "res://assets/pickup-nori.wav",
}
const DIRECTIONS := {
	"ui_up": Vector2i.UP,
	"ui_down": Vector2i.DOWN,
	"ui_left": Vector2i.LEFT,
	"ui_right": Vector2i.RIGHT,
}

var layout: Board
var session: Session
var stage: Stage
var levels: Array[Board] = []
var level_names := PackedStringArray()
var level_index := 0
var meshes := {}  # kit piece name -> Mesh, shared by everything that shows it (Flyweight)
var segments: Array[MeshInstance3D] = []
var camera := Camera3D.new()
var music := AudioStreamPlayer.new()
var pickup_voice := AudioStreamPlayer.new()
var delivery_sound := AudioStreamPlayer.new()
var ingredient_markers: Dictionary[String, Array] = {}
var collision_marker := Label3D.new()
var customer_marker := Node3D.new()
var customer_avatar := Node3D.new()
var customer_hint := Label3D.new()
var waiting_customer_marker: Node3D
var customer_material := StandardMaterial3D.new()
var score_popup := Label3D.new()
var hud_panel := PanelContainer.new()
var score_label := Label.new()
var game_title := Label.new()
var menu_title := Label.new()
var title_font := FontVariation.new()
var order_label := Label.new()
var order_timer := ProgressBar.new()
var order_timer_fill := StyleBoxFlat.new()
var status_label := Label3D.new()
var map_legend := GridContainer.new()
var level_label := Label.new()
var start_panel := PanelContainer.new()
var start_map_label := Label.new()
var game_over_panel := PanelContainer.new()
var final_score_label := Label.new()
var _movement: Tween
var _score_animation: Tween
var _clock := 0.0
var _started := false
var _paused := false
var _customer_bob := 0.0
var _title_phase := 0.0
var _best_scores: Dictionary = {}


func _ready() -> void:
	_load_best_scores()
	meshes = Stage.load_kit()
	for path in Board.level_paths():
		var board := Board.load_level(path)
		if board == null:
			push_warning("Invalid restaurant layout: %s" % path)
			continue
		levels.append(board)
		level_names.append(path.get_file().get_basename())
	if levels.is_empty():
		levels.append(Board.bordered(Vector2i(20, 20)))
		level_names.append("Practice Floor")
	add_child(camera)
	music.volume_db = -13.0
	add_child(music)
	pickup_voice.volume_db = -3.0
	add_child(pickup_voice)
	delivery_sound.volume_db = -6.0
	delivery_sound.stream = load(MONEY_SOUND) as AudioStream
	add_child(delivery_sound)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	get_viewport().size_changed.connect(_frame_board)
	_build_pickup_display()
	_select_level()


func _select_level() -> void:
	layout = levels[level_index]
	_reset_session()
	_started = false
	_paused = false
	_clock = 0.0
	_build_stage()
	_clear_score_popup()
	_draw_dragon()
	_draw_pickup()


## Input arrives as events, so even a tap shorter than one frame is never missed.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_TAB:
		_next_level()
		return
	if event.is_action_pressed("ui_accept"):
		_start_run()
		return
	if not _started and not session.ended:
		for action in DIRECTIONS:
			if event.is_action_pressed(action):
				_start_run()
				session.dragon.turn(DIRECTIONS[action])
				return
	if not _started or session.ended:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_P:
		_paused = not _paused
		for animation: Tween in [_movement, _score_animation]:
			if animation != null and animation.is_valid():
				if _paused:
					animation.pause()
				else:
					animation.play()
		_draw_pickup()
		return
	if _paused:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_X:
		session.discard_cargo()
		_draw_pickup()
	else:
		for action in DIRECTIONS:
			if event.is_action_pressed(action):
				session.dragon.turn(DIRECTIONS[action])


func _next_level() -> void:
	if levels.size() > 1 and (not _started or session.ended):
		level_index = (level_index + 1) % levels.size()
		_select_level()
		_play_restaurant_music()


func _start_run() -> void:
	if _started and not session.ended:
		return
	if session.ended:
		_reset_session()
		_clear_score_popup()
		_draw_dragon()
	_started = true
	_paused = false
	_clock = 0.0
	_frame_board()
	_play_restaurant_music()
	_draw_pickup()


func _reset_session() -> void:
	pickup_voice.stop()
	delivery_sound.stop()
	session = Session.new(layout.size, ROUND_SEED, layout)
	session.ingredient_picked.connect(_play_pickup_voice)
	session.order_delivered.connect(delivery_sound.play)


func _play_pickup_voice(kind: String) -> void:
	var path: String = PICKUP_VOICES.get(kind, "")
	if not path.is_empty() and ResourceLoader.exists(path):
		pickup_voice.stream = load(path) as AudioStream
		pickup_voice.play()


func _play_restaurant_music() -> void:
	var path: String = RESTAURANT_TRACKS.get(level_names[level_index], "")
	if path.is_empty() or not ResourceLoader.exists(path):
		music.stop()
		return
	if music.playing and music.stream.resource_path == path:
		return
	var track := load(path) as AudioStreamMP3
	if track != null:
		track.loop = true
		music.stream = track
		music.play()


func _process(delta: float) -> void:
	if status_label.visible and not segments.is_empty():
		status_label.position = segments[0].position + Vector3.UP * ROBOT_HINT_HEIGHT
	if _paused:
		return
	if not _started:
		_title_phase = fposmod(_title_phase + delta, 1.8)
		var pulse := 1.0 + 0.055 * sin(_title_phase * TAU / 1.8)
		menu_title.pivot_offset = menu_title.size * 0.5
		menu_title.scale = Vector2.ONE * pulse
	if customer_marker.visible and not session.ended:
		_customer_bob = fposmod(_customer_bob + delta, 1.1)
		customer_avatar.position.y = 0.11 * (1.0 - cos(_customer_bob * TAU / 1.1))
	if _started and not session.ended:
		_clock += delta
	while _clock >= TICK_SECONDS and not session.ended:
		_clock -= TICK_SECONDS
		var old_score := session.score
		session.tick()
		if session.score > old_score:
			_show_score_popup(session.score - old_score)
		if session.ended:
			_record_best_score()
		_draw_dragon(not session.ended)
		_draw_pickup()


func _show_score_popup(points: int) -> void:
	_clear_score_popup()
	score_popup.text = "+%d" % points
	score_popup.position = _center(session.dragon.body[0]) + Vector3.UP * 0.8
	score_popup.modulate = Color("ffe180") if points > 1 else Color("b6ffcb")
	score_popup.show()
	_score_animation = create_tween().set_parallel()
	_score_animation.tween_property(score_popup, "position:y", 1.9, 0.65)
	_score_animation.tween_property(score_popup, "modulate:a", 0.0, 0.35).set_delay(0.30)
	_score_animation.chain().tween_callback(score_popup.hide)


func _clear_score_popup() -> void:
	if _score_animation != null and _score_animation.is_valid():
		_score_animation.kill()
	score_popup.hide()


func _load_best_scores() -> void:
	var config := ConfigFile.new()
	if config.load(SCORES_PATH) == OK:
		var scores: Variant = config.get_value("scores", "restaurants", {})
		if scores is Dictionary:
			_best_scores = scores


func _record_best_score() -> void:
	var restaurant := level_names[level_index]
	if session.score <= int(_best_scores.get(restaurant, 0)):
		return
	_best_scores[restaurant] = session.score
	var config := ConfigFile.new()
	config.set_value("scores", "restaurants", _best_scores)
	if config.save(SCORES_PATH) != OK:
		push_warning("Could not save restaurant records to local storage.")


## Frame the whole restaurant so a new ingredient is visible anywhere it spawns.
func _build_stage() -> void:
	if stage != null:
		stage.free()
	var accent: Color = RESTAURANT_COLORS.get(level_names[level_index], Color("b87a49"))
	stage = Stage.new(layout.tiles, meshes, layout.size, accent)
	add_child(stage)
	var center := Vector3(layout.size.x / 2.0, 0.0, layout.size.y / 2.0)
	camera.position = center + CAMERA_OFFSET
	camera.look_at(center)
	_frame_board()


func _frame_board() -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	map_legend.position.x = maxf(12.0, (viewport_size.x - map_legend.get_minimum_size().x) / 2.0)
	var hud_title_size := clampi(roundi(viewport_size.x * 0.055), 34, 58)
	var menu_title_size := clampi(roundi(viewport_size.x * 0.10), 34, 64)
	game_title.add_theme_font_size_override("font_size", hud_title_size)
	menu_title.add_theme_font_size_override("font_size", menu_title_size)
	var hud_half_width := maxf(1.0, minf(HUD_PANEL_WIDTH, viewport_size.x - 2.0 * HUD_MARGIN)) / 2.0
	hud_panel.offset_left = -hud_half_width
	hud_panel.offset_right = hud_half_width
	var play_width := maxf(1.0, viewport_size.x)
	var board_size := float(maxi(layout.size.x, layout.size.y)) * 1.10
	if not _started:
		var preview_span := maxf(1.0, minf(viewport_size.y, play_width))
		camera.size = board_size * viewport_size.y / preview_span
		camera.v_offset = 0.0
		return

	var bottom_space := maxf(HUD_PANEL_HEIGHT, hud_panel.size.y) + 2.0 * HUD_MARGIN
	var game_over_center := game_over_panel.get_parent() as Control
	game_over_center.offset_top = HUD_TOP_SPACE
	game_over_center.offset_bottom = -bottom_space
	var play_height := maxf(1.0, viewport_size.y - HUD_TOP_SPACE - bottom_space)
	camera.size = board_size * viewport_size.y / minf(play_height, play_width)
	camera.v_offset = (
		camera.size * (HUD_TOP_SPACE - bottom_space) / (2.0 * maxf(viewport_size.y, 1.0))
	)


func _draw_dragon(animate := false) -> void:
	var body := session.dragon.body
	var previous_count := segments.size()
	if _movement != null and _movement.is_valid():
		_movement.kill()
	if animate:
		_movement = create_tween().set_parallel()
	while segments.size() < body.size():
		var segment := MeshInstance3D.new()
		add_child(segment)
		segments.append(segment)
	var placed := Kit.layout(body)
	for i in segments.size():
		var segment := segments[i]
		var was_visible := i < previous_count and segment.visible
		segment.visible = i < body.size()
		if not segment.visible:
			continue
		var cell := body[i]
		segment.mesh = meshes[Kit.Piece.keys()[placed[i][0]].to_lower()]
		var target := _center(cell)
		if animate and was_visible:
			_movement.tween_property(segment, "position", target, MOVE_SECONDS)
		else:
			segment.position = target
		segment.rotation.y = placed[i][1] * PI / 2


func _center(cell: Vector2i) -> Vector3:
	return Vector3(cell.x + 0.5, 0, cell.y + 0.5)


func _make_ingredient_marker(mesh: PrimitiveMesh, color: Color) -> MeshInstance3D:
	var ingredient := _make_ingredient_plate()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = material
	ingredient.mesh = mesh
	return ingredient


func _make_ingredient_plate() -> MeshInstance3D:
	var ingredient := MeshInstance3D.new()
	add_child(ingredient)
	var base := MeshInstance3D.new()
	var plate := CylinderMesh.new()
	plate.top_radius = 0.40
	plate.bottom_radius = 0.40
	plate.height = 0.05
	var plate_material := StandardMaterial3D.new()
	plate_material.albedo_color = Color("182620")
	plate_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	plate.material = plate_material
	base.mesh = plate
	base.position.y = -0.30
	ingredient.add_child(base)
	return ingredient


func _build_pickup_display() -> void:
	_build_ingredient_models()
	collision_marker.text = "×"
	collision_marker.font_size = 96
	collision_marker.outline_size = 14
	collision_marker.pixel_size = 0.012
	collision_marker.modulate = Color("ff413d")
	collision_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	collision_marker.no_depth_test = true
	add_child(collision_marker)
	_build_customer_marker()
	score_popup.font_size = 72
	score_popup.outline_size = 14
	score_popup.pixel_size = 0.010
	score_popup.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	score_popup.no_depth_test = true
	add_child(score_popup)
	_build_hud()


func _build_ingredient_models() -> void:
	_build_cucumber_model()

	var salmon := BoxMesh.new()
	salmon.size = Vector3(0.65, 0.18, 0.34)
	var salmon_marker := _make_ingredient_marker(salmon, Color("ff7944"))
	var stripe_mesh := BoxMesh.new()
	stripe_mesh.size = Vector3(0.055, 0.018, 0.35)
	var stripe_material := StandardMaterial3D.new()
	stripe_material.albedo_color = Color("fff0d6")
	stripe_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	stripe_mesh.material = stripe_material
	for x: float in [-0.18, 0.0, 0.18]:
		var stripe := MeshInstance3D.new()
		stripe.mesh = stripe_mesh
		stripe.position = Vector3(x, 0.093, 0.0)
		stripe.rotation.y = PI / 7.0
		salmon_marker.add_child(stripe)
	_add_ingredient_markers(Session.SALMON, salmon_marker)
	_build_rice_model()
	_build_nori_model()


func _build_cucumber_model() -> void:
	var marker := _make_ingredient_plate()
	marker.rotation.y = PI / 5.0
	var cucumber := CapsuleMesh.new()
	cucumber.radius = 0.14
	cucumber.height = 0.78
	var body := _add_food_detail(marker, cucumber, Color("488923"), Vector3.ZERO)
	body.rotation.z = PI / 2.0
	var stem := SphereMesh.new()
	stem.radius = 0.06
	stem.height = 0.09
	_add_food_detail(marker, stem, Color("224e19"), Vector3(0.36, 0.0, 0.0))
	var fleck := BoxMesh.new()
	fleck.size = Vector3(0.065, 0.026, 0.035)
	_add_food_detail(marker, fleck, Color("a1d457"), Vector3(-0.19, 0.128, 0.045))
	_add_food_detail(marker, fleck, Color("a1d457"), Vector3(0.02, 0.14, -0.025))
	_add_food_detail(marker, fleck, Color("a1d457"), Vector3(0.19, 0.128, 0.04))
	_add_ingredient_markers(Session.INGREDIENT, marker)


func _build_rice_model() -> void:
	var bowl := CylinderMesh.new()
	bowl.top_radius = 0.36
	bowl.bottom_radius = 0.21
	bowl.height = 0.33
	var marker := _make_ingredient_marker(bowl, Color("a83e32"))
	var rim := CylinderMesh.new()
	rim.top_radius = 0.37
	rim.bottom_radius = 0.37
	rim.height = 0.055
	_add_food_detail(marker, rim, Color("e87155"), Vector3(0, 0.16, 0))
	var interior := CylinderMesh.new()
	interior.top_radius = 0.30
	interior.bottom_radius = 0.30
	interior.height = 0.02
	_add_food_detail(marker, interior, Color("502c28"), Vector3(0, 0.184, 0))
	var rice := SphereMesh.new()
	rice.radius = 0.25
	rice.height = 0.16
	_add_food_detail(marker, rice, Color("fff0cf"), Vector3(0, 0.21, 0))
	var grain := SphereMesh.new()
	grain.radius = 0.095
	grain.height = 0.13
	_add_food_detail(marker, grain, Color("ffffff"), Vector3(-0.12, 0.25, 0.04))
	_add_food_detail(marker, grain, Color("ffffff"), Vector3(0.09, 0.25, 0.08))
	_add_food_detail(marker, grain, Color("ffffff"), Vector3(0.02, 0.25, -0.10))
	_add_ingredient_markers(Session.RICE, marker)


func _build_nori_model() -> void:
	var nori := BoxMesh.new()
	nori.size = Vector3(0.61, 0.045, 0.48)
	var marker := _make_ingredient_marker(nori, Color("263c18"))
	var middle := _add_food_detail(marker, nori, Color("648143"), Vector3(-0.035, 0.035, 0.03))
	middle.rotation.y = -0.19
	var top := _add_food_detail(marker, nori, Color("284a2a"), Vector3(0.035, 0.075, -0.03))
	top.rotation.y = 0.17
	var fleck := BoxMesh.new()
	fleck.size = Vector3(0.105, 0.02, 0.035)
	_add_food_detail(top, fleck, Color("93a557"), Vector3(-0.17, 0.027, -0.10))
	_add_food_detail(top, fleck, Color("779349"), Vector3(0.10, 0.027, -0.04))
	_add_food_detail(top, fleck, Color("93a557"), Vector3(-0.04, 0.027, 0.12))
	_add_ingredient_markers(Session.NORI, marker)


func _add_food_detail(
	parent: Node3D, mesh: PrimitiveMesh, color: Color, offset: Vector3
) -> MeshInstance3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	piece.material_override = material
	piece.position = offset
	parent.add_child(piece)
	return piece


func _build_hud() -> void:
	var hud := CanvasLayer.new()
	add_child(hud)
	title_font.base_font = load("res://assets/Baloo2.ttf") as Font
	title_font.variation_opentype = {"wght": 800}
	title_font.variation_embolden = 0.65
	hud.add_child(game_title)
	game_title.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	game_title.offset_top = 6.0
	game_title.text = "Sushi Conveyor"
	game_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	game_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	game_title.add_theme_font_override("font", title_font)
	game_title.add_theme_color_override("font_color", Color("fff0d1"))
	game_title.add_theme_constant_override("outline_size", 5)

	hud.add_child(hud_panel)
	hud_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	hud_panel.offset_top = -HUD_PANEL_HEIGHT - HUD_MARGIN
	hud_panel.offset_bottom = -HUD_MARGIN
	hud_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := StyleBoxFlat.new()
	background.bg_color = Color("101b19")
	background.border_color = Color("587363")
	background.set_border_width_all(1)
	background.set_corner_radius_all(12)
	background.content_margin_left = 16
	background.content_margin_right = 16
	background.content_margin_top = 8
	background.content_margin_bottom = 8
	hud_panel.add_theme_stylebox_override("panel", background)

	var rows := VBoxContainer.new()
	rows.alignment = BoxContainer.ALIGNMENT_CENTER
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 2)
	hud_panel.add_child(rows)
	for label: Label in [score_label, order_label, level_label]:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	score_label.add_theme_font_size_override("font_size", 30)
	order_label.add_theme_font_size_override("font_size", 24)
	order_label.add_theme_color_override("font_color", Color("ffb9f9"))
	level_label.add_theme_font_size_override("font_size", 21)
	level_label.add_theme_color_override("font_color", Color("bdd1c6"))

	rows.add_child(score_label)
	rows.add_child(order_label)
	rows.add_child(order_timer)
	order_timer.custom_minimum_size = Vector2(0, 6)
	rows.add_child(level_label)
	order_timer.max_value = Session.ORDER_TICKS
	order_timer.show_percentage = false
	order_timer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var timer_track := StyleBoxFlat.new()
	timer_track.bg_color = Color("3a242d")
	timer_track.set_corner_radius_all(3)
	order_timer_fill.set_corner_radius_all(3)
	order_timer.add_theme_stylebox_override("background", timer_track)
	order_timer.add_theme_stylebox_override("fill", order_timer_fill)
	add_child(status_label)
	status_label.font_size = 64
	status_label.outline_size = 16
	status_label.pixel_size = 0.006
	status_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	status_label.no_depth_test = true
	_build_map_legend(hud)
	_build_start_menu(hud)
	_build_game_over(hud)
	hud_panel.resized.connect(_frame_board, CONNECT_DEFERRED)


func _build_map_legend(parent: CanvasLayer) -> void:
	parent.add_child(map_legend)
	map_legend.position.y = HUD_TITLE_HEIGHT
	map_legend.columns = 3
	map_legend.add_theme_constant_override("h_separation", 16)
	var colors := {
		"Cucumber": Color("8ac43f"),
		"Salmon": Color("ff7944"),
		"Rice": Color("fff0cf"),
		"Nori": Color("749a49"),
		"Order / Ready": Color("e449e0"),
		"Waiting": Color("7285ce"),
	}
	for entry: String in colors:
		var item := HBoxContainer.new()
		map_legend.add_child(item)
		var swatch := ColorRect.new()
		swatch.custom_minimum_size = Vector2(12, 12)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch.color = colors[entry]
		item.add_child(swatch)
		if entry == "Order / Ready":
			var ready_swatch := swatch.duplicate() as ColorRect
			ready_swatch.color = Color("ffe180")
			item.add_child(ready_swatch)
		var caption := Label.new()
		caption.text = entry
		caption.add_theme_font_size_override("font_size", 16)
		caption.add_theme_constant_override("outline_size", 5)
		item.add_child(caption)


func _build_customer_marker() -> void:
	add_child(customer_marker)
	customer_marker.add_child(customer_avatar)
	customer_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var base := CylinderMesh.new()
	base.top_radius = 0.40
	base.bottom_radius = 0.40
	base.height = 0.06
	base.material = customer_material
	_add_customer_part(customer_marker, base, Vector3(0, 0.03, 0))

	var outfit := BoxMesh.new()
	outfit.size = Vector3(0.43, 0.35, 0.30)
	outfit.material = customer_material
	_add_customer_part(customer_avatar, outfit, Vector3(0, 0.28, 0))

	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color("ffcf9f")
	var head := SphereMesh.new()
	head.radius = 0.19
	head.height = 0.33
	head.material = skin
	_add_customer_part(customer_avatar, head, Vector3(0, 0.55, 0))

	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color("37233e")
	var hair := SphereMesh.new()
	hair.radius = 0.2
	hair.height = 0.16
	hair.material = dark
	_add_customer_part(customer_avatar, hair, Vector3(0, 0.65, -0.03))
	var eye := SphereMesh.new()
	eye.radius = 0.027
	eye.height = 0.054
	eye.material = dark
	var shoe := BoxMesh.new()
	shoe.size = Vector3(0.15, 0.11, 0.25)
	shoe.material = dark
	for side: float in [-1.0, 1.0]:
		_add_customer_part(customer_avatar, eye, Vector3(side * 0.065, 0.55, 0.17))
		_add_customer_part(customer_avatar, shoe, Vector3(side * 0.11, 0.11, 0.06))
	var waiting_material := StandardMaterial3D.new()
	waiting_material.albedo_color = Color("7285ce")
	waiting_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	waiting_customer_marker = customer_marker.duplicate() as Node3D
	waiting_customer_marker.scale = Vector3.ONE * 0.85
	var waiting_parts := waiting_customer_marker.find_children("*", "MeshInstance3D", true, false)
	for part: MeshInstance3D in waiting_parts:
		if part.mesh.material == customer_material:
			part.material_override = waiting_material
	add_child(waiting_customer_marker)
	customer_avatar.add_child(customer_hint)
	customer_hint.position.y = 1.06
	customer_hint.font_size = 56
	customer_hint.outline_size = 12
	customer_hint.pixel_size = 0.006
	customer_hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	customer_hint.no_depth_test = true


func _add_customer_part(parent: Node3D, mesh: PrimitiveMesh, offset: Vector3) -> void:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = offset
	parent.add_child(part)


func _build_start_menu(hud: CanvasLayer) -> void:
	var rows := _center_panel(hud, start_panel)
	rows.add_theme_constant_override("separation", 10)
	menu_title.text = "Sushi Conveyor"
	menu_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	menu_title.add_theme_font_override("font", title_font)
	menu_title.add_theme_color_override("font_color", Color("fff0d1"))
	rows.add_child(menu_title)
	start_map_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(start_map_label)
	var play := Button.new()
	play.text = "Start order · Enter / Space"
	play.focus_mode = Control.FOCUS_NONE
	_style_menu_button(play, Color("dda565"), Color("251d18"))
	play.pressed.connect(_start_run)
	rows.add_child(play)
	var maps := Button.new()
	maps.text = "Next restaurant  ·  Tab"
	maps.focus_mode = Control.FOCUS_NONE
	_style_menu_button(maps, Color("304e49"), Color("fff0d1"))
	maps.pressed.connect(_next_level)
	maps.visible = levels.size() > 1
	rows.add_child(maps)
	var controls := Label.new()
	controls.text = "Press an arrow key to start and steer\nP to pause  ·  X to discard cargo"
	controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(controls)


func _style_menu_button(button: Button, background: Color, ink: Color) -> void:
	button.custom_minimum_size.y = 38
	for state: String in ["normal", "hover", "pressed"]:
		var style := StyleBoxFlat.new()
		style.set_corner_radius_all(7)
		style.bg_color = background
		if state == "hover":
			style.bg_color = background.lightened(0.14)
		elif state == "pressed":
			style.bg_color = background.darkened(0.12)
		button.add_theme_stylebox_override(state, style)
		button.add_theme_color_override("font_%s_color" % state, ink)
	button.add_theme_color_override("font_color", ink)


func _center_panel(hud: CanvasLayer, panel: PanelContainer) -> VBoxContainer:
	var center := CenterContainer.new()
	hud.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(panel)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var background := StyleBoxFlat.new()
	background.bg_color = Color(0.055, 0.106, 0.10, 0.82 if panel == start_panel else 0.95)
	background.border_color = Color("587363")
	background.set_border_width_all(1)
	background.set_corner_radius_all(12)
	background.content_margin_left = 24
	background.content_margin_right = 24
	background.content_margin_top = 14
	background.content_margin_bottom = 14
	panel.add_theme_stylebox_override("panel", background)
	var rows := VBoxContainer.new()
	panel.add_child(rows)
	return rows


func _build_game_over(hud: CanvasLayer) -> void:
	var rows := _center_panel(hud, game_over_panel)
	var title := Label.new()
	title.text = "GAME OVER"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 36)
	rows.add_child(title)
	final_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(final_score_label)
	var restart := Label.new()
	restart.text = "Enter / Space: restart · Tab: change restaurant"
	restart.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rows.add_child(restart)


func _add_ingredient_markers(kind: String, first: MeshInstance3D) -> void:
	var markers: Array[MeshInstance3D] = [first]
	for _slot in range(1, Session.STOCK_PER_TYPE):
		var marker := first.duplicate() as MeshInstance3D
		add_child(marker)
		markers.append(marker)
	ingredient_markers[kind] = markers


func _draw_pickup() -> void:
	for kind: String in ingredient_markers:
		var markers := ingredient_markers[kind]
		var shown := 0
		for cell: Vector2i in session.ingredients:
			if session.ingredients[cell] == kind:
				markers[shown].position = _center(cell) + Vector3.UP * 0.35
				markers[shown].show()
				shown += 1
		for index in range(shown, markers.size()):
			markers[index].hide()
	score_label.text = (
		"Score: %d   |   Cargo: %s" % [session.score, _format_ingredients(session.cargo)]
	)
	customer_marker.visible = not session.customer_order.is_empty()
	customer_marker.position = _center(session.customer_cell)
	var ready := session.order_ready()
	customer_material.albedo_color = Color("ffe180") if ready else Color("e449e0")
	customer_hint.text = "READY" if ready else "ORDER"
	customer_hint.modulate = Color("ffe180") if ready else Color("ffc3f9")
	waiting_customer_marker.visible = session.waiting_customer_cell != Session.NO_CUSTOMER_CELL
	waiting_customer_marker.position = _center(session.waiting_customer_cell)
	order_label.text = ""
	order_timer.visible = _started and customer_marker.visible
	if customer_marker.visible:
		_draw_order_progress()
	collision_marker.visible = session.ended
	collision_marker.position = _center(session.collision_cell) + Vector3.UP
	game_over_panel.visible = session.ended
	var restaurant := level_names[level_index]
	var best := int(_best_scores.get(restaurant, 0))
	start_panel.visible = not _started
	start_map_label.text = (
		"%s  ·  %d × %d  ·  Best: %d" % [restaurant, layout.size.x, layout.size.y, best]
	)
	hud_panel.visible = _started
	map_legend.visible = _started
	game_title.visible = _started
	final_score_label.text = "Final score: %d  ·  Best: %d" % [session.score, best]
	level_label.text = "%s  ·  Best: %d" % [restaurant, best]
	if _started and not session.ended and not _paused:
		level_label.text += "  ·  P to pause"
	if waiting_customer_marker.visible:
		level_label.text += "  ·  1 waiting"
	if not _started:
		status_label.text = ""
	elif _paused:
		status_label.text = "Paused · Press P to resume"
	else:
		match session.delivery_result:
			Session.Delivery.NEED_MORE:
				status_label.text = "Need more ingredients"
			Session.Delivery.TOO_MANY:
				status_label.text = "Too much cargo · X to discard"
			Session.Delivery.COMPLETE:
				status_label.text = "Delivered!"
			Session.Delivery.TIMED_OUT:
				status_label.text = "Order expired · +1 empty belt"
			Session.Delivery.WRONG_RECIPE:
				status_label.text = "Wrong recipe · Cargo cleared"
			Session.Delivery.DISCARDED:
				status_label.text = "Cargo discarded"
			_:
				if session.order_ready():
					status_label.text = "Ready · Drive to gold"
				else:
					status_label.text = ""
	status_label.visible = _started and not session.ended and not status_label.text.is_empty()
	status_label.position = segments[0].position + Vector3.UP * ROBOT_HINT_HEIGHT


func _draw_order_progress() -> void:
	var parts := PackedStringArray()
	for kind: String in Session.INGREDIENT_TYPES:
		if session.customer_order.has(kind):
			var carried: int = session.cargo.get(kind, 0)
			parts.append("%s %d/%d" % [kind, carried, session.customer_order[kind]])
	var seconds := ceili(session.customer_ticks_left * TICK_SECONDS)
	order_label.text = "Order: %s   |   %ds" % [", ".join(parts), seconds]
	order_timer.value = session.customer_ticks_left
	if seconds <= 5:
		order_timer_fill.bg_color = Color("ff6682")
	elif seconds <= 10:
		order_timer_fill.bg_color = Color("ffcd70")
	else:
		order_timer_fill.bg_color = Color("78e5b1")


func _format_ingredients(items: Dictionary[String, int]) -> String:
	if items.is_empty():
		return "Empty"
	var parts := PackedStringArray()
	for kind: String in Session.INGREDIENT_TYPES:
		if items.has(kind):
			parts.append("%s ×%d" % [kind, items[kind]])
	return ", ".join(parts)
