class_name TunnelFarmPlaceholders
extends RefCounted
## Copied from SolarPunkGlider (https://github.com/JyveAFK/SolarPunkGlider,
## game/farm/farm_placeholders.gd), renamed so both can live in one project.
## Original notes:
## Simple built-in farm buildings, made from boxes and cones with vertex colours, in metres,
## origin at the middle of the footprint on the ground, front facing +Z. Swap any of them for
## your own through FarmProps (game/farm/farm_props.gd). The building blocks come from
## Downhill Surf's Placeholders.

const WALLS := [Color(0.97, 0.95, 0.88), Color(0.98, 0.9, 0.78), Color(0.93, 0.93, 0.96), Color(0.99, 0.85, 0.72), Color(0.86, 0.9, 0.8)]
const ROOFS := [Color(0.72, 0.3, 0.22), Color(0.3, 0.42, 0.5), Color(0.8, 0.5, 0.26), Color(0.32, 0.5, 0.42), Color(0.5, 0.33, 0.3)]
const BARN_WALLS := [Color(0.66, 0.24, 0.18), Color(0.42, 0.3, 0.22), Color(0.3, 0.45, 0.33), Color(0.8, 0.75, 0.62)]
const SOLAR := Color(0.12, 0.2, 0.38)
const WOOD := Color(0.45, 0.3, 0.22)
const GLASS := Color(0.32, 0.45, 0.6, 0.5)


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
		_quad(st, xf, [c - du - dv, c + du - dv, c + du + dv, c - du + dv], n, color)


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


## Cone or cylinder along +y from `base`.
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


static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _finish(st: SurfaceTool) -> ArrayMesh:
	st.index()
	return st.commit()


## Walls with a gable roof (ridge along x). Size = walls; roof_h = ridge height above the
## walls. `solar` covers that share of the front (+Z) roof slope with solar panels.
static func house(st: SurfaceTool, xf: Transform3D, size: Vector3, roof_h: float, wall: Color, roof: Color, details: bool, solar := 0.0) -> void:
	var w := size.x
	var h := size.y
	var d := size.z
	box(st, xf * Transform3D(Basis(), Vector3(0, h * 0.5 - 0.75, 0)), Vector3(w, h + 1.5, d), wall)
	var o := 0.45 # roof overhang
	var y0 := h
	var y1 := h + roof_h
	var hx := w * 0.5 + o
	var hz := d * 0.5 + o
	var nl := Vector3(0, hz, -roof_h).normalized()
	var nr := Vector3(0, hz, roof_h).normalized()
	_quad(st, xf, [Vector3(-hx, y0 - 0.15, -hz), Vector3(hx, y0 - 0.15, -hz), Vector3(hx, y1, 0), Vector3(-hx, y1, 0)], nl, roof)
	_quad(st, xf, [Vector3(hx, y0 - 0.15, hz), Vector3(-hx, y0 - 0.15, hz), Vector3(-hx, y1, 0), Vector3(hx, y1, 0)], nr, roof.darkened(0.08))
	_quad(st, xf, [Vector3(-hx, y0 - 0.15, -hz), Vector3(-hx, y1 - 0.2, 0), Vector3(hx, y1 - 0.2, 0), Vector3(hx, y0 - 0.15, -hz)], -nl, roof.darkened(0.4))
	_quad(st, xf, [Vector3(hx, y0 - 0.15, hz), Vector3(hx, y1 - 0.2, 0), Vector3(-hx, y1 - 0.2, 0), Vector3(-hx, y0 - 0.15, hz)], -nr, roof.darkened(0.4))
	var gx := w * 0.5
	var gz := d * 0.5
	tri(st, xf, Vector3(gx, y0, -gz), Vector3(gx, y1 - 0.1, 0), Vector3(gx, y0, gz), wall)
	tri(st, xf, Vector3(-gx, y0, gz), Vector3(-gx, y1 - 0.1, 0), Vector3(-gx, y0, -gz), wall)
	if solar > 0.0:
		# Panels lying on the front slope, a hand's width above it.
		var a := atan2(roof_h, hz)
		var slope_len := sqrt(hz * hz + roof_h * roof_h)
		var mid := Vector3(0, (y0 - 0.15 + y1) * 0.5, hz * 0.5) + nr * 0.12
		box(st, xf * Transform3D(Basis(Vector3.RIGHT, a), mid), Vector3(w * solar, 0.08, slope_len * 0.72), SOLAR)
	if not details:
		return
	box(st, xf * Transform3D(Basis(), Vector3(-w * 0.15, 1.0, d * 0.5 + 0.03)), Vector3(1.0, 2.0, 0.08), WOOD)
	for wx in [w * 0.22, -w * 0.38]:
		box(st, xf * Transform3D(Basis(), Vector3(wx, 1.6, d * 0.5 + 0.03)), Vector3(0.9, 0.9, 0.08), GLASS)
		box(st, xf * Transform3D(Basis(), Vector3(wx, 1.6, -d * 0.5 - 0.03)), Vector3(0.9, 0.9, 0.08), GLASS)
		if h > 4.5:
			box(st, xf * Transform3D(Basis(), Vector3(wx, 4.3, d * 0.5 + 0.03)), Vector3(0.9, 0.9, 0.08), GLASS)
	box(st, xf * Transform3D(Basis(), Vector3(gx + 0.03, 1.6, 0)), Vector3(0.08, 0.9, 0.9), GLASS)
	box(st, xf * Transform3D(Basis(), Vector3(-w * 0.3, y1 - 0.2, -d * 0.18)), Vector3(0.6, 1.6, 0.6), wall.darkened(0.25))
	last_chimney = xf * Vector3(-w * 0.3, y1 + 0.6, -d * 0.18)


## The top of the chimney the last house() with details built, for the mesh's "chimney" meta.
static var last_chimney := Vector3.ZERO


# --- Buildings ---------------------------------------------------------------------------

## A two-storey farmhouse about 10 x 7 m, some with solar panels on the front roof.
static func farmhouse(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var wall: Color = WALLS[rng.randi() % WALLS.size()]
	var roof: Color = ROOFS[rng.randi() % ROOFS.size()]
	var solar := 0.7 if rng.randf() < 0.6 else 0.0
	house(st, Transform3D.IDENTITY, Vector3(rng.randf_range(9.0, 11.0), 5.6, rng.randf_range(6.5, 7.5)), rng.randf_range(2.6, 3.4), wall, roof, true, solar)
	# A porch.
	box(st, Transform3D(Basis(), Vector3(-1.5, 2.6, 4.2)), Vector3(2.6, 0.2, 1.6), roof.darkened(0.1))
	var mesh := _finish(st)
	mesh.set_meta("chimney", last_chimney)
	return mesh


## A big barn about 20 x 11 m, its long front (big doors) facing +Z, its roof half solar.
static func barn(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var wall: Color = BARN_WALLS[rng.randi() % BARN_WALLS.size()]
	var roof := Color(0.38, 0.38, 0.4) if rng.randf() < 0.5 else Color(0.55, 0.32, 0.25)
	var w := rng.randf_range(17.0, 23.0)
	var d := rng.randf_range(10.0, 12.0)
	house(st, Transform3D.IDENTITY, Vector3(w, 5.5, d), rng.randf_range(3.5, 4.5), wall, roof, false, 0.85 if rng.randf() < 0.75 else 0.0)
	box(st, Transform3D(Basis(), Vector3(0, 2.2, d * 0.5 + 0.04)), Vector3(4.5, 4.4, 0.1), wall.darkened(0.35))
	box(st, Transform3D(Basis(), Vector3(0, 2.2, d * 0.5 + 0.1)), Vector3(4.7, 0.25, 0.06), Color(0.95, 0.93, 0.88))
	return _finish(st)


## A shed about 8 x 5 m with a sloping roof, open side facing +Z.
static func shed(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var w := rng.randf_range(6.5, 9.0)
	var d := rng.randf_range(4.5, 5.5)
	var wall: Color = BARN_WALLS[rng.randi() % BARN_WALLS.size()].lightened(0.1)
	var roof := Color(0.45, 0.45, 0.47)
	box(st, Transform3D(Basis(), Vector3(0, 1.0, 0)), Vector3(w, 4.0, d), wall)
	# Mono-pitch roof, high at the front.
	var a := atan2(1.2, d)
	box(st, Transform3D(Basis(Vector3.RIGHT, -a), Vector3(0, 3.6, 0)), Vector3(w + 0.6, 0.2, d + 0.8), roof)
	box(st, Transform3D(Basis(), Vector3(0, 1.4, d * 0.5 + 0.04)), Vector3(w * 0.6, 2.8, 0.08), wall.darkened(0.45))
	return _finish(st)


## A round silo about 5 m across and 11 m tall.
static func silo(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var c := Color(0.82, 0.84, 0.86) if rng.randf() < 0.6 else Color(0.6, 0.72, 0.66)
	var r := rng.randf_range(2.2, 2.8)
	var h := rng.randf_range(9.0, 12.0)
	cone(st, Vector3(0, -1.0, 0), r, r, h + 1.0, 14, c.darkened(0.1), c)
	cone(st, Vector3(0, h, 0), r + 0.1, 0.3, 1.6, 14, c.darkened(0.15), c.lightened(0.1))
	return _finish(st)


## A cottage for a hamlet, about 8 x 6 m.
static func cottage(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var wall: Color = WALLS[rng.randi() % WALLS.size()]
	var roof: Color = ROOFS[rng.randi() % ROOFS.size()]
	var solar := 0.6 if rng.randf() < 0.5 else 0.0
	house(st, Transform3D.IDENTITY, Vector3(rng.randf_range(6.0, 9.0), rng.randf_range(3.0, 5.6), rng.randf_range(5.0, 6.5)), rng.randf_range(2.0, 3.0), wall, roof, true, solar)
	var mesh := _finish(st)
	mesh.set_meta("chimney", last_chimney)
	return mesh


## A small chapel: a nave about 8 x 15 m with a tower and spire at the front (+Z).
static func chapel() -> ArrayMesh:
	var st := _begin()
	var stone := Color(0.86, 0.83, 0.76)
	var roof := Color(0.36, 0.4, 0.44)
	# The nave runs along z: turn a house a quarter.
	house(st, Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0, 0, -2.0)), Vector3(15.0, 6.0, 8.0), 4.0, stone, roof, false)
	box(st, Transform3D(Basis(), Vector3(0, 6.5, 7.0)), Vector3(4.2, 15.0, 4.2), stone)
	for k in 4:
		var b := Basis(Vector3.UP, k * PI * 0.5)
		box(st, Transform3D(b, Vector3(0, 11.5, 7.0) + b * Vector3(0, 0, 2.12)), Vector3(0.9, 1.8, 0.08), Color(0.2, 0.22, 0.25))
	var top := Vector3(0, 21.5, 7.0)
	var h := 2.3
	var c := [Vector3(-h, 14.0, 7.0 - h), Vector3(h, 14.0, 7.0 - h), Vector3(h, 14.0, 7.0 + h), Vector3(-h, 14.0, 7.0 + h)]
	for k in 4:
		tri(st, Transform3D.IDENTITY, c[k], c[(k + 1) % 4], top, roof.darkened(0.08 * float(k % 2)))
	box(st, Transform3D(Basis(), Vector3(0, 1.4, 9.14)), Vector3(1.6, 2.8, 0.1), WOOD)
	for z in [-6.0, -1.0, 4.0]:
		for x in [-4.03, 4.03]:
			box(st, Transform3D(Basis(), Vector3(x, 3.0, z - 2.0)), Vector3(0.08, 2.4, 1.0), GLASS)
	return _finish(st)
