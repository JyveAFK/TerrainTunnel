class_name TunnelSections
extends Node3D
## Streams the terraced tunnel round the target: the terraced stretch (TunnelEdge.sweeps) is
## cut into pieces `section_length` long, each piece into parts (TunnelSectionMesher.PART_*),
## each part built on a worker thread at a level of detail picked by its own distance, and
## rebuilt in place when that level changes, so there are never holes while it catches up.
##
## Far away, where every part is at the coarsest level, runs of `far_merge` pieces are built
## as one merged mesh (a block), for fewer draw calls. A block replaces its parts once it is
## built; when something in it needs more detail again, its parts are rebuilt first (hidden)
## and swap in together when the block goes.
##
## Build order: missing parts (and blocks with nothing on screen yet, whose parts are not
## built separately) first, then ones that need more detail, then less, then other blocks;
## within each, nearest first, with what is in front counting as three times closer and what
## is behind as three times further. The order is worked out again whenever the target moves
## `reselect_distance` metres or the view turns more than `resort_degrees`. At most
## TunnelWorld.sections_per_frame finished meshes are added per frame.
##
## With TunnelWorld.cache_sections, meshes that go off screen (out of range, replaced by
## another level, or swapped for a block) are kept, up to cache_memory_mb, the longest unused
## dropped first. One that is wanted again is shown straight away instead of being rebuilt.

## Turning the view this far (degrees) re-sorts the build queue.
@export var resort_degrees: float = 15.0

var _world: TunnelWorld
var _settings: TunnelSettings
var _floor_mat: Material
var _roof_mat: Material
var _rib_mat: Material
var _end_mat: Material
var _sections := {}        # Vector3i(edge id, index, stretch * PART_COUNT + part) -> _Section
var _blocks := {}          # Vector3i(edge id, -1 - block index, stretch) -> _Block
var _queue: Array[Vector3i] = []
var _running := {}         # key -> task id (-1 without threads)
var _results: Array = []
var _mutex := Mutex.new()
var _select_at := Vector3(INF, INF, INF)
var _sorted_dir := Vector3.ZERO
var _closing := false
var _shafts := PackedVector4Array()
var _built := 0
var _build_ms := 0.0
var _ms_max := 0.0
var _vertices := 0
var _cache := {}           # Vector4i(key, level) -> build result (see _build), longest unused first
var _cache_bytes := 0
var _reused := 0
var _caps := true


class _Section:
	var key := Vector3i.ZERO
	var edge: TunnelEdge
	var s0: float = 0.0
	var s1: float = 0.0
	## Bits: 1 rib at the start, 2 rib at the end, 4 end wall at the start, 8 end wall at the end.
	var ends: int = 0
	## Which part of the piece (TunnelSectionMesher.PART_*).
	var part: int = 0
	var box := AABB()
	var want: int = 0          # level wanted now
	var lod: int = -1          # level on screen (-1 = nothing yet, -2 = rebuild at its level)
	var node: MeshInstance3D
	var built := {}            # the build result on screen (see _build)
	var gap: float = 0.0       # metres from the target to the box at the last selection
	var merged := false        # drawn by its block instead


class _Block:
	var key := Vector3i.ZERO
	var edge: TunnelEdge
	var stretch: int = 0
	var k0: int = 0            # first and last piece index
	var k1: int = 0
	var wanted := false
	var dirty := true          # needs (re)building
	var hole := false          # some of it has nothing on screen yet
	var node: MeshInstance3D
	var built := {}            # the build result on screen (see _build_block)
	var gap: float = 0.0


func setup(world: TunnelWorld, settings: TunnelSettings, floor_mat: Material, roof_mat: Material, rib_mat: Material, end_mat: Material = null, caps: bool = true) -> void:
	_world = world
	_settings = settings
	_floor_mat = floor_mat
	_roof_mat = roof_mat
	_rib_mat = rib_mat
	_end_mat = end_mat if end_mat != null else roof_mat
	_caps = caps


func shutdown() -> void:
	_closing = true
	for key: Vector3i in _running.keys():
		var id: int = _running[key]
		if id >= 0:
			WorkerThreadPool.wait_for_task_completion(id)
	_running.clear()


func clear() -> void:
	shutdown()
	_closing = false
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if sec.node != null:
			sec.node.queue_free()
	for key: Vector3i in _blocks:
		var bl: _Block = _blocks[key]
		if bl.node != null:
			bl.node.queue_free()
	_sections.clear()
	_blocks.clear()
	_queue.clear()
	clear_cache()
	_vertices = 0
	_mutex.lock()
	_results.clear()
	_mutex.unlock()
	_select_at = Vector3(INF, INF, INF)


## Holes in the ceilings: x, z, radius, lowest y (network-local). Rebuilds the parts and
## blocks they touch.
func set_shafts(shafts: PackedVector4Array) -> void:
	var old := _shafts
	_shafts = shafts
	if old != shafts:
		clear_cache()
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if _touches(sec.box, old) or _touches(sec.box, shafts):
			sec.lod = -2 if sec.lod >= 0 else sec.lod # rebuild at the same level
	for key: Vector3i in _blocks:
		var bl: _Block = _blocks[key]
		for k in range(bl.k0, bl.k1 + 1):
			var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, TunnelSectionMesher.PART_ROOF))
			if sec != null and (_touches(sec.box, old) or _touches(sec.box, shafts)):
				bl.dirty = true
	_select_at = Vector3(INF, INF, INF)


static func _touches(box: AABB, shafts: PackedVector4Array) -> bool:
	for sh in shafts:
		if sh.x + sh.z > box.position.x and sh.x - sh.z < box.end.x and sh.y + sh.z > box.position.z and sh.y - sh.z < box.end.z:
			return true
	return false


static func _part_key(edge: TunnelEdge, k: int, stretch: int, part: int) -> Vector3i:
	return Vector3i(edge.id, k, stretch * TunnelSectionMesher.PART_COUNT + part)


func get_section_count() -> int:
	return _sections.size()


func get_pending_count() -> int:
	return _queue.size() + _running.size()


func get_running_count() -> int:
	return _running.size()


func is_loading() -> bool:
	return _select_at.x == INF or not _queue.is_empty() or not _running.is_empty() or not _results.is_empty()


func get_stats() -> Dictionary:
	var per_lod: Array[int] = []
	per_lod.resize(_settings.section_lod_max + 1)
	per_lod.fill(0)
	var behind := 0
	var merged := 0
	var meshes := 0
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if sec.merged:
			merged += 1
		elif sec.lod >= 0:
			per_lod[sec.lod] += 1
			if sec.lod != sec.want:
				behind += 1
		if sec.node != null:
			meshes += 1
	var blocks := 0
	for key: Vector3i in _blocks:
		if (_blocks[key] as _Block).node != null:
			blocks += 1
	return {"sections": _sections.size(), "sections_per_lod": per_lod, "sections_off_level": behind,
		"sections_merged": merged, "section_blocks": blocks, "section_meshes": meshes + blocks,
		"section_queue": _queue.size(), "sections_built": _built,
		"section_avg_ms": snappedf(_build_ms / maxf(float(_built), 1.0), 0.1), "section_max_ms": snappedf(_ms_max, 0.1),
		"section_vertices": _vertices, "sections_cached": _cache.size(),
		"section_cache_mb": snappedf(float(_cache_bytes) / 1048576.0, 0.1), "sections_reused": _reused}


## Level on screen and level wanted for the river and lower terraces (the inner parts, the
## coarser of the two sides) of the piece holding distance `at` along `edge`:
## Vector2i(shown, wanted), x = -1 when nothing is drawn there yet, Vector2i(-1, -1) when it
## isn't a section.
func lod_at(edge: TunnelEdge, at: float) -> Vector2i:
	var stretch := edge.sweep_index(at)
	if stretch < 0:
		return Vector2i(-1, -1)
	var out := Vector2i(-2, -1)
	for part: int in [0, 2]:
		var sec: _Section = _sections.get(_part_key(edge, floori(at / _settings.section_length), stretch, part))
		if sec == null:
			return Vector2i(-1, -1)
		var shown := _settings.section_lod_max if sec.merged else sec.lod
		if shown < 0:
			out.x = -1
		elif out.x != -1:
			out.x = maxi(out.x, shown)
		out.y = maxi(out.y, sec.want)
	return out


func update(pos: Vector3, view_dir: Vector3) -> void:
	if _closing:
		return
	if _select_at.x == INF or pos.distance_to(_select_at) > _world.reselect_distance:
		_select(pos)
		_sort(pos, view_dir)
	elif _queue.size() > 1 and _sorted_dir.dot(view_dir) < cos(deg_to_rad(resort_degrees)):
		_sort(pos, view_dir)
	# Collect first, so a finished job's place is filled in the same frame.
	_collect()
	_start_jobs()


## How far sections are drawn: the world's view_distance, further in the bigger tunnels
## (half the size factor times it, at least once), so the far end of a wide bend is not cut
## off. The far parts are at the coarsest level and cheap.
func view_distance() -> float:
	return _world.view_distance * maxf(1.0, _settings.size_scale() * 0.5)


func _lod_for(gap: float, current: int) -> int:
	var near := _settings.section_lod_near
	var top := _settings.section_lod_max
	var raw := clampi(floori(log(maxf(gap, 1.0) / near) / log(2.0)) + 1, 0, top) if gap > near else 0
	if current >= 0 and raw != current:
		# Keep the current level while within 12% of the switch-over distance.
		var edge := near * float(1 << maxi(raw, current) - 1) if maxi(raw, current) > 0 else near
		if absf(gap - edge) < edge * 0.12:
			return current
	return raw


func _select(pos: Vector3) -> void:
	_select_at = pos
	var view := view_distance()
	var box := AABB(pos, Vector3.ZERO).grow(view)
	var seen := {}
	var length := _settings.section_length
	var grow := _settings.max_displacement() + 10.0
	var group := maxi(_settings.far_merge, 1)
	var block_keys := {}
	for e in _world.network.edges_near(box):
		var edge: TunnelEdge = e
		if edge.sweeps.is_empty():
			continue
		for stretch in edge.sweeps.size():
			var iv := edge.sweeps[stretch]
			var k_first := floori(iv.x / length)
			var k_last := floori((iv.y - 0.01) / length)
			for k in range(k_first, k_last + 1):
				var s0 := maxf(iv.x, float(k) * length)
				var s1 := minf(iv.y, float(k + 1) * length)
				if s1 - s0 < 1.0:
					continue
				var missing := false
				for part in TunnelSectionMesher.PART_COUNT:
					if not _sections.has(_part_key(edge, k, stretch, part)):
						missing = true
						break
				if missing:
					# Rough box of the whole piece, to skip far ones before working out the parts.
					var a := edge.point_at(s0)
					var b := edge.point_at(s1)
					var m := edge.point_at((s0 + s1) * 0.5)
					var rough := AABB(a, Vector3.ZERO).expand(b).expand(m)
					rough = rough.grow(maxf(edge.value_at(edge.radius, s0), edge.value_at(edge.radius, s1)) * _settings.width_stretch * 1.05 + grow)
					if _gap(rough, pos) > view:
						continue
					var boxes := TunnelSectionMesher.part_boxes(edge, _settings, s0, s1)
					var at_start := absf(s0 - iv.x) < 0.01
					var at_end := absf(s1 - iv.y) < 0.01
					var first := stretch == 0
					var last := stretch == edge.sweeps.size() - 1
					for part in TunnelSectionMesher.PART_COUNT:
						var pkey := _part_key(edge, k, stretch, part)
						if _sections.has(pkey):
							continue
						var ps := _Section.new()
						ps.key = pkey
						ps.edge = edge
						ps.s0 = s0
						ps.s1 = s1
						ps.part = part
						# A stretch end meets the cave field (rib over the seam), or is the
						# closed end of the tunnel (end wall, unless a scene replaces it). Both
						# go with the ceiling part.
						if part == TunnelSectionMesher.PART_ROOF:
							if at_start:
								if not first or edge.field_at_start:
									ps.ends |= 1
								elif _caps:
									ps.ends |= 4
							if at_end:
								if not last or edge.field_at_end:
									ps.ends |= 2
								elif _caps:
									ps.ends |= 8
						ps.box = boxes[part]
						_sections[ps.key] = ps
				for part in TunnelSectionMesher.PART_COUNT:
					var key := _part_key(edge, k, stretch, part)
					var sec: _Section = _sections[key]
					sec.gap = _gap(sec.box, pos)
					if sec.gap > view * 1.05:
						continue
					sec.want = _lod_for(sec.gap, sec.lod)
					seen[key] = true
				if group > 1:
					var bi := floori(float(k - k_first) / float(group))
					block_keys[Vector3i(edge.id, -1 - bi, stretch)] = [edge, stretch, k_first + bi * group, mini(k_first + bi * group + group - 1, k_last)]
	# Drop parts out of range.
	for key: Vector3i in _sections.keys():
		if not seen.has(key) and not _running.has(key):
			var sec: _Section = _sections[key]
			if sec.node != null:
				_retire_part(sec)
				_vertices -= int(sec.node.get_meta("vertices", 0))
				sec.node.queue_free()
			_sections.erase(key)
	_update_blocks(block_keys)
	_queue.clear()
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if not sec.merged and sec.lod != sec.want and not _running.has(key):
			# Its block is about to draw it: don't build it twice.
			var own := _block_of(sec)
			if own == null or not own.wanted or own.node != null:
				_queue.append(key)
	for key: Vector3i in _blocks:
		var bl: _Block = _blocks[key]
		if bl.wanted and bl.dirty and not _running.has(key):
			_queue.append(key)
	_reuse_cached()


## Works out which blocks are wanted: all their pieces in range with every part wanted at the
## coarsest level. Parts of a built, wanted block are merged (their own meshes freed); a block
## that is no longer wanted hands back to its parts (see _retire_blocks).
func _update_blocks(block_keys: Dictionary) -> void:
	var top := _settings.section_lod_max
	for key: Vector3i in block_keys:
		var info: Array = block_keys[key]
		var bl: _Block = _blocks.get(key)
		if bl == null:
			bl = _Block.new()
			bl.key = key
			bl.edge = info[0]
			bl.stretch = info[1]
			bl.k0 = info[2]
			bl.k1 = info[3]
			_blocks[key] = bl
		var wanted := true
		var gap := INF
		for k in range(bl.k0, bl.k1 + 1):
			for part in TunnelSectionMesher.PART_COUNT:
				var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, part))
				if sec == null or sec.want != top:
					wanted = false
				elif sec != null:
					gap = minf(gap, sec.gap)
		bl.wanted = wanted
		bl.gap = gap
		bl.hole = false
		for k in range(bl.k0, bl.k1 + 1):
			for part in TunnelSectionMesher.PART_COUNT:
				var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, part))
				if sec == null:
					continue
				if wanted and bl.node != null and not bl.dirty:
					_merge_part(sec)
				elif not wanted and sec.merged:
					sec.merged = false
					sec.lod = -1
				if bl.node == null and sec.lod == -1:
					bl.hole = true
	for key: Vector3i in _blocks.keys():
		var bl: _Block = _blocks[key]
		if not block_keys.has(key) and not _running.has(key):
			bl.wanted = false
			if bl.node != null:
				_retire_block(bl)
				_vertices -= int(bl.node.get_meta("vertices", 0))
				bl.node.queue_free()
			_blocks.erase(key)
	_retire_blocks()


## A part drawn by its block: its own mesh goes.
func _merge_part(sec: _Section) -> void:
	sec.merged = true
	if sec.node != null:
		_retire_part(sec)
		_vertices -= int(sec.node.get_meta("vertices", 0))
		sec.node.queue_free()
		sec.node = null
	sec.lod = -1


## Blocks no longer wanted stay on screen until all their parts are built again, then the
## parts show and the block goes.
func _retire_blocks() -> void:
	for key: Vector3i in _blocks:
		var bl: _Block = _blocks[key]
		if bl.wanted or bl.node == null:
			continue
		var ready := true
		for k in range(bl.k0, bl.k1 + 1):
			for part in TunnelSectionMesher.PART_COUNT:
				var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, part))
				if sec != null and (sec.lod < 0 or sec.node == null):
					ready = false
		if not ready:
			continue
		for k in range(bl.k0, bl.k1 + 1):
			for part in TunnelSectionMesher.PART_COUNT:
				var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, part))
				if sec != null and sec.node != null:
					sec.node.visible = true
		_retire_block(bl)
		_vertices -= int(bl.node.get_meta("vertices", 0))
		bl.node.queue_free()
		bl.node = null
		bl.dirty = true


# ------------------------------------------------------------------ the cache

## Forgets every kept mesh.
func clear_cache() -> void:
	_cache.clear()
	_cache_bytes = 0


## Keeps the mesh a part is about to stop showing (unless a shaft has changed it since).
func _retire_part(sec: _Section) -> void:
	if not sec.built.is_empty() and _shafts_match(sec.box, sec.built.shafts):
		_keep(sec.built)
	sec.built = {}


## The same for a block.
func _retire_block(bl: _Block) -> void:
	if not bl.built.is_empty():
		var built_with: PackedVector4Array = bl.built.shafts
		if built_with == _shafts:
			_keep(bl.built)
	bl.built = {}


## True when a mesh built with those shafts is still right for the ones there are now.
func _shafts_match(box: AABB, built_with: PackedVector4Array) -> bool:
	return built_with == _shafts or not (_touches(box, built_with) or _touches(box, _shafts))


static func _cache_key(key: Vector3i, lod: int) -> Vector4i:
	return Vector4i(key.x, key.y, key.z, lod)


## Puts a build result in the cache and drops the longest unused ones over the limit.
func _keep(built: Dictionary) -> void:
	if not _world.cache_sections or _closing:
		return
	var ckey := _cache_key(built.key, built.lod)
	_drop_cached(ckey)
	_cache[ckey] = built
	_cache_bytes += int(built.bytes)
	var limit := int(_world.cache_memory_mb * 1048576.0)
	while _cache_bytes > limit and not _cache.is_empty():
		var oldest: Vector4i = _cache.keys()[0]
		_drop_cached(oldest)


func _drop_cached(ckey: Vector4i) -> void:
	if _cache.has(ckey):
		_cache_bytes -= int(_cache[ckey].bytes)
		_cache.erase(ckey)


## Shows everything in the queue that is still in the cache. The meshes are already on the
## graphics card, so this is not limited per frame like new ones.
func _reuse_cached() -> void:
	if _cache.is_empty():
		return
	var left: Array[Vector3i] = []
	var found: Array[Dictionary] = []
	for key in _queue:
		var lod := _settings.section_lod_max
		if key.y >= 0:
			lod = (_sections[key] as _Section).want
		var ckey := _cache_key(key, lod)
		if _cache.has(ckey):
			# Taken out of the cache before any are shown: showing one can push others out.
			found.append(_cache[ckey])
			_drop_cached(ckey)
		else:
			left.append(key)
	_queue = left
	for built in found:
		var key: Vector3i = built.key
		if key.y < 0:
			(_blocks[key] as _Block).dirty = false
		_show(built)
	_reused += found.size()
	if not found.is_empty():
		_retire_blocks()


## The block drawing this part's piece, if any.
func _block_of(sec: _Section) -> _Block:
	var group := maxi(_settings.far_merge, 1)
	if group <= 1:
		return null
	var stretch := sec.key.z / TunnelSectionMesher.PART_COUNT
	var iv := sec.edge.sweeps[stretch]
	var k_first := floori(iv.x / _settings.section_length)
	var bi := floori(float(sec.key.y - k_first) / float(group))
	return _blocks.get(Vector3i(sec.edge.id, -1 - bi, stretch))


static func _gap(box: AABB, pos: Vector3) -> float:
	var c := box.get_center()
	return ((pos - c).abs() - box.size * 0.5).max(Vector3.ZERO).length()


## Sorts the queue: least urgent first (jobs pop from the back).
func _sort(pos: Vector3, view_dir: Vector3) -> void:
	_sorted_dir = view_dir
	var urgency := {}
	for key: Vector3i in _queue:
		if key.y < 0:
			# A block: with the missing parts if it fills a hole, else after everything else.
			var bl: _Block = _blocks.get(key)
			urgency[key] = -((0.0 if bl != null and bl.hole else 3.0e6) + (bl.gap if bl != null else 0.0))
			continue
		var sec: _Section = _sections[key]
		var to := sec.box.get_center() - pos
		var facing := 1.0
		if sec.gap > 0.0 and to.length_squared() > 1.0:
			facing = lerpf(3.0, 1.0 / 3.0, to.normalized().dot(view_dir) * 0.5 + 0.5)
		var tier := 0.0
		if sec.lod >= 0:
			tier = 1.0 if sec.want < sec.lod or sec.lod == -2 else 2.0
		urgency[key] = -(tier * 1.0e6 + sec.gap * facing)
	_queue.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return urgency[a] < urgency[b])


func _limit() -> int:
	var total := _world.max_jobs if _world.max_jobs > 0 else clampi(OS.get_processor_count() - 2, 1, 6)
	# Share with the cave-field chunks: they keep at least one job while they have work.
	return maxi(1, total - _world.get_chunk_jobs_running())


func _start_jobs() -> void:
	var limit := _limit()
	var start := Time.get_ticks_usec()
	while not _queue.is_empty():
		if _world.use_threads and _running.size() >= limit:
			break
		var key: Vector3i = _queue.pop_back()
		var task: Callable
		if key.y < 0:
			var bl: _Block = _blocks.get(key)
			if bl == null or not bl.wanted or not bl.dirty:
				continue
			bl.dirty = false
			task = _build_block.bind(key, bl.edge, _block_pieces(bl), _shafts)
		else:
			var sec: _Section = _sections.get(key)
			if sec == null or sec.merged or sec.lod == sec.want:
				continue
			task = _build.bind(key, sec.edge, sec.s0, sec.s1, sec.want, _shafts, sec.ends, sec.part)
		if _world.use_threads:
			_running[key] = WorkerThreadPool.add_task(task, false, "Tunnel section")
		else:
			_running[key] = -1
			task.call()
			if float(Time.get_ticks_usec() - start) > _world.main_thread_budget_ms * 1000.0:
				break


## Every part of a block's pieces: [s0, s1, ends, part] each.
func _block_pieces(bl: _Block) -> Array:
	var out: Array = []
	for k in range(bl.k0, bl.k1 + 1):
		for part in TunnelSectionMesher.PART_COUNT:
			var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, part))
			if sec != null:
				out.append([sec.s0, sec.s1, sec.ends, part])
	return out


## Mesh surfaces from a section build, by role: 0 floor, 1 roof, 2 rib, 3 end wall.
static func _role_arrays(res: Dictionary) -> Array:
	var out: Array = [[], [], [], []]
	if res.is_empty():
		return out
	out[0] = res.floor
	out[1] = res.roof
	out[2] = res.rib if res.rib != null else []
	out[3] = res.cap if res.cap != null else []
	return out


## [mesh (or null if there is nothing), the role of each surface, vertices, bytes (about)].
func _mesh_from_roles(by_role: Array) -> Array:
	var mesh := ArrayMesh.new()
	var roles := PackedInt32Array()
	var vertices := 0
	var bytes := 0
	for role in 4:
		var arrays: Array = by_role[role]
		if arrays.is_empty():
			continue
		var flags := 0 if role == 2 else TunnelSectionMesher.CUSTOM_FLAGS
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		roles.append(role)
		var count := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		vertices += count
		# Position, normal, colour, two UVs and the two custom channels: 60 bytes a vertex.
		bytes += count * 60 + (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() * (2 if count <= 65536 else 4)
	if roles.is_empty():
		return [null, roles, 0, 0]
	return [mesh, roles, vertices, bytes]


func _build(key: Vector3i, edge: TunnelEdge, s0: float, s1: float, lod: int, shafts: PackedVector4Array, ends: int, part: int) -> void:
	if _closing:
		return
	var t0 := Time.get_ticks_usec()
	var res := TunnelSectionMesher.build(edge, _settings, s0, s1, lod, shafts, (ends & 1) != 0, (ends & 2) != 0, (ends & 4) != 0, (ends & 8) != 0, part)
	var made := _mesh_from_roles(_role_arrays(res))
	var out := {"key": key, "lod": lod, "mesh": made[0], "roles": made[1], "origin": res.get("origin", Vector3.ZERO), "shafts": shafts,
		"ms": float(Time.get_ticks_usec() - t0) / 1000.0, "vertices": made[2], "bytes": made[3]}
	_mutex.lock()
	_results.append(out)
	_mutex.unlock()


## A block: every part of its pieces at the coarsest level, merged by role into one mesh.
func _build_block(key: Vector3i, edge: TunnelEdge, pieces: Array, shafts: PackedVector4Array) -> void:
	if _closing:
		return
	var t0 := Time.get_ticks_usec()
	var lod := _settings.section_lod_max
	var origin := Vector3.ZERO
	var have_origin := false
	var merged: Array = [[], [], [], []]
	for pc: Array in pieces:
		var ends: int = pc[2]
		var res := TunnelSectionMesher.build(edge, _settings, pc[0], pc[1], lod, shafts, (ends & 1) != 0, (ends & 2) != 0, (ends & 4) != 0, (ends & 8) != 0, pc[3])
		if res.is_empty():
			continue
		var res_origin: Vector3 = res.origin
		if not have_origin:
			origin = res_origin
			have_origin = true
		var by_role := _role_arrays(res)
		for role in 4:
			var src: Array = by_role[role]
			if not src.is_empty():
				merged[role] = _append_arrays(merged[role], src, res_origin - origin)
	var made := _mesh_from_roles(merged)
	var out := {"key": key, "lod": lod, "mesh": made[0], "roles": made[1], "origin": origin, "shafts": shafts,
		"ms": float(Time.get_ticks_usec() - t0) / 1000.0, "vertices": made[2], "bytes": made[3]}
	_mutex.lock()
	_results.append(out)
	_mutex.unlock()


## dst + src (src's vertices moved by `offset`), for the channels src has.
static func _append_arrays(dst: Array, src: Array, offset: Vector3) -> Array:
	if dst.is_empty():
		dst = []
		dst.resize(Mesh.ARRAY_MAX)
	var base := 0
	if dst[Mesh.ARRAY_VERTEX] != null:
		base = (dst[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var sv: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
	var moved := PackedVector3Array()
	moved.resize(sv.size())
	for i in sv.size():
		moved[i] = sv[i] + offset
	var dv: PackedVector3Array = dst[Mesh.ARRAY_VERTEX] if dst[Mesh.ARRAY_VERTEX] != null else PackedVector3Array()
	dv.append_array(moved)
	dst[Mesh.ARRAY_VERTEX] = dv
	for ch: int in [Mesh.ARRAY_NORMAL]:
		var dn: PackedVector3Array = dst[ch] if dst[ch] != null else PackedVector3Array()
		dn.append_array(src[ch] as PackedVector3Array)
		dst[ch] = dn
	if src[Mesh.ARRAY_COLOR] != null:
		var dc: PackedColorArray = dst[Mesh.ARRAY_COLOR] if dst[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		dc.append_array(src[Mesh.ARRAY_COLOR] as PackedColorArray)
		dst[Mesh.ARRAY_COLOR] = dc
	for ch: int in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
		if src[ch] != null:
			var du: PackedVector2Array = dst[ch] if dst[ch] != null else PackedVector2Array()
			du.append_array(src[ch] as PackedVector2Array)
			dst[ch] = du
	for ch: int in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1]:
		if src[ch] != null:
			var dcu: PackedFloat32Array = dst[ch] if dst[ch] != null else PackedFloat32Array()
			dcu.append_array(src[ch] as PackedFloat32Array)
			dst[ch] = dcu
	var si: PackedInt32Array = src[Mesh.ARRAY_INDEX]
	var di: PackedInt32Array = dst[Mesh.ARRAY_INDEX] if dst[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var start := di.size()
	di.append_array(si)
	for i in range(start, di.size()):
		di[i] += base
	dst[Mesh.ARRAY_INDEX] = di
	return dst


func _material_for(role: int) -> Material:
	match role:
		0: return _floor_mat
		1: return _roof_mat
		2: return _rib_mat
	return _end_mat


func _new_node(name_: String) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = name_
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if _world.rock_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node


## Adds finished meshes, at most TunnelWorld.sections_per_frame a frame (the rest wait).
func _collect() -> void:
	_mutex.lock()
	var cap := maxi(_world.sections_per_frame, 1)
	var ready: Array = _results.slice(0, cap)
	_results = _results.slice(cap)
	_mutex.unlock()
	if ready.is_empty():
		return
	for r: Dictionary in ready:
		var key: Vector3i = r.key
		var id: int = _running.get(key, -1)
		if id >= 0:
			WorkerThreadPool.wait_for_task_completion(id)
		_running.erase(key)
		_built += 1
		_build_ms += r.ms
		_ms_max = maxf(_ms_max, r.ms)
		var mesh: ArrayMesh = r.mesh
		if mesh != null:
			var roles: PackedInt32Array = r.roles
			for i in roles.size():
				mesh.surface_set_material(i, _material_for(roles[i]))
		_show(r)
	_retire_blocks()


## Puts a build result (new or from the cache) on screen.
func _show(r: Dictionary) -> void:
	var key: Vector3i = r.key
	var mesh: ArrayMesh = r.mesh
	if key.y < 0:
		_show_block(key, r, mesh)
		return
	var sec: _Section = _sections.get(key)
	if sec == null or sec.merged:
		return
	if sec.node == null:
		sec.node = _new_node("Section_%d_%d_%d" % [key.x, key.y, key.z])
	else:
		_retire_part(sec)
		_vertices -= int(sec.node.get_meta("vertices", 0))
		for child in sec.node.get_children():
			child.queue_free()
	sec.built = r
	sec.node.mesh = mesh
	sec.node.position = r.origin
	sec.node.set_meta("vertices", r.vertices)
	_vertices += int(r.vertices)
	# Its block is still on screen while the rest of its parts are rebuilt: stay hidden.
	var bl := _block_of(sec)
	sec.node.visible = bl == null or bl.node == null
	if _world.debug_lods:
		sec.node.set_instance_shader_parameter("debug_lod", float(r.lod))
	var lod: int = r.lod
	sec.lod = lod
	var built_with: PackedVector4Array = r.shafts
	if built_with != _shafts and (_touches(sec.box, built_with) or _touches(sec.box, _shafts)):
		sec.lod = -2 # A shaft came, went or moved while it was building: build it again.
	if _world.collision and lod == 0 and mesh != null:
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		if not r.has("shape"):
			r.shape = mesh.create_trimesh_shape()
			r.bytes = int(r.bytes) + (r.shape as ConcavePolygonShape3D).get_faces().size() * 12
		shape.shape = r.shape
		body.add_child(shape)
		sec.node.add_child(body)
	if sec.lod != sec.want and not _queue.has(key):
		_queue.append(key)


func _show_block(key: Vector3i, r: Dictionary, mesh: ArrayMesh) -> void:
	var bl: _Block = _blocks.get(key)
	if bl == null:
		return
	if not bl.wanted:
		bl.dirty = true
		return
	if bl.node == null:
		bl.node = _new_node("Block_%d_%d_%d" % [key.x, -1 - key.y, key.z])
	else:
		_retire_block(bl)
		_vertices -= int(bl.node.get_meta("vertices", 0))
	bl.built = r
	bl.node.mesh = mesh
	bl.node.position = r.origin
	bl.node.visible = true
	bl.node.set_meta("vertices", r.vertices)
	_vertices += int(r.vertices)
	if _world.debug_lods:
		bl.node.set_instance_shader_parameter("debug_lod", float(r.lod))
	for k in range(bl.k0, bl.k1 + 1):
		for part in TunnelSectionMesher.PART_COUNT:
			var sec: _Section = _sections.get(_part_key(bl.edge, k, bl.stretch, part))
			if sec != null:
				_merge_part(sec)
	if bl.dirty and not _queue.has(key):
		_queue.append(key) # A shaft changed while it was building.


## The terraced profile at a network-local point if it lies in a section's stretch:
## {"profile", "plane" (x across, y up), "edge", "along"}, or {}.
func profile_at(p: Vector3) -> Dictionary:
	var box := AABB(p, Vector3.ZERO).grow(4.0)
	var best := {}
	var best_d := INF
	for e in _world.network.edges_near(box):
		var edge: TunnelEdge = e
		if edge.sweeps.is_empty():
			continue
		var pr := edge.project(p)
		if edge.sweep_index(pr.x) < 0:
			continue
		var r := edge.value_at(edge.radius, pr.x)
		if pr.y > r * _settings.width_stretch * 1.15 + _settings.max_displacement() or pr.y >= best_d:
			continue
		var prof := TunnelProfile.make(edge, _settings, pr.x)
		var q := prof.to_plane(p)
		best_d = pr.y
		best = {"profile": prof, "plane": Vector2(q.x, q.y), "edge": edge, "along": pr.x}
	return best
