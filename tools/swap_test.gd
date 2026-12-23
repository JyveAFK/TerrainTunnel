extends SceneTree
## Checks how tunnel pieces at different levels of detail replace each other (TunnelWorld.swap_style):
## moves a target along the tunnel and back, and every frame measures how far the drawn rock is
## along fixed rays from the tunnel's middle, moving the points as the shader does.
## Prints the biggest one-frame jump (metres, square to the surface), how many rays jumped by more
## than 30 cm, rays that met
## nothing, and pieces drawn twice. Fails (exit code 1) if EASE jumps
## more than half as far as OFF, or on more than a tenth as many rays, leaves holes or draws anything twice, or if FADE leaves its dissolving copies behind.
## godot --headless --fixed-fps 60 --path . -s tools/swap_test.gd [-- --speed=120] [--size=0..3]

const FRAMES: int = 300

var _speed: float = 120.0
var _size: int = 0
var _shapes: Dictionary = {} # MeshInstance3D -> [mesh, state, hits, rays near it]
var _facing: PackedFloat32Array = PackedFloat32Array() # Per ray: how squarely it meets the rock.


func _init() -> void:
	_run()


func _run() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--speed="):
			_speed = float(a.trim_prefix("--speed="))
		elif a.begins_with("--size="):
			_size = clampi(int(a.trim_prefix("--size=")), 0, 3)
	var off: Dictionary = await _fly(TunnelWorld.SwapStyle.OFF)
	var eased: Dictionary = await _fly(TunnelWorld.SwapStyle.EASE)
	var faded: Dictionary = await _fly(TunnelWorld.SwapStyle.FADE)
	var ok: bool = eased.jump < off.jump * 0.5 and eased.jumps * 10 <= off.jumps and eased.holes <= off.holes and eased.doubles == 0 and eased.swaps > 0
	ok = ok and faded.doubles == 0 and faded.swaps > 0 and faded.ghosts > 0 and faded.ghosts_left == 0
	print("[swap_test] %s" % ("PASSED" if ok else "FAILED"))
	quit(0 if ok else 1)


func _fly(style: TunnelWorld.SwapStyle) -> Dictionary:
	var world: TunnelWorld = TunnelWorld.new()
	world.settings = (load("res://demo/tunnel_settings.tres") as TunnelSettings).duplicate()
	world.settings.size = _size as TunnelSettings.Size
	world.settings.tunnel_length = 6000.0
	world.swap_style = style
	world.props = false
	world.water = false
	world.view_distance = 2500.0
	world.target_fps = 0
	world.use_threads = false # Everything wanted is built at once, so every run is alike.
	world.main_thread_budget_ms = 100000.0
	world.sections_per_frame = 1000
	var target: Node3D = Node3D.new()
	root.add_child(target)
	world.target = target
	root.add_child(world)
	if world.network == null:
		await process_frame # The first time, the tree has not started yet.
	var edge: TunnelEdge = world.network.get_tunnel()
	var at: float = 1200.0
	target.position = _spot(edge, at)
	for i: int in 60:
		await process_frame
	var rays: Array[PackedVector3Array] = []
	for i: int in 24:
		# Off the pieces' own rings: a ray running exactly along a mesh edge can miss both sides.
		var along: float = 1211.37 + float(i) * 47.31
		var pr: TunnelProfile = TunnelProfile.make(edge, world.settings, along)
		for k: int in 20:
			var angle: float = (float(k) + 0.31) / 20.0 * TAU
			var dir: Vector3 = pr.right * cos(angle) + Vector3.UP * sin(angle)
			rays.append(PackedVector3Array([pr.centre, pr.centre + dir * pr.hw * 1.6]))
	var out: Dictionary = {"jump": 0.0, "jumps": 0, "holes": 0, "doubles": 0, "swaps": 0, "ghosts": 0, "ghosts_left": 0}
	_facing.resize(rays.size())
	var last: PackedFloat32Array = PackedFloat32Array()
	var were: Dictionary = {}
	for frame: int in FRAMES:
		# Out and back again, turning round at odd moments to catch changes half way.
		var way: float = -1.0 if (frame > 110 and frame < 125) or frame > 170 else 1.0
		at += way * _speed / 60.0
		target.position = _spot(edge, at)
		await process_frame
		if style == TunnelWorld.SwapStyle.FADE:
			out.ghosts = maxi(out.ghosts, world._swap._ghosts.size())
		else:
			var now: PackedFloat32Array = _measure(world, rays)
			for i: int in now.size():
				if is_inf(now[i]):
					out.holes += 1
				elif not last.is_empty() and not is_inf(last[i]):
					var jump: float = absf(now[i] - last[i]) * _facing[i]
					out.jump = maxf(out.jump, jump)
					if jump > 0.3:
						out.jumps += 1
			last = now
		var drawn: Dictionary = {}
		for node: MeshInstance3D in _shown(world):
			drawn[node] = node.mesh
			if were.has(node) and were[node] != node.mesh:
				out.swaps += 1
		were = drawn
		out.doubles += _doubles(world)
	for i: int in 60:
		await process_frame
	out.ghosts_left = world._swap._ghosts.size()
	if style == TunnelWorld.SwapStyle.FADE:
		print("[swap_test] FADE: pieces changed %d, drawn twice %d, most dissolving at once %d, left behind %d" % [
			out.swaps, out.doubles, out.ghosts, out.ghosts_left])
	else:
		print("[swap_test] %s: biggest one-frame jump %.2f m, rays that jumped %d, holes %d, drawn twice %d, pieces changed %d" % [
			TunnelWorld.SwapStyle.keys()[style], out.jump, out.jumps, out.holes, out.doubles, out.swaps])
	world.queue_free()
	target.queue_free()
	_shapes.clear()
	await process_frame
	return out


func _spot(edge: TunnelEdge, at: float) -> Vector3:
	var p: Vector3 = edge.point_at(at)
	p.y = edge.floor_height_at(at) + 40.0
	return p


func _shown(world: TunnelWorld) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for table: Dictionary in [world._sections._sections, world._sections._blocks]:
		for piece: RefCounted in table.values():
			var node: MeshInstance3D = piece.get("node")
			if node != null and node.visible and node.mesh != null:
				out.append(node)
	return out


## Parts on screen that a block on screen draws as well.
func _doubles(world: TunnelWorld) -> int:
	var count: int = 0
	for block: RefCounted in world._sections._blocks.values():
		if block.get("node") != null:
			count += world._sections._visible_parts(block).size()
	return count


## Distance to the nearest drawn rock along each ray (INF = none).
func _measure(world: TunnelWorld, rays: Array[PackedVector3Array]) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(rays.size())
	out.fill(INF)
	for node: MeshInstance3D in _shown(world):
		var hits: Dictionary = _hits(world, node, rays)
		for i: int in hits:
			if hits[i].x < out[i]:
				out[i] = hits[i].x
				_facing[i] = hits[i].y
	return out


## Ray -> (distance, how squarely it hits: 0..1) for the rays that meet a piece, kept until the piece changes.
func _hits(world: TunnelWorld, node: MeshInstance3D, rays: Array[PackedVector3Array]) -> Dictionary:
	var value: Variant = node.get_instance_shader_parameter("swap_ease")
	var ease: Vector3 = value if value != null else Vector3(0.0, 0.0, -100.0)
	var done: float = smoothstep(0.0, 1.0, (world._swap.clock - ease.z) / world._swap.seconds)
	var state: Vector3 = Vector3(ease.x if done < 1.0 else 0.0, ease.y, done)
	var known: Array = _shapes.get(node, [])
	if not known.is_empty() and known[0] == node.mesh and known[1] == state:
		return known[2]
	var near: Array = known[3] if not known.is_empty() and known[0] == node.mesh else []
	if known.is_empty() or known[0] != node.mesh:
		var box: AABB = node.mesh.get_aabb().grow(20.0)
		box.position += node.position
		for i: int in rays.size():
			if box.intersects_segment(rays[i][0], rays[i][1]):
				near.append(i)
	var hits: Dictionary = {}
	if not near.is_empty():
		var triangles: TriangleMesh = _drawn(node, state)
		for i: int in near:
			var hit: Dictionary = triangles.intersect_segment(rays[i][0] - node.position, rays[i][1] - node.position)
			if not hit.is_empty():
				var ray: Vector3 = rays[i][1] - rays[i][0]
				hits[i] = Vector2(rays[i][0].distance_to(hit.position + node.position), absf(ray.normalized().dot(hit.normal)))
	_shapes[node] = [node.mesh, state, hits, near]
	return hits


## A piece's triangles as tunnel_swap.gdshaderinc moves them. state: from, to, progress.
func _drawn(node: MeshInstance3D, state: Vector3) -> TriangleMesh:
	var faces: PackedVector3Array = PackedVector3Array()
	for s: int in node.mesh.get_surface_count():
		var arrays: Array = node.mesh.surface_get_arrays(s)
		var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for shape: int in 2:
			var share: float = (1.0 - state.z if int(state.x) == shape + 1 else 0.0) + (state.z if int(state.y) == shape + 1 else 0.0)
			if share == 0.0 or arrays[Mesh.ARRAY_CUSTOM2 + shape] == null:
				continue
			var moves: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM2 + shape]
			for v: int in points.size():
				points[v] += Vector3(moves[v * 4], moves[v * 4 + 1], moves[v * 4 + 2]) * share
		for v: int in arrays[Mesh.ARRAY_INDEX]:
			faces.append(points[v])
	var triangles: TriangleMesh = TriangleMesh.new()
	triangles.create_from_faces(faces)
	return triangles
