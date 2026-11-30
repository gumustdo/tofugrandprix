class_name RCServoSound
extends AudioStreamPlayer3D
## Procedural steering servo sound, generated live.
##
## - Moving: the servo motor's whine plus the rasp of its gear train.
##   Pitch rises with servo speed and drops when the tyres load it up.
## - Holding under load: the quiet buzz digital servos make while they
##   strain to hold an angle (their ~333 Hz update rate).
## Reads servo_motion and servo_load from the car (rc_chassis_controller.gd).

@export_group("Pitch")
## Servo whine at slow and full speed (Hz).
@export var low_frequency: float = 420.0
@export var high_frequency: float = 900.0
## How much the pitch drops at full load (0..1).
@export_range(0.0, 1.0) var load_pitch_drop: float = 0.3
## Gear rasp frequency as a fraction of the whine.
@export var gear_rasp_ratio: float = 0.14
## Digital servo holding buzz (Hz).
@export var hold_frequency: float = 333.0

@export_group("Mix")
@export_range(0.0, 1.0) var move_volume: float = 0.35
@export_range(0.0, 1.0) var hold_volume: float = 0.07
## How quickly the sound follows the servo (per second).
@export var response: float = 30.0

var _car: Node
var _playback: AudioStreamGeneratorPlayback
var _mix_rate: float = 22050.0

var _whine_phase: float = 0.0
var _rasp_phase: float = 0.0
var _hold_phase: float = 0.0
var _noise_state: float = 0.0

var _motion: float = 0.0
var _load: float = 0.0


func _ready() -> void:
	_car = get_parent()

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

	var target_motion: float = 0.0
	var target_load: float = 0.0
	if _car != null:
		var motion: Variant = _car.get("servo_motion")
		var servo_load: Variant = _car.get("servo_load")
		target_motion = float(motion) if motion != null else 0.0
		target_load = float(servo_load) if servo_load != null else 0.0

	var frames: int = _playback.get_frames_available()
	if frames <= 0:
		return

	var follow: float = 1.0 - exp(-response * delta)
	var start_motion: float = _motion
	var start_load: float = _load
	_motion = lerpf(_motion, target_motion, follow)
	_load = lerpf(_load, target_load, follow)

	var buffer := PackedVector2Array()
	buffer.resize(frames)
	var inv_rate: float = 1.0 / _mix_rate

	for i in frames:
		var t: float = float(i) / frames
		var motion: float = lerpf(start_motion, _motion, t)
		var strain: float = clampf(lerpf(start_load, _load, t), 0.0, 1.5)

		var freq: float = lerpf(low_frequency, high_frequency, motion)
		freq *= 1.0 - load_pitch_drop * clampf(strain, 0.0, 1.0)

		_whine_phase = fmod(_whine_phase + freq * inv_rate, 1.0)
		_rasp_phase = fmod(_rasp_phase + freq * gear_rasp_ratio * inv_rate, 1.0)
		_hold_phase = fmod(_hold_phase + hold_frequency * inv_rate, 1.0)

		var p: float = TAU * _whine_phase
		var whine: float = (
			sin(p) + 0.5 * sin(2.0 * p) + 0.3 * sin(3.0 * p)
		) * 0.55
		# Gear teeth: the whine chatters at a lower rate.
		var rasp: float = 0.65 + 0.35 * sin(TAU * _rasp_phase)
		_noise_state = lerpf(_noise_state, randf_range(-1.0, 1.0), 0.4)

		var moving: float = smoothstep(0.02, 0.25, motion)
		var move_sound: float = moving * move_volume * (
			whine * rasp + 0.25 * _noise_state
		)

		# Holding buzz: a thin square-ish pulse when straining, not moving.
		var hold_amount: float = clampf(strain, 0.0, 1.0) * (1.0 - moving)
		var pulse: float = 1.0 if _hold_phase < 0.2 else -0.25
		var hold_sound: float = hold_amount * hold_volume * pulse

		var sample: float = clampf(move_sound + hold_sound, -1.0, 1.0)
		buffer[i] = Vector2(sample, sample)

	_playback.push_buffer(buffer)
