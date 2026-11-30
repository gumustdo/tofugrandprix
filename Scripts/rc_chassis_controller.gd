class_name RCCarController
extends RigidBody3D
## Reads the player's input and tells the drivetrain what to do.
## Each car reads its own control scheme (keyboard layout or gamepad),
## so up to four players can drive at once.
## The wheels (rc_suspension.gd on the Wheels node) turn this into motor
## torque through the differentials, brakes and steering, and the tyres
## push the car only while they touch the ground.

enum ControlScheme {
	KEYBOARD_WASD, KEYBOARD_ARROWS, KEYBOARD_IJKL,
	GAMEPAD_1, GAMEPAD_2, GAMEPAD_3, GAMEPAD_4,
}
const SCHEME_NAMES: Array[String] = [
	"Keyboard WASD (reset R)", "Keyboard Arrows (reset Enter)",
	"Keyboard IJKL (reset U)", "Gamepad 1", "Gamepad 2", "Gamepad 3", "Gamepad 4",
]

@export_group("Player")
## Which keys / gamepad drive this car. Gamepads: right trigger or A =
## throttle, left trigger or B = brake/reverse, left stick or d-pad =
## steer, Y = reset car.
@export var control_scheme: ControlScheme = ControlScheme.KEYBOARD_WASD
## Body colour. Fully transparent = keep the colour from the scene.
@export var body_color: Color = Color(0, 0, 0, 0):
	set(value):
		body_color = value
		_apply_body_color()
## Gamepad stick deadzone.
@export var stick_deadzone: float = 0.15

@export_group("Motor")
## Defaults match a race-geared 1/8 competition buggy (~70 km/h, ~1 g
## launch and braking), scaled to this game world: the world is ~4x real
## size with real gravity, so speeds are x2 (sqrt 4) and accelerations
## are the same as real. That keeps jumps and handling true to scale.
## Full-throttle push, in m/s^2 (11 = 1.1 g).
@export var acceleration: float = 11.0
## Motor's no-load speed (m/s). With drag the car tops out a little
## lower: 41 gives ~39.5 m/s, i.e. ~70 km/h for a real 1/8 buggy.
@export var max_speed: float = 41.0
@export var reverse_speed: float = 5.0
## Braking, in m/s^2 (10 = ~1 g).
@export var braking_strength: float = 10.0

@export_group("Reverse")
@export var reverse_acceleration: float = 6.0
@export var direction_threshold: float = 0.2

@export_group("Steering Servo")
## Maximum steering throw each side (degrees), like servo end points.
@export var steering_angle_deg: float = 28.0
## Servo speed: seconds per 60 degrees (no load). Lower = faster.
## Default = a 1/8 competition servo (~0.10 s/60 deg at 7.4 V) scaled to
## this world: time runs x2 here (see Motor), so 0.10 becomes 0.20.
@export var servo_speed: float = 0.20
## Servo strength (kg cm). The front tyres push the wheels back toward
## straight; a weak servo slows down under that load and can't hold full
## lock when grip is high. Default = a ~39 kg cm competition servo, x4
## because the steering levers in this world are 4x longer.
@export var servo_torque_kgcm: float = 156.0
## Softens the centre of the stick: 0 = linear, 1 = very soft.
@export_range(0.0, 1.0) var steering_expo: float = 0.2
## Steering trim (degrees, positive = left), like a transmitter trim.
@export var steering_trim_deg: float = 0.0
## Steering throw at and above high_speed_reference ("dual rate").
@export var high_speed_steering_angle_deg: float = 12.0
@export var high_speed_reference: float = 13.0

@onready var wheels: RCSuspension = $Wheels

var _servo_angle: float = 0.0 # radians, positive = left
var _reset_held: bool = false
var _reset_requested: bool = false

# Driver inputs this frame, read by the telemetry HUD.
var throttle_input: float = 0.0
var brake_input: float = 0.0
var steer_input: float = 0.0

# Read by rc_servo_sound.gd
var servo_motion: float = 0.0 # 0..1, fraction of the servo's no-load speed
var servo_load: float = 0.0 # 0 = free, 1 = stalled by the tyres


func _ready() -> void:
	add_to_group("rc_cars")
	_apply_body_color()


func _physics_process(delta: float) -> void:
	var controls: Vector3 = _read_controls()
	var throttle: float = controls.x
	var brake: float = controls.y
	var steering: float = controls.z

	var forward_speed: float = linear_velocity.dot(-global_basis.z)
	throttle_input = throttle
	brake_input = brake
	steer_input = steering

	var drive_force: float = 0.0
	var brake_force: float = 0.0
	var speed_limit: float = max_speed

	# Forward acceleration (the motor fades out near max_speed by itself)
	if throttle > 0.0:
		drive_force = acceleration * mass * throttle

	elif brake > 0.0:
		# Brake while moving forward
		if forward_speed > direction_threshold:
			brake_force = braking_strength * mass * brake

		# Reverse after vehicle has nearly stopped
		else:
			drive_force = -reverse_acceleration * mass * brake
			speed_limit = reverse_speed

	wheels.drive_force = drive_force
	wheels.brake_force = brake_force
	wheels.speed_limit = speed_limit
	wheels.max_drive_force = acceleration * mass
	wheels.steer_angle = _update_servo(steering, forward_speed, delta)
	wheels.air_pitch_input = throttle - brake



## Throttle (x), brake (y) and steering (z, + = left) for this car's
## control scheme. Also notices the reset button.
func _read_controls() -> Vector3:
	var throttle: float = 0.0
	var brake: float = 0.0
	var steer: float = 0.0
	var reset: bool = false
	match control_scheme:
		ControlScheme.KEYBOARD_WASD:
			# Uses the project's input actions, so they can be remapped.
			throttle = Input.get_action_strength("accelerate")
			brake = Input.get_action_strength("brake")
			steer = Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
			reset = Input.is_physical_key_pressed(KEY_R)
		ControlScheme.KEYBOARD_ARROWS:
			throttle = 1.0 if Input.is_physical_key_pressed(KEY_UP) else 0.0
			brake = 1.0 if Input.is_physical_key_pressed(KEY_DOWN) else 0.0
			steer = _key_axis(KEY_LEFT, KEY_RIGHT)
			reset = Input.is_physical_key_pressed(KEY_ENTER) or Input.is_physical_key_pressed(KEY_KP_ENTER)
		ControlScheme.KEYBOARD_IJKL:
			throttle = 1.0 if Input.is_physical_key_pressed(KEY_I) else 0.0
			brake = 1.0 if Input.is_physical_key_pressed(KEY_K) else 0.0
			steer = _key_axis(KEY_J, KEY_L)
			reset = Input.is_physical_key_pressed(KEY_U)
		_:
			var device: int = control_scheme - ControlScheme.GAMEPAD_1
			throttle = maxf(
				Input.get_joy_axis(device, JOY_AXIS_TRIGGER_RIGHT),
				1.0 if Input.is_joy_button_pressed(device, JOY_BUTTON_A) else 0.0
			)
			brake = maxf(
				Input.get_joy_axis(device, JOY_AXIS_TRIGGER_LEFT),
				1.0 if Input.is_joy_button_pressed(device, JOY_BUTTON_B) else 0.0
			)
			var stick: float = Input.get_joy_axis(device, JOY_AXIS_LEFT_X)
			if absf(stick) < stick_deadzone:
				stick = 0.0
			else:
				stick = signf(stick) * (absf(stick) - stick_deadzone) / (1.0 - stick_deadzone)
			if Input.is_joy_button_pressed(device, JOY_BUTTON_DPAD_LEFT):
				stick = -1.0
			elif Input.is_joy_button_pressed(device, JOY_BUTTON_DPAD_RIGHT):
				stick = 1.0
			steer = -stick
			reset = Input.is_joy_button_pressed(device, JOY_BUTTON_Y)

	if reset and not _reset_held:
		_reset_requested = true
	_reset_held = reset
	return Vector3(clampf(throttle, 0.0, 1.0), clampf(brake, 0.0, 1.0), clampf(steer, -1.0, 1.0))


func _key_axis(left: Key, right: Key) -> float:
	var value: float = 0.0
	if Input.is_physical_key_pressed(left):
		value += 1.0
	if Input.is_physical_key_pressed(right):
		value -= 1.0
	return value


## True once each time this car's reset button is pressed.
func consume_reset_request() -> bool:
	var requested: bool = _reset_requested
	_reset_requested = false
	return requested


func _apply_body_color() -> void:
	if body_color.a <= 0.0 or not is_inside_tree():
		return
	var chassis := get_node_or_null("Chassis") as MeshInstance3D
	if chassis == null:
		return
	var mat := chassis.material_override as StandardMaterial3D
	mat = mat.duplicate() if mat != null else StandardMaterial3D.new()
	mat.albedo_color = body_color
	chassis.material_override = mat


## Clears motion state after the car is teleported (race manager reset).
func reset_state() -> void:
	_servo_angle = 0.0
	servo_motion = 0.0
	servo_load = 0.0
	if wheels != null:
		wheels.reset_state()

func _update_servo(stick: float, forward_speed: float, delta: float) -> float:
	# Expo curve on the stick, like a transmitter.
	stick = clampf(stick, -1.0, 1.0)
	stick = lerpf(stick, stick * stick * stick, steering_expo)

	# Less throw at speed so the car is not twitchy.
	var speed_t: float = clampf(
		absf(forward_speed) / maxf(high_speed_reference, 0.1), 0.0, 1.0
	)
	var throw: float = deg_to_rad(
		lerpf(steering_angle_deg, high_speed_steering_angle_deg, speed_t)
	)
	var trim: float = deg_to_rad(steering_trim_deg)
	var target: float = clampf(stick * throw + trim, -throw + trim, throw + trim)

	# Servo speed and strength. Load is the tyres' straightening torque
	# as a fraction of what the servo can deliver (1 = stall).
	var no_load_rate: float = deg_to_rad(60.0) / maxf(servo_speed, 0.01)
	var servo_torque: float = maxf(servo_torque_kgcm, 0.1) * 0.0981 # N m
	var load_ratio: float = wheels.steering_load_torque / servo_torque

	# Moving away from centre means working against the tyres.
	var from_trim: float = _servo_angle - trim
	var moving_out: bool = is_zero_approx(from_trim) or (
		absf(target - trim) > absf(from_trim)
		and signf(target - trim) == signf(from_trim)
	)
	var rate: float = no_load_rate
	if moving_out:
		# Real servos slow down roughly linearly with load.
		rate *= clampf(1.0 - load_ratio, 0.0, 1.0)

	var previous_angle: float = _servo_angle
	_servo_angle = move_toward(_servo_angle, target, rate * delta)

	# Overloaded: the tyres push the wheels back toward straight.
	if load_ratio > 1.0:
		_servo_angle = move_toward(
			_servo_angle, trim, (load_ratio - 1.0) * no_load_rate * delta
		)

	servo_motion = clampf(
		absf(_servo_angle - previous_angle) / (no_load_rate * delta), 0.0, 1.0
	)
	# Only count load while the servo is actually holding a steering angle.
	servo_load = clampf(load_ratio, 0.0, 1.5) if absf(target - trim) > 0.01 else 0.0

	return _servo_angle
