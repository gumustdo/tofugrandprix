class_name RCSuspension
extends Node3D
## Raycast wheel physics and 4WD drivetrain for the RC buggy.
##
## Every RCWheel child gets a spring/damper and a tire. Each wheel has its
## own spin speed: the motor turns the wheels through a centre, front and
## rear differential (like a real 1/8 buggy), and the tire pushes the car
## according to the difference between wheel speed and ground speed.
##
## The chassis controller sets drive_force, brake_force, speed_limit and
## steer_angle every physics frame.

enum DiffType { OPEN, VISCOUS, LOCKED }

@export_group("Suspension")
@export var spring_strength: float = 100.0
@export var damping: float = 10.0
@export var rest_length: float = 0.45

@export_group("Tire Grip")
@export var lateral_grip: float = 20.0
## Grip limit = tire load x this. Around 1.0 is road tyre, RC rubber is higher.
@export var friction_coefficient: float = 1.4
## How hard the tire pulls wheel speed and ground speed together (0..1).
@export_range(0.05, 1.0) var tire_stiffness: float = 0.8
## Drag on each tire while rolling (N per m/s). Kept low so the car can
## reach 1/8-buggy speeds; loose surfaces add their own drag.
@export var rolling_resistance: float = 0.03
## Rear tyre grip relative to the front (buggies run wider rear tyres).
## Above 1 keeps the rear planted so the car is stable at the limit.
@export_range(0.8, 1.4) var rear_grip_factor: float = 1.1

@export_group("Weight Transfer")
## Centre of mass height relative to the chassis centre (metres).
## Lower = less weight transfer and harder to roll over.
@export var center_of_mass_height: float = -0.12:
	set(value):
		center_of_mass_height = value
		_apply_center_of_mass()
## Centre of mass position toward the rear (metres, + = rear). Moves the
## static weight balance: more rear = more rear grip, less front.
@export var center_of_mass_rearward: float = 0.05:
	set(value):
		center_of_mass_rearward = value
		_apply_center_of_mass()
## How much accelerating / braking shifts weight between the axles
## (squat and dive). 1 = full transfer for this tall chassis; 0.45
## matches the low centre of gravity of a real 1/8 buggy. 0 = none.
@export_range(0.0, 1.5) var pitch_transfer: float = 0.45
## How much cornering shifts weight to the outside wheels (body roll).
## 1 = physically correct, 0 = none.
@export_range(0.0, 1.5) var roll_transfer: float = 1.0
## Anti-roll bar stiffness per axle (N per metre of left/right suspension
## difference). They resist body roll and move load between the two
## wheels of an axle: a stiffer front gives more understeer, a stiffer
## rear more oversteer.
@export var front_anti_roll: float = 30.0
@export var rear_anti_roll: float = 20.0

@export_group("Steering")
## Pneumatic trail: how far behind the contact centre the front tyres'
## side force acts. Side force x trail = torque pushing the wheels back
## to straight, which the steering servo must fight.
@export var tire_trail: float = 0.05

@export_group("Drivetrain")
## Spin inertia of one wheel + tyre (kg m^2). Lower = spins up faster.
@export var wheel_inertia: float = 0.015
## Full motor torque up to this fraction of the speed limit, then it fades.
@export_range(0.0, 0.99) var full_power_until: float = 0.7
## Small friction in the wheel bearings (N m per rad/s).
@export var bearing_drag: float = 0.003
## Share of braking on the front wheels. Over 0.5 keeps the rear from
## locking and swinging round when braking into a corner.
@export_range(0.0, 1.0) var brake_front_bias: float = 0.65

@export_group("Differentials")
## Torque share sent to the rear axle by the centre diff (0.5 = even).
@export_range(0.0, 1.0) var rear_torque_bias: float = 0.5
## OPEN: left and right turn freely (power escapes to the wheel with
## least grip). VISCOUS: like silicone oil in a real RC diff, resists
## speed differences; higher viscosity = closer to locked. LOCKED: spool.
@export var front_diff: DiffType = DiffType.VISCOUS
@export var front_viscosity: float = 3.0
@export var center_diff: DiffType = DiffType.VISCOUS
## Softer centre lets the front wheels turn faster than the rears in a
## corner (they run a wider arc); too stiff and the fronts scrub = understeer.
@export var center_viscosity: float = 5.0
@export var rear_diff: DiffType = DiffType.VISCOUS
@export var rear_viscosity: float = 3.0

@export_group("Air Control")
## Real physics: spinning the wheels up/down in the air twists the chassis
## the other way (throttle = nose up, brake/reverse = nose down).
## 1 = physically correct with wheel_inertia, higher exaggerates it.
@export var air_reaction_scale: float = 1.0
## Extra arcade torque (N m) while all wheels are airborne and the
## throttle / brake is held, so pitch keeps responding after the wheels
## reach full speed.
@export var air_pitch_torque: float = 2.0
## The assist stops pushing above this pitch rate (rad/s).
@export var max_air_pitch_rate: float = 4.0

@export_group("Power Slide")
## Grip while a tyre is sliding, as a fraction of its gripping grip.
## Below 1 a tyre that breaks loose stays loose until you lift or
## countersteer, which is what makes slides holdable. 1 = no slides.
@export_range(0.4, 1.0) var sliding_friction_ratio: float = 0.92
## Same for the steering (front) tyres. Kept higher so front tyres
## scrubbing at big steering angles still grip, instead of the car
## ploughing straight on (understeer).
@export_range(0.4, 1.0) var front_sliding_friction_ratio: float = 0.88
## Under throttle while steering, the centre diff sends up to this share
## of torque to the rear (like an active centre diff), so throttle can
## swing the tail out. Set equal to rear_torque_bias to turn it off.
@export_range(0.0, 1.0) var power_slide_rear_bias: float = 0.6
## Slide angle (degrees) beyond which the anti-spin catch starts.
@export var max_slide_angle_deg: float = 30.0
## Strength of the anti-spin catch. 0 = off (spins are possible).
@export var anti_spin_strength: float = 12.0

@export_group("Debug")
@export var show_debug: bool = false

# Set by rc_chassis_controller.gd every physics frame.
var drive_force: float = 0.0 # total N at the tyres, negative = reverse
var brake_force: float = 0.0 # total N, always positive
var speed_limit: float = 13.0 # m/s at which the motor runs out of power
var steer_angle: float = 0.0 # radians, positive = left (set by the servo)
var max_drive_force: float = 1.0 # full-throttle drive force, for motor_load
var air_pitch_input: float = 0.0 # throttle - brake, for air control

# Read by the steering servo: torque (N m) the front tyres put on the
# steering, always trying to straighten the wheels.
var steering_load_torque: float = 0.0

# Power slide state, for effects and UI.
var slide_angle: float = 0.0 # radians between heading and travel, + = sliding left
var slide_amount: float = 0.0 # 0..1, how hard the tyres are scrubbing sideways
var is_power_sliding: bool = false

# Telemetry (smoothed), read by the HUD.
var longitudinal_g: float = 0.0 # + = accelerating forward
var lateral_g: float = 0.0 # + = accelerating toward the car's right (turning right)
var _prev_velocity: Vector3 = Vector3.ZERO

# Read by rc_motor_sound.gd
var motor_speed: float = 0.0 # m/s at the tyre surface, signed
var motor_load: float = 0.0 # 0..1, how hard the motor is pulling

var vehicle: RigidBody3D
var wheels: Array[RCWheel] = []
var front_axle: Array[RCWheel] = [] # [left, right]
var rear_axle: Array[RCWheel] = [] # [left, right]


func _ready() -> void:
	vehicle = get_parent() as RigidBody3D

	if vehicle == null:
		push_error("RCSuspension must be a child of RigidBody3D.")
		return

	for child in get_children():
		var wheel := child as RCWheel
		if wheel != null:
			wheels.append(wheel)
			# Never let a suspension ray hit our own chassis.
			wheel.ray.add_exception(vehicle)
			# Car faces -Z, so front wheels have negative z.
			if wheel.position.z < 0.0:
				front_axle.append(wheel)
			else:
				rear_axle.append(wheel)

	var by_x := func(a: RCWheel, b: RCWheel) -> bool:
		return a.position.x < b.position.x
	front_axle.sort_custom(by_x)
	rear_axle.sort_custom(by_x)

	_apply_center_of_mass()

	if front_axle.size() != 2 or rear_axle.size() != 2:
		push_warning(
			"Expected 2 front and 2 rear wheels, found %d and %d."
			% [front_axle.size(), rear_axle.size()]
		)


func _physics_process(delta: float) -> void:
	if vehicle == null:
		return

	_update_steering()
	steering_load_torque = 0.0

	# 1. Raycasts, springs, and each tyre's ground speed.
	var grounded_count: int = 0
	for wheel in wheels:
		_probe_ground(wheel)
		if wheel.is_grounded:
			grounded_count += 1
			_apply_suspension(wheel)
		else:
			wheel.load_force = 0.0
			wheel.compression = 0.0

	# Anti-roll bars move load between the left and right wheel.
	_apply_anti_roll(front_axle, front_anti_roll)
	_apply_anti_roll(rear_axle, rear_anti_roll)

	# 2. Motor torque through the diffs, then brakes, spin the wheels.
	var spin_before: Array[float] = []
	for wheel in wheels:
		spin_before.append(wheel.angular_velocity)

	_apply_drive_torque(delta)
	_apply_brakes(delta)

	_apply_air_control(spin_before, grounded_count, delta)

	# 3. Tyres push the car (and the car pushes back on the wheels).
	for wheel in wheels:
		if wheel.is_grounded:
			_apply_tire_forces(wheel, delta, grounded_count)
		else:
			# In the air the tyre leaves its rut behind.
			wheel.dig_depth = 0.0
			wheel.is_sliding = false
			wheel.grip_usage = 0.0
			wheel.update_spray(0.0)

	_update_power_slide(grounded_count)

	# 4. Differentials pull left/right (and front/rear) speeds together.
	_couple_axle(front_axle, front_diff, front_viscosity, delta)
	_couple_axle(rear_axle, rear_diff, rear_viscosity, delta)
	_couple_center(delta)

	for wheel in wheels:
		wheel.update_visual(delta, rest_length)

	_update_telemetry(delta)



## Clears wheel spin, ruts, slides and inputs (after a teleport/reset).
func reset_state() -> void:
	drive_force = 0.0
	brake_force = 0.0
	steer_angle = 0.0
	air_pitch_input = 0.0
	motor_speed = 0.0
	motor_load = 0.0
	slide_angle = 0.0
	slide_amount = 0.0
	is_power_sliding = false
	_prev_velocity = Vector3.ZERO
	longitudinal_g = 0.0
	lateral_g = 0.0
	for wheel in wheels:
		wheel.angular_velocity = 0.0
		wheel.dig_depth = 0.0
		wheel.is_sliding = false
		wheel.steer_angle = 0.0
		wheel.update_spray(0.0)

# --- Steering ------------------------------------------------------------

func _update_steering() -> void:
	for wheel in wheels:
		wheel.steer_angle = steer_angle if wheel.is_steering else 0.0


# --- Suspension ----------------------------------------------------------

func _probe_ground(wheel: RCWheel) -> void:
	var ray: RayCast3D = wheel.ray
	ray.force_raycast_update()
	wheel.is_grounded = false

	if not ray.is_colliding():
		return

	wheel.surface = ray.get_collider() as RCSurface
	if wheel.surface == null or not wheel.surface.is_loose:
		wheel.dig_depth = 0.0

	# A tyre dug into gravel sits lower than the top of the gravel.
	var distance: float = ray.global_position.distance_to(
		ray.get_collision_point()
	) + wheel.dig_depth
	wheel.hit_distance = distance

	# Beyond rest length the spring is fully extended: no contact.
	if distance < rest_length:
		wheel.is_grounded = true


func _apply_suspension(wheel: RCWheel) -> void:
	var ray: RayCast3D = wheel.ray
	var hit_point: Vector3 = ray.get_collision_point()
	var ground_normal: Vector3 = ray.get_collision_normal()

	# Spring and damper
	var compression: float = rest_length - wheel.hit_distance
	var suspension_up: Vector3 = vehicle.global_basis.y.normalized()
	var anchor_offset: Vector3 = ray.global_position - vehicle.global_position

	var anchor_velocity: Vector3 = _point_velocity(anchor_offset)
	var suspension_velocity: float = anchor_velocity.dot(suspension_up)

	var spring_force: float = (
		compression * spring_strength
		- suspension_velocity * damping
	)
	spring_force = maxf(spring_force, 0.0)
	wheel.load_force = spring_force
	wheel.compression = compression
	wheel.anchor_offset = anchor_offset

	vehicle.apply_force(suspension_up * spring_force, anchor_offset)

	# Tyre directions on the ground plane. The pivot carries the steering
	# angle, so these turn with the wheel.
	var wheel_basis: Basis = wheel.pivot.global_basis
	wheel.tire_forward = _project_on_plane(-wheel_basis.z, ground_normal)
	wheel.tire_right = _project_on_plane(wheel_basis.x, ground_normal)

	wheel.contact_point = hit_point - ground_normal * wheel.dig_depth
	wheel.ground_normal = ground_normal

	var contact_offset: Vector3 = hit_point - vehicle.global_position
	var contact_velocity: Vector3 = _point_velocity(contact_offset)
	wheel.forward_speed = contact_velocity.dot(wheel.tire_forward)
	wheel.lateral_speed = contact_velocity.dot(wheel.tire_right)
	wheel.contact_offset = contact_offset


# --- Drivetrain ----------------------------------------------------------

func _apply_drive_torque(delta: float) -> void:
	var front_driven: bool = _is_axle_driven(front_axle)
	var rear_driven: bool = _is_axle_driven(rear_axle)

	# Centre diff torque split between the axles.
	var front_share: float = 0.0
	var rear_share: float = 0.0
	if front_driven and rear_driven:
		var bias: float = rear_torque_bias
		if drive_force > 0.0:
			var steer_amount: float = clampf(
				absf(steer_angle) / deg_to_rad(20.0), 0.0, 1.0
			)
			bias = lerpf(rear_torque_bias, power_slide_rear_bias, steer_amount)
		front_share = 1.0 - bias
		rear_share = bias
	elif front_driven:
		front_share = 1.0
	elif rear_driven:
		rear_share = 1.0
	else:
		return

	# Motor speed = speed of the centre diff carrier. When a wheel spins
	# freely (open diff, wheel in the air) this rises and the motor runs
	# out of torque, just like a real car.
	var carrier_speed: float = (
		front_share * _axle_surface_speed(front_axle)
		+ rear_share * _axle_surface_speed(rear_axle)
	)
	motor_speed = carrier_speed

	if is_zero_approx(drive_force):
		motor_load = 0.0
		return

	var speed_ratio: float = (
		carrier_speed * signf(drive_force) / maxf(speed_limit, 0.1)
	)
	var power: float = clampf(
		(1.0 - speed_ratio) / (1.0 - full_power_until), 0.0, 1.0
	)

	motor_load = power * clampf(absf(drive_force) / maxf(max_drive_force, 0.01), 0.0, 1.0)

	# Each diff splits its torque 50/50 between left and right.
	_drive_axle(front_axle, drive_force * front_share * power, delta)
	_drive_axle(rear_axle, drive_force * rear_share * power, delta)


func _drive_axle(axle: Array[RCWheel], axle_force: float, delta: float) -> void:
	if axle.is_empty() or is_zero_approx(axle_force):
		return
	for wheel in axle:
		var torque: float = axle_force / axle.size() * wheel.wheel_radius
		wheel.angular_velocity += torque / wheel_inertia * delta


func _apply_brakes(delta: float) -> void:
	for wheel in wheels:
		var torque: float = bearing_drag * absf(wheel.angular_velocity)
		if brake_force > 0.0:
			var share: float = brake_front_bias if wheel in front_axle else 1.0 - brake_front_bias
			torque += brake_force * share * 0.5 * wheel.wheel_radius

		# Brakes can stop a wheel but never spin it backwards.
		var max_change: float = torque / wheel_inertia * delta
		wheel.angular_velocity = move_toward(
			wheel.angular_velocity, 0.0, max_change
		)


func _apply_tire_forces(
	wheel: RCWheel,
	delta: float,
	grounded_count: int
) -> void:
	if wheel.tire_forward == Vector3.ZERO or wheel.tire_right == Vector3.ZERO:
		return

	var radius: float = wheel.wheel_radius
	var surface: RCSurface = wheel.surface
	var grip: float = 1.0
	var surface_drag: float = 0.0
	if surface != null:
		grip = surface.get_grip(wheel.dig_depth)
		surface_drag = surface.get_drag(wheel.dig_depth)

	# Longitudinal: the force that would make wheel speed match ground
	# speed this frame, shared between wheel inertia and car mass.
	# Solving it this way stays stable even with very light wheels.
	var slip_speed: float = wheel.get_surface_speed() - wheel.forward_speed
	var mass_share: float = vehicle.mass / grounded_count
	var effective_mass: float = 1.0 / (
		radius * radius / wheel_inertia + 1.0 / mass_share
	)
	var longitudinal: float = (
		slip_speed * effective_mass / delta * tire_stiffness
	)
	longitudinal -= wheel.forward_speed * (rolling_resistance + surface_drag)

	# Lateral: sideways grip, this is what makes the car turn.
	var lateral: float = -wheel.lateral_speed * lateral_grip * grip

	# Friction circle: the tyre's total force is limited by its load
	# and by the surface (loose gravel slips, packed base bites).
	var slide_ratio: float = (
		front_sliding_friction_ratio if wheel.is_steering else sliding_friction_ratio
	)
	# Sliding tyres have less grip than gripping ones (static vs kinetic
	# friction): once loose they stay loose until the demand drops.
	var static_grip: float = wheel.load_force * friction_coefficient * grip
	if not wheel.is_steering:
		static_grip *= rear_grip_factor
	var tire_force := Vector2(longitudinal, lateral)
	var demand: float = tire_force.length()
	if wheel.is_sliding:
		wheel.is_sliding = demand > static_grip * slide_ratio
	else:
		wheel.is_sliding = demand > static_grip
	var max_grip: float = static_grip
	if wheel.is_sliding:
		max_grip *= slide_ratio
	if demand > max_grip:
		tire_force = tire_force.normalized() * max_grip

	# Weight transfer: tyre forces act at the ground, below the centre
	# of mass, so they pitch and roll the chassis; the springs then carry
	# more load on one side, which changes each tyre's grip. Raising the
	# point toward the centre-of-mass height reduces the effect.
	var up: Vector3 = vehicle.global_basis.y
	var com: Vector3 = vehicle.global_basis * vehicle.center_of_mass
	var below_com: float = (wheel.contact_offset - com).dot(up)
	var long_point: Vector3 = wheel.contact_offset - up * below_com * (1.0 - pitch_transfer)
	var lat_point: Vector3 = wheel.contact_offset - up * below_com * (1.0 - roll_transfer)
	vehicle.apply_force(wheel.tire_forward * tire_force.x, long_point)
	vehicle.apply_force(wheel.tire_right * tire_force.y, lat_point)

	wheel.grip_usage = demand / maxf(static_grip, 0.001)

	if wheel.is_steering:
		steering_load_torque += absf(tire_force.y) * tire_trail

	# Equal and opposite: the ground slows / speeds up the wheel.
	wheel.angular_velocity -= tire_force.x * radius / wheel_inertia * delta

	# How the tread scrubs over the ground: backwards under wheelspin,
	# forwards when locked under braking, sideways when sliding.
	wheel.scrub_velocity = (
		wheel.tire_forward * -slip_speed
		+ wheel.tire_right * wheel.lateral_speed
	)
	var scrub_speed: float = Vector2(slip_speed, wheel.lateral_speed).length()

	# Spinning or sliding tyres dig into loose gravel and throw it.
	if surface != null:
		wheel.dig_depth = surface.update_dig(wheel.dig_depth, scrub_speed, delta)
		wheel.update_spray(surface.get_spray_strength(scrub_speed))
	else:
		wheel.update_spray(0.0)

	if show_debug:
		print(
			"%s | load %.1f | slip %.2f | long %.1f | lat %.1f"
			% [wheel.name, wheel.load_force, slip_speed,
				tire_force.x, tire_force.y]
		)


# --- Weight transfer ------------------------------------------------------

func _apply_center_of_mass() -> void:
	if vehicle == null:
		return
	vehicle.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	vehicle.center_of_mass = Vector3(0.0, center_of_mass_height, center_of_mass_rearward)


func _apply_anti_roll(axle: Array[RCWheel], stiffness: float) -> void:
	if axle.size() != 2 or stiffness <= 0.0:
		return
	var up: Vector3 = vehicle.global_basis.y
	var twist: float = (axle[0].compression - axle[1].compression) * stiffness
	var pushes: Array[float] = [twist, -twist]
	for i in 2:
		var wheel: RCWheel = axle[i]
		if not wheel.is_grounded:
			continue
		var new_load: float = maxf(wheel.load_force + pushes[i], 0.0)
		var change: float = new_load - wheel.load_force
		wheel.load_force = new_load
		vehicle.apply_force(up * change, wheel.anchor_offset)


func _update_telemetry(delta: float) -> void:
	var velocity: Vector3 = vehicle.linear_velocity
	var accel: Vector3 = (velocity - _prev_velocity) / maxf(delta, 0.0001)
	_prev_velocity = velocity
	var follow: float = 1.0 - exp(-10.0 * delta)
	var body: Basis = vehicle.global_basis
	longitudinal_g = lerpf(longitudinal_g, accel.dot(-body.z) / 9.81, follow)
	lateral_g = lerpf(lateral_g, accel.dot(body.x) / 9.81, follow)


## Share of the total tyre load on the front axle (x) and left side (y).
func get_load_split() -> Vector2:
	var total: float = 0.0
	for wheel in wheels:
		total += wheel.load_force
	if total <= 0.001 or front_axle.size() != 2 or rear_axle.size() != 2:
		return Vector2(0.5, 0.5)
	var front: float = front_axle[0].load_force + front_axle[1].load_force
	var left: float = front_axle[0].load_force + rear_axle[0].load_force
	return Vector2(front / total, left / total)


# --- Power slide ----------------------------------------------------------

func _update_power_slide(grounded_count: int) -> void:
	var up: Vector3 = vehicle.global_basis.y
	var forward: Vector3 = -vehicle.global_basis.z
	var velocity: Vector3 = vehicle.linear_velocity
	velocity -= up * velocity.dot(up)
	var speed: float = velocity.length()

	if speed < 1.5 or grounded_count == 0:
		slide_angle = 0.0
		slide_amount = 0.0
		is_power_sliding = false
		return

	# Signed angle from where the car points to where it travels.
	slide_angle = forward.signed_angle_to(velocity, up)
	if absf(slide_angle) > PI * 0.5:
		# Reversing: measure against the back of the car instead.
		slide_angle = (-forward).signed_angle_to(velocity, up)

	var rear_sliding: bool = false
	for wheel in rear_axle:
		if wheel.is_grounded and wheel.is_sliding:
			rear_sliding = true
	slide_amount = clampf(absf(slide_angle) / deg_to_rad(30.0), 0.0, 1.0)
	is_power_sliding = rear_sliding and drive_force > 0.0 and slide_amount > 0.15

	# Anti-spin: past the limit, yaw the nose back toward the direction
	# of travel so a big slide doesn't turn into a spin.
	var limit: float = deg_to_rad(max_slide_angle_deg)
	if anti_spin_strength > 0.0 and absf(slide_angle) > limit:
		var excess: float = absf(slide_angle) - limit
		vehicle.apply_torque(
			up * signf(slide_angle) * excess * anti_spin_strength * vehicle.mass
		)


# --- Air control ----------------------------------------------------------

func _apply_air_control(
	spin_before: Array[float],
	grounded_count: int,
	delta: float
) -> void:
	# Torque the motor and brakes put into the airborne wheels this frame.
	# Positive = spinning the wheels up in the forward-rolling direction.
	var wheel_torque: float = 0.0
	for i in wheels.size():
		var wheel: RCWheel = wheels[i]
		if wheel.is_grounded:
			continue
		var spin_change: float = wheel.angular_velocity - spin_before[i]
		wheel_torque += wheel_inertia * spin_change / delta

	# Forward rolling is a negative rotation about the car's X axis, so
	# the chassis reacts with a positive one: nose up.
	var pitch_axis: Vector3 = vehicle.global_basis.x
	if not is_zero_approx(wheel_torque):
		vehicle.apply_torque(pitch_axis * wheel_torque * air_reaction_scale)

	# Arcade assist, only when fully airborne.
	if grounded_count > 0 or is_zero_approx(air_pitch_input):
		return

	var pitch_rate: float = vehicle.angular_velocity.dot(pitch_axis)
	if pitch_rate * signf(air_pitch_input) < max_air_pitch_rate:
		vehicle.apply_torque(pitch_axis * air_pitch_input * air_pitch_torque)


# --- Differentials -------------------------------------------------------

func _couple_axle(
	axle: Array[RCWheel],
	type: DiffType,
	viscosity: float,
	delta: float
) -> void:
	if axle.size() != 2 or not _is_axle_driven(axle):
		return

	var amount: float = _diff_lock_amount(type, viscosity, delta)
	if amount <= 0.0:
		return

	var left: RCWheel = axle[0]
	var right: RCWheel = axle[1]
	var mean: float = (left.angular_velocity + right.angular_velocity) * 0.5
	left.angular_velocity = lerpf(left.angular_velocity, mean, amount)
	right.angular_velocity = lerpf(right.angular_velocity, mean, amount)


func _couple_center(delta: float) -> void:
	if not (_is_axle_driven(front_axle) and _is_axle_driven(rear_axle)):
		return

	var amount: float = _diff_lock_amount(center_diff, center_viscosity, delta)
	if amount <= 0.0:
		return

	var front_speed: float = _axle_angular_speed(front_axle)
	var rear_speed: float = _axle_angular_speed(rear_axle)
	var mean: float = (front_speed + rear_speed) * 0.5

	var front_change: float = (mean - front_speed) * amount
	var rear_change: float = (mean - rear_speed) * amount
	for wheel in front_axle:
		wheel.angular_velocity += front_change
	for wheel in rear_axle:
		wheel.angular_velocity += rear_change


## How much of the speed difference a diff removes this frame (0..1).
## Viscous coupling decays the difference exponentially, so the result
## does not depend on the physics tick rate.
func _diff_lock_amount(type: DiffType, viscosity: float, delta: float) -> float:
	match type:
		DiffType.LOCKED:
			return 1.0
		DiffType.VISCOUS:
			return 1.0 - exp(-maxf(viscosity, 0.0) * delta)
		_:
			return 0.0


# --- Helpers -------------------------------------------------------------

func _is_axle_driven(axle: Array[RCWheel]) -> bool:
	for wheel in axle:
		if wheel.is_driven:
			return true
	return false


func _axle_angular_speed(axle: Array[RCWheel]) -> float:
	if axle.is_empty():
		return 0.0
	var total: float = 0.0
	for wheel in axle:
		total += wheel.angular_velocity
	return total / axle.size()


func _axle_surface_speed(axle: Array[RCWheel]) -> float:
	if axle.is_empty():
		return 0.0
	var total: float = 0.0
	for wheel in axle:
		total += wheel.get_surface_speed()
	return total / axle.size()


func _point_velocity(offset: Vector3) -> Vector3:
	return vehicle.linear_velocity + vehicle.angular_velocity.cross(offset)


func _project_on_plane(direction: Vector3, normal: Vector3) -> Vector3:
	var projected: Vector3 = direction - normal * direction.dot(normal)
	if projected.length_squared() < 0.0001:
		return Vector3.ZERO
	return projected.normalized()
