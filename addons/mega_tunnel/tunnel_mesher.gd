class_name TunnelMesher
extends RefCounted
## Turns the cave field inside one cubic chunk into a mesh (surface nets: one vertex per
## grid cell that the surface passes through, joined into quads across every grid edge the
## surface crosses). The grid reaches one cell past the chunk on every side, so neighbouring
## chunks overlap slightly: where a finer chunk meets a coarser one the two surfaces cross
## instead of leaving a crack.
##
## Vertex data for the rock shader:
## - COLOR: residential, industrial, park, farmland weights.
## - UV: distance along the tunnel (plus a per-tunnel offset), metres across from the middle.
## - UV2: pools weight, metres above the tunnel's floor.

const BLOCK := 4


## Returns {} when there is no surface, else the mesh arrays and a few numbers.
static func build(field: TunnelField, origin: Vector3, size: float, n: int) -> Dictionary:
	var vs := size / float(n)
	var m := n + 3 # samples per axis: grid coords -1 .. n + 1
	var mm := m * m
	var values := PackedFloat32Array()
	values.resize(m * mm)
	var done := PackedByteArray()
	done.resize(m * mm)
	var evals := 0

	# Coarse pass: block corners. A block far from the surface on every corner is filled
	# with that sign without sampling inside.
	var stops := PackedInt32Array()
	var a := 0
	while a < m - 1:
		stops.append(a)
		a += BLOCK
	stops.append(m - 1)
	# Every sample in a block lies within half a block diagonal of some corner; the field
	# changes at most about 1.3 m per metre.
	var margin := float(BLOCK) * vs * 0.866 * 1.35
	var origin0 := origin - Vector3(vs, vs, vs)
	for zi in stops.size():
		for yi in stops.size():
			for xi in stops.size():
				var ix := stops[xi]
				var iy := stops[yi]
				var iz := stops[zi]
				var idx := ix + iy * m + iz * mm
				values[idx] = field.distance(origin0 + Vector3(ix, iy, iz) * vs)
				done[idx] = 1
				evals += 1
	var any_surface := false
	var nb := stops.size() - 1
	var far_block := PackedByteArray()
	far_block.resize(nb * nb * nb)
	# Space drawn by terraced sections (see TunnelField.sweep_margin): blocks wholly inside
	# it are skipped, quads are only tested in blocks it cuts through.
	var sweeps := field.has_sweeps()
	var block_margin := PackedFloat32Array()
	block_margin.resize(nb * nb * nb)
	block_margin.fill(-INF)
	var block_half := float(BLOCK) * vs * 0.866 + 1.0
	for zi in stops.size() - 1:
		for yi in stops.size() - 1:
			for xi in stops.size() - 1:
				var x0 := stops[xi]
				var x1 := stops[xi + 1]
				var y0 := stops[yi]
				var y1 := stops[yi + 1]
				var z0 := stops[zi]
				var z1 := stops[zi + 1]
				var lo := INF
				var neg := false
				var pos := false
				for c in 8:
					var v := values[(x1 if c & 1 else x0) + (y1 if c & 2 else y0) * m + (z1 if c & 4 else z0) * mm]
					lo = minf(lo, absf(v))
					if v < 0.0:
						neg = true
					else:
						pos = true
				var far := lo > margin and not (neg and pos)
				var fill := -1.0 if neg else 1.0
				if sweeps and not far:
					var bc := origin0 + Vector3(float(x0 + x1), float(y0 + y1), float(z0 + z1)) * 0.5 * vs
					var sm := field.sweep_margin(bc)
					block_margin[xi + yi * nb + zi * nb * nb] = sm
					evals += 1
					if sm > block_half:
						far = true
						fill = 1.0
				for z in range(z0, z1 + 1):
					for y in range(y0, y1 + 1):
						var row := y * m + z * mm
						for x in range(x0, x1 + 1):
							var i := x + row
							if done[i] == 1:
								continue
							if far:
								if done[i] == 0:
									values[i] = fill * margin
									done[i] = 2
							else:
								values[i] = field.distance(origin0 + Vector3(x, y, z) * vs)
								done[i] = 1
								evals += 1
				if not far:
					any_surface = true
				else:
					far_block[xi + yi * nb + zi * nb * nb] = 1
	if not any_surface:
		return {"evals": evals}

	# Cells: one vertex where the sign changes across the cell.
	var cm := m - 1
	var cmm := cm * cm
	var cell_vert := PackedInt32Array()
	cell_vert.resize(cm * cmm)
	cell_vert.fill(-1)
	var positions := PackedVector3Array()
	var corner := PackedFloat32Array()
	corner.resize(8)
	const EDGES := [[0, 1], [2, 3], [4, 5], [6, 7], [0, 2], [1, 3], [4, 6], [5, 7], [0, 4], [1, 5], [2, 6], [3, 7]]
	const OFFS := [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(0, 1, 1), Vector3(1, 1, 1)]
	var active := PackedInt32Array()
	var vert_cell := PackedInt32Array() # sample index of each vertex's cell's low corner
	for z in cm:
		var bz := mini(z / BLOCK, nb - 1) * nb * nb
		for y in cm:
			var byz := mini(y / BLOCK, nb - 1) * nb + bz
			for x in cm:
				if far_block[mini(x / BLOCK, nb - 1) + byz] == 1:
					continue
				var base := x + y * m + z * mm
				var neg := 0
				for c in 8:
					var v := values[base + (c & 1) + ((c >> 1) & 1) * m + ((c >> 2) & 1) * mm]
					corner[c] = v
					if v < 0.0:
						neg += 1
				if neg == 0 or neg == 8:
					continue
				var sum := Vector3.ZERO
				var cnt := 0
				for e in EDGES:
					var c0: int = e[0]
					var c1: int = e[1]
					var v0 := corner[c0]
					var v1 := corner[c1]
					if (v0 < 0.0) == (v1 < 0.0):
						continue
					var t := v0 / (v0 - v1)
					sum += (OFFS[c0] as Vector3).lerp(OFFS[c1], t)
					cnt += 1
				cell_vert[x + y * cm + z * cmm] = positions.size()
				positions.append(Vector3(x, y, z) + sum / float(cnt))
				active.append(x + y * cm + z * cmm)
				vert_cell.append(base)

	# Quads across sign-changing grid edges.
	var tris := PackedInt32Array()
	var used := PackedByteArray()
	used.resize(positions.size())
	# Each sign-changing grid edge is shared by four active cells; visit it once, from the
	# cell at its low corner on both other axes.
	var axes := [Vector3i(1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, 0, 1)]
	for c in active:
		var cz := c / cmm
		var cy := (c - cz * cmm) / cm
		var cx := c - cz * cmm - cy * cm
		for ax in 3:
			var d: Vector3i = axes[ax]
			var u: Vector3i = axes[(ax + 1) % 3]
			var w: Vector3i = axes[(ax + 2) % 3]
			var p := Vector3i(cx, cy, cz) + u + w
			if p.x > cm - 1 or p.y > cm - 1 or p.z > cm - 1:
				continue
			var i0 := p.x + p.y * m + p.z * mm
			var v0 := values[i0]
			var v1 := values[i0 + d.x + d.y * m + d.z * mm]
			if (v0 < 0.0) == (v1 < 0.0):
				continue
			var cu := u.x + u.y * cm + u.z * cmm
			var cw := w.x + w.y * cm + w.z * cmm
			var pc := p.x + p.y * cm + p.z * cmm
			var c00 := cell_vert[pc - cu - cw]
			var c10 := cell_vert[pc - cw]
			var c11 := cell_vert[pc]
			var c01 := cell_vert[pc - cu]
			if c00 < 0 or c10 < 0 or c11 < 0 or c01 < 0:
				continue
			# Air on the v0 side: the face looks back along the axis.
			if v0 < 0.0:
				tris.append_array([c00, c10, c11, c00, c11, c01])
			else:
				tris.append_array([c00, c11, c10, c00, c01, c11])
	if tris.is_empty():
		return {"evals": evals}

	# Drop quads that are clipped (outside an entrance collar).
	var keep := PackedInt32Array()
	var world := PackedVector3Array()
	world.resize(positions.size())
	for i in positions.size():
		world[i] = origin0 + positions[i] * vs
	var has_clip := not field.openings.is_empty()
	for t in range(0, tris.size(), 6):
		if has_clip or sweeps:
			var cen := (world[tris[t]] + world[tris[t + 1]] + world[tris[t + 2]] + world[tris[t + 5]]) * 0.25
			if has_clip and field.clipped(cen, vs):
				continue
			if sweeps:
				var gc := (cen - origin0) / vs
				var bi := mini(maxi(floori(gc.x / float(BLOCK)), 0), nb - 1) + mini(maxi(floori(gc.y / float(BLOCK)), 0), nb - 1) * nb + mini(maxi(floori(gc.z / float(BLOCK)), 0), nb - 1) * nb * nb
				var bm := block_margin[bi]
				if bm > block_half:
					continue
				if (bm > -block_half or bm == -INF) and field.sweep_margin(cen) > 0.0:
					evals += 1
					continue
		for k in 6:
			keep.append(tris[t + k])
			used[tris[t + k]] = 1
	if keep.is_empty():
		return {"evals": evals}

	# Compact the vertices and fill in their data.
	var remap := PackedInt32Array()
	remap.resize(positions.size())
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var eps := vs * 0.5
	for i in positions.size():
		if used[i] == 0:
			remap[i] = -1
			continue
		remap[i] = verts.size()
		var p := world[i]
		var g := _grid_gradient(values, done, vert_cell[i], positions[i] - positions[i].floor(), m)
		if g == Vector3.ZERO:
			g = field.gradient(p, eps)
			evals += 4
		var into := g.normalized() if g.length_squared() > 0.0 else Vector3.DOWN
		normals.append(-into)
		# The ring of cells past the chunk's edge only exists to cover cracks against a
		# neighbour of another size: sink it into the rock (more the further out), so it
		# hides behind the neighbour's surface instead of standing proud of it.
		var gp := positions[i] - Vector3.ONE # grid coords: 0..n inside the chunk
		var out := maxf(maxf(maxf(-gp.x, gp.x - float(n)), maxf(-gp.y, gp.y - float(n))), maxf(-gp.z, gp.z - float(n)))
		var sink := clampf(out, 0.0, 1.0) * vs * 1.5
		verts.append(p - origin + into * sink)
		field.probe(p)
		evals += 1
		if field.info_edge < 0:
			colours.append(Color(0, 0, 0, 0))
			uvs.append(Vector2.ZERO)
			uv2s.append(Vector2(0.0, 100.0))
			continue
		var e: TunnelEdge = field.edges[field.info_edge]
		var w := e.biome_weights(field.info_s)
		var mix := field.info_mix
		if field.info_edge2 >= 0 and mix > 0.01:
			var e2: TunnelEdge = field.edges[field.info_edge2]
			var w2 := e2.biome_weights(field.info_s2)
			for b in w.size():
				w[b] = lerpf(w[b], w2[b], mix)
		# Fields are laid out along one tunnel; fade them where two tunnels mix.
		var farm := w[TunnelSettings.FARMLAND] * (1.0 - smoothstep(0.05, 0.35, mix))
		colours.append(Color(w[TunnelSettings.RESIDENTIAL], w[TunnelSettings.INDUSTRIAL], w[TunnelSettings.PARK], farm))
		uvs.append(Vector2(field.info_s + e.uv_offset, field.info_u))
		uv2s.append(Vector2(w[TunnelSettings.POOLS], field.info_hf))
	var indices := PackedInt32Array()
	indices.resize(keep.size())
	for i in keep.size():
		indices[i] = remap[keep[i]]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = indices
	return {"arrays": arrays, "evals": evals, "triangles": indices.size() / 3, "vertices": verts.size()}


## The field's gradient inside a cell, from central differences at its eight corners,
## blended by where the vertex sits. Zero if any sample it needs was only estimated.
static func _grid_gradient(values: PackedFloat32Array, done: PackedByteArray, base: int, f: Vector3, m: int) -> Vector3:
	var mm := m * m
	var bz := base / mm
	var by := (base - bz * mm) / m
	var bx := base - bz * mm - by * m
	var g := Vector3.ZERO
	for c in 8:
		var x := bx + (c & 1)
		var y := by + ((c >> 1) & 1)
		var z := bz + ((c >> 2) & 1)
		var x0 := maxi(x - 1, 0)
		var x1 := mini(x + 1, m - 1)
		var y0 := maxi(y - 1, 0)
		var y1 := mini(y + 1, m - 1)
		var z0 := maxi(z - 1, 0)
		var z1 := mini(z + 1, m - 1)
		var row := y * m + z * mm
		var ia := x0 + row
		var ib := x1 + row
		var ic := x + y0 * m + z * mm
		var id := x + y1 * m + z * mm
		var ie := x + y * m + z0 * mm
		var ig := x + y * m + z1 * mm
		if done[ia] != 1 or done[ib] != 1 or done[ic] != 1 or done[id] != 1 or done[ie] != 1 or done[ig] != 1:
			return Vector3.ZERO
		var gc := Vector3((values[ib] - values[ia]) / float(x1 - x0), (values[id] - values[ic]) / float(y1 - y0), (values[ig] - values[ie]) / float(z1 - z0))
		var w := (f.x if c & 1 else 1.0 - f.x) * (f.y if c & 2 else 1.0 - f.y) * (f.z if c & 4 else 1.0 - f.z)
		g += gc * w
	return g
