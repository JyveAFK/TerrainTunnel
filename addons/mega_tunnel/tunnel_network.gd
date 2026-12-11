class_name TunnelNetwork
extends RefCounted
## The tunnel: one long tunnel that swings gently left and right but never climbs or dips,
## so its river is level from end to end. Its size (TunnelSettings.size) is the same all the
## way along. Both ends are closed with a flat end wall, unless an entrance is added: then the
## tunnel starts at the entrance's mouth, narrow there, and widens to its full size further in.
##
## Everything comes from the settings (and the entrance), so the same seed always gives the
## same tunnel. Main thread only. The edge it hands out never changes, so jobs may read it;
## adding or removing the entrance makes a new edge and bumps `revision`.

var settings: TunnelSettings
var _tunnel: TunnelEdge
var _entrance := {}
var _openings: Array = []
## Bumped whenever the tunnel is remade (entrance added or removed), so cached results can
## be dropped.
var revision := 0


func _init(p_settings: TunnelSettings) -> void:
	settings = p_settings


func clear() -> void:
	_tunnel = null
	revision += 1


## Makes the tunnel if it isn't made yet. Returns true if it was made now.
func ensure(_centre: Vector3 = Vector3.ZERO, _radius: float = 0.0) -> bool:
	if _tunnel != null:
		return false
	_tunnel = _make_tunnel()
	return true


func get_tunnel() -> TunnelEdge:
	ensure()
	return _tunnel


## The tunnel, if its bounds touch the box.
func edges_near(box: AABB) -> Array:
	var t := get_tunnel()
	if t.aabb.intersects(box):
		return [t]
	return []


func all_edges() -> Array:
	return [get_tunnel()]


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


## Boxes round the parts drawn from the cave field (the entrance mouth), empty if none.
func field_boxes() -> Array[AABB]:
	var out: Array[AABB] = []
	var t := get_tunnel()
	for o in _openings:
		var op: TunnelOpening = o
		var reach := op.collar_radius * 1.4 + op.mouth_radius * 2.5
		var box := AABB(op.world_centre(), Vector3.ZERO).grow(reach)
		if not t.sweeps.is_empty():
			# Out to where the terraced sections start, and a bit past it.
			var at := t.sweeps[0].x + settings.cut_margin
			var c := t.point_at(at)
			var r := t.value_at(t.radius, at) + settings.max_displacement() + 10.0
			box = box.merge(AABB(c, Vector3.ZERO).grow(r))
		out.append(box)
	return out


# ------------------------------------------------------------------ entrance

## Starts the tunnel at an entrance mouth (transform: origin in the middle of the mouth, +Z
## out of the host). There is one tunnel, so only one entrance: a second one is ignored.
## `length` > 0 overrides the settings' tunnel_length.
func add_entrance(xf: Transform3D, mouth_radius: float, length: float = 0.0) -> TunnelEdge:
	if not _openings.is_empty():
		push_warning("TunnelNetwork: there is one tunnel, so one entrance; this one is ignored.")
		return get_tunnel()
	_entrance = {"xf": xf, "mouth": mouth_radius, "length": length}
	var op := TunnelOpening.new()
	op.setup(xf, mouth_radius)
	_openings.append(op)
	clear()
	return get_tunnel()


func clear_entrances() -> void:
	if _openings.is_empty():
		return
	_openings.clear()
	_entrance = {}
	clear()


# ------------------------------------------------------------------ the tunnel

func _make_tunnel() -> TunnelEdge:
	var full_r := settings.tunnel_radius()
	var has_mouth := not _entrance.is_empty()
	var start := Vector3(0.0, settings.base_height, 0.0)
	var heading := deg_to_rad(settings.heading_degrees)
	var mouth_r := full_r
	var length := settings.tunnel_length
	var straight := 0.0
	var id := settings.hash3(7, 11, 13)
	if has_mouth:
		var xf: Transform3D = _entrance.xf
		mouth_r = _entrance.mouth
		var into := -xf.basis.z.normalized()
		var flat := Vector2(into.x, into.z)
		if flat.length() < 0.2:
			flat = Vector2(0.0, -1.0)
		heading = atan2(flat.x, -flat.y)
		# The river runs level at the mouth's floor.
		start = Vector3(xf.origin.x, xf.origin.y - mouth_r * settings.floor_level, xf.origin.z)
		if float(_entrance.length) > 0.0:
			length = _entrance.length
		straight = mouth_r * 4.0
		id = settings.hash3(int(xf.origin.x), int(xf.origin.z), 101)
	length = maxf(length, settings.section_length * 4.0)
	var widen := maxf(full_r * 2.5, 400.0)
	var scale := settings.size_scale()

	# Heading swings by two sine waves; their size is capped so no bend is tighter than about
	# twice the tunnel's half-width, and it stays within 75 degrees of the main heading, so the
	# tunnel always moves on and can never come back across itself.
	var wave_len := maxf(settings.meander_length * scale, 200.0)
	var bend_min := 2.0 * full_r * settings.width_stretch
	var amount := minf(deg_to_rad(settings.meander_degrees), wave_len / (8.78 * bend_min))
	amount = minf(amount, deg_to_rad(75.0))
	var ph1 := settings.h01(id & 0xFFFF, 1, 61) * TAU
	var ph2 := settings.h01(id & 0xFFFF, 2, 61) * TAU
	var step := maxf(settings.bake_step, 1.0)
	var n := ceili(length / step) + 1
	var e := TunnelEdge.new()
	e.kind = TunnelEdge.Kind.ENTRANCE if has_mouth else TunnelEdge.Kind.MAIN
	e.id = id
	e.open_start = has_mouth
	e.points.resize(n)
	e.radius.resize(n)
	e.floor_drop.resize(n)
	e.channel.resize(n)
	var xz := Vector2(start.x, start.z)
	for k in n:
		var at := minf(float(k) * step, length)
		var r := full_r
		if has_mouth:
			r = lerpf(mouth_r, full_r, smoothstep(straight, straight + widen, at))
		var env := smoothstep(straight, straight + wave_len * 0.5, at) if has_mouth else 1.0
		var theta := heading + amount * env * (0.7 * sin(TAU * at / wave_len + ph1) + 0.3 * sin(TAU * at / (wave_len * 0.43) + ph2))
		if k > 0:
			var d := at - minf(float(k - 1) * step, length)
			xz += Vector2(sin(theta), -cos(theta)) * d
		var fd := r * settings.floor_level
		e.points[k] = Vector3(xz.x, start.y + fd, xz.y)
		e.radius[k] = r
		e.floor_drop[k] = fd
		e.channel[k] = settings.channel_width() * r / full_r
	var curve := Curve3D.new()
	curve.bake_interval = step
	for k in range(0, n, 8):
		curve.add_point(e.points[k])
	if (n - 1) % 8 != 0:
		curve.add_point(e.points[n - 1])
	e.curve = curve
	_set_zones(e, settings.h01(id & 0xFFFF, 7, 60), has_mouth, mouth_r)
	e.finish(settings)
	e.terraces = _terrace_counts(id)
	var from := 0.0
	if has_mouth:
		var disp := settings.max_displacement()
		var mouth: Vector3 = e.points[0]
		from = e.length
		for q in e.points.size():
			if e.points[q].distance_to(mouth) > mouth_r * 1.9 * 1.3 + disp + settings.cut_margin:
				from = e.s[q]
				break
	e.field_at_start = has_mouth
	e.field_at_end = false
	e.set_sweeps(from, e.length, PackedVector2Array(), settings.section_length)
	return e


## Terraces each side: the settings' range for a small tunnel, more for bigger ones.
func _terrace_counts(id: int) -> Vector2i:
	var scale := settings.size_scale()
	var lo := maxi(roundi(float(settings.terrace_count_min) * scale), 1)
	var hi := maxi(roundi(float(settings.terrace_count_max) * scale), lo)
	return Vector2i(lo + settings.hash3(id & 0xFFFFFF, 1, 90) % (hi - lo + 1), lo + settings.hash3(id & 0xFFFFFF, 2, 90) % (hi - lo + 1))


## Biome zones along the tunnel. Behind an entrance, the first stretch is bare rock.
func _set_zones(e: TunnelEdge, r0: float, bare_start: bool, mouth_r: float) -> void:
	var weights := PackedFloat32Array()
	var sum := 0.0
	for b in TunnelSettings.BIOME_COUNT:
		var w := settings.biome_weight(b)
		weights.append(w)
		sum += w
	var total := 0.0
	for k in range(1, e.points.size()):
		total += e.points[k].distance_to(e.points[k - 1])
	var at := 0.0
	var z := 0
	var zl := maxf(settings.biome_zone_length * sqrt(settings.size_scale()), 100.0)
	var last := -1
	if bare_start:
		e.zone_start.append(0.0)
		e.zone_biome.append(TunnelSettings.BARE)
		e.zone_urban.append(0.0)
		at = mouth_r * 4.0 + settings.tunnel_radius()
		last = TunnelSettings.BARE
	while at < total or e.zone_start.is_empty():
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
