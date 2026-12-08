extends "res://scripts/measurement/core/clock.gd"
## Scripted clock for deterministic measurement tests: time only moves when the test says so.

var t := 0


func now_us() -> int:
	return t


func advance(dt_us: int) -> int:
	t += dt_us
	return t
