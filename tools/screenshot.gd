extends SceneTree
## Renders test shots of the demo to user://shots (needs a display, not --headless):
## godot --path . -s tools/screenshot.gd -- [--only=start,up] [--size=1280x720]
## "--view=name:x:y:z:pitch:yaw" renders your own views (repeatable, degrees).
## "--scene=res://demo/entrance_demo.tscn" uses another scene (its camera's start is "start").
## "--biomes" adds a shot in the middle of the nearest zone of each biome, and "--junction" one
## in the nearest junction cavern.

var shots := [
	["start", "start", 0.0, 0.0],
	["start_up", "start", 35.0, 0.0],
	["start_back", "start", 0.0, 180.0],
	["start_side", "start", -5.0, 70.0],
]


func _init() -> void:
	_run()


func _run() -> void:
	var size := Vector2i(1280, 720)
	var only := []
	var custom := []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=").split(",")
		if a.begins_with("--size="):
			var p := a.trim_prefix("--size=").split("x")
			size = Vector2i(int(p[0]), int(p[1]))
		if a.begins_with("--view="):
			var v := a.trim_prefix("--view=").split(":")
			custom.append([v[0], Vector3(float(v[1]), float(v[2]), float(v[3])), float(v[4]), float(v[5])])
	root.size = size
	var scene_path := "res://demo/demo.tscn"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			scene_path = a.trim_prefix("--scene=")
	var scene: Node = load(scene_path).instantiate()
	var world: TunnelWorld = scene.get_node("TunnelWorld")
	if OS.get_cmdline_user_args().has("--lods"):
		world.debug_lods = true
	if OS.get_cmdline_user_args().has("--nofog"):
		var env: Environment = (scene.get_node("WorldEnvironment") as WorldEnvironment).environment.duplicate()
		env.fog_enabled = false
		env.volumetric_fog_enabled = false
		(scene.get_node("WorldEnvironment") as WorldEnvironment).environment = env
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--viewdist="):
			world.view_distance = float(a.trim_prefix("--viewdist="))
	root.add_child(scene)
	var cam: Camera3D = scene.get_node("FlyCamera")
	cam.set_process(false)
	var hud: CanvasLayer = scene.get_node("HUD")
	hud.visible = OS.get_cmdline_user_args().has("--hud")
	await process_frame
	var start := cam.global_transform
	DirAccess.make_dir_recursive_absolute("user://shots")
	var list := custom if not custom.is_empty() else shots
	if OS.get_cmdline_user_args().has("--biomes"):
		list = list.duplicate()
		for b in TunnelSettings.BIOME_COUNT:
			var xf := _find_biome(world, b, world.to_local(start.origin))
			if xf != Transform3D():
				list.append(["biome_" + TunnelSettings.BIOME_NAMES[b].replace(" ", "_"), world.to_global(xf.origin), rad_to_deg(xf.basis.get_euler().x), rad_to_deg(xf.basis.get_euler().y)])
	if OS.get_cmdline_user_args().has("--junction"):
		list = list.duplicate()
		var best: TunnelEdge = null
		for e in world.network.all_edges():
			var te: TunnelEdge = e
			if te.kind == TunnelEdge.Kind.NODE and (best == null or te.points[0].distance_to(world.to_local(start.origin)) < best.points[0].distance_to(world.to_local(start.origin))):
				best = te
		if best != null:
			var c := best.points[0]
			var p := c + Vector3(best.radius[0] * 0.55, -best.floor_drop[0] + 45.0, best.radius[0] * 0.3)
			var yaw := atan2(-(c.x - p.x), -(c.z - p.z))
			list.append(["junction", world.to_global(p), -8.0, rad_to_deg(yaw)])
	for s in list:
		if not only.is_empty() and not only.has(s[0]):
			continue
		var base: Transform3D = start
		if s[1] is Vector3:
			base = Transform3D(Basis(), s[1])
		cam.global_transform = Transform3D(Basis.from_euler(Vector3(deg_to_rad(s[2]), base.basis.get_euler().y + deg_to_rad(s[3]), 0.0)), base.origin)
		world.target = cam
		await process_frame
		var waited := 0
		while (world.is_loading() or waited < 120) and waited < 6000:
			await process_frame
			waited += 1
		for i in 30:
			await process_frame
		var img := root.get_texture().get_image()
		var tag := ""
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--tag="):
				tag = "_" + a.trim_prefix("--tag=")
		var path := "user://shots/%s%s.png" % [s[0], tag]
		img.save_png(path)
		print("[screenshot] %s (%d frames, %d chunks, %d props)" % [ProjectSettings.globalize_path(path), waited, world.get_chunk_count(), world.get_prop_count()])
	quit()


## A camera spot (local to the world) in the middle of the nearest stretch of a biome.
func _find_biome(world: TunnelWorld, biome: int, near: Vector3) -> Transform3D:
	var best := Transform3D()
	var best_d := INF
	world.network.ensure(near, 6000.0)
	for e in world.network.all_edges():
		var te: TunnelEdge = e
		if te.kind != TunnelEdge.Kind.MAIN:
			continue
		var at := 200.0
		while at < te.length - 200.0:
			if te.biome_weights(at)[biome] > 0.95 and te.biome_weights(at + 300.0)[biome] > 0.9:
				var p := te.point_at(at)
				var d := p.distance_to(near)
				if d < best_d:
					best_d = d
					var dir := te.dir_at(at)
					var pos := Vector3(p.x, te.floor_height_at(at) + 28.0, p.z) - te.right_at(at) * 40.0
					best = Transform3D(Basis.from_euler(Vector3(deg_to_rad(-6.0), atan2(-dir.x, -dir.z), 0.0)), pos)
			at += 150.0
	return best
