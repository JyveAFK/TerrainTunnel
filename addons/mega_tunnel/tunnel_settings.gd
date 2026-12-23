@tool
class_name TunnelSettings
extends Resource
## The recipe for the tunnel: seed, size and shape, the path, the terraces, the rock and
## the biomes. Everything that is generated comes only from these
## numbers and a world position, so the same seed always gives the same tunnel.
##
## Thread-safe after prepare(): worker threads only read it.

@export var seed: int = 1

@export_group("Tunnel")
## Sizes: small is the original tunnel (radius `base_radius`), extra large about four times
## it, the scale of the reference picture. The whole tunnel is one size from end to end.
enum Size { SMALL, MEDIUM, LARGE, EXTRA_LARGE }
@export var size: Size = Size.EXTRA_LARGE
## Radius (half the height) of a small tunnel (metres). Other sizes multiply it by 2, 3, 4.
@export var base_radius: float = 220.0
## The cross-section is wider than it is tall by this much (1 = round).
@export_range(1.0, 2.0) var width_stretch: float = 1.35
## Length of the tunnel (metres). Both ends are closed, unless an entrance opens one.
@export var tunnel_length: float = 24000.0
## Height of the river banks (metres). The tunnel never climbs or dips, so the river is level
## from end to end.
@export var base_height: float = 0.0
## Which way the tunnel heads (degrees round from -Z towards +X) when there is no entrance.
@export var heading_degrees: float = 0.0
## How far the tunnel swings left and right off its heading (degrees), and over how long a
## stretch (metres, for a small tunnel; bigger sizes swing over longer stretches). Bends are
## kept gentle for the tunnel's width whatever these say.
@export_range(0.0, 75.0) var meander_degrees: float = 32.0
@export var meander_length: float = 2600.0
## The flat floor sits this share of the radius below the tunnel's middle.
@export_range(0.1, 0.8) var floor_level: float = 0.5
## Rounding where the floor meets the wall (share of the radius), at entrance mouths.
@export_range(0.0, 0.5) var floor_corner: float = 0.14
## Metres between centreline points (the polyline the shape is measured from).
@export var bake_step: float = 16.0
## How smoothly the rock melts together round an entrance mouth (metres).
@export var junction_blend: float = 60.0

@export_group("River")
## Half-width of the river channel down the middle of the floor (metres, for a small tunnel;
## it grows with the size), its depth below the floor, and how far below the floor the
## water sits.
@export var channel_half_width: float = 20.0
@export var channel_depth: float = 7.0
@export var water_below_floor: float = 2.0
## In the pools biome the channel widens by this factor into pools and lagoons.
@export var pool_widening: float = 2.5

@export_group("Rock")
## Big lumps on the walls and ceiling (metres) and their size, for a small tunnel (both grow
## with the size).
@export var wall_noise_amount: float = 12.0
@export var wall_noise_scale: float = 170.0
## Horizontal strata ledges cut into the walls: depth (metres) and spacing.
@export var ledge_depth: float = 2.5
@export var ledge_spacing: float = 16.0
## Gentle lumps on the floor (metres), kept small so buildings sit flat.
@export var floor_noise_amount: float = 0.8

@export_group("Terraces")
## Terraces each side of the river for a small tunnel: how many (picked per side, between
## the two). Bigger sizes get proportionally more, so the steps stay about the same height.
@export_range(1, 10) var terrace_count_min: int = 3
@export_range(1, 10) var terrace_count_max: int = 6
## Height from the river banks to the top terrace, as a share of the radius.
@export_range(0.0, 0.9) var terrace_rise: float = 0.42
## Width of a plain riser between two terraces (metres): small = a sheer step.
@export var riser_width: float = 3.0
## Now and then a riser opens out into a ramp this wide (metres) for a road between levels.
@export var ramp_width: float = 55.0
@export_range(0.0, 1.0) var ramp_share: float = 0.18
## How much terrace widths and step heights vary (0 = even).
@export_range(0.0, 1.0) var terrace_variation: float = 0.6
## Roads along the front edge of terraces in towns, industry and farmland (metres wide).
@export var road_width: float = 9.0
## Terraces flatten out over this distance (metres, for a small tunnel) before an entrance
## mouth, to meet the rock collar there.
@export var terrace_taper: float = 160.0
## Metres between bridges over the river in towns and industry (about).
@export var bridge_spacing: float = 420.0

@export_group("Sections")
## Detail against speed. The tunnel is drawn in pieces this long (metres). Longer pieces
## mean fewer meshes and fewer joins, but each takes longer to rebuild when its detail
## changes (about in proportion).
@export var section_length: float = 64.0
## Metres between rings along the tunnel at full detail (doubles at each coarser level).
## Bigger = fewer faces, coarser close up.
@export var section_step: float = 2.0
## Metres between columns across the terraces at full detail (doubles at each level).
@export var section_across_step: float = 4.0
## Width of a column round the ceiling at full detail (metres, doubles at each level).
## 0 = automatic: the radius / 60 (about 15 m in an extra large tunnel), never finer than
## section_across_step.
@export var roof_column_size: float = 0.0
## Distance (metres) out to which pieces are drawn at full detail; each level out doubles it.
@export var section_lod_near: float = 110.0
## Coarsest level.
@export_range(1, 6) var section_lod_max: int = 4
## Pieces at the coarsest level are merged this many at a time into one mesh (fewer draw
## calls far away). 1 = no merging.
@export_range(1, 32) var far_merge: int = 8
## How far from an entrance mouth's collar the terraced mesh starts (metres).
@export var cut_margin: float = 25.0

@export_group("Biomes")
## Biomes come in zones along the tunnel, about this long (metres), blending over
## `biome_blend` metres.
@export var biome_zone_length: float = 1100.0
@export var biome_blend: float = 220.0
## How common each biome is (relative weights).
@export var weight_bare_rock: float = 1.0
@export var weight_residential: float = 1.4
@export var weight_industrial: float = 0.7
@export var weight_park: float = 0.9
@export var weight_farmland: float = 1.1
@export var weight_pools: float = 0.6

const BARE := 0
const RESIDENTIAL := 1
const INDUSTRIAL := 2
const PARK := 3
const FARMLAND := 4
const POOLS := 5
const BIOME_COUNT := 6
const BIOME_NAMES := ["bare rock", "residential", "industrial", "park", "farmland", "pools"]

var _wall_noise: FastNoiseLite
var _detail_noise: FastNoiseLite
var _prepared := false


## Builds the noises. Call once on the main thread before any worker reads the settings.
func prepare() -> void:
	_wall_noise = FastNoiseLite.new()
	_wall_noise.seed = seed * 7 + 11
	_wall_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_wall_noise.frequency = 1.0 / maxf(wall_noise_scale * size_scale(), 1.0)
	_wall_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_wall_noise.fractal_octaves = 2
	_detail_noise = FastNoiseLite.new()
	_detail_noise.seed = seed * 13 + 5
	_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail_noise.frequency = 1.0 / 23.0
	_detail_noise.fractal_octaves = 1
	_prepared = true


## A copy for one job to use alone. Godot counts the users of an object, a noise or an array on
## every script call, and threads sharing them queue up to change those counts. Cheap next to
## building a piece. Copies every variable, a subclass's too.
func thread_copy() -> TunnelSettings:
	var copy: TunnelSettings = get_script().new()
	for property: Dictionary in get_property_list():
		if not (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var value: Variant = get(property.name)
		if value is FastNoiseLite:
			value = value.duplicate()
		copy.set(property.name, value)
	return copy


func is_prepared() -> bool:
	return _prepared


func wall_noise(p: Vector3) -> float:
	return _wall_noise.get_noise_3dv(p)


func detail_noise(p: Vector3) -> float:
	return _detail_noise.get_noise_3dv(p)


## Most the rock surface moves from the plain tube shape (for safe culling bounds).
func max_displacement() -> float:
	return wall_amount() + ledge_depth + floor_noise_amount + 2.0


## 1, 2, 3 or 4 for small, medium, large, extra large.
func size_scale() -> float:
	return float(int(size) + 1)


## Radius (half the height) of the tunnel at its full size.
func tunnel_radius() -> float:
	return base_radius * size_scale()


## River half-width at this size.
func channel_width() -> float:
	return channel_half_width * size_scale()


## Size of the wall lumps at this size (metres).
func wall_amount() -> float:
	return wall_noise_amount * size_scale()


func biome_weight(b: int) -> float:
	match b:
		BARE: return weight_bare_rock
		RESIDENTIAL: return weight_residential
		INDUSTRIAL: return weight_industrial
		PARK: return weight_park
		FARMLAND: return weight_farmland
		POOLS: return weight_pools
	return 0.0


## Smooth 1D value noise in -1..1 from hashes, `x` in knots.
func vnoise(x: float, salt: int, id: int) -> float:
	var i := floori(x)
	var f := x - float(i)
	f = f * f * (3.0 - 2.0 * f)
	var a := h01(i, id & 0xFFFF, salt) * 2.0 - 1.0
	var b := h01(i + 1, id & 0xFFFF, salt) * 2.0 - 1.0
	return lerpf(a, b, f)


# ------------------------------------------------------------------ hashing

## A 24-bit hash of three integers and the seed (same on every platform and thread).
func hash3(a: int, b: int, c: int) -> int:
	var h := (a * 374761393 + b * 668265263 + c * 1274126177 + seed * 2246822519) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1103515245) & 0xFFFFFFFF
	h = ((h ^ (h >> 16)) * 1540483477) & 0xFFFFFFFF
	h = h ^ (h >> 15)
	return h >> 8


## 0 to 1 from three integers.
func h01(a: int, b: int, c: int) -> float:
	return float(hash3(a, b, c)) / 16777216.0
