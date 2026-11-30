class_name MarshalManager
extends Node3D
## Looks after the track marshals (RCMarshal children).
## The RaceManager asks for a rescue when the car is flipped or off the
## track; the nearest free marshal goes to fetch it.

@export var car_path: NodePath = ^"../RCBuggy"
@export var race_manager_path: NodePath = ^"../RaceManager"

var _car: RigidBody3D
var _race: Node
var _active: RCMarshal


func _ready() -> void:
	_car = get_node_or_null(car_path) as RigidBody3D
	_race = get_node_or_null(race_manager_path)
	for marshal in get_marshals():
		marshal.watch_target = _car
		marshal.rescue_finished.connect(_on_rescue_finished)


func get_marshals() -> Array[RCMarshal]:
	var list: Array[RCMarshal] = []
	for child in get_children():
		if child is RCMarshal:
			list.append(child)
	return list


func is_rescuing() -> bool:
	return _active != null


## Sends the nearest free marshal. Returns false if nobody can go.
func request_rescue() -> bool:
	if _car == null:
		return false
	if _active != null:
		return true
	var best: RCMarshal = null
	var best_dist: float = INF
	for marshal in get_marshals():
		if marshal.is_busy():
			continue
		var d: float = marshal.global_position.distance_to(_car.global_position)
		if d < best_dist:
			best_dist = d
			best = marshal
	if best == null:
		return false
	_active = best
	best.start_rescue(_car, _race)
	return true


func cancel_rescue() -> void:
	if _active != null:
		_active.cancel()
		_active = null


func _on_rescue_finished() -> void:
	_active = null
