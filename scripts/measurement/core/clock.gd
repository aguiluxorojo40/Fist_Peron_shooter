extends RefCounted
## Time source of the measurement system. Every timestamp goes through now_us(); nothing else in the
## measurement core calls Time/OS directly, so tests inject a scripted clock (tests/measurement/fixtures/fake_clock.gd).
## Unit: microseconds on Godot's monotonic clock (Time.get_ticks_usec). Whether the Android clock is really
## monotonic and what its resolution is are [F] properties verified on a device, not here.


func now_us() -> int:
	return Time.get_ticks_usec()
