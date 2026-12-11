# TerrainTunnel

Huge procedural cave tunnels for Godot 4.8, in GDScript and shaders: a giant cylindrical rock
tunnel with layered red and grey strata, a river down the middle and terraces climbing the
walls on both sides, with roads, bridges, towns, industry, parks, farmland and pools along it,
and optional hand-placed skylight shafts through the ceiling.
The network weaves on for ever, forks, loops back on itself and sends narrower side tunnels
off to dead ends. Everything comes from a seed, so the same seed always gives the same tunnels.

Open the project and run `demo/demo.tscn` (inside the network) or `demo/entrance_demo.tscn`
(a cliff with a tunnel mouth in it). Right mouse (or Tab) to look, WASD to fly, Q/E down/up,
Shift for speed, mouse wheel to change speed.

Made for Godot 4.8 (Forward+). No SDFGI: the light comes from your DirectionalLight and
WorldEnvironment, which the scripts never create or change (the demo scenes have a starting
set-up for you to tune).

## The pieces

| Node / resource | What it does |
| --- | --- |
| `TunnelWorld` (node) | Streams the rock in chunks around a target (the camera by default), on worker threads, plus the river and the props. |
| `TunnelSettings` (resource) | The recipe: seed, network layout, tunnel size and shape, terraces, sections, river, rock, biomes. |
| `TunnelEntrance` (node) | A way in from an existing scene: a tunnel from a mouth on a mountain or cliff into the network, with a rock collar that folds into the host's surface. |
| `TunnelIslandEntrance` (node) | A `TunnelEntrance` that places itself on a FloatingIsland's underside and keeps the network inside the island. |
| `TunnelShaft` (node) | A hand-placed skylight: one node makes the hole in the tunnel ceiling, the cutout in the ground above and the lined shaft between. |
| `TunnelPropSet` (resource) | Your own meshes for the buildings, trees and rocks (empty = the built-in placeholders). |

Lower level, for your own code: `TunnelNetwork` (the graph), `TunnelEdge` (one tunnel: its
`Curve3D`, centreline, radius, floor, river, biome zones and terraced stretches),
`TunnelProfile` (one cross-section), `TunnelSectionMesher` and `TunnelSections` (the terraced
tunnel body), `TunnelField` (the signed distance field for junctions), `TunnelMesher` (field to
mesh), `TunnelWater`, `TunnelProps`.

## The network (`TunnelNetwork`)

- The world is split into square regions (`region_size`, 3200 m). Each has one junction node,
  jittered (`node_jitter`) and at its own height (`base_height` give or take `height_range`).
- Neighbouring nodes link east and south (`link_chance`), now and then diagonally across a
  region (`diagonal_chance`). A node left with no link reaches out to a neighbour, so there are
  no lone caverns; above a link chance of about 0.5 the whole network stays connected.
- Each link is a tunnel: a `Curve3D` through control points pushed sideways by a few smooth
  waves (`meander`) and up and down (`vertical_weave`), baked to a polyline every `bake_step`
  metres. If a bend comes out tighter than 1.5 tunnel radii, the weave is calmed until it isn't.
- The radius eases from one node's size to the other's and swells and narrows in between
  (`radius_variation`). Nodes become caverns `chamber_scale` times wider, with a pool in the middle.
- Side tunnels (`side_tunnels_max`, `side_tunnel_chance`) branch off main tunnels, narrower
  (`side_radius_min`/`max` of the main radius), floor level with the main floor, and end in a
  rounded dead end after `side_length_min` to `side_length_max` metres.
- Regions are made around the target as needed and dropped when far away. Each region comes
  only from the seed and its grid position, so the network is endless.
- `extent_radius` (0 = endless) keeps every node within that distance of `extent_centre`, for a
  network that must stay inside something (a floating island).
- `TunnelEdge.curve` is the `Curve3D` of each tunnel, handy for paths, rails or AI.
  `TunnelWorld.network.all_edges()` lists the tunnels currently made.

## The shape: terraced sections plus SDF joins

Most of each tunnel is a **terraced section**: a heightfield laid in the tunnel's own space
(metres along by metres across) instead of a 3D field, so it is cheap and every terrace is
truly level.

- The cross-section (`TunnelProfile`) is the river channel at the bottom, then on each side
  `terrace_count_min` to `terrace_count_max` flat shelves climbing the wall. Each step rises
  `terrace_rise` x the radius over all the shelves, with risers `riser_width` metres wide.
  Widths and heights vary per side and along the tunnel (`terrace_variation`).
- Some shelves get a road (`road_width`, painted by the rock shader with a kerb and dashes);
  every so often (`ramp_share`) a riser becomes a ramp (`ramp_width`) so the roads link up.
- The roof is an arch from the top shelf's foot over the top, with the wall lumps
  (`wall_noise_amount`) tapered to nothing at the feet so it always meets the terraces.
- Near the end of a terraced stretch the terraces ease flat over `terrace_taper` metres.
- A terraced stretch stops short of junction caverns, side-tunnel branches, entrance mouths
  and dead ends (`cut_margin`). There the old **signed distance field** takes over (circle plus
  flat floor, smooth-min blending of tunnels, caverns and mouths), only inside those patches.
  The SDF patch overlaps the section by about a metre, and a **rib** (a structural arch and
  floor plate, `rib_material` on the TunnelWorld) is laid over the seam to hide it.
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

**Sections** (`TunnelSections`): each terraced stretch is cut into `section_length` (64 m)
pieces. A piece's level of detail goes by its distance from the camera: step `section_step`
(2 m) out to `section_lod_near` (110 m), doubling at each further doubling of distance, up to
`section_lod_max`. Pieces are built on worker threads, missing pieces first, then by distance
and by how near they are to the view direction; the order is sorted again when you move
`reselect_distance` or turn more than 15 degrees. In the sandbox a piece takes about 20 ms at
full detail and 1 to 3 ms when coarser, against 15 to 130 ms for an SDF chunk. Collision is added at the finest level when `collision`
is on.

**SDF chunks** (only round junctions, branches and mouths), modelled on NoiseTerrain's cell
streaming, in 3D:

- Chunks are cubes: level 0 is `root_size` (1024 m) and each level halves it, down to `max_lod`
  (5, so 32 m). Every chunk has the same grid (`chunk_resolution`, 16 cells a side), so the
  finest cell is 2 m. A chunk splits into eight when the target is nearer than its size times
  `lod_distance`, out to `view_distance`.
- Only chunks the cave surface passes through, and not wholly inside a terraced stretch, are
  made (tested at the chunk's centre, cached).
- Chunks are built on worker threads (`max_jobs`, 0 = CPU threads - 2, 1 to 6) and added a few a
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
- `get_distance(p)`, `get_floor_height(p)`, `describe(p)` (which tunnel, how far along and
  across, height above the floor, biome) and `find_start()` for your own code. `collision` adds
  trimesh collision on the finest chunks.

## Biomes and props

Biomes come in zones along each tunnel (`biome_zone_length`, blending over `biome_blend`
metres), picked from the seed with the `weight_*` values: residential, industrial, park, bare
rock, farmland and pools. Side tunnels lean towards bare rock, pools and farmland; entrance
tunnels start bare.

| Biome | Ground (rock shader) | Props |
| --- | --- | --- |
| Residential | paving, roads along terraces, ramps between | Downhill Surf's placeholder buildings: tall blocks low down, houses above, cottages at the top, facing the river; windows glow; lamps along roads |
| Industrial | concrete slabs | warehouses with saw-tooth roofs, tank farms, chimney stacks |
| Park | grass | clumps of trees, bushes, lamps |
| Farmland | SolarPunkGlider's field patchwork (crops, hedges, tree-lined edges, woods), laid out along the tunnel | hedgerow trees and woods where the fields say so, farmsteads (SolarPunkGlider's farmhouse, barn, silo, shed) |
| Pools | wet mud and stone; the river widens into pools (`pool_widening`) | reeds round the water, rocks, a few trees |
| Bare rock | rubble | boulders, stalagmite spires |

Props are placed in 200 m tiles along the terraced stretches within `prop_distance`, on worker
threads, as one `MultiMeshInstance3D` per mesh per tile with visibility ranges. Props go on
the terraces: in towns, tall blocks on the low shelves by the river, houses higher up and
cottages on the top shelves, with lamps along the roads; industry and parks spread over the
shelves the same way. Every prop is checked against the cross-section: it must fit on one
shelf, keep off the road, and have headroom under the roof. The tunnel's
twists hide most of the rest. Use `prop_set` (a `TunnelPropSet`) for your own meshes.

**River**: the water is NoiseTerrain's water shader, on a ribbon down each tunnel's channel (in
256 m tiles near the target) and a round pool in each cavern.

## Look

`shaders/tunnel_rock.gdshader`: horizontal strata in five colours (deep red, rust, grey, cream,
dark), warped (`strata_warp`) and dipping (`strata_tilt`), with thin sub-layers, a dark seam at
the base of each layer, soot on the ceiling, triplanar grain and bumps (no UV seams). The floor
takes the biome's ground. All colours are uniforms; set `rock_material` on the TunnelWorld to use
your own (vertex data: COLOR = residential, industrial, park, farmland weights; UV = metres along
the tunnel, metres across; UV2 = pools weight, metres above the floor; on terraced sections
CUSTOM0 = metres from the shelf front, road, ramp, 1).

## Entrances (`TunnelEntrance`)

Put a `TunnelEntrance` node where the mouth should be, on a mountain side or cliff: origin in the
middle of the mouth, -Z pointing into the rock. Set its `world` and `mouth_radius`. It adds a
tunnel that runs straight in for a few radii, then weaves to the nearest junction of the network
within `connect_distance` (widening to the network's size), or ends in a dead end after
`tunnel_length` if there is none.

Round the mouth it adds a rock collar: a gentle bulge out of the host's surface that dives back
under it at about twice the mouth radius, so the join between the host and the tunnel is hidden
inside the host and the mouth's lip is rounded. The host must hide its own surface over the
mouth: include `shaders/tunnel_cutout.gdshaderinc` in its shader, call `tunnel_cut()` in
`fragment()` and `discard` when it says so (see the comment at the top of the include and
`demo/host_rock.gdshader`), and list its materials in the entrance's `host_materials`.

The network itself must not poke out of the host: keep it inside with `extent_radius` (the
entrance demo keeps every node behind the cliff) and the heights (`base_height`).

### Entrances in floating islands

`TunnelIslandEntrance` (in `addons/mega_tunnel/integrations/`) does the placing for an island
from the FloatingIslands addon (https://github.com/JyveAFK/FloatingIslands):

1. Copy `addons/mega_tunnel` into the FloatingIslands project (or both addons into yours).
2. Add a `TunnelWorld` and a `TunnelIslandEntrance`; set the entrance's `world` and `island`
   (the FloatingIsland node), `angle_degrees` (which side), `inset` (metres in from the edge:
   the underside is thin at the rim and thick further in) and `mouth_radius`.
3. With `set_up_network` on, it also sets the world's settings to keep the network inside the
   island's belly: nodes within half the island's radius, about 40% of the way down, tunnels
   sized to fit.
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
godot --headless --path . -s tools/bench_field.gd       # field speed and one chunk build
godot --headless --path . -s tools/stream_test.gd -- --speed=60 --seconds=20   # first load, then a flight
godot --path . -s tools/screenshot.gd                   # test shots to user://shots (--noprops, --only=name,...)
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
