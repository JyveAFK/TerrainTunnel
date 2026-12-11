class_name TunnelIndustryPlaceholders
extends RefCounted
## Built-in industrial buildings and cave props, in the same style as the town and farm
## placeholders (boxes, cones and blobs with vertex colours, built with their helpers).
## Metres, origin at the middle of the footprint on the ground, front facing +Z.

const CLADDING := [Color(0.62, 0.64, 0.66), Color(0.55, 0.6, 0.62), Color(0.7, 0.66, 0.58), Color(0.5, 0.52, 0.5)]
const ACCENT := [Color(0.85, 0.55, 0.15), Color(0.2, 0.45, 0.65), Color(0.7, 0.2, 0.15), Color(0.3, 0.55, 0.35)]
const GLASS := Color(0.35, 0.5, 0.65, 0.5)


static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


static func _finish(st: SurfaceTool) -> ArrayMesh:
	st.index()
	return st.commit()


## A big shed with a saw-tooth roof, about 40 x 25 m.
static func warehouse(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var w := rng.randf_range(30.0, 46.0)
	var d := rng.randf_range(20.0, 28.0)
	var h := rng.randf_range(8.0, 12.0)
	var wall: Color = CLADDING[rng.randi() % CLADDING.size()]
	var accent: Color = ACCENT[rng.randi() % ACCENT.size()]
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, h * 0.5 - 0.5, 0)), Vector3(w, h + 1.0, d), wall)
	# Saw-tooth roof: a row of sloping panels with glazed upright faces.
	var teeth := int(w / 7.0)
	var tw := w / float(teeth)
	for k in teeth:
		var x0 := -w * 0.5 + float(k) * tw
		var a := Vector3(x0, h, -d * 0.5)
		var b := Vector3(x0 + tw, h, -d * 0.5)
		var c := Vector3(x0 + tw, h + 3.0, -d * 0.5)
		var a2 := Vector3(x0, h, d * 0.5)
		var b2 := Vector3(x0 + tw, h, d * 0.5)
		var c2 := Vector3(x0 + tw, h + 3.0, d * 0.5)
		TunnelTownPlaceholders._quad(st, Transform3D.IDENTITY, [a, a2, c2, c], Vector3(-3.0, tw, 0).normalized(), wall.darkened(0.2))
		TunnelTownPlaceholders._quad(st, Transform3D.IDENTITY, [b, c, c2, b2], Vector3(1, 0, 0), GLASS)
		TunnelTownPlaceholders.tri(st, Transform3D.IDENTITY, a, c, b, wall)
		TunnelTownPlaceholders.tri(st, Transform3D.IDENTITY, a2, b2, c2, wall)
	# Loading doors and a coloured band.
	for k in 3:
		var x := -w * 0.3 + float(k) * w * 0.3
		TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(x, 2.5, d * 0.5 + 0.05)), Vector3(5.0, 5.0, 0.1), wall.darkened(0.45))
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, h - 1.0, d * 0.5 + 0.06)), Vector3(w, 1.0, 0.08), accent)
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(-w * 0.42, h * 0.6, d * 0.5 + 0.06)), Vector3(4.0, 1.4, 0.08), GLASS)
	return _finish(st)


## Two to four storage tanks on a slab, with a walkway.
static func tanks(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var c := Color(0.85, 0.86, 0.84) if rng.randf() < 0.6 else Color(0.75, 0.62, 0.4)
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, -0.4, 0)), Vector3(34.0, 1.4, 22.0), Color(0.5, 0.5, 0.48))
	var count := 2 + rng.randi() % 3
	for k in count:
		var r := rng.randf_range(4.0, 6.5)
		var h := rng.randf_range(8.0, 16.0)
		var x := -11.0 + float(k) * 22.0 / maxf(float(count - 1), 1.0)
		var z := rng.randf_range(-3.0, 3.0)
		TunnelTownPlaceholders.cone(st, Vector3(x, 0.0, z), r, r, h, 16, c.darkened(0.15), c)
		TunnelTownPlaceholders.cone(st, Vector3(x, h, z), r, r * 0.6, 1.2, 16, c, c.lightened(0.1))
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, 9.0, 8.0)), Vector3(30.0, 0.4, 1.4), Color(0.85, 0.6, 0.15))
	return _finish(st)


## A tall brick chimney stack with a small boiler house.
static func stack(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var brick := Color(0.55, 0.28, 0.2) if rng.randf() < 0.7 else Color(0.6, 0.6, 0.6)
	var h := rng.randf_range(35.0, 60.0)
	TunnelTownPlaceholders.cone(st, Vector3(0, -1.0, 0), 3.2, 1.9, h + 1.0, 12, brick.darkened(0.2), brick)
	for k in 3:
		TunnelTownPlaceholders.cone(st, Vector3(0, h * (0.55 + 0.17 * float(k)), 0), 2.6 - 0.25 * float(k), 2.5 - 0.25 * float(k), 0.8, 12, Color(0.9, 0.9, 0.88), Color(0.9, 0.9, 0.88))
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(7.0, 3.5, 0)), Vector3(9.0, 8.0, 10.0), brick.lightened(0.1))
	return _finish(st)


## A stalagmite spire, 1 unit tall (scaled when placed).
static func spire(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var light := Color(0.62, 0.48, 0.38)
	var dark := Color(0.36, 0.26, 0.22)
	var y := -0.05
	var r := 0.22
	var steps := 5
	for k in steps:
		var h := 1.05 / float(steps)
		var r1 := r * rng.randf_range(0.62, 0.8)
		if k == steps - 1:
			r1 = 0.0
		TunnelTownPlaceholders.cone(st, Vector3(rng.randf_range(-0.02, 0.02), y, rng.randf_range(-0.02, 0.02)), r, r1, h, 7, dark.lerp(light, float(k) / float(steps)), dark.lerp(light, float(k + 1) / float(steps)))
		y += h
		r = r1 * 1.05
	return _finish(st)


## A clump of reeds, about 1 unit tall.
static func reeds(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var base := Color(0.25, 0.35, 0.15)
	var tip := Color(0.62, 0.62, 0.32)
	for i in 14:
		var a := rng.randf() * TAU
		var d := Vector3(cos(a), 0.0, sin(a))
		var p := d * rng.randf_range(0.0, 0.4)
		var side := Vector3(-d.z, 0.0, d.x) * 0.025
		var top := p + d * rng.randf_range(0.05, 0.25) + Vector3(0, rng.randf_range(0.6, 1.1), 0)
		for v in [[p - side, base], [top, tip], [p + side, base], [p + side, base], [top, tip], [p - side, base]]:
			st.set_color(v[1])
			st.set_normal(Vector3(d.x, 0.4, d.z).normalized())
			st.add_vertex(v[0])
	return _finish(st)


## A park bench and lamp, for parks and squares.
static func park_lamp() -> ArrayMesh:
	var st := _begin()
	var iron := Color(0.15, 0.17, 0.18)
	TunnelTownPlaceholders.cone(st, Vector3.ZERO, 0.12, 0.08, 4.2, 6, iron, iron)
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, 4.4, 0)), Vector3(0.5, 0.6, 0.5), Color(1.0, 0.85, 0.55, 0.5))
	TunnelTownPlaceholders.bench(st, Transform3D(Basis(), Vector3(1.4, 0, 0)))
	return _finish(st)


## A road bridge: deck and parapets, road level at the origin, 12 m wide (x), 1 unit long
## along +Z centred on the origin (stretched to the span when placed), with a pier block
## under the middle.
static func bridge(p_seed: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var st := _begin()
	var stone: Color = [Color(0.62, 0.58, 0.52), Color(0.55, 0.56, 0.57)][p_seed % 2]
	var deck := Color(0.26, 0.26, 0.27)
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, -0.8, 0)), Vector3(12.0, 1.6, 1.0), stone)
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, 0.02, 0)), Vector3(10.4, 0.06, 1.0), deck)
	for side in [-1.0, 1.0]:
		TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(side * 5.6, 0.55, 0)), Vector3(0.8, 1.1, 1.0), stone)
	TunnelTownPlaceholders.box(st, Transform3D(Basis(), Vector3(0, -6.0, 0)), Vector3(7.0, 9.0, 0.08), stone)
	return _finish(st)
