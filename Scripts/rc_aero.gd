@tool
class_name RCAero
extends Node3D
## Rear wing + aerodynamic downforce for the RC buggy.
##
## Add as a child of the car, placed where the wing mounts (over the rear
## axle). Builds the wing model itself, and in game pushes the car down
## with a force that grows with the square of its forward speed, like a
## real wing. The extra load on the tyres gives more grip in fast corners.
## Most of it acts on the rear axle (the wing), the rest on the front
## (the body shell), which keeps the car stable at speed.

@export_group("Downforce")
## Downforce at the reference speed, as a share of the car's weight
## (0.3 = 30 % extra load on the tyres).
@export_range(0.0, 2.0) var downforce_at_reference: float = 0.3
## Speed the value above applies at (m/s). Downforce scales with speed².
@export var reference_speed: float = 30.0
## Never more than this share of the car's weight.
@export_range(0.0, 3.0) var max_downforce: float = 0.6
## Share of the downforce on the front axle (body shell); the rest is the
## wing on the rear axle. Lower = more stable at speed.
@export_range(0.0, 1.0) var front_share: float = 0.3
## Air drag from the wing as a share of its downforce.
@export_range(0.0, 0.5) var drag_ratio: float = 0.12

@export_group("Wing model")
@export var span: float = 1.0:
	set(value):
		span = value
		_rebuild()
@export var chord: float = 0.42:
	set(value):
		chord = value
		_rebuild()
## Height of the wing above the mount point.
@export var wing_height: float = 0.42:
	set(value):
		wing_height = value
		_rebuild()
## Angle of the wing (trailing edge up).
@export_range(0.0, 30.0) var angle_deg: float = 10.0:
	set(value):
		angle_deg = value
		_rebuild()
@export var wing_color: Color = Color(0.09, 0.09, 0.1):
	set(value):
		wing_color = value
		_rebuild()
@export var strut_color: Color = Color(0.55, 0.56, 0.6):
	set(value):
		strut_color = value
		_rebuild()

## Current downforce (N), for telemetry.
var downforce: float = 0.0
## Current downforce as a share of the car's weight.
var downforce_ratio: float = 0.0

var _car: RigidBody3D
var _wheels: Node
var _model: Node3D


func _ready() -> void:
	_rebuild()
	if Engine.is_editor_hint():
		return
	_car = get_parent() as RigidBody3D
	if _car != null:
		_wheels = _car.get_node_or_null("Wheels")


func _physics_process(_delta: float) -> void:
	if Engine.is_editor_hint() or _car == null or _car.freeze:
		downforce = 0.0
		downforce_ratio = 0.0
		return

	var basis: Basis = _car.global_basis
	var up: Vector3 = basis.y
	var forward: Vector3 = -basis.z
	var velocity: Vector3 = _car.linear_velocity
	var forward_speed: float = velocity.dot(forward)
	# The wing works poorly with air coming from behind.
	var airflow: float = forward_speed if forward_speed > 0.0 else -forward_speed * 0.3

	var weight: float = _car.mass * 9.81
	var k: float = downforce_at_reference * weight / maxf(reference_speed * reference_speed, 0.01)
	downforce = minf(k * airflow * airflow, max_downforce * weight)
	downforce_ratio = downforce / weight

	if downforce <= 0.0 or up.y < 0.2:
		# Upside down or on its side: no useful downforce.
		downforce = 0.0
		downforce_ratio = 0.0
		return

	var force: Vector3 = -up * downforce
	if _grounded_wheels() >= 2:
		# Split between the axles: wing on the rear, body on the front.
		var front_z: float = -absf(_axle_z(true))
		var rear_z: float = absf(_axle_z(false))
		_car.apply_force(force * front_share, basis * Vector3(0.0, 0.0, front_z))
		_car.apply_force(force * (1.0 - front_share), basis * Vector3(0.0, 0.0, rear_z))
	else:
		# In the air the wing mostly steadies the car rather than tipping
		# it, so push through the centre of mass only.
		_car.apply_central_force(force)

	# Drag from the wing (slows the car a little at speed).
	var speed: float = velocity.length()
	if speed > 0.1:
		_car.apply_central_force(-velocity / speed * downforce * drag_ratio)


func _grounded_wheels() -> int:
	var count: int = 0
	if _wheels != null and _wheels.get("wheels") != null:
		for wheel in _wheels.get("wheels"):
			if wheel.is_grounded:
				count += 1
	return count


## Local z of the front or rear axle (falls back to ±0.665).
func _axle_z(front: bool) -> float:
	if _wheels != null:
		var axle = _wheels.get("front_axle" if front else "rear_axle")
		if axle is Array and not axle.is_empty():
			return (axle[0] as Node3D).position.z
	return -0.665 if front else 0.665


# --- Model -----------------------------------------------------------------

func _rebuild() -> void:
	if not is_inside_tree():
		return
	if _model != null:
		_model.queue_free()
	_model = Node3D.new()
	_model.name = "WingModel"
	add_child(_model, false, Node.INTERNAL_MODE_FRONT)

	var wing_mat := StandardMaterial3D.new()
	wing_mat.albedo_color = wing_color
	wing_mat.roughness = 0.35
	wing_mat.metallic = 0.2
	var strut_mat := StandardMaterial3D.new()
	strut_mat.albedo_color = strut_color
	strut_mat.metallic = 0.8
	strut_mat.roughness = 0.35

	# Main plane, tilted so the trailing (rear) edge is higher.
	var wing := Node3D.new()
	wing.position = Vector3(0.0, wing_height, 0.0)
	wing.rotation = Vector3(-deg_to_rad(angle_deg), 0.0, 0.0)
	_model.add_child(wing)
	_box(wing, Vector3(span, 0.025, chord), Vector3.ZERO, wing_mat)
	# Gurney lip along the trailing edge.
	_box(wing, Vector3(span, 0.05, 0.02), Vector3(0.0, 0.035, chord * 0.5 - 0.01), wing_mat)
	# Endplates.
	for side in [-1.0, 1.0]:
		_box(wing, Vector3(0.02, 0.24, chord + 0.06),
			Vector3(side * (span * 0.5 + 0.01), -0.06, 0.0), wing_mat)

	# Two struts from the chassis up to the underside of the wing.
	for side in [-1.0, 1.0]:
		var strut_height: float = wing_height - 0.01
		_box(_model, Vector3(0.03, strut_height, 0.06),
			Vector3(side * 0.18, strut_height * 0.5, -0.04), strut_mat)
	# Mounting plate on the chassis.
	_box(_model, Vector3(0.46, 0.02, 0.14), Vector3(0.0, 0.0, -0.04), strut_mat)


func _box(parent: Node3D, size: Vector3, pos: Vector3, material: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = material
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = pos
	parent.add_child(instance)
