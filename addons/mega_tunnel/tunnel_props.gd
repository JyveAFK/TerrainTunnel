class_name TunnelProps
extends Node3D
## The buildings, trees, rocks and other props on the tunnel floors, by biome:
## - residential: villages of cottages, towns of houses, cities of tall blocks, in rows
##   along both banks facing the river, with gaps for the cross streets the rock shader paints;
## - industrial: warehouses, tank farms and chimney stacks;
## - park: clumps of trees and bushes, lamps;
## - farmland: the field patchwork's tree-lined edges and woods, and farmsteads;
## - pools: reeds round the water, rocks;
## - bare rock: boulders and stalagmite spires.
##
## Placed in tiles along each tunnel (TILE metres long) on worker threads, as one
## MultiMeshInstance3D per mesh per tile, with visibility ranges. Every prop is set on the
## real floor (found in the field) and skipped where there is no flat floor or no headroom.

const TILE := 200.0

enum Cat { COTTAGE, HOUSE, BLOCK, WAREHOUSE, TANKS, STACK, FARMHOUSE, BARN, SILO, SHED, TREE, CONIFER, BUSH, ROCK, SPIRE, REEDS, LAMP }
## Furthest each kind is drawn (metres).
const RANGES := [2600.0, 3000.0, 4200.0, 4200.0, 3500.0, 5000.0, 2500.0, 3000.0, 3000.0, 1800.0, 1600.0, 1600.0, 800.0, 1500.0, 3500.0, 500.0, 900.0]

var _world: TunnelWorld
var _settings: TunnelSettings
var _set: TunnelPropSet
var _fields: TunnelFields
var _meshes: Array = []      # per category: Array of Mesh
var _material: Material
var _tiles := {}             # Vector3i(edge id, tile, 0) -> Node3D (or null while building)
var _running := {}           # same key -> task id
var _results: Array = []
var _mutex := Mutex.new()
var _last := Vector3(INF, INF, INF)
var _closing := false
var _instances := 0


func setup(world: TunnelWorld, settings: TunnelSettings, prop_set: TunnelPropSet) -> void:
	_world = world
	_settings = settings
	_set = prop_set if prop_set != null else TunnelPropSet.new()
	_fields = TunnelFields.new(settings.seed)
	_material = ShaderMaterial.new()
	(_material as ShaderMaterial).shader = load("res://addons/mega_tunnel/shaders/tunnel_props.gdshader")
	_build_library()


func shutdown() -> void:
	_closing = true
	for key in _running.keys():
		WorkerThreadPool.wait_for_task_completion(_running[key])
	_running.clear()


func clear() -> void:
	for n in _tiles.values():
		if n != null:
			(n as Node).queue_free()
	_tiles.clear()
	_last = Vector3(INF, INF, INF)


func get_instance_count() -> int:
	return _instances


func get_tile_count() -> int:
	return _tiles.size()


func _pick(own: Array, fallback: Array) -> Array:
	var out: Array = []
	for m in own:
		if m != null:
			out.append(m)
	return out if not out.is_empty() else fallback


func _build_library() -> void:
	var T := TunnelTownPlaceholders
	var F := TunnelFarmPlaceholders
	var I := TunnelIndustryPlaceholders
	var cottages: Array = []
	for k in 4:
		cottages.append(T.cottage(11 + k))
	var houses: Array = []
	for k in 5:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rng := RandomNumberGenerator.new()
		rng.seed = 100 + k
		var wall: Color = T.WALLS[rng.randi() % T.WALLS.size()]
		var roof: Color = T.ROOFS[rng.randi() % T.ROOFS.size()]
		T.house(st, Transform3D.IDENTITY, Vector3(rng.randf_range(7.0, 11.0), rng.randf_range(4.0, 7.5), rng.randf_range(6.0, 9.0)), rng.randf_range(2.0, 3.2), wall, roof, true)
		st.index()
		houses.append(st.commit())
	var blocks: Array = []
	for k in 5:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rng := RandomNumberGenerator.new()
		rng.seed = 200 + k
		var wall: Color = T.WALLS[rng.randi() % T.WALLS.size()]
		T.block(st, Transform3D.IDENTITY, Vector3(rng.randf_range(14.0, 24.0), rng.randf_range(12.0, 30.0), rng.randf_range(10.0, 14.0)), wall, Color(0.85, 0.85, 0.82))
		st.index()
		blocks.append(st.commit())
	_meshes.resize(Cat.size())
	_meshes[Cat.COTTAGE] = _pick(_set.cottages, cottages)
	_meshes[Cat.HOUSE] = _pick(_set.houses, houses)
	_meshes[Cat.BLOCK] = _pick(_set.blocks, blocks)
	_meshes[Cat.WAREHOUSE] = _pick(_set.warehouses, [I.warehouse(1), I.warehouse(2), I.warehouse(3)])
	_meshes[Cat.TANKS] = _pick(_set.tanks, [I.tanks(1), I.tanks(2)])
	_meshes[Cat.STACK] = _pick(_set.stacks, [I.stack(1), I.stack(2)])
	_meshes[Cat.FARMHOUSE] = _pick(_set.farmhouses, [F.farmhouse(1), F.farmhouse(2), F.farmhouse(3)])
	_meshes[Cat.BARN] = _pick(_set.barns, [F.barn(1), F.barn(2)])
	_meshes[Cat.SILO] = _pick(_set.silos, [F.silo(1), F.silo(2)])
	_meshes[Cat.SHED] = _pick(_set.sheds, [F.shed(1), F.shed(2)])
	_meshes[Cat.TREE] = _pick(_set.trees, [T.broadleaf(1), T.broadleaf(2), T.broadleaf(3)])
	_meshes[Cat.CONIFER] = _pick(_set.conifers, [T.conifer()])
	_meshes[Cat.BUSH] = _pick(_set.bushes, [T.bush(1), T.bush(2)])
	_meshes[Cat.ROCK] = _pick(_set.rocks, [T.rock(1), T.rock(2), T.rock(3)])
	_meshes[Cat.SPIRE] = _pick(_set.spires, [I.spire(1), I.spire(2), I.spire(3)])
	_meshes[Cat.REEDS] = _pick(_set.reeds, [I.reeds(1), I.reeds(2)])
	_meshes[Cat.LAMP] = _pick(_set.park_lamps, [I.park_lamp()])


# ------------------------------------------------------------------ streaming

func update(pos: Vector3) -> void:
	if _closing:
		return
	_collect()
	if pos.distance_to(_last) < 50.0:
		_start_jobs(pos)
		return
	_last = pos
	var reach := _world.prop_distance
	var box := AABB(pos, Vector3.ZERO).grow(reach + TILE)
	var keep := {}
	for e in _world.network.edges_near(box):
		var edge: TunnelEdge = e
		if edge.kind == TunnelEdge.Kind.NODE:
			continue
		var count := ceili(edge.length / TILE)
		for t in count:
			var mid := edge.point_at((float(t) + 0.5) * TILE)
			if mid.distance_to(pos) > reach + TILE * 0.5:
				continue
			var key := Vector3i(edge.id, t, 0)
			keep[key] = edge
	for key in _tiles.keys():
		if not keep.has(key) and not _running.has(key):
			if _tiles[key] != null:
				(_tiles[key] as Node).queue_free()
			_tiles.erase(key)
	_wanted = keep
	_start_jobs(pos)


var _wanted := {}


func _start_jobs(pos: Vector3) -> void:
	var limit := 2 if _world.use_threads else 0
	if _wanted.is_empty():
		return
	var todo: Array = []
	for key in _wanted:
		if not _tiles.has(key) and not _running.has(key):
			todo.append(key)
	if todo.is_empty():
		return
	todo.sort_custom(func(a, b):
		var ea: TunnelEdge = _wanted[a]
		var eb: TunnelEdge = _wanted[b]
		return ea.point_at((float(a.y) + 0.5) * TILE).distance_squared_to(pos) < eb.point_at((float(b.y) + 0.5) * TILE).distance_squared_to(pos))
	for key in todo:
		var edge: TunnelEdge = _wanted[key]
		var s0 := float(key.y) * TILE
		var s1 := minf(s0 + TILE, edge.length)
		var box := AABB(edge.point_at(s0), Vector3.ZERO).expand(edge.point_at(s1)).grow(edge.max_radius + 40.0)
		var edges := _world.network.edges_near(box)
		var openings := _world.network.openings_near(box)
		if limit == 0:
			_tiles[key] = null
			_place(key, edge, edges, openings)
			_collect()
			return # One tile per frame without threads.
		if _running.size() >= limit:
			return
		_tiles[key] = null
		_running[key] = WorkerThreadPool.add_task(_place.bind(key, edge, edges, openings), false, "Tunnel props")


func _collect() -> void:
	_mutex.lock()
	var ready := _results
	_results = []
	_mutex.unlock()
	for r in ready:
		var key: Vector3i = r.key
		if _running.has(key):
			WorkerThreadPool.wait_for_task_completion(_running[key])
			_running.erase(key)
		if not _tiles.has(key) or not _wanted.has(key):
			_tiles.erase(key)
			continue
		var node := Node3D.new()
		node.name = "Props_%d_%d" % [key.x, key.y]
		node.position = r.origin
		add_child(node)
		var buffers: Dictionary = r.buffers
		for k in buffers:
			var cat: int = k.x
			var variant: int = k.y
			var buf: PackedFloat32Array = buffers[k]
			var count := buf.size() / 16
			if count == 0:
				continue
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.mesh = _meshes[cat][variant]
			mm.instance_count = count
			mm.buffer = buf
			var mmi := MultiMeshInstance3D.new()
			mmi.multimesh = mm
			if not _set.use_mesh_materials:
				mmi.material_override = _material
			mmi.visibility_range_end = RANGES[cat]
			mmi.visibility_range_end_margin = RANGES[cat] * 0.1
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			if cat == Cat.REEDS or cat == Cat.BUSH:
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(mmi)
			_instances += count
		_tiles[key] = node


# ------------------------------------------------------------------ placement (worker thread)

class _Placer:
	var field: TunnelField
	var edge: TunnelEdge
	var settings: TunnelSettings
	var origin: Vector3
	var buffers := {}
	var count := 0

	func add(cat: int, variant: int, p: Vector3, yaw: float, scale: Vector3, tint: float) -> void:
		var key := Vector2i(cat, variant)
		if not buffers.has(key):
			buffers[key] = PackedFloat32Array()
		var b := Basis(Vector3.UP, yaw).scaled(scale)
		var o := p - origin
		var buf: PackedFloat32Array = buffers[key]
		buf.append_array([b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z, tint, tint, tint, 1.0])
		buffers[key] = buf
		count += 1

	## The floor under (along, across), or NAN if there is no flat floor within `tolerance`
	## of the tunnel's floor level, or less than `headroom` metres of air above it.
	func ground(along: float, across: float, tolerance: float, headroom: float) -> Vector3:
		var c := edge.point_at(along)
		var right := edge.right_at(along)
		var nominal := c.y - edge.value_at(edge.floor_drop, along)
		var p := c + right * across
		p.y = nominal + 3.0
		var d := field.distance(p)
		if d > 0.0:
			return Vector3(NAN, NAN, NAN)
		var y := p.y
		for i in 16:
			var q := Vector3(p.x, y, p.z)
			d = field.distance(q)
			if d > -0.05:
				break
			y -= maxf(-d * 0.9, 0.08)
			if y < nominal - tolerance - 1.0:
				return Vector3(NAN, NAN, NAN)
		if absf(y - nominal) > tolerance:
			return Vector3(NAN, NAN, NAN)
		if headroom > 0.0 and field.distance(Vector3(p.x, y + headroom, p.z)) > -1.0:
			return Vector3(NAN, NAN, NAN)
		return Vector3(p.x, y, p.z)


func _place(key: Vector3i, edge: TunnelEdge, edges: Array, openings: Array) -> void:
	if _closing:
		return
	var s0 := float(key.y) * TILE
	var s1 := minf(s0 + TILE, edge.length)
	var origin := edge.point_at(s0)
	var mid := edge.point_at((s0 + s1) * 0.5)
	var pl := _Placer.new()
	pl.field = TunnelField.new(_settings, edges, openings, mid, true)
	pl.edge = edge
	pl.settings = _settings
	pl.origin = origin
	var rng := RandomNumberGenerator.new()
	rng.seed = _settings.hash3(edge.id & 0xFFFFFF, key.y, 300)
	_residential(pl, rng, s0, s1)
	_industrial(pl, rng, s0, s1)
	_nature(pl, rng, s0, s1)
	_farmland(pl, rng, s0, s1)
	var result := {"key": key, "origin": origin, "buffers": pl.buffers}
	_mutex.lock()
	_results.append(result)
	_mutex.unlock()


## Which biome a spot belongs to: dithered by the weights, so zones fray into each other.
func _biome_at(edge: TunnelEdge, at: float, r: float) -> int:
	var w := edge.biome_weights(at)
	var acc := 0.0
	for b in w.size():
		acc += w[b]
		if r < acc:
			return b
	return TunnelSettings.BARE


func _channel(edge: TunnelEdge, at: float) -> float:
	return edge.value_at(edge.channel, at)


func _facing_river(edge: TunnelEdge, at: float, side: float) -> float:
	# +Z of the building towards the river: the river is at -side * right.
	var toward := -edge.right_at(at) * side
	return atan2(toward.x, toward.z)


func _cross_street(edge: TunnelEdge, at: float, half: float) -> bool:
	var a := fposmod(at + edge.uv_offset, 120.0)
	return absf(a - 60.0) < 4.5 + half


func _residential(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	var dens := _set.building_density
	for side in [-1.0, 1.0]:
		var at := s0 + rng.randf_range(0.0, 8.0)
		while at < s1:
			var urban := edge.urban(at)
			var front := lerpf(24.0, 18.0, urban) if urban < 0.66 else 30.0
			var step := front * rng.randf_range(0.9, 1.15)
			if _biome_at(edge, at, rng.randf()) != TunnelSettings.RESIDENTIAL or _cross_street(edge, at, front * 0.5):
				at += step
				continue
			var ch := _channel(edge, at)
			var half := edge.floor_half_width_at(at) - 18.0
			var across := ch + 22.0
			var row := 0
			while across < half:
				var cat := Cat.COTTAGE
				var fill := 0.55
				var depth := 18.0
				if urban > 0.66:
					cat = Cat.BLOCK
					fill = 0.92
					depth = 26.0
				elif urban > 0.33:
					cat = Cat.HOUSE
					fill = 0.82
					depth = 20.0
				# Cities thin out to houses towards the walls, villages to nothing.
				if cat == Cat.BLOCK and row >= 3:
					cat = Cat.HOUSE
					depth = 20.0
				if rng.randf() < fill * dens:
					var g := pl.ground(at, across * side, 1.6, 34.0 if cat == Cat.BLOCK else 14.0)
					if not is_nan(g.x):
						var variant: int = rng.randi() % (_meshes[cat] as Array).size()
						var yaw := _facing_river(edge, at, side) + rng.randf_range(-0.06, 0.06)
						var sy := 1.0
						if cat == Cat.BLOCK:
							sy = lerpf(0.8, 2.2, clampf((urban - 0.66) * 3.0, 0.0, 1.0)) * rng.randf_range(0.8, 1.2) * lerpf(1.0, 0.6, float(row) / 3.0)
						pl.add(cat, variant, g - Vector3(0, 0.3, 0), yaw, Vector3(1.0, sy, 1.0), rng.randf_range(0.85, 1.08))
				across += depth * rng.randf_range(1.0, 1.25)
				row += 1
				if cat == Cat.COTTAGE and row >= 3:
					break
			at += step


func _industrial(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	for side in [-1.0, 1.0]:
		var at := s0 + rng.randf_range(0.0, 10.0)
		while at < s1:
			var step := rng.randf_range(42.0, 58.0)
			if _biome_at(edge, at, rng.randf()) != TunnelSettings.INDUSTRIAL:
				at += step
				continue
			var ch := _channel(edge, at)
			var half := edge.floor_half_width_at(at) - 25.0
			var across := ch + 34.0
			while across < half:
				var r := rng.randf()
				var cat := Cat.WAREHOUSE if r < 0.55 else (Cat.TANKS if r < 0.82 else Cat.STACK)
				if rng.randf() < 0.85 * _set.building_density:
					var g := pl.ground(at, across * side, 1.8, 62.0 if cat == Cat.STACK else 18.0)
					if not is_nan(g.x):
						var yaw := _facing_river(edge, at, side) + (PI * 0.5 if rng.randf() < 0.3 else 0.0)
						pl.add(cat, rng.randi() % _meshes[cat].size(), g - Vector3(0, 0.3, 0), yaw, Vector3.ONE, rng.randf_range(0.85, 1.05))
				across += rng.randf_range(44.0, 56.0)
			at += step


func _nature(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	var dens := _set.nature_density
	var grid := 10.0
	var at := s0 + grid * 0.5
	while at < s1:
		var ch := _channel(edge, at)
		var half := edge.floor_half_width_at(at) - 6.0
		var across := -half + rng.randf_range(0.0, grid)
		while across < half:
			var b := _biome_at(edge, at, rng.randf())
			var u := across + rng.randf_range(-grid * 0.4, grid * 0.4)
			var a := at + rng.randf_range(-grid * 0.4, grid * 0.4)
			var off_river := absf(u) - ch
			match b:
				TunnelSettings.PARK:
					var clump := _settings.detail_noise(Vector3(a * 0.35, 0.0, u * 0.35)) * 0.5 + 0.5
					if off_river > 6.0 and rng.randf() < (clump * 0.9 - 0.1) * dens:
						var g := pl.ground(a, u, 3.0, 16.0)
						if not is_nan(g.x):
							var conifer := rng.randf() < 0.25
							var cat := Cat.CONIFER if conifer else Cat.TREE
							var h := rng.randf_range(7.0, 14.0) if not conifer else rng.randf_range(9.0, 18.0)
							pl.add(cat, rng.randi() % _meshes[cat].size(), g - Vector3(0, 0.2, 0), rng.randf() * TAU, Vector3(h, h, h), rng.randf_range(0.85, 1.1))
					elif off_river > 4.0 and rng.randf() < 0.18 * dens:
						var g := pl.ground(a, u, 3.0, 4.0)
						if not is_nan(g.x):
							var h := rng.randf_range(1.6, 3.0)
							pl.add(Cat.BUSH, rng.randi() % _meshes[Cat.BUSH].size(), g, rng.randf() * TAU, Vector3(h, h, h), rng.randf_range(0.85, 1.1))
					elif off_river > 8.0 and absf(off_river - 9.0) < 2.0 and rng.randf() < 0.25:
						var g := pl.ground(a, u, 2.0, 6.0)
						if not is_nan(g.x):
							pl.add(Cat.LAMP, 0, g, _facing_river(edge, a, signf(u)), Vector3.ONE, 1.0)
				TunnelSettings.POOLS:
					if absf(off_river) < 7.0 and rng.randf() < 0.55 * dens:
						var g := pl.ground(a, u, 6.0, 3.0)
						if not is_nan(g.x):
							var h := rng.randf_range(1.2, 2.4)
							pl.add(Cat.REEDS, rng.randi() % _meshes[Cat.REEDS].size(), g - Vector3(0, 0.1, 0), rng.randf() * TAU, Vector3(h * 1.5, h, h * 1.5), rng.randf_range(0.85, 1.1))
					elif off_river > 7.0 and rng.randf() < 0.05:
						var g := pl.ground(a, u, 6.0, 6.0)
						if not is_nan(g.x):
							var h := rng.randf_range(1.5, 5.0)
							pl.add(Cat.ROCK, rng.randi() % _meshes[Cat.ROCK].size(), g - Vector3(0, h * 0.2, 0), rng.randf() * TAU, Vector3(h, h * 0.8, h), rng.randf_range(0.8, 1.1))
					elif off_river > 10.0 and rng.randf() < 0.06 * dens:
						var g := pl.ground(a, u, 4.0, 14.0)
						if not is_nan(g.x):
							var h := rng.randf_range(6.0, 11.0)
							pl.add(Cat.TREE, rng.randi() % _meshes[Cat.TREE].size(), g - Vector3(0, 0.2, 0), rng.randf() * TAU, Vector3(h, h, h), rng.randf_range(0.8, 1.0))
				TunnelSettings.BARE:
					if off_river > 4.0 and rng.randf() < 0.035:
						var g := pl.ground(a, u, 8.0, 6.0)
						if not is_nan(g.x):
							var h := rng.randf_range(1.5, 9.0)
							pl.add(Cat.ROCK, rng.randi() % _meshes[Cat.ROCK].size(), g - Vector3(0, h * 0.2, 0), rng.randf() * TAU, Vector3(h, h * 0.7, h), rng.randf_range(0.75, 1.05))
					elif off_river > 15.0 and rng.randf() < 0.006:
						var h := rng.randf_range(12.0, 45.0)
						var g := pl.ground(a, u, 8.0, h + 5.0)
						if not is_nan(g.x):
							pl.add(Cat.SPIRE, rng.randi() % _meshes[Cat.SPIRE].size(), g - Vector3(0, 1.0, 0), rng.randf() * TAU, Vector3(h * 0.6, h, h * 0.6), rng.randf_range(0.85, 1.1))
			across += grid
		at += grid


func _farmland(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	var dens := _set.nature_density
	# Hedgerow trees and woods, from the same field layout the rock shader draws.
	var step := 6.0
	var at := s0 + step * 0.5
	while at < s1:
		var w := edge.biome_weights(at)
		if w[TunnelSettings.FARMLAND] < 0.05:
			at += step
			continue
		var ch := _channel(edge, at)
		var half := edge.floor_half_width_at(at) - 6.0
		var across := -half
		while across < half:
			if absf(across) > ch + 8.0 and rng.randf() < w[TunnelSettings.FARMLAND]:
				var p := Vector2(across, at + edge.uv_offset)
				var f := _fields.sample(p)
				var tree := _fields.hedge_tree(p, f)
				if int(f.x) == TunnelFields.Kind.WOOD and rng.randf() < 0.3:
					tree = true
				if tree and rng.randf() < 0.75 * dens:
					var g := pl.ground(at + rng.randf_range(-1.5, 1.5), across + rng.randf_range(-1.5, 1.5), 3.0, 14.0)
					if not is_nan(g.x):
						var h := rng.randf_range(6.0, 12.0)
						pl.add(Cat.TREE, rng.randi() % _meshes[Cat.TREE].size(), g - Vector3(0, 0.2, 0), rng.randf() * TAU, Vector3(h, h, h), rng.randf_range(0.8, 1.05))
			across += step
		at += step
	# Farmsteads: a farmhouse, a barn, a silo and a shed round a yard, now and then.
	var k := floori(s0 / 380.0)
	while float(k) * 380.0 < s1:
		var base := float(k) * 380.0 + 120.0 + _settings.h01(edge.id & 0xFFFF, k, 310) * 140.0
		k += 1
		if base < s0 or base >= s1:
			continue
		if _biome_at(edge, base, _settings.h01(edge.id & 0xFFFF, k, 311)) != TunnelSettings.FARMLAND:
			continue
		var side := 1.0 if _settings.h01(edge.id & 0xFFFF, k, 312) < 0.5 else -1.0
		var ch := _channel(edge, base)
		var across := ch + 45.0 + _settings.h01(edge.id & 0xFFFF, k, 313) * 50.0
		if across > edge.floor_half_width_at(base) - 40.0:
			continue
		var yaw := _facing_river(edge, base, side)
		var parts := [[Cat.FARMHOUSE, 0.0, 0.0], [Cat.BARN, 24.0, 6.0], [Cat.SILO, 26.0, 22.0], [Cat.SHED, -4.0, 22.0]]
		for part in parts:
			var g := pl.ground(base + part[1], (across + part[2]) * side, 2.0, 16.0)
			if not is_nan(g.x):
				var cat: int = part[0]
				pl.add(cat, rng.randi() % _meshes[cat].size(), g - Vector3(0, 0.3, 0), yaw + rng.randf_range(-0.1, 0.1), Vector3.ONE, rng.randf_range(0.9, 1.05))
