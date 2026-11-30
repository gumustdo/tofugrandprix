class_name MarshalManager
extends Node3D
## Looks after the track marshals (RCMarshal children).
## A car's RaceManager asks for a rescue when it is flipped or off the
## track; the nearest free marshal goes to fetch it. Several cars can be
## rescued at once by different marshals. Idle marshals watch whichever
## car is nearest to them.

@export var car_path: NodePath = ^"../RCBuggy"
@export var race_manager_path: NodePath = ^"../RaceManager"

var _default_car: RigidBody3D
var _default_race: Node
var _active: Dictionary = {} # car -> RCMarshal


func _ready() -> void:
	_default_car = get_node_or_null(car_path) as RigidBody3D
	_default_race = get_node_or_null(race_manager_path)
	for marshal in get_marshals():
		marshal.watch_target = _default_car
		marshal.rescue_finished.connect(_on_rescue_finished.bind(marshal))


func _process(_delta: float) -> void:
	# Idle marshals keep an eye on the nearest car.
	var cars: Array[Node] = get_tree().get_nodes_in_group("rc_cars")
	if cars.is_empty():
		return
	for marshal in get_marshals():
		var nearest: Node3D = null
		var best: float = INF
		for car in cars:
			var car_3d := car as Node3D
			if car_3d == null:
				continue
			var d: float = marshal.global_position.distance_squared_to(car_3d.global_position)
			if d < best:
				best = d
				nearest = car_3d
		marshal.watch_target = nearest


func get_marshals() -> Array[RCMarshal]:
	var list: Array[RCMarshal] = []
	for child in get_children():
		if child is RCMarshal:
			list.append(child)
	return list


func is_rescuing(car: Node = null) -> bool:
	if car == null:
		return not _active.is_empty()
	return _active.has(car)


## Sends the nearest free marshal to `car`. Returns false if nobody can go.
func request_rescue(car: RigidBody3D = null, race_manager: Node = null) -> bool:
	if car == null:
		car = _default_car
	if race_manager == null:
		race_manager = _default_race
	if car == null:
		return false
	if _active.has(car):
		return true
	var best: RCMarshal = null
	var best_dist: float = INF
	for marshal in get_marshals():
		if marshal.is_busy():
			continue
		var d: float = marshal.global_position.distance_to(car.global_position)
		if d < best_dist:
			best_dist = d
			best = marshal
	if best == null:
		return false
	_active[car] = best
	best.start_rescue(car, race_manager)
	return true


func cancel_rescue(car: Node = null) -> void:
	if car == null:
		car = _default_car
	if _active.has(car):
		var marshal: RCMarshal = _active[car]
		_active.erase(car)
		if is_instance_valid(marshal):
			marshal.cancel()


func _on_rescue_finished(marshal: RCMarshal) -> void:
	for car in _active.keys():
		if _active[car] == marshal:
			_active.erase(car)
			break
