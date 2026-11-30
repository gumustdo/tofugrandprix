extends Camera3D
## Race camera.
## DRIVER_STAND: stays where it is placed (the driver's rostrum) and turns
## to follow the car, zooming in as the car gets further away - the view
## a real RC racer has. CHASE: follows behind the car.
## Press C to switch between them.

enum Mode { DRIVER_STAND, CHASE }

@export var target_path: NodePath
@export var mode: Mode = Mode.DRIVER_STAND
## How quickly the camera catches up with the car (per second).
@export var follow_smoothing: float = 6.0

@export_group("Driver Stand")
## Camera (eye) height on the driver stand, metres. 0 = keep the height
## the camera was placed at. Changed from the pause menu.
@export var stand_height: float = 0.0
## The stand's mesh; it is raised / lowered to match the camera height.
@export var stand_mesh_path: NodePath
## How far above the stand's floor the driver's eyes are (m, game scale).
@export var eye_height: float = 7.0
## Width of the view (metres) around the car; smaller = more zoom.
@export var view_width_at_car: float = 22.0
@export var min_fov: float = 10.0
@export var max_fov: float = 60.0

@export_group("Chase")
@export var chase_distance: float = 7.0
@export var chase_height: float = 2.8
@export var chase_fov: float = 70.0

var _target: Node3D
var _stand_position: Vector3
var _look_point: Vector3


func _ready() -> void:
	_target = get_node_or_null(target_path) as Node3D
	_stand_position = global_position
	if _target != null:
		_look_point = _target.global_position
	if stand_height > 0.0:
		set_stand_height(stand_height)
	else:
		_update_stand_mesh()


## Moves the driver-stand camera (and the stand under it) to `height`.
func set_stand_height(height: float) -> void:
	stand_height = height
	_stand_position.y = height
	if mode == Mode.DRIVER_STAND:
		global_position = _stand_position
		_safe_look_at(_look_point)
	_update_stand_mesh()


func get_stand_height() -> float:
	return _stand_position.y


func _update_stand_mesh() -> void:
	var stand := get_node_or_null(stand_mesh_path) as Node3D
	if stand == null:
		return
	var floor_height: float = _stand_position.y - eye_height
	stand.visible = floor_height > 0.3
	if not stand.visible:
		return
	var mesh_instance := stand as MeshInstance3D
	var box_height: float = 1.0
	if mesh_instance != null and mesh_instance.mesh is BoxMesh:
		box_height = (mesh_instance.mesh as BoxMesh).size.y
	stand.scale.y = floor_height / box_height
	stand.position.y = floor_height * 0.5


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.physical_keycode == KEY_C:
		mode = Mode.CHASE if mode == Mode.DRIVER_STAND else Mode.DRIVER_STAND


func _process(delta: float) -> void:
	if _target == null:
		return

	var follow: float = 1.0 - exp(-follow_smoothing * delta)
	_look_point = _look_point.lerp(_target.global_position, follow)

	match mode:
		Mode.DRIVER_STAND:
			global_position = _stand_position
			_safe_look_at(_look_point)
			var distance: float = global_position.distance_to(_look_point)
			var wanted_fov: float = rad_to_deg(
				2.0 * atan(view_width_at_car * 0.5 / maxf(distance, 0.1))
			)
			fov = lerpf(fov, clampf(wanted_fov, min_fov, max_fov), follow)

		Mode.CHASE:
			var back: Vector3 = _target.global_basis.z
			back.y = 0.0
			if back.length_squared() < 0.001:
				back = Vector3.BACK
			back = back.normalized()
			var wanted: Vector3 = (
				_target.global_position
				+ back * chase_distance
				+ Vector3.UP * chase_height
			)
			global_position = global_position.lerp(wanted, follow)
			_safe_look_at(_target.global_position + Vector3.UP * 0.5)
			fov = lerpf(fov, chase_fov, follow)


func _safe_look_at(point: Vector3) -> void:
	var to_point: Vector3 = point - global_position
	if to_point.length_squared() < 0.0001:
		return
	if absf(to_point.normalized().dot(Vector3.UP)) > 0.999:
		return
	look_at(point, Vector3.UP)
