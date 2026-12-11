class_name TunnelNetwork
extends RefCounted
## The tunnel graph: one junction node per region (jittered), links to neighbouring nodes
## (east, south, the odd diagonal), weaving tunnels along the links, side tunnels branching
## off, and any entrances added from outside. Regions are made on demand around a point and
## dropped when far away, and every region comes only from the seed and its grid position,
## so the network is endless and always the same.
##
## Main thread only. Edges it hands out never change, so jobs may read them.

var settings: TunnelSettings
## Vector2i(region) -> Array of TunnelEdge owned by that region.
var _regions := {}
var _entrance_edges: Array = []
var _openings: Array = []
## Links made so far, by Vector4i(a.x, a.y, b.x, b.y): every region needs the links round
## its nodes (owned by neighbours too) to know where its terraced sections must stop.
var _links := {}
## Bumped whenever the set of edges changes in a way that alters existing geometry
## (entrances added or removed), so cached results can be dropped.
var revision := 0

const _E := 0
const _S := 1


func _init(p_settings: TunnelSettings) -> void:
	settings = p_settings


func clear() -> void:
	_regions.clear()
	_links.clear()
	revision += 1


# ------------------------------------------------------------------ nodes and links

func has_node_at(i: int, j: int) -> bool:
	if settings.extent_radius <= 0.0:
		return true
	var p := _node_xz(i, j)
	return p.distance_to(settings.extent_centre) <= settings.extent_radius


func _node_xz(i: int, j: int) -> Vector2:
	var rs := settings.region_size
	var jx := (settings.h01(i, j, 1) - 0.5) * 2.0 * settings.node_jitter
	var jz := (settings.h01(i, j, 2) - 0.5) * 2.0 * settings.node_jitter
	return Vector2((float(i) + 0.5 + jx) * rs, (float(j) + 0.5 + jz) * rs)


func node_position(i: int, j: int) -> Vector3:
	var xz := _node_xz(i, j)
	var y := settings.base_height + (settings.h01(i, j, 3) - 0.5) * 2.0 * settings.height_range
	return Vector3(xz.x, y, xz.y)


## The tunnel radius at a node (the tunnels meeting there all have this radius at the node).
func node_radius(i: int, j: int) -> float:
	return settings.main_radius * (1.0 + (settings.h01(i, j, 4) - 0.5) * settings.radius_variation)


func _base_link(i: int, j: int, dir: int) -> bool:
	if not has_node_at(i, j):
		return false
	var ni := i + 1 if dir == _E else i
	var nj := j + 1 if dir == _S else j
	if not has_node_at(ni, nj):
		return false
	return settings.h01(i, j, 10 + dir) < settings.link_chance


## Diagonal across the region square whose top-left node is (i, j): 0 none,
## 1 = (i, j) to (i+1, j+1), 2 = (i+1, j) to (i, j+1).
func _diagonal(i: int, j: int) -> int:
	if settings.h01(i, j, 20) >= settings.diagonal_chance:
		return 0
	var kind := 1 if settings.h01(i, j, 21) < 0.5 else 2
	if kind == 1:
		return 1 if has_node_at(i, j) and has_node_at(i + 1, j + 1) else 0
	return 2 if has_node_at(i + 1, j) and has_node_at(i, j + 1) else 0


func _base_degree(i: int, j: int) -> int:
	if not has_node_at(i, j):
		return 0
	var n := 0
	if _base_link(i, j, _E): n += 1
	if _base_link(i, j, _S): n += 1
	if _base_link(i - 1, j, _E): n += 1
	if _base_link(i, j - 1, _S): n += 1
	if _diagonal(i, j) == 1: n += 1
	if _diagonal(i - 1, j - 1) == 1: n += 1
	if _diagonal(i - 1, j) == 2: n += 1
	if _diagonal(i, j - 1) == 2: n += 1
	return n


## The direction an unlinked node reaches out to (0 E, 1 S, 2 W, 3 N), or -1 if no
## neighbour exists.
func _forced(i: int, j: int) -> int:
	var start := settings.hash3(i, j, 30) % 4
	for k in 4:
		var d := (start + k) % 4
		var o: Vector2i = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)][d]
		if has_node_at(i + o.x, j + o.y):
			return d
	return -1


## Whether node (i, j) links to its east (dir 0) or south (dir 1) neighbour.
func link(i: int, j: int, dir: int) -> bool:
	if _base_link(i, j, dir):
		return true
	var ni := i + 1 if dir == _E else i
	var nj := j + 1 if dir == _S else j
	if not has_node_at(i, j) or not has_node_at(ni, nj):
		return false
	if _base_degree(i, j) == 0 and _forced(i, j) == dir:
		return true
	if _base_degree(ni, nj) == 0 and _forced(ni, nj) == dir + 2:
		return true
	return false


func degree(i: int, j: int) -> int:
	if not has_node_at(i, j):
		return 0
	var n := 0
	if link(i, j, _E): n += 1
	if link(i, j, _S): n += 1
	if link(i - 1, j, _E): n += 1
	if link(i, j - 1, _S): n += 1
	if _diagonal(i, j) == 1: n += 1
	if _diagonal(i - 1, j - 1) == 1: n += 1
	if _diagonal(i - 1, j) == 2: n += 1
	if _diagonal(i, j - 1) == 2: n += 1
	return n


func region_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / settings.region_size), floori(p.z / settings.region_size))


# ------------------------------------------------------------------ regions

## Makes sure every region whose tunnels can reach within `radius` of `centre` exists, and
## drops regions well beyond. Returns true if anything was added or removed.
func ensure(centre: Vector3, radius: float) -> bool:
	var rs := settings.region_size
	var reach := radius + _edge_reach()
	var lo := Vector2i(floori((centre.x - reach) / rs), floori((centre.z - reach) / rs))
	var hi := Vector2i(floori((centre.x + reach) / rs), floori((centre.z + reach) / rs))
	var changed := false
	for j in range(lo.y, hi.y + 1):
		for i in range(lo.x, hi.x + 1):
			var key := Vector2i(i, j)
			if not _regions.has(key):
				_regions[key] = _make_region(i, j)
				changed = true
	for key in _regions.keys():
		var k: Vector2i = key
		if k.x < lo.x - 2 or k.x > hi.x + 2 or k.y < lo.y - 2 or k.y > hi.y + 2:
			_regions.erase(k)
			changed = true
	for key in _links.keys():
		var k: Vector4i = key
		if k.x < lo.x - 4 or k.x > hi.x + 4 or k.y < lo.y - 4 or k.y > hi.y + 4:
			_links.erase(k)
	return changed


## How far an edge owned by a region can reach beyond that region.
func _edge_reach() -> float:
	return settings.region_size * 1.5 + settings.side_length_max + settings.main_radius * 2.0


## Every edge whose bounds touch the box (including entrances and junction caverns).
func edges_near(box: AABB) -> Array:
	var out: Array = []
	var rs := settings.region_size
	var reach := _edge_reach()
	var lo := Vector2i(floori((box.position.x - reach) / rs), floori((box.position.z - reach) / rs))
	var hi := Vector2i(floori((box.end.x + reach) / rs), floori((box.end.z + reach) / rs))
	for j in range(lo.y, hi.y + 1):
		for i in range(lo.x, hi.x + 1):
			var list: Array = _regions.get(Vector2i(i, j), [])
			if list.is_empty():
				continue
			for e in list:
				if (e as TunnelEdge).aabb.intersects(box):
					out.append(e)
	for e in _entrance_edges:
		if (e as TunnelEdge).aabb.intersects(box):
			out.append(e)
	return out


func all_edges() -> Array:
	var out: Array = []
	for list in _regions.values():
		out.append_array(list)
	out.append_array(_entrance_edges)
	return out


func openings_near(box: AABB) -> Array:
	var out: Array = []
	for o in _openings:
		var op: TunnelOpening = o
		var b := AABB(op.world_centre(), Vector3.ZERO).grow(op.collar_radius * 1.4 + op.mouth_radius * 2.5)
		if b.intersects(box):
			out.append(op)
	return out


func get_openings() -> Array:
	return _openings


func _make_region(i: int, j: int) -> Array:
	var out: Array = []
	if not has_node_at(i, j):
		return out
	var deg := degree(i, j)
	if deg == 0:
		return out
	var a := node_position(i, j)
	var ra := node_radius(i, j)
	out.append(_make_node(i, j, a, ra, deg))
	var links: Array = []
	if link(i, j, _E):
		links.append(Vector2i(i + 1, j))
	if link(i, j, _S):
		links.append(Vector2i(i, j + 1))
	var diag := _diagonal(i, j)
	if diag == 1:
		links.append(Vector2i(i + 1, j + 1))
	var owned: Array = []
	for other in links:
		owned.append(_link(Vector2i(i, j), other as Vector2i, 0))
	if diag == 2:
		# (i+1, j) to (i, j+1): owned here as well, so it is made exactly once.
		owned.append(_link(Vector2i(i + 1, j), Vector2i(i, j + 1), 1))
	for le in owned:
		var e: TunnelEdge = le
		out.append(e)
		var gaps := PackedVector2Array()
		var sides := _make_side_tunnels(e, gaps)
		out.append_array(sides)
		var from := _clear_at_node(e, e.start_node, true, [])
		var to := e.length - _clear_at_node(e, e.end_node, false, [])
		e.set_sweeps(from, to, gaps, settings.section_length)
	return out


## The link from a to b, made once and kept (see _links).
func _link(a: Vector2i, b: Vector2i, salt: int) -> TunnelEdge:
	var key := Vector4i(a.x, a.y, b.x, b.y)
	if not _links.has(key):
		_links[key] = _make_link(a, b, salt)
	return _links[key]


## Every link meeting node (i, j).
func _incident(i: int, j: int) -> Array:
	var out: Array = []
	if link(i, j, _E): out.append(_link(Vector2i(i, j), Vector2i(i + 1, j), 0))
	if link(i, j, _S): out.append(_link(Vector2i(i, j), Vector2i(i, j + 1), 0))
	if link(i - 1, j, _E): out.append(_link(Vector2i(i - 1, j), Vector2i(i, j), 0))
	if link(i, j - 1, _S): out.append(_link(Vector2i(i, j - 1), Vector2i(i, j), 0))
	if _diagonal(i, j) == 1: out.append(_link(Vector2i(i, j), Vector2i(i + 1, j + 1), 0))
	if _diagonal(i - 1, j - 1) == 1: out.append(_link(Vector2i(i - 1, j - 1), Vector2i(i, j), 0))
	if _diagonal(i - 1, j) == 2: out.append(_link(Vector2i(i, j), Vector2i(i - 1, j + 1), 1))
	if _diagonal(i, j - 1) == 2: out.append(_link(Vector2i(i + 1, j - 1), Vector2i(i, j), 1))
	return out


## How far from its end at `node` (start or end) a tunnel's terraced sections can begin: past
## the junction cavern, and far enough that it no longer runs into any other tunnel meeting
## there (their walls must be apart, or the section's wall would cut across the other's
## opening). `extra` holds more tunnels to keep clear of (entrances).
func _clear_at_node(e: TunnelEdge, node: Vector2i, from_start: bool, extra: Array) -> float:
	var deg := degree(node.x, node.y)
	var scale := settings.chamber_scale if deg != 2 else lerpf(1.0, settings.chamber_scale, 0.5)
	var disp := settings.max_displacement()
	var least := node_radius(node.x, node.y) * scale + disp + settings.cut_margin
	var others: Array = []
	for o in _incident(node.x, node.y) + extra:
		if o != e:
			others.append(o)
	var n := e.points.size()
	for step in n:
		var k := step if from_start else n - 1 - step
		var along := e.s[k] if from_start else e.length - e.s[k]
		if along < least:
			continue
		var p := e.points[k]
		var ok := true
		for o in others:
			var oe: TunnelEdge = o
			var pr := oe.project(p)
			var need := e.radius[k] + oe.value_at(oe.radius, pr.x) + disp * 2.0 + 10.0
			if pr.y < need:
				ok = false
				break
		if ok:
			return along
	return e.length


func _edge_id(a: Vector2i, b: Vector2i, salt: int) -> int:
	return settings.hash3(a.x * 7919 + b.x, a.y * 7919 + b.y, 40 + salt)


func _make_node(i: int, j: int, at: Vector3, r: float, deg: int) -> TunnelEdge:
	var e := TunnelEdge.new()
	e.kind = TunnelEdge.Kind.NODE
	e.id = settings.hash3(i, j, 50)
	e.start_node = Vector2i(i, j)
	e.end_node = Vector2i(i, j)
	var scale := settings.chamber_scale if deg != 2 else lerpf(1.0, settings.chamber_scale, 0.5)
	e.points = PackedVector3Array([at])
	e.radius = PackedFloat32Array([r * scale])
	e.floor_drop = PackedFloat32Array([r * settings.floor_level])
	e.channel = PackedFloat32Array([settings.channel_half_width * 2.2])
	_set_zones(e, settings.h01(i, j, 53), false)
	e.finish(settings)
	return e


## A tunnel between two nodes.
func _make_link(na: Vector2i, nb: Vector2i, salt: int) -> TunnelEdge:
	var a := node_position(na.x, na.y)
	var b := node_position(nb.x, nb.y)
	var ra := node_radius(na.x, na.y)
	var rb := node_radius(nb.x, nb.y)
	var id := _edge_id(na, nb, salt)
	var e := _weave(a, b, ra, rb, id, TunnelEdge.Kind.MAIN, settings.meander)
	e.start_node = na
	e.end_node = nb
	_set_zones(e, settings.h01(id & 0xFFFF, 7, 60), false)
	e.finish(settings)
	e.terraces = _terrace_counts(id)
	return e


## Builds a weaving centreline from a to b (a Curve3D through jittered control points,
## pushed sideways by a few smooth waves that fade to nothing at both ends), with the radius
## easing from ra to rb and swelling in between. If a bend comes out too tight for the
## radius, the weave is calmed until it isn't.
func _weave(a: Vector3, b: Vector3, ra: float, rb: float, id: int, kind: int, amount: float, open_start := false, dead_end := false) -> TunnelEdge:
	var flat := Vector3(b.x - a.x, 0.0, b.z - a.z)
	var span := flat.length()
	var side := flat.normalized().cross(Vector3.UP) if span > 1.0 else Vector3.RIGHT
	var cycles := 0.5 + floorf(settings.h01(id & 0xFFFF, 1, 61) * 3.0) * 0.5
	var phase := settings.h01(id & 0xFFFF, 2, 61) * TAU
	var phase2 := settings.h01(id & 0xFFFF, 3, 61) * TAU
	var vphase := settings.h01(id & 0xFFFF, 4, 61) * TAU
	var count := maxi(3, ceili(span / 380.0))
	var scale := 1.0
	var max_r := maxf(ra, rb) * (1.0 + settings.radius_variation)
	var baked := PackedVector3Array()
	var curve := Curve3D.new()
	for attempt in 6:
		var ctrl := PackedVector3Array()
		for k in count + 1:
			var t := float(k) / float(count)
			var env := sin(PI * t)
			if open_start:
				env = sin(PI * t) if not dead_end else sin(PI * 0.5 * t)
				env *= smoothstep(0.0, 0.35, t) # A straight run in from the mouth.
			elif dead_end:
				env = sin(PI * 0.5 * t)
			var wave := sin(TAU * cycles * t + phase) * 0.75 + sin(TAU * cycles * 2.0 * t + phase2) * 0.25
			var p := a.lerp(b, t) + side * (wave * env * amount * span * scale)
			p.y += sin(TAU * t * 1.5 + vphase) * settings.vertical_weave * env
			ctrl.append(p)
		curve = Curve3D.new()
		curve.bake_interval = settings.bake_step
		for k in ctrl.size():
			var prev := ctrl[maxi(k - 1, 0)]
			var nxt := ctrl[mini(k + 1, ctrl.size() - 1)]
			var handle := (nxt - prev) / 6.0
			if k == 0 or k == ctrl.size() - 1:
				handle *= 2.0
			curve.add_point(ctrl[k], -handle, handle)
		baked = curve.get_baked_points()
		if _tightest_bend(baked) > max_r * 1.5 or scale < 0.05:
			break
		scale *= 0.6
	var e := TunnelEdge.new()
	e.kind = kind
	e.id = id
	e.curve = curve
	e.open_start = open_start
	e.points = baked
	# Distances along the polyline, to shape the radius.
	var n := baked.size()
	var along := PackedFloat32Array()
	along.resize(n)
	var total := 0.0
	for k in n:
		if k > 0:
			total += baked[k].distance_to(baked[k - 1])
		along[k] = total
	e.radius.resize(n)
	e.floor_drop.resize(n)
	e.channel.resize(n)
	for k in n:
		var at := along[k]
		var t := at / maxf(total, 1.0)
		var base := lerpf(ra, rb, smoothstep(0.0, 1.0, t))
		var env := smoothstep(0.0, 450.0, at) * smoothstep(0.0, 450.0, total - at)
		if dead_end:
			env = smoothstep(0.0, 300.0, at)
		var swell := settings.vnoise(at / 520.0, 62, id) * settings.radius_variation * env
		e.radius[k] = base * (1.0 + swell)
		e.floor_drop[k] = base * settings.floor_level
		e.channel[k] = settings.channel_half_width
	return e


## Smallest radius of curvature along a polyline (measured over a few points).
func _tightest_bend(pts: PackedVector3Array) -> float:
	var best := INF
	var gap := 4
	for k in range(gap, pts.size() - gap, 2):
		var a := pts[k - gap]
		var b := pts[k]
		var c := pts[k + gap]
		var cr := (b - a).cross(c - a).length()
		if cr < 0.0001:
			continue
		var r := a.distance_to(b) * b.distance_to(c) * c.distance_to(a) / (2.0 * cr)
		best = minf(best, r)
	return best


## Side tunnels off `parent`. Adds to `gaps` the stretch of the parent each one's mouth
## needs (drawn from the cave field, not as sections).
func _make_side_tunnels(parent: TunnelEdge, gaps: PackedVector2Array) -> Array:
	var out: Array = []
	var id := parent.id
	for k in settings.side_tunnels_max:
		if settings.h01(id & 0xFFFF, k, 70) >= settings.side_tunnel_chance:
			continue
		var at := lerpf(0.2, 0.8, settings.h01(id & 0xFFFF, k, 71)) * parent.length
		var c := parent.point_at(at)
		var dir := parent.dir_at(at)
		var right := parent.right_at(at)
		var sign := 1.0 if settings.h01(id & 0xFFFF, k, 72) < 0.5 else -1.0
		var turn := (settings.h01(id & 0xFFFF, k, 73) - 0.5) * 1.2
		var out_dir := (right * sign).rotated(Vector3.UP, turn)
		out_dir = (out_dir + Vector3(dir.x, 0.0, dir.z) * 0.3).normalized()
		var ratio := lerpf(settings.side_radius_min, settings.side_radius_max, settings.h01(id & 0xFFFF, k, 74))
		var parent_r := parent.value_at(parent.radius, at)
		var r := parent.value_at(parent.floor_drop, at) / settings.floor_level * ratio
		var len := lerpf(settings.side_length_min, settings.side_length_max, settings.h01(id & 0xFFFF, k, 75))
		# Start on the parent's floor level so the floors meet.
		var start := c
		start.y = c.y - parent.value_at(parent.floor_drop, at) + r * settings.floor_level
		var end := start + out_dir * (len + parent_r)
		end.y += (settings.h01(id & 0xFFFF, k, 76) - 0.5) * 40.0
		var sid := settings.hash3(id & 0xFFFFFF, k, 77)
		var e := _weave(start, end, r, r, sid, TunnelEdge.Kind.SIDE, settings.meander * 0.8, false, true)
		_set_zones(e, settings.h01(sid & 0xFFFF, 1, 78), true)
		e.finish(settings)
		e.terraces = _terrace_counts(sid)
		# Its sections start once it is clear of the parent; the parent's stop round the
		# stretch it leaves from.
		var disp := settings.max_displacement()
		var from := e.length
		var lo := INF
		var hi := -INF
		for q in e.points.size():
			var pr := parent.project(e.points[q])
			lo = minf(lo, pr.x)
			hi = maxf(hi, pr.x)
			if pr.y > parent.value_at(parent.radius, pr.x) * 1.15 + disp + e.radius[q] * 1.2 + settings.cut_margin:
				from = e.s[q]
				break
		var pad := r * 1.3 + settings.cut_margin
		gaps.append(Vector2(lo - pad, hi + pad))
		e.set_sweeps(from, e.length - r * 0.8 - settings.cut_margin, PackedVector2Array(), settings.section_length)
		out.append(e)
	return out


func _terrace_counts(id: int) -> Vector2i:
	var lo := settings.terrace_count_min
	var hi := maxi(settings.terrace_count_max, lo)
	return Vector2i(lo + settings.hash3(id & 0xFFFFFF, 1, 90) % (hi - lo + 1), lo + settings.hash3(id & 0xFFFFFF, 2, 90) % (hi - lo + 1))


## Biome zones along a tunnel. Side tunnels lean towards rock, pools and farmland.
func _set_zones(e: TunnelEdge, r0: float, side: bool) -> void:
	var weights := PackedFloat32Array()
	var sum := 0.0
	for b in TunnelSettings.BIOME_COUNT:
		var w := settings.biome_weight(b)
		if side:
			w *= [1.8, 0.35, 0.4, 0.8, 0.9, 1.4][b]
		if e.kind == TunnelEdge.Kind.NODE:
			w *= [1.4, 1.0, 0.6, 1.0, 0.5, 1.6][b]
		weights.append(w)
		sum += w
	var total := 0.0
	if e.points.size() > 1:
		for k in range(1, e.points.size()):
			total += e.points[k].distance_to(e.points[k - 1])
	var at := 0.0
	var z := 0
	var zl := maxf(settings.biome_zone_length, 100.0)
	var last := -1
	while true:
		var r := settings.h01(e.id & 0xFFFF, z, 90)
		if z == 0:
			r = r0
		var pick := 0
		var acc := 0.0
		for b in weights.size():
			acc += weights[b] / sum
			if r < acc:
				pick = b
				break
		if pick == last and settings.h01(e.id & 0xFFFF, z, 93) < 0.6:
			pick = (pick + 1 + settings.hash3(e.id & 0xFFFF, z, 94) % (TunnelSettings.BIOME_COUNT - 1)) % TunnelSettings.BIOME_COUNT
		e.zone_start.append(at)
		e.zone_biome.append(pick)
		e.zone_urban.append(settings.h01(e.id & 0xFFFF, z, 91))
		last = pick
		at += zl * (0.6 + 0.8 * settings.h01(e.id & 0xFFFF, z, 92))
		z += 1
		if at >= total:
			break


# ------------------------------------------------------------------ entrances

## Adds a tunnel from an entrance mouth (transform: origin in the middle of the mouth, +Z
## out of the host) into the network: it runs straight in, then weaves to the nearest node
## within reach, or ends in a dead end after `length` metres if there is none.
func add_entrance(xf: Transform3D, mouth_radius: float, length: float, connect_distance: float, tunnel_radius: float) -> TunnelEdge:
	var into := -xf.basis.z.normalized()
	var flat_in := Vector3(into.x, 0.0, into.z)
	if flat_in.length() < 0.2:
		flat_in = Vector3(0, 0, -1)
	flat_in = flat_in.normalized()
	var mouth := xf.origin
	var r_net := tunnel_radius if tunnel_radius > 0.0 else settings.main_radius
	# Find the nearest node ahead of the mouth.
	var reg := region_of(mouth)
	var best := Vector2i(999999, 999999)
	var best_d := INF
	var span := ceili(connect_distance / settings.region_size) + 1
	for j in range(reg.y - span, reg.y + span + 1):
		for i in range(reg.x - span, reg.x + span + 1):
			if not has_node_at(i, j) or degree(i, j) == 0:
				continue
			var p := node_position(i, j)
			var d := p.distance_to(mouth)
			if d > connect_distance or (p - mouth).normalized().dot(flat_in) < 0.1:
				continue
			if d < best_d:
				best_d = d
				best = Vector2i(i, j)
	var id := settings.hash3(int(mouth.x), int(mouth.z), 100 + _entrance_edges.size())
	var e: TunnelEdge
	var straight := mouth + into * mouth_radius * 2.5
	var end: Vector3
	var r_end := mouth_radius
	var dead := best_d == INF
	if dead:
		end = mouth + flat_in * length
		end.y = mouth.y - mouth_radius * settings.floor_level + mouth_radius * settings.floor_level
	else:
		end = node_position(best.x, best.y)
		r_end = node_radius(best.x, best.y)
	e = _weave(mouth, end, mouth_radius, r_end, id, TunnelEdge.Kind.ENTRANCE, settings.meander * 0.6, true, dead)
	# Keep the first stretch straight along the mouth's axis.
	var pts := e.points
	for k in pts.size():
		var at := float(k) * settings.bake_step
		var lock := 1.0 - smoothstep(mouth_radius * 1.5, mouth_radius * 4.0, at)
		var on_axis := mouth + into * at
		pts[k] = pts[k].lerp(on_axis, lock)
	e.points = pts
	if not dead:
		e.end_node = best
	_set_zones(e, settings.h01(id & 0xFFFF, 1, 101), true)
	# The first few hundred metres stay bare rock: it is a way in.
	e.zone_start.insert(0, 0.0)
	e.zone_biome.insert(0, TunnelSettings.BARE)
	e.zone_urban.insert(0, 0.0)
	for k in range(1, e.zone_start.size()):
		e.zone_start[k] += mouth_radius * 4.0
	e.finish(settings)
	e.terraces = _terrace_counts(id)
	var disp := settings.max_displacement()
	var from := e.length
	for q in e.points.size():
		if e.points[q].distance_to(mouth) > mouth_radius * 1.9 * 1.3 + disp + settings.cut_margin:
			from = e.s[q]
			break
	var to := e.length - r_end * 0.8 - settings.cut_margin if dead else e.length - _clear_at_node(e, best, false, [])
	e.set_sweeps(from, to, PackedVector2Array(), settings.section_length)
	var op := TunnelOpening.new()
	op.setup(xf, mouth_radius)
	_entrance_edges.append(e)
	_openings.append(op)
	revision += 1
	return e


func clear_entrances() -> void:
	if _entrance_edges.is_empty() and _openings.is_empty():
		return
	_entrance_edges.clear()
	_openings.clear()
	revision += 1
