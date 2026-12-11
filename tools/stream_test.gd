extends SceneTree
## Headless streaming test: starts the demo at its start point, waits for the first build,
## then flies along the tunnel and reports chunk counts, build times and props.
## godot --headless --path . -s tools/stream_test.gd -- [--speed=60] [--seconds=20] [--nothreads] [--noprops]
## Send the printed lines back if asked.

func _init() -> void:
	_run()


func _arg(name: String, def: float) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return float(a.split("=")[1])
	return def


func _run() -> void:
	var speed := _arg("speed", 60.0)
	var seconds := _arg("seconds", 20.0)
	var scene: Node = load("res://demo/demo.tscn").instantiate()
	var world: TunnelWorld = scene.get_node("TunnelWorld")
	if OS.get_cmdline_user_args().has("--nothreads"):
		world.use_threads = false
	if OS.get_cmdline_user_args().has("--noprops"):
		world.props = false
	root.add_child(scene)
	var cam: Camera3D = scene.get_node("FlyCamera")
	cam.set_process(false)
	await process_frame
	var t0 := Time.get_ticks_msec()
	var frames := 0
	var worst := 0.0
	while world.is_loading() and frames < 20000:
		var f0 := Time.get_ticks_usec()
		await process_frame
		worst = maxf(worst, float(Time.get_ticks_usec() - f0) / 1000.0)
		frames += 1
	print("[stream_test] first build: %.2f s, %d frames, chunks on screen %d, built %d, avg build %.1f ms, worst frame %.1f ms" % [
		float(Time.get_ticks_msec() - t0) / 1000.0, frames, world.get_chunk_count(), world.get_built_count(), world.get_average_build_ms(), worst])
	# Wait for props too.
	for i in 300:
		await process_frame
	print("[stream_test] props placed: %d  stats %s" % [world.get_prop_count(), world.get_stats()])
	# Fly along the nearest main tunnel.
	var info := world.describe(world.to_local(cam.global_position))
	if not info.has("edge"):
		print("[stream_test] camera not in a tunnel: ", info)
		quit()
		return
	var edge: TunnelEdge = info.edge
	var at: float = info.along
	var dir := 1.0 if at < edge.length * 0.5 else -1.0
	var time := 0.0
	worst = 0.0
	var holes := 0
	frames = 0
	var start_built := world.get_built_count()
	var t1 := Time.get_ticks_msec()
	while time < seconds:
		var dt := 1.0 / 60.0
		at = clampf(at + dir * speed * dt, 0.0, edge.length)
		var p := edge.point_at(at)
		p.y = edge.floor_height_at(at) + 40.0
		cam.global_position = world.to_global(p)
		var ahead := edge.dir_at(at) * dir
		cam.look_at(cam.global_position + Vector3(ahead.x, -0.05, ahead.z), Vector3.UP)
		var f0 := Time.get_ticks_usec()
		await process_frame
		worst = maxf(worst, float(Time.get_ticks_usec() - f0) / 1000.0)
		frames += 1
		time += dt
		if world.get_chunk_count() == 0:
			holes += 1
	var wall := float(Time.get_ticks_msec() - t1) / 1000.0
	print("[stream_test] flew %.0f m at %.0f m/s: %d frames in %.1f s (%.0f fps here), worst frame %.1f ms, chunks built %d, on screen %d, waiting %d, props %d, empty frames %d" % [
		speed * seconds, speed, frames, wall, float(frames) / wall, worst, world.get_built_count() - start_built, world.get_chunk_count(), world.get_pending_count(), world.get_prop_count(), holes])
	print("[stream_test] stats ", world.get_stats())
	quit()
