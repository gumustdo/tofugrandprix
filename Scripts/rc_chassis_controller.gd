extends RigidBody3D
## Reads the player's input and tells the drivetrain what to do.
## The wheels (rc_suspension.gd on the Wheels node) turn this into motor
## torque through the differentials, brakes and steering, and the tyres
## push the car only while they touch the ground.

@export_group("Motor")
@export var acceleration: float = 12.0
@export var max_speed: float = 12.0
@export var reverse_speed: float = 5.0
@export var braking_strength: float = 8.0

@export_group("Reverse")
@export var reverse_acceleration: float = 6.0
@export var direction_threshold: float = 0.2

@export_group("Steering Servo")
## Maximum steering throw each side (degrees), like servo end points.
@export var steering_angle_deg: float = 28.0
## Servo speed from its spec sheet: seconds per 60 degrees (no load).
## Lower = faster. Typical 1/8 servos: 0.06 - 0.12.
@export var servo_speed: float = 0.10
## Servo strength from its spec sheet (kg cm). The front tyres push the
## wheels back toward straight; a weak servo slows down under that load
## and can't hold full lock when grip is high.
@export var servo_torque_kgcm: float = 20.0
## Softens the centre of the stick: 0 = linear, 1 = very soft.
@export_range(0.0, 1.0) var steering_expo: float = 0.2
## Steering trim (degrees, positive = left), like a transmitter trim.
@export var steering_trim_deg: float = 0.0
## Steering throw at and above high_speed_reference ("dual rate").
@export var high_speed_steering_angle_deg: float = 12.0
@export var high_speed_reference: float = 13.0

@onready var wheels: RCSuspension = $Wheels

var _servo_angle: float = 0.0 # radians, positive = left

# Driver inputs this frame, read by the telemetry HUD.
var throttle_input: float = 0.0
var brake_input: float = 0.0
var steer_input: float = 0.0

# Read by rc_servo_sound.gd
var servo_motion: float = 0.0 # 0..1, fraction of the servo's no-load speed
var servo_load: float = 0.0 # 0 = free, 1 = stalled by the tyres


func _physics_process(delta: float) -> void:
	var throttle: float = Input.get_action_strength("accelerate")
	var brake: float = Input.get_action_strength("brake")
	var steering: float = (
		Input.get_action_strength("steer_left")
		- Input.get_action_strength("steer_right")
	)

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
