class_name TunnelField
extends RefCounted
## The signed distance field of the caves: negative inside the tunnels (air), positive in
## the rock. Built for a set of nearby edges; one per job (it keeps per-edge search state,
## so it is not shared between threads).
##
## Each tunnel is measured from its centreline: the cross-section is a circle with a flat
## floor cut across it (rounded where they meet) and a river channel down the middle. The
## walls get big lumps and horizontal strata ledges; the floor stays nearly flat. Tunnels,
## junction caverns and entrance collars are melted together with a smooth
## minimum, so forks and joins blend.

var settings: TunnelSettings
var edges: Array = []
var openings: Array = []
## When true (meshing a chunk, point after nearby point), the nearest centreline segment
## is found by stepping from the last one. When false (scattered queries), every query
## searches from scratch.
var coherent := true
## Grid cell size this field is sampled at (0 = full detail). Detail smaller than the cells
## is swapped for its average, so coarse chunks sit where the fine ones do on average
## instead of standing proud of them where they meet.
var cell_size := 0.0:
	set(v):
		cell_size = v
		_ledge_keep = 1.0 - smoothstep(_ledge_spacing * 0.2, _ledge_spacing * 0.55, v)
var _ledge_keep := 1.0

var _guess := PackedInt32Array()
var _k: float
var _corner: float
var _depth: float
var _floor_noise: float
var _wall_amount: float
var _ledge_depth: float
var _ledge_spacing: float

# Filled by the last _edge_distance() call.
var _hf := 0.0
var _s := 0.0
var _u := 0.0
var _water := 0.0

# Filled by probe().
var info_edge := -1
var info_s := 0.0
var info_u := 0.0
var info_hf := 0.0
var info_edge2 := -1
var info_s2 := 0.0
var info_mix := 0.0


func _init(p_settings: TunnelSettings, p_edges: Array, p_openings: Array, centre: Vector3, p_coherent := true, bounds := AABB()) -> void:
	settings = p_settings
	edges = p_edges
	openings = p_openings
	coherent = p_coherent
	_guess.resize(edges.size())
	for i in edges.size():
		var e: TunnelEdge = edges[i]
		_guess[i] = e.nearest_segment(centre)
	_k = settings.junction_blend
	_corner = settings.floor_corner
	_depth = settings.channel_depth
	_floor_noise = settings.floor_noise_amount
	_wall_amount = settings.wall_amount()
	_ledge_depth = settings.ledge_depth
	_ledge_spacing = maxf(settings.ledge_spacing, 1.0)


static func smin(a: float, b: float, k: float) -> float:
	if k <= 0.0:
		return minf(a, b)
	var h := maxf(k - absf(a - b), 0.0) / k
	return minf(a, b) - h * h * k * 0.25


static func smax(a: float, b: float, k: float) -> float:
	return -smin(-a, -b, k)


func _wall_displacement(p: Vector3) -> float:
	var n := settings.wall_noise(p)
	var f := p.y / _ledge_spacing + 0.35 * settings.detail_noise(p)
	f -= floorf(f)
	var ledge := _ledge_depth * smoothstep(0.3, 0.85, f) * (1.0 - smoothstep(0.85, 1.0, f))
	ledge = lerpf(_ledge_depth * 0.4, ledge, _ledge_keep)
	return n * _wall_amount + ledge


## Distance for one edge. Also leaves the height above that edge's floor, the distance
## along it and across it in _hf, _s, _u.
func _edge_distance(i: int, p: Vector3, disp: float) -> float:
	var e: TunnelEdge = edges[i]
	var pts := e.points
	var n := pts.size()
	var r: float
	var fd: float
	var ch: float
	var h: float
	var dy: float
	if n == 1:
		var v := p - pts[0]
		dy = v.y
		h = sqrt(v.x * v.x + v.z * v.z)
		r = e.radius[0]
		fd = e.floor_drop[0]
		ch = e.channel[0]
		_s = 0.0
		_u = v.x
	else:
		var k := _guess[i]
		if not coherent:
			k = e.nearest_segment(p)
		var dirs := e.dirs
		var lens := e.seg_len
		# Step along the polyline while the next segment is nearer.
		var a := pts[k]
		var dir := dirs[k]
		var t := clampf((p - a).dot(dir), 0.0, lens[k])
		var best := p.distance_squared_to(a + dir * t)
		while k + 1 < n - 1:
			var a1 := pts[k + 1]
			var d1 := dirs[k + 1]
			var t1 := clampf((p - a1).dot(d1), 0.0, lens[k + 1])
			var dd := p.distance_squared_to(a1 + d1 * t1)
			if dd < best:
				best = dd
				k += 1
			else:
				break
		while k > 0:
			var a0 := pts[k - 1]
			var d0 := dirs[k - 1]
			var t0 := clampf((p - a0).dot(d0), 0.0, lens[k - 1])
			var dd := p.distance_squared_to(a0 + d0 * t0)
			if dd < best:
				best = dd
				k -= 1
			else:
				break
		_guess[i] = k
		a = pts[k]
		dir = dirs[k]
		var raw := (p - a).dot(dir)
		var l := lens[k]
		t = clampf(raw, 0.0, l)
		var f := t / maxf(l, 0.0001)
		var c := a + dir * t
		var v := p - c
		dy = v.y
		var u := v.dot(e.rights[k])
		r = lerpf(e.radius[k], e.radius[k + 1], f)
		fd = lerpf(e.floor_drop[k], e.floor_drop[k + 1], f)
		ch = lerpf(e.channel[k], e.channel[k + 1], f)
		if e.open_start and k == 0 and raw < 0.0:
			# An open mouth: the tube carries straight on for a while, then closes.
			var along := maxf(-raw - r * 2.5, 0.0)
			h = sqrt(u * u + along * along)
		else:
			h = sqrt(maxf(v.length_squared() - dy * dy, 0.0))
		_s = e.s[k] + t
		_u = u
	var hf := dy + fd
	_hf = hf
	var circle := sqrt(h * h + dy * dy) - r - disp * smoothstep(4.0, 30.0, hf)
	var floor_y := -fd - _depth * (1.0 - smoothstep(ch * 0.45, ch, h))
	var fl := floor_y - dy
	return smax(circle, fl, r * _corner)


## The signed distance at p (negative = air).
func distance(p: Vector3) -> float:
	var disp := _wall_displacement(p)
	var acc := INF
	var acc_hf := 1000.0
	for i in edges.size():
		var e: TunnelEdge = edges[i]
		var box := e.aabb
		var q := p.clamp(box.position, box.end)
		var out := q.distance_to(p)
		if out > 0.0:
			# Outside this edge's bounds: it can't reach here; its bound is still a safe
			# lower limit for culling.
			if acc == INF or out < acc:
				acc = minf(acc, out)
			continue
		var d := _edge_distance(i, p, disp)
		if acc == INF:
			acc = d
			acc_hf = _hf
		else:
			var k := _k * clampf(minf(acc_hf, _hf) / 45.0, 0.12, 1.0)
			if d < acc:
				acc_hf = _hf
			acc = smin(acc, d, k)
	for o in openings:
		var op: TunnelOpening = o
		acc = smin(acc, op.air_distance(p), op.mouth_radius * 0.35)
	if acc == INF:
		acc = 100000.0
	return acc


## Distance plus where we are: fills info_* (the nearest tunnel's index in edges, the
## distance along and across it, height above its floor, and the runner-up and how much it
## blends in).
func probe(p: Vector3) -> float:
	var disp := _wall_displacement(p)
	var best := INF
	var second := INF
	info_edge = -1
	info_edge2 = -1
	info_mix = 0.0
	var acc := INF
	for i in edges.size():
		var e: TunnelEdge = edges[i]
		var box := e.aabb
		if p.clamp(box.position, box.end) != p:
			continue
		var d := _edge_distance(i, p, disp)
		if d < best:
			second = best
			info_edge2 = info_edge
			info_s2 = info_s
			best = d
			info_edge = i
			info_s = _s
			info_u = _u
			info_hf = _hf
		elif d < second:
			second = d
			info_edge2 = i
			info_s2 = _s
		acc = d if acc == INF else smin(acc, d, _k)
	if info_edge2 >= 0:
		info_mix = clampf(0.5 - 0.5 * (second - best) / maxf(_k, 0.001), 0.0, 0.5)
	for o in openings:
		var op: TunnelOpening = o
		acc = smin(acc, op.air_distance(p), op.mouth_radius * 0.35)
	return acc if acc != INF else 100000.0


## True if any tunnel here has terraced sections (see sweep_margin).
func has_sweeps() -> bool:
	for e in edges:
		if not (e as TunnelEdge).sweeps.is_empty():
			return true
	return false


## How far p lies inside the space a terraced section draws (positive, metres), or outside
## it (negative). The cave field only draws outside: the junction caverns, forks, entrance
## mouths and dead ends. Sections own everything within a band round their tunnel's
## centreline between the stretch's ends (plus a metre of overlap).
func sweep_margin(p: Vector3) -> float:
	var best := -INF
	var disp := settings.max_displacement()
	for e in edges:
		var te: TunnelEdge = e
		if te.sweeps.is_empty():
			continue
		var reach := te.max_radius * settings.width_stretch * 1.2 + disp + 10.0
		var box := te.aabb
		if p.x < box.position.x - reach or p.x > box.end.x + reach or p.z < box.position.z - reach or p.z > box.end.z + reach:
			continue
		var pr := te.project(p)
		var band := te.value_at(te.radius, pr.x) * settings.width_stretch * 1.2 + disp + 10.0 - pr.y
		if band < best:
			continue
		for iv in te.sweeps:
			var m := minf(minf(pr.x - (iv.x + 1.0), iv.y - 1.0 - pr.x), band)
			best = maxf(best, m)
	return best


## True when terraced sections draw all the cave surface within `half` metres of p (so a
## chunk there has nothing left to draw): p sits well inside one tunnel's terraced stretch
## and no other tunnel, cavern or entrance comes near enough to have surface there.
func chunk_covered(p: Vector3, half: float) -> bool:
	var disp := settings.max_displacement()
	var owner_found := false
	var near: Array[TunnelEdge] = []
	for e in edges:
		var te: TunnelEdge = e
		var reach := te.max_radius * settings.width_stretch * 1.2 + disp + 10.0 + half
		var box := te.aabb
		if p.x < box.position.x - reach or p.x > box.end.x + reach or p.z < box.position.z - reach or p.z > box.end.z + reach or p.y < box.position.y - reach or p.y > box.end.y + reach:
			continue
		near.append(te)
	for te in near:
		if te.sweeps.is_empty() or owner_found:
			continue
		var pr := te.project(p)
		for iv in te.sweeps:
			if pr.x - (iv.x + 1.0) > half and iv.y - 1.0 - pr.x > half:
				owner_found = true
				break
		if owner_found:
			# Every other tunnel's surface must be out of reach.
			for o in near:
				if o == te:
					continue
				var po := o.project(p)
				if po.y - o.value_at(o.radius, po.x) * 1.2 - disp - 10.0 < half:
					return false
	if not owner_found:
		return false
	for op in openings:
		if (op as TunnelOpening).world_centre().distance_to(p) < (op as TunnelOpening).collar_radius * 2.0 + half:
			return false
	return true


## True where the surface at p is not drawn: outside an entrance collar.
func clipped(p: Vector3, margin: float) -> bool:
	for o in openings:
		if (o as TunnelOpening).clips(p, margin):
			return true
	return false


## Gradient of the field (points into the rock), from four samples round p.
func gradient(p: Vector3, eps: float) -> Vector3:
	var a := distance(p + Vector3(eps, -eps, -eps))
	var b := distance(p + Vector3(-eps, -eps, eps))
	var c := distance(p + Vector3(-eps, eps, -eps))
	var d := distance(p + Vector3(eps, eps, eps))
	return Vector3(a - b - c + d, -a - b + c + d, -a + b - c + d)
