class_name LapTimer
extends Node
## Lap timing with a ghost of your best lap.
##
## The clock starts when the car first crosses the start line. A lap
## counts when the car crosses the line again after passing three
## checkpoints (25 %, 50 % and 75 % of the lap) in order, so shortcuts
## and backing over the line don't count.
## While you drive, the lap is recorded. When you set a new best lap,
## that recording becomes the ghost, a see-through car that drives
## your best lap alongside you from the start of every following lap.
## The best lap and its ghost are saved, so they're still there next time.
## Using "Reset car" during a lap makes that lap invalid (it can't become
## the best lap); being rescued by a marshal doesn't, it only costs time.
## F9 clears the saved best lap.

signal lap_started(lap_number: int)
signal lap_completed(time: float, is_best: bool)

@export var car_path: NodePath = ^"../RCBuggy"
@export var track_path: NodePath = ^"../TrackPath"
@export var start_line_path: NodePath = ^"../StartLine"
@export var race_manager_path: NodePath = ^"../RaceManager"
## A car reset during a lap makes the lap invalid for best times.
@export var reset_invalidates_lap: bool = true
## Keep the best lap and ghost between sessions (saved under user://).
@export var save_best_lap: bool = true
## Name used for the save file; one best lap per track.
@export var track_id: String = "dirt_track"
@export var clear_best_key: Key = KEY_F9

@export_group("Ghost")
@export var show_ghost: bool = true
@export var ghost_color: Color = Color(0.3, 0.75, 1.0, 0.35)

const FRAME_SIZE := 9 # time, progress, position xyz, rotation xyzw
const CHECKPOINTS: Array[float] = [0.25, 0.5, 0.75]

enum State { WAITING, RUNNING }

var state: State = State.WAITING
var lap_number: int = 0
var lap_time: float = 0.0
var last_lap: float = 0.0
var best_lap: float = 0.0
var lap_valid: bool = true
## Live gap to the best lap at the same point of the track (+ = slower).
var delta_to_best: float = 0.0
var has_delta: bool = false

var _car: RigidBody3D
var _track: Path3D
var _length: float = 0.0
var _start_offset: float = 0.0
var _prev_rel: float = -1.0
var _progress: float = 0.0
var _checkpoints_hit: Array[bool] = [false, false, false]

var _frames := PackedFloat32Array() # this lap
var _best_frames := PackedFloat32Array() # best lap (the ghost)
var _ghost: Node3D
var _ghost_index: int = 0
var _delta_index: int = 0

var _hud_layer: CanvasLayer
var _label: Label
var _flash: Label
var _flash_timer: float = 0.0


func _ready() -> void:
	_car = get_node_or_null(car_path) as RigidBody3D
	_track = get_node_or_null(track_path) as Path3D
	if _car == null or _track == null or _track.curve == null:
		push_warning("LapTimer needs a car and a TrackPath.")
		return
	_length = _track.curve.get_baked_length()
	var start_line := get_node_or_null(start_line_path) as Node3D
	if start_line != null:
		_start_offset = _track.curve.get_closest_offset(
			_track.to_local(start_line.global_position)
		)

	var manager := get_node_or_null(race_manager_path)
	if manager != null:
		if manager.has_signal("car_reset"):
			manager.car_reset.connect(_on_car_reset)
		if manager.has_signal("race_restarted"):
			manager.race_restarted.connect(_on_race_restarted)
		if manager.has_signal("car_marshalled"):
			manager.car_marshalled.connect(_on_car_marshalled)

	_build_ghost()
	_build_hud()
	_load_best()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == clear_best_key:
		clear_best_lap()
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if _car == null or _length <= 0.0:
		return

	var offset: float = _track.curve.get_closest_offset(_track.to_local(_car.global_position))
	var rel: float = fposmod(offset - _start_offset, _length) # metres past the line

	if _prev_rel >= 0.0:
		var crossed_forward: bool = _prev_rel > _length * 0.85 and rel < _length * 0.15
		if crossed_forward:
			_on_cross_line()
	_prev_rel = rel

	if state != State.RUNNING:
		return

	lap_time += delta

	# Checkpoints, in order.
	for i in CHECKPOINTS.size():
		if _checkpoints_hit[i]:
			continue
		if i > 0 and not _checkpoints_hit[i - 1]:
			break
		var at: float = CHECKPOINTS[i] * _length
		if rel >= at and rel < at + _length * 0.2:
			_checkpoints_hit[i] = true

	if rel < _length * 0.95:
		_progress = maxf(_progress, rel)
	_record_frame()
	_update_delta()


func _process(delta: float) -> void:
	_update_ghost()
	_update_hud(delta)


# --- Laps -----------------------------------------------------------------

func _on_cross_line() -> void:
	if state == State.WAITING:
		_start_lap()
		return
	if _checkpoints_hit.all(func(hit: bool) -> bool: return hit):
		_finish_lap()


func _start_lap() -> void:
	state = State.RUNNING
	lap_number += 1
	lap_time = 0.0
	lap_valid = true
	_progress = 0.0
	_checkpoints_hit = [false, false, false]
	_frames = PackedFloat32Array()
	_ghost_index = 0
	_delta_index = 0
	has_delta = false
	if _ghost != null:
		_ghost.visible = show_ghost and not _best_frames.is_empty()
	lap_started.emit(lap_number)


func _finish_lap() -> void:
	last_lap = lap_time
	var is_best: bool = lap_valid and (best_lap <= 0.0 or lap_time < best_lap)
	if is_best:
		best_lap = lap_time
		_best_frames = _frames.duplicate()
		_save_best()
		_show_flash("NEW BEST  %s" % format_time(lap_time), Color(0.4, 1.0, 0.5))
	elif not lap_valid:
		_show_flash("Lap %s  (invalid)" % format_time(lap_time), Color(1.0, 0.6, 0.3))
	else:
		_show_flash("Lap %s  (+%.3f)" % [format_time(lap_time), lap_time - best_lap], Color.WHITE)
	lap_completed.emit(lap_time, is_best)
	_start_lap()


func _on_car_reset() -> void:
	# The teleport must not count as crossing the line.
	_prev_rel = -1.0
	if reset_invalidates_lap and state == State.RUNNING and lap_valid:
		lap_valid = false
		_show_flash("Lap invalid (car reset)", Color(1.0, 0.6, 0.3))


func _on_car_marshalled() -> void:
	# The lap stays valid (the time lost is the penalty). Crossing the
	# line is still tracked, so a car set down just past it completes the lap.
	pass


func _on_race_restarted() -> void:
	state = State.WAITING
	lap_number = 0
	lap_time = 0.0
	last_lap = 0.0
	lap_valid = true
	has_delta = false
	_prev_rel = -1.0
	_frames = PackedFloat32Array()
	if _ghost != null:
		_ghost.visible = false


func clear_best_lap() -> void:
	best_lap = 0.0
	_best_frames = PackedFloat32Array()
	has_delta = false
	if _ghost != null:
		_ghost.visible = false
	if save_best_lap and FileAccess.file_exists(_save_path()):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_save_path()))
	_show_flash("Best lap cleared", Color.WHITE)


# --- Recording and ghost --------------------------------------------------

func _record_frame() -> void:
	var t: Transform3D = _car.global_transform
	var q: Quaternion = t.basis.get_rotation_quaternion()
	_frames.append_array(PackedFloat32Array([
		lap_time, _progress, t.origin.x, t.origin.y, t.origin.z, q.x, q.y, q.z, q.w
	]))


func _frame_count(frames: PackedFloat32Array) -> int:
	return frames.size() / FRAME_SIZE


func _update_ghost() -> void:
	if _ghost == null or not _ghost.visible or state != State.RUNNING:
		return
	var count: int = _frame_count(_best_frames)
	if count < 2:
		_ghost.visible = false
		return
	while _ghost_index < count - 2 and _best_frames[(_ghost_index + 1) * FRAME_SIZE] <= lap_time:
		_ghost_index += 1
	var i: int = _ghost_index * FRAME_SIZE
	var j: int = i + FRAME_SIZE
	var t0: float = _best_frames[i]
	var t1: float = _best_frames[j]
	if lap_time > _best_frames[(count - 1) * FRAME_SIZE]:
		_ghost.visible = false # the ghost has finished its lap
		return
	var w: float = clampf((lap_time - t0) / maxf(t1 - t0, 0.0001), 0.0, 1.0)
	var p0 := Vector3(_best_frames[i + 2], _best_frames[i + 3], _best_frames[i + 4])
	var p1 := Vector3(_best_frames[j + 2], _best_frames[j + 3], _best_frames[j + 4])
	var q0 := Quaternion(_best_frames[i + 5], _best_frames[i + 6], _best_frames[i + 7], _best_frames[i + 8])
	var q1 := Quaternion(_best_frames[j + 5], _best_frames[j + 6], _best_frames[j + 7], _best_frames[j + 8])
	_ghost.global_transform = Transform3D(Basis(q0.slerp(q1, w)), p0.lerp(p1, w))


func _update_delta() -> void:
	var count: int = _frame_count(_best_frames)
	if count < 2:
		has_delta = false
		return
	# Best lap's time at the furthest point we've reached this lap.
	while _delta_index < count - 1 and _best_frames[_delta_index * FRAME_SIZE + 1] < _progress:
		_delta_index += 1
	delta_to_best = lap_time - _best_frames[_delta_index * FRAME_SIZE]
	has_delta = true


func _build_ghost() -> void:
	_ghost = Node3D.new()
	_ghost.name = "Ghost"
	_ghost.visible = false
	_ghost.top_level = true
	add_child(_ghost)

	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = ghost_color

	var body := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.7, 0.3, 2.0)
	body.mesh = box
	body.material_override = mat
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost.add_child(body)

	var tyre := CylinderMesh.new()
	tyre.top_radius = 0.235
	tyre.bottom_radius = 0.235
	tyre.height = 0.21
	for x in [-0.52, 0.52]:
		for z in [-0.665, 0.665]:
			var wheel := MeshInstance3D.new()
			wheel.mesh = tyre
			wheel.material_override = mat
			wheel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			wheel.transform = Transform3D(
				Basis(Vector3(0, 0, 1), PI * 0.5), Vector3(x, -0.035, z)
			)
			_ghost.add_child(wheel)


# --- Saving ---------------------------------------------------------------

func _save_path() -> String:
	return "user://best_lap_%s.dat" % track_id


func _save_best() -> void:
	if not save_best_lap:
		return
	var file := FileAccess.open(_save_path(), FileAccess.WRITE)
	if file == null:
		return
	file.store_var({
		"version": 1,
		"track_length": _length,
		"time": best_lap,
		"frames": _best_frames,
	})


func _load_best() -> void:
	if not save_best_lap or not FileAccess.file_exists(_save_path()):
		return
	var file := FileAccess.open(_save_path(), FileAccess.READ)
	if file == null:
		return
	var data: Variant = file.get_var()
	if typeof(data) != TYPE_DICTIONARY:
		return
	# Ignore a save from a different version of the track.
	if absf(float(data.get("track_length", 0.0)) - _length) > 1.0:
		return
	best_lap = float(data.get("time", 0.0))
	_best_frames = data.get("frames", PackedFloat32Array())


# --- HUD ------------------------------------------------------------------

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "LapHUD"
	add_child(layer)
	_hud_layer = layer

	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_label.offset_top = 10.0
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 24)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_label)

	_flash = Label.new()
	_flash.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_flash.offset_top = 110.0
	_flash.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_flash.add_theme_font_size_override("font_size", 30)
	_flash.add_theme_color_override("font_outline_color", Color.BLACK)
	_flash.add_theme_constant_override("outline_size", 8)
	_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash.modulate.a = 0.0
	layer.add_child(_flash)


## Shows this timer's text inside another viewport (a split-screen view),
## or back on the main screen when `parent` is null.
func move_hud_to(parent: Node) -> void:
	if _hud_layer == null:
		return
	_hud_layer.reparent(parent if parent != null else self, false)


func _update_hud(delta: float) -> void:
	if _label == null:
		return
	var lines: Array[String] = []
	if state == State.WAITING:
		lines.append("Cross the start line to begin")
	else:
		var head: String = "LAP %d   %s" % [lap_number, format_time(lap_time)]
		if not lap_valid:
			head += "   INVALID"
		elif has_delta:
			head += "   %+.2f" % delta_to_best
		lines.append(head)
	var info: Array[String] = []
	if last_lap > 0.0:
		info.append("Last %s" % format_time(last_lap))
	if best_lap > 0.0:
		info.append("Best %s" % format_time(best_lap))
	if not info.is_empty():
		lines.append("   ".join(info))
	_label.text = "\n".join(lines)

	if _flash_timer > 0.0:
		_flash_timer -= delta
		_flash.modulate.a = clampf(_flash_timer / 0.6, 0.0, 1.0)


func _show_flash(text: String, colour: Color) -> void:
	if _flash == null:
		return
	_flash.text = text
	_flash.add_theme_color_override("font_color", colour)
	_flash.modulate.a = 1.0
	_flash_timer = 2.5


static func format_time(seconds: float) -> String:
	var minutes: int = int(seconds / 60.0)
	return "%d:%06.3f" % [minutes, seconds - minutes * 60.0]
