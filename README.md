# TerrainTunnel

A huge procedural cave tunnel for Godot 4.8, in GDScript and shaders: a giant rock tunnel,
wider than it is tall, with layered red and grey strata, a level river down the middle and
terraces climbing the walls on both sides, with roads, bridges, towns, industry, parks,
farmland and pools along it, and optional hand-placed skylight shafts through the ceiling.
It is one long tunnel that swings left and right but never climbs or dips, in one of four
sizes. Everything comes from a seed, so the same seed always gives the same tunnel.

Open the project and run `demo/demo.tscn` (inside the tunnel) or `demo/entrance_demo.tscn`
(a cliff with a tunnel mouth in it). Right mouse (or Tab) to look, WASD to fly, Q/E down/up,
Shift for speed, mouse wheel to change speed.

Made for Godot 4.8 (Forward+). No SDFGI: the light comes from your DirectionalLight and
WorldEnvironment, which the scripts never create or change (the demo scenes have a starting
set-up for you to tune).

## The pieces

| Node / resource | What it does |
| --- | --- |
| `TunnelWorld` (node) | Streams the tunnel around a target (the camera by default), on worker threads, plus the river and the props. Holds the material slots. |
| `TunnelSettings` (resource) | The recipe: seed, size and shape, path, terraces, sections, river, rock, biomes. |
| `TunnelEntrance` (node) | A way in from an existing scene: the tunnel starts at a mouth on a mountain or cliff, with a rock collar that folds into the host's surface. |
| `TunnelIslandEntrance` (node) | A `TunnelEntrance` that places itself on a FloatingIsland's underside and keeps the tunnel inside the island. |
| `TunnelShaft` (node) | A hand-placed skylight: one node makes the hole in the tunnel ceiling, the cutout in the ground above and the lined shaft between. |
| `TunnelPropSet` (resource) | Your own meshes for the buildings, trees and rocks (empty = the built-in placeholders). |

Lower level, for your own code: `TunnelNetwork` (makes the tunnel), `TunnelEdge` (the
tunnel: its `Curve3D`, centreline, radius, floor, river, biome zones and terraced stretch),
`TunnelProfile` (one cross-section), `TunnelSectionMesher` and `TunnelSections` (the terraced
tunnel body), `TunnelField` and `TunnelMesher` (the signed distance field and its mesh, only
round an entrance mouth), `TunnelWater`, `TunnelProps`.

## The tunnel (`TunnelNetwork`)

- **Size** (`size`): small, medium, large or extra large. Small has radius `base_radius`
  (220 m, its half-height); the others are 2, 3 and 4 times that, and the whole tunnel is one
  size from end to end. Extra large (radius 880 m, about 2.4 km wide) is about
  the scale of the reference picture. The river, the wall lumps and the number of terraces
  grow with the size, so steps stay about the same height; roads, buildings and trees don't.
- **Shape**: the cross-section is an oval, `width_stretch` (1.35) times wider than it is tall.
- **Path**: from the origin (or from an entrance's mouth) along `heading_degrees` for
  `tunnel_length` metres (24 km). It swings left and right off that heading by up to
  `meander_degrees` over about `meander_length` metres (times the size), never more than
  75 degrees, so it can never curl back across itself, and never tighter than about twice its
  half-width. It never climbs or dips: the river banks stay at `base_height` (or the mouth's
  floor) all the way.
- Both ends are closed with a flat end wall (`end_wall_material`), unless an entrance opens
  the start. `TunnelWorld.end_wall_scene` replaces the end walls with your own scene (see
  "Scenes at the ends" below).
- `TunnelEdge.curve` is the tunnel's `Curve3D` (level), handy for paths, rails or AI.
  `TunnelWorld.network.get_tunnel()` returns the tunnel.

## The shape: terraced sections

The tunnel is drawn as **terraced sections**: a heightfield laid in the tunnel's own space
(metres along by metres across) instead of a 3D field, so it is cheap and every terrace is
truly level.

- The cross-section (`TunnelProfile`) is the river channel at the bottom, then on each side
  `terrace_count_min` to `terrace_count_max` flat shelves (times the size) climbing the
  wall. Each step rises `terrace_rise` x the radius over all the shelves, with risers `riser_width` metres wide.
  Widths and heights vary per side and along the tunnel (`terrace_variation`).
- Some shelves get a road (`road_width`, painted by the rock shader with a kerb and dashes);
  every so often (`ramp_share`) a riser becomes a ramp (`ramp_width`) so the roads link up.
- The roof is an oval arch from the top shelf's foot over the top, with the wall lumps
  (`wall_noise_amount`) tapered to nothing at the feet so it always meets the terraces.
- The ends of the tunnel are flat end walls (`end_wall_material`, else the roof material).
- With an entrance, the tunnel's first stretch, round the mouth, is drawn from a **signed
  distance field** instead (a round tube with a flat floor, melted into the rock collar).
  The terraces ease flat and the oval eases round over `terrace_taper` metres to meet it, and
  a **rib** (a structural arch and floor plate, `rib_material`) covers the seam.
- Bridges cross the river every `bridge_spacing` metres or so in town and industrial zones.

### Skylights (`TunnelShaft`)

There are no random skylights. To add one, put a `TunnelShaft` where it should open at the top
(for example on a floating island's ground above the tunnel), set its `world`, `radius` and
`collar_width`, and call `refresh()` after moving it. That one node:

- cuts a round hole in the roof of the terraced section under it;
- lines the shaft with rock, with a structural collar round the top and the bottom;
- cuts the opening out of the host's ground: give the host's materials the cutout include
  (as for entrances, see below) and list them in the shaft's `host_materials`.

`TunnelWorld.add_shaft()`, `remove_shaft()` and `get_ceiling_height(p)` are there for your own code.

## Streaming (`TunnelWorld`)

**Sections** (`TunnelSections`): the tunnel is cut into `section_length` (64 m) pieces, and
each piece into five parts: per side, the river and lower terraces, and the upper terraces;
then the ceiling. Each part's level of detail goes by its own distance from the camera:
step `section_step` (2 m) out to `section_lod_near` (110 m), doubling at each further
doubling of distance, up to `section_lod_max`. So the ground under you is fine while the far
bank and the ceiling, hundreds of metres away, are coarse. Parts are built on worker
threads, missing ones first, then by distance and by how near they are to the view
direction; the order is sorted again when you move `reselect_distance` or turn more than 15
degrees. Collision is added at the finest level when `collision` is on.

Finished meshes are added at most `sections_per_frame` (8) a frame on `TunnelWorld`, so a
burst of finished parts doesn't stall a frame while you move. Far away, where every part of
a piece is at the coarsest level, `far_merge` (8) pieces are merged into one mesh per
material (a block), so the far tunnel is a few dozen draw calls instead of hundreds (the
stream test: 742 parts on screen drawn as 235 meshes). A block is replaced by its parts again
as you come near. Parts a block is about to draw aren't built on their own first. 1 = no
merging.

Pieces you leave are kept for when you come back (`cache_sections`, on by default), up to
`cache_memory_mb` (100): their meshes show again at once instead of being rebuilt. The longest
unused are dropped first, and moving a shaft or entrance or calling `regenerate()` empties the
cache. `get_stats()` has `sections_cached`, `section_cache_mb` and `sections_reused`.

**Holding the frame rate** (`target_fps`: Off, 30 or 60, default 60). When frames come late
while the tunnel is building, fewer pieces are built at once and finished ones are added less
often; when frames are on time again it speeds back up. At least one builder always runs, so
detail keeps coming, only later. The first load always runs at full speed.

- It protects the frame rate, it does not cap it. For a steady 30, set `target_fps` to 30 and
  `Engine.max_fps` to 30.
- If your game misses the target even with nothing building, only frames worse than that count.
- `max_jobs` is still the most built at once. The HUD shows the current number and the late
  frames so far (`get_builder_limit()`, `get_late_frame_count()`).

**Changing detail smoothly** (`swap_style`, default Off). How a piece gives way to one at another
level of detail, over `swap_seconds` (0.5). Set it before the tunnel starts, or call `regenerate()`.

- **Off**: in one step.
- **Ease**: the old shape moves into the new one and the shading follows. Pieces take
  about twice as long to build and hold about half as much data again.
- **Fade**: the old piece dissolves into the new pixel by pixel. Both are drawn while it lasts, and
  the rock shader can then discard pixels, which slows all drawing of the rock a little.

It works on the terraced sections, not on the chunks round an entrance mouth. Painted ground
(roads, biomes) is not eased, only shape and shading. Pieces that jump three or more levels at
once ease the last two. Your own roof or floor shader can join in: see the top of
`shaders/tunnel_swap.gdshaderinc`; other materials change in one step.

**Performance against looks** (all on `TunnelSettings`, group "Sections"; every one is safe
to change and call `regenerate()`):

| Setting | Default | What it trades |
| --- | --- | --- |
| `section_length` | 64 m | Length of a piece along the tunnel. Longer = fewer meshes and draw calls, but each takes longer to build and detail changes in bigger steps. |
| `section_step` | 2 m | Spacing of the rings along the tunnel at full detail (doubles per level). |
| `section_across_step` | 4 m | Spacing of the columns across the terraces at full detail (doubles per level). 6 or 8 = a coarser, much cheaper full detail. |
| `roof_column_size` | 0 (auto) | Width of the ceiling's columns round the arch at full detail; 0 = radius / 60 (about 15 m extra large, 4 m small). Never finer than `section_across_step`. |
| `section_lod_near` | 110 m | Full detail out to this distance, halving at each doubling. |
| `section_lod_max` | 4 | Coarsest level. |
| `far_merge` | 8 | Pieces merged per far block (1 = off). |

Pieces now shade as one surface: each piece's normals are worked out with one more ring
beyond each end, so neighbouring pieces agree at the join and there is no vertical seam.

**SDF chunks** (only round an entrance mouth), modelled on NoiseTerrain's cell streaming,
in 3D:

- Chunks are cubes: level 0 is `root_size` (1024 m) and each level halves it, down to `max_lod`
  (5, so 32 m). Every chunk has the same grid (`chunk_resolution`, 16 cells a side), so the
  finest cell is 2 m. A chunk splits into eight when the target is nearer than its size times
  `lod_distance`, out to `view_distance`.
- Only chunks the cave surface passes through, and not wholly inside a terraced stretch, are
  made (tested at the chunk's centre, cached).
- Chunks are built on worker threads (`max_jobs`, 0 = CPU threads - 2, 1 to 6, shared with the sections) and added a few a
  frame (`chunks_per_frame`). Holes go first, then chunks that can replace the one on screen
  straight away, by distance with the view direction counted in. A coarse chunk refines one
  level at a time (its eight children), so detail follows a moving camera. Above
  `full_detail_speed` (30 m/s) the finest level is skipped, one more per doubling of speed.
  `use_threads` off builds on the main thread within
  `main_thread_budget_ms`.
- An old chunk stays on screen until every wanted chunk overlapping it is built, then they swap
  in the same frame: no holes, no double draws. Chunks nobody wants any more are freed, except
  the nearest `keep_chunks`, kept hidden for when you turn back.
- Meshing is surface nets: a vertex in each grid cell the surface crosses, quads across each
  crossed grid edge. Blocks of the grid far from the surface are skipped. Each chunk's grid
  reaches one cell past its edges, so where a fine chunk meets a coarse one their surfaces
  cross instead of leaving a crack.
- `progress(done, total)` is sent as chunks arrive. `is_loading()`, `get_chunk_count()`,
  `get_pending_count()`, `get_stats()` for loading screens and tools.
- `get_distance(p)`, `get_floor_height(p)`, `describe(p)` (how far along and across, which
  terrace, height above the floor, biome) and `find_start()` for your own code. `collision`
  adds trimesh collision on the finest chunks.

## Biomes and props

Biomes come in zones along the tunnel (`biome_zone_length`, longer in bigger tunnels,
blending over `biome_blend` metres), picked from the seed with the `weight_*` values:
residential, industrial, park, bare rock, farmland and pools. Behind an entrance the first
stretch is bare rock.

| Biome | Ground (rock shader) | Props |
| --- | --- | --- |
| Residential | paving, roads along terraces, ramps between | Downhill Surf's placeholder buildings: tall blocks low down, houses above, cottages at the top, facing the river; windows glow; lamps along roads |
| Industrial | concrete slabs | warehouses with saw-tooth roofs, tank farms, chimney stacks |
| Park | grass | clumps of trees, bushes, lamps |
| Farmland | SolarPunkGlider's field patchwork (crops, hedges, tree-lined edges, woods), laid out along the tunnel | hedgerow trees and woods where the fields say so, farmsteads (SolarPunkGlider's farmhouse, barn, silo, shed) |
| Pools | wet mud and stone; the river widens into pools (`pool_widening`) | reeds round the water, rocks, a few trees |
| Bare rock | rubble | boulders, stalagmite spires |

Props are placed in 200 m tiles along the terraced stretches within `prop_distance`, on worker
threads, as one `MultiMeshInstance3D` per mesh per tile with visibility ranges (bushes, lamps
and reeds, drawn only close by, are also split into 300 m strips across). Props go on
the terraces: in towns, tall blocks on the low shelves by the river, houses higher up and
cottages on the top shelves, with lamps along the roads; industry and parks spread over the
shelves the same way. Every prop is checked against the cross-section: it must fit on one
shelf, keep off the road, and have headroom under the roof. Use `prop_set` (a
`TunnelPropSet`) for your own meshes.

`prop_shadows` is off by default: most of the triangles drawn would be for prop shadows, and
those only show where sunlight gets in. Turn it on if you want buildings and trees under a
skylight or by an entrance to cast them; it can be switched while running.

**River**: the water is NoiseTerrain's water shader, on a level ribbon down the channel (in
256 m tiles near the target).

## Materials and look

Every material can be swapped on the `TunnelWorld` (group "Materials"); empty slots use the
built-in ones:

| Slot | What it covers | Built-in |
| --- | --- | --- |
| `roof_material` | ceiling and upper walls, end walls, the rock round an entrance mouth, skylight shaft linings | strata shader |
| `floor_material` | river bed, banks, terraces and the steps between them | strata on the steps, each biome's ground on the terraces |
| `water_material` | the river | NoiseTerrain's water |
| `greenery_material` | trees, bushes, reeds | vertex-colour prop shader |
| `structure_material` | buildings, rocks, lamps, bridges | vertex-colour prop shader |
| `rib_material` | ribs at an entrance mouth, skylight collars | concrete grey |
| `end_wall_material` | the flat walls closing the tunnel's ends (planar UVs, metres across and down) | the roof material |

The farmland patchwork, grass, paving and roads are painted by the built-in floor shader, so
a floor material of your own replaces those too.

`shaders/tunnel_rock.gdshader`: horizontal strata in five colours (deep red, rust, grey, cream,
dark), warped (`strata_warp`) and dipping (`strata_tilt`), with thin sub-layers, a dark seam at
the base of each layer, soot on the ceiling, grain and bumps. The floor takes the biome's
ground. All colours are uniforms. Group "unwrap": `use_unwrap` samples the grain and bumps
with the walls' UVs instead of triplanar (one texture read instead of three; the `rock_unwrap`
checkbox on `TunnelWorld` switches this for the built-in material);
`strata_follow_unwrap` runs the layers round the section instead of by world height;
`rock_texture` (+ `rock_texture_strength`, `rock_texture_tiling` in metres, `rock_normal`,
`rock_normal_strength`) lays your own tiling rock texture over the walls. To change these on
the built-in material, use `TunnelWorld.get_roof_material()` (or assign your own
ShaderMaterial with this shader to the slots).

**UV unwrap.** The terraced sections are fully unwrapped, so you don't need a triplanar
shader:

- `UV.x` = metres along the tunnel (continuous from piece to piece).
- `UV.y` = metres round the cross-section, measured along the surface: 0 in the middle of the
  river bed, negative to the left, positive to the right, running out over the banks, along
  every shelf and up every riser, then up the right wall, over the ceiling and down to the
  left wall's foot. It comes from the profile, not the mesh, so it is the same at every level
  of detail and on both sides of every join.
- `CUSTOM1.x` = metres across from the middle (straight, not along the surface).
- The end walls have their own planar UVs (`UV` = metres across, metres down, seen from
  inside), which is why they have their own material slot.
- The SDF chunks round an entrance mouth keep the old layout (UV = along, across) and have no
  CUSTOM0, so the built-in shader keeps them triplanar.

Your own roof or floor shader gets this vertex data: COLOR = residential, industrial, park,
farmland weights; UV as above; UV2 = pools weight, metres above the floor; on terraced
sections CUSTOM0 = metres from the shelf front, road, ramp, 1 and CUSTOM1 = metres across, 0.

## Entrances (`TunnelEntrance`)

Put a `TunnelEntrance` node where the mouth should be, on a mountain side or cliff: origin in the
middle of the mouth, -Z pointing into the rock. Set its `world` and `mouth_radius`. The tunnel
then starts there: straight in for a few mouth radii, level with the mouth's floor, widening
to its full size, then on for `tunnel_length` (0 = the settings' `tunnel_length`) to a closed
end. There is one tunnel, so one entrance (a second one is ignored with a warning).

Round the mouth it adds a rock collar: a gentle bulge out of the host's surface that dives back
under it at about twice the mouth radius, so the join between the host and the tunnel is hidden
inside the host and the mouth's lip is rounded. The host must hide its own surface over the
mouth: include `shaders/tunnel_cutout.gdshaderinc` in its shader, call `tunnel_cut()` in
`fragment()` and `discard` when it says so (see the comment at the top of the include and
`demo/host_rock.gdshader`), and list its materials in the entrance's `host_materials`.

The tunnel must not poke out of the host: pick a size and length that fit (the entrance demo
uses a small tunnel, 8 km long, under a 500 m plateau).

### Scenes at the mouth and the ends

**Entrance gate** (`TunnelEntrance.gate_scene`): your gate, iris or airlock. The mouth is
always open; this scene is put in it as a child of the entrance. Make it with:

- origin in the middle of the mouth (the entrance node's origin),
- -Z pointing into the tunnel, +Z out, +Y up,
- the mouth round, radius `mouth_radius`, its floor (the river and bank level) at
  y = -`mouth_radius` x `floor_level` (0.5 by default, so 30 m below the origin for a 60 m
  mouth).

`gate_offset` moves it that many metres into the tunnel. `gate_scale_to_mouth` scales it by
`mouth_radius`, for a scene made for a mouth of radius 1. If the scene's root has a method
`fit_tunnel(half_width: float, half_height: float, floor_y: float)` it is called after
placing, with the mouth radius twice and that floor height (in the scene's own units).

**End wall** (`TunnelWorld.end_wall_scene`): replaces the generated end walls (the far end,
and the start when there is no entrance) with your scene: a structure, or an opening to the
other side of the island. Same convention, at the very end of the tunnel:

- origin on the centreline at the end (half the height above the bank level, give or take),
- +Z pointing out of the tunnel (away from the inside), +Y up, 1 unit = 1 metre,
- `fit_tunnel(half_width, half_height, floor_y)` is called if present, with the tunnel's
  half-width there, its radius (half the height) and the bank level below the origin
  (negative), so the scene can size itself to the oval.

The terraces and ceiling stop flat at the end, so the scene should cover the cross-section
(an oval `2 x half_width` wide, `2 x half_height` tall, its middle at the origin; the floor is
cut off at `floor_y`).

### Entrances in floating islands

`TunnelIslandEntrance` (in `addons/mega_tunnel/integrations/`) does the placing for an island
from the FloatingIslands addon (https://github.com/JyveAFK/FloatingIslands):

1. Copy `addons/mega_tunnel` into the FloatingIslands project (or both addons into yours).
2. Add a `TunnelWorld` and a `TunnelIslandEntrance`; set the entrance's `world` and `island`
   (the FloatingIsland node), `angle_degrees` (which side), `inset` (metres in from the edge:
   the underside is thin at the rim and thick further in) and `mouth_radius`.
3. With `set_up_network` on, it also keeps the tunnel inside the island's belly: the length
   stops well short of the far side, the swing is kept small, and if the chosen size is too
   tall for the belly its `base_radius` is scaled down to fit.
4. Cut the mouth out of the island's rock. In FloatingIslands' `shaders/island_rock.gdshader`
   add, at the top:

   ```glsl
   #include "res://addons/mega_tunnel/shaders/tunnel_cutout.gdshaderinc"
   varying vec3 tunnel_world_pos;
   ```

   in `vertex()`: `tunnel_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;`
   and first thing in `fragment()`: `if (tunnel_cut(tunnel_world_pos)) { discard; }`
   Then set the island's `side_material` and `bottom_material` to materials using that shader
   and list them in the entrance's `host_materials` (or the world's `cutout_materials`).

The collar is flat, so it fits best where the underside is not too curved: a bigger `inset`
puts the mouth where the belly is steeper and thicker; `keep_level` turns the mouth from facing
along the slope (0) to facing straight out sideways (1).

## Checking it on your machine

There is no CI: these print numbers to send back.

```
godot --headless --path . --import
godot --headless --path . -s tools/check_scripts.gd     # every script compiles
godot --headless --path . -s tools/bench_field.gd       # section build times (-- --size=0..3)
godot --headless --path . -s tools/stream_test.gd -- --speed=60 --seconds=20   # first load, then a flight
godot --headless --path . -s tools/cache_test.gd        # there and back, with the piece cache off and on
godot --headless --fixed-fps 60 --path . -s tools/swap_test.gd   # changes of detail: Off against Ease and Fade
godot --headless --path . -s tools/frame_rate_test.gd   # late frames with target_fps off and on
godot --path . -s tools/screenshot.gd                   # test shots to user://shots (--noprops, --shaft, --only=name,...)
godot --headless --path . -s tools/build_demo.gd        # rebuild the demo scenes
```

## Credits

- Chunk streaming modelled on NoiseTerrain (https://github.com/JyveAFK/NoisyTerrain); the water
  shader is NoiseTerrain's.
- Town buildings, trees, bushes and rocks: Downhill Surf's placeholders
  (https://github.com/JyveAFK/downhillsurf), copied as `placeholders/town_placeholders.gd`.
- Fields and farm buildings: SolarPunkGlider (https://github.com/JyveAFK/SolarPunkGlider),
  copied as `placeholders/farm_placeholders.gd` and `shaders/tunnel_fields.gdshaderinc`.
- The fly camera is the NoiseTerrain demo's.
