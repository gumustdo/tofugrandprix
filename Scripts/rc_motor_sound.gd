class_name RCMotorSound
extends AudioStreamPlayer3D
## Procedural electric RC motor sound, generated live.
##
## Layers:
##   - motor whine: brushless motor, pitch follows motor speed
##   - gear whine: pinion/spur mesh, a non-harmonic overtone of the motor
##   - ESC tone: the high "sing" of the speed controller, loudest when the
##     motor pulls hard at low speed (launches, digging out of gravel)
##   - grit: a little filtered noise under load
## Pitch follows the drivetrain's motor_speed and loudness follows
## motor_load, both read from the Wheels node (rc_suspension.gd).

@export var wheels_path: NodePath = ^"../Wheels"

@export_group("Pitch")
## Motor tone at standstill and at top_speed (Hz).
@export var idle_frequency: float = 45.0
@export var top_frequency: float = 950.0
## Motor speed (m/s at the tyres) that maps to top_frequency.
## 0 = use the car's max_speed.
@export var top_speed: float = 0.0
## Gear whine frequency as a multiple of the motor tone.
@export var gear_ratio: float = 2.71
## Fixed ESC switching tone (Hz).
@export var esc_frequency: float = 2300.0

@export_group("Mix")
@export_range(0.0, 1.0) var motor_level: float = 0.55
@export_range(0.0, 1.0) var gear_level: float = 0.18
@export_range(0.0, 1.0) var esc_level: float = 0.06
@export_range(0.0, 1.0) var grit_level: float = 0.05
## Gravel hiss while the car slides sideways (power slides, drifts).
@export_range(0.0, 1.0) var scrub_level: float = 0.3
## Volume while coasting (no throttle) at top speed.
@export_range(0.0, 1.0) var coast_volume: float = 0.18
## How quickly the sound follows the motor (per second).
@export var response: float = 12.0

var _wheels: RCSuspension
var _playback: AudioStreamGeneratorPlayback
var _mix_rate: float = 22050.0

var _motor_phase: float = 0.0
var _gear_phase: float = 0.0
var _esc_phase: float = 0.0
var _noise_state: float = 0.0
var _scrub_low: float = 0.0
var _scrub_band: float = 0.0

# Smoothed control values (follow the targets each block).
var _speed_ratio: float = 0.0
var _load: float = 0.0
var _scrub: float = 0.0


func _ready() -> void:
	_wheels = get_node_or_null(wheels_path) as RCSuspension
	if _wheels == null:
		push_warning("RCMotorSound: no RCSuspension at %s." % wheels_path)

	if top_speed <= 0.0:
		var car_max_speed: Variant = get_parent().get("max_speed")
		top_speed = float(car_max_speed) if car_max_speed != null else 13.0
		top_speed = maxf(top_speed, 1.0)

	var generator := stream as AudioStreamGenerator
	if generator == null:
		generator = AudioStreamGenerator.new()
		generator.mix_rate = _mix_rate
		generator.buffer_length = 0.1
		stream = generator
	_mix_rate = generator.mix_rate

	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback


func _process(delta: float) -> void:
	if _playback == null:
		return

	var target_ratio: float = 0.0
	var target_load: float = 0.0
	var target_scrub: float = 0.0
	if _wheels != null:
		target_ratio = clampf(absf(_wheels.motor_speed) / top_speed, 0.0, 1.3)
		target_load = _wheels.motor_load
		var car_speed: float = _wheels.vehicle.linear_velocity.length() if _wheels.vehicle else 0.0
		target_scrub = _wheels.slide_amount * clampf(car_speed / 8.0, 0.0, 1.0)

	var frames: int = _playback.get_frames_available()
	if frames <= 0:
		return

	# Glide the control values across this block to avoid zipper noise.
	var follow: float = 1.0 - exp(-response * delta)
	var start_ratio: float = _speed_ratio
	var start_load: float = _load
	var end_ratio: float = lerpf(_speed_ratio, target_ratio, follow)
	var end_load: float = lerpf(_load, target_load, follow)
	_speed_ratio = end_ratio
	_load = end_load
	var start_scrub: float = _scrub
	_scrub = lerpf(_scrub, target_scrub, follow)

	var buffer := PackedVector2Array()
	buffer.resize(frames)
	var inv_rate: float = 1.0 / _mix_rate

	for i in frames:
		var t: float = float(i) / frames
		var ratio: float = lerpf(start_ratio, end_ratio, t)
		var pull: float = lerpf(start_load, end_load, t)

		var motor_freq: float = lerpf(idle_frequency, top_frequency, ratio)

		# Silent when parked; coasting is quiet, pulling is loud.
		var activity: float = clampf(ratio * 4.0, 0.0, 1.0)
		var volume: float = clampf(
			coast_volume * activity + pull * (0.55 + 0.45 * ratio),
			0.0,
			1.0
		)

		_motor_phase = fmod(_motor_phase + motor_freq * inv_rate, 1.0)
		_gear_phase = fmod(_gear_phase + motor_freq * gear_ratio * inv_rate, 1.0)
		_esc_phase = fmod(_esc_phase + esc_frequency * inv_rate, 1.0)

		var p: float = TAU * _motor_phase
		# Buzzy, slightly square-ish brushless tone.
		var motor: float = (
			sin(p)
			+ 0.45 * sin(2.0 * p)
			+ 0.3 * sin(3.0 * p)
			+ 0.15 * sin(5.0 * p)
		) * 0.5
		var gear: float = sin(TAU * _gear_phase)

		# ESC sings when pulling hard at low motor speed.
		var esc_amount: float = pull * clampf(1.0 - ratio * 2.5, 0.0, 1.0)
		var esc: float = sin(TAU * _esc_phase) * esc_amount

		# Low-passed noise for mechanical grit.
		_noise_state = lerpf(_noise_state, randf_range(-1.0, 1.0), 0.25)
		var grit: float = _noise_state * (0.3 + pull)

		var sample: float = volume * (
			motor_level * motor
			+ gear_level * gear * (0.3 + 0.7 * ratio)
			+ grit_level * grit
		) + esc_level * esc

		# Gravel scrub: band-passed noise (rough, hissy crunch).
		var scrub: float = lerpf(start_scrub, _scrub, t)
		if scrub > 0.001:
			var white: float = randf_range(-1.0, 1.0)
			_scrub_low = lerpf(_scrub_low, white, 0.5)
			_scrub_band = lerpf(_scrub_band, _scrub_low, 0.08)
			var crunch: float = (_scrub_low - _scrub_band) * (0.7 + 0.6 * randf())
			sample += scrub_level * scrub * crunch * 1.6

		sample = clampf(sample, -1.0, 1.0)
		buffer[i] = Vector2(sample, sample)

	_playback.push_buffer(buffer)
