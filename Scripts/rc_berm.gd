@tool
class_name RCBerm
extends CollisionShape3D
## A smooth banked corner (berm) that follows the track path.
##
## Across the track the surface curves up from flat at its inside edge to
## its full height at the barrier, so wheels roll onto it without a step.
## Along the track it fades in from nothing over `ramp_length` and fades
## out again at the end, so there is no face to hit head-on.
## Builds its own collision and mesh, live in the editor.
## Put it directly under a StaticBody3D (with rc_surface.gd for dirt).

## The track's centre-line Path3D.
@export var track_path: NodePath:
	set(value):
		track_path = value
		_rebuild()
## Where the berm starts and ends, as distance along the track path (m).
## End may be smaller than start if the berm crosses the start line.
@export var start_offset: float = 0.0:
	set(value):
		start_offset = value
		_rebuild()
@export var end_offset: float = 30.0:
	set(value):
		end_offset = value
		_rebuild()
## Which side of the track: 1 = right of the driving direction, -1 = left.
## Berms go on the outside of the corner.
@export_enum("Left:-1", "Right:1") var side: int = 1:
	set(value):
		side = value
		_rebuild()
## Distance from the centre line to the top (outer) edge of the berm.
@export var outer_distance: float = 4.5:
	set(value):
		outer_distance = value
		_rebuild()
## How far the berm reaches in from its outer edge toward the centre.
@export var berm_width: float = 3.2:
	set(value):
		berm_width = maxf(value, 0.2)
		_rebuild()
## Height at the outer edge. Keep it below the barrier (~0.9 m).
@export var height: float = 0.8:
	set(value):
		height = maxf(value, 0.0)
		_rebuild()
## Length over which the berm rises from flat at each end (m).
@export var ramp_length: float = 7.0:
	set(value):
		ramp_length = maxf(value, 0.1)
		_rebuild()
## Spacing of the generated surface along the track (m).
@export var step: float = 0.5:
	set(value):
		step = maxf(value, 0.1)
		_rebuild()
@export_range(2, 24) var cross_segments: int = 8:
	set(value):
		cross_segments = value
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
	var path := get_node_or_null(track_path) as Path3D
	if path == null or path.curve == null or path.curve.point_count < 2:
		return
	var curve: Curve3D = path.curve
	var length: float = curve.get_baked_length()
	if length <= 0.0:
		return

	var span: float = end_offset - start_offset
	if span <= 0.0:
		span += length # crosses the start line
	var rows: int = maxi(int(ceil(span / step)), 2)

	# grid[row][col] in this node's local space
	var grid: Array[PackedVector3Array] = []
	for r in rows + 1:
		var along: float = span * float(r) / rows
		var offset: float = fposmod(start_offset + along, length)
		var centre: Vector3 = _point(path, curve, offset)
		var ahead: Vector3 = _point(path, curve, fposmod(offset + 1.0, length))
		var behind: Vector3 = _point(path, curve, fposmod(offset - 1.0, length))
		var forward: Vector3 = ahead - behind
		forward.y = 0.0
		forward = forward.normalized()
		var right: Vector3 = forward.cross(Vector3.UP)

		# Fade in / out along the track (smoothstep, flat at both ends).
		var fade: float = (
			smoothstep(0.0, ramp_length, along)
			* smoothstep(0.0, ramp_length, span - along)
		)

		var row := PackedVector3Array()
		for c in cross_segments + 1:
			var t: float = float(c) / cross_segments # 0 inside edge, 1 outer edge
			var lateral: float = outer_distance - berm_width * (1.0 - t)
			var h: float = height * fade * t * t # flat where it starts
			# +1 cm keeps the flat edges from flickering against the ground.
			var world: Vector3 = centre + right * (lateral * side) + Vector3.UP * (h + 0.01)
			row.append(to_local(world))
		grid.append(row)

	_build(grid)


func _point(path: Path3D, curve: Curve3D, offset: float) -> Vector3:
	return path.to_global(curve.sample_baked(offset))


func _build(grid: Array[PackedVector3Array]) -> void:
	var faces := PackedVector3Array()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rows: int = grid.size()
	var cols: int = grid[0].size()
	for r in rows - 1:
		for c in cols - 1:
			var a: Vector3 = grid[r][c]
			var b: Vector3 = grid[r + 1][c]
			var d: Vector3 = grid[r][c + 1]
			var e: Vector3 = grid[r + 1][c + 1]
			faces.append_array(PackedVector3Array([a, b, e, a, e, d]))
			_tri(st, a, b, e)
			_tri(st, a, e, d)

	# Outer wall down to the ground, so the berm looks solid from the side.
	for r in rows - 1:
		var top0: Vector3 = grid[r][cols - 1]
		var top1: Vector3 = grid[r + 1][cols - 1]
		var g0 := Vector3(top0.x, grid[r][0].y, top0.z)
		var g1 := Vector3(top1.x, grid[r + 1][0].y, top1.z)
		if top0.y - g0.y > 0.001 or top1.y - g1.y > 0.001:
			faces.append_array(PackedVector3Array([g0, top0, top1, g0, top1, g1]))
			_tri(st, g0, top0, top1)
			_tri(st, g0, top1, g1)

	var concave := ConcavePolygonShape3D.new()
	concave.backface_collision = true
	concave.set_faces(faces)
	shape = concave

	if _mesh_instance == null:
		_mesh_instance = MeshInstance3D.new()
		_mesh_instance.name = "BermMesh"
		# Internal child: rebuilt from the settings, not saved in the scene.
		add_child(_mesh_instance, false, Node.INTERNAL_MODE_BACK)
	st.generate_normals()
	_mesh_instance.mesh = st.commit()
	_mesh_instance.material_override = material


## Adds an upward-facing triangle (Godot's front faces are clockwise).
func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	# Face the triangle up / outward: flip if its normal points down.
	if n.y > 0.0 or (absf(n.y) < 0.0001 and n.length_squared() > 0.0):
		var t: Vector3 = b
		b = c
		c = t
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
