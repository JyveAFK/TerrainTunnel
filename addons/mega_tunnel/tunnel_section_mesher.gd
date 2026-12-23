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
## - UV: the unwrap, in metres: distance along the tunnel (plus a per-tunnel offset), and the
##   distance measured round the section's surface (0 in the middle of the river bed, out
##   along the floor and terraces to each wall's foot, negative to the left, then on from
##   the right foot up over the ceiling). The same at every level of detail, so a texture
##   can be tiled straight onto it (no triplanar needed). End walls get flat (x, y) metres.
## - UV2: pools weight, metres above the shelf below (0 on the floor).
## - CUSTOM0: metres from the shelf's front edge, road on this shelf (0..1), ramp (0..1),
##   1 (marks section geometry).
## - CUSTOM1: metres across from the middle (straight across, for the built-in floor
##   painting), 0.
## - CUSTOM2, CUSTOM3 (only with TunnelWorld.swap_style EASE): how far the point moves (xyz) to
##   lie on the same piece 1 and 2 levels coarser, and the packed normal it has there (w).

enum Strip { CHANNEL, SHELF, RISER, ROOF }

const CUSTOM_FLAGS := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)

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
## close the tunnel with a flat end wall there. easing: store the coarser shapes with
## each point (see CUSTOM2 above). shape_only: just the grid of points, for _coarser_shape().
static func build(edge: TunnelEdge, settings: TunnelSettings, s0: float, s1: float, lod: int, shafts: PackedVector4Array, rib_start: bool, rib_end: bool, cap_start: bool = false, cap_end: bool = false, part: int = ALL_PARTS, easing: bool = false, shape_only: bool = false) -> Dictionary:
	var scale := float(1 << lod)
	var ds := settings.section_step * scale
	var step_x := settings.section_across_step * scale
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
		var cols := _roof_columns(settings, mid.r, arc, lod)
		if easing:
			# Each level has exactly twice the columns of the next, or the finer ones would cut the
			# coarser one's corners when they ease into its shape.
			cols = _roof_columns(settings, mid.r, arc, settings.section_lod_max) << (settings.section_lod_max - lod)
		strips.append(Vector4i(Strip.ROOF, 0, 0, cols + 1))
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
	var custom1 := PackedFloat32Array()
	var centres := PackedVector3Array() # per ring, local
	# Unskirted rings one step beyond each end, only for the normals: so the shading at a
	# piece's end ring matches its neighbour's (no seam line at the joins).
	var ghosts := PackedVector3Array()
	ghosts.resize(ring_size * 2)
	verts.resize(rings * ring_size)
	custom1.resize(rings * ring_size * 2)
	colours.resize(rings * ring_size)
	uvs.resize(rings * ring_size)
	uv2s.resize(rings * ring_size)
	custom.resize(rings * ring_size * 4)
	var pts := PackedVector2Array()
	pts.resize(ring_size)
	var profiles: Array[TunnelProfile] = []
	for i in stations.size():
		profiles.append(TunnelProfile.make(edge, settings, stations[i]))
	var ghost_profiles: Array[TunnelProfile] = [TunnelProfile.make(edge, settings, s0 - ds), TunnelProfile.make(edge, settings, s1 + ds)]
	for ring in rings + 2:
		var ghost := ring >= rings
		var si := clampi(ring - 1, 0, stations.size() - 1)
		var pr := profiles[si] if not ghost else ghost_profiles[ring - rings]
		var is_skirt := ring == 0 or ring == rings - 1
		var w := pr.weights
		var farm := w[TunnelSettings.FARMLAND]
		var colour := Color(w[TunnelSettings.RESIDENTIAL], w[TunnelSettings.INDUSTRIAL], w[TunnelSettings.PARK], farm)
		var pools := w[TunnelSettings.POOLS]
		var u_along := pr.at + edge.uv_offset
		var knots: Array[PackedVector3Array] = []
		var roof_len := PackedFloat32Array()
		var roof_base := 0.0
		if not ghost:
			centres.append(pr.centre - origin)
			knots = [pr.arc_knots(0), pr.arc_knots(1)]
			if with_roof:
				roof_len = pr.roof_lengths()
			roof_base = knots[1][knots[1].size() - 1].z
		for t in strips.size():
			var st := strips[t]
			var base := ring * ring_size + strip_off[t]
			var side := st.y
			var sign := 1.0 if side == 1 else -1.0
			var k := st.z
			for c in st.w:
				var f := float(c) / float(st.w - 1)
				var p := Vector2.ZERO
				var v := 0.0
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
				if ghost:
					ghosts[(ring - rings) * ring_size + strip_off[t] + c] = pr.to_world(p) - origin
					continue
				# The unwrap's v (TunnelProfile.floor_arc / roof_arc, from the tables directly).
				match st.x:
					Strip.ROOF:
						var rf := f * float(TunnelProfile.ROOF_SAMPLES)
						var ri := mini(floori(rf), TunnelProfile.ROOF_SAMPLES - 1)
						v = roof_base + lerpf(roof_len[ri], roof_len[ri + 1], rf - float(ri))
					Strip.SHELF:
						v = sign * (knots[side][10 + 2 * k].z + front)
					Strip.RISER:
						var ka := knots[side][11 + 2 * k]
						var kb := knots[side][12 + 2 * k]
						v = sign * lerpf(ka.z, kb.z, f)
					_:
						v = pr.floor_arc(p.x)
				var across := p.x
				if is_skirt:
					p += p.normalized() * skirt
				var idx := base + c
				verts[idx] = pr.to_world(p) - origin
				colours[idx] = colour
				uvs[idx] = Vector2(u_along, v)
				custom1[idx * 2] = across
				uv2s[idx] = Vector2(pools, above)
				custom[idx * 4] = front
				custom[idx * 4 + 1] = road
				custom[idx * 4 + 2] = ramp
				custom[idx * 4 + 3] = 1.0

	# Triangles, wound so the front faces the air (Godot: clockwise from the front).
	var indices := PackedInt32Array()
	var roof_indices := PackedInt32Array()
	# Ceiling quads a shaft reaches, as (a, b, d, e, flipped): redrawn finely with the hole cut.
	var holed: Array[PackedInt32Array] = []
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	# Positions for shading: the skirt rings (first and last) stand in for the ghost rings, the
	# surface carried on one step past the piece's ends, so both sides of a join agree.
	var shade := verts.duplicate()
	var last_ring := (rings - 1) * ring_size
	for i in ring_size:
		shade[i] = ghosts[i]
		shade[last_ring + i] = ghosts[ring_size + i]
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
				var tri: PackedInt32Array
				if flip:
					tri = PackedInt32Array([a, d, b, b, d, e])
				else:
					tri = PackedInt32Array([a, b, d, b, e, d])
				if st.x == Strip.ROOF:
					if not shafts.is_empty() and _near_shaft(verts[a] + origin, verts[b] + origin, verts[d] + origin, verts[e] + origin, shafts):
						holed.append(PackedInt32Array([a, b, d, e, 1 if flip else 0]))
					else:
						roof_indices.append_array(tri)
				else:
					indices.append_array(tri)
				for q in 2:
					var i0 := tri[q * 3]
					var i1 := tri[q * 3 + 1]
					var i2 := tri[q * 3 + 2]
					var v0 := shade[i0]
					var fn := -(shade[i1] - v0).cross(shade[i2] - v0)
					normals[i0] += fn
					normals[i1] += fn
					normals[i2] += fn
	var cap: Array = []
	if cap_start or cap_end:
		cap = _end_caps(edge, settings, profiles, origin, cap_start, cap_end, lod)
	if indices.is_empty() and roof_indices.is_empty() and holed.is_empty():
		return {}
	for i in normals.size():
		var nv := normals[i]
		normals[i] = nv.normalized() if nv.length_squared() > 0.0 else Vector3.UP
	if shape_only:
		return {"verts": verts, "normals": normals, "strips": strips, "strip_off": strip_off, "ring_size": ring_size, "stations": stations}
	# Per coarser level: each point's move onto that level's surface, and its normal there.
	var moves: Array[PackedVector3Array] = []
	var looks: Array[PackedVector3Array] = []
	var coarser := mini(settings.section_lod_max - lod, TunnelSwap.SHAPES) if easing else 0
	for d in range(1, coarser + 1):
		var shape := build(edge, settings, s0, s1, lod + d, PackedVector4Array(), false, false, false, false, part, true, true)
		var found := _coarser_shape(shape, verts, strips, strip_off, ring_size, stations)
		moves.append(found[0])
		looks.append(found[1])
	# The quads round a shaft, split into small cells (points on the quad's own flat surface,
	# so its edges still meet its neighbours), less the cells inside the shaft. The hole is the
	# same size at every level of detail, and the shaft's collar hides its stepped edge.
	for quad in holed:
		var a := quad[0]
		var b := quad[1]
		var d := quad[2]
		var e := quad[3]
		var cell := _hole_cell(shafts)
		var nx := maxi(1, ceili(maxf(verts[a].distance_to(verts[b]), verts[d].distance_to(verts[e])) / cell))
		var ny := maxi(1, ceili(maxf(verts[a].distance_to(verts[d]), verts[b].distance_to(verts[e])) / cell))
		var first := verts.size()
		for j in ny + 1:
			var g := float(j) / float(ny)
			for i in nx + 1:
				var f := float(i) / float(nx)
				verts.append(verts[a].lerp(verts[b], f).lerp(verts[d].lerp(verts[e], f), g))
				normals.append(normals[a].lerp(normals[b], f).lerp(normals[d].lerp(normals[e], f), g).normalized())
				colours.append(colours[a].lerp(colours[b], f).lerp(colours[d].lerp(colours[e], f), g))
				uvs.append(uvs[a].lerp(uvs[b], f).lerp(uvs[d].lerp(uvs[e], f), g))
				uv2s.append(uv2s[a].lerp(uv2s[b], f).lerp(uv2s[d].lerp(uv2s[e], f), g))
				for level in moves.size():
					var m := moves[level]
					var l := looks[level]
					m.append(m[a].lerp(m[b], f).lerp(m[d].lerp(m[e], f), g))
					l.append(l[a].lerp(l[b], f).lerp(l[d].lerp(l[e], f), g))
					moves[level] = m
					looks[level] = l
				for c in 4:
					custom.append(lerpf(lerpf(custom[a * 4 + c], custom[b * 4 + c], f), lerpf(custom[d * 4 + c], custom[e * 4 + c], f), g))
				for c in 2:
					custom1.append(lerpf(lerpf(custom1[a * 2 + c], custom1[b * 2 + c], f), lerpf(custom1[d * 2 + c], custom1[e * 2 + c], f), g))
		for j in ny:
			for i in nx:
				var ia := first + j * (nx + 1) + i
				var ib := ia + 1
				var id := ia + nx + 1
				var ie := id + 1
				if _in_shaft((verts[ia] + verts[ie]) * 0.5 + origin, shafts, cell * 0.5):
					continue
				if quad[4] == 1:
					roof_indices.append_array(PackedInt32Array([ia, id, ib, ib, id, ie]))
				else:
					roof_indices.append_array(PackedInt32Array([ia, ib, id, ib, ie, id]))
	if indices.is_empty() and roof_indices.is_empty() and cap.is_empty():
		return {}
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	arrays[Mesh.ARRAY_CUSTOM1] = custom1
	for d in moves.size():
		arrays[Mesh.ARRAY_CUSTOM2 + d] = _pack_shape(moves[d], looks[d])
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


## Columns round the ceiling (`arc` metres of it) at a level of detail.
static func _roof_columns(settings: TunnelSettings, radius: float, arc: float, lod: int) -> int:
	var scale := float(1 << lod)
	var width := settings.roof_column_size if settings.roof_column_size > 0.0 else radius / 60.0
	return maxi(8, ceili(arc / maxf(settings.section_across_step * scale, width * scale)))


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
	var c1 := PackedFloat32Array()
	var src_c1: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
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
	c1.resize(count * 2)
	for i in count:
		var v := used[i]
		vs[i] = verts[v]
		ns[i] = src_n[v]
		cs[i] = src_c[v]
		u1[i] = src_u1[v]
		u2[i] = src_u2[v]
		for c in 4:
			cu[i * 4 + c] = src_cu[v * 4 + c]
		c1[i * 2] = src_c1[v * 2]
		c1[i * 2 + 1] = src_c1[v * 2 + 1]
	out[Mesh.ARRAY_VERTEX] = vs
	out[Mesh.ARRAY_NORMAL] = ns
	out[Mesh.ARRAY_COLOR] = cs
	out[Mesh.ARRAY_TEX_UV] = u1
	out[Mesh.ARRAY_TEX_UV2] = u2
	out[Mesh.ARRAY_CUSTOM0] = cu
	out[Mesh.ARRAY_CUSTOM1] = c1
	for channel: int in [Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		if arrays[channel] == null:
			continue
		var src_shape: PackedVector4Array = arrays[channel]
		var shape := PackedVector4Array()
		shape.resize(count)
		for i in count:
			shape[i] = src_shape[used[i]]
		out[channel] = shape.to_byte_array().to_float32_array()
	out[Mesh.ARRAY_INDEX] = out_idx
	return out


## Where each point of a piece lies on the same piece at a coarser level (`shape`, from build()
## with shape_only): [how far it has to move, the normal there].
static func _coarser_shape(shape: Dictionary, verts: PackedVector3Array, strips: Array[Vector4i], strip_off: PackedInt32Array, ring_size: int, stations: PackedFloat32Array) -> Array[PackedVector3Array]:
	var to_verts: PackedVector3Array = shape.verts
	var to_normals: PackedVector3Array = shape.normals
	var to_strips: Array[Vector4i] = shape.strips
	var to_off: PackedInt32Array = shape.strip_off
	var to_size: int = shape.ring_size
	var to_stations: PackedFloat32Array = shape.stations
	var move := PackedVector3Array()
	var look := PackedVector3Array()
	move.resize(verts.size())
	look.resize(verts.size())
	var j := 0
	for i in stations.size():
		while j < to_stations.size() - 2 and stations[i] >= to_stations[j + 1]:
			j += 1
		var g := (stations[i] - to_stations[j]) / (to_stations[j + 1] - to_stations[j])
		for t in strips.size():
			var cols := strips[t].w
			var to_cols := to_strips[t].w
			var from := (i + 1) * ring_size + strip_off[t] # + 1: the skirt ring comes first.
			var to := (j + 1) * to_size + to_off[t]
			for c in cols:
				# The river channel's last column is the bank's edge, the rest are even.
				var at := float(c) / float(cols - 1) * float(to_cols - 1)
				if strips[t].x == Strip.CHANNEL:
					at = float(to_cols - 1) if c == cols - 1 else float(c) / float(cols - 2) * float(to_cols - 2)
				var k := mini(floori(at), to_cols - 2)
				var f := at - float(k)
				var a := to + k
				var b := a + 1
				var d := a + to_size
				var e := d + 1
				# The two triangles of a quad, split from b to d as build() does.
				var p: Vector3
				var n: Vector3
				if f + g <= 1.0:
					p = to_verts[a] + (to_verts[b] - to_verts[a]) * f + (to_verts[d] - to_verts[a]) * g
					n = to_normals[a] + (to_normals[b] - to_normals[a]) * f + (to_normals[d] - to_normals[a]) * g
				else:
					p = to_verts[e] + (to_verts[d] - to_verts[e]) * (1.0 - f) + (to_verts[b] - to_verts[e]) * (1.0 - g)
					n = to_normals[e] + (to_normals[d] - to_normals[e]) * (1.0 - f) + (to_normals[b] - to_normals[e]) * (1.0 - g)
				move[from + c] = p - verts[from + c]
				look[from + c] = n
	# The skirts move with the ring they hang from.
	var last := (stations.size() + 1) * ring_size
	for i in ring_size:
		move[i] = move[ring_size + i]
		look[i] = look[ring_size + i]
		move[last + i] = move[last - ring_size + i]
		look[last + i] = look[last - ring_size + i]
	return [move, look]


## Moves and normals as the shader reads them: xyz the move, w the packed normal.
static func _pack_shape(move: PackedVector3Array, look: PackedVector3Array) -> PackedVector4Array:
	var out := PackedVector4Array()
	out.resize(move.size())
	for i in move.size():
		var m := move[i]
		out[i] = Vector4(m.x, m.y, m.z, _pack_normal(look[i]))
	return out


## A direction in one float (which holds 24 bits exactly): folded onto a square, 12 bits a side.
## Never 0, which means "none stored". Unpacked by swap_normal() in tunnel_swap.gdshaderinc.
static func _pack_normal(n: Vector3) -> float:
	n /= maxf(absf(n.x) + absf(n.y) + absf(n.z), 0.000001)
	var x := n.x
	var y := n.y
	if n.z < 0.0:
		x = (1.0 - absf(n.y)) * (1.0 if n.x >= 0.0 else -1.0)
		y = (1.0 - absf(n.x)) * (1.0 if n.y >= 0.0 else -1.0)
	return float(roundi((x * 0.5 + 0.5) * 4095.0) * 4096 + maxi(roundi((y * 0.5 + 0.5) * 4095.0), 1))


## Flat walls closing the tunnel at its ends: the cross-section's outline (floor from wall
## to wall, then the ceiling back over), filled in, facing into the tunnel. Drawn with the
## roof material (strata), with the same vertex data layout.
static func _end_caps(_edge: TunnelEdge, settings: TunnelSettings, profiles: Array[TunnelProfile], origin: Vector3, cap_start: bool, cap_end: bool, lod: int) -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var custom := PackedFloat32Array()
	var custom1 := PackedFloat32Array()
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
		# Floor, left wall foot to right wall foot, through every corner of the terraces: a
		# straight line past a corner would leave a gap over the lower terrace.
		var floor_left := pr.arc_knots(0)
		for i in range(floor_left.size() - 1, 0, -1):
			outline.append(Vector2(-floor_left[i].x, floor_left[i].y))
		for k in pr.arc_knots(1):
			outline.append(Vector2(k.x, k.y))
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
			# Flat metres across and up the wall (seen from inside, x to the right).
			uvs.append(Vector2(p.x if which == 1 else -p.x, -p.y))
			uv2s.append(Vector2(w[TunnelSettings.POOLS], 100.0))
			custom.append_array(PackedFloat32Array([0.0, 0.0, 0.0, 1.0]))
			custom1.append_array(PackedFloat32Array([p.x, 0.0]))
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
	out[Mesh.ARRAY_CUSTOM1] = custom1
	out[Mesh.ARRAY_INDEX] = indices
	return out


## True when p is inside a shaft, or within `extra` metres of its side.
static func _in_shaft(p: Vector3, shafts: PackedVector4Array, extra: float) -> bool:
	for sh in shafts:
		var dx := p.x - sh.x
		var dz := p.z - sh.y
		var reach := sh.z + extra
		if dx * dx + dz * dz < reach * reach and p.y > sh.w:
			return true
	return false


## Size (metres) of the cells the ceiling is split into round a shaft.
static func _hole_cell(shafts: PackedVector4Array) -> float:
	var smallest := INF
	for sh in shafts:
		if sh.z > 0.0:
			smallest = minf(smallest, sh.z)
	return clampf(smallest / 6.0, 1.0, 6.0)


## True when the quad's box (seen from above) comes within reach of a shaft's hole.
static func _near_shaft(a: Vector3, b: Vector3, d: Vector3, e: Vector3, shafts: PackedVector4Array) -> bool:
	var lo := a.min(b).min(d.min(e))
	var hi := a.max(b).max(d.max(e))
	var extra := _hole_cell(shafts)
	for sh in shafts:
		var dx := sh.x - clampf(sh.x, lo.x, hi.x)
		var dz := sh.y - clampf(sh.y, lo.z, hi.z)
		var reach := sh.z + extra
		if dx * dx + dz * dz < reach * reach and hi.y > sh.w:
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
