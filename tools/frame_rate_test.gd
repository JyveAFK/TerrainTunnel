extends SceneTree
## Checks target_fps. First the pacer alone, fed made-up frame times. Then a flight with a
## pretend game that fills most of each frame on several threads: with target_fps off and on in turn,
## it prints how many frames came late and how many pieces were built.
## Fails with an exit code if the pacer misbehaves (the flight's numbers depend on the machine).
## Run: godot --headless --path . -s tools/frame_rate_test.gd
## Options after "--": --fps=30, --seconds=8 (per flight), --load=8 (ms of game work per
## frame), --game-threads=3, --jobs=6, --rounds=2, --speed=60 (metres per second).

var _failed: int = 0
var _options: Dictionary = {"fps": 60.0, "seconds": 8.0, "load": 8.0, "game-threads": 3.0, "jobs": 6.0, "rounds": 2.0, "speed": 60.0}
var _spin_rate: float = 0.0 # Loops per millisecond.
var _quit_game: bool = false
var _go: Array[Semaphore] = []
var _done: Semaphore = Semaphore.new()


func _init() -> void:
	for a: String in OS.get_cmdline_user_args():
		var parts: PackedStringArray = a.trim_prefix("--").split("=")
		if parts.size() == 2 and _options.has(parts[0]):
			_options[parts[0]] = float(parts[1])
	_run()


func _run() -> void:
	_check_pacer()
	Engine.max_fps = int(_options["fps"])
	var threads: Array[Thread] = []
	for i: int in int(_options["game-threads"]):
		_go.append(Semaphore.new())
		var thread: Thread = Thread.new()
		thread.start(_game_thread.bind(_go[i]))
		threads.append(thread)
	for i: int in int(_options["rounds"]):
		await _fly(0)
		await _fly(int(_options["fps"]))
	_quit_game = true
	for i: int in threads.size():
		_go[i].post()
		threads[i].wait_to_finish()
	print("RESULT: ", "ok" if _failed == 0 else "%d checks FAILED" % _failed)
	quit(1 if _failed > 0 else 0)


func _check(what: String, ok: bool) -> void:
	print("%s: %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_failed += 1


func _feed(pacer: TunnelPacer, frame_ms: float, seconds: float, building: bool = true, display: float = 0.0) -> void:
	for i: int in int(seconds * 1000.0 / frame_ms):
		pacer.update(frame_ms, building, display)


func _check_pacer() -> void:
	var p: TunnelPacer = TunnelPacer.new()
	_feed(p, 16.7, 5.0)
	_check("on-time frames keep full effort", p.effort == 1.0 and p.builders(6) == 6)
	p.update(34.0, true)
	_check("one late frame cuts the builders", p.builders(6) < 6)
	_feed(p, 34.0, 4.0)
	_check("steady late frames go down to one builder", p.builders(6) == 1 and p.frames_per_round() == 4)
	_feed(p, 16.7, 30.0)
	_check("it comes back once frames are on time", p.effort == 1.0)
	p = TunnelPacer.new()
	p.target_fps = 30
	_feed(p, 33.4, 5.0)
	_check("33 ms frames are fine for a 30 fps target", p.effort == 1.0)
	_feed(p, 50.0, 4.0)
	_check("50 ms frames are not", p.builders(6) == 1)
	p = TunnelPacer.new()
	_feed(p, 25.0, 3.0, false)
	_feed(p, 25.0, 3.0)
	_check("a game that runs at 40 fps by itself is not held back", p.effort == 1.0)
	p = TunnelPacer.new()
	_feed(p, 20.0, 3.0, true, 50.0)
	_check("a 50 Hz screen does not count as late", p.effort == 1.0)
	p = TunnelPacer.new()
	p.update(900.0, true)
	_check("one very long frame (a pause) is ignored", p.effort == 1.0)
	_feed(p, 400.0, 8.0)
	_check("very long frames in a row are not", p.builders(6) == 1)
	p = TunnelPacer.new()
	p.target_fps = 0
	_feed(p, 100.0, 3.0)
	_check("off = always full effort", p.effort == 1.0)
	# A pretend machine that is late whenever more than 3 of 6 builders run.
	p = TunnelPacer.new()
	var late: int = 0
	var built: int = 0
	for i: int in 3600:
		var busy: int = p.builders(6)
		built += busy
		if i > 600 and busy > 3:
			late += 1
		p.update(30.0 if busy > 3 else 16.7, true)
	print("      room for 3 builders: %.1f used on average, %.1f%% of frames late once settled" % [built / 3600.0, late / 30.0])
	_check("it settles just under what the machine can take", late < 60 and built > 3600 * 2)


# ---------------------------------------------------------------- the flight

func _spin(ms: float) -> void:
	# A fixed amount of work, not of time: it takes longer when the processor is shared.
	var x: float = 0.5
	for i: int in int(ms * _spin_rate):
		x = x * 1.0001 + 0.1


func _game_thread(go: Semaphore) -> void:
	while true:
		go.wait()
		if _quit_game:
			return
		_spin(_options["load"])
		_done.post()


func _fly(fps: int) -> void:
	if _spin_rate == 0.0:
		_spin_rate = 100000.0
		var start: int = Time.get_ticks_usec()
		_spin(1.0)
		_spin_rate = 100000.0 / (float(Time.get_ticks_usec() - start) / 1000.0)
	var world: TunnelWorld = TunnelWorld.new()
	world.settings = load("res://demo/tunnel_settings.tres")
	world.target_fps = fps
	world.max_jobs = int(_options["jobs"])
	world.cache_sections = false
	var target: Node3D = Node3D.new()
	target.position = Vector3(0, -400, -1000)
	world.target = target
	root.add_child(target)
	root.add_child(world)
	await process_frame
	var edge: TunnelEdge = world.network.get_tunnel()
	var at: float = 1000.0
	while not world._filled:
		await process_frame
	var built: int = world.get_stats().sections_built
	var tiles: int = world.get_stats().prop_tiles
	var times: Array[float] = []
	var builders: float = 0.0
	var last: int = Time.get_ticks_usec()
	var total: float = 0.0
	while total < _options["seconds"] * 1000.0:
		for go: Semaphore in _go:
			go.post()
		_spin(_options["load"])
		for go: Semaphore in _go:
			_done.wait()
		await process_frame
		var now: int = Time.get_ticks_usec()
		var ms: float = float(now - last) / 1000.0
		last = now
		total += ms
		times.append(ms)
		builders += world.get_builder_limit()
		at += _options["speed"] * ms * 0.001
		target.position = edge.point_at(at) - Vector3(0.0, 400.0, 0.0)
	var late: int = 0
	for ms: float in times:
		if ms > 1000.0 / _options["fps"] * TunnelPacer.LATE:
			late += 1
	times.sort()
	print("target %-3s  late frames %5.1f%%   median %5.1f ms   99%% under %5.1f ms   worst %5.1f ms   builders %.1f   pieces built %d, tiles of props %d" % [
		str(fps) if fps > 0 else "off", 100.0 * late / times.size(), times[times.size() / 2], times[int(times.size() * 0.99)],
		times[-1], builders / times.size(), int(world.get_stats().sections_built) - built,
		int(world.get_stats().prop_tiles) - tiles])
	world.queue_free()
	target.queue_free()
	await process_frame
