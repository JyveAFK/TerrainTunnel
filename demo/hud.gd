extends Label
## On-screen read-out: frame rate, where you are (tunnel, biome), chunks and props.

@export var world: TunnelWorld
@export var camera: Camera3D

var _done := 0
var _total := 0
var _info := {}
var _info_time := 0.0


func _ready() -> void:
	if world != null:
		world.progress.connect(func(done: int, total: int) -> void:
			_done = done
			_total = total)


func _process(delta: float) -> void:
	if world == null or camera == null:
		return
	var p := world.to_local(camera.global_position)
	_info_time -= delta
	if _info_time <= 0.0:
		_info = world.describe(p)
		_info_time = 0.25
	var state := "ready"
	if world.is_loading():
		state = "building chunks %d / %d" % [_done, _total]
	var where := "in the rock"
	if _info.has("edge"):
		where = "%s tunnel, %.0f m along, %.0f m across, %.0f m above the floor   biome: %s" % [
			_info.kind, _info.along, _info.across, _info.above_floor, _info.biome]
		if _info.biome == "residential":
			where += " (%s)" % ("village" if _info.urban < 0.33 else ("town" if _info.urban < 0.66 else "city"))
	text = "%d fps   %s\nposition %.0f, %.0f, %.0f   speed %.0f m/s\n%s\nchunks on screen %d   waiting %d   built %d (avg %.1f ms)   props %d\nbuilding at once %d of %d   late frames %d\nRight mouse or Tab: look   WASD QE: fly   Shift: fast   Wheel: speed" % [
		Engine.get_frames_per_second(), state, p.x, p.y, p.z, camera.speed, where,
		world.get_chunk_count(), world.get_pending_count(), world.get_built_count(), world.get_average_build_ms(), world.get_prop_count(),
		world.get_builder_limit(), world.get_max_builders(), world.get_late_frame_count()]
