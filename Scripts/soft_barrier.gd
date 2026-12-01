@tool
class_name SoftBarrier
extends Node3D
## A soft track barrier tube that dents when the car hits it and springs
## back, like the corrugated pipes on real RC tracks.
##
## The tube is a chain of points along the track (one per `node_spacing`
## metres). Each point is held loosely in place by the ground and joined
## to its neighbours, so a hit bends the tube smoothly. The car bounces
## off with a velocity-level contact that soaks up the impact (it stops
## the car rather than bouncing it), and once the tube is pushed
## `max_dent` out it acts as a solid wall, so the car can't get through. Only the part near the
## car is simulated. Builds its own mesh; visible in the editor too.

@export var track_path: NodePath:
	set(value):
		track_path = value
		_build()
@export var car_path: NodePath
## Which side of the track: 1 = right of the driving direction, -1 = left.
@export_enum("Left:-1", "Right:1") var side: int = 1:
	set(value):
		side = value
		_build()
## Distance from the track centre line to the middle of the tube.
@export var distance_from_centre: float = 6.5:
	set(value):
		distance_from_centre = value
		_build()
@export var tube_radius: float = 0.35:
	set(value):
		tube_radius = maxf(value, 0.05)
		_build()
## Distance between simulated points (m). Smaller = smoother dents, slower.
@export var node_spacing: float = 1.0:
	set(value):
		node_spacing = maxf(value, 0.25)
		_build()
@export var colour_a: Color = Color(0.08, 0.2, 0.55):
	set(value):
		colour_a = value
		_build()
@export var colour_b: Color = Color(0.92, 0.92, 0.9):
	set(value):
		colour_b = value
		_build()
## Segments per colour stripe.
@export var stripe_segments: int = 3:
	set(value):
		stripe_segments = maxi(value, 1)
		_build()

@export_group("Softness")
## Mass of one point of tube (kg). Heavier = the car moves it less.
@export var node_mass: float = 4.0
## How strongly the ground holds each point in place (N/m).
@export var anchor_stiffness: float = 300.0
## How strongly neighbours keep the tube smooth (N/m).
@export var bend_stiffness: float = 900.0
## How quickly a dent stops wobbling (per second).
@export var damping: float = 16.0
## Furthest the tube can be pushed out (m). Beyond this it's solid.
@export var max_dent: float = 0.4
## Bounciness of hits: 0 = dead, 1 = perfectly elastic.
@export_range(0.0, 1.0) var bounce: float = 0.0
## Fastest the tube may push an overlapping car back out (m/s). Low
## values stop hard launches when the car sinks deep into the tube.
@export var max_push_speed: float = 1.0
## Largest upward share of a push (0 = only sideways, 1 = any direction).
## Keeps hits low on the chassis from lifting or launching the car.
@export_range(0.0, 1.0) var max_upward_push: float = 0.3
## Friction between the car and the tube while scraping along it.
@export var friction: float = 0.3
## Only points within this distance of the car are simulated (m).
@export var active_radius: float = 8.0

var _rest := PackedVector3Array()
var _inward := PackedVector3Array() # toward the track, per point
var _pos := PackedVector3Array()
var _vel := PackedVector3Array()
var _awake := PackedByteArray()
var _count: int = 0
var _multimesh: MultiMesh
var _mesh_instance: MultiMeshInstance3D

var _car: RigidBody3D
var _wheels: RCSuspension
var _car_locals := PackedVector3Array()


func _ready() -> void:
	_build()
	if not Engine.is_editor_hint():
		_car = get_node_or_null(car_path) as RigidBody3D
		if _car != null:
			_wheels = _car.get_node_or_null("Wheels") as RCSuspension


# --- Setup ----------------------------------------------------------------

func _build() -> void:
	if not is_inside_tree():
		return
	var path := get_node_or_null(track_path) as Path3D
	if path == null or path.curve == null or path.curve.point_count < 2:
		return
	var curve: Curve3D = path.curve
	var length: float = curve.get_baked_length()
	_count = maxi(int(round(length / node_spacing)), 8)

	_rest.resize(_count)
	_inward.resize(_count)
	for i in _count:
		var offset: float = length * float(i) / _count
		var centre: Vector3 = path.to_global(curve.sample_baked(offset))
		var ahead: Vector3 = path.to_global(curve.sample_baked(fposmod(offset + 1.0, length)))
		var behind: Vector3 = path.to_global(curve.sample_baked(fposmod(offset - 1.0, length)))
		var forward: Vector3 = ahead - behind
		forward.y = 0.0
		forward = forward.normalized()
		var right: Vector3 = forward.cross(Vector3.UP)
		var p: Vector3 = centre + right * distance_from_centre * side
		p.y = centre.y + tube_radius
		_rest[i] = to_local(p)
		_inward[i] = (global_transform.basis.inverse() * (-right * side)).normalized()
	_pos = _rest.duplicate()
	_vel = PackedVector3Array()
	_vel.resize(_count)
	_awake = PackedByteArray()
	_awake.resize(_count)

	if _mesh_instance == null:
		_mesh_instance = MultiMeshInstance3D.new()
		_mesh_instance.name = "Tube"
		# Internal child: rebuilt from the settings, not saved in the scene.
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_BACK)

	var tube := CylinderMesh.new()
	tube.top_radius = tube_radius
	tube.bottom_radius = tube_radius
	tube.height = 1.0
	tube.radial_segments = 12
	tube.rings = 1
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.55
	tube.material = mat

	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.mesh = tube
	_multimesh.instance_count = _count
	for i in _count:
		var stripe: int = (i / stripe_segments) % 2
		_multimesh.set_instance_color(i, colour_a if stripe == 0 else colour_b)
		_update_segment(i)
	_mesh_instance.multimesh = _multimesh


func _update_segment(i: int) -> void:
	var a: Vector3 = _pos[i]
	var b: Vector3 = _pos[(i + 1) % _count]
	var dir: Vector3 = b - a
	var length: float = dir.length()
	if length < 0.0001:
		return
	var y_axis: Vector3 = dir / length
	var x_axis: Vector3 = Vector3.UP.cross(y_axis)
	if x_axis.length_squared() < 0.0001:
		x_axis = Vector3.RIGHT
	x_axis = x_axis.normalized()
	var z_axis: Vector3 = x_axis.cross(y_axis).normalized()
	# A little overlap hides the joints when the tube bends.
	var basis := Basis(x_axis, y_axis * (length + 0.06), z_axis)
	_multimesh.set_instance_transform(i, Transform3D(basis, (a + b) * 0.5))


# --- Simulation -----------------------------------------------------------

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint() or _count == 0:
		return

	# Every car on the track (split screen), or the one set in car_path.
	var cars: Array[RigidBody3D] = []
	for node in get_tree().get_nodes_in_group("rc_cars"):
		if node is RigidBody3D:
			cars.append(node)
	if cars.is_empty() and _car != null:
		cars.append(_car)
	if cars.is_empty():
		return

	# Wake the points near any car.
	_car_locals.clear()
	for car in cars:
		_car_locals.append(to_local(car.global_position))
	for i in _count:
		if _awake[i] == 0:
			for car_local in _car_locals:
				if _flat_distance(_pos[i], car_local) < active_radius:
					_awake[i] = 1
					break

	for car in cars:
		_car = car
		_wheels = car.get_node_or_null("Wheels") as RCSuspension
		_collide_with_car(delta)
	_integrate(delta)


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _car_points() -> PackedVector3Array:
	# Points on the car's outline (global): chassis corners and side
	# midpoints, plus the outside, front and back of each tyre.
	var pts := PackedVector3Array()
	var t: Transform3D = _car.global_transform
	for x in [-0.35, 0.35]:
		for y in [-0.15, 0.15]:
			for z in [-1.0, 1.0]:
				pts.append(t * Vector3(x, y, z))
	pts.append(t * Vector3(0.0, 0.0, -1.0))
	pts.append(t * Vector3(0.0, 0.0, 1.0))
	pts.append(t * Vector3(-0.35, 0.0, 0.0))
	pts.append(t * Vector3(0.35, 0.0, 0.0))
	if _wheels != null:
		var right: Vector3 = t.basis.x.normalized()
		var forward: Vector3 = -t.basis.z.normalized()
		for wheel in _wheels.wheels:
			var c: Vector3 = wheel.pivot.global_position
			var r: float = wheel.wheel_radius
			var outward: float = signf(wheel.position.x)
			pts.append(c + right * outward * 0.105)
			pts.append(c + right * outward * 0.105 + forward * r * 0.8)
			pts.append(c + right * outward * 0.105 - forward * r * 0.8)
			pts.append(c + forward * r)
			pts.append(c - forward * r)
	return pts


func _collide_with_car(delta: float) -> void:
	var car_pos: Vector3 = _car.global_position
	var lin_vel: Vector3 = _car.linear_velocity
	var ang_vel: Vector3 = _car.angular_velocity
	var inv_car: float = 1.0 / maxf(_car.mass, 0.001)
	var points: PackedVector3Array = _car_points()
	var to_world: Transform3D = global_transform
	var to_node: Basis = global_transform.basis.inverse()
	var inv_inertia: Basis = Basis()
	var state := PhysicsServer3D.body_get_direct_state(_car.get_rid())
	if state != null:
		inv_inertia = state.inverse_inertia_tensor

	# Collect contacts, deepest first.
	var contacts: Array = []
	for i in _count:
		var j: int = (i + 1) % _count
		if _awake[i] == 0 and _awake[j] == 0:
			continue
		var a: Vector3 = to_world * _pos[i]
		var b: Vector3 = to_world * _pos[j]
		var seg: Vector3 = b - a
		var seg_len_sq: float = seg.length_squared()
		if seg_len_sq < 0.000001:
			continue
		var inward: Vector3 = (to_world.basis * (_inward[i] + _inward[j])).normalized()
		var car_inside: bool = (car_pos - (a + b) * 0.5).dot(inward) > 0.0
		for p in points:
			var u: float = clampf((p - a).dot(seg) / seg_len_sq, 0.0, 1.0)
			var q: Vector3 = a + seg * u
			var d: Vector3 = p - q
			var dist: float = d.length()
			var depth: float = tube_radius - dist
			if car_inside and d.dot(inward) < 0.0 and p.y < q.y + tube_radius:
				# A fast car point got past the middle of the tube in one
				# frame: still push it back toward the track, never through.
				var flat_dist: float = Vector2(d.x, d.z).length()
				if flat_dist < tube_radius + 0.6:
					contacts.append([tube_radius + flat_dist, i, j, u, p, inward])
			elif depth > 0.0 and dist > 0.0001:
				contacts.append([depth, i, j, u, p, d / dist])
	if contacts.is_empty():
		return
	contacts.sort_custom(func(x: Array, y: Array) -> bool: return x[0] > y[0])

	# Velocity-level contacts, solved one after another so several
	# touching points don't add up to too big a push.
	for c in contacts:
		var depth: float = c[0]
		var i: int = c[1]
		var j: int = c[2]
		var u: float = c[3]
		var p: Vector3 = c[4]
		var n: Vector3 = c[5]
		# Mostly sideways pushes: don't lift or launch the car.
		if n.y > max_upward_push:
			var flat := Vector3(n.x, 0.0, n.z)
			if flat.length_squared() > 0.0001:
				n = (flat.normalized() * sqrt(1.0 - max_upward_push * max_upward_push)
					+ Vector3.UP * max_upward_push)
		var r: Vector3 = p - car_pos
		var tube_vel: Vector3 = to_world.basis * (_vel[i] * (1.0 - u) + _vel[j] * u)
		# A tube springing back stops the car but never flings it.
		var tube_vn: float = minf(tube_vel.dot(n), 0.0)
		var car_vel: Vector3 = lin_vel + ang_vel.cross(r)
		var vn: float = car_vel.dot(n) - tube_vn

		# Aim for a gentle separation speed (never more than max_push_speed),
		# instead of adding a push every frame the car overlaps.
		var target: float = -bounce * minf(vn, 0.0) + minf(
			0.2 * maxf(depth - 0.02, 0.0) / delta, max_push_speed
		)
		if vn >= target:
			continue

		var inv_i: float = _inverse_mass(i)
		var inv_j: float = _inverse_mass(j)
		var inv_tube: float = (1.0 - u) * (1.0 - u) * inv_i + u * u * inv_j
		# Include the car's rotation, so off-centre hits don't over-spin it.
		var rn: Vector3 = r.cross(n)
		var inv_rot: float = n.dot((inv_inertia * rn).cross(r))
		var impulse: float = (target - vn) / (inv_car + inv_rot + inv_tube)

		# Scraping friction along the tube.
		var tangent_vel: Vector3 = (car_vel - tube_vel) - n * (car_vel - tube_vel).dot(n)
		var tangent_impulse := Vector3.ZERO
		if tangent_vel.length() > 0.01:
			var stop: float = tangent_vel.length() / (inv_car + inv_tube)
			tangent_impulse = -tangent_vel.normalized() * minf(stop, friction * impulse)

		var total: Vector3 = n * impulse + tangent_impulse
		_car.apply_impulse(total, r)
		lin_vel += total * inv_car
		ang_vel += inv_inertia * r.cross(total)

		# Equal and opposite on the tube (it only slides along the ground).
		var on_tube: Vector3 = to_node * -total
		on_tube.y = 0.0
		_vel[i] += on_tube * (1.0 - u) * inv_i
		_vel[j] += on_tube * u * inv_j
		_awake[i] = 1
		_awake[j] = 1


func _inverse_mass(i: int) -> float:
	# A point pushed out as far as it goes is solid.
	if _flat_distance(_pos[i], _rest[i]) >= max_dent - 0.001:
		return 0.0
	return 1.0 / maxf(node_mass, 0.001)


func _integrate(delta: float) -> void:
	var substeps: int = 3
	var h: float = delta / substeps
	for _s in substeps:
		for i in _count:
			if _awake[i] == 0:
				continue
			var prev: Vector3 = _pos[(i - 1 + _count) % _count]
			var next: Vector3 = _pos[(i + 1) % _count]
			var force: Vector3 = (
				(_rest[i] - _pos[i]) * anchor_stiffness
				+ ((prev + next) * 0.5 - _pos[i]) * bend_stiffness
			)
			force.y = 0.0
			var v: Vector3 = _vel[i]
			v += (force / node_mass - v * damping) * h
			v.y = 0.0
			var p: Vector3 = _pos[i] + v * h
			# Pushed as far as it goes: hard stop, no stored energy.
			var out: Vector3 = p - _rest[i]
			out.y = 0.0
			var dist: float = out.length()
			if dist > max_dent:
				var dir: Vector3 = out / dist
				p = _rest[i] + dir * max_dent
				p.y = _rest[i].y
				var outward: float = v.dot(dir)
				if outward > 0.0:
					v -= dir * outward
			_pos[i] = p
			_vel[i] = v

	# Redraw moved segments, wake neighbours, and let settled points sleep.
	for i in _count:
		if _awake[i] == 0:
			continue
		var offset: float = _flat_distance(_pos[i], _rest[i])
		if offset > 0.002:
			_awake[(i - 1 + _count) % _count] = 1
			_awake[(i + 1) % _count] = 1
		_update_segment(i)
		_update_segment((i - 1 + _count) % _count)
		var settled: bool = offset < 0.002 and _vel[i].length() < 0.01
		var car_near: bool = false
		for car_local in _car_locals:
			if _flat_distance(_pos[i], car_local) <= active_radius:
				car_near = true
				break
		if settled and not car_near:
			_pos[i] = _rest[i]
			_vel[i] = Vector3.ZERO
			_awake[i] = 0
			_update_segment(i)
			_update_segment((i - 1 + _count) % _count)
