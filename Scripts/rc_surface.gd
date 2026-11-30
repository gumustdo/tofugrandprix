class_name RCSurface
extends StaticBody3D
## Ground surface for the RC buggy's tyres.
## Put this script on a StaticBody3D (e.g. the track ground).
## Bodies without it count as hard, grippy ground.
##
## Gravel model: a loose layer sits on a hard base. Rolling on top of the
## loose layer gives little grip. When a tyre spins or slides it digs
## down through the gravel; the deeper it digs, the more it bites into
## the hard surface underneath (more grip) but the more gravel it has to
## plough through (more drag). Rolling freely, the tyre climbs back up.

@export var is_loose: bool = true

@export_group("Grip")
## Grip multiplier on top of the loose gravel.
@export var loose_grip: float = 0.65
## Grip multiplier once the tyre has dug down to the hard base.
@export var packed_grip: float = 1.05

@export_group("Digging")
## Thickness of the loose layer (metres, game scale).
@export var loose_depth: float = 0.05
## Depth dug per second, per m/s of tyre slip above the threshold.
@export var dig_rate: float = 0.03
## Slip speed (m/s) below which the tyre does not dig.
@export var dig_threshold: float = 1.0
## How fast a rolling tyre climbs back on top of the gravel (m/s).
@export var settle_rate: float = 0.05

@export_group("Drag")
## Extra rolling drag per tyre on loose gravel (N per m/s).
@export var loose_drag: float = 0.03
## Extra drag per tyre when fully dug in (N per m/s), on top of loose_drag.
@export var dug_drag: float = 0.15

@export_group("Particles")
@export var throws_particles: bool = true
## Slip speed (m/s) at which the spray reaches full strength.
@export var full_spray_slip: float = 5.0


func get_dig_fraction(dig_depth: float) -> float:
	if not is_loose or loose_depth <= 0.0:
		return 1.0
	return clampf(dig_depth / loose_depth, 0.0, 1.0)


func get_grip(dig_depth: float) -> float:
	if not is_loose:
		return packed_grip
	return lerpf(loose_grip, packed_grip, get_dig_fraction(dig_depth))


func get_drag(dig_depth: float) -> float:
	if not is_loose:
		return 0.0
	return loose_drag + dug_drag * get_dig_fraction(dig_depth)


## Returns the new dig depth for a tyre slipping at slip_speed.
func update_dig(dig_depth: float, slip_speed: float, delta: float) -> float:
	if not is_loose:
		return 0.0
	if slip_speed > dig_threshold:
		dig_depth += dig_rate * (slip_speed - dig_threshold) * delta
	else:
		dig_depth -= settle_rate * delta
	return clampf(dig_depth, 0.0, loose_depth)


## 0..1 spray strength for a tyre scrubbing the surface at slip_speed.
func get_spray_strength(slip_speed: float) -> float:
	if not (is_loose and throws_particles):
		return 0.0
	return clampf(
		(slip_speed - dig_threshold * 0.5) / maxf(full_spray_slip, 0.01),
		0.0,
		1.0
	)
