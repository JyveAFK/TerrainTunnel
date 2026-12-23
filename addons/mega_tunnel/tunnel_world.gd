class_name TunnelWorld
extends Node3D
## Streams the tunnel around a target (usually the camera): the terraced tunnel
## sections, the cave-field chunks round an entrance mouth, the river, and the biome
## props.
##
## Nearly all of the tunnel is drawn as terraced sections (TunnelSections, TunnelSectionMesher).
## The cave field (TunnelField) only draws the rock round an entrance mouth (nothing without
## an entrance), as chunks: cubes keyed Vector4i(level, x, y,
## z); level 0 is `root_size` wide and every level halves it, down to `max_lod`. Only chunks
## that surface passes through are made. They are built on worker threads (WorkerThreadPool)
## and added a few per frame. An old chunk stays on screen until everything replacing it is
## built, so there are no holes and no double draws; chunks nobody wants any more are freed
## (a small number are kept hidden in case you turn back).

signal progress(done: int, total: int)

## How a tunnel piece gives way to one at another level of detail (see swap_style).
enum SwapStyle { OFF, FADE, EASE }

@export var settings: TunnelSettings
## Chunks, water and props are built around this node. Empty = the current camera.
@export var target: Node3D

@export_group("Detail")
@export var view_distance: float = 4000.0
## Size of the biggest chunks (metres). Every chunk has the same grid, so this and max_lod
## set the finest cell: 1024 / 2^5 / 16 = 2 m.
@export var root_size: float = 1024.0
@export_range(0, 7) var max_lod: int = 5
## A chunk splits into eight when the target is nearer than its size times this.
@export_range(0.8, 4.0) var lod_distance: float = 1.8
## Grid cells along each side of a chunk.
@export_range(4, 48) var chunk_resolution: int = 16

@export_group("Streaming")
## The frame rate to protect while the tunnel builds. When frames come late, fewer pieces are
## built at once and finished ones are added less often; it speeds up again when there is room.
## The first load always runs at full speed. Off = always full speed.
## This does not cap the frame rate: for a steady 30, also set Engine.max_fps to 30.
@export_enum("Off:0", "30 fps:30", "60 fps:60") var target_fps: int = 60
## Most pieces built at once on worker threads (0 = CPU threads - 2, between 1 and 6). Props have
## up to 2 more.
@export var max_jobs: int = 0
@export_range(1, 32) var chunks_per_frame: int = 6
@export var use_threads: bool = true
## Without threads: milliseconds of building per frame.
@export_range(1.0, 30.0) var main_thread_budget_ms: float = 6.0
## The target must move this far (metres) before the wanted chunks are worked out again.
@export var reselect_distance: float = 20.0
## Built chunks kept hidden after they stop being wanted, in case you come back.
@export var keep_chunks: int = 300
## Finished tunnel meshes added to the scene per frame at most (the rest wait for the next
## frame). Lower = smoother frames while moving, higher = the tunnel fills in sooner.
@export_range(1, 64) var sections_per_frame: int = 8
## Keeps the meshes of tunnel pieces you leave behind (and their other detail levels), so they
## are there at once when you come back instead of being built again. Costs graphics memory.
@export var cache_sections: bool = true:
	set(v):
		cache_sections = v
		if not v and _sections != null:
			_sections.clear_cache()
## Most memory the kept pieces may use (megabytes, an estimate). The longest unused go first.
@export_range(0.0, 2048.0, 1.0, "or_greater") var cache_memory_mb: float = 100.0
## Above this speed (m/s) the finest level is skipped, and one more level for each doubling,
## as nobody sees 2 m detail flash past and it can't be built fast enough anyway.
## 0 = always full detail.
@export var full_detail_speed: float = 30.0

@export_group("Changing detail")
## How a tunnel piece gives way to one at another level of detail. Off: in one step. Fade: the old
## one dissolves into the new. Ease: the old shape moves smoothly into the new one. Fade and Ease
## work with the built-in rock shader, or one of yours that includes shaders/tunnel_swap.gdshaderinc.
## Set it before the tunnel starts, or call regenerate() after changing it.
@export var swap_style: SwapStyle = SwapStyle.OFF
## How long a Fade or Ease takes (seconds).
@export_range(0.05, 2.0) var swap_seconds: float = 0.5

@export_group("Materials")
## The ceiling and upper walls (also the end walls, the rock round an entrance mouth and the
## lining of skylight shafts). Empty = the built-in layered strata shader
## (shaders/tunnel_rock.gdshader).
@export var roof_material: Material
## The river bed, banks, terraces and the steps between them. Empty = the built-in shader:
## strata on the steps, each biome's ground on the terraces (paving and roads, concrete,
## grass, the farmland patchwork, mud, rubble).
@export var floor_material: Material
## The river and pools. Empty = the NoiseTerrain water shader.
@export var water_material: Material
## Trees, bushes and reeds. Empty = the built-in vertex-colour prop shader.
@export var greenery_material: Material
## Buildings, rocks, lamps and bridges. Empty = the built-in vertex-colour prop shader.
## (Ignored for props from a TunnelPropSet with use_mesh_materials.)
@export var structure_material: Material
## The structural ribs and floor plates where terraces meet an entrance mouth, and the
## collars of skylight shafts. Empty = plain concrete grey.
@export var rib_material: Material
## The flat walls closing the tunnel's ends (they have planar UVs: x across, y up, in metres,
## not the walls' unwrap). Empty = the roof material.
@export var end_wall_material: Material
## Replaces the closed end wall(s) with your own scene (a structure, or a way out to the far
## side of the island). It is placed at the end of the tunnel like a TunnelEntrance: origin
## on the centreline at the very end, +Z pointing out of the tunnel (away from the inside),
## +Y up, 1 unit = 1 metre. If its root has fit_tunnel(half_width, half_height, floor_y) it
## is called with the tunnel's half-width, its radius (half the height) and the bank level
## below the origin (negative), so it can size itself. Empty = the generated end wall.
@export var end_wall_scene: PackedScene

@export_group("Look")
@export var water: bool = true
## The rock casts shadows from both sides, so the sun only gets in through the skylights.
@export var rock_shadows: bool = true
## The built-in rock shader reads its grain and bumps with the walls' UVs instead of from three
## sides: far fewer texture reads, with a slightly different look. Can be switched while
## running. (Your own materials are left alone.)
@export var rock_unwrap: bool = false:
	set(v):
		rock_unwrap = v
		if _rock_mat != null:
			_rock_mat.set_shader_parameter("use_unwrap", v)

@export_group("Props")
@export var props: bool = true
## Props are made within this distance (metres along the tunnel's bounding box).
@export var prop_distance: float = 3000.0
## Buildings, trees and other props cast shadows. Slow (most of the triangles drawn are then
## for prop shadows), and only seen where sunlight gets in: under a skylight shaft or by an
## entrance. Can be switched while running.
@export var prop_shadows: bool = false:
	set(v):
		prop_shadows = v
		if _props != null:
			_props.update_shadows()
## Your own meshes for the props (empty = the built-in placeholders).
@export var prop_set: TunnelPropSet

@export_group("Entrances")
## Host materials (with shaders/tunnel_cutout.gdshaderinc) that should hide their surface
## over every tunnel mouth. Each TunnelEntrance also fills in its own host_materials.
@export var cutout_materials: Array[ShaderMaterial] = []

@export_group("Debug")
## Tints each chunk by its detail level (red = biggest), with the built-in rock shader.
@export var debug_lods: bool = false

@export_group("Collision")
## Trimesh collision on the finest chunks (for walking or driving inside).
@export var collision: bool = false

var network: TunnelNetwork

var _chunks := {}          # key -> MeshInstance3D (or null when the chunk has no surface)
var _shown := {}           # key -> true (on screen)
var _desired := {}         # key -> true
var _stepping := {}        # key -> true: in-between chunks for refining one level at a time
var _queue: Array = []     # keys waiting to be built
var _running := {}         # key -> true: handed to the builders and not collected yet
var _builders := TunnelBuilders.new()
var _pacer := TunnelPacer.new()
var _frame_at := 0          # When the last frame started (microseconds).
var _was_building := false
var _filled := false        # The first load has something everywhere: pacing starts.
var _display_fps := 0.0
var _round := 0             # Frames since finished pieces were last added.
var _adding := true
var _swap := TunnelSwap.new()
var _results: Array = []
var _mutex := Mutex.new()
var _candidates := {}      # key -> distance at the chunk's centre (cached surface test)
var _candidate_rev := -1
var _candidate_grads := {}  # key -> field direction at the centre (small chunks only)
var _select_at := Vector3(INF, INF, INF)
var _select_field: TunnelField
var _select_field_at := Vector3(INF, INF, INF)
var _closing := false
var _roof_mat: Material
var _rock_mat: ShaderMaterial # the built-in rock shader, null if both slots are filled
var _floor_mat: Material
var _water_mat: Material
var _water: TunnelWater
var _props: TunnelProps
var _built_count := 0
var _finest := -1           # finest level wanted now (max_lod, less when moving fast)
var _speed := 0.0
var _last_pos := Vector3(INF, INF, INF)
var _built_per_lod: Array[int] = [0, 0, 0, 0, 0, 0, 0, 0]
var _batch_total := 0
var _batch_done := 0
var _build_ms_total := 0.0
var _entrances: Array = []
var _field_boxes: Array[AABB] = []
var _last_view_dir := Vector3.FORWARD
var _sections: TunnelSections
var _rib_mat: Material
var _shaft_nodes: Array[Node3D] = []
var _covered := {}          # key -> true when terraced sections draw all of the chunk
var _select_task := -1        # WorkerThreadPool task working out the wanted chunks, or -1
var _select_wanted: Dictionary = {}
var _select_pos := Vector3.ZERO
var _end_nodes: Array[Node3D] = []


func _ready() -> void:
	if settings == null:
		settings = TunnelSettings.new()
	settings.prepare()
	network = TunnelNetwork.new(settings)
	_make_materials()
	_sections = TunnelSections.new()
	_sections.name = "Sections"
	add_child(_sections)
	_sections.setup(self, settings, _floor_mat, _roof_mat, _rib_mat, end_wall_material, end_wall_scene == null, _swap)
	if water:
		_water = TunnelWater.new()
		_water.name = "River"
		add_child(_water)
		_water.setup(self, settings, _water_mat)
	if props:
		_props = TunnelProps.new()
		_props.name = "Props"
		add_child(_props)
		_props.setup(self, settings, prop_set, structure_material, greenery_material)
	_update_band()
	_place_end_scenes()
	print("[TunnelWorld] seed %d, size %s, radius %.0f m, width %.0f m, length %.0f m" % [
		settings.seed, ["small", "medium", "large", "extra large"][int(settings.size)], settings.tunnel_radius(),
		settings.tunnel_radius() * settings.width_stretch * 2.0, network.get_tunnel().length])


## The boxes the cave-field chunks are looked for in (round the entrance mouth only).
func _update_band() -> void:
	_field_boxes = network.field_boxes() if network != null else ([] as Array[AABB])


func _exit_tree() -> void:
	_closing = true
	_finish_select_task(false)
	_builders.stop()
	_running.clear()
	if _sections != null:
		_sections.shutdown()
	if _props != null:
		_props.shutdown()


## Registers an entrance (TunnelEntrance calls this). Rebuilds what it touches.
func add_entrance(entrance: Node3D) -> void:
	if not _entrances.has(entrance):
		_entrances.append(entrance)
	_rebuild_entrances()


func remove_entrance(entrance: Node3D) -> void:
	_entrances.erase(entrance)
	_rebuild_entrances()


func _rebuild_entrances() -> void:
	if network == null:
		return
	network.clear_entrances()
	for ent in _entrances:
		if is_instance_valid(ent) and ent.is_inside_tree():
			var e: TunnelEdge = ent.call("_attach", self)
			ent.set("edge", e)
	_update_band()
	_place_end_scenes()
	_invalidate()


## Puts end_wall_scene at each closed end of the tunnel (the far end, and the start when no
## entrance opens it). See end_wall_scene for the convention.
func _place_end_scenes() -> void:
	for n in _end_nodes:
		if is_instance_valid(n):
			remove_child(n)
			n.queue_free()
	_end_nodes.clear()
	if end_wall_scene == null or network == null:
		return
	var edge: TunnelEdge = network.get_tunnel()
	if edge == null:
		return
	var ends: Array[int] = [1]
	if not edge.open_start and not edge.field_at_start:
		ends.append(0)
	for which in ends:
		# Where the terraced stretch (and so the end wall it would have) stops.
		var at := 0.0 if which == 0 else edge.length
		if not edge.sweeps.is_empty():
			at = edge.sweeps[0].x if which == 0 else edge.sweeps[edge.sweeps.size() - 1].y
		var pr := TunnelProfile.make(edge, settings, at)
		var fwd := Vector3.UP.cross(pr.right).normalized()
		var out := -fwd if which == 0 else fwd
		var basis := Basis(Vector3.UP.cross(out).normalized(), Vector3.UP, out)
		var inst := end_wall_scene.instantiate()
		var node := inst as Node3D
		if node == null:
			push_warning("TunnelWorld: end_wall_scene's root must be a Node3D.")
			inst.free()
			return
		node.name = "EndWall%d" % which
		add_child(node)
		node.transform = Transform3D(basis, pr.centre)
		if node.has_method("fit_tunnel"):
			node.call("fit_tunnel", pr.hw, pr.r, -pr.fd)
		_end_nodes.append(node)


## Throws away everything built (after a settings change, say) and starts again.
func regenerate() -> void:
	_stop_jobs() # they read the settings
	settings.prepare()
	network.clear()
	_update_rock_material()
	_set_up_swaps()
	_rebuild_entrances()


## Waits for every worker job and drops what they made.
func _stop_jobs() -> void:
	_finish_select_task(false)
	var was_closing := _closing
	_closing = true # jobs that haven't started yet return at once
	_builders.stop()
	_closing = was_closing
	_running.clear()
	_results.clear()
	if _sections != null:
		_sections.clear()
	if _props != null:
		_props.clear()


func _invalidate() -> void:
	_stop_jobs()
	for key: Vector4i in _chunks.keys():
		var node: MeshInstance3D = _chunks[key]
		if node != null:
			node.queue_free()
	_chunks.clear()
	_shown.clear()
	_desired.clear()
	_queue.clear()
	_candidates.clear()
	_candidate_grads.clear()
	_covered.clear()
	_select_at = Vector3(INF, INF, INF)
	_select_field = null
	_filled = false
	_push_shafts()
	if _water != null:
		_water.clear()


# ------------------------------------------------------------------ public helpers

func get_target_position() -> Vector3:
	var t := target
	if t == null:
		t = get_viewport().get_camera_3d() if is_inside_tree() else null
	if t == null:
		return Vector3.ZERO
	return to_local(t.global_position)


## Signed distance to the rock at a local position (negative = inside the caves).
func get_distance(p: Vector3) -> float:
	network.ensure(p, 10.0)
	var hit := _sections.profile_at(p) if _sections != null else {}
	if not hit.is_empty():
		return (hit.profile as TunnelProfile).distance(hit.plane)
	var box := AABB(p, Vector3.ZERO).grow(4.0)
	var f := TunnelField.new(settings, network.edges_near(box), network.openings_near(box), p, false)
	return f.distance(p)


## The ground (or water) height below a local position, or NAN if p is in rock.
func get_floor_height(p: Vector3, max_drop: float = 400.0) -> float:
	network.ensure(p, 10.0)
	var hit := _sections.profile_at(p) if _sections != null else {}
	if not hit.is_empty():
		var pr: TunnelProfile = hit.profile
		var plane: Vector2 = hit.plane
		var fy := pr.floor_y(plane.x)
		if is_nan(fy) or plane.y < fy or plane.y - fy > max_drop:
			return NAN
		return pr.centre.y + maxf(fy, -pr.fd - settings.water_below_floor)
	var box := AABB(p - Vector3(0, max_drop, 0), Vector3(0, max_drop, 0)).grow(4.0)
	var f := TunnelField.new(settings, network.edges_near(box), network.openings_near(box), p, false)
	var d := f.distance(p)
	if d > 0.0:
		return NAN
	var y := p.y
	var travelled := 0.0
	while travelled < max_drop:
		var q := Vector3(p.x, y, p.z)
		d = f.distance(q)
		if d > -0.05:
			return y
		var step := maxf(-d * 0.8, 0.1)
		y -= step
		travelled += step
	return NAN


## Where we are: the nearest tunnel, its kind, distance along it and the biome weights.
func describe(p: Vector3) -> Dictionary:
	network.ensure(p, 10.0)
	var e: TunnelEdge = null
	var along := 0.0
	var across := 0.0
	var above := 0.0
	var d := 0.0
	var where := "cave field"
	var hit := _sections.profile_at(p) if _sections != null else {}
	if not hit.is_empty():
		var pr: TunnelProfile = hit.profile
		var plane: Vector2 = hit.plane
		e = hit.edge
		along = hit.along
		across = plane.x
		var fy := pr.floor_y(plane.x)
		above = plane.y - fy if not is_nan(fy) else 0.0
		d = pr.distance(plane)
		where = "terraces"
		var sh := pr.shelf_at(plane.x)
		if sh.x >= 0.0:
			where = "terrace %d %s" % [int(sh.y), "left" if sh.x == 0.0 else "right"]
	else:
		var box := AABB(p, Vector3.ZERO).grow(4.0)
		var edges := network.edges_near(box)
		var f := TunnelField.new(settings, edges, network.openings_near(box), p, false)
		d = f.probe(p)
		if f.info_edge < 0:
			return {"distance": d}
		e = edges[f.info_edge]
		along = f.info_s
		across = f.info_u
		above = f.info_hf
	var w := e.biome_weights(along)
	var best := 0
	for b in w.size():
		if w[b] > w[best]:
			best = b
	return {"distance": d, "edge": e, "kind": ["main", "entrance"][e.kind],
		"along": along, "across": across, "above_floor": above, "weights": w, "where": where,
		"biome": TunnelSettings.BIOME_NAMES[best], "urban": e.urban(along)}


## A good place to start: on the river bank near the start of the tunnel, a few
## metres up, looking along it.
func find_start(height_above_floor: float = 30.0) -> Transform3D:
	var best := network.get_tunnel()
	if best.sweeps.is_empty():
		return Transform3D(Basis(), best.points[0])
	var iv := best.sweeps[0]
	var at := clampf(iv.x + 600.0, iv.x, (iv.x + iv.y) * 0.5)
	var pr := TunnelProfile.make(best, settings, at)
	var x := pr.ch + 2.0 + settings.road_width + 6.0
	var pos := pr.to_world(Vector2(x, pr.floor_y(x) + height_above_floor))
	var dir := best.dir_at(at)
	return Transform3D(Basis.looking_at(Vector3(dir.x, 0.0, dir.z).normalized(), Vector3.UP), pos)


# ------------------------------------------------------------------ shafts

## Registers a skylight shaft (TunnelShaft calls this): its hole is cut in the ceiling of
## the section under it.
func add_shaft(shaft: Node3D) -> void:
	if not _shaft_nodes.has(shaft):
		_shaft_nodes.append(shaft)
	_push_shafts()


func remove_shaft(shaft: Node3D) -> void:
	_shaft_nodes.erase(shaft)
	_push_shafts()


func _push_shafts() -> void:
	if _sections == null:
		return
	var list := PackedVector4Array()
	for n in _shaft_nodes:
		if is_instance_valid(n) and n.is_inside_tree():
			var hole: Vector4 = n.call("get_hole", self)
			if hole.z > 0.0:
				list.append(hole)
	_sections.set_shafts(list)
	push_cutouts()


## Where the ceiling is straight above or below a local point (its height), or NAN if no
## terraced section's ceiling is there.
func get_ceiling_height(p: Vector3) -> float:
	network.ensure(p, 10.0)
	var best := NAN
	for e in network.edges_near(AABB(p - Vector3(0, 3000, 0), Vector3(0, 6000, 0)).grow(10.0)):
		var edge: TunnelEdge = e
		if edge.sweeps.is_empty():
			continue
		var flat := Vector3(p.x, edge.point_at(edge.project(p).x).y, p.z)
		var pr := edge.project(flat)
		if edge.sweep_index(pr.x) < 0 or pr.y > edge.value_at(edge.radius, pr.x) * settings.width_stretch * 1.1:
			continue
		var prof := TunnelProfile.make(edge, settings, pr.x)
		var q := prof.to_plane(flat)
		var ry := prof.roof_y(q.x)
		if not is_nan(ry) and (is_nan(best) or prof.centre.y + ry > best):
			best = prof.centre.y + ry
	return best


func get_chunk_count() -> int:
	return _shown.size()


func get_pending_count() -> int:
	return _queue.size() + _running.size()


func get_built_count() -> int:
	return _built_count


func get_average_build_ms() -> float:
	return _build_ms_total / maxf(float(_built_count), 1.0)


## Builders at work on cave-field chunks (TunnelSections shares the limit with them).
func get_chunk_builder_count() -> int:
	return _builders.busy()


## How many pieces may be built at once right now (see target_fps), and at most.
func get_builder_limit() -> int:
	return _pacer.builders(get_max_builders())


func get_max_builders() -> int:
	if not use_threads:
		return 1
	return max_jobs if max_jobs > 0 else clampi(OS.get_processor_count() - 2, 1, 6)


## How many tiles of props may be placed at once right now: one while the rock is still building
## or frames come late, else two.
func get_prop_builders() -> int:
	return 1 if _pacer.effort < 0.5 or is_loading() else 2


## Frames that came late for target_fps while the tunnel was building, since the start.
func get_late_frame_count() -> int:
	return _pacer.late_frames


## Whether finished pieces are added to the scene in this frame (see target_fps).
func is_adding() -> bool:
	return _adding


func is_loading() -> bool:
	if _sections != null and _sections.is_loading():
		return true
	return _select_at.x == INF or _select_task >= 0 or not _queue.is_empty() or not _running.is_empty()


func get_prop_count() -> int:
	return _props.get_instance_count() if _props != null else 0


# ------------------------------------------------------------------ streaming

func _process(_delta: float) -> void:
	if _closing:
		return
	_pace()
	_swap.tick(_delta)
	var pos := get_target_position()
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_last_view_dir = (global_transform.basis.inverse() * -cam.global_transform.basis.z).normalized()
	if _select_task >= 0 and WorkerThreadPool.is_task_completed(_select_task):
		_finish_select_task(true)
	if network.revision != _candidate_rev and _select_task < 0:
		_candidates.clear()
		_candidate_grads.clear()
		_covered.clear()
		_candidate_rev = network.revision
		_select_at = Vector3(INF, INF, INF)
	if _last_pos.x != INF and _delta > 0.0:
		var v := pos.distance_to(_last_pos) / _delta
		_speed = lerpf(_speed, v, clampf(_delta * 2.0, 0.0, 1.0)) if v < _speed else lerpf(_speed, v, clampf(_delta * 8.0, 0.0, 1.0))
	_last_pos = pos
	var finest := max_lod
	if full_detail_speed > 0.0 and _speed > full_detail_speed:
		finest = maxi(max_lod - ceili(log(_speed / full_detail_speed) / log(2.0)), 0)
		# Hysteresis: only come back up once clearly slower.
		if _finest >= 0 and finest > _finest and _speed > full_detail_speed * float(1 << (max_lod - finest)) * 0.8:
			finest = _finest
	if finest != _finest:
		_finest = finest
		_select_at = Vector3(INF, INF, INF)
	if _select_task < 0 and (_select_at.x == INF or pos.distance_to(_select_at) > reselect_distance):
		network.ensure(pos, view_distance)
		_select(pos)
	_collect()
	_start_jobs()
	if _sections != null:
		_sections.update(pos, _last_view_dir)
	if _water != null:
		_water.update(pos)
	if _props != null:
		_props.update(pos)


## Measures the last frame and sets how hard to work in this one (see TunnelPacer).
func _pace() -> void:
	# The real clock: delta is smoothed by Godot, which hides late frames.
	var now := Time.get_ticks_usec()
	var frame_ms := float(now - _frame_at) / 1000.0
	var first := _frame_at == 0
	_frame_at = now
	_pacer.target_fps = target_fps
	if first or Engine.get_process_frames() % 120 == 0:
		_display_fps = _find_display_fps()
	# The first load goes at full speed: there is nothing to look at until it is in.
	if not _filled:
		_filled = _sections != null and not _sections.has_holes()
	elif not first:
		_pacer.update(frame_ms, _was_building, _display_fps)
	_was_building = is_loading() or (_props != null and _props.is_loading())
	_round += 1
	_adding = _round >= _pacer.frames_per_round()
	if _adding:
		_round = 0


## The most frames per second the frame cap and the screen allow (0 = no limit).
func _find_display_fps() -> float:
	var most := float(Engine.max_fps)
	if DisplayServer.get_name() != "headless" and DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
		var screen := DisplayServer.screen_get_refresh_rate()
		if screen > 0.0:
			most = minf(most, screen) if most > 0.0 else screen
	return most


func _chunk_size(lod: int) -> float:
	return root_size / float(1 << lod)


func _chunk_box(key: Vector4i) -> AABB:
	var size := _chunk_size(key.x)
	return AABB(Vector3(key.y, key.z, key.w) * size, Vector3(size, size, size))


func _field_for_select(pos: Vector3) -> TunnelField:
	if _select_field == null or pos.distance_to(_select_field_at) > view_distance * 0.25:
		var box := AABB(pos, Vector3.ZERO).grow(view_distance * 1.3)
		_select_field = TunnelField.new(settings, network.edges_near(box), network.openings_near(box), pos, false)
		_select_field_at = pos
	return _select_field


var _select_ms := 0.0
var _select_ms_max := 0.0
var _select_evals := 0
var _apply_ms_max := 0.0


## Numbers for tools and the HUD.
## Level of detail on screen and wanted at a local position: Vector2i(shown, wanted),
## -1 where nothing covers it. For the stream test.
func lod_at(local_pos: Vector3) -> Vector2i:
	var r := Vector2i(-1, -1)
	var k := Vector4i(max_lod, floori(local_pos.x / _chunk_size(max_lod)), floori(local_pos.y / _chunk_size(max_lod)), floori(local_pos.z / _chunk_size(max_lod)))
	while true:
		if r.x < 0 and _shown.has(k):
			r.x = k.x
		if r.y < 0 and _desired.has(k):
			r.y = k.x
		if k.x == 0:
			break
		k = _parent(k)
	return r


func get_stats() -> Dictionary:
	var per_lod := []
	per_lod.resize(max_lod + 1)
	per_lod.fill(0)
	var empty := []
	empty.resize(max_lod + 1)
	empty.fill(0)
	var wanted: Array = []
	wanted.resize(max_lod + 1)
	wanted.fill(0)
	var wanted_built: Array = []
	wanted_built.resize(max_lod + 1)
	wanted_built.fill(0)
	for key: Vector4i in _shown:
		per_lod[key.x] += 1
		if _chunks.get(key) == null:
			empty[key.x] += 1
	for key: Vector4i in _desired:
		wanted[key.x] += 1
		if _chunks.has(key):
			wanted_built[key.x] += 1
	var out := {"finest_now": _finest, "speed": snappedf(_speed, 0.1), "shown_per_lod": per_lod, "empty_shown": empty, "wanted_per_lod": wanted, "wanted_built_per_lod": wanted_built, "built_per_lod": _built_per_lod.slice(0, max_lod + 1), "select_ms": _select_ms, "select_ms_max": _select_ms_max, "apply_ms_max": snappedf(_apply_ms_max, 0.01),
		"select_evals": _select_evals, "candidates_cached": _candidates.size(), "kept": _chunks.size() - _shown.size(),
		"water_tiles": _water.get_tile_count() if _water != null else 0, "prop_tiles": _props.get_tile_count() if _props != null else 0}
	if _sections != null:
		out.merge(_sections.get_stats())
	return out


## Level of detail on screen and wanted for the terraced section at distance `at` along
## `edge` (see TunnelSections.lod_at).
func section_lod_at(edge: TunnelEdge, at: float) -> Vector2i:
	return _sections.lod_at(edge, at) if _sections != null else Vector2i(-1, -1)


## Works out the wanted chunks round pos: on a worker thread (the surface tests take a few
## hundred milliseconds on a slow machine), then _apply_select on the main thread.
func _select(pos: Vector3) -> void:
	_select_at = pos
	_select_pos = pos
	var field := _field_for_select(pos)
	if use_threads:
		_select_task = WorkerThreadPool.add_task(_select_job.bind(pos, field), true, "Tunnel select")
	else:
		_select_job(pos, field)
		_apply_select()


## Waits for a running selection. apply: use its result, else drop it.
func _finish_select_task(apply: bool) -> void:
	if _select_task < 0:
		return
	WorkerThreadPool.wait_for_task_completion(_select_task)
	_select_task = -1
	if apply and not _closing:
		_apply_select()


## Worker side: only reads the network and settings, and only this job touches the
## candidate caches while it runs.
func _select_job(pos: Vector3, field: TunnelField) -> void:
	var t0 := Time.get_ticks_usec()
	_select_evals = 0
	var wanted := {}
	var roots := {}
	for fb in _field_boxes:
		var lo := Vector3i((fb.position / root_size).floor())
		var hi := Vector3i((fb.end / root_size).floor())
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				for x in range(lo.x, hi.x + 1):
					roots[Vector4i(0, x, y, z)] = true
	for key: Vector4i in roots:
		_visit(key, pos, field, wanted)
	_select_wanted = wanted
	_select_ms = float(Time.get_ticks_usec() - t0) / 1000.0
	_select_ms_max = maxf(_select_ms_max, _select_ms)


func _apply_select() -> void:
	var t0 := Time.get_ticks_usec()
	_desired = _select_wanted
	_select_wanted = {}
	_queue.clear()
	for key: Vector4i in _desired:
		if not _chunks.has(key) and not _running.has(key):
			_queue.append(key)
	_sort_queue(get_target_position())
	_batch_total = _queue.size()
	_batch_done = 0
	_stepping.clear()
	_resolve()
	_apply_ms_max = maxf(_apply_ms_max, float(Time.get_ticks_usec() - t0) / 1000.0)


## Orders the queue by _urgency (least urgent first: _start_jobs pops from the back).
func _sort_queue(pos: Vector3) -> void:
	var urgency: Dictionary = {}
	var shown_below: Dictionary = {}
	for sk: Vector4i in _shown:
		var k := sk
		while k.x > 0:
			k = _parent(k)
			shown_below[k] = true
	for key: Vector4i in _queue:
		urgency[key] = _urgency(key, pos, _tier(key, shown_below))
	_queue.sort_custom(func(a: Vector4i, b: Vector4i) -> bool: return urgency[a] < urgency[b])


## Higher is more urgent. The queue sorts ascending and pops from the back.
## Sorted by tier (see _tier), then by distance in metres.
func _urgency(key: Vector4i, pos: Vector3, tier: int) -> float:
	var box := _chunk_box(key)
	var c := box.get_center()
	var to := c - pos
	var gap := (to.abs() - box.size * 0.5).max(Vector3.ZERO).length()
	var facing := 1.0
	if to.length() > box.size.x * 0.5:
		facing = lerpf(3.0, 1.0 / 3.0, to.normalized().dot(_last_view_dir) * 0.5 + 0.5)
	return -(gap * facing + float(tier) * 1.0e6)


## 0: a hole (nothing on screen covers it). 1: it can show as soon as it and its siblings
## are built (the chunk on screen is its parent). 2: it replaces smaller chunks. 3: it has
## to wait for in-between levels first, so building it now is likely wasted on a moving
## camera.
func _tier(key: Vector4i, shown_below: Dictionary) -> int:
	if shown_below.has(key):
		return 2
	if key.x > 0 and _shown.has(_parent(key)):
		return 1
	var k := key
	while k.x > 0:
		k = _parent(k)
		if _shown.has(k):
			return 3
	return 0


func _is_candidate(key: Vector4i, field: TunnelField) -> bool:
	var cov: bool
	if _covered.has(key):
		cov = _covered[key]
	else:
		var cbox := _chunk_box(key)
		cov = field.chunk_covered(cbox.get_center(), cbox.size.x * 0.866 + 2.0)
		_covered[key] = cov
		_select_evals += 1
	if cov:
		return false
	var d: float
	if _candidates.has(key):
		d = _candidates[key]
	else:
		var box := _chunk_box(key)
		d = field.distance(box.get_center())
		_candidates[key] = d
		_select_evals += 1
	var size := _chunk_size(key.x)
	var half := size * 0.866
	var ad: float = absf(d)
	if ad > half * 1.3 + 4.0:
		return false
	if not field.openings.is_empty():
		var c := _chunk_box(key).get_center()
		for o in field.openings:
			if (o as TunnelOpening).clips_ball(c, half + 4.0):
				return false
	if ad < size * 0.5:
		return true
	if size > 160.0 and d < 0.0:
		# Big chunks in the air: the walls curve round them, so check the corners instead.
		# Every point of the cube is within a quarter-cube's half diagonal of a corner.
		var hit: bool
		if _candidate_grads.has(key):
			hit = _candidate_grads[key]
		else:
			var box := _chunk_box(key)
			var reach := size * 0.433 * 1.3 + 4.0
			hit = false
			for c in 8:
				var q := box.position + Vector3(c & 1, (c >> 1) & 1, (c >> 2) & 1) * size
				var dc := field.distance(q)
				_select_evals += 1
				if dc >= 0.0 or -dc < reach:
					hit = true
					break
			_candidate_grads[key] = hit
		return hit
	# Treat the surface as flat and see if it can reach the cube. Safe in the rock (tunnel
	# walls curve away from there) and for small chunks; big chunks in the air are kept, as
	# the walls curve round them.
	var gv: Vector3
	if _candidate_grads.has(key):
		gv = _candidate_grads[key]
	else:
		var c := _chunk_box(key).get_center()
		gv = field.gradient(c, size * 0.25).normalized()
		_candidate_grads[key] = gv
		_select_evals += 4
	var extent := size * 0.5 * (absf(gv.x) + absf(gv.y) + absf(gv.z))
	return ad <= extent * 1.2 + 3.0


func _visit(key: Vector4i, pos: Vector3, field: TunnelField, wanted: Dictionary) -> void:
	var box := _chunk_box(key)
	var size := box.size.x
	var near := box.get_center().distance_to(pos) - size * 0.866
	if near > view_distance:
		return
	var inside := false
	for fb in _field_boxes:
		if fb.intersects(box):
			inside = true
			break
	if not inside or not _is_candidate(key, field):
		return
	if key.x < maxi(_finest, 0) and near < size * lod_distance:
		var l := key.x + 1
		var b := Vector3i(key.y, key.z, key.w) * 2
		for c in 8:
			_visit(Vector4i(l, b.x + (c & 1), b.y + ((c >> 1) & 1), b.z + ((c >> 2) & 1)), pos, field, wanted)
		return
	wanted[key] = true


static func _parent(key: Vector4i) -> Vector4i:
	return Vector4i(key.x - 1, key.y >> 1, key.z >> 1, key.w >> 1)


func _start_jobs() -> void:
	if not use_threads:
		if not _adding:
			return # Easing off to hold target_fps.
		var start := Time.get_ticks_usec()
		while not _queue.is_empty():
			var key: Vector4i = _queue.pop_back()
			_running[key] = true
			_build(key, _job_edges(key), _job_openings(key))
			if float(Time.get_ticks_usec() - start) >= main_thread_budget_ms * 1000.0:
				break
		return
	# Shared with the terraced sections: each side keeps at least one builder.
	var limit := maxi(1, get_builder_limit() - (_sections.get_builder_count() if _sections != null else 0))
	var room := _builders.room(limit)
	while room > 0 and not _queue.is_empty():
		var key: Vector4i = _queue.pop_back()
		_running[key] = true
		_builders.add(_build.bind(key, _job_edges(key), _job_openings(key)))
		room -= 1
	_builders.run(limit, "Tunnel chunks")


func _job_box(key: Vector4i) -> AABB:
	var box := _chunk_box(key)
	return box.grow(box.size.x / float(chunk_resolution) * 2.0 + 2.0)


func _job_edges(key: Vector4i) -> Array:
	return network.edges_near(_job_box(key))


func _job_openings(key: Vector4i) -> Array:
	return network.openings_near(_job_box(key))


## Worker thread: build one chunk's mesh.
func _build(key: Vector4i, edges: Array, openings: Array) -> void:
	if _closing:
		return
	var t0 := Time.get_ticks_usec()
	var box := _chunk_box(key)
	# Copies of its own: threads calling into the same objects slow each other down.
	var own_edges: Array = []
	for e: TunnelEdge in edges:
		own_edges.append(e.thread_copy())
	var field := TunnelField.new(settings.thread_copy(), own_edges, openings, box.get_center(), true, _job_box(key))
	field.cell_size = box.size.x / float(chunk_resolution)
	var r := TunnelMesher.build(field, box.position, box.size.x, chunk_resolution)
	var mesh: ArrayMesh = null
	var shape: ConcavePolygonShape3D = null
	if r.has("arrays"):
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, r.arrays)
	var result := {"key": key, "mesh": mesh, "ms": float(Time.get_ticks_usec() - t0) / 1000.0, "evals": r.get("evals", 0)}
	_mutex.lock()
	_results.append(result)
	_mutex.unlock()


func _collect() -> void:
	if not _adding:
		return
	_mutex.lock()
	var take := mini(chunks_per_frame, _results.size())
	var ready := _results.slice(0, take)
	_results = _results.slice(take)
	_mutex.unlock()
	if ready.is_empty():
		return
	for r in ready:
		var key: Vector4i = r.key
		_running.erase(key)
		_batch_done += 1
		_built_count += 1
		_built_per_lod[mini(key.x, 7)] += 1
		_build_ms_total += r.ms
		if _chunks.has(key):
			continue
		var node: MeshInstance3D = null
		if r.mesh != null:
			node = MeshInstance3D.new()
			node.mesh = r.mesh
			node.material_override = _roof_mat
			node.position = _chunk_box(key).position
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if rock_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visible = false
			node.name = "Chunk_%d_%d_%d_%d" % [key.x, key.y, key.z, key.w]
			if debug_lods:
				node.set_instance_shader_parameter("debug_lod", float(key.x))
			add_child(node)
			if collision and key.x >= mini(_finest, max_lod):
				_add_collision(node)
		_chunks[key] = node
	_resolve()
	progress.emit(_batch_done, _batch_total)


func _add_collision(node: MeshInstance3D) -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = node.mesh.create_trimesh_shape()
	body.add_child(shape)
	node.add_child(body)


## Decides what is on screen: an old chunk goes only when every wanted chunk overlapping it
## is built (then they all swap in the same frame); a wanted chunk shows once nothing old
## overlaps it.
func _resolve() -> void:
	# Wanted chunks under each ancestor.
	var below := {}
	for d in _desired:
		var k: Vector4i = d
		while k.x > 0:
			k = _parent(k)
			if below.has(k):
				below[k].append(d)
			else:
				below[k] = [d]
	var hide: Array = []
	var show: Array = []
	var need: Array = []
	for c: Vector4i in _shown.keys():
		if _desired.has(c):
			continue
		var over: Array = below.get(c, []).duplicate()
		var k: Vector4i = c
		while k.x > 0:
			k = _parent(k)
			if _desired.has(k):
				over.append(k)
		var ready := true
		for o: Vector4i in over:
			if not _chunks.has(o):
				ready = false
				break
		if ready:
			hide.append(c)
			continue
		if not below.has(c):
			continue
		# Too coarse, and the full set of finer chunks isn't built yet: step down one
		# level, so detail keeps up with a moving camera instead of waiting for every
		# chunk under this one.
		var kids: Array[Vector4i] = []
		var kids_ready := true
		var b := Vector3i(c.y, c.z, c.w) * 2
		for n in 8:
			var kid := Vector4i(c.x + 1, b.x + (n & 1), b.y + ((n >> 1) & 1), b.z + ((n >> 2) & 1))
			if not _desired.has(kid) and not below.has(kid):
				continue # nothing to draw there
			kids.append(kid)
			if not _desired.has(kid):
				_stepping[kid] = true
			if not _chunks.has(kid):
				kids_ready = false
				if not _running.has(kid):
					need.append(kid)
		if kids_ready:
			hide.append(c)
			show.append_array(kids)
	for c in hide:
		_set_shown(c, false)
	for c: Vector4i in show:
		_set_shown(c, true)
	# Queue missing in-between chunks as the most urgent (the queue pops from the back).
	var pos := _select_at
	need.sort_custom(func(a: Vector4i, b: Vector4i) -> bool: return _chunk_box(a).get_center().distance_squared_to(pos) > _chunk_box(b).get_center().distance_squared_to(pos))
	for kid: Vector4i in need:
		var at := _queue.find(kid)
		if at >= 0:
			_queue.remove_at(at)
		_queue.push_back(kid)
	# Shown chunks under each ancestor.
	var shown_below := {}
	for s in _shown:
		var k: Vector4i = s
		while k.x > 0:
			k = _parent(k)
			shown_below[k] = true
	for d in _desired:
		if _shown.has(d) or not _chunks.has(d):
			continue
		if shown_below.has(d):
			continue
		var blocked := false
		var k: Vector4i = d
		while k.x > 0:
			k = _parent(k)
			if _shown.has(k):
				blocked = true
				break
		if not blocked:
			_set_shown(d, true)
	_trim()


func _set_shown(key: Vector4i, on: bool) -> void:
	if on:
		_shown[key] = true
	else:
		_shown.erase(key)
	var node: MeshInstance3D = _chunks.get(key)
	if node != null:
		node.visible = on


## Frees hidden chunks nobody wants, beyond the few kept for turning back.
func _trim() -> void:
	var spare: Array = []
	for key in _chunks:
		if not _shown.has(key) and not _desired.has(key) and not _stepping.has(key):
			spare.append(key)
	if spare.size() <= keep_chunks:
		return
	var pos := _select_at
	spare.sort_custom(func(a: Vector4i, b: Vector4i) -> bool: return _chunk_box(a).get_center().distance_squared_to(pos) < _chunk_box(b).get_center().distance_squared_to(pos))
	for i in range(keep_chunks, spare.size()):
		var node: MeshInstance3D = _chunks[spare[i]]
		if node != null:
			node.queue_free()
		_chunks.erase(spare[i])


# ------------------------------------------------------------------ materials

func _make_materials() -> void:
	var grey := NoiseTexture2D.new()
	grey.width = 256
	grey.height = 256
	grey.seamless = true
	grey.generate_mipmaps = true
	var grey_noise := FastNoiseLite.new()
	grey_noise.seed = settings.seed
	grey_noise.frequency = 0.03
	grey_noise.fractal_octaves = 4
	grey.noise = grey_noise
	var bumps: NoiseTexture2D = grey.duplicate()
	bumps.as_normal_map = true
	bumps.bump_strength = 6.0
	var built_in: ShaderMaterial = null
	if roof_material == null or floor_material == null:
		built_in = ShaderMaterial.new()
		built_in.shader = load("res://addons/mega_tunnel/shaders/tunnel_rock.gdshader")
		built_in.set_shader_parameter("detail_noise", grey)
		built_in.set_shader_parameter("detail_normal", bumps)
		built_in.set_shader_parameter("use_unwrap", rock_unwrap)
		_rock_mat = built_in
		_update_rock_material()
	_roof_mat = roof_material if roof_material != null else built_in
	_floor_mat = floor_material if floor_material != null else built_in
	_rib_mat = rib_material
	if _rib_mat == null:
		var rm := StandardMaterial3D.new()
		rm.albedo_color = Color(0.36, 0.35, 0.34)
		rm.metallic = 0.35
		rm.roughness = 0.55
		_rib_mat = rm
	_water_mat = water_material
	if _water_mat == null and water:
		var w := ShaderMaterial.new()
		w.shader = load("res://addons/mega_tunnel/shaders/water.gdshader")
		w.set_shader_parameter("wave_normal", bumps)
		_water_mat = w
	_set_up_swaps()


## Gets the materials ready for swap_style.
func _set_up_swaps() -> void:
	if _rock_mat != null:
		# Only the style in use is compiled in: with Off the shader is exactly as it always was, and
		# only Fade has `discard`, which slows all drawing of the rock a little.
		var shader: Shader = load("res://addons/mega_tunnel/shaders/tunnel_rock.gdshader")
		if swap_style != SwapStyle.OFF:
			var code := shader.code
			shader = Shader.new()
			shader.code = code.replace("shader_type spatial;", "shader_type spatial;\n#define " + ("SWAP_FADE" if swap_style == SwapStyle.FADE else "SWAP_EASE"))
		_rock_mat.shader = shader
	_swap.setup(swap_style, swap_seconds, [_roof_mat, _floor_mat, end_wall_material] as Array[Material])


## Gives the built-in rock shader the settings it paints from.
func _update_rock_material() -> void:
	if _rock_mat == null:
		return
	_rock_mat.set_shader_parameter("channel_half_width", settings.channel_width())
	_rock_mat.set_shader_parameter("pool_widening", settings.pool_widening)
	_rock_mat.set_shader_parameter("field_seed", settings.seed)
	_rock_mat.set_shader_parameter("road_width", settings.road_width)


## Fills the cutout uniforms (see shaders/tunnel_cutout.gdshaderinc) on these materials,
## on cutout_materials and on every entrance's and shaft's host_materials: a cut for each
## tunnel mouth and each skylight shaft (8 at most).
func push_cutouts(materials: Array = []) -> void:
	var inverses: Array[Projection] = []
	var sizes := PackedVector4Array()
	for o in network.get_openings():
		var op: TunnelOpening = o
		var xf := global_transform * op.xf
		inverses.append(Projection(xf.affine_inverse()))
		sizes.append(Vector4(op.cut_radius, op.cut_depth, op.bulge + 2.0, 0.0))
	for n in _shaft_nodes:
		if not is_instance_valid(n) or not n.is_inside_tree():
			continue
		var cut: Vector4 = n.call("get_cut")
		# Mouth space: +Z straight up out of the host's ground, at the top of the shaft.
		var xf := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), n.global_position)
		inverses.append(Projection(xf.affine_inverse()))
		sizes.append(cut)
	var count := mini(inverses.size(), 8)
	inverses.resize(count)
	sizes.resize(count)
	while inverses.size() < 8:
		inverses.append(Projection.IDENTITY)
		sizes.append(Vector4.ZERO)
	var all: Array = cutout_materials.duplicate()
	var hosts: Array = materials.duplicate()
	for n in _entrances + _shaft_nodes:
		if is_instance_valid(n):
			var hm: Variant = n.get("host_materials")
			if hm is Array:
				hosts.append_array(hm)
	for m in hosts:
		if m != null and not all.has(m):
			all.append(m)
	for m in all:
		var sm := m as ShaderMaterial
		if sm == null:
			continue
		sm.set_shader_parameter("tunnel_cut_inverse", inverses)
		sm.set_shader_parameter("tunnel_cut_size", sizes)
		sm.set_shader_parameter("tunnel_cut_count", count)


func get_rib_material() -> Material:
	return _rib_mat


## The roof material in use (the built-in one if roof_material is empty).
func get_roof_material() -> Material:
	return _roof_mat


## The floor material in use (the built-in one if floor_material is empty).
func get_floor_material() -> Material:
	return _floor_mat
