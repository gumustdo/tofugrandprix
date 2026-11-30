@tool
class_name RCWhoops
extends CollisionShape3D
## A whoops section: a row of smooth, continuous bumps (a cosine wave),
## gentle enough for raycast wheels to ride over instead of hitting a
## wall. Builds its own collision and mesh, live in the editor.
## Runs along local X, centred on this node; starts and ends flat.
## Put it directly under a StaticBody3D (with rc_surface.gd for dirt).

@export_range(1, 30) var bump_count: int = 6:
	set(value):
		bump_count = value
		_rebuild()
## Distance from one crest to the next (metres).
@export var wavelength: float = 3.5:
	set(value):
		wavelength = maxf(value, 0.2)
		_rebuild()
## Crest height above the troughs. Keep the steepest slope (shown in the
## description) under ~20 degrees so the chassis doesn't catch.
@export var bump_height: float = 0.3:
	set(value):
		bump_height = maxf(value, 0.0)
		_rebuild()
@export var width: float = 9.0:
	set(value):
		width = maxf(value, 0.1)
		_rebuild()
@export_range(4, 48) var segments_per_bump: int = 16:
	set(value):
		segments_per_bump = value
		_rebuild()
@export var material: Material:
	set(value):
		material = value
		_rebuild()

var _mesh_instance: MeshInstance3D


func _ready() -> void:
	_rebuild()


## Steepest slope of the bumps, in degrees.
func get_max_slope_deg() -> float:
	return rad_to_deg(atan(PI * bump_height / wavelength))


func get_profile() -> PackedVector2Array:
	var total: float = wavelength * bump_count
	var steps: int = segments_per_bump * bump_count
	var profile := PackedVector2Array()
	for i in steps + 1:
		var d: float = total * float(i) / steps
		var y: float = bump_height * 0.5 * (1.0 - cos(TAU * d / wavelength))
		profile.append(Vector2(d - total * 0.5, y))
	return profile


func _rebuild() -> void:
	if not is_inside_tree():
		return

	var profile: PackedVector2Array = get_profile()
	var half: float = width * 0.5

	# Collision: the wave is not convex, so use a triangle surface.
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
		_mesh_instance.name = "WhoopsMesh"
		# Internal child: rebuilt from the settings, not saved in the scene.
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_BACK)
	_mesh_instance.mesh = _build_mesh(profile)
	_mesh_instance.material_override = material


func _build_mesh(profile: PackedVector2Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half: float = width * 0.5
	var count: int = profile.size()

	# Smooth normals along the wave.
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

		# Side walls down to the ground (looks solid from the track edge).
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
