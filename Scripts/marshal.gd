@tool
class_name RCMarshal
extends Node3D
## A track marshal. Stands at its post watching the car. When the
## MarshalManager sends it on a rescue it runs to the car, picks it up,
## carries it to the best spot back on the track (as close to where it
## crashed as is fair, on flat ground), sets it down facing along the
## track, then walks back to its post.
##
## Sized like a real person next to an RC car: the car is about 4x a
## real 1/8 buggy, so a 1.75 m marshal is about 7 m tall here.
## Place it where it should stand; it faces the car on its own.

signal rescue_finished

@export var height: float = 7.0:
	set(value):
		height = maxf(value, 0.5)
		_build()
## Running to the car (m/s, game scale: 18 is a real ~4.5 m/s jog).
@export var run_speed: float = 18.0
## Hurrying with the car.
@export var carry_speed: float = 14.0
## Strolling back to the post.
@export var walk_speed: float = 8.0
@export var turn_speed: float = 12.0
## Seconds to bend down and lift the car / set it down.
@export var pick_up_time: float = 0.45
@export var put_down_time: float = 0.45
@export var vest_color: Color = Color(1.0, 0.45, 0.05):
	set(value):
		vest_color = value
		_build()

enum State { IDLE, TO_CAR, PICK_UP, CARRY, PUT_DOWN, RETURN }


var state: State = State.IDLE
## The car to watch while idle (set by the MarshalManager).
var watch_target: Node3D

var _post: Vector3
var _car: RigidBody3D
var _race: Node
var _timer: float = 0.0
var _from: Transform3D
var _drop: Transform3D
var _walk_phase: float = 0.0
var _walk_amount: float = 0.0
var _current_speed: float = 0.0
var _bend: float = 0.0
var _arms_forward: float = 0.0

var _rig: Node3D
var _torso: Node3D
var _head: Node3D
var _hips: Array[Node3D] = []
var _shoulders: Array[Node3D] = []


func _ready() -> void:
	_build()
	if not Engine.is_editor_hint():
		_post = global_position


func is_busy() -> bool:
	return state != State.IDLE and state != State.RETURN


func start_rescue(car: RigidBody3D, race_manager: Node) -> void:
	_car = car
	_race = race_manager
	state = State.TO_CAR


## Stop a rescue (the race manager has already moved the car).
func cancel() -> void:
	_car = null
	state = State.RETURN


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return

	var moving: bool = false
	var bend_target: float = 0.0
	var arms_target: float = 0.0
	var reach: float = height * 0.25

	match state:
		State.IDLE:
			if watch_target != null:
				_face(watch_target.global_position, delta)

		State.TO_CAR:
			if _car == null:
				state = State.RETURN
			elif _flat(_car.global_position - global_position).length() > reach:
				_walk_toward(_car.global_position, run_speed, delta)
				moving = true
			else:
				_begin_pick_up()

		State.PICK_UP:
			_timer += delta
			var k: float = clampf(_timer / pick_up_time, 0.0, 1.0)
			bend_target = sin(k * PI)
			arms_target = 1.0
			_car.global_transform = _from.interpolate_with(
				_hand_transform(), smoothstep(0.3, 1.0, k)
			)
			if k >= 1.0:
				state = State.CARRY

		State.CARRY:
			arms_target = 1.0
			var to_drop: Vector3 = _flat(_drop.origin - global_position)
			var stand: Vector3 = _drop.origin - to_drop.normalized() * reach
			if _flat(stand - global_position).length() > 0.3:
				_walk_toward(stand, carry_speed, delta)
				moving = true
			else:
				_face(_drop.origin, delta)
				state = State.PUT_DOWN
				_timer = 0.0
				_from = _hand_transform()
			_car.global_transform = _hand_transform()

		State.PUT_DOWN:
			_timer += delta
			var k: float = clampf(_timer / put_down_time, 0.0, 1.0)
			bend_target = sin(k * PI)
			arms_target = 1.0 - k
			_car.global_transform = _from.interpolate_with(_drop, smoothstep(0.0, 0.6, k))
			if k >= 1.0:
				if _race != null and _race.has_method("place_car"):
					_race.place_car(_drop)
				_car = null
				state = State.RETURN
				rescue_finished.emit()

		State.RETURN:
			if _flat(_post - global_position).length() > 0.3:
				_walk_toward(_post, walk_speed, delta)
				moving = true
			else:
				state = State.IDLE

	_snap_to_ground(delta)
	_animate(delta, moving, bend_target, arms_target)


func _begin_pick_up() -> void:
	state = State.PICK_UP
	_timer = 0.0
	_from = _car.global_transform
	_car.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	_car.freeze = true
	_car.linear_velocity = Vector3.ZERO
	_car.angular_velocity = Vector3.ZERO
	if _race != null and _race.has_method("get_recovery_transform"):
		_drop = _race.get_recovery_transform(_car.global_position)
	elif _race != null and _race.has_method("take_safe_transform"):
		_drop = _race.take_safe_transform()
	else:
		_drop = Transform3D(Basis(), _car.global_position + Vector3.UP)


## Where the carried car sits: upright, held across the marshal's front.
func _hand_transform() -> Transform3D:
	var forward: Vector3 = -global_basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var origin: Vector3 = global_position + Vector3.UP * height * 0.5 + forward * height * 0.25
	return Transform3D(Basis(Vector3.UP, rotation.y + PI * 0.5), origin)


func _walk_toward(target: Vector3, speed: float, delta: float) -> void:
	var to: Vector3 = _flat(target - global_position)
	var dist: float = to.length()
	if dist < 0.001:
		return
	_face(target, delta)
	_current_speed = speed
	global_position += to / dist * minf(speed * delta, dist)


func _face(target: Vector3, delta: float) -> void:
	var to: Vector3 = _flat(target - global_position)
	if to.length_squared() < 0.0001:
		return
	var yaw: float = atan2(-to.x, -to.z)
	rotation.y = lerp_angle(rotation.y, yaw, 1.0 - exp(-turn_speed * delta))


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


func _snap_to_ground(delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var from: Vector3 = global_position + Vector3.UP * 30.0
	var query := PhysicsRayQueryParameters3D.create(from, global_position - Vector3.UP * 30.0)
	if _car != null:
		query.exclude = [_car.get_rid()]
	elif watch_target is CollisionObject3D:
		query.exclude = [(watch_target as CollisionObject3D).get_rid()]
	var hit: Dictionary = space.intersect_ray(query)
	if not hit.is_empty():
		global_position.y = lerpf(global_position.y, hit["position"].y, 1.0 - exp(-12.0 * delta))


func _animate(delta: float, moving: bool, bend_target: float, arms_target: float) -> void:
	var follow: float = 1.0 - exp(-8.0 * delta)
	_walk_amount = lerpf(_walk_amount, 1.0 if moving else 0.0, follow)
	_bend = lerpf(_bend, bend_target, follow * 1.5)
	_arms_forward = lerpf(_arms_forward, arms_target, follow * 1.5)
	if moving:
		_walk_phase += delta * _current_speed / (height * 0.35) * PI

	# Longer strides and a forward lean when running.
	var run: float = clampf((_current_speed - walk_speed) / maxf(run_speed - walk_speed, 0.01), 0.0, 1.0)
	var swing: float = sin(_walk_phase) * lerpf(0.45, 0.8, run) * _walk_amount
	if _hips.size() == 2:
		_hips[0].rotation.x = swing
		_hips[1].rotation.x = -swing
	if _shoulders.size() == 2:
		var arm_swing: float = swing * 0.7 * (1.0 - _arms_forward)
		_shoulders[0].rotation.x = -arm_swing + _arms_forward * 1.25
		_shoulders[1].rotation.x = arm_swing + _arms_forward * 1.25
	if _torso != null:
		_torso.rotation.x = -_bend * 1.1 - 0.25 * run * _walk_amount

	# Head follows the car up and down.
	if _head != null and watch_target != null and state == State.IDLE:
		var to: Vector3 = watch_target.global_position - _head.global_position
		var pitch: float = atan2(to.y, _flat(to).length())
		_head.rotation.x = lerpf(_head.rotation.x, clampf(pitch, -0.8, 0.5), follow)
	elif _head != null:
		_head.rotation.x = lerpf(_head.rotation.x, -0.3 * _bend, follow)


# --- Body (built from simple shapes, also visible in the editor) -----------

func _build() -> void:
	if not is_inside_tree():
		return
	if _rig != null:
		_rig.queue_free()
	_hips.clear()
	_shoulders.clear()

	_rig = Node3D.new()
	_rig.name = "Rig"
	add_child(_rig, false, Node.INTERNAL_MODE_BACK)

	var h: float = height
	var skin := _material(Color(0.85, 0.66, 0.52))
	var vest := _material(vest_color)
	var trousers := _material(Color(0.12, 0.13, 0.18))
	var cap := _material(Color(0.1, 0.1, 0.12))

	for side in [-1.0, 1.0]:
		var hip := Node3D.new()
		hip.position = Vector3(0.07 * h * side, 0.47 * h, 0.0)
		_rig.add_child(hip)
		_add_capsule(hip, Vector3(0.0, -0.235 * h, 0.0), 0.065 * h, 0.5 * h, trousers)
		_hips.append(hip)

	_torso = Node3D.new()
	_torso.position = Vector3(0.0, 0.47 * h, 0.0)
	_rig.add_child(_torso)
	_add_capsule(_torso, Vector3(0.0, 0.17 * h, 0.0), 0.13 * h, 0.4 * h, vest)

	for side in [-1.0, 1.0]:
		var shoulder := Node3D.new()
		shoulder.position = Vector3(0.16 * h * side, 0.31 * h, 0.0)
		_torso.add_child(shoulder)
		_add_capsule(shoulder, Vector3(0.0, -0.17 * h, 0.0), 0.04 * h, 0.36 * h, vest)
		_add_sphere(shoulder, Vector3(0.0, -0.35 * h, 0.0), 0.045 * h, skin)
		_shoulders.append(shoulder)

	_head = Node3D.new()
	_head.position = Vector3(0.0, 0.42 * h, 0.0)
	_torso.add_child(_head)
	_add_sphere(_head, Vector3(0.0, 0.06 * h, 0.0), 0.075 * h, skin)
	var brim := MeshInstance3D.new()
	var brim_mesh := CylinderMesh.new()
	brim_mesh.top_radius = 0.085 * h
	brim_mesh.bottom_radius = 0.085 * h
	brim_mesh.height = 0.03 * h
	brim.mesh = brim_mesh
	brim.material_override = cap
	brim.position = Vector3(0.0, 0.115 * h, -0.01 * h)
	_head.add_child(brim)


func _material(colour: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = colour
	mat.roughness = 0.85
	return mat


func _add_capsule(parent: Node3D, at: Vector3, radius: float, length: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = maxf(length, radius * 2.0)
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = at
	parent.add_child(mi)


func _add_sphere(parent: Node3D, at: Vector3, radius: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = at
	parent.add_child(mi)
