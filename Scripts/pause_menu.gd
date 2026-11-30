class_name PauseMenu
extends CanvasLayer
## Esc pauses the game and opens this menu: resume, restart the race,
## change the driver stand height, or quit. Settings are saved to
## user://settings.cfg.

@export var camera_path: NodePath = ^"../Camera3D"
@export var race_manager_path: NodePath = ^"../RaceManager"
@export var min_stand_height: float = 4.0
@export var max_stand_height: float = 40.0

const SETTINGS_PATH := "user://settings.cfg"

var _camera: Camera3D
var _race: Node
var _root: Control
var _resume_button: Button
var _height_slider: HSlider
var _height_label: Label


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # keeps working while paused
	layer = 10
	_camera = get_node_or_null(camera_path) as Camera3D
	_race = get_node_or_null(race_manager_path)
	_build_ui()
	_load_settings()
	_root.visible = false


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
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
	if _race != null and _race.has_method("restart_race"):
		_race.restart_race()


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
	var height: float = float(config.get_value("camera", "stand_height", -1.0))
	if height > 0.0 and _camera != null and _camera.has_method("set_stand_height"):
		_camera.set_stand_height(clampf(height, min_stand_height, max_stand_height))
	_sync_height_from_camera()


func _save_settings() -> void:
	var config := ConfigFile.new()
	config.load(SETTINGS_PATH) # keep other settings if the file exists
	config.set_value("camera", "stand_height", _height_slider.value)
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
	keys.text = "Esc: resume   R: reset car   Backspace: restart   C: camera   T: telemetry"
	keys.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys.add_theme_font_size_override("font_size", 11)
	keys.modulate = Color(1, 1, 1, 0.6)
	column.add_child(keys)


func _button(parent: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 40)
	button.pressed.connect(action)
	parent.add_child(button)
	return button
