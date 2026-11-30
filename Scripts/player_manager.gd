class_name PlayerManager
extends Node
## Local multiplayer: 1-4 players with split screen.
##
## Player 1 is the car already in the scene. For 2-4 players this adds
## more cars on the start grid (each with its own colour, controls,
## race manager, lap timer + ghost and telemetry) and splits the screen:
## 2 players side by side (left / right), 3-4 players in a 2x2 grid (with
## 3 players the fourth panel shows the whole track). Set from the pause menu.

@export var car_scene: PackedScene
@export var player1_car_path: NodePath = ^"../RCBuggy"
@export var main_camera_path: NodePath = ^"../Camera3D"
@export var race_manager_path: NodePath = ^"../RaceManager"
@export var lap_timer_path: NodePath = ^"../LapTimer"
@export var hud_layer_path: NodePath = ^"../HUD"
@export var track_path: NodePath = ^"../TrackPath"
@export var start_line_path: NodePath = ^"../StartLine"
@export var marshals_path: NodePath = ^"../Marshals"
## Grid slots behind the start line: (sideways, back) metres from player 1.
@export var grid_slots: Array[Vector2] = [
	Vector2(0, 0), Vector2(2.6, 0), Vector2(0, 4.5), Vector2(2.6, 4.5),
]
@export var player_colours: Array[Color] = [
	Color(1, 0.024, 0.1), Color(0.1, 0.4, 1.0), Color(0.1, 0.8, 0.25), Color(1.0, 0.8, 0.1),
]
@export var ghost_colours: Array[Color] = [
	Color(1.0, 0.4, 0.4, 0.35), Color(0.3, 0.6, 1.0, 0.35),
	Color(0.3, 1.0, 0.5, 0.35), Color(1.0, 0.9, 0.3, 0.35),
]

const DEFAULT_SCHEMES: Array[int] = [0, 1, 3, 4] # WASD, Arrows, Gamepad 1, Gamepad 2

var player_count: int = 1
var schemes: Array[int] = DEFAULT_SCHEMES.duplicate()

var _p1_car: RigidBody3D
var _main_camera: Camera3D
var _p1_race: Node
var _p1_laps: Node
var _p1_hud: CanvasLayer
var _extra: Array[Dictionary] = [] # players 2-4: {car, race, laps}
var _split_layer: CanvasLayer
var _views: Array[SubViewport] = []


func _ready() -> void:
	_p1_car = get_node_or_null(player1_car_path) as RigidBody3D
	_main_camera = get_node_or_null(main_camera_path) as Camera3D
	_p1_race = get_node_or_null(race_manager_path)
	_p1_laps = get_node_or_null(lap_timer_path)
	_p1_hud = get_node_or_null(hud_layer_path) as CanvasLayer
	if car_scene == null:
		car_scene = load("res://Scene/rc_buggy.tscn")


## Sets the number of players and each player's controls, rebuilds the
## cars and split screen, and restarts the race.
func configure(count: int, player_schemes: Array) -> void:
	player_count = clampi(count, 1, 4)
	for i in mini(player_schemes.size(), 4):
		schemes[i] = int(player_schemes[i])

	_clear_split()
	_remove_extra_players()

	if _p1_car != null:
		_p1_car.set("control_scheme", schemes[0])

	if player_count > 1:
		for i in range(1, player_count):
			_add_player(i)
		_build_split()

	restart_all()


func restart_all() -> void:
	for race in _all_race_managers():
		if race.has_method("restart_race"):
			race.restart_race()


func get_scheme_names() -> Array[String]:
	return RCCarController.SCHEME_NAMES


# --- Players ----------------------------------------------------------------

func _add_player(index: int) -> void:
	if car_scene == null or _p1_car == null:
		return
	var scene_root: Node = _p1_car.get_parent()

	var car := car_scene.instantiate() as RigidBody3D
	car.name = "RCBuggyP%d" % (index + 1)
	# Match player 1's tuning from the track scene.
	for property in ["acceleration", "max_speed", "steering_angle_deg",
			"high_speed_steering_angle_deg", "high_speed_reference"]:
		car.set(property, _p1_car.get(property))
	car.set("control_scheme", schemes[index])
	car.set("body_color", player_colours[index % player_colours.size()])
	scene_root.add_child(car)
	car.global_transform = _grid_transform(index)

	var race := RaceManager.new()
	race.name = "RaceManagerP%d" % (index + 1)
	race.car_path = car.get_path()
	race.show_ui = false
	var track := get_node_or_null(track_path)
	var marshals := get_node_or_null(marshals_path)
	race.track_path = track.get_path() if track != null else NodePath()
	race.marshals_path = marshals.get_path() if marshals != null else NodePath()
	scene_root.add_child(race)
	race.set_start_transform(_grid_transform(index))

	var laps := LapTimer.new()
	laps.name = "LapTimerP%d" % (index + 1)
	laps.car_path = car.get_path()
	laps.track_path = race.track_path
	var start_line := get_node_or_null(start_line_path)
	laps.start_line_path = start_line.get_path() if start_line != null else NodePath()
	laps.race_manager_path = race.get_path()
	laps.track_id = "dirt_track_p%d" % (index + 1)
	laps.ghost_color = ghost_colours[index % ghost_colours.size()]
	scene_root.add_child(laps)

	_extra.append({"car": car, "race": race, "laps": laps})


func _remove_extra_players() -> void:
	var marshals := get_node_or_null(marshals_path)
	for player in _extra:
		if marshals != null and marshals.has_method("cancel_rescue"):
			marshals.cancel_rescue(player["car"])
		for key in ["laps", "race", "car"]:
			var node: Node = player[key]
			if is_instance_valid(node):
				node.get_parent().remove_child(node)
				node.queue_free()
	_extra.clear()


func _grid_transform(index: int) -> Transform3D:
	var start: Transform3D = _p1_car.global_transform
	if _p1_race != null and _p1_race.has_method("get_start_transform"):
		start = _p1_race.get_start_transform()
	var slot: Vector2 = grid_slots[index % grid_slots.size()]
	var right: Vector3 = start.basis.x.normalized()
	var back: Vector3 = start.basis.z.normalized()
	return Transform3D(start.basis, start.origin + right * slot.x + back * slot.y)


func _all_race_managers() -> Array[Node]:
	var list: Array[Node] = []
	if _p1_race != null:
		list.append(_p1_race)
	for player in _extra:
		if is_instance_valid(player["race"]):
			list.append(player["race"])
	return list


func _player_car(index: int) -> RigidBody3D:
	if index == 0:
		return _p1_car
	return _extra[index - 1]["car"]


func _player_laps(index: int) -> Node:
	if index == 0:
		return _p1_laps
	return _extra[index - 1]["laps"]


# --- Split screen -----------------------------------------------------------

func _build_split() -> void:
	var world: World3D = get_viewport().world_3d
	_split_layer = CanvasLayer.new()
	_split_layer.name = "SplitScreen"
	_split_layer.layer = -1 # under the menus and messages
	add_child(_split_layer)

	var grid := GridContainer.new()
	# Side by side suits wide gaming monitors; 3-4 players use a 2x2 grid.
	grid.columns = 2
	grid.set_anchors_preset(Control.PRESET_FULL_RECT)
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	_split_layer.add_child(grid)

	var panels: int = 2 if player_count == 2 else 4
	for i in panels:
		var container := SubViewportContainer.new()
		container.stretch = true
		container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		container.size_flags_vertical = Control.SIZE_EXPAND_FILL
		grid.add_child(container)

		var view := SubViewport.new()
		view.world_3d = world
		view.audio_listener_enable_3d = i == 0 # player 1 hears the world
		view.handle_input_locally = false
		container.add_child(view)
		_views.append(view)

		if i < player_count:
			_add_player_view(view, i)
		else:
			_add_overview(view)

	if _main_camera != null:
		_main_camera.current = false


func _add_player_view(view: SubViewport, index: int) -> void:
	var car: RigidBody3D = _player_car(index)
	var camera := Camera3D.new()
	camera.set_script(load("res://Scripts/rc_camera.gd"))
	if _main_camera != null:
		camera.transform = _main_camera.global_transform
		camera.fov = _main_camera.fov
		camera.far = _main_camera.far
		camera.set("mode", _main_camera.get("mode"))
		camera.set("stand_height", _main_camera.call("get_stand_height") if _main_camera.has_method("get_stand_height") else 0.0)
	camera.set("target_path", car.get_path())
	view.add_child(camera)
	camera.current = true

	# This player's lap time and telemetry, drawn inside their view.
	var laps: Node = _player_laps(index)
	if laps != null and laps.has_method("move_hud_to"):
		laps.move_hud_to(view)

	if index == 0 and _p1_hud != null:
		_p1_hud.reparent(view, false)
	else:
		var hud := CanvasLayer.new()
		hud.name = "HUD"
		view.add_child(hud)
		var telemetry := TelemetryHUD.new()
		telemetry.car_path = car.get_path()
		# Same on/off state as player 1's, so T toggles them all together.
		var p1_telemetry: Node = _p1_hud.get_node_or_null("Telemetry") if _p1_hud != null else null
		telemetry.visible = p1_telemetry.visible if p1_telemetry is CanvasItem else true
		hud.add_child(telemetry)

	var tag := Label.new()
	tag.text = "P%d" % (index + 1)
	tag.position = Vector2(12, 8)
	tag.add_theme_font_size_override("font_size", 22)
	tag.add_theme_color_override("font_color", player_colours[index % player_colours.size()])
	tag.add_theme_color_override("font_outline_color", Color.BLACK)
	tag.add_theme_constant_override("outline_size", 6)
	var tag_layer := CanvasLayer.new()
	view.add_child(tag_layer)
	tag_layer.add_child(tag)


func _add_overview(view: SubViewport) -> void:
	var camera := Camera3D.new()
	view.add_child(camera)
	camera.global_position = Vector3(0, 95, 40)
	camera.look_at(Vector3(0, 0, -3), Vector3.UP)
	camera.fov = 70.0
	camera.far = 600.0
	camera.current = true


func _clear_split() -> void:
	if _split_layer == null:
		return
	# Give player 1's HUD and lap timer back to the main screen first.
	if _p1_hud != null:
		_p1_hud.reparent(_p1_car.get_parent() if _p1_car != null else get_parent(), false)
	if _p1_laps != null and _p1_laps.has_method("move_hud_to"):
		_p1_laps.move_hud_to(null)
	for player in _extra:
		var laps: Node = player["laps"]
		if is_instance_valid(laps) and laps.has_method("move_hud_to"):
			laps.move_hud_to(null)
	_split_layer.queue_free()
	_split_layer = null
	_views.clear()
	if _main_camera != null:
		_main_camera.current = true
