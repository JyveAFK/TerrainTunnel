class_name TunnelFields
extends RefCounted
## The farmland field patchwork in GDScript, mirroring farm_field() in
## shaders/tunnel_fields.gdshaderinc (itself from SolarPunkGlider's farmland), so hedgerow
## trees and woods land where the shader draws them. Keep the two in step.

enum Kind { PASTURE, RAPESEED, HAY, PLOUGHED, YOUNG_CROP, MOWN, WOOD }
enum Edge { OPEN, HEDGE, TREES }

const _M := 0xFFFFFFFF

var column_width := 58.0
var row_min := 70.0
var row_max := 150.0
var split_share := 0.35
var tree_edge_share := 0.35
var hedge_share := 0.45
var wood_share := 0.05
var tree_strip := 3.5
var seed_mix := 0


func _init(p_seed: int) -> void:
	seed_mix = p_seed


func hash3(a: int, b: int, c: int) -> int:
	var h := (a * 374761393 + b * 668265263 + c * 1274126177 + seed_mix * 2246822519) & _M
	h = ((h ^ (h >> 13)) * 1103515245) & _M
	h = ((h ^ (h >> 16)) * 1540483477) & _M
	h = h ^ (h >> 15)
	return h >> 8


func h01(a: int, b: int, c: int) -> float:
	return float(hash3(a, b, c)) / 16777216.0


func _column_edge(i: int) -> float:
	return (float(i) + (h01(i, 0, 1) - 0.5) * 0.5) * column_width


func _row_edge(i: int, j: int, rh: float, off: float) -> float:
	return (float(j) + off + (h01(i, j, 4) - 0.5) * 0.5) * rh


func _edge_kind(r: float) -> int:
	if r < tree_edge_share:
		return Edge.TREES
	if r < tree_edge_share + hedge_share:
		return Edge.HEDGE
	return Edge.OPEN


## p = (metres across, metres along incl. the tunnel's offset). Returns Vector4(field kind,
## metres to the nearest edge, that edge's kind, shade).
func sample(p: Vector2) -> Vector4:
	var i := floori(p.x / column_width)
	if p.x < _column_edge(i):
		i -= 1
	elif p.x >= _column_edge(i + 1):
		i += 1
	var left := _column_edge(i)
	var right := _column_edge(i + 1)
	var rh := lerpf(row_min, row_max, h01(i, 0, 2))
	var off := h01(i, 0, 3)
	var j := floori(p.y / rh - off)
	if p.y < _row_edge(i, j, rh, off):
		j -= 1
	elif p.y >= _row_edge(i, j + 1, rh, off):
		j += 1
	var bottom := _row_edge(i, j, rh, off)
	var top := _row_edge(i, j + 1, rh, off)
	var left_kind := _edge_kind(h01(i, 0, 7))
	var right_kind := _edge_kind(h01(i + 1, 0, 7))
	var k := 0
	if h01(i, j, 5) < split_share:
		var mid := lerpf(left, right, 0.4 + 0.2 * h01(i, j, 6))
		var split_kind := _edge_kind(h01(i, j, 9))
		if p.x >= mid:
			k = 1
			left = mid
			left_kind = split_kind
		else:
			right = mid
			right_kind = split_kind
	var r := h01(i, j * 2 + k, 10)
	var kind := Kind.PASTURE
	if r < wood_share:
		kind = Kind.WOOD
	else:
		var t := (r - wood_share) / (1.0 - wood_share)
		if t < 0.42: kind = Kind.PASTURE
		elif t < 0.52: kind = Kind.RAPESEED
		elif t < 0.64: kind = Kind.HAY
		elif t < 0.74: kind = Kind.PLOUGHED
		elif t < 0.9: kind = Kind.YOUNG_CROP
		else: kind = Kind.MOWN
	var e := p.x - left
	var ek := left_kind
	if right - p.x < e:
		e = right - p.x
		ek = right_kind
	if p.y - bottom < e:
		e = p.y - bottom
		ek = _edge_kind(h01(i, j, 8))
	if top - p.y < e:
		e = top - p.y
		ek = _edge_kind(h01(i, j + 1, 8))
	return Vector4(float(kind), e, float(ek), h01(i, j * 2 + k, 11))


## A tree grows here as part of a tree-lined field edge (with a gap now and then).
func hedge_tree(p: Vector2, f: Vector4) -> bool:
	if int(f.z) != Edge.TREES or f.y > tree_strip:
		return false
	return h01(floori(p.x / 23.0), floori(p.y / 23.0), 12) > 0.22
