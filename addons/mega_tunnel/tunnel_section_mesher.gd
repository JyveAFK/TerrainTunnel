class_name TunnelSectionMesher
extends RefCounted
## Builds one terraced section of a tunnel (from distance s0 to s1 along it) as a mesh:
## rings of the cross-section (TunnelProfile) every step along the tunnel, each ring made of
## strips (river channel, each shelf, each riser, the ceiling) with their own vertices, so
## terrace edges stay sharp at every level of detail. Each end gets a skirt folded back into
## the rock, which hides cracks against a neighbour built at another level.
##
## Where a stretch ends (a junction cavern, a fork, an entrance or a dead end) it adds a
## structural rib: an arch round the ceiling and a plate across the floor, hiding the seam
## with the cave-field mesh there. Holes are left in the ceiling under shafts.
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


## Returns {"arrays", "rib" (arrays or null), "origin", "vertices"}, or {} if the section is
## empty.
static func build(edge: TunnelEdge, settings: TunnelSettings, s0: float, s1: float, lod: int, shafts: PackedVector4Array, rib_start: bool, rib_end: bool) -> Dictionary:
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
		strips.append(Vector4i(Strip.CHANNEL, side, 0, channel_cols))
		var x0 := mid.shelf_x0[side]
		var rx := mid.riser_x0[side]
		for k in x0.size():
			var flat := rx[k] - x0[k]
			strips.append(Vector4i(Strip.SHELF, side, k, clampi(roundi(flat / step_x), 1, 64) + 1))
			if k < x0.size() - 1:
				strips.append(Vector4i(Strip.RISER, side, k, 2))
	var arc := (mid.roof_to - mid.roof_from) * mid.r
	strips.append(Vector4i(Strip.ROOF, 0, 0, maxi(8, ceili(arc / step_x)) + 1))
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
				indices.append_array(tri)
				for q in 2:
					var i0 := tri[q * 3]
					var i1 := tri[q * 3 + 1]
					var i2 := tri[q * 3 + 2]
					var fn := -(verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
					normals[i0] += fn
					normals[i1] += fn
					normals[i2] += fn
	if indices.is_empty():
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
	arrays[Mesh.ARRAY_INDEX] = indices
	var rib: Array = []
	if rib_start or rib_end:
		var rb := _RibBuilder.new()
		if rib_start:
			rb.add_rib(profiles[0], origin, settings, lod)
		if rib_end:
			rb.add_rib(profiles[profiles.size() - 1], origin, settings, lod)
		rib = rb.arrays()
	return {"arrays": arrays, "rib": rib if not rib.is_empty() else null, "origin": origin, "vertices": verts.size(), "triangles": indices.size() / 3}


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
		var count := maxi(12, ceili((pr.roof_to - pr.roof_from) * pr.r / (6.0 * float(1 << mini(lod, 2)))))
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
