class_name TunnelPacer
extends RefCounted
## Decides how hard the tunnel may work, from how long frames really take.
##
## Late frames while pieces are building cut the effort at once; frames that arrive on time let
## it grow back. It remembers the effort that last caused a late frame: getting back to just
## below that is quick, going past it is slow, so it settles instead of see-sawing.
## TunnelWorld calls update() once per frame and reads the effort back. From NoiseTerrain.

const LATE: float = 1.2 ## A frame is late when it takes this many times longer than it should.
const CUT: float = 0.6 ## Each cut leaves this share of the effort.
const SETTLE_MS: float = 200.0 ## Wait after a cut, so the builders can finish what they are on.
const REGROW_MS: float = 2000.0 ## Time from no effort to full effort while below the known limit.
const PROBE_MS: float = 20000.0 ## The same, once past it.
const IGNORE_MS: float = 250.0 ## A single frame longer than this is a pause or a window being dragged, not judder.

## The frame rate to hold. 0 = always full effort.
var target_fps: int = 60
## 0 = the least (one builder), 1 = everything the settings allow.
var effort: float = 1.0
## Frames that came late while pieces were building, since the start.
var late_frames: int = 0

var _limit: float = 1.0 # Effort that last went with a late frame.
var _settle: float = 0.0 # Milliseconds until another cut is allowed.
var _long: bool = false # The last frame was over IGNORE_MS.
var _idle_mean: float = 0.0 # Frame time with no building going on, and how much it varies.
var _idle_spread: float = 0.0


## Takes the last frame's length and whether the tunnel was building during it. display_fps is the
## most the screen or a frame cap allows (0 = no limit): frames cannot come faster than that.
func update(frame_ms: float, building: bool, display_fps: float = 0.0) -> void:
	if target_fps <= 0:
		effort = 1.0
		return
	var alone: bool = frame_ms > IGNORE_MS and not _long
	_long = frame_ms > IGNORE_MS
	if alone:
		return
	var due: float = 1000.0 / float(target_fps)
	if display_fps > 0.0:
		due = maxf(due, 1000.0 / display_fps)
	if not building:
		# What the game manages without us. If that misses the target anyway, slowing the
		# tunnel down would not help, so only frames worse than this count as late.
		var sample: float = minf(frame_ms, due * 4.0)
		if _idle_mean == 0.0:
			_idle_mean = sample
		_idle_spread = lerpf(_idle_spread, absf(sample - _idle_mean), 0.05)
		_idle_mean = lerpf(_idle_mean, sample, 0.05)
	_settle = maxf(_settle - frame_ms, 0.0)
	if building and frame_ms > maxf(due, _idle_mean + 2.0 * _idle_spread) * LATE:
		late_frames += 1
		if _settle == 0.0:
			_limit = effort
			effort = effort * CUT if effort > 0.1 else 0.0
			_settle = SETTLE_MS
	elif _settle == 0.0:
		var known: bool = effort < _limit * 0.85
		effort = minf(effort + frame_ms / (REGROW_MS if known else PROBE_MS), 1.0)


## How many of these builders may run now (at least one, so detail always keeps coming).
func builders(most: int) -> int:
	return maxi(1, roundi(lerpf(1.0, float(most), effort)))


## Finished pieces are added every this many frames: 1 at full effort, 4 at the least.
func frames_per_round() -> int:
	return 1 + roundi((1.0 - effort) * 3.0)
