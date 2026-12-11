@tool
class_name TunnelSettings
extends Resource
## The recipe for the tunnel network: seed, layout, size and shape of the tunnels, the
## terraces, the rock and the biomes. Everything that is generated comes only from these
## numbers and a world position, so the same seed always gives the same tunnels.
##
## Thread-safe after prepare(): worker threads only read it.

@export var seed: int = 1

@export_group("Network layout")
## The world is split into square regions this wide (metres, in x and z). Each region holds
## one junction node; nodes link to their neighbours with tunnels.
@export var region_size: float = 3200.0
## How far a node may wander from its region's centre (share of region_size).
@export_range(0.0, 0.45) var node_jitter: float = 0.3
## Chance that two neighbouring nodes are linked. About 0.5 and over keeps the network one
## big connected maze (every node always gets at least one link).
@export_range(0.0, 1.0) var link_chance: float = 0.62
## Chance of a diagonal link across a region (makes loops and odd angles).
@export_range(0.0, 1.0) var diagonal_chance: float = 0.22
## Height of the network (metres). Nodes wander up and down around it by `height_range`.
@export var base_height: float = 0.0
@export var height_range: float = 90.0
## 0 = endless. Otherwise only nodes within this many metres (x, z) of `extent_centre` exist,
## so the whole network stays inside, say, a floating island.
@export var extent_radius: float = 0.0
@export var extent_centre: Vector2 = Vector2.ZERO

@export_group("Tunnel shape")
## Radius of the main tunnels (metres) and how much it swells and narrows along them.
@export var main_radius: float = 220.0
@export_range(0.0, 0.5) var radius_variation: float = 0.2
## How far tunnels weave sideways, as a share of their length. Kept gentle enough that a bend
## is never tighter than about 1.5 tunnel radii.
@export_range(0.0, 0.3) var meander: float = 0.14
## Up and down weave along a tunnel (metres).
@export var vertical_weave: float = 18.0
## Junction caverns are this much wider than the tunnels meeting there.
@export_range(1.0, 2.0) var chamber_scale: float = 1.3
## How smoothly tunnels melt into each other at forks and junctions (metres).
@export var junction_blend: float = 60.0
## The flat floor sits this share of the radius below the tunnel's middle (0.5 = a floor
## about 1.7 radii wide).
@export_range(0.1, 0.8) var floor_level: float = 0.5
## Rounding where the floor meets the wall (share of the radius).
@export_range(0.0, 0.5) var floor_corner: float = 0.14
## Metres between centreline points (the polyline the shape is measured from).
@export var bake_step: float = 16.0

@export_group("Side tunnels")
## Side tunnels branching off each main tunnel (up to this many) and their chance each.
@export_range(0, 4) var side_tunnels_max: int = 2
@export_range(0.0, 1.0) var side_tunnel_chance: float = 0.55
## Side tunnel radius as a share of the main radius (picked between the two).
@export var side_radius_min: float = 0.28
@export var side_radius_max: float = 0.45
## Side tunnel length range (metres). They end in a rounded dead end.
@export var side_length_min: float = 600.0
@export var side_length_max: float = 1600.0

@export_group("River")
## Half-width of the river channel down the middle of the floor (metres), its depth below
## the floor, and how far below the floor the water sits.
@export var channel_half_width: float = 20.0
@export var channel_depth: float = 7.0
@export var water_below_floor: float = 2.0
## In the pools biome the channel widens by this factor into pools and lagoons.
@export var pool_widening: float = 2.5

@export_group("Rock")
## Big lumps on the walls and ceiling (metres) and their size.
@export var wall_noise_amount: float = 12.0
@export var wall_noise_scale: float = 170.0
## Horizontal strata ledges cut into the walls: depth (metres) and spacing.
@export var ledge_depth: float = 2.5
@export var ledge_spacing: float = 16.0
## Gentle lumps on the floor (metres), kept small so buildings sit flat.
@export var floor_noise_amount: float = 0.8

@export_group("Terraces")
## Terraces each side of the river: how many (picked per tunnel and side, between the two).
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
## Terraces flatten out over this distance (metres) before a fork, join or entrance, to meet
## the junction caverns there.
@export var terrace_taper: float = 160.0
## Metres between bridges over the river in towns and industry (about).
@export var bridge_spacing: float = 420.0

@export_group("Sections")
## Tunnels are drawn in sections this long (metres), each at its own level of detail.
@export var section_length: float = 64.0
## Finest step along a tunnel (metres) and round the ceiling; doubles each level.
@export var section_step: float = 2.0
## Distance (metres) out to which sections are drawn at the finest step; each level out
## doubles it.
@export var section_lod_near: float = 110.0
## Coarsest level.
@export_range(1, 6) var section_lod_max: int = 4
## How far into a junction cavern the tunnel's own mesh stops (metres past the cavern wall).
@export var cut_margin: float = 25.0

@export_group("Biomes")
## Biomes come in zones along each tunnel, about this long (metres), blending over
## `biome_blend` metres.
@export var biome_zone_length: float = 1100.0
@export var biome_blend: float = 220.0
## How common each biome is on main tunnels (relative weights).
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
	_wall_noise.frequency = 1.0 / maxf(wall_noise_scale, 1.0)
	_wall_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_wall_noise.fractal_octaves = 2
	_detail_noise = FastNoiseLite.new()
	_detail_noise.seed = seed * 13 + 5
	_detail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_detail_noise.frequency = 1.0 / 23.0
	_detail_noise.fractal_octaves = 1
	_prepared = true


func is_prepared() -> bool:
	return _prepared


func wall_noise(p: Vector3) -> float:
	return _wall_noise.get_noise_3dv(p)


func detail_noise(p: Vector3) -> float:
	return _detail_noise.get_noise_3dv(p)


## Most the rock surface moves from the plain tube shape (for safe culling bounds).
func max_displacement() -> float:
	return wall_noise_amount + ledge_depth + floor_noise_amount + 2.0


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
