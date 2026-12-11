class_name TunnelSections
extends Node3D
## Streams the terraced sections of every tunnel round the target: each terraced stretch
## (TunnelEdge.sweeps) is cut into sections `section_length` long, each built on a worker
## thread (TunnelSectionMesher) at a level of detail picked by its distance, and rebuilt in
## place when that level changes, so there are never holes while it catches up.
##
## Build order: missing sections first, then ones that need more detail, then less; within
## each, nearest first, with what is in front counting as three times closer and what is
## behind as three times further. The order is worked out again whenever the target moves
## `reselect_distance` metres or the view turns more than `resort_degrees`.

## Turning the view this far (degrees) re-sorts the build queue.
@export var resort_degrees: float = 15.0

var _world: TunnelWorld
var _settings: TunnelSettings
var _floor_mat: Material
var _roof_mat: Material
var _rib_mat: Material
var _sections := {}        # Vector3i(edge id, index, stretch) -> _Section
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
	var lod: int = -1          # level on screen (-1 = nothing yet)
	var node: MeshInstance3D
	var gap: float = 0.0       # metres from the target to the box at the last selection


func setup(world: TunnelWorld, settings: TunnelSettings, floor_mat: Material, roof_mat: Material, rib_mat: Material) -> void:
	_world = world
	_settings = settings
	_floor_mat = floor_mat
	_roof_mat = roof_mat
	_rib_mat = rib_mat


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
	_sections.clear()
	_queue.clear()
	_mutex.lock()
	_results.clear()
	_mutex.unlock()
	_select_at = Vector3(INF, INF, INF)


## Holes in the ceilings: x, z, radius, lowest y (network-local). Rebuilds the sections
## they touch.
func set_shafts(shafts: PackedVector4Array) -> void:
	var old := _shafts
	_shafts = shafts
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if _touches(sec.box, old) or _touches(sec.box, shafts):
			sec.lod = -2 if sec.lod >= 0 else sec.lod # rebuild at the same level
	_select_at = Vector3(INF, INF, INF)


static func _touches(box: AABB, shafts: PackedVector4Array) -> bool:
	for sh in shafts:
		if sh.x + sh.z > box.position.x and sh.x - sh.z < box.end.x and sh.y + sh.z > box.position.z and sh.y - sh.z < box.end.z:
			return true
	return false


func get_section_count() -> int:
	return _sections.size()


func get_pending_count() -> int:
	return _queue.size() + _running.size()


func get_running_count() -> int:
	return _running.size()


func is_loading() -> bool:
	return _select_at.x == INF or not _queue.is_empty() or not _running.is_empty()


func get_stats() -> Dictionary:
	var per_lod: Array[int] = []
	per_lod.resize(_settings.section_lod_max + 1)
	per_lod.fill(0)
	var behind := 0
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if sec.lod >= 0:
			per_lod[sec.lod] += 1
			if sec.lod != sec.want:
				behind += 1
	return {"sections": _sections.size(), "sections_per_lod": per_lod, "sections_off_level": behind,
		"section_queue": _queue.size(), "sections_built": _built,
		"section_avg_ms": snappedf(_build_ms / maxf(float(_built), 1.0), 0.1), "section_max_ms": snappedf(_ms_max, 0.1),
		"section_vertices": _vertices}


## Level on screen and level wanted for the river and lower terraces (the inner parts, the
## coarser of the two sides) of the section holding distance `at` along `edge`:
## Vector2i(shown, wanted), x = -1 when nothing is drawn there yet, Vector2i(-1, -1) when it
## isn't a section.
func lod_at(edge: TunnelEdge, at: float) -> Vector2i:
	var stretch := edge.sweep_index(at)
	if stretch < 0:
		return Vector2i(-1, -1)
	var out := Vector2i(-2, -1)
	for part: int in [0, 2]:
		var key := Vector3i(edge.id, floori(at / _settings.section_length), stretch * TunnelSectionMesher.PART_COUNT + part)
		var sec: _Section = _sections.get(key)
		if sec == null:
			return Vector2i(-1, -1)
		if sec.lod < 0:
			out.x = -1
		elif out.x != -1:
			out.x = maxi(out.x, sec.lod)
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
	_start_jobs()
	_collect()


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
	for e in _world.network.edges_near(box):
		var edge: TunnelEdge = e
		if edge.sweeps.is_empty():
			continue
		for stretch in edge.sweeps.size():
			var iv := edge.sweeps[stretch]
			for k in range(floori(iv.x / length), floori((iv.y - 0.01) / length) + 1):
				var s0 := maxf(iv.x, float(k) * length)
				var s1 := minf(iv.y, float(k + 1) * length)
				if s1 - s0 < 1.0:
					continue
				# Rough box of the whole piece, to skip far ones before working out the parts.
				var missing := false
				for part in TunnelSectionMesher.PART_COUNT:
					if not _sections.has(Vector3i(edge.id, k, stretch * TunnelSectionMesher.PART_COUNT + part)):
						missing = true
						break
				if missing:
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
						var pkey := Vector3i(edge.id, k, stretch * TunnelSectionMesher.PART_COUNT + part)
						if _sections.has(pkey):
							continue
						var ps := _Section.new()
						ps.key = pkey
						ps.edge = edge
						ps.s0 = s0
						ps.s1 = s1
						ps.part = part
						# A stretch end meets the cave field (rib over the seam), or is the
						# closed end of the tunnel (end wall). Both go with the ceiling part.
						if part == TunnelSectionMesher.PART_ROOF:
							if at_start:
								ps.ends |= 1 if (not first or edge.field_at_start) else 4
							if at_end:
								ps.ends |= 2 if (not last or edge.field_at_end) else 8
						ps.box = boxes[part]
						_sections[ps.key] = ps
				for part in TunnelSectionMesher.PART_COUNT:
					var key := Vector3i(edge.id, k, stretch * TunnelSectionMesher.PART_COUNT + part)
					var sec: _Section = _sections[key]
					sec.gap = _gap(sec.box, pos)
					if sec.gap > view * 1.05:
						continue
					sec.want = _lod_for(sec.gap, sec.lod)
					seen[key] = true
	# Drop sections out of range.
	for key: Vector3i in _sections.keys():
		if not seen.has(key) and not _running.has(key):
			var sec: _Section = _sections[key]
			if sec.node != null:
				sec.node.queue_free()
			_sections.erase(key)
	_queue.clear()
	for key: Vector3i in _sections:
		var sec: _Section = _sections[key]
		if sec.lod != sec.want and not _running.has(key):
			_queue.append(key)


static func _gap(box: AABB, pos: Vector3) -> float:
	var c := box.get_center()
	return ((pos - c).abs() - box.size * 0.5).max(Vector3.ZERO).length()


## Sorts the queue: least urgent first (jobs pop from the back).
func _sort(pos: Vector3, view_dir: Vector3) -> void:
	_sorted_dir = view_dir
	var urgency := {}
	for key: Vector3i in _queue:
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
		var sec: _Section = _sections.get(key)
		if sec == null or sec.lod == sec.want:
			continue
		var lod := sec.want
		if _world.use_threads:
			_running[key] = WorkerThreadPool.add_task(_build.bind(key, sec.edge, sec.s0, sec.s1, lod, _shafts, sec.ends, sec.part), false, "Tunnel section")
		else:
			_running[key] = -1
			_build(key, sec.edge, sec.s0, sec.s1, lod, _shafts, sec.ends, sec.part)
			if float(Time.get_ticks_usec() - start) > _world.main_thread_budget_ms * 1000.0:
				break


func _build(key: Vector3i, edge: TunnelEdge, s0: float, s1: float, lod: int, shafts: PackedVector4Array, ends: int, part: int) -> void:
	if _closing:
		return
	var t0 := Time.get_ticks_usec()
	var res := TunnelSectionMesher.build(edge, _settings, s0, s1, lod, shafts, (ends & 1) != 0, (ends & 2) != 0, (ends & 4) != 0, (ends & 8) != 0, part)
	var mesh: ArrayMesh = null
	# Which material each surface takes: 0 floor, 1 roof, 2 rib.
	var roles := PackedInt32Array()
	if not res.is_empty():
		mesh = ArrayMesh.new()
		var floor_arrays: Array = res.floor
		var roof_arrays: Array = res.roof
		if not floor_arrays.is_empty():
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, floor_arrays, [], {}, TunnelSectionMesher.CUSTOM_FLAGS)
			roles.append(0)
		if not roof_arrays.is_empty():
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, roof_arrays, [], {}, TunnelSectionMesher.CUSTOM_FLAGS)
			roles.append(1)
		if res.cap != null:
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, res.cap, [], {}, TunnelSectionMesher.CUSTOM_FLAGS)
			roles.append(1)
		if res.rib != null:
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, res.rib)
			roles.append(2)
	var out := {"key": key, "lod": lod, "mesh": mesh, "roles": roles, "origin": res.get("origin", Vector3.ZERO),
		"ms": float(Time.get_ticks_usec() - t0) / 1000.0, "vertices": res.get("vertices", 0)}
	_mutex.lock()
	_results.append(out)
	_mutex.unlock()


func _collect() -> void:
	_mutex.lock()
	var ready := _results.duplicate()
	_results.clear()
	_mutex.unlock()
	for r: Dictionary in ready:
		var key: Vector3i = r.key
		var id: int = _running.get(key, -1)
		if id >= 0:
			WorkerThreadPool.wait_for_task_completion(id)
		_running.erase(key)
		_built += 1
		_build_ms += r.ms
		_ms_max = maxf(_ms_max, r.ms)
		var sec: _Section = _sections.get(key)
		if sec == null:
			continue
		var mesh: ArrayMesh = r.mesh
		if mesh != null:
			var roles: PackedInt32Array = r.roles
			for i in roles.size():
				mesh.surface_set_material(i, [_floor_mat, _roof_mat, _rib_mat][roles[i]])
		if sec.node == null:
			sec.node = MeshInstance3D.new()
			sec.node.name = "Section_%d_%d_%d" % [key.x, key.y, key.z]
			sec.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if _world.rock_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(sec.node)
		else:
			_vertices -= int(sec.node.get_meta("vertices", 0))
			for child in sec.node.get_children():
				child.queue_free()
		sec.node.mesh = mesh
		sec.node.position = r.origin
		sec.node.set_meta("vertices", r.vertices)
		_vertices += int(r.vertices)
		if _world.debug_lods:
			sec.node.set_instance_shader_parameter("debug_lod", float(r.lod))
		var lod: int = r.lod
		sec.lod = lod
		if _world.collision and lod == 0 and mesh != null:
			var body := StaticBody3D.new()
			var shape := CollisionShape3D.new()
			shape.shape = mesh.create_trimesh_shape()
			body.add_child(shape)
			sec.node.add_child(body)
		if sec.lod != sec.want and not _queue.has(key):
			_queue.append(key)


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
