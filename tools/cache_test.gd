extends SceneTree
## Tests the cache of tunnel pieces: goes along the tunnel and back to the same spot, with the
## cache off and then on, and prints what had to be built again on the way back.
## godot --headless --path . -s tools/cache_test.gd -- [--distance=1200] [--cache-mb=100]
## Send the printed lines back if asked.

func _init() -> void:
	_run()


func _arg(name: String, def: float) -> float:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return float(a.split("=")[1])
	return def


## Waits until everything wanted is on screen. Returns the slowest frame (ms).
func _settle(world: TunnelWorld) -> float:
	var worst := 0.0
	for i in 5000:
		var t0 := Time.get_ticks_usec()
		await process_frame
		worst = maxf(worst, float(Time.get_ticks_usec() - t0) / 1000.0)
		if i > 2 and not world.is_loading():
			break
	return worst


func _run() -> void:
	var scene: Node = load("res://demo/demo.tscn").instantiate()
	var world: TunnelWorld = scene.get_node("TunnelWorld")
	world.props = false
	world.cache_memory_mb = _arg("cache-mb", world.cache_memory_mb)
	root.add_child(scene)
	var cam: Camera3D = scene.get_node("FlyCamera")
	cam.set_process(false)
	await process_frame
	var edge: TunnelEdge = world.network.get_tunnel()
	var home := minf(edge.sweeps[0].x + 1000.0, edge.length * 0.4)
	var away := minf(home + _arg("distance", 1200.0), edge.length * 0.9)
	for on: bool in [false, true]:
		world.cache_sections = on
		world.regenerate()
		cam.global_position = world.to_global(edge.point_at(home))
		await _settle(world)
		# Out in steps, as a camera would go, then straight back.
		var at := home
		while at < away:
			at = minf(at + 100.0, away)
			cam.global_position = world.to_global(edge.point_at(at))
			await _settle(world)
		var before := world.get_stats()
		var t0 := Time.get_ticks_usec()
		cam.global_position = world.to_global(edge.point_at(home))
		var worst: float = await _settle(world)
		var took := float(Time.get_ticks_usec() - t0) / 1000.0
		var after := world.get_stats()
		print("[cache_test] cache %s: back at the start in %.0f ms, %d meshes built again, %d reused, slowest frame %.1f ms, %d kept (%.1f MB)" % [
			"on" if on else "off", took, int(after.sections_built) - int(before.sections_built),
			int(after.sections_reused) - int(before.sections_reused), worst, int(after.sections_cached), float(after.section_cache_mb)])
	quit()
