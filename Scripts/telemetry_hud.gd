class_name TelemetryHUD
extends Control
## Live telemetry panel for the RC buggy. Press T to show / hide.
##
## Left:   top view of the car. Each tyre's circle grows with the load on
##         it (weight transfer); its colour shows how much of its grip is
##         being used: green = plenty left, yellow = near the limit,
##         red = sliding. Grey = in the air.
## Middle: G-G diagram - the car's acceleration (braking up,
##         accelerating down, turning left / right) with a short trail.
## Right:  driver inputs, speed, motor load, slide angle, and the
##         front/rear and left/right weight split.

@export var car_path: NodePath = ^"../../RCBuggy"
@export var toggle_key: Key = KEY_T
## Largest acceleration the G-G diagram shows (g).
@export var gg_range: float = 2.0

const PANEL_SIZE := Vector2(470, 210)
const TRAIL_LENGTH := 45

var _car: RigidBody3D
var _wheels: RCSuspension
var _trail: Array[Vector2] = []
var _font: Font


func _ready() -> void:
	_car = get_node_or_null(car_path) as RigidBody3D
	if _car != null:
		_wheels = _car.get_node_or_null("Wheels") as RCSuspension
	_font = ThemeDB.fallback_font
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	size = PANEL_SIZE
	position = Vector2(16, get_viewport_rect().size.y - PANEL_SIZE.y - 16)
	get_viewport().size_changed.connect(_on_viewport_resized)


func _on_viewport_resized() -> void:
	position = Vector2(16, get_viewport_rect().size.y - PANEL_SIZE.y - 16)


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == toggle_key:
		visible = not visible


func _process(_delta: float) -> void:
	# Stay in the bottom-left corner of whichever view this HUD is in
	# (it may be moved into a split-screen view).
	position = Vector2(16, get_viewport_rect().size.y - PANEL_SIZE.y - 16)
	if _wheels == null:
		return
	_trail.append(Vector2(_wheels.lateral_g, _wheels.longitudinal_g))
	if _trail.size() > TRAIL_LENGTH:
		_trail.pop_front()
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, PANEL_SIZE), Color(0, 0, 0, 0.55))
	if _wheels == null or _car == null:
		_text(Vector2(12, 24), "No car found", Color.WHITE)
		return
	_draw_car(Rect2(8, 8, 130, PANEL_SIZE.y - 16))
	_draw_gg(Rect2(146, 8, 150, PANEL_SIZE.y - 16))
	_draw_readouts(Rect2(304, 8, PANEL_SIZE.x - 312, PANEL_SIZE.y - 16))


# --- Car top view with tyre loads ---------------------------------------

func _draw_car(area: Rect2) -> void:
	_text(area.position + Vector2(2, 12), "TYRE LOAD / GRIP", Color(1, 1, 1, 0.7), 11)
	var center: Vector2 = area.get_center() + Vector2(0, 6)
	var body := Rect2(center - Vector2(22, 52), Vector2(44, 104))
	draw_rect(body, Color(0.85, 0.1, 0.12, 0.9))
	draw_line(center + Vector2(0, -52), center + Vector2(0, -62), Color.WHITE, 2.0) # nose

	var static_load: float = _car.mass * 9.81 / 4.0
	var corners := {
		_wheels.front_axle[0]: center + Vector2(-38, -40),
		_wheels.front_axle[1]: center + Vector2(38, -40),
		_wheels.rear_axle[0]: center + Vector2(-38, 40),
		_wheels.rear_axle[1]: center + Vector2(38, 40),
	} if _wheels.front_axle.size() == 2 and _wheels.rear_axle.size() == 2 else {}

	for wheel in corners:
		var pos: Vector2 = corners[wheel]
		var load_ratio: float = wheel.load_force / maxf(static_load, 0.001)
		var radius: float = clampf(14.0 * sqrt(load_ratio), 3.0, 30.0)
		var colour: Color = _grip_colour(wheel)
		draw_circle(pos, radius, Color(colour, 0.35))
		draw_arc(pos, 14.0, 0.0, TAU, 32, Color(1, 1, 1, 0.25), 1.0) # static load
		draw_rect(Rect2(pos - Vector2(6, 11), Vector2(12, 22)), colour)
		var label: String = "%d%%" % roundi(load_ratio * 25.0) if wheel.is_grounded else "air"
		_text(pos + Vector2(-14, 34 if pos.y > center.y else -22), label, Color.WHITE, 11)


func _grip_colour(wheel: RCWheel) -> Color:
	if not wheel.is_grounded:
		return Color(0.5, 0.5, 0.5)
	if wheel.is_sliding:
		return Color(1.0, 0.2, 0.15)
	var use: float = clampf(wheel.grip_usage, 0.0, 1.0)
	if use < 0.6:
		return Color(0.2, 0.85, 0.3).lerp(Color(1.0, 0.85, 0.1), use / 0.6)
	return Color(1.0, 0.85, 0.1).lerp(Color(1.0, 0.45, 0.1), (use - 0.6) / 0.4)


# --- G-G diagram ----------------------------------------------------------

func _draw_gg(area: Rect2) -> void:
	_text(area.position + Vector2(2, 12), "G-G", Color(1, 1, 1, 0.7), 11)
	var center: Vector2 = area.get_center() + Vector2(0, 8)
	var radius: float = minf(area.size.x, area.size.y - 24) * 0.5
	var ring_step: float = 0.5
	var g: float = ring_step
	while g <= gg_range + 0.001:
		var r: float = radius * g / gg_range
		draw_arc(center, r, 0.0, TAU, 48, Color(1, 1, 1, 0.2 if g != 1.0 else 0.45), 1.0)
		g += ring_step
	draw_line(center - Vector2(radius, 0), center + Vector2(radius, 0), Color(1, 1, 1, 0.15))
	draw_line(center - Vector2(0, radius), center + Vector2(0, radius), Color(1, 1, 1, 0.15))
	_text(center + Vector2(-12, -radius - 2), "brake", Color(1, 1, 1, 0.45), 9)
	_text(center + Vector2(-10, radius + 10), "accel", Color(1, 1, 1, 0.45), 9)

	# Screen up = braking, down = accelerating, left / right = turning.
	var points := PackedVector2Array()
	for sample in _trail:
		points.append(center + _gg_offset(sample, radius))
	if points.size() > 1:
		draw_polyline(points, Color(0.3, 0.8, 1.0, 0.5), 1.5)
	if not _trail.is_empty():
		draw_circle(center + _gg_offset(_trail[-1], radius), 4.0, Color(0.3, 0.8, 1.0))
		var now: Vector2 = _trail[-1]
		_text(center + Vector2(-radius, radius + 22),
			"%.2f g" % now.length(), Color.WHITE, 11)


func _gg_offset(sample: Vector2, radius: float) -> Vector2:
	var v := Vector2(sample.x, sample.y) / gg_range
	if v.length() > 1.0:
		v = v.normalized()
	return Vector2(v.x, v.y) * radius


# --- Bars and numbers -----------------------------------------------------

func _draw_readouts(area: Rect2) -> void:
	var x: float = area.position.x
	var y: float = area.position.y + 12
	var w: float = area.size.x

	var throttle: float = _car.get("throttle_input") if _car.get("throttle_input") != null else 0.0
	var brake: float = _car.get("brake_input") if _car.get("brake_input") != null else 0.0
	var steer: float = _car.get("steer_input") if _car.get("steer_input") != null else 0.0
	var speed: float = _car.linear_velocity.length()

	_text(Vector2(x, y), "%.1f m/s" % speed, Color.WHITE, 16)
	y += 14
	y = _bar(x, y, w, "Throttle", throttle, Color(0.3, 0.9, 0.35))
	y = _bar(x, y, w, "Brake", brake, Color(1.0, 0.3, 0.25))
	y = _centre_bar(x, y, w, "Steer", -steer, Color(0.4, 0.7, 1.0))
	y = _bar(x, y, w, "Motor load", _wheels.motor_load, Color(1.0, 0.7, 0.2))
	y = _centre_bar(x, y, w, "Slide %d°" % roundi(rad_to_deg(_wheels.slide_angle)),
		clampf(-_wheels.slide_angle / deg_to_rad(45.0), -1.0, 1.0),
		Color(1.0, 0.3, 0.25) if _wheels.is_power_sliding else Color(0.8, 0.8, 0.8))

	var split: Vector2 = _wheels.get_load_split()
	y += 4
	_text(Vector2(x, y), "Front %d%% / Rear %d%%" % [roundi(split.x * 100), roundi(100 - split.x * 100)], Color.WHITE, 11)
	y += 14
	_text(Vector2(x, y), "Left %d%% / Right %d%%" % [roundi(split.y * 100), roundi(100 - split.y * 100)], Color.WHITE, 11)
	var aero := _car.get_node_or_null("RearWing")
	if aero != null and aero.get("downforce") != null:
		y += 14
		_text(Vector2(x, y), "Downforce %.1f N (+%d%%)" % [float(aero.get("downforce")), roundi(float(aero.get("downforce_ratio")) * 100.0)],
			Color(0.6, 0.85, 1.0), 11)


func _bar(x: float, y: float, w: float, label: String, value: float, colour: Color) -> float:
	_text(Vector2(x, y + 9), label, Color(1, 1, 1, 0.75), 10)
	var bar := Rect2(x + 62, y, w - 62, 10)
	draw_rect(bar, Color(1, 1, 1, 0.12))
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * clampf(value, 0.0, 1.0), bar.size.y)), colour)
	return y + 15


func _centre_bar(x: float, y: float, w: float, label: String, value: float, colour: Color) -> float:
	_text(Vector2(x, y + 9), label, Color(1, 1, 1, 0.75), 10)
	var bar := Rect2(x + 62, y, w - 62, 10)
	draw_rect(bar, Color(1, 1, 1, 0.12))
	var mid: float = bar.position.x + bar.size.x * 0.5
	var length: float = bar.size.x * 0.5 * clampf(value, -1.0, 1.0)
	draw_rect(Rect2(minf(mid, mid + length), y, absf(length), 10), colour)
	draw_line(Vector2(mid, y - 1), Vector2(mid, y + 11), Color(1, 1, 1, 0.5))
	return y + 15


func _text(pos: Vector2, text: String, colour: Color, font_size: int = 12) -> void:
	draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, colour)
