class_name TunnelWater
extends Node3D
## The river: a ribbon of water down the channel of every tunnel, in tiles along it, plus a
## round pool in each junction cavern. Built near the target, freed when far.
##
## The water sits `water_below_floor` under the floor, so the ribbon can be a little wider
## than the channel and its edges stay hidden under the banks.

const TILE := 256.0

var _world: TunnelWorld
var _settings: TunnelSettings
var _material: Material
var _tiles := {}      # Vector3i(edge id hash, tile, 0) -> MeshInstance3D
var _last := Vector3(INF, INF, INF)


func setup(world: TunnelWorld, settings: TunnelSettings, material: Material) -> void:
	_world = world
	_settings = settings
	_material = material


func clear() -> void:
	for n in _tiles.values():
		(n as Node).queue_free()
	_tiles.clear()
	_last = Vector3(INF, INF, INF)


func get_tile_count() -> int:
	return _tiles.size()


func update(pos: Vector3) -> void:
	if pos.distance_to(_last) < 40.0:
		return
	_last = pos
	var reach := minf(_world.view_distance, 5000.0)
	var box := AABB(pos, Vector3.ZERO).grow(reach)
	var keep := {}
	for e in _world.network.edges_near(box):
		var edge: TunnelEdge = e
		if edge.kind == TunnelEdge.Kind.NODE:
			var key := Vector3i(edge.id, -1, 0)
			if edge.points[0].distance_to(pos) < reach + 300.0:
				keep[key] = true
				if not _tiles.has(key):
					_add(key, _pool_mesh(edge), edge.points[0])
			continue
		var count := ceili(edge.length / TILE)
		for t in count:
			var mid := edge.point_at((float(t) + 0.5) * TILE)
			if mid.distance_to(pos) > reach + TILE:
				continue
			var key := Vector3i(edge.id, t, 1)
			keep[key] = true
			if not _tiles.has(key):
				var origin := edge.point_at(float(t) * TILE)
				_add(key, _ribbon_mesh(edge, float(t) * TILE, minf(float(t + 1) * TILE, edge.length), origin), origin)
	for key in _tiles.keys():
		if not keep.has(key):
			(_tiles[key] as Node).queue_free()
			_tiles.erase(key)


func _add(key: Vector3i, mesh: Mesh, origin: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _material
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = origin
	add_child(mi)
	_tiles[key] = mi


func _ribbon_mesh(edge: TunnelEdge, s0: float, s1: float, origin: Vector3) -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steps := maxi(2, ceili((s1 - s0) / 12.0))
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	for k in steps + 1:
		var at := lerpf(s0, s1, float(k) / float(steps))
		var c := edge.point_at(at)
		var right := edge.right_at(at)
		var y := edge.water_height_at(at, _settings)
		var w := edge.value_at(edge.channel, at) * 1.12
		var mid := Vector3(c.x, y, c.z) - origin
		var l := mid - right * w
		var r := mid + right * w
		if k > 0:
			for v in [prev_l, l, prev_r, prev_r, l, r]:
				st.set_normal(Vector3.UP)
				st.add_vertex(v)
		prev_l = l
		prev_r = r
	st.index()
	return _fix_winding(st.commit())


func _pool_mesh(edge: TunnelEdge) -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := edge.channel[0] * 1.1
	var y := -edge.floor_drop[0] - _settings.water_below_floor
	var sides := 40
	for i in sides:
		var a0 := TAU * float(i) / float(sides)
		var a1 := TAU * float(i + 1) / float(sides)
		for v in [Vector3(0, y, 0), Vector3(cos(a1) * r, y, sin(a1) * r), Vector3(cos(a0) * r, y, sin(a0) * r)]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	st.index()
	return _fix_winding(st.commit())


## Makes every triangle face up (Godot's front faces wind clockwise seen from the front).
static func _fix_winding(mesh: ArrayMesh) -> ArrayMesh:
	var arrays := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for t in range(0, idx.size(), 3):
		var a := v[idx[t]]
		var b := v[idx[t + 1]]
		var c := v[idx[t + 2]]
		if (b - a).cross(c - a).y > 0.0:
			var tmp := idx[t + 1]
			idx[t + 1] = idx[t + 2]
			idx[t + 2] = tmp
	arrays[Mesh.ARRAY_INDEX] = idx
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out
