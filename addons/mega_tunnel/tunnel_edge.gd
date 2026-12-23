class_name TunnelEdge
extends RefCounted
## The tunnel: a level centreline (baked from a Curve3D) with a radius, floor depth and
## river width at every point, and its biome zones.
##
## Never changed after finish(), so worker threads can read it freely.

enum Kind { MAIN, ENTRANCE }

var id: int = 0
var kind: int = Kind.MAIN
## The curve the centreline was baked from. Handy for paths.
var curve: Curve3D
var points := PackedVector3Array()
## Distance along the tunnel at each point.
var s := PackedFloat32Array()
## Tunnel radius, floor depth below the centreline, river half-width, at each point.
var radius := PackedFloat32Array()
var floor_drop := PackedFloat32Array()
var channel := PackedFloat32Array()
## Per segment (point i to i+1): unit direction, horizontal right vector and length.
var dirs := PackedVector3Array()
var rights := PackedVector3Array()
var seg_len := PackedFloat32Array()
## Right vector at each point (the average of the segments either side), for smooth sections.
var point_rights := PackedVector3Array()
## Stretches drawn as terraced sections (x = start, y = end, distance along). The rest of
## the tunnel (an entrance mouth) is drawn from the cave field (TunnelField), which stops
## where these start.
var sweeps := PackedVector2Array()
## Whether the first and last stretch meet the cave field (terraces taper flat and a rib
## covers the seam) or are closed off with a flat end wall.
var field_at_start := false
var field_at_end := false
## Terraces on the left (x) and right (y) of the river.
var terraces := Vector2i(4, 4)
var length: float = 0.0
var max_radius: float = 0.0
## True when the first point is an open mouth (an entrance), not a rounded end.
var open_start := false
var aabb := AABB()
## Biome zones: start distance, biome, urban level (0 village .. 1 city) of each zone.
var zone_start := PackedFloat32Array()
var zone_biome := PackedInt32Array()
var zone_urban := PackedFloat32Array()
var biome_blend: float = 200.0
## Offset added to the along-distance in the texture coordinates, so two tunnels don't
## draw the same field pattern.
var uv_offset: float = 0.0

const COARSE := 8


## Fills in the per-segment data and bounds. Call once after points and the per-point
## arrays are set.
func finish(settings: TunnelSettings) -> void:
	var n := points.size()
	s.resize(n)
	dirs.resize(maxi(n - 1, 0))
	rights.resize(maxi(n - 1, 0))
	seg_len.resize(maxi(n - 1, 0))
	var total := 0.0
	if n > 0:
		s[0] = 0.0
	for i in n - 1:
		var d := points[i + 1] - points[i]
		var l := d.length()
		seg_len[i] = l
		var dir := d / maxf(l, 0.0001)
		dirs[i] = dir
		var flat := Vector3(dir.x, 0.0, dir.z)
		if flat.length_squared() < 0.000001:
			flat = Vector3(0, 0, -1)
		rights[i] = flat.normalized().cross(Vector3.UP)
		total += l
		s[i + 1] = total
	length = total
	point_rights.resize(n)
	for i in n:
		var a := rights[maxi(i - 1, 0)] if n > 1 else Vector3.RIGHT
		var b := rights[mini(i, n - 2)] if n > 1 else Vector3.RIGHT
		point_rights[i] = (a + b).normalized() if (a + b).length_squared() > 0.0001 else b
	max_radius = 0.0
	for r in radius:
		max_radius = maxf(max_radius, r)
	var grow := max_radius * settings.width_stretch + settings.max_displacement() + settings.junction_blend
	var box := AABB(points[0], Vector3.ZERO)
	for p in points:
		box = box.expand(p)
	box = box.grow(grow)
	aabb = box
	biome_blend = settings.biome_blend
	uv_offset = float(absi(id) % 61) * 6000.0
	# The river widens into pools in the pools biome.
	if settings.pool_widening > 1.0:
		for i in n:
			var w := biome_weights(s[i])
			channel[i] = channel[i] * (1.0 + (settings.pool_widening - 1.0) * w[TunnelSettings.POOLS])


## A copy for one job to use alone (see TunnelSettings.thread_copy). The curve is shared.
func thread_copy() -> TunnelEdge:
	var copy: TunnelEdge = TunnelEdge.new()
	for property: Dictionary in get_property_list():
		if not (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var value: Variant = get(property.name)
		if typeof(value) >= TYPE_PACKED_BYTE_ARRAY:
			value = value.duplicate()
		copy.set(property.name, value)
	return copy


# ------------------------------------------------------------------ biomes

func _zone_at(at: float) -> int:
	var lo := 0
	var hi := zone_start.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if zone_start[mid] <= at:
			lo = mid
		else:
			hi = mid - 1
	return lo


## How much of each biome is here (6 weights adding to 1), from the zones either side.
func biome_weights(at: float) -> PackedFloat32Array:
	var w := PackedFloat32Array()
	w.resize(TunnelSettings.BIOME_COUNT)
	if zone_start.is_empty():
		w[0] = 1.0
		return w
	var z := _zone_at(at)
	var own := 1.0
	var half := biome_blend * 0.5
	if z > 0:
		var into := at - zone_start[z]
		if into < half:
			var prev := 0.5 * (1.0 - smoothstep(0.0, half, into))
			w[zone_biome[z - 1]] += prev
			own -= prev
	if z + 1 < zone_start.size():
		var left := zone_start[z + 1] - at
		if left < half:
			var nxt := 0.5 * (1.0 - smoothstep(0.0, half, left))
			w[zone_biome[z + 1]] += nxt
			own -= nxt
	w[zone_biome[z]] += own
	return w


## 0 village, 0.5 town, 1 city: how built-up the residential zone here is.
func urban(at: float) -> float:
	if zone_urban.is_empty():
		return 0.5
	return zone_urban[_zone_at(at)]


# ------------------------------------------------------------------ along the tunnel

## Segment index and the share (0..1) along it for a distance along the tunnel.
func locate(at: float) -> Vector2:
	var n := points.size()
	if n < 2:
		return Vector2(0, 0)
	at = clampf(at, 0.0, length)
	var lo := 0
	var hi := n - 2
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if s[mid] <= at:
			lo = mid
		else:
			hi = mid - 1
	return Vector2(lo, clampf((at - s[lo]) / maxf(seg_len[lo], 0.0001), 0.0, 1.0))


func point_at(at: float) -> Vector3:
	if points.size() < 2:
		return points[0]
	var l := locate(at)
	var i := int(l.x)
	return points[i].lerp(points[i + 1], l.y)


## Right vector that turns smoothly round bends (between the point rights).
func smooth_right_at(at: float) -> Vector3:
	if points.size() < 2:
		return Vector3.RIGHT
	var l := locate(at)
	var i := int(l.x)
	return point_rights[i].slerp(point_rights[i + 1], l.y).normalized()


## Distance along (x) and from the centreline (y) of the point on the tunnel nearest p.
func project(p: Vector3) -> Vector2:
	if points.size() < 2:
		return Vector2(0.0, p.distance_to(points[0]))
	var k := nearest_segment(p)
	var a := points[k]
	var t := clampf((p - a).dot(dirs[k]), 0.0, seg_len[k])
	return Vector2(s[k] + t, p.distance_to(a + dirs[k] * t))


## Which sweep stretch `at` lies in, or -1.
func sweep_index(at: float) -> int:
	for i in sweeps.size():
		if at >= sweeps[i].x and at <= sweeps[i].y:
			return i
	return -1


## 1 well inside a sweep stretch, easing to 0 towards an end that meets the cave field
## (terraces flatten out to meet the rock there), 0 outside.
func taper_at(at: float, distance: float) -> float:
	var i := sweep_index(at)
	if i < 0:
		return 0.0
	var d := INF
	if i > 0 or field_at_start:
		d = at - sweeps[i].x
	if i < sweeps.size() - 1 or field_at_end:
		d = minf(d, sweeps[i].y - at)
	if d == INF:
		return 1.0
	return smoothstep(0.0, maxf(distance, 1.0), d)


## Sets the sweep stretches: from `from` to `to`, less the gaps (x = start, y = end).
## Stretches shorter than `min_length` are dropped.
func set_sweeps(from: float, to: float, gaps: PackedVector2Array, min_length: float) -> void:
	sweeps.clear()
	var cuts: Array[Vector2] = []
	for g in gaps:
		cuts.append(g)
	cuts.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var at := from
	for g in cuts:
		if g.x > at and minf(g.x, to) - at >= min_length:
			sweeps.append(Vector2(at, minf(g.x, to)))
		at = maxf(at, g.y)
	if to - at >= min_length:
		sweeps.append(Vector2(at, to))


func right_at(at: float) -> Vector3:
	if points.size() < 2:
		return Vector3.RIGHT
	return rights[int(locate(at).x)]


func dir_at(at: float) -> Vector3:
	if points.size() < 2:
		return Vector3.FORWARD
	return dirs[int(locate(at).x)]


func value_at(arr: PackedFloat32Array, at: float) -> float:
	if points.size() < 2:
		return arr[0]
	var l := locate(at)
	var i := int(l.x)
	return lerpf(arr[i], arr[i + 1], l.y)


## The flat floor's height under the centreline here (no lumps, no river).
func floor_height_at(at: float) -> float:
	return point_at(at).y - value_at(floor_drop, at)


## The river's surface height here.
func water_height_at(at: float, settings: TunnelSettings) -> float:
	return floor_height_at(at) - settings.water_below_floor


## Half the floor's width here (where the flat floor meets the wall), roughly.
func floor_half_width_at(at: float) -> float:
	var r := value_at(radius, at)
	var f := value_at(floor_drop, at)
	return sqrt(maxf(r * r - f * f, 0.0))


## The index of the polyline point nearest to p, searching every COARSE-th point and then
## refining. Used to seed the fast local search in TunnelField.
func nearest_segment(p: Vector3) -> int:
	var n := points.size()
	if n < 2:
		return 0
	var best := 0
	var best_d := INF
	var i := 0
	while i < n:
		var d := p.distance_squared_to(points[i])
		if d < best_d:
			best_d = d
			best = i
		i += COARSE
	var last := n - 1
	var dl := p.distance_squared_to(points[last])
	if dl < best_d:
		best = last
	var lo := maxi(best - COARSE, 0)
	var hi := mini(best + COARSE, n - 2)
	var seg := lo
	best_d = INF
	for k in range(lo, hi + 1):
		var a := points[k]
		var d := dirs[k]
		var t := clampf((p - a).dot(d), 0.0, seg_len[k])
		var q := a + d * t
		var dd := p.distance_squared_to(q)
		if dd < best_d:
			best_d = dd
			seg = k
	return seg
