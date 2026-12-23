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
## Buildings stand on the terraces in rows facing the river, kept off the roads along the
## terraces' front edges: city blocks low down, houses higher up, cottages near the top.
## Bridges cross the river in towns and industry, and lamps line the town roads.
##
## Placed in tiles along the tunnel's terraced stretches (TILE metres long) on worker
## threads, as one MultiMeshInstance3D per mesh per tile, with visibility ranges. Every prop
## is set on the terrace under it (TunnelProfile) and skipped where it would hang over a
## riser, sit in the river or lack headroom.

const TILE := 200.0
## Props drawn only close by are also split across the tunnel into strips this wide (metres):
## the range is measured to the middle of a MultiMesh, which in a big tunnel can be further
## from the props by the wall than their range.
const STRIP := 300.0
const STRIP_RANGE := 1000.0

enum Cat { COTTAGE, HOUSE, BLOCK, WAREHOUSE, TANKS, STACK, FARMHOUSE, BARN, SILO, SHED, TREE, CONIFER, BUSH, ROCK, SPIRE, REEDS, LAMP, BRIDGE }
## Furthest each kind is drawn (metres).
const RANGES: Array[float] = [2600.0, 3000.0, 4200.0, 4200.0, 3500.0, 5000.0, 2500.0, 3000.0, 3000.0, 1800.0, 1600.0, 1600.0, 800.0, 1500.0, 3500.0, 500.0, 900.0, 4000.0]

var _world: TunnelWorld
var _settings: TunnelSettings
var _set: TunnelPropSet
var _fields: TunnelFields
var _meshes: Array = []      # per category: Array of Mesh
var _material: Material       # buildings, rocks, lamps, bridges
var _green_material: Material # trees, bushes, reeds
var _tiles := {}             # Vector3i(edge id, tile, 0) -> Node3D (or null while building)
var _running := {}           # same key -> true: handed to the builders and not collected yet
var _builders := TunnelBuilders.new()
var _results: Array = []
var _mutex := Mutex.new()
var _last := Vector3(INF, INF, INF)
var _closing := false
var _instances := 0


func setup(world: TunnelWorld, settings: TunnelSettings, prop_set: TunnelPropSet, structure_mat: Material = null, greenery_mat: Material = null) -> void:
	_world = world
	_settings = settings
	_set = prop_set if prop_set != null else TunnelPropSet.new()
	_fields = TunnelFields.new(settings.seed)
	var built_in: ShaderMaterial = null
	if structure_mat == null or greenery_mat == null:
		built_in = ShaderMaterial.new()
		built_in.shader = load("res://addons/mega_tunnel/shaders/tunnel_props.gdshader")
	_material = structure_mat if structure_mat != null else built_in
	_green_material = greenery_mat if greenery_mat != null else built_in
	_build_library()


func shutdown() -> void:
	_closing = true
	_builders.stop()
	_running.clear()


## Turns the props' shadows on or off (TunnelWorld.prop_shadows).
func update_shadows() -> void:
	for tile: Node3D in _tiles.values():
		if tile != null:
			for mmi: MultiMeshInstance3D in tile.get_children():
				mmi.cast_shadow = _shadow_setting(mmi.get_meta("cat"))


func _shadow_setting(cat: int) -> GeometryInstance3D.ShadowCastingSetting:
	if not _world.prop_shadows or cat == Cat.REEDS or cat == Cat.BUSH:
		return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func clear() -> void:
	# Tiles being placed now belong to the old tunnel: wait for them and drop them.
	var was_closing := _closing
	shutdown()
	_closing = was_closing
	_results.clear()
	_wanted.clear()
	_todo = 0
	_instances = 0
	_fields = TunnelFields.new(_settings.seed)
	for n in _tiles.values():
		if n != null:
			(n as Node).queue_free()
	_tiles.clear()
	_last = Vector3(INF, INF, INF)


func get_instance_count() -> int:
	return _instances


func get_tile_count() -> int:
	return _tiles.size()


## Tiles still being placed (or waiting to be).
func is_loading() -> bool:
	return not _running.is_empty() or _todo > 0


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
	_meshes[Cat.BRIDGE] = _pick(_set.bridges, [I.bridge(1), I.bridge(2)])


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
		if edge.sweeps.is_empty():
			continue
		var count := ceili(edge.length / TILE)
		for t in count:
			var t0 := float(t) * TILE
			var on_sweep := false
			for iv in edge.sweeps:
				if iv.x < t0 + TILE and iv.y > t0:
					on_sweep = true
			if not on_sweep:
				continue
			var mid := edge.point_at((float(t) + 0.5) * TILE)
			if mid.distance_to(pos) > reach + TILE * 0.5:
				continue
			var key := Vector3i(edge.id, t, 0)
			keep[key] = edge
	for key in _tiles.keys():
		if not keep.has(key) and not _running.has(key):
			if _tiles[key] != null:
				_instances -= int((_tiles[key] as Node).get_meta("instances", 0))
				(_tiles[key] as Node).queue_free()
			_tiles.erase(key)
	_wanted = keep
	_start_jobs(pos)


var _wanted := {}
var _todo := 0 # Wanted tiles not handed to a builder yet.


func _start_jobs(pos: Vector3) -> void:
	var limit := _world.get_prop_builders() if _world.use_threads else 0
	_todo = 0
	var todo: Array = []
	for key in _wanted:
		if not _tiles.has(key) and not _running.has(key):
			todo.append(key)
	_todo = todo.size()
	if limit > 0:
		_builders.run(limit, "Tunnel props") # Also lets extra builders go when there is nothing to hand over.
	var room := _builders.room(limit)
	if todo.is_empty() or (room <= 0 if limit > 0 else not _world.is_adding()):
		return
	todo.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		var ea: TunnelEdge = _wanted[a]
		var eb: TunnelEdge = _wanted[b]
		return ea.point_at((float(a.y) + 0.5) * TILE).distance_squared_to(pos) < eb.point_at((float(b.y) + 0.5) * TILE).distance_squared_to(pos))
	for key in todo:
		var edge: TunnelEdge = _wanted[key]
		var s0 := float(key.y) * TILE
		var s1 := minf(s0 + TILE, edge.length)
		if limit == 0:
			_tiles[key] = null
			_todo -= 1
			_place(key, edge)
			_collect()
			return # One tile per frame without threads.
		if room <= 0:
			break
		room -= 1
		_tiles[key] = null
		_todo -= 1
		_running[key] = true
		_builders.add(_place.bind(key, edge))
	_builders.run(limit, "Tunnel props")


func _collect() -> void:
	if not _world.is_adding():
		return
	_mutex.lock()
	var ready := _results
	_results = []
	_mutex.unlock()
	for r in ready:
		var key: Vector3i = r.key
		_running.erase(key)
		if not _tiles.has(key) or not _wanted.has(key):
			_tiles.erase(key)
			continue
		var node := Node3D.new()
		node.name = "Props_%d_%d" % [key.x, key.y]
		node.position = r.origin
		add_child(node)
		var placed := 0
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
				var green := cat == Cat.TREE or cat == Cat.CONIFER or cat == Cat.BUSH or cat == Cat.REEDS
				mmi.material_override = _green_material if green else _material
			mmi.visibility_range_end = RANGES[cat]
			mmi.visibility_range_end_margin = RANGES[cat] * 0.1
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			mmi.set_meta("cat", cat)
			mmi.cast_shadow = _shadow_setting(cat)
			node.add_child(mmi)
			placed += count
		node.set_meta("instances", placed)
		_instances += placed
		_tiles[key] = node


# ------------------------------------------------------------------ placement (worker thread)

class _Placer:
	var edge: TunnelEdge
	var settings: TunnelSettings
	var origin: Vector3
	var right: Vector3 # across the tunnel, at the tile's start
	var buffers := {} # Vector3i(category, variant, strip) -> MultiMesh buffer
	var count := 0
	var _profiles := {}

	func add(cat: int, variant: int, p: Vector3, yaw: float, scale: Vector3, tint: float) -> void:
		var strip := floori((p - origin).dot(right) / STRIP) if RANGES[cat] < STRIP_RANGE else 0
		var key := Vector3i(cat, variant, strip)
		if not buffers.has(key):
			buffers[key] = PackedFloat32Array()
		# Scale in the prop's own axes, then turn it (a bridge's length must stay across the river).
		var b := Basis(Vector3.UP, yaw) * Basis.from_scale(scale)
		var o := p - origin
		var buf: PackedFloat32Array = buffers[key]
		buf.append_array([b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z, tint, tint, tint, 1.0])
		buffers[key] = buf
		count += 1

	## The terraced cross-section at `along` (cached every metre), or null outside the
	## terraced stretches.
	func profile(along: float) -> TunnelProfile:
		if edge.sweep_index(along) < 0:
			return null
		var k := roundi(along)
		var pr: TunnelProfile = _profiles.get(k)
		if pr == null:
			pr = TunnelProfile.make(edge, settings, float(k))
			_profiles[k] = pr
		return pr

	## A spot in the shallows or on the wet edge of the river at (along, across), or NAN if the
	## water there is too deep or too far.
	func water_edge(along: float, across: float) -> Vector3:
		var pr := profile(along)
		if pr != null and absf(across) < pr.ch:
			var y := pr.floor_y(across)
			var above_water := y + pr.fd + settings.water_below_floor
			if above_water > -0.8 and above_water < 0.6:
				return pr.to_world(Vector2(across, y))
		return Vector3(NAN, NAN, NAN)

	## The ground under (along, across), or NAN if a footprint `half` metres either side
	## (across) would not sit on one terrace (clear of its road unless `on_road`), or there is
	## less than `headroom` metres of air above it.
	func ground(along: float, across: float, half: float, headroom: float, on_road := false) -> Vector3:
		var pr := profile(along)
		if pr == null or not pr.fits(across, half, not on_road):
			return Vector3(NAN, NAN, NAN)
		var y := pr.floor_y(across)
		if headroom > 0.0:
			var ry := pr.roof_y(across)
			if is_nan(ry) or ry - y < headroom:
				return Vector3(NAN, NAN, NAN)
		return pr.to_world(Vector2(across, y))


func _place(key: Vector3i, shared_edge: TunnelEdge) -> void:
	if _closing:
		return
	# Copies of its own: threads calling into the same objects slow each other down.
	var edge := shared_edge.thread_copy()
	var s0 := float(key.y) * TILE
	var s1 := minf(s0 + TILE, edge.length)
	var origin := edge.point_at(s0)
	var pl := _Placer.new()
	pl.edge = edge
	pl.settings = _settings.thread_copy()
	pl.origin = origin
	pl.right = edge.right_at(s0)
	var rng := RandomNumberGenerator.new()
	rng.seed = _settings.hash3(edge.id & 0xFFFFFF, key.y, 300)
	_residential(pl, rng, s0, s1)
	_industrial(pl, rng, s0, s1)
	_nature(pl, rng, s0, s1)
	_farmland(pl, rng, s0, s1)
	_bridges(pl, s0, s1)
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


## Out to the feet of the walls (the wider side), 0 outside the terraced stretches.
func _half_width(pl: _Placer, at: float) -> float:
	var pr := pl.profile(at)
	return maxf(pr.foot[0].x, pr.foot[1].x) if pr != null else 0.0


func _channel(edge: TunnelEdge, at: float) -> float:
	return edge.value_at(edge.channel, at)


func _facing_river(edge: TunnelEdge, at: float, side: float) -> float:
	# +Z of the building towards the river: the river is at -side * right.
	var toward := -edge.right_at(at) * side
	return atan2(toward.x, toward.z)


func _cross_street(edge: TunnelEdge, at: float, half: float) -> bool:
	var a := fposmod(at + edge.uv_offset, 120.0)
	return absf(a - 60.0) < 4.5 + half


## The usable stretch of each terrace across (from its front, behind the road, to just
## short of its riser): [side sign, terrace, from, to] for every terrace of the profile.
func _terrace_bands(pr: TunnelProfile, margin: float) -> Array[Vector4]:
	var out: Array[Vector4] = []
	for side in 2:
		var sign := 1.0 if side == 1 else -1.0
		var x0 := pr.shelf_x0[side]
		for k in x0.size():
			var a := x0[k] + (_settings.road_width + 3.0 if pr.shelf_road[side][k] > 0.5 else 2.0) + margin
			var b := (pr.riser_x0[side][k] if k < x0.size() - 1 else pr.foot[side].x) - margin
			if b > a:
				out.append(Vector4(sign, float(k), a, b))
	return out


func _residential(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	var dens := _set.building_density
	var at := s0 + rng.randf_range(0.0, 8.0)
	while at < s1:
		var urban := edge.urban(at)
		var front := lerpf(24.0, 18.0, urban) if urban < 0.66 else 30.0
		var step := front * rng.randf_range(0.9, 1.15)
		var pr := pl.profile(at)
		if pr == null or _cross_street(edge, at, front * 0.5):
			at += step
			continue
		# Lamps along the town roads.
		for side in 2:
			var sign := 1.0 if side == 1 else -1.0
			for k in pr.shelf_x0[side].size():
				if pr.shelf_road[side][k] > 0.5 and _biome_at(edge, at, rng.randf()) == TunnelSettings.RESIDENTIAL and rng.randf() < 0.5:
					var g := pl.ground(at, sign * (pr.shelf_x0[side][k] + 1.0), 0.4, 6.0, true)
					if not is_nan(g.x):
						pl.add(Cat.LAMP, 0, g, _facing_river(edge, at, sign), Vector3.ONE, 1.0)
		for band in _terrace_bands(pr, 1.0):
			if _biome_at(edge, at, rng.randf()) != TunnelSettings.RESIDENTIAL:
				continue
			var side := band.x
			var level := int(band.y)
			var across := band.z
			var row := 0
			while across < band.w:
				# Cities low down, houses higher, cottages near the top.
				var cat := Cat.COTTAGE
				var fill := 0.55
				var depth := 18.0
				var up := float(level) / maxf(float(pr.shelf_x0[0 if side < 0.0 else 1].size() - 1), 1.0)
				var u := urban - up * 0.45
				if u > 0.6:
					cat = Cat.BLOCK
					fill = 0.92
					depth = 26.0
				elif u > 0.25:
					cat = Cat.HOUSE
					fill = 0.82
					depth = 20.0
				if across + depth > band.w:
					break
				if rng.randf() < fill * dens:
					var g := pl.ground(at, (across + depth * 0.5) * side, depth * 0.45, 34.0 if cat == Cat.BLOCK else 14.0)
					if not is_nan(g.x):
						var variant: int = rng.randi() % (_meshes[cat] as Array).size()
						var yaw := _facing_river(edge, at, side) + rng.randf_range(-0.04, 0.04)
						var sy := 1.0
						if cat == Cat.BLOCK:
							sy = lerpf(0.8, 2.2, clampf((u - 0.6) * 3.0, 0.0, 1.0)) * rng.randf_range(0.8, 1.2) * lerpf(1.0, 0.7, float(row) / 3.0)
						pl.add(cat, variant, g - Vector3(0, 0.3, 0), yaw, Vector3(1.0, sy, 1.0), rng.randf_range(0.85, 1.08))
				across += depth * rng.randf_range(1.05, 1.25)
				row += 1
		at += step


func _industrial(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	var at := s0 + rng.randf_range(0.0, 10.0)
	while at < s1:
		var step := rng.randf_range(42.0, 58.0)
		var pr := pl.profile(at)
		if pr == null:
			at += step
			continue
		for band in _terrace_bands(pr, 2.0):
			if _biome_at(edge, at, rng.randf()) != TunnelSettings.INDUSTRIAL:
				continue
			var side := band.x
			var across := band.z
			while across + 30.0 < band.w:
				var r := rng.randf()
				var cat := Cat.WAREHOUSE if r < 0.55 else (Cat.TANKS if r < 0.82 else Cat.STACK)
				if rng.randf() < 0.85 * _set.building_density:
					var g := pl.ground(at, (across + 15.0) * side, 14.0, 62.0 if cat == Cat.STACK else 18.0)
					if not is_nan(g.x):
						var yaw := _facing_river(edge, at, side) + (PI * 0.5 if rng.randf() < 0.3 else 0.0)
						pl.add(cat, rng.randi() % _meshes[cat].size(), g - Vector3(0, 0.3, 0), yaw, Vector3.ONE, rng.randf_range(0.85, 1.05))
				across += rng.randf_range(44.0, 56.0)
		at += step


## Bridges over the river in towns and industry, about every bridge_spacing metres.
func _bridges(pl: _Placer, s0: float, s1: float) -> void:
	var edge := pl.edge
	var spacing := maxf(_settings.bridge_spacing, 60.0)
	var k := floori(s0 / spacing)
	while float(k) * spacing < s1:
		var at := (float(k) + 0.3 + 0.4 * _settings.h01(edge.id & 0xFFFF, k, 330)) * spacing
		k += 1
		if at < s0 or at >= s1:
			continue
		var pr := pl.profile(at)
		if pr == null or pr.roads_wanted < 0.45:
			continue
		var span := (pr.ch + 2.0) * 2.0 + 14.0
		var p := pr.to_world(Vector2(0.0, -pr.fd + 0.4))
		pl.add(Cat.BRIDGE, _settings.hash3(edge.id & 0xFFFF, k, 331) % _meshes[Cat.BRIDGE].size(), p, _facing_river(edge, at, 1.0), Vector3(1.0, 1.0, span), 1.0)


func _nature(pl: _Placer, rng: RandomNumberGenerator, s0: float, s1: float) -> void:
	var edge := pl.edge
	var dens := _set.nature_density
	var grid := 10.0
	var at := s0 + grid * 0.5
	while at < s1:
		var ch := _channel(edge, at)
		var half := _half_width(pl, at) - 6.0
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
					var shallows := pl.water_edge(a, u)
					if not is_nan(shallows.x):
						if rng.randf() < 0.55 * dens:
							var h := rng.randf_range(1.2, 2.4)
							pl.add(Cat.REEDS, rng.randi() % _meshes[Cat.REEDS].size(), shallows - Vector3(0, 0.1, 0), rng.randf() * TAU, Vector3(h * 1.5, h, h * 1.5), rng.randf_range(0.85, 1.1))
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
		var half := _half_width(pl, at) - 6.0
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
		if across > _half_width(pl, base) - 40.0:
			continue
		var yaw := _facing_river(edge, base, side)
		var parts := [[Cat.FARMHOUSE, 0.0, 0.0], [Cat.BARN, 24.0, 6.0], [Cat.SILO, 26.0, 22.0], [Cat.SHED, -4.0, 22.0]]
		for part in parts:
			var g := pl.ground(base + part[1], (across + part[2]) * side, 7.0, 16.0)
			if not is_nan(g.x):
				var cat: int = part[0]
				pl.add(cat, rng.randi() % _meshes[cat].size(), g - Vector3(0, 0.3, 0), yaw + rng.randf_range(-0.1, 0.1), Vector3.ONE, rng.randf_range(0.9, 1.05))
