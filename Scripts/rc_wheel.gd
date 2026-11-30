class_name RCWheel
extends Node3D
## One wheel of the RC buggy.
## Holds the per-wheel settings, its spin state and animates the model.
## The tire physics and drivetrain are calculated in rc_suspension.gd.

@export var is_steering: bool = false
@export var is_driven: bool = true
@export var wheel_radius: float = 0.235

## How fast the model drops back down when the wheel leaves the ground.
@export var droop_speed: float = 4.0

@onready var ray: RayCast3D = $SuspensionRay
@onready var pivot: Node3D = $WheelPivot
@onready var spin: Node3D = $WheelPivot/WheelSpin
@onready var gravel_spray: GPUParticles3D = get_node_or_null("GravelSpray")
@onready var dust_spray: GPUParticles3D = get_node_or_null("DustSpray")

# Simulated state
var angular_velocity: float = 0.0 # rad/s, positive = rolling forward
var steer_angle: float = 0.0 # radians, positive = left
var dig_depth: float = 0.0 # how far the tyre has sunk into loose gravel
var is_sliding: bool = false # tyre has broken traction (kinetic friction)

# Filled in every physics frame by rc_suspension.gd
var is_grounded: bool = false
var surface: RCSurface = null # null = hard ground without surface script
var hit_distance: float = 0.0 # anchor -> ground (incl. dig), metres
var contact_point: Vector3 # global
var ground_normal: Vector3 = Vector3.UP
var scrub_velocity: Vector3 # how the tread slides over the ground, global
var load_force: float = 0.0 # spring force pushing on this tire, N
var forward_speed: float = 0.0 # ground speed along the tire, m/s
var lateral_speed: float = 0.0 # ground speed across the tire, m/s
var tire_forward: Vector3
var tire_right: Vector3
var contact_offset: Vector3 # tyre contact point, relative to the body
var anchor_offset: Vector3 # suspension anchor, relative to the body
var compression: float = 0.0 # how far the spring is compressed (m)
var grip_usage: float = 0.0 # tyre force / grip available (1+ = sliding)

var _spin_angle: float = 0.0
var _drop: float = 0.0


func _ready() -> void:
	_drop = -pivot.position.y


## Speed of the tire surface. Differs from forward_speed when slipping.
func get_surface_speed() -> float:
	return angular_velocity * wheel_radius


func update_visual(delta: float, rest_length: float) -> void:
	# Vertical position: sit the wheel on the ground, or hang at full droop.
	var target_drop: float
	if is_grounded:
		target_drop = hit_distance - wheel_radius
		_drop = target_drop
	else:
		target_drop = rest_length - wheel_radius
		_drop = move_toward(_drop, target_drop, droop_speed * delta)

	pivot.position = Vector3(0.0, -_drop, 0.0)
	pivot.rotation.y = steer_angle

	# Rolling forward (-Z) means the top of the wheel moves toward -Z,
	# which is a negative rotation around the X axis.
	_spin_angle = wrapf(_spin_angle - angular_velocity * delta, -PI, PI)
	spin.rotation.x = _spin_angle


## Throws gravel and dust in the direction the tread scrubs the ground
## (backwards under wheelspin, sideways when sliding).
func update_spray(strength: float) -> void:
	var active: bool = (
		is_grounded
		and strength > 0.02
		and scrub_velocity.length_squared() > 0.01
	)

	for particles in [gravel_spray, dust_spray]:
		if particles == null:
			continue
		if not active:
			particles.emitting = false
			continue

		var direction: Vector3 = scrub_velocity.normalized()
		var up: Vector3 = ground_normal
		if absf(direction.dot(up)) > 0.99:
			up = Vector3.FORWARD
		# Emitters point their -Z along the spray direction.
		particles.global_transform = Transform3D(
			Basis.looking_at(direction, up),
			contact_point + ground_normal * 0.03
		)
		particles.amount_ratio = strength
		particles.emitting = true
