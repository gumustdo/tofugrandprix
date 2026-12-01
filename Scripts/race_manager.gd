class_name RaceManager
extends Node
## Car reset and race restart, with on-screen buttons.
##
## Reset car (R): puts the car back where it last drove safely - all four
## wheels down, upright and inside the track - facing along the track.
## Pressing it again goes further back. It also happens automatically if
## the car stays flipped over or off the track for a few seconds.
## Restart race (Backspace): puts the car back on the start grid.
##
## Needs a Path3D along the track's centre line (TrackPath) to know what
## "on the track" means and which way the track runs.

signal car_reset
signal race_restarted
## A marshal put the car back (the lap stays valid; it just costs time).
signal car_marshalled

@export var car_path: NodePath = ^"../RCBuggy"
@export var track_path: NodePath = ^"../TrackPath"
## Track marshals. If set, a marshal fetches the car when it is flipped
## or off the track, instead of it jumping back instantly.
@export var marshals_path: NodePath = ^"../Marshals"
## Half the track width (centre line to barrier), metres.
@export var track_half_width: float = 6.5

## Show the on-screen buttons and messages (player 1 only in split screen).
@export var show_ui: bool = true

@export_group("Keys")
@export var reset_car_key: Key = KEY_R
@export var restart_race_key: Key = KEY_BACKSPACE

@export_group("Safe Position")
## How often a safe position is remembered (seconds).
@export var record_interval: float = 0.25
## Reset to where the car was at least this long ago, so it doesn't
## reappear right at the spot where things went wrong.
@export var rewind_time: float = 1.0
## Only remember positions at least this far inside the barriers.
@export var edge_margin: float = 1.0
## The car is dropped from this height above the safe position.
@export var drop_height: float = 0.5

@export_group("Auto Reset")
## Safety net: if the car ever falls below this height (out of the
## world), it is reset straight away.
@export var fall_reset_height: float = -10.0
@export var auto_reset_flipped: bool = true
## Seconds upside down / on its side (and not moving) before recovery.
@export var flipped_time: float = 1.0
@export var auto_reset_off_track: bool = true
## Seconds outside the barriers before recovery.
@export var off_track_time: float = 1.2

@export_group("Marshal Placement")
## Marshals put the car back where it crashed, but never more than this
## far beyond the last point you actually drove to on the track (m).
@export var max_marshal_advance: float = 10.0
## If that spot isn't flat (a ramp, the gap-jump pit, the whoops), look
## this far ahead along the track for flat ground first...
@export var flat_search_forward: float = 25.0
## ...then this far back.
@export var flat_search_back: float = 15.0

var _car: RigidBody3D
var _wheels: RCSuspension
var _track: Path3D
var _start: Transform3D
var _safe_points: Array[Dictionary] = [] # {"pos": Vector3, "time": float}
var _time: float = 0.0
var _record_timer: float = 0.0
var _grounded_time: float = 0.0
var _flipped_timer: float = 0.0
var _off_track_timer: float = 0.0

var _marshals: MarshalManager
var _rescue_in_progress: bool = false

var _toast: Label
var _toast_timer: float = 0.0


func _ready() -> void:
	_car = get_node_or_null(car_path) as RigidBody3D
	_track = get_node_or_null(track_path) as Path3D
	if _car == null:
		push_warning("RaceManager: no car at %s." % car_path)
		return
	_start = _car.global_transform
	_wheels = _car.get_node_or_null("Wheels") as RCSuspension
	_marshals = get_node_or_null(marshals_path) as MarshalManager
	if show_ui:
		_build_ui()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	# Each car's own reset button is read by its controller (R for the
	# WASD keyboard layout); restarting is for everyone, so every race
	# manager restarts its own car and the input is not consumed.
	if key.physical_keycode == restart_race_key:
		restart_race()


func _physics_process(delta: float) -> void:
	if _car == null:
		return
	if _car.has_method("consume_reset_request") and _car.consume_reset_request():
		reset_car()
		return
	_time += delta

	if _car.global_position.y < fall_reset_height:
		reset_car()
		return

	if _rescue_in_progress:
		return # a marshal has the car

	var position: Vector3 = _car.global_position
	var upright: float = _car.global_basis.y.dot(Vector3.UP)
	var track_distance: float = _distance_from_track(position)

	# Remember safe positions: all wheels down for a moment, upright,
	# and well inside the barriers.
	var all_grounded: bool = false
	if _wheels != null and not _wheels.wheels.is_empty():
		all_grounded = _wheels.wheels.all(func(w: RCWheel) -> bool: return w.is_grounded)
	if all_grounded and upright > 0.8:
		_grounded_time += delta
	else:
		_grounded_time = 0.0

	_record_timer += delta
	if (
		_record_timer >= record_interval
		and _grounded_time > 0.3
		and track_distance < track_half_width - edge_margin
	):
		_record_timer = 0.0
		_safe_points.append({"pos": position, "time": _time})
		if _safe_points.size() > 80:
			_safe_points.pop_front()

	# Automatic resets
	var slow: bool = _car.linear_velocity.length() < 1.5
	if upright < 0.3 and slow:
		_flipped_timer += delta
	else:
		_flipped_timer = 0.0
	if auto_reset_flipped and _flipped_timer > flipped_time:
		_auto_recover("Marshal!")

	if track_distance > track_half_width + 2.0:
		_off_track_timer += delta
	else:
		_off_track_timer = 0.0
	if auto_reset_off_track and _off_track_timer > off_track_time:
		_auto_recover("Marshal!")


func _process(delta: float) -> void:
	if _toast != null and _toast_timer > 0.0:
		_toast_timer -= delta
		_toast.modulate.a = clampf(_toast_timer / 0.5, 0.0, 1.0)


func _auto_recover(message: String) -> void:
	_flipped_timer = 0.0
	_off_track_timer = 0.0
	if _marshals != null and _marshals.request_rescue(_car, self):
		_rescue_in_progress = true
		_show_toast(message)
	else:
		reset_car()


## Back to the last safe spot on the track. Repeated presses go further back.
func reset_car() -> void:
	if _car == null:
		return
	_cancel_rescue()
	_teleport(take_safe_transform())
	_show_toast("Car reset")
	car_reset.emit()


## The last safe spot (upright, facing along the track), used by resets and
## marshals. Forgets it and anything newer, so the next one is further back.
func take_safe_transform() -> Transform3D:
	var pick: int = -1
	for i in range(_safe_points.size() - 1, -1, -1):
		if _time - float(_safe_points[i]["time"]) >= rewind_time:
			pick = i
			break
	if pick == -1 and not _safe_points.is_empty():
		pick = 0
	if pick == -1:
		return _start

	var spot: Vector3 = _safe_points[pick]["pos"]
	# Forget everything after it, so the next press goes further back.
	_safe_points.resize(pick)

	var forward: Vector3 = _track_direction(spot)
	return _facing(spot + Vector3.UP * drop_height, forward)


## Where a marshal should put the car back: the track centre at the point
## closest to where it crashed (capped just beyond the last place you
## actually drove to, so crashes can't be shortcuts), on flat ground,
## facing along the track.
func get_recovery_transform(crash_position: Vector3) -> Transform3D:
	if _track == null or _track.curve == null or _track.curve.point_count < 2:
		return take_safe_transform()
	var curve: Curve3D = _track.curve
	var length: float = curve.get_baked_length()
	var target: float = curve.get_closest_offset(_track.to_local(crash_position))

	if not _safe_points.is_empty():
		var last_safe: Vector3 = _safe_points[_safe_points.size() - 1]["pos"]
		var safe_offset: float = curve.get_closest_offset(_track.to_local(last_safe))
		var ahead: float = fposmod(target - safe_offset + length * 0.5, length) - length * 0.5
		target = safe_offset + clampf(ahead, 0.0, max_marshal_advance)

	var step: float = 1.0
	var d: float = 0.0
	while d <= flat_search_forward:
		var spot: Variant = _flat_spot(fposmod(target + d, length))
		if spot != null:
			return spot
		d += step
	d = step
	while d <= flat_search_back:
		var spot: Variant = _flat_spot(fposmod(target - d, length))
		if spot != null:
			return spot
		d += step
	return _spot_at(fposmod(target, length), 0.5)


## A placement on the track centre at `offset`, or null if the ground
## under the car's footprint there isn't flat, low ground.
func _flat_spot(offset: float) -> Variant:
	var centre: Vector3 = _track.to_global(_track.curve.sample_baked(offset))
	var forward: Vector3 = _track_direction(centre)
	forward.y = 0.0
	forward = forward.normalized()
	var right: Vector3 = forward.cross(Vector3.UP)
	var space := _car.get_world_3d().direct_space_state
	var lowest: float = INF
	var highest: float = -INF
	for corner in [Vector2(0, 0), Vector2(-0.6, -1.1), Vector2(0.6, -1.1), Vector2(-0.6, 1.1), Vector2(0.6, 1.1)]:
		var p: Vector3 = centre + right * corner.x + forward * corner.y
		var query := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 20.0, p - Vector3.UP * 20.0)
		query.exclude = [_car.get_rid()]
		var hit: Dictionary = space.intersect_ray(query)
		if hit.is_empty():
			return null
		lowest = minf(lowest, hit["position"].y)
		highest = maxf(highest, hit["position"].y)
	if highest - lowest > 0.12 or highest > 0.25:
		return null
	return _facing(Vector3(centre.x, highest + 0.45, centre.z), forward)


func _spot_at(offset: float, lift: float) -> Transform3D:
	var centre: Vector3 = _track.to_global(_track.curve.sample_baked(offset))
	return _facing(centre + Vector3.UP * lift, _track_direction(centre))


## Called by a marshal when it sets the car down.
func place_car(target: Transform3D) -> void:
	if _car == null:
		return
	_rescue_in_progress = false
	_teleport(target)
	_show_toast("Back on track")
	car_marshalled.emit()


func _cancel_rescue() -> void:
	if _rescue_in_progress and _marshals != null:
		_marshals.cancel_rescue(_car)
	_rescue_in_progress = false


func get_start_transform() -> Transform3D:
	return _start


## Where restart_race puts the car (its slot on the start grid).
func set_start_transform(target: Transform3D) -> void:
	_start = target


## Back to the start grid.
func restart_race() -> void:
	if _car == null:
		return
	_cancel_rescue()
	_safe_points.clear()
	_time = 0.0
	_teleport(_start)
	_show_toast("Race restarted")
	race_restarted.emit()


# --- Helpers -------------------------------------------------------------

func _teleport(target: Transform3D) -> void:
	_car.freeze = false # a marshal may have been carrying it
	var rid: RID = _car.get_rid()
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, target)
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
	PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
	_car.global_transform = target
	_car.linear_velocity = Vector3.ZERO
	_car.angular_velocity = Vector3.ZERO
	_car.reset_physics_interpolation()
	if _car.has_method("reset_state"):
		_car.reset_state()
	_grounded_time = 0.0
	_flipped_timer = 0.0
	_off_track_timer = 0.0
	_record_timer = 0.0


## Upright transform at `origin`, car nose (-Z) pointing along `forward`.
func _facing(origin: Vector3, forward: Vector3) -> Transform3D:
	forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = -_car.global_basis.z
		forward.y = 0.0
	if forward.length_squared() < 0.0001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var back: Vector3 = -forward
	var right: Vector3 = Vector3.UP.cross(back)
	return Transform3D(Basis(right, Vector3.UP, back), origin)


func _distance_from_track(world_pos: Vector3) -> float:
	if _track == null or _track.curve == null or _track.curve.point_count < 2:
		return 0.0
	var local: Vector3 = _track.to_local(world_pos)
	var closest: Vector3 = _track.curve.get_closest_point(local)
	var offset: Vector3 = _track.to_global(closest) - world_pos
	offset.y = 0.0
	return offset.length()


## Direction the track runs at the point nearest `world_pos`.
func _track_direction(world_pos: Vector3) -> Vector3:
	if _track == null or _track.curve == null or _track.curve.point_count < 2:
		return -_car.global_basis.z
	var curve: Curve3D = _track.curve
	var length: float = curve.get_baked_length()
	var offset: float = curve.get_closest_offset(_track.to_local(world_pos))
	var a: Vector3 = _track.to_global(curve.sample_baked(offset))
	var b: Vector3 = _track.to_global(curve.sample_baked(fmod(offset + 1.0, length)))
	return b - a


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "RaceUI"
	add_child(layer)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_TOP_LEFT)
	for side in ["left", "top"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	layer.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	margin.add_child(row)

	var reset_button := Button.new()
	reset_button.text = "Reset car  [%s]" % OS.get_keycode_string(reset_car_key)
	reset_button.focus_mode = Control.FOCUS_NONE # keep keys for driving
	reset_button.pressed.connect(reset_car)
	row.add_child(reset_button)

	var restart_button := Button.new()
	restart_button.text = "Restart race  [%s]" % OS.get_keycode_string(restart_race_key)
	restart_button.focus_mode = Control.FOCUS_NONE
	restart_button.pressed.connect(restart_race)
	row.add_child(restart_button)

	_toast = Label.new()
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.position.y = 60.0
	_toast.add_theme_font_size_override("font_size", 28)
	_toast.add_theme_color_override("font_outline_color", Color.BLACK)
	_toast.add_theme_constant_override("outline_size", 6)
	_toast.modulate.a = 0.0
	layer.add_child(_toast)


func _show_toast(text: String) -> void:
	if _toast == null:
		return
	_toast.text = text
	_toast.reset_size()
	_toast.position.x = (_toast.get_viewport_rect().size.x - _toast.size.x) * 0.5
	_toast_timer = 1.5
	_toast.modulate.a = 1.0
