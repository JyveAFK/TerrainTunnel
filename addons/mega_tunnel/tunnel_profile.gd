class_name TunnelProfile
extends RefCounted
## A terraced tunnel's cross-section at one distance along it. Across the floor, from the
## middle out on each side: the river channel, the bank, then terraces stepping up to the
## wall, each a flat shelf ending in a riser (a sheer step, or now and then a wide ramp for a
## road up to the next level). The top terrace meets the wall at its foot, and the ceiling
## arches from foot to foot.
##
## Coordinates are in the section's plane: x across (+ = the tunnel's right), y up, both
## from the centreline point. Everything comes from the edge, the settings and the distance,
## so worker threads can make these freely.

var edge: TunnelEdge
var settings: TunnelSettings
var at: float = 0.0
var centre := Vector3.ZERO
var right := Vector3.RIGHT
## Radius (half the height), half the width (radius x stretch: the section is an oval),
## bank level below the centreline, river half-width, channel depth.
var r: float = 0.0
var hw: float = 0.0
var fd: float = 0.0
var ch: float = 0.0
var depth: float = 0.0
## 1 well inside a terraced stretch, 0 at an end that meets an entrance mouth (flat floor
## and a round section there, to meet the rock collar).
var taper: float = 1.0
var weights := PackedFloat32Array()
## Share of the ground that is town, industry or farmland (roads go there).
var roads_wanted: float = 0.0

## Per side (0 = left, 1 = right), all as distances out from the middle (positive):
## shelf k is flat from shelf_x0[k] to riser_x0[k], its riser climbs to shelf k + 1 at
## shelf_x0[k + 1]. The last shelf runs to the foot of the wall.
var shelf_x0: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
var riser_x0: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
var shelf_y: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
## Road along the front of each shelf (1) or not (0); ramp share of each riser (0..1).
var shelf_road: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
var riser_ramp: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
## Where the floor meets the wall on each side: x out from the middle, y.
var foot: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO]
## The ceiling's angles at the right foot and the left foot (radians, from +x round over +y).
var roof_from: float = 0.0
var roof_to: float = PI


static func make(p_edge: TunnelEdge, p_settings: TunnelSettings, p_at: float) -> TunnelProfile:
	var pr := TunnelProfile.new()
	pr._setup(p_edge, p_settings, p_at)
	return pr


func _setup(p_edge: TunnelEdge, p_settings: TunnelSettings, p_at: float) -> void:
	edge = p_edge
	settings = p_settings
	at = clampf(p_at, 0.0, edge.length)
	centre = edge.point_at(at)
	right = edge.smooth_right_at(at)
	r = edge.value_at(edge.radius, at)
	fd = edge.value_at(edge.floor_drop, at)
	ch = edge.value_at(edge.channel, at)
	depth = settings.channel_depth
	taper = edge.taper_at(at, settings.terrace_taper * settings.size_scale())
	hw = r * lerpf(1.0, settings.width_stretch, taper)
	weights = edge.biome_weights(at)
	roads_wanted = weights[TunnelSettings.RESIDENTIAL] + weights[TunnelSettings.INDUSTRIAL] + weights[TunnelSettings.FARMLAND] * 0.7
	for side in 2:
		_layout_side(side)
	roof_from = atan2(foot[1].y, foot[1].x)
	roof_to = PI - atan2(foot[0].y, foot[0].x)


func _layout_side(side: int) -> void:
	var n := maxi(edge.terraces.x if side == 0 else edge.terraces.y, 1)
	var id := edge.id
	var salt := 200 + side * 40
	var vary := settings.terrace_variation
	var rise := settings.terrace_rise * r * taper if n > 1 else 0.0
	var yf := -fd + rise
	var xf := hw / r * sqrt(maxf(r * r - yf * yf, 1.0))
	var start := ch + 2.0
	xf = maxf(xf, start + float(n) * 8.0)
	# Shelf widths and step heights wander slowly along the tunnel.
	var widths := PackedFloat32Array()
	var wsum := 0.0
	for k in n:
		var w := maxf(1.0 + vary * settings.vnoise(at / 380.0 + float(k) * 7.3, salt + k, id), 0.3)
		if k == 0:
			w *= 1.3
		widths.append(w)
		wsum += w
	var steps := PackedFloat32Array()
	var ssum := 0.0
	for k in n - 1:
		var h := maxf(1.0 + vary * settings.vnoise(at / 420.0 + float(k) * 5.1, salt + 20 + k, id), 0.3)
		steps.append(h)
		ssum += h
	var x0 := PackedFloat32Array()
	var rx := PackedFloat32Array()
	var ys := PackedFloat32Array()
	var road := PackedFloat32Array()
	var ramp := PackedFloat32Array()
	var x := start
	var y := -fd
	var threshold := 1.0 - settings.ramp_share * 2.0
	for k in n:
		var width := (xf - start) * widths[k] / wsum
		x0.append(x)
		ys.append(y)
		var rw := 0.0
		var rf := 0.0
		if k < n - 1:
			rf = smoothstep(threshold, threshold + 0.15, settings.vnoise(at / 130.0 + float(k) * 3.1, salt + 30 + k, id))
			rw = minf(lerpf(settings.riser_width, settings.ramp_width, rf), width * 0.7)
		rx.append(x + width - rw)
		ramp.append(rf)
		var flat := width - rw
		var wants := 1.0 if roads_wanted > 0.35 and flat > settings.road_width * 1.8 else 0.0
		if k > 0 and settings.h01(id & 0xFFFF, k + side * 16, 260) > 0.65:
			wants = 0.0
		road.append(wants)
		x += width
		if k < n - 1:
			y += rise * steps[k] / ssum
	shelf_x0[side] = x0
	riser_x0[side] = rx
	shelf_y[side] = ys
	shelf_road[side] = road
	riser_ramp[side] = ramp
	foot[side] = Vector2(xf, yf)


# ------------------------------------------------------------------ queries

## Height of the floor at x (across), or NAN past the foot of the wall.
func floor_y(x: float) -> float:
	var side := 1 if x >= 0.0 else 0
	var ax := absf(x)
	if ax <= ch:
		return -fd - depth * (1.0 - smoothstep(ch * 0.45, ch, ax))
	if ax < ch + 2.0:
		return -fd
	if ax > foot[side].x:
		return NAN
	var x0 := shelf_x0[side]
	var rx := riser_x0[side]
	var ys := shelf_y[side]
	var n := x0.size()
	for k in n:
		var end := x0[k + 1] if k + 1 < n else foot[side].x + 0.001
		if ax < end:
			if ax <= rx[k] or k + 1 >= n:
				return ys[k]
			return lerpf(ys[k], ys[k + 1], (ax - rx[k]) / maxf(end - rx[k], 0.001))
	return ys[n - 1]


## Which shelf x is on, as Vector3(side, shelf, metres from the shelf's front edge), or
## side -1 when x is in the river, on a riser or past the wall.
func shelf_at(x: float) -> Vector3:
	var side := 1 if x >= 0.0 else 0
	var ax := absf(x)
	if ax < ch + 2.0 or ax > foot[side].x:
		return Vector3(-1, -1, 0)
	var x0 := shelf_x0[side]
	var rx := riser_x0[side]
	for k in x0.size():
		if ax >= x0[k] and (ax <= rx[k] or k == x0.size() - 1):
			return Vector3(side, k, ax - x0[k])
	return Vector3(-1, -1, 0)


## True if a footprint of half-width `half` (across) centred at x sits on one shelf, clear of
## its road.
func fits(x: float, half: float, keep_off_road := true) -> bool:
	var a := shelf_at(x - half)
	var b := shelf_at(x + half)
	if a.x < 0.0 or a.x != b.x or a.y != b.y:
		return false
	var side := int(a.x)
	var k := int(a.y)
	if keep_off_road and shelf_road[side][k] > 0.5:
		var lo := minf(a.z, b.z)
		if lo < settings.road_width + 3.0:
			return false
	return true


## The ceiling's distance from the centreline at angle `phi` (from +x round over the top):
## the oval, plus the lumps (faded out towards the feet so the ceiling meets the terraces).
func roof_radius(phi: float) -> float:
	var c := cos(phi)
	var sn := sin(phi)
	var oval := hw * r / sqrt(r * r * c * c + hw * hw * sn * sn)
	var dirv := right * c + Vector3.UP * sn
	var w := smoothstep(0.0, 0.3, minf(phi - roof_from, roof_to - phi))
	return oval + settings.wall_amount() * settings.wall_noise(centre + dirv * oval) * w


## A point of the ceiling, in the section plane.
func roof_point(phi: float) -> Vector2:
	var rr := roof_radius(phi)
	return Vector2(cos(phi), sin(phi)) * rr


## Plane coordinates to a world (network-local) position.
func to_world(p: Vector2) -> Vector3:
	return centre + right * p.x + Vector3.UP * p.y


## World position to plane coordinates (x across, y up) and the offset along the tunnel.
func to_plane(p: Vector3) -> Vector3:
	var d := p - centre
	var fwd := Vector3.UP.cross(right)
	return Vector3(d.dot(right), d.y, d.dot(fwd))


## Height of the ceiling above the centreline straight over x, or NAN past the feet.
func roof_y(x: float) -> float:
	var side := 1 if x >= 0.0 else 0
	if absf(x) > foot[side].x:
		return NAN
	# Solve r(phi) cos(phi) = x on the upper arc (a few Newton steps from the plain circle).
	var phi := acos(clampf(x / hw, -1.0, 1.0))
	phi = clampf(phi, roof_from, roof_to)
	for i in 4:
		var rr := roof_radius(phi)
		var f := rr * cos(phi) - x
		var dphi := 0.01
		var f2 := roof_radius(phi + dphi) * cos(phi + dphi) - x
		var slope := (f2 - f) / dphi
		if absf(slope) < 0.0001:
			break
		phi = clampf(phi - f / slope, roof_from, roof_to)
	return roof_radius(phi) * sin(phi)


## Signed distance-like value at a plane point: negative in the air between floor and
## ceiling, positive in the rock (exact enough to keep a camera out).
func distance(p: Vector2) -> float:
	var fy := floor_y(p.x)
	var phi := atan2(p.y, p.x)
	if phi < roof_from:
		phi += TAU
	var to_roof := -INF
	if phi <= roof_to:
		to_roof = p.length() - roof_radius(phi)
	if is_nan(fy):
		return maxf(to_roof, 0.0) if to_roof != -INF else absf(p.x) - maxf(foot[0].x, foot[1].x)
	return maxf(fy - p.y, to_roof)
