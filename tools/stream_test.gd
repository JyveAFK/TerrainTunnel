extends SceneTree
## Headless streaming test: starts the demo at its start point, waits for the first build,
## then flies along the tunnel and reports chunk counts, build times and props.
## godot --headless --path . -s tools/stream_test.gd -- [--speed=60] [--seconds=20] [--lod_distance=1.8] [--view_distance=4000] [--nothreads] [--noprops]
## Send the printed lines back if asked.

func _init() -> void:
	_run()


func _arg(name: String, def: float) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return float(a.split("=")[1])
	return def


func settings_max_lod(world: TunnelWorld) -> int:
	return world.settings.section_lod_max


func _run() -> void:
	var speed := _arg("speed", 60.0)
	var seconds := _arg("seconds", 20.0)
	var scene: Node = load("res://demo/demo.tscn").instantiate()
	var world: TunnelWorld = scene.get_node("TunnelWorld")
	if OS.get_cmdline_user_args().has("--nothreads"):
		world.use_threads = false
	world.lod_distance = _arg("lod_distance", world.lod_distance)
	world.view_distance = _arg("view_distance", world.view_distance)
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
	print("[stream_test] first build: %.2f s, %d frames, sections %d, cave-field chunks %d, worst frame %.1f ms" % [
		float(Time.get_ticks_msec() - t0) / 1000.0, frames, int(world.get_stats().get("sections", 0)), world.get_chunk_count(), worst])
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
	var lag_sum := 0.0
	var lag_n := 0
	var lag_ok := 0
	frames = 0
	var start_built := world.get_built_count()
	var t1 := Time.get_ticks_msec()
	var last_us := Time.get_ticks_usec()
	while time < seconds:
		# Real time, so the speed means the same on every machine.
		var now_us := Time.get_ticks_usec()
		var dt := minf(float(now_us - last_us) / 1.0e6, 0.1)
		last_us = now_us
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
		# Nothing drawn under the camera (no section there yet).
		if world.section_lod_at(edge, at).x < 0 and edge.sweep_index(at) >= 0:
			holes += 1
		if frames % 30 == 0:
			# Detail under the camera and 150 m ahead, on the floor: wanted minus shown.
			for ahead_m: float in [0.0, 150.0]:
				var s_at := clampf(at + dir * ahead_m, 0.0, edge.length)
				# Terraced sections: level 0 is the finest, so shown minus wanted.
				var sl := world.section_lod_at(edge, s_at)
				if sl.y >= 0:
					lag_sum += float(sl.x - sl.y) if sl.x >= 0 else float(settings_max_lod(world) + 1 - sl.y)
					lag_n += 1
					if sl.x == sl.y:
						lag_ok += 1
					continue
				var q := edge.point_at(s_at)
				q.y = edge.floor_height_at(s_at) + 1.0
				var l := world.lod_at(q)
				if l.y >= 0:
					lag_sum += float(l.y - maxi(l.x, 0)) if l.x >= 0 else float(l.y + 1)
					lag_n += 1
					if l.x == l.y:
						lag_ok += 1
	var wall := float(Time.get_ticks_msec() - t1) / 1000.0
	print("[stream_test] flew %.0f m at %.0f m/s: %d frames in %.1f s (%.0f fps here), worst frame %.1f ms, chunks built %d, on screen %d, waiting %d, props %d, frames with nothing under the camera %d" % [
		speed * seconds, speed, frames, wall, float(frames) / wall, worst, world.get_built_count() - start_built, world.get_chunk_count(), world.get_pending_count(), world.get_prop_count(), holes])
	print("[stream_test] detail near camera: %d%% of samples at full detail, %.2f levels short on average" % [
		roundi(100.0 * float(lag_ok) / maxf(float(lag_n), 1.0)), lag_sum / maxf(float(lag_n), 1.0)])
	print("[stream_test] stats ", world.get_stats())
	quit()
