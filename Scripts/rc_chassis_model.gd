@tool
class_name RCChassisModel
extends Node3D
## Visual chassis for the RC buggy: chassis plate, front and rear
## bulkheads, shock towers, lower A-arms, adjustable upper links
## (turnbuckles), hub carriers, coil-over shocks, dogbones and front
## steering links. Everything follows the wheels as the suspension moves
## and steers, in the editor and in game.
##
## Add as a child of the car, after the Wheels node. Purely visual: the
## physics still comes from Wheels (RCSuspension). The only setting that
## touches the wheels is camber, which tilts them (a few degrees, so the
## tyre physics is practically unchanged).

@export var wheels_path: NodePath = ^"../Wheels"
## Hide the old box chassis mesh (its collision shape stays).
@export var hide_box_chassis: bool = true:
	set(value):
		hide_box_chassis = value
		_apply_box_visibility()
## Low body shell over the middle of the car, in the car's body colour.
@export var show_body_shell: bool = true:
	set(value):
		show_body_shell = value
		_rebuild()

@export_group("Upper links (camber)")
## Turnbuckle adjustment: shorter upper link = more negative camber
## (top of the wheel leans in). Degrees, negative = leaning in.
@export_range(-6.0, 3.0, 0.1) var front_camber_deg: float = -1.5:
	set(value):
		front_camber_deg = value
		_apply_camber()
@export_range(-6.0, 3.0, 0.1) var rear_camber_deg: float = -1.0:
	set(value):
		rear_camber_deg = value
		_apply_camber()

@export_group("Geometry")
## Inner pivot of the lower arms, from the car's centre line (m).
@export var lower_arm_inner_x: float = 0.13
## Height of the lower arm inner pivots.
@export var lower_arm_inner_y: float = -0.10
## Inner end of the upper links.
@export var upper_link_inner_x: float = 0.11
@export var upper_link_inner_y: float = 0.08
## Ball joints on the hub carrier, inboard of the wheel centre.
@export var hub_inset: float = 0.12
@export var ball_joint_height: float = 0.085
## Shock top mounts on the towers.
@export var shock_top_x: float = 0.29
@export var shock_top_y: float = 0.29
## Where the shock bolts onto the lower arm (0 = inner pivot, 1 = hub).
@export_range(0.3, 1.0) var shock_arm_position: float = 0.72
## Towers sit this far inboard of the axles.
@export var tower_offset: float = 0.06

@export_group("Colours")
@export var chassis_color: Color = Color(0.16, 0.17, 0.19)
@export var arm_color: Color = Color(0.07, 0.07, 0.08)
@export var alloy_color: Color = Color(0.85, 0.35, 0.08) ## anodised parts
@export var steel_color: Color = Color(0.72, 0.74, 0.78)
@export var spring_color: Color = Color(0.95, 0.75, 0.1)

var _wheels: Node
var _root: Node3D
var _corners: Array = [] # per wheel: Dictionary of parts and anchor points
var _mats: Dictionary = {}
var _body_color: Color = Color.WHITE


func _ready() -> void:
	_rebuild()


func _exit_tree() -> void:
	_clear_hub_parts()


func _process(_delta: float) -> void:
	if _root == null:
		return
	var car := get_parent()
	if car != null and car.get("body_color") is Color and car.get("body_color") != _body_color:
		_rebuild()
		return
	for corner in _corners:
		_update_corner(corner)


# --- Build -------------------------------------------------------------------

func _rebuild() -> void:
	if not is_inside_tree():
		return
	if _root != null:
		_root.queue_free()
	_clear_hub_parts()
	_corners.clear()
	_wheels = get_node_or_null(wheels_path)

	var car := get_parent()
	_body_color = car.get("body_color") if car != null and car.get("body_color") is Color else Color(0.8, 0.1, 0.2)
	_make_materials()

	_root = Node3D.new()
	_root.name = "ChassisModel"
	add_child(_root, false, Node.INTERNAL_MODE_FRONT)

	var front_z: float = -0.665
	var rear_z: float = 0.665
	var wheel_list: Array = []
	if _wheels != null:
		for child in _wheels.get_children():
			if child.get("is_steering") != null and child.get_node_or_null("WheelPivot") != null:
				wheel_list.append(child)
				if child.get("is_steering"):
					front_z = child.position.z
				else:
					rear_z = child.position.z

	_build_static(front_z, rear_z)
	for wheel in wheel_list:
		_corners.append(_build_corner(wheel, front_z, rear_z))
	_apply_camber()
	_apply_box_visibility()
	for corner in _corners:
		_update_corner(corner)


func _make_materials() -> void:
	_mats.clear()
	_mats.chassis = _material(chassis_color, 0.55, 0.6)
	_mats.arm = _material(arm_color, 0.0, 0.7)
	_mats.alloy = _material(alloy_color, 0.7, 0.3)
	_mats.steel = _material(steel_color, 0.9, 0.25)
	_mats.spring = _material(spring_color, 0.6, 0.35)
	_mats.body = _material(_body_color, 0.1, 0.25)
	_mats.dark = _material(Color(0.03, 0.03, 0.035), 0.2, 0.5)
	_mats.motor = _material(Color(0.2, 0.35, 0.8), 0.7, 0.3)


func _material(colour: Color, metal: float, rough: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.metallic = metal
	m.roughness = rough
	return m


func _build_static(front_z: float, rear_z: float) -> void:
	# Chassis plate with a kick-up at the front.
	_box(_root, Vector3(0.34, 0.02, rear_z - front_z + 0.42), Vector3(0, -0.135, (front_z + rear_z) * 0.5 + 0.08), _mats.chassis)
	var kick := _box(_root, Vector3(0.3, 0.02, 0.32), Vector3(0, -0.095, front_z - 0.24), _mats.chassis)
	kick.rotation.x = deg_to_rad(-28.0)
	# Front bulkhead / diff case and rear gearbox.
	_box(_root, Vector3(0.26, 0.15, 0.2), Vector3(0, -0.05, front_z), _mats.arm)
	_box(_root, Vector3(0.3, 0.17, 0.22), Vector3(0, -0.04, rear_z), _mats.arm)
	# Arm mounts (pivot blocks) in anodised alloy.
	for z in [front_z, rear_z]:
		for dz in [-0.09, 0.09]:
			_box(_root, Vector3(lower_arm_inner_x * 2.0 + 0.04, 0.035, 0.04), Vector3(0, lower_arm_inner_y, z + dz), _mats.alloy)
	# Centre diff, motor and drive shafts.
	_box(_root, Vector3(0.14, 0.12, 0.16), Vector3(0, -0.07, 0.05), _mats.arm)
	var motor := _cylinder(_root, 0.065, 0.2, Vector3(0.0, -0.045, 0.24), _mats.motor)
	motor.rotation.z = PI * 0.5
	_beam(_root, Vector3(0, -0.07, front_z + 0.1), Vector3(0, -0.07, -0.03), 0.012, _mats.steel)
	_beam(_root, Vector3(0, -0.07, 0.13), Vector3(0, -0.07, rear_z - 0.11), 0.012, _mats.steel)
	# Battery and receiver boxes either side.
	_box(_root, Vector3(0.09, 0.07, 0.36), Vector3(-0.115, -0.09, -0.2), _mats.dark)
	_box(_root, Vector3(0.08, 0.06, 0.16), Vector3(0.115, -0.095, -0.25), _mats.dark)
	# Top braces from the towers to the middle of the car.
	_beam(_root, Vector3(0, 0.1, front_z + tower_offset), Vector3(0, -0.02, -0.15), 0.014, _mats.alloy)
	_beam(_root, Vector3(0, 0.1, rear_z - tower_offset), Vector3(0, -0.02, 0.3), 0.014, _mats.alloy)

	_build_tower(front_z + tower_offset)
	_build_tower(rear_z - tower_offset)

	if show_body_shell:
		# Low cab-forward shell over the middle of the car.
		_box(_root, Vector3(0.4, 0.12, 0.78), Vector3(0, -0.04, -0.02), _mats.body)
		var nose := _box(_root, Vector3(0.36, 0.1, 0.3), Vector3(0, -0.06, -0.48), _mats.body)
		nose.rotation.x = deg_to_rad(-14.0)
		_box(_root, Vector3(0.3, 0.07, 0.34), Vector3(0, 0.05, -0.08), _mats.body)
		_box(_root, Vector3(0.26, 0.05, 0.16), Vector3(0, 0.07, -0.2), _mats.dark) # window


func _build_tower(z: float) -> void:
	var t: float = 0.025
	# Centre plate, top bar and angled side braces form the tower.
	_box(_root, Vector3(0.24, 0.34, t), Vector3(0, 0.12, z), _mats.alloy)
	_box(_root, Vector3(shock_top_x * 2.0 + 0.08, 0.05, t), Vector3(0, shock_top_y, z), _mats.alloy)
	for side in [-1.0, 1.0]:
		_beam(_root, Vector3(side * 0.11, -0.03, z), Vector3(side * (shock_top_x + 0.03), shock_top_y - 0.02, z), 0.022, _mats.alloy)
		# Upper link mount post.
		_box(_root, Vector3(0.03, 0.04, 0.05), Vector3(side * upper_link_inner_x, upper_link_inner_y, z), _mats.alloy)


func _build_corner(wheel: Node3D, front_z: float, rear_z: float) -> Dictionary:
	var side: float = signf(wheel.position.x) if wheel.position.x != 0.0 else 1.0
	var front: bool = bool(wheel.get("is_steering"))
	var axle_z: float = wheel.position.z
	var tower_z: float = axle_z + tower_offset if front else axle_z - tower_offset
	var pivot: Node3D = wheel.get_node("WheelPivot")
	var c := {
		wheel = wheel, pivot = pivot, side = side, front = front, axle_z = axle_z, tower_z = tower_z,
	}
	# Hub carrier rides on the wheel pivot, so it steers and moves with it.
	var carrier := Node3D.new()
	carrier.name = "HubCarrier"
	pivot.add_child(carrier, false, Node.INTERNAL_MODE_BACK)
	c.carrier = carrier
	var inward: float = -side
	_box(carrier, Vector3(0.04, ball_joint_height * 2.0 + 0.04, 0.07), Vector3(inward * hub_inset, 0, 0), _mats.alloy)
	var axle_stub := _cylinder(carrier, 0.025, 0.05, Vector3(inward * (hub_inset - 0.03), 0, 0), _mats.steel)
	axle_stub.rotation.z = PI * 0.5
	if front:
		# Steering arm on the knuckle.
		_box(carrier, Vector3(0.025, 0.025, 0.11), Vector3(inward * (hub_inset - 0.005), -0.01, 0.06), _mats.alloy)

	# Moving parts (re-aimed every frame).
	c.arm_a = _beam_node(0.022, _mats.arm, true)
	c.arm_b = _beam_node(0.022, _mats.arm, true)
	c.arm_web = _beam_node(0.016, _mats.arm, true)
	c.link_rod = _beam_node(0.008, _mats.steel, false)
	c.link_hex = _beam_node(0.015, _mats.alloy, false)
	c.link_end_in = _sphere(0.02, _mats.dark)
	c.link_end_out = _sphere(0.02, _mats.dark)
	c.shock_body = _beam_node(0.033, _mats.alloy, false)
	c.shock_cap = _beam_node(0.036, _mats.alloy, false)
	c.shock_shaft = _beam_node(0.01, _mats.steel, false)
	c.shock_end = _sphere(0.02, _mats.dark)
	c.spring = []
	for i in 8:
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 0.036
		torus.outer_radius = 0.046
		torus.rings = 12
		torus.ring_segments = 6
		torus.material = _mats.spring
		ring.mesh = torus
		_root.add_child(ring)
		c.spring.append(ring)
	c.dogbone = _beam_node(0.014, _mats.steel, false)
	c.dog_in = _sphere(0.026, _mats.steel)
	c.dog_out = _sphere(0.026, _mats.steel)
	if front:
		c.steer_link = _beam_node(0.008, _mats.steel, false)
		c.steer_end = _sphere(0.016, _mats.dark)
	return c


func _clear_hub_parts() -> void:
	for corner in _corners:
		if is_instance_valid(corner.get("carrier")):
			corner.carrier.queue_free()


# --- Per-frame update ----------------------------------------------------------

func _update_corner(c: Dictionary) -> void:
	if not is_instance_valid(c.pivot):
		return
	var to_local: Transform3D = global_transform.affine_inverse() * c.pivot.global_transform
	var side: float = c.side
	var inward: float = -side
	var z: float = c.axle_z

	var lower_ball: Vector3 = to_local * Vector3(inward * hub_inset, -ball_joint_height, 0)
	var upper_ball: Vector3 = to_local * Vector3(inward * hub_inset, ball_joint_height, 0)
	var hub_inner: Vector3 = to_local * Vector3(inward * (hub_inset - 0.04), 0, 0)

	# Lower A-arm: two beams from the chassis pivots to the ball joint.
	var in_a := Vector3(side * lower_arm_inner_x, lower_arm_inner_y, z - 0.09)
	var in_b := Vector3(side * lower_arm_inner_x, lower_arm_inner_y, z + 0.09)
	_aim(c.arm_a, in_a, lower_ball)
	_aim(c.arm_b, in_b, lower_ball)
	var mid_in: Vector3 = (in_a + in_b) * 0.5
	_aim(c.arm_web, mid_in, lower_ball)

	# Upper link (turnbuckle): rod, hex adjuster in the middle, rod ends.
	var link_in := Vector3(side * upper_link_inner_x, upper_link_inner_y, c.tower_z)
	_aim(c.link_rod, link_in, upper_ball)
	_aim(c.link_hex, link_in.lerp(upper_ball, 0.38), link_in.lerp(upper_ball, 0.62))
	c.link_end_in.position = link_in
	c.link_end_out.position = upper_ball

	# Coil-over shock from the tower to the lower arm.
	var shock_bottom: Vector3 = mid_in.lerp(lower_ball, shock_arm_position) + Vector3(0, 0.03, 0)
	var shock_top := Vector3(side * shock_top_x, shock_top_y, c.tower_z)
	var axis: Vector3 = shock_bottom - shock_top
	var length: float = maxf(axis.length(), 0.01)
	var dir: Vector3 = axis / length
	var body_len: float = minf(0.17, length - 0.05)
	_aim(c.shock_cap, shock_top, shock_top + dir * 0.03)
	_aim(c.shock_body, shock_top, shock_top + dir * body_len)
	_aim(c.shock_shaft, shock_top + dir * body_len, shock_bottom)
	c.shock_end.position = shock_bottom
	# Spring between the collar on the body and the lower perch.
	var spring_top: Vector3 = shock_top + dir * 0.05
	var spring_bottom: Vector3 = shock_bottom - dir * 0.03
	var turns: int = c.spring.size()
	for i in turns:
		var p: Vector3 = spring_top.lerp(spring_bottom, (float(i) + 0.5) / float(turns))
		c.spring[i].transform = Transform3D(_basis_along(dir), p)

	# Dogbone (front: CVD) from the diff outdrive to the hub.
	var outdrive := Vector3(side * (lower_arm_inner_x + 0.02), -0.04, z)
	_aim(c.dogbone, outdrive, hub_inner)
	c.dog_in.position = outdrive
	c.dog_out.position = hub_inner

	if c.front:
		var knuckle: Vector3 = to_local * Vector3(inward * (hub_inset - 0.005), -0.01, 0.11)
		var saver := Vector3(side * 0.09, -0.01, z + 0.12)
		_aim(c.steer_link, saver, knuckle)
		c.steer_end.position = knuckle


func _apply_camber() -> void:
	for corner in _corners:
		if not is_instance_valid(corner.pivot):
			continue
		var camber: float = deg_to_rad(front_camber_deg if corner.front else rear_camber_deg)
		# Negative camber leans the top of the wheel toward the car.
		corner.pivot.rotation.z = camber * -corner.side


func _apply_box_visibility() -> void:
	var car := get_parent()
	if car == null:
		return
	var box := car.get_node_or_null("Chassis") as Node3D
	if box != null:
		box.visible = not hide_box_chassis


# --- Helpers -------------------------------------------------------------------

func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	parent.add_child(mi)
	return mi


func _cylinder(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 16
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	parent.add_child(mi)
	return mi


func _sphere(radius: float, mat: Material) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 12
	mesh.rings = 6
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_root.add_child(mi)
	return mi


## A unit-length part along its local Y axis, stretched between two points
## by _aim(). Flat = a box (arms), otherwise a round rod.
func _beam_node(thickness: float, mat: Material, flat: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	if flat:
		var box := BoxMesh.new()
		box.size = Vector3(thickness * 1.6, 1.0, thickness)
		box.material = mat
		mi.mesh = box
	else:
		var cyl := CylinderMesh.new()
		cyl.top_radius = thickness
		cyl.bottom_radius = thickness
		cyl.height = 1.0
		cyl.radial_segments = 10
		cyl.rings = 1
		cyl.material = mat
		mi.mesh = cyl
	_root.add_child(mi)
	return mi


func _beam(parent: Node3D, a: Vector3, b: Vector3, radius: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 1.0
	cyl.radial_segments = 10
	cyl.material = mat
	mi.mesh = cyl
	parent.add_child(mi)
	_aim(mi, a, b)


func _aim(mi: MeshInstance3D, a: Vector3, b: Vector3) -> void:
	var d: Vector3 = b - a
	var length: float = d.length()
	if length < 0.0001:
		mi.visible = false
		return
	mi.visible = true
	var basis: Basis = _basis_along(d / length) * Basis.from_scale(Vector3(1.0, length, 1.0))
	mi.transform = Transform3D(basis, (a + b) * 0.5)


## Rotation taking local +Y onto dir.
func _basis_along(dir: Vector3) -> Basis:
	if dir.dot(Vector3.UP) > 0.9999:
		return Basis.IDENTITY
	if dir.dot(Vector3.UP) < -0.9999:
		return Basis(Vector3.RIGHT, PI)
	return Basis(Quaternion(Vector3.UP, dir))
