class_name TunnelTownPlaceholders
extends RefCounted
## Copied from Downhill Surf (https://github.com/JyveAFK/downhillsurf, game/placeholders.gd),
## renamed so both can live in one project. The town's houses, cottages and blocks, trees,
## bushes and rocks, made from boxes, cones and spheres with vertex colours.
## Original notes:
## Simple built-in models, made from boxes, cones and spheres with vertex colours.
## Any of them can be replaced with your own meshes through a PropSet (see prop_set.gd).
## Trees, bushes, grass and rocks are about 1 unit tall/wide (scaled when placed);
## buildings are in metres.


# --- Building blocks ---------------------------------------------------------------------

static func box(st: SurfaceTool, xf: Transform3D, size: Vector3, color: Color) -> void:
	var h := size * 0.5
	var faces := [
		[Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)],
		[Vector3(-1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)],
		[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)],
		[Vector3(0, -1, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)],
		[Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(0, 1, 0)],
		[Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 1, 0)],
	]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var c := n * h
		var du := u * h
		var dv := v * h
		var quad := [c - du - dv, c + du - dv, c + du + dv, c - du + dv]
		_quad(st, xf, quad, n, color)


static func _quad(st: SurfaceTool, xf: Transform3D, q: Array, n: Vector3, color: Color) -> void:
	var wn := (xf.basis * n).normalized()
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_color(color)
		st.set_normal(wn)
		st.add_vertex(xf * (q[i] as Vector3))


static func tri(st: SurfaceTool, xf: Transform3D, a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	var n := (b - a).cross(c - a).normalized()
	var wn := (xf.basis * n).normalized()
	for p in [a, c, b]:
		st.set_color(color)
		st.set_normal(wn)
		st.add_vertex(xf * (p as Vector3))


## Cone or cylinder along +y from `base`, smooth sides.
static func cone(st: SurfaceTool, base: Vector3, r0: float, r1: float, height: float, sides: int, c0: Color, c1: Color) -> void:
	var slope := (r0 - r1) / height
	for i in sides:
		var a0 := TAU * float(i) / float(sides)
		var a1 := TAU * float(i + 1) / float(sides)
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		var n0 := (d0 + Vector3(0, slope, 0)).normalized()
		var n1 := (d1 + Vector3(0, slope, 0)).normalized()
		var p00 := base + d0 * r0
		var p10 := base + d1 * r0
		var p01 := base + d0 * r1 + Vector3(0, height, 0)
		var p11 := base + d1 * r1 + Vector3(0, height, 0)
		for v in [[p00, n0, c0], [p10, n1, c0], [p01, n0, c1], [p10, n1, c0], [p11, n1, c1], [p01, n0, c1]]:
			st.set_color(v[2])
			st.set_normal(v[1])
			st.add_vertex(v[0])
		# Base cap so cones look solid from below.
		for v in [base, p10, p00]:
			st.set_color(c0)
			st.set_normal(Vector3.DOWN)
			st.add_vertex(v)


## Low-poly sphere (squashed by `scale`), optionally lumpy, coloured darker underneath.
static func blob(st: SurfaceTool, centre: Vector3, scale: Vector3, rings: int, segments: int, top: Color, bottom: Color, lump: float = 0.0, rng: RandomNumberGenerator = null) -> void:
	var pts := []
	for r in rings + 1:
		var row := []
		var phi := PI * float(r) / float(rings)
		for s in segments + 1:
			var th := TAU * float(s % segments) / float(segments)
			var d := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
			var k := 1.0
			if lump > 0.0 and rng != null and r > 0 and r < rings:
				k += sin(th * 3.0 + float(r) * 1.7 + rng.randf() * 0.5) * lump
			row.append(d * k)
		pts.append(row)
	for r in rings:
		for s in segments:
			var quad: Array = [pts[r][s], pts[r][s + 1], pts[r + 1][s + 1], pts[r + 1][s]]
			for i in [0, 2, 1, 0, 3, 2]:
				var d: Vector3 = quad[i]
				st.set_color(bottom.lerp(top, clampf(d.y * 0.6 + 0.55, 0.0, 1.0)))
				st.set_normal((d / scale).normalized())
				st.add_vertex(centre + d * scale)


static func _finish(st: SurfaceTool) -> ArrayMesh:
	st.index()
	return st.commit()


static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


# --- Nature ------------------------------------------------------------------------------

static func conifer() -> ArrayMesh:
	var st := _begin()
	var bark := Color(0.4, 0.27, 0.18)
	cone(st, Vector3.ZERO, 0.045, 0.03, 0.25, 6, bark, bark)
	var dark := Color(0.08, 0.3, 0.17)
	var light := Color(0.24, 0.52, 0.25)
	cone(st, Vector3(0, 0.15, 0), 0.32, 0.02, 0.45, 9, dark, light)
	cone(st, Vector3(0, 0.38, 0), 0.25, 0.02, 0.38, 9, dark, light)
	cone(st, Vector3(0, 0.6, 0), 0.17, 0.0, 0.4, 9, dark, light.lightened(0.1))
	return _finish(st)


static func broadleaf(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var bark := Color(0.42, 0.3, 0.2)
	cone(st, Vector3.ZERO, 0.05, 0.035, 0.5, 6, bark, bark)
	var top := Color(0.42, 0.68, 0.26)
	var bottom := Color(0.13, 0.36, 0.15)
	blob(st, Vector3(0, 0.62, 0), Vector3(0.36, 0.3, 0.36), 6, 9, top, bottom, 0.08, rng)
	for i in 3:
		var a := TAU * float(i) / 3.0 + rng.randf()
		blob(st, Vector3(cos(a) * 0.2, 0.55 + rng.randf() * 0.2, sin(a) * 0.2), Vector3.ONE * rng.randf_range(0.2, 0.26), 5, 8, top, bottom, 0.06, rng)
	return _finish(st)


static func bush(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var top := Color(0.4, 0.66, 0.24)
	var bottom := Color(0.14, 0.38, 0.15)
	for i in 3:
		var a := TAU * float(i) / 3.0 + rng.randf()
		blob(st, Vector3(cos(a) * 0.25, 0.25, sin(a) * 0.25), Vector3(0.38, 0.33, 0.38) * rng.randf_range(0.8, 1.1), 5, 8, top, bottom, 0.07, rng)
	return _finish(st)


static func grass_tuft() -> ArrayMesh:
	var st := _begin()
	var base := Color(0.2, 0.45, 0.14)
	var tip := Color(0.7, 0.85, 0.35)
	var n := 7
	for i in n:
		var a := TAU * float(i) / float(n) + 0.3 * float(i % 2)
		var d := Vector3(cos(a), 0.0, sin(a))
		var side := Vector3(-d.z, 0.0, d.x) * 0.06
		var lean := d * (0.25 + 0.1 * float(i % 3))
		var h := 0.7 + 0.3 * float((i * 7) % 3) / 2.0
		var p0 := -side
		var p1 := side
		var p2 := lean + Vector3(0, h, 0)
		var nrm := Vector3(0, 1, 0)
		for v in [[p0, base], [p2, tip], [p1, base]]:
			st.set_color(v[1])
			st.set_normal(nrm)
			st.add_vertex(v[0])
	return _finish(st)


static func flower_tuft() -> ArrayMesh:
	var st := _begin()
	var colors := [Color(1.0, 0.95, 0.55), Color(1.0, 1.0, 1.0), Color(0.95, 0.6, 0.75)]
	var stem := Color(0.25, 0.5, 0.18)
	for i in 5:
		var a := TAU * float(i) / 5.0
		var p := Vector3(cos(a), 0.0, sin(a)) * 0.25
		cone(st, p, 0.01, 0.01, 0.45, 3, stem, stem)
		blob(st, p + Vector3(0, 0.48, 0), Vector3(0.07, 0.04, 0.07), 3, 5, colors[i % 3], colors[i % 3])
	return _finish(st)


## How far a mesh reaches out from its origin across the ground (in plan, unscaled): used
## to keep rocks clear of the road by their true size, however they are turned.
static func reach(m: Mesh) -> float:
	var r := 0.0
	if m is ArrayMesh:
		for si in m.get_surface_count():
			for v: Vector3 in m.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]:
				r = maxf(r, Vector2(v.x, v.z).length())
	if r <= 0.0:
		var b := m.get_aabb()
		r = Vector2(maxf(absf(b.position.x), absf(b.end.x)), maxf(absf(b.position.z), absf(b.end.z))).length()
	return r


static func rock(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	# A squashed, faceted lump: random radial push on a low sphere, flat shaded.
	var rings := 5
	var segs := 8
	var pts := []
	for r in rings + 1:
		var row := []
		var phi := PI * float(r) / float(rings)
		for s in segs:
			var th := TAU * (float(s) + rng.randf_range(-0.2, 0.2)) / float(segs)
			var k := rng.randf_range(0.75, 1.15)
			var d := Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th)) * k
			d.y = d.y * 0.7 + 0.2
			if r == rings:
				d = Vector3(0, -0.4, 0)
			if r == 0:
				d = Vector3(0, 0.85, 0)
			row.append(d)
		pts.append(row)
	var light := Color(0.66, 0.63, 0.58)
	var dark := Color(0.4, 0.39, 0.38)
	for r in rings:
		for s in segs:
			var a: Vector3 = pts[r][s]
			var b: Vector3 = pts[r][(s + 1) % segs]
			var c: Vector3 = pts[r + 1][(s + 1) % segs]
			var d: Vector3 = pts[r + 1][s]
			var col := dark.lerp(light, clampf(a.y + 0.3, 0.0, 1.0) * rng.randf_range(0.8, 1.0))
			tri(st, Transform3D.IDENTITY, a, b, c, col)
			tri(st, Transform3D.IDENTITY, a, c, d, col)
	return _finish(st)


# --- Buildings ---------------------------------------------------------------------------

const WALLS := [Color(0.97, 0.95, 0.88), Color(0.98, 0.9, 0.78), Color(0.93, 0.93, 0.96), Color(0.99, 0.85, 0.72)]
const ROOFS := [Color(0.78, 0.27, 0.2), Color(0.2, 0.42, 0.62), Color(0.85, 0.5, 0.22), Color(0.3, 0.55, 0.5), Color(0.55, 0.3, 0.35)]


## A cottage about 7 x 5 m with a pitched roof, door, windows and chimney. Front faces +z.
static func cottage(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var w := rng.randf_range(5.5, 8.0)
	var d := rng.randf_range(4.5, 6.0)
	var h := rng.randf_range(2.8, 3.6)
	var wall: Color = WALLS[rng.randi() % WALLS.size()]
	var roof: Color = ROOFS[rng.randi() % ROOFS.size()]
	house(st, Transform3D.IDENTITY, Vector3(w, h, d), rng.randf_range(1.6, 2.6), wall, roof, true)
	return _finish(st)


## Walls with a gable roof. Size = walls; roof_h = ridge height above the walls.
static func house(st: SurfaceTool, xf: Transform3D, size: Vector3, roof_h: float, wall: Color, roof: Color, details: bool) -> void:
	var w := size.x
	var h := size.y
	var d := size.z
	box(st, xf * Transform3D(Basis(), Vector3(0, h * 0.5 - 0.5, 0)), Vector3(w, h + 1.0, d), wall)
	var o := 0.45 # roof overhang
	var y0 := h
	var y1 := h + roof_h
	var hx := w * 0.5 + o
	var hz := d * 0.5 + o
	# Two roof slopes (ridge along x), plus gable triangles.
	var nl := Vector3(0, hz, -roof_h).normalized()
	var nr := Vector3(0, hz, roof_h).normalized()
	_quad(st, xf, [Vector3(-hx, y0 - 0.15, -hz), Vector3(hx, y0 - 0.15, -hz), Vector3(hx, y1, 0), Vector3(-hx, y1, 0)], nl, roof)
	_quad(st, xf, [Vector3(hx, y0 - 0.15, hz), Vector3(-hx, y0 - 0.15, hz), Vector3(-hx, y1, 0), Vector3(hx, y1, 0)], nr, roof.darkened(0.08))
	# Undersides so the overhang is not see-through.
	_quad(st, xf, [Vector3(-hx, y0 - 0.15, -hz), Vector3(-hx, y1 - 0.2, 0), Vector3(hx, y1 - 0.2, 0), Vector3(hx, y0 - 0.15, -hz)], -nl, roof.darkened(0.4))
	_quad(st, xf, [Vector3(hx, y0 - 0.15, hz), Vector3(hx, y1 - 0.2, 0), Vector3(-hx, y1 - 0.2, 0), Vector3(-hx, y0 - 0.15, hz)], -nr, roof.darkened(0.4))
	var gx := w * 0.5
	var gz := d * 0.5
	tri(st, xf, Vector3(gx, y0, -gz), Vector3(gx, y1 - 0.1, 0), Vector3(gx, y0, gz), wall)
	tri(st, xf, Vector3(-gx, y0, gz), Vector3(-gx, y1 - 0.1, 0), Vector3(-gx, y0, -gz), wall)
	if not details:
		return
	var glass := Color(0.32, 0.45, 0.6, 0.5) # alpha 0.5: a window (lit at night)
	var door := Color(0.45, 0.3, 0.22)
	box(st, xf * Transform3D(Basis(), Vector3(-w * 0.15, 1.0, d * 0.5 + 0.03)), Vector3(0.95, 2.0, 0.08), door)
	for wx in [w * 0.22, -w * 0.38]:
		box(st, xf * Transform3D(Basis(), Vector3(wx, 1.6, d * 0.5 + 0.03)), Vector3(0.9, 0.9, 0.08), glass)
		box(st, xf * Transform3D(Basis(), Vector3(wx, 1.6, -d * 0.5 - 0.03)), Vector3(0.9, 0.9, 0.08), glass)
	box(st, xf * Transform3D(Basis(), Vector3(gx + 0.03, 1.6, 0)), Vector3(0.08, 0.9, 0.9), glass)
	box(st, xf * Transform3D(Basis(), Vector3(w * 0.3, y1 - 0.2, -d * 0.18)), Vector3(0.6, 1.6, 0.6), wall.darkened(0.2))


## A flat-roofed seaside block (hotel / apartments), size in metres.
static func block(st: SurfaceTool, xf: Transform3D, size: Vector3, wall: Color, trim: Color) -> void:
	box(st, xf * Transform3D(Basis(), Vector3(0, size.y * 0.5 - 1.0, 0)), size + Vector3(0, 2.0, 0), wall)
	box(st, xf * Transform3D(Basis(), Vector3(0, size.y + 0.2, 0)), Vector3(size.x + 0.5, 0.4, size.z + 0.5), trim)
	var floors := int(size.y / 3.2)
	for f in floors:
		var y := 1.8 + float(f) * 3.2
		box(st, xf * Transform3D(Basis(), Vector3(0, y, size.z * 0.5 + 0.05)), Vector3(size.x * 0.85, 1.1, 0.1), Color(0.35, 0.5, 0.65, 0.5))
		box(st, xf * Transform3D(Basis(), Vector3(0, y, -size.z * 0.5 - 0.05)), Vector3(size.x * 0.85, 1.1, 0.1), Color(0.35, 0.5, 0.65, 0.5))


static func lighthouse() -> ArrayMesh:
	var st := _begin()
	var white := Color(0.97, 0.97, 0.95)
	var red := Color(0.85, 0.22, 0.2)
	cone(st, Vector3.ZERO, 3.2, 2.2, 8.0, 12, white, white)
	cone(st, Vector3(0, 8, 0), 2.2, 1.8, 6.0, 12, red, red)
	cone(st, Vector3(0, 14, 0), 1.8, 1.6, 5.0, 12, white, white)
	cone(st, Vector3(0, 19, 0), 2.4, 2.4, 0.5, 12, red, red)
	cone(st, Vector3(0, 19.5, 0), 1.4, 1.4, 2.0, 12, Color(1.0, 0.95, 0.6, 0.5), Color(1.0, 0.95, 0.6, 0.5))
	cone(st, Vector3(0, 21.5, 0), 1.9, 0.0, 1.8, 12, red, red)
	return _finish(st)


## A village clock tower, about 27 m tall, origin at its base, front (a clock) facing +Z.
## The clock faces are marked as windows (vertex alpha 0.5), so they glow at night.
## The clock tower's four faces (local transforms; each face looks out along its own +Z,
## the middle of the dial at its origin). 0 faces +Z, 1 faces +X, 2 faces -Z, 3 faces -X.
static func clock_faces() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for k in 4:
		var b := Basis(Vector3.UP, k * PI * 0.5)
		out.append(Transform3D(b, b * Vector3(0, 21.0, 2.83)))
	return out


## A clock hand, origin at its pivot, pointing up (+Y, twelve o'clock), its face side +Z.
static func clock_hand(length: float, width: float, color: Color) -> ArrayMesh:
	var st := _begin()
	box(st, Transform3D(Basis(), Vector3(0, length * 0.5 - 0.15, 0)), Vector3(width, length + 0.3, 0.05), color)
	box(st, Transform3D(Basis(), Vector3.ZERO), Vector3(0.22, 0.22, 0.07), color.darkened(0.2))
	return _finish(st)


## The clock tower. With `hands` false its faces are left bare (the town adds hands that
## move); `ride_faces` lists the faces drawn in the stopwatch's paler blue.
static func clock_tower(hands := true, ride_faces: Array[int] = []) -> ArrayMesh:
	var st := _begin()
	var stone := Color(0.9, 0.85, 0.76)
	var trim := Color(0.78, 0.72, 0.64)
	var roof := Color(0.32, 0.48, 0.52)
	box(st, Transform3D(Basis(), Vector3(0, 0.5, 0)), Vector3(7.5, 3.0, 7.5), trim) # plinth, sunk a little
	box(st, Transform3D(Basis(), Vector3(0, 10.0, 0)), Vector3(5.2, 17.0, 5.2), stone)
	box(st, Transform3D(Basis(), Vector3(0, 2.0 + 0.1, 2.62)), Vector3(1.6, 3.0, 0.1), Color(0.42, 0.28, 0.2)) # door
	for y: float in [7.0, 11.5]: # slit windows
		box(st, Transform3D(Basis(), Vector3(0, y, 2.62)), Vector3(0.6, 1.6, 0.1), Color(0.3, 0.42, 0.55, 0.5))
	box(st, Transform3D(Basis(), Vector3(0, 18.7, 0)), Vector3(5.9, 0.4, 5.9), trim)
	box(st, Transform3D(Basis(), Vector3(0, 21.0, 0)), Vector3(5.6, 4.2, 5.6), stone)
	box(st, Transform3D(Basis(), Vector3(0, 23.2, 0)), Vector3(6.1, 0.4, 6.1), trim)
	# A clock on each side: a pale face, a rim, and the hands at ten to two.
	var faces := clock_faces()
	for k in 4:
		var face := faces[k]
		var ride := ride_faces.has(k)
		box(st, face, Vector3(3.0, 3.0, 0.08), trim.darkened(0.2))
		box(st, face * Transform3D(Basis(), Vector3(0, 0, 0.05)), Vector3(2.6, 2.6, 0.06), Color(0.86, 0.93, 1.0, 0.5) if ride else Color(0.98, 0.96, 0.88, 0.5))
		# Hour marks: bigger at 12, 3, 6 and 9.
		for m in 12:
			var big := m % 3 == 0
			var mark := Basis(Vector3.BACK, -m * TAU / 12.0)
			box(st, face * Transform3D(mark, mark * Vector3(0, 1.08, 0.09)), Vector3(0.09 if not big else 0.14, 0.22 if not big else 0.3, 0.03), Color(0.2, 0.2, 0.24))
		if hands:
			box(st, face * Transform3D(Basis(Vector3.BACK, 0.55), Vector3(-0.3, 0.42, 0.1)), Vector3(0.1, 1.0, 0.05), Color(0.12, 0.12, 0.14))
			box(st, face * Transform3D(Basis(Vector3.BACK, -0.95), Vector3(0.36, 0.22, 0.1)), Vector3(0.1, 0.8, 0.05), Color(0.12, 0.12, 0.14))
	# A pointed roof with a little finial.
	var top := Vector3(0, 28.0, 0)
	var h := 3.2
	var c := [Vector3(-h, 23.4, -h), Vector3(h, 23.4, -h), Vector3(h, 23.4, h), Vector3(-h, 23.4, h)]
	for k in 4:
		tri(st, Transform3D.IDENTITY, c[k], c[(k + 1) % 4], top, roof.darkened(0.08 * float(k % 2)))
	box(st, Transform3D(Basis(), Vector3(0, 28.6, 0)), Vector3(0.15, 1.4, 0.15), Color(0.85, 0.7, 0.3))
	return _finish(st)


## A park bench about 1.8 m long, origin on the ground, the seat facing +Z.
static func bench(st: SurfaceTool, xf: Transform3D) -> void:
	var wood := Color(0.62, 0.4, 0.24)
	var iron := Color(0.2, 0.22, 0.24)
	for side: float in [-0.75, 0.75]:
		box(st, xf * Transform3D(Basis(), Vector3(side, 0.22, 0.0)), Vector3(0.08, 0.44, 0.5), iron)
		box(st, xf * Transform3D(Basis(Vector3.RIGHT, -0.2), Vector3(side, 0.7, -0.24)), Vector3(0.08, 0.6, 0.06), iron)
	box(st, xf * Transform3D(Basis(), Vector3(0, 0.46, 0.0)), Vector3(1.8, 0.06, 0.5), wood)
	box(st, xf * Transform3D(Basis(Vector3.RIGHT, -0.2), Vector3(0, 0.78, -0.27)), Vector3(1.8, 0.3, 0.05), wood)


## A small sailing boat about 7 m long, origin at the waterline, bow towards -Z.
static func sailboat() -> ArrayMesh:
	var st := _begin()
	var white := Color(0.97, 0.97, 0.95)
	var stripe := Color(0.2, 0.42, 0.62)
	var wood := Color(0.7, 0.5, 0.32)
	box(st, Transform3D(Basis(), Vector3(0, 0.1, 0.4)), Vector3(2.4, 1.2, 5.6), white) # hull
	box(st, Transform3D(Basis(), Vector3(0, 0.45, 0.4)), Vector3(2.46, 0.18, 5.66), stripe)
	# The bow: two sloping sides meeting at a point.
	var bow := Vector3(0, 0.7, -3.6)
	var keel := Vector3(0, -0.5, -2.4)
	for side: float in [-1.0, 1.0]:
		var top := Vector3(1.2 * side, 0.7, -2.4)
		var bottom := Vector3(1.2 * side, -0.5, -2.4)
		if side > 0.0:
			tri(st, Transform3D.IDENTITY, top, bottom, bow, white)
			tri(st, Transform3D.IDENTITY, bottom, keel, bow, white)
		else:
			tri(st, Transform3D.IDENTITY, bottom, top, bow, white)
			tri(st, Transform3D.IDENTITY, keel, bottom, bow, white)
	tri(st, Transform3D.IDENTITY, Vector3(-1.2, 0.7, -2.4), Vector3(1.2, 0.7, -2.4), bow, wood) # fore deck
	box(st, Transform3D(Basis(), Vector3(0, 0.71, 0.8)), Vector3(2.2, 0.02, 4.6), wood) # deck
	box(st, Transform3D(Basis(), Vector3(0, 1.1, 1.2)), Vector3(1.6, 0.8, 2.0), white) # cabin
	box(st, Transform3D(Basis(), Vector3(0, 1.12, 0.18)), Vector3(1.2, 0.3, 0.04), Color(0.3, 0.42, 0.55, 0.5)) # window
	box(st, Transform3D(Basis(), Vector3(0, 5.0, -0.6)), Vector3(0.14, 8.6, 0.14), Color(0.85, 0.85, 0.82)) # mast
	box(st, Transform3D(Basis(), Vector3(0, 1.7, 1.2)), Vector3(0.1, 0.1, 3.6), Color(0.85, 0.85, 0.82)) # boom
	# Sails (both faces): the main behind the mast, the jib in front.
	var sails := [
		[Vector3(0, 9.0, -0.55), Vector3(0, 1.8, -0.55), Vector3(0, 1.8, 2.9)],
		[Vector3(0, 8.2, -0.7), Vector3(0, 0.9, -3.4), Vector3(0, 0.9, -0.75)],
	]
	for t: Array in sails:
		tri(st, Transform3D.IDENTITY, t[0], t[1], t[2], Color(1.0, 0.99, 0.96))
		tri(st, Transform3D.IDENTITY, t[0], t[2], t[1], Color(0.96, 0.95, 0.92))
	return _finish(st)
