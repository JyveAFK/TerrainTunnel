class_name TunnelSectionMesher
extends RefCounted
## Builds one terraced section of a tunnel (from distance s0 to s1 along it) as a mesh:
## rings of the cross-section (TunnelProfile) every step along the tunnel, each ring made of
## strips (river channel, each shelf, each riser, the ceiling) with their own vertices, so
## terrace edges stay sharp at every level of detail. Each end gets a skirt folded back into
## the rock, which hides cracks against a neighbour built at another level.
##
## Where a stretch meets the cave field (an entrance mouth) it adds a structural rib: an arch
## round the ceiling and a plate across the floor, hiding the seam. At a closed end of the
## tunnel it adds a flat end wall. Holes are left in the ceiling under shafts.
##
## The floor (river bed, banks, terraces, risers) and the ceiling come out as separate
## surfaces, so each can have its own material.
##
## Static and thread-safe: reads only the edge, the settings and the arguments.
##
## Vertex data for the rock shader (as TunnelMesher's, plus CUSTOM0):
## - COLOR: residential, industrial, park, farmland weights.
## - UV: distance along the tunnel (plus a per-tunnel offset), metres across from the middle.
## - UV2: pools weight, metres above the shelf below (0 on the floor).
## - CUSTOM0: metres from the shelf's front edge, road on this shelf (0..1), ramp (0..1),
##   1 (marks section geometry).

enum Strip { CHANNEL, SHELF, RISER, ROOF }

const CUSTOM_FLAGS := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT

## A section is built in parts, each at its own level of detail, so the floor under the
## camera can be fine while the far bank and the ceiling are coarse: per side, the inner
## part (river channel and the lower half of the terraces) and the outer part (the upper
## half), then the ceiling (with any end wall and ribs). ALL_PARTS builds everything at once.
const PART_COUNT := 5
const PART_ROOF := 4
const ALL_PARTS := -1


## Which part a strip belongs to.
static func _part_of(kind: int, side: int, k: int, shelves: int) -> int:
	if kind == Strip.ROOF:
		return PART_ROOF
	var band := 0 if kind == Strip.CHANNEL or k < (shelves + 1) / 2 else 1
	return side * 2 + band


## Bounding boxes (network-local) of the parts of the section from s0 to s1.
static func part_boxes(edge: TunnelEdge, settings: TunnelSettings, s0: float, s1: float) -> Array[AABB]:
	var boxes: Array[AABB] = []
	boxes.resize(PART_COUNT)
	var have: Array[bool] = [false, false, false, false, false]
	var grow := settings.max_displacement() + 10.0
	for at: float in [s0, (s0 + s1) * 0.5, s1]:
		var pr := TunnelProfile.make(edge, settings, at)
		var pts: Array[PackedVector2Array] = [PackedVector2Array(), PackedVector2Array(), PackedVector2Array(), PackedVector2Array(), PackedVector2Array()]
		for side in 2:
			var sign := 1.0 if side == 1 else -1.0
			var n := pr.shelf_x0[side].size()
			var split := (n + 1) / 2
			var x_mid := pr.shelf_x0[side][split] if split < n else pr.foot[side].x
			var y_mid := pr.shelf_y[side][split] if split < n else pr.foot[side].y
			var inner := pts[side * 2]
			inner.append(Vector2(0.0, -pr.fd - pr.depth))
			inner.append(Vector2(sign * x_mid, y_mid))
			inner.append(Vector2(sign * x_mid, -pr.fd))
			pts[side * 2] = inner
			var outer := pts[side * 2 + 1]
			outer.append(Vector2(sign * x_mid, y_mid))
			outer.append(Vector2(sign * pr.foot[side].x, pr.foot[side].y))
			pts[side * 2 + 1] = outer
		var roof := pts[PART_ROOF]
		for i in 9:
			roof.append(pr.roof_point(lerpf(pr.roof_from, pr.roof_to, float(i) / 8.0)))
		pts[PART_ROOF] = roof
		for part in PART_COUNT:
			for q in pts[part]:
				var w := pr.to_world(q)
				if not have[part]:
					boxes[part] = AABB(w, Vector3.ZERO)
					have[part] = true
				else:
					boxes[part] = boxes[part].expand(w)
	for part in PART_COUNT:
		boxes[part] = boxes[part].grow(grow)
	return boxes


## Returns {"floor", "roof" (arrays, or [] if empty), "cap", "rib" (arrays or null),
## "origin", "vertices", "triangles"}, or {} if the section is empty. cap_start / cap_end
## close the tunnel with a flat end wall there.
static func build(edge: TunnelEdge, settings: TunnelSettings, s0: float, s1: float, lod: int, shafts: PackedVector4Array, rib_start: bool, rib_end: bool, cap_start: bool = false, cap_end: bool = false, part: int = ALL_PARTS) -> Dictionary:
	var scale := float(1 << lod)
	var ds := settings.section_step * scale
	var step_x := settings.section_step * 2.0 * scale
	var origin := edge.point_at(s0)
	var mid := TunnelProfile.make(edge, settings, (s0 + s1) * 0.5)

	# The strips of every ring: kind, side, shelf, column count. Counts come from the middle
	# of the section, so every ring has the same columns.
	var strips: Array[Vector4i] = []
	var channel_cols := 6 if lod < 2 else 4
	for side in 2:
		var x0 := mid.shelf_x0[side]
		var rx := mid.riser_x0[side]
		var n := x0.size()
		if part == ALL_PARTS or part == _part_of(Strip.CHANNEL, side, 0, n):
			strips.append(Vector4i(Strip.CHANNEL, side, 0, channel_cols))
		for k in n:
			if part != ALL_PARTS and part != _part_of(Strip.SHELF, side, k, n):
				continue
			var flat := rx[k] - x0[k]
			strips.append(Vector4i(Strip.SHELF, side, k, clampi(roundi(flat / step_x), 1, 64) + 1))
			if k < n - 1:
				strips.append(Vector4i(Strip.RISER, side, k, 2))
	var with_roof := part == ALL_PARTS or part == PART_ROOF
	if with_roof:
		# The ceiling is far from anyone on the floor: its columns can be wider in a big tunnel.
		var arc := (mid.roof_to - mid.roof_from) * (mid.r + mid.hw) * 0.5
		strips.append(Vector4i(Strip.ROOF, 0, 0, maxi(8, ceili(arc / maxf(step_x, mid.r / 60.0 * scale))) + 1))
	else:
		rib_start = false
		rib_end = false
		cap_start = false
		cap_end = false
	if strips.is_empty():
		return {}
	var strip_off := PackedInt32Array()
	var ring_size := 0
	for st in strips:
		strip_off.append(ring_size)
		ring_size += st.w

	# Rings along the section, with a skirt ring at each end.
	var stations := PackedFloat32Array()
	var at := s0
	while at < s1 - ds * 0.25:
		stations.append(at)
		at += ds
	stations.append(s1)
	var rings := stations.size() + 2
	var skirt := ds * 0.6 + 1.5

	var verts := PackedVector3Array()
	var colours := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var custom := PackedFloat32Array()
	var centres := PackedVector3Array() # per ring, local
	verts.resize(rings * ring_size)
	colours.resize(rings * ring_size)
	uvs.resize(rings * ring_size)
	uv2s.resize(rings * ring_size)
	custom.resize(rings * ring_size * 4)
	var pts := PackedVector2Array()
	pts.resize(ring_size)
	var profiles: Array[TunnelProfile] = []
	for i in stations.size():
		profiles.append(TunnelProfile.make(edge, settings, stations[i]))
	for ring in rings:
		var si := clampi(ring - 1, 0, stations.size() - 1)
		var pr := profiles[si]
		var is_skirt := ring == 0 or ring == rings - 1
		var w := pr.weights
		var farm := w[TunnelSettings.FARMLAND]
		var colour := Color(w[TunnelSettings.RESIDENTIAL], w[TunnelSettings.INDUSTRIAL], w[TunnelSettings.PARK], farm)
		var pools := w[TunnelSettings.POOLS]
		var u_along := pr.at + edge.uv_offset
		centres.append(pr.centre - origin)
		for t in strips.size():
			var st := strips[t]
			var base := ring * ring_size + strip_off[t]
			var side := st.y
			var sign := 1.0 if side == 1 else -1.0
			var k := st.z
			for c in st.w:
				var f := float(c) / float(st.w - 1)
				var p := Vector2.ZERO
				var above := 0.0
				var front := 0.0
				var road := 0.0
				var ramp := 0.0
				match st.x:
					Strip.CHANNEL:
						if c == st.w - 1:
							p = Vector2(sign * (pr.ch + 2.0), -pr.fd)
						else:
							var ax := pr.ch * f * float(st.w - 1) / float(st.w - 2)
							p = Vector2(sign * ax, pr.floor_y(sign * ax))
					Strip.SHELF:
						var xa := pr.shelf_x0[side][k]
						var xb := pr.riser_x0[side][k] if k < pr.shelf_x0[side].size() - 1 else pr.foot[side].x
						var ax := lerpf(xa, xb, f)
						p = Vector2(sign * ax, pr.shelf_y[side][k])
						front = ax - xa
						road = pr.shelf_road[side][k]
					Strip.RISER:
						var xa := pr.riser_x0[side][k]
						var xb := pr.shelf_x0[side][k + 1]
						var ya := pr.shelf_y[side][k]
						var yb := pr.shelf_y[side][k + 1]
						p = Vector2(sign * lerpf(xa, xb, f), lerpf(ya, yb, f))
						above = p.y - ya
						ramp = pr.riser_ramp[side][k]
						road = 1.0 if pr.roads_wanted > 0.35 else 0.0
					Strip.ROOF:
						p = pr.roof_point(lerpf(pr.roof_from, pr.roof_to, f))
						above = 100.0
				if is_skirt:
					p += p.normalized() * skirt
				var idx := base + c
				verts[idx] = pr.to_world(p) - origin
				colours[idx] = colour
				uvs[idx] = Vector2(u_along, p.x)
				uv2s[idx] = Vector2(pools, above)
				custom[idx * 4] = front
				custom[idx * 4 + 1] = road
				custom[idx * 4 + 2] = ramp
				custom[idx * 4 + 3] = 1.0

	# Triangles, wound so the front faces the air (Godot: clockwise from the front).
	var indices := PackedInt32Array()
	var roof_indices := PackedInt32Array()
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for t in strips.size():
		var st := strips[t]
		var flip := false
		# Orientation from a quad in the middle of the strip.
		var r0 := mini(1, rings - 2)
		var cm := (st.w - 1) / 2
		var qa := verts[r0 * ring_size + strip_off[t] + cm]
		var qb := verts[r0 * ring_size + strip_off[t] + cm + 1]
		var qd := verts[(r0 + 1) * ring_size + strip_off[t] + cm]
		var nrm := (qb - qa).cross(qd - qa)
		flip = nrm.dot(centres[r0] - qa) > 0.0
		for ring in rings - 1:
			for c in st.w - 1:
				var a := ring * ring_size + strip_off[t] + c
				var b := a + 1
				var d := a + ring_size
				var e := d + 1
				if st.x == Strip.ROOF and not shafts.is_empty():
					var cen := (verts[a] + verts[e]) * 0.5 + origin
					if _in_shaft(cen, shafts):
						continue
				var tri: PackedInt32Array
				if flip:
					tri = PackedInt32Array([a, d, b, b, d, e])
				else:
					tri = PackedInt32Array([a, b, d, b, e, d])
				if st.x == Strip.ROOF:
					roof_indices.append_array(tri)
				else:
					indices.append_array(tri)
				for q in 2:
					var i0 := tri[q * 3]
					var i1 := tri[q * 3 + 1]
					var i2 := tri[q * 3 + 2]
					var fn := -(verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
					normals[i0] += fn
					normals[i1] += fn
					normals[i2] += fn
	var cap: Array = []
	if cap_start or cap_end:
		cap = _end_caps(edge, settings, profiles, origin, cap_start, cap_end, lod)
	if indices.is_empty() and roof_indices.is_empty():
		return {}
	for i in normals.size():
		var nv := normals[i]
		normals[i] = nv.normalized() if nv.length_squared() > 0.0 else Vector3.UP
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	var floor_arrays := _subset(arrays, indices)
	var roof_arrays := _subset(arrays, roof_indices)
	var rib: Array = []
	if rib_start or rib_end:
		var rb := _RibBuilder.new()
		if rib_start:
			rb.add_rib(profiles[0], origin, settings, lod)
		if rib_end:
			rb.add_rib(profiles[profiles.size() - 1], origin, settings, lod)
		rib = rb.arrays()
	return {"floor": floor_arrays, "roof": roof_arrays, "cap": cap if not cap.is_empty() else null,
		"rib": rib if not rib.is_empty() else null, "origin": origin, "vertices": verts.size(),
		"triangles": (indices.size() + roof_indices.size()) / 3}


## The vertices `indices` uses, as their own arrays (empty if there are none).
static func _subset(arrays: Array, indices: PackedInt32Array) -> Array:
	if indices.is_empty():
		return []
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var remap := PackedInt32Array()
	remap.resize(verts.size())
	remap.fill(-1)
	var used := PackedInt32Array()
	var out_idx := PackedInt32Array()
	out_idx.resize(indices.size())
	for i in indices.size():
		var v := indices[i]
		if remap[v] < 0:
			remap[v] = used.size()
			used.append(v)
		out_idx[i] = remap[v]
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var cs := PackedColorArray()
	var u1 := PackedVector2Array()
	var u2 := PackedVector2Array()
	var cu := PackedFloat32Array()
	var src_n: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var src_c: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var src_u1: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var src_u2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var src_cu: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var count := used.size()
	vs.resize(count)
	ns.resize(count)
	cs.resize(count)
	u1.resize(count)
	u2.resize(count)
	cu.resize(count * 4)
	for i in count:
		var v := used[i]
		vs[i] = verts[v]
		ns[i] = src_n[v]
		cs[i] = src_c[v]
		u1[i] = src_u1[v]
		u2[i] = src_u2[v]
		for c in 4:
			cu[i * 4 + c] = src_cu[v * 4 + c]
	out[Mesh.ARRAY_VERTEX] = vs
	out[Mesh.ARRAY_NORMAL] = ns
	out[Mesh.ARRAY_COLOR] = cs
	out[Mesh.ARRAY_TEX_UV] = u1
	out[Mesh.ARRAY_TEX_UV2] = u2
	out[Mesh.ARRAY_CUSTOM0] = cu
	out[Mesh.ARRAY_INDEX] = out_idx
	return out


## Flat walls closing the tunnel at its ends: the cross-section's outline (floor from wall
## to wall, then the ceiling back over), filled in, facing into the tunnel. Drawn with the
## roof material (strata), with the same vertex data layout.
static func _end_caps(edge: TunnelEdge, settings: TunnelSettings, profiles: Array[TunnelProfile], origin: Vector3, cap_start: bool, cap_end: bool, lod: int) -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var custom := PackedFloat32Array()
	var indices := PackedInt32Array()
	for which in 2:
		if (which == 0 and not cap_start) or (which == 1 and not cap_end):
			continue
		var pr: TunnelProfile = profiles[0] if which == 0 else profiles[profiles.size() - 1]
		var fwd := Vector3.UP.cross(pr.right).normalized()
		# Faces back into the tunnel: at the start that is forwards, at the end backwards.
		var facing := fwd if which == 0 else -fwd
		var outline := PackedVector2Array()
		var steps := maxi(48 >> mini(lod, 2), 12)
		# Floor, left wall foot to right wall foot.
		var left := -pr.foot[0].x
		var right := pr.foot[1].x
		for i in steps + 1:
			var x := lerpf(left + 0.01, right - 0.01, float(i) / float(steps))
			var fy := pr.floor_y(x)
			if not is_nan(fy):
				outline.append(Vector2(x, fy))
		# Ceiling, right foot back over to the left foot.
		for i in range(1, steps * 2):
			var phi := lerpf(pr.roof_from, pr.roof_to, float(i) / float(steps * 2))
			outline.append(pr.roof_point(phi))
		var tris := Geometry2D.triangulate_polygon(outline)
		if tris.is_empty():
			continue
		var base := verts.size()
		var w := pr.weights
		# A little inside the tunnel and a little bigger than the section, so its rim tucks
		# behind the walls and floor with no gap.
		for p in outline:
			verts.append(pr.to_world(p * 1.02) - origin + facing * 0.3)
			normals.append(facing)
			colours.append(Color(0, 0, 0, 0))
			uvs.append(Vector2(pr.at + edge.uv_offset + p.y * 0.3, p.x))
			uv2s.append(Vector2(w[TunnelSettings.POOLS], 100.0))
			custom.append_array(PackedFloat32Array([0.0, 0.0, 0.0, 1.0]))
		# Wind each triangle so its front faces `facing` (Godot: clockwise from the front).
		for t in range(0, tris.size(), 3):
			var a := tris[t] + base
			var b := tris[t + 1] + base
			var c := tris[t + 2] + base
			var n := (verts[b] - verts[a]).cross(verts[c] - verts[a])
			if n.dot(facing) > 0.0:
				indices.append_array(PackedInt32Array([a, c, b]))
			else:
				indices.append_array(PackedInt32Array([a, b, c]))
	if indices.is_empty():
		return []
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_COLOR] = colours
	out[Mesh.ARRAY_TEX_UV] = uvs
	out[Mesh.ARRAY_TEX_UV2] = uv2s
	out[Mesh.ARRAY_CUSTOM0] = custom
	out[Mesh.ARRAY_INDEX] = indices
	return out


static func _in_shaft(p: Vector3, shafts: PackedVector4Array) -> bool:
	for sh in shafts:
		var dx := p.x - sh.x
		var dz := p.z - sh.y
		if dx * dx + dz * dz < sh.z * sh.z and p.y > sh.w:
			return true
	return false


## The ribs: flat-shaded boxes, so every face gets its own four vertices.
class _RibBuilder:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	## A quad a b c d (in order round it) facing `toward` (roughly).
	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, toward: Vector3) -> void:
		var n := (b - a).cross(d - a)
		if n.length_squared() < 0.000001:
			return
		var i := verts.size()
		verts.append_array(PackedVector3Array([a, b, c, d]))
		# Right-handed normal must point away from the viewer for Godot's clockwise fronts.
		var faces_out := n.dot(toward) > 0.0
		var fn := n.normalized() if faces_out else -n.normalized()
		normals.append_array(PackedVector3Array([fn, fn, fn, fn]))
		if faces_out:
			indices.append_array(PackedInt32Array([i, i + 3, i + 1, i + 1, i + 3, i + 2]))
		else:
			indices.append_array(PackedInt32Array([i, i + 1, i + 3, i + 1, i + 2, i + 3]))

	func add_rib(pr: TunnelProfile, origin: Vector3, settings: TunnelSettings, lod: int) -> void:
		var fwd := Vector3.UP.cross(pr.right).normalized()
		var half := 4.0
		var inner := 3.5
		var outer := 9.0
		var count := maxi(12, ceili((pr.roof_to - pr.roof_from) * (pr.r + pr.hw) * 0.5 / (6.0 * float(1 << mini(lod, 2)))))
		var c := pr.centre - origin
		var prev_in := Vector3.ZERO
		var prev_out := Vector3.ZERO
		var prev_dir := Vector3.ZERO
		for j in count + 1:
			var phi := lerpf(pr.roof_from, pr.roof_to, float(j) / float(count))
			var rr := pr.roof_radius(phi)
			var dirv := pr.right * cos(phi) + Vector3.UP * sin(phi)
			var p_in := c + dirv * (rr - inner)
			var p_out := c + dirv * (rr + outer)
			if j > 0:
				var mid_dir := (dirv + prev_dir).normalized()
				# Underside (facing the tunnel's middle), then the two sides.
				quad(prev_in - fwd * half, p_in - fwd * half, p_in + fwd * half, prev_in + fwd * half, -mid_dir)
				quad(prev_in - fwd * half, prev_out - fwd * half, p_out - fwd * half, p_in - fwd * half, -fwd)
				quad(prev_in + fwd * half, p_in + fwd * half, p_out + fwd * half, prev_out + fwd * half, fwd)
			prev_in = p_in
			prev_out = p_out
			prev_dir = dirv
		# End caps of the arch at the feet.
		for side in 2:
			var phi := pr.roof_from if side == 1 else pr.roof_to
			var rr := pr.roof_radius(phi)
			var dirv := pr.right * cos(phi) + Vector3.UP * sin(phi)
			var p_in := c + dirv * (rr - inner)
			var p_out := c + dirv * (rr + outer)
			var down := Vector3.DOWN
			quad(p_in - fwd * half, p_in + fwd * half, p_in + fwd * half + down * 1.5, p_in - fwd * half + down * 1.5, -dirv)
		# The floor plate, each side of the river.
		var top := -pr.fd + 0.6
		var bottom := -pr.fd - 1.5
		for side in 2:
			var sign := 1.0 if side == 1 else -1.0
			var x0 := sign * (pr.ch + 2.0)
			var x1 := sign * pr.foot[side].x
			var a := c + pr.right * x0
			var b := c + pr.right * x1
			var up_t := Vector3.UP * top
			var up_b := Vector3.UP * bottom
			quad(a + up_t - fwd * half, b + up_t - fwd * half, b + up_t + fwd * half, a + up_t + fwd * half, Vector3.UP)
			quad(a + up_b - fwd * half, b + up_b - fwd * half, b + up_t - fwd * half, a + up_t - fwd * half, -fwd)
			quad(a + up_b + fwd * half, a + up_t + fwd * half, b + up_t + fwd * half, b + up_b + fwd * half, fwd)
			quad(a + up_b - fwd * half, a + up_t - fwd * half, a + up_t + fwd * half, a + up_b + fwd * half, -pr.right * sign)

	func arrays() -> Array:
		if indices.is_empty():
			return []
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_NORMAL] = normals
		arr[Mesh.ARRAY_INDEX] = indices
		return arr
