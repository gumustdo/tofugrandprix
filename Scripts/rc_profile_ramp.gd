@tool
class_name RCProfileRamp
extends CollisionShape3D
## A ramp of any side profile with rounded corners.
## `points` is the side profile (x along the track, y up), first to
## last point. Every corner between them, both crests and dips, is
## rounded with `fillet_radius`, so raycast wheels and the chassis roll
## over it instead of snagging. Builds its own collision and mesh, live
## in the editor. Runs along local X; keep the first and last points at
## y = 0 so it meets the ground.
## Put it directly under a StaticBody3D (with rc_surface.gd for dirt).

@export var points: PackedVector2Array = PackedVector2Array([
	Vector2(-4, 0), Vector2(0, 1), Vector2(2, 1), Vector2(6, 0)]):
	set(value):
		points = value
		_rebuild()
## Radius used to round every corner. Shrinks automatically where
## corners are close together. 0 = sharp corners.
@export var fillet_radius: float = 3.0:
	set(value):
		fillet_radius = maxf(value, 0.0)
		_rebuild()
@export_range(2, 32) var fillet_segments: int = 10:
	set(value):
		fillet_segments = value
		_rebuild()
@export var width: float = 9.0:
	set(value):
		width = maxf(value, 0.1)
		_rebuild()
@export var material: Material:
	set(value):
		material = value
		_rebuild()

var _mesh_instance: MeshInstance3D


func _ready() -> void:
	_rebuild()


## The rounded profile actually built.
func get_profile() -> PackedVector2Array:
	var out := PackedVector2Array()
	if points.size() < 2:
		return out
	out.append(points[0])

	for i in range(1, points.size() - 1):
		var a: Vector2 = points[i - 1]
		var p: Vector2 = points[i]
		var b: Vector2 = points[i + 1]
		var len_in: float = a.distance_to(p)
		var len_out: float = p.distance_to(b)
		if len_in < 0.0001 or len_out < 0.0001:
			continue
		var dir_in: Vector2 = (p - a) / len_in
		var dir_out: Vector2 = (b - p) / len_out
		var turn: float = acos(clampf(dir_in.dot(dir_out), -1.0, 1.0))
		if turn < 0.001 or fillet_radius <= 0.0:
			out.append(p)
			continue

		# Each corner may use at most half of its neighbouring segments.
		var half_tan: float = tan(turn * 0.5)
		var tangent_dist: float = minf(
			fillet_radius * half_tan, 0.5 * minf(len_in, len_out)
		)
		var radius: float = tangent_dist / half_tan
		var start: Vector2 = p - dir_in * tangent_dist
		var end: Vector2 = p + dir_out * tangent_dist

		var turns_left: bool = dir_in.cross(dir_out) > 0.0
		var normal: Vector2 = (
			Vector2(-dir_in.y, dir_in.x) if turns_left
			else Vector2(dir_in.y, -dir_in.x)
		)
		var center: Vector2 = start + normal * radius
		var angle_start: float = (start - center).angle()
		var sweep: float = turn if turns_left else -turn
		for k in fillet_segments + 1:
			var ang: float = angle_start + sweep * float(k) / fillet_segments
			out.append(center + Vector2(cos(ang), sin(ang)) * radius)

	out.append(points[points.size() - 1])
	return out


func _rebuild() -> void:
	if not is_inside_tree():
		return

	var profile: PackedVector2Array = get_profile()
	if profile.size() < 2:
		return
	var half: float = width * 0.5

	# Collision: a triangle surface (profiles are usually not convex).
	var faces := PackedVector3Array()
	for i in profile.size() - 1:
		var a0 := Vector3(profile[i].x, profile[i].y, -half)
		var a1 := Vector3(profile[i].x, profile[i].y, half)
		var b0 := Vector3(profile[i + 1].x, profile[i + 1].y, -half)
		var b1 := Vector3(profile[i + 1].x, profile[i + 1].y, half)
		faces.append_array(PackedVector3Array([a0, b0, b1, a0, b1, a1]))
	var concave := ConcavePolygonShape3D.new()
	concave.backface_collision = true
	concave.set_faces(faces)
	shape = concave

	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "RampMesh"
		# Internal child: rebuilt from the settings, not saved in the scene.
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_BACK)
	_mesh_instance.mesh = _build_mesh(profile)
	_mesh_instance.material_override = material


func _build_mesh(profile: PackedVector2Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half: float = width * 0.5
	var count: int = profile.size()

	# Smooth normals along the profile.
	var normals: Array[Vector3] = []
	for i in count:
		var prev: Vector2 = profile[maxi(i - 1, 0)]
		var next: Vector2 = profile[mini(i + 1, count - 1)]
		var e: Vector2 = next - prev
		normals.append(Vector3(-e.y, e.x, 0.0).normalized())

	for i in count - 1:
		var a0 := Vector3(profile[i].x, profile[i].y, -half)
		var a1 := Vector3(profile[i].x, profile[i].y, half)
		var b0 := Vector3(profile[i + 1].x, profile[i + 1].y, -half)
		var b1 := Vector3(profile[i + 1].x, profile[i + 1].y, half)
		var face: Vector3 = normals[i] + normals[i + 1]
		_tri(st, a0, b0, b1, normals[i], normals[i + 1], normals[i + 1], face)
		_tri(st, a0, b1, a1, normals[i], normals[i + 1], normals[i], face)

		# Side walls down to the ground.
		for side in [-1.0, 1.0]:
			var n := Vector3(0.0, 0.0, side)
			var z: float = half * side
			var t0 := Vector3(profile[i].x, profile[i].y, z)
			var t1 := Vector3(profile[i + 1].x, profile[i + 1].y, z)
			var g0 := Vector3(profile[i].x, 0.0, z)
			var g1 := Vector3(profile[i + 1].x, 0.0, z)
			_tri(st, g0, t0, t1, n, n, n, n)
			_tri(st, g0, t1, g1, n, n, n, n)

	return st.commit()


## Adds a triangle facing `face` (Godot's front faces are clockwise).
func _tri(
	st: SurfaceTool,
	a: Vector3, b: Vector3, c: Vector3,
	na: Vector3, nb: Vector3, nc: Vector3,
	face: Vector3
) -> void:
	if (b - a).cross(c - a).dot(face) > 0.0:
		var t: Vector3 = b
		b = c
		c = t
		var tn: Vector3 = nb
		nb = nc
		nc = tn
	st.set_normal(na)
	st.add_vertex(a)
	st.set_normal(nb)
	st.add_vertex(b)
	st.set_normal(nc)
	st.add_vertex(c)
