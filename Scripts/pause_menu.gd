class_name PauseMenu
extends CanvasLayer
## Esc (or Start on a gamepad) pauses the game and opens this menu:
## resume, restart the race, number of players and each player's
## controls (split screen), driver stand height, or quit.
## Settings are saved to user://settings.cfg.

@export var camera_path: NodePath = ^"../Camera3D"
@export var race_manager_path: NodePath = ^"../RaceManager"
@export var player_manager_path: NodePath = ^"../PlayerManager"
@export var min_stand_height: float = 4.0
@export var max_stand_height: float = 40.0

const SETTINGS_PATH := "user://settings.cfg"

var _camera: Camera3D
var _race: Node
var _players: Node
var _root: Control
var _count_option: OptionButton
var _scheme_rows: Array[Control] = []
var _scheme_options: Array[OptionButton] = []
var _resume_button: Button
var _height_slider: HSlider
var _height_label: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # keeps working while paused
	layer = 10
	_camera = get_node_or_null(camera_path) as Camera3D
	_race = get_node_or_null(race_manager_path)
	_players = get_node_or_null(player_manager_path)
	_build_ui()
	_load_settings()
	_root.visible = false


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
		toggle()
		get_viewport().set_input_as_handled()
		return
	var pad := event as InputEventJoypadButton
	if pad != null and pad.pressed and pad.button_index == JOY_BUTTON_START:
		toggle()
		get_viewport().set_input_as_handled()


func toggle() -> void:
	if _root.visible:
		resume()
	else:
		pause()


func pause() -> void:
	get_tree().paused = true
	_root.visible = true
	_sync_height_from_camera()
	_resume_button.grab_focus()


func resume() -> void:
	get_tree().paused = false
	_root.visible = false


func _on_restart() -> void:
	resume()
	if _players != null and _players.has_method("restart_all"):
		_players.restart_all()
	elif _race != null and _race.has_method("restart_race"):
		_race.restart_race()


func _on_player_count_changed(_index: int) -> void:
	_update_scheme_rows()


func _update_scheme_rows() -> void:
	var count: int = _count_option.selected + 1
	for i in _scheme_rows.size():
		_scheme_rows[i].visible = i < count


func _on_apply_players() -> void:
	_save_settings()
	_apply_players()
	resume()


func _apply_players() -> void:
	if _players == null or not _players.has_method("configure"):
		return
	var picked: Array = []
	for option in _scheme_options:
		picked.append(option.get_selected_id())
	_players.configure(_count_option.selected + 1, picked)


func _on_quit() -> void:
	get_tree().quit()


func _on_height_changed(value: float) -> void:
	_height_label.text = "Driver stand height: %d m" % roundi(value)
	if _camera != null and _camera.has_method("set_stand_height"):
		_camera.set_stand_height(value)
	_save_settings()


func _sync_height_from_camera() -> void:
	if _camera != null and _camera.has_method("get_stand_height"):
		_height_slider.set_value_no_signal(_camera.get_stand_height())
		_height_label.text = "Driver stand height: %d m" % roundi(_height_slider.value)


# --- Settings ---------------------------------------------------------------

func _load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		_sync_height_from_camera()
		return
	var count: int = clampi(int(config.get_value("players", "count", 1)), 1, 4)
	var saved_schemes: Array = config.get_value("players", "schemes", [])
	_count_option.select(count - 1)
	for i in mini(saved_schemes.size(), _scheme_options.size()):
		var idx: int = _scheme_options[i].get_item_index(int(saved_schemes[i]))
		if idx >= 0:
			_scheme_options[i].select(idx)
	_update_scheme_rows()
	if count > 1:
		_apply_players.call_deferred() # after the whole scene is ready
	var height: float = float(config.get_value("camera", "stand_height", -1.0))
	if height > 0.0 and _camera != null and _camera.has_method("set_stand_height"):
		_camera.set_stand_height(clampf(height, min_stand_height, max_stand_height))
	_sync_height_from_camera()


func _save_settings() -> void:
	var config := ConfigFile.new()
	config.load(SETTINGS_PATH) # keep other settings if the file exists
	config.set_value("camera", "stand_height", _height_slider.value)
	if _count_option != null:
		config.set_value("players", "count", _count_option.selected + 1)
		var picked: Array = []
		for option in _scheme_options:
			picked.append(option.get_selected_id())
		config.set_value("players", "schemes", picked)
	config.save(SETTINGS_PATH)


# --- UI -------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(380, 0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	margin.add_child(column)

	var title := Label.new()
	title.text = "PAUSED"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 32)
	column.add_child(title)

	_resume_button = _button(column, "Resume", resume)
	_button(column, "Restart race", _on_restart)

	column.add_child(HSeparator.new())
	_build_players_section(column)
	column.add_child(HSeparator.new())

	_height_label = Label.new()
	column.add_child(_height_label)
	_height_slider = HSlider.new()
	_height_slider.min_value = min_stand_height
	_height_slider.max_value = max_stand_height
	_height_slider.step = 0.5
	_height_slider.custom_minimum_size = Vector2(0, 28)
	_height_slider.value_changed.connect(_on_height_changed)
	column.add_child(_height_slider)
	var hint := Label.new()
	hint.text = "Higher shows more of the track; lower feels closer to the action."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 12)
	hint.modulate = Color(1, 1, 1, 0.7)
	column.add_child(hint)

	column.add_child(HSeparator.new())
	_button(column, "Quit", _on_quit)

	var keys := Label.new()
	keys.text = "Esc / Start: resume   Backspace: restart   C: camera   T: telemetry\nReset car: R (WASD), Enter (Arrows), U (IJKL), Y (gamepad)"
	keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys.add_theme_font_size_override("font_size", 11)
	keys.modulate = Color(1, 1, 1, 0.6)
	column.add_child(keys)


func _build_players_section(column: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = "Players (split screen)"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	_count_option = OptionButton.new()
	for n in 4:
		_count_option.add_item("%d" % (n + 1), n)
	_count_option.item_selected.connect(_on_player_count_changed)
	row.add_child(_count_option)
	column.add_child(row)

	var names: Array[String] = RCCarController.SCHEME_NAMES
	var defaults: Array[int] = [0, 1, 3, 4]
	var colours: Array[Color] = [
		Color(1, 0.35, 0.35), Color(0.45, 0.65, 1.0), Color(0.4, 0.9, 0.5), Color(1.0, 0.85, 0.3),
	]
	for i in 4:
		var scheme_row := HBoxContainer.new()
		var tag := Label.new()
		tag.text = "P%d" % (i + 1)
		tag.custom_minimum_size = Vector2(36, 0)
		tag.add_theme_color_override("font_color", colours[i])
		scheme_row.add_child(tag)
		var option := OptionButton.new()
		option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for n in names.size():
			option.add_item(names[n], n)
		option.select(option.get_item_index(defaults[i]))
		scheme_row.add_child(option)
		column.add_child(scheme_row)
		_scheme_rows.append(scheme_row)
		_scheme_options.append(option)
	_update_scheme_rows()

	_button(column, "Apply players & restart", _on_apply_players)


func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 40)
	button.pressed.connect(action)
	parent.add_child(button)
	return button
