class_name TunnelEdge
extends RefCounted
## One tunnel of the network: a centreline (baked from a Curve3D) with a radius, floor depth
## and river width at every point, its skylight shafts and its biome zones. A junction
## cavern is an edge with a single point.
##
## Never changed after finish(), so worker threads can read it freely.

enum Kind { MAIN, SIDE, NODE, ENTRANCE }

var id: int = 0
var kind: int = Kind.MAIN
## The curve the centreline was baked from (empty for junction caverns). Handy for paths.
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
var length: float = 0.0
var max_radius: float = 0.0
## True when the first point is an open mouth (an entrance), not a rounded end.
var open_start := false
var aabb := AABB()
## Skylight shafts: x, z, radius, bottom y. Tops in shaft_tops.
var shafts := PackedVector4Array()
var shaft_tops := PackedFloat32Array()
## Biome zones: start distance, biome, urban level (0 village .. 1 city) of each zone.
var zone_start := PackedFloat32Array()
var zone_biome := PackedInt32Array()
var zone_urban := PackedFloat32Array()
var biome_blend: float = 200.0
## Offset added to the along-distance in the texture coordinates, so two tunnels don't
## draw the same field pattern.
var uv_offset: float = 0.0
## Ids of the nodes at each end (-1 for none), for the HUD and tools.
var start_node := Vector2i(-99999, -99999)
var end_node := Vector2i(-99999, -99999)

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
	max_radius = 0.0
	for r in radius:
		max_radius = maxf(max_radius, r)
	var grow := max_radius + settings.max_displacement() + settings.junction_blend
	var box := AABB(points[0], Vector3.ZERO)
	for p in points:
		box = box.expand(p)
	box = box.grow(grow)
	for i in shafts.size():
		box = box.expand(Vector3(shafts[i].x, shaft_tops[i] + 60.0, shafts[i].y))
	aabb = box
	biome_blend = settings.biome_blend
	uv_offset = float(absi(id) % 61) * 6000.0
	# The river widens into pools in the pools biome.
	if kind != Kind.NODE and settings.pool_widening > 1.0:
		for i in n:
			var w := biome_weights(s[i])
			channel[i] = channel[i] * (1.0 + (settings.pool_widening - 1.0) * w[TunnelSettings.POOLS])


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
