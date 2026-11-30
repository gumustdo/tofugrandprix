@tool
class_name RCSmoothMound
extends CollisionShape3D
## A jump mound with a rounded crest instead of a sharp peak.
## It rises over up_length, falls over down_length, and the top is a
## curve of crest_radius. Builds its own collision shape and mesh, live
## in the editor too, so you can tweak it from the Inspector.
## Runs along local X: the take-off side is -X, the landing side +X.
## Put it directly under a StaticBody3D (with rc_surface.gd for dirt).

## Height where the two slopes would meet (the sharp peak). The rounded
## top sits a little below it; the slope faces keep their angle.
@export var height: float = 1.4:
	set(value):
		height = maxf(value, 0.05)
		_rebuild()
@export var up_length: float = 3.5:
	set(value):
		up_length = maxf(value, 0.1)
		_rebuild()
@export var down_length: float = 3.0:
	set(value):
		down_length = maxf(value, 0.1)
		_rebuild()
@export var width: float = 9.0:
	set(value):
		width = maxf(value, 0.1)
		_rebuild()
## Radius of the curve over the top. Bigger = smoother, gentler lip.
## 0 = sharp peak.
@export var crest_radius: float = 2.5:
	set(value):
		crest_radius = maxf(value, 0.0)
		_rebuild()
@export_range(2, 32) var crest_segments: int = 12:
	set(value):
		crest_segments = value
		_rebuild()
@export var material: Material:
	set(value):
		material = value
		_rebuild()

var _mesh_instance: MeshInstance3D


func _ready() -> void:
	_rebuild()


func _rebuild() -> void:
	if not is_inside_tree():
		return

	var profile: PackedVector2Array = get_profile()

	# Collision: the mound is convex, so one convex shape fits exactly.
	var points := PackedVector3Array()
	var half: float = width * 0.5
	for p in profile:
		points.append(Vector3(p.x, p.y, -half))
		points.append(Vector3(p.x, p.y, half))
	var convex := ConvexPolygonShape3D.new()
	convex.points = points
	shape = convex

	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "MoundMesh"
		# Internal child: rebuilt from the settings, not saved in the scene.
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_BACK)
	_mesh_instance.mesh = _build_mesh(profile)
	_mesh_instance.material_override = material


## Side profile (x along the jump, y up), from take-off toe to landing toe.
func get_profile() -> PackedVector2Array:
	var apex_height: float = height
	var crest: Dictionary = _crest(apex_height)
	var profile := PackedVector2Array()
	profile.append(Vector2(-up_length, 0.0))

	if crest["radius"] <= 0.001:
		profile.append(Vector2(0.0, apex_height))
	else:
		var center: Vector2 = crest["center"]
		var start_angle: float = (crest["start"] - center).angle()
		var end_angle: float = (crest["end"] - center).angle()
		for i in crest_segments + 1:
			var a: float = lerpf(start_angle, end_angle, float(i) / crest_segments)
			profile.append(center + Vector2(cos(a), sin(a)) * crest["radius"])

	profile.append(Vector2(down_length, 0.0))
	return profile


## Height of the rounded top above the ground.
func get_top_height() -> float:
	return height - _crest(height)["sag"]


func _crest(apex_height: float) -> Dictionary:
	var apex := Vector2(0.0, apex_height)
	var to_up: Vector2 = (Vector2(-up_length, 0.0) - apex)
	var to_down: Vector2 = (Vector2(down_length, 0.0) - apex)
	var dir_up: Vector2 = to_up.normalized()
	var dir_down: Vector2 = to_down.normalized()

	# Angle inside the peak, and how far down each slope the curve starts.
	var inside_angle: float = acos(clampf(dir_up.dot(dir_down), -1.0, 1.0))
	var half_tan: float = tan(inside_angle * 0.5)
	var tangent_dist: float = crest_radius / maxf(half_tan, 0.0001)
	# Keep the curve on the slopes (leave the toes alone).
	var max_dist: float = 0.85 * minf(to_up.length(), to_down.length())
	tangent_dist = minf(tangent_dist, max_dist)
	var radius: float = tangent_dist * half_tan

	var bisector: Vector2 = (dir_up + dir_down).normalized()
	var center_dist: float = radius / maxf(sin(inside_angle * 0.5), 0.0001)
	return {
		"radius": radius,
		"start": apex + dir_up * tangent_dist,
		"end": apex + dir_down * tangent_dist,
		"center": apex + bisector * center_dist,
		"sag": center_dist - radius,
	}


func _build_mesh(profile: PackedVector2Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half: float = width * 0.5
	var count: int = profile.size()

	# Smooth normals over the crest, flat at the toes.
	var normals: Array[Vector3] = []
	for i in count:
		var n := Vector2.ZERO
		if i > 0:
			n += _edge_normal(profile[i - 1], profile[i])
		if i < count - 1:
			n += _edge_normal(profile[i], profile[i + 1])
		if i == 0:
			n = _edge_normal(profile[0], profile[1])
		elif i == count - 1:
			n = _edge_normal(profile[i - 1], profile[i])
		normals.append(Vector3(n.x, n.y, 0.0).normalized())

	# Top surface
	for i in count - 1:
		var a0 := Vector3(profile[i].x, profile[i].y, -half)
		var a1 := Vector3(profile[i].x, profile[i].y, half)
		var b0 := Vector3(profile[i + 1].x, profile[i + 1].y, -half)
		var b1 := Vector3(profile[i + 1].x, profile[i + 1].y, half)
		var face: Vector3 = normals[i] + normals[i + 1]
		_tri(st, a0, b0, b1, normals[i], normals[i + 1], normals[i + 1], face)
		_tri(st, a0, b1, a1, normals[i], normals[i + 1], normals[i], face)

	# Side caps (the profile is convex, so a fan works)
	for side in [-1.0, 1.0]:
		var n := Vector3(0.0, 0.0, side)
		var z: float = half * side
		var first := Vector3(profile[0].x, profile[0].y, z)
		for i in range(1, count - 1):
			var b := Vector3(profile[i].x, profile[i].y, z)
			var c := Vector3(profile[i + 1].x, profile[i + 1].y, z)
			_tri(st, first, b, c, n, n, n, n)

	return st.commit()


func _edge_normal(a: Vector2, b: Vector2) -> Vector2:
	var e: Vector2 = b - a
	return Vector2(-e.y, e.x).normalized()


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
