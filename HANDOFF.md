# TerrainTunnel: handoff notes

For whoever continues this project (person or AI). Read with `README.md`, which explains how
to use the nodes. This file covers the goal, how the code works, what has been checked, and
what is left.

## Goal

A procedurally generated mega-tunnel for Godot 4.8 (GDScript and shaders), after a reference
image: a huge cylindrical rock tunnel with layered red and grey strata, a flattened valley floor
with a river down the middle, buildings and fields on the lower half, light shafts from the
ceiling. Long and weaving over long distances (at first with forks, connections and side
tunnels; since 11 December 2026 a single tunnel), and biomes along it (residential, industrial, parks, bare rock, farmland, pools).

The owner's decisions (December 2026):

1. Network (revised 11 December 2026): ONE tunnel, no forks, joins, junctions or side tunnels
   (they were slow and drew tunnels inside each other). It swings left and right but never
   climbs or dips, so the river is level. Sizes small/medium/large/extra large (x1..x4 of a
   220 m radius; extra large is about the reference picture's scale), one size for the whole
   tunnel; the section is a wider-than-tall oval. An entrance option to attach the tunnel to
   an existing scene, folded into an existing mesh or mountain: the target is tunnel entrances
   in the sides of the owner's FloatingIslands.
2. Chunk streaming like NoiseTerrain's (background-threaded builds, far chunks freed), adapted
   for the tunnel and an SDF.
3. Geometry (revised 11 December 2026, for speed and the terraced look): the tunnel body is a
   heightfield in tunnel-local space (along x across) with terraces climbing both walls, the
   river as the lowest band, roads on terraces, ramps, bridges, and a roof arch that meets the
   terraces. The SDF is kept only round an entrance mouth, with a structural rib over the
   seam. The tunnel sits inside FloatingIslands, whose own heightmap terrain is separate
   geometry (no clash).
   No random skylights: optional hand-placed `TunnelShaft`s, one record driving the roof hole,
   the island cutout and a collar.
4. Biomes zoned along spline distance with blended transitions; MultiMeshInstance3D props; the
   tunnel's twisting does the occlusion. Town buildings from Downhill Surf's placeholders, fields
   from SolarPunkGlider, water from NoiseTerrain.
5. Triplanar layered-rock strata shader. **No SDFGI.** The owner tunes the DirectionalLight and
   WorldEnvironment themselves.
6. Material slots on TunnelWorld for roof, floor, water and greenery (plus structures and
   ribs), so the owner can override them.
7. No GitHub Actions or CI. The owner downloads and runs locally; when numbers are needed, give
   them a script that prints them.

## Files

| File | Role |
| --- | --- |
| `addons/mega_tunnel/tunnel_settings.gd` | `TunnelSettings`: every number, hashing, the rock noises (thread-safe after `prepare()`). |
| `addons/mega_tunnel/tunnel_network.gd` | `TunnelNetwork`: makes the one tunnel (path, radius, biome zones, terraced stretch) from the settings and the entrance. Main thread. |
| `addons/mega_tunnel/tunnel_edge.gd` | `TunnelEdge`: the tunnel's baked data; immutable after `finish()`. |
| `addons/mega_tunnel/tunnel_profile.gd` | `TunnelProfile`: the terraced cross-section at one point of an edge (shelves, risers, ramps, roads, roof arch) and queries on it, and the UV unwrap's arc-length tables (`floor_arc`, `roof_arc`). |
| `addons/mega_tunnel/tunnel_section_mesher.gd` | `TunnelSectionMesher`: one part of a section piece (strips per shelf/riser/channel/roof, shaft holes), ribs and end walls; UV unwrap, CUSTOM1 = across, normals from ghost rings one step past each end (no seams at joins). |
| `addons/mega_tunnel/tunnel_sections.gd` | `TunnelSections`: section selection, LOD, threaded builds, collision; far blocks (`far_merge` coarsest pieces merged into one mesh per material); at most `sections_per_frame` meshes added a frame. |
| `addons/mega_tunnel/tunnel_swap.gd` | `TunnelSwap`: easing or dissolving between detail levels (`swap_style`). |
| `addons/mega_tunnel/tunnel_builders.gd`, `tunnel_pacer.gd` | `TunnelBuilders`: runs jobs on worker threads. `TunnelPacer`: how hard to build, from frame times (`target_fps`). |
| `addons/mega_tunnel/tunnel_shaft.gd` | `TunnelShaft`: hand-placed skylight node. |
| `addons/mega_tunnel/tunnel_field.gd` | `TunnelField`: the SDF, used only round an entrance mouth; one per job. |
| `addons/mega_tunnel/tunnel_mesher.gd` | `TunnelMesher`: surface nets for one chunk. |
| `addons/mega_tunnel/tunnel_world.gd` | `TunnelWorld`: material slots, SDF chunk selection round the mouth, threaded builds, show/hide rules, sections, river and props hooks, entrance, shafts, helpers. |
| `addons/mega_tunnel/tunnel_water.gd` | `TunnelWater`: the river ribbon. |
| `addons/mega_tunnel/tunnel_props.gd` | `TunnelProps`: prop tiles on worker threads, MultiMeshes. |
| `addons/mega_tunnel/tunnel_fields.gd` | `TunnelFields`: the farmland patchwork in GDScript (mirrors the shader include). |
| `addons/mega_tunnel/tunnel_opening.gd`, `tunnel_entrance.gd` | Entrance collar maths and the node. |
| `addons/mega_tunnel/integrations/floating_island_entrance.gd` | `TunnelIslandEntrance` (duck-typed against FloatingIslands). |
| `addons/mega_tunnel/placeholders/` | Copied placeholder models (Downhill Surf town, SolarPunkGlider farm) and new industrial/cave ones. |
| `addons/mega_tunnel/shaders/` | `tunnel_rock` (strata + biome ground), `tunnel_fields.gdshaderinc` (farmland), `tunnel_swap.gdshaderinc` (changes of detail), `tunnel_props`, `water` (NoiseTerrain's), `tunnel_cutout.gdshaderinc`. |
| `demo/` | Demo scenes (built by `tools/build_demo.gd`), fly camera, HUD, the entrance demo's cliff. |
| `tools/` | `check_scripts`, `bench_field`, `stream_test`, `cache_test`, `swap_test`, `frame_rate_test`, `screenshot`, `build_demo`. |

## How it works

**Tunnel.** `TunnelNetwork._make_tunnel()`: from the origin (or the entrance mouth's floor)
along a heading, one point every `bake_step`. The heading swings by two sine waves (wavelength
`meander_length` x size and 0.43 of that); their amplitude is capped by `meander_degrees`, by
75 degrees (so the path always moves on along the main heading and can't cross itself) and by
the bend limit: curvature of the sum is at most amplitude x 8.78 / wavelength, kept under
1 / (2 x half-width). y = floor height + floor drop at every point, so the river is level.
With an entrance the radius eases from the mouth radius to full size after a straight run of
4 mouth radii, over max(2.5 radii, 400 m). A `Curve3D` through every 8th point is kept for
users. Biome zones: lengths `biome_zone_length` x sqrt(size) x 0.6..1.4, biome by weighted
hash, an immediate repeat re-rolled 60% of the time; bare rock first behind an entrance.
Terraces per side: the count range x size.

**Field.** For each edge: nearest polyline segment (hill-climb from the last one in coherent
mode; coarse search every 8th point then refine otherwise), then in the cross-section: `h` =
horizontal distance from the centreline (includes the along-distance past the ends, so ends are
rounded; an open entrance mouth carries on straight for 2.5 radii), `dy` = height above the
centreline. `circle = |(h, dy)| - r - wall displacement` (displacement faded in from 4 to 30 m
above the floor), `floor = -fd - channel(h) - dy`, interior = smooth max of the two (rounded
corner). Edges combine by smooth min with `junction_blend`, scaled down to 12% near the floor
(else floors sag where tunnels meet). Entrance collars: a bounded puck of "air" in front of the
host surface. `sweep_margin(p)` is how far p is outside every terraced stretch's band (radius
x 1.2 + displacement + 10 m, with 1 m overlap); `chunk_covered()` says a chunk is wholly inside
a stretch, so it isn't made. `clipped()` drops quads outside entrance collars.

**Terraced stretch (sweep).** `TunnelEdge.sweeps` holds the s-interval that is terraced: the
whole tunnel, or from past the mouth collar with an entrance (`field_at_start`). Ends that
meet the field taper flat and round (`taper_at`); closed ends get a flat end wall.
`TunnelEdge.project(p)` gives (s, distance); `point_rights` are smoothed frames.

**Profile and sections.** `TunnelProfile.make(edge, settings, at)` is deterministic from the
edge id and `at` (value noise per side and along), so neighbouring pieces agree at their
shared ring. The mesher samples rings every step (2 m x 2^lod) along a 64 m piece; each strip
(channel, each shelf, each riser, roof) has its own vertices so creases stay sharp, and its
triangles are flipped to face the tunnel's centre. Skirt rings at both ends of a piece dip
outwards to hide cracks between LODs. Roof quads a
shaft reaches are split into cells of a sixth of its radius and the cells inside it dropped, so
the hole is the same at every LOD.
The oval: the roof radius at angle phi is the ellipse's (half-width x stretch, half-height r),
with the stretch eased to 1 by the taper. Each piece is built in 5 parts (per side: channel
and the lower half of the shelves, the upper half; then the roof with ribs and end walls),
each with its own box and LOD, so the far bank and the roof are coarse. Roof columns are at
least r / 60 wide. Floor and roof are separate surfaces (floor/roof materials).
`TunnelSections` keys parts by (edge id, index, stretch x 5 + part), picks LOD by box distance
with 12% hysteresis, shares the job limit with the SDF chunks, and re-sorts when the view
turns > 15°.

**Section cache.** What `_build` returns stays with the part or block showing it (`built`). When
it goes off screen it moves to `_cache` by (key, level); `_reuse_cached()` takes wanted ones back
right after each selection. Any shaft change or `clear()` empties it.

**Building jobs.** `TunnelBuilders` runs them as high-priority `WorkerThreadPool` tasks: Godot only
runs low-priority ones on 30% of its threads (one on 4 cores, two on 8), so `max_jobs` above that
did nothing. A builder goes straight on to the next job; one spare job per builder is handed over.
Each job works on its own `thread_copy()` of the settings and the edge (about 0.25 ms), because
threads calling into shared objects fight over their use counts. Sections and chunks share
`max_jobs`; props have one builder more, two once the rock is done.

**Holding the frame rate.** `TunnelPacer` is NoiseTerrain's: it gets the real length of each frame and
keeps an `effort` from 0 to 1. A late frame (1.2x too long) while building cuts it to 60%; on-time
frames grow it back, quickly up to just below what last failed and slowly past it. It sets the number of
builders and how many frames apart finished pieces are added (`TunnelWorld.is_adding()`, 1 to 4). It
starts once the first load has something everywhere (`TunnelSections.has_holes()`).

**Changing detail (`swap_style`).** NoiseTerrain's idea, redone for the tunnel's pieces. A build that
replaces something on screen waits in `next`; `_step_swaps()` puts it there when the change before it
is over. EASE is done only by the finer piece: `CUSTOM2` and `CUSTOM3` hold each point's move
and packed normal for the same piece 1 and 2 levels coarser (`_coarser_shape()`). Finer pieces show at
once in the old shape and ease into their own; to go coarser, the piece on screen eases first and is
then swapped. A far block waits for all its parts to ease. Every piece has rings at both its ends at every
level, so joins need no extra care. Ceiling columns double exactly from level to level with EASE,
or finer ones would cut the coarser one's corners. FADE leaves a copy that dissolves with the
opposite dither. With Off, meshes and shader are exactly as before: the shader code is behind
`#define SWAP_EASE` / `SWAP_FADE`, added by `_set_up_swaps()`.

**Mesher.** Grid of (n + 3)^3 samples (one cell past the chunk on each side). Coarse pass on
block corners (4 cells); a block whose corners are all one sign and far enough (more than half a
block diagonal x 1.35) is filled without sampling. Surface nets; quads only from active cells.
Normals from grid central differences (analytic where a needed sample was only estimated). The
ring of cells past the chunk edge is sunk into the rock (up to 1.5 cells), so it hides behind a
neighbour's surface but still covers cracks between detail levels.

**Streaming.** `_select()` walks the chunk octree from level-0 roots inside `field_boxes()`
(round the entrance mouth; none without an entrance), skipping chunks outside those boxes.
Surface test per chunk, cached by key: |d(centre)| against the half diagonal x 1.3; then, for
small chunks or chunks in the rock, a flat-surface test with the gradient (the cube's extent along
the gradient). `_resolve()`: an old chunk hides only when every wanted chunk overlapping it is
built, a wanted chunk shows once no old chunk overlaps it. `_trim()` keeps `keep_chunks` spares.

**Props.** 200 m tiles along each terraced stretch within `prop_distance`; a job per tile (2 at
once). Placement uses the profile (cached per metre along): `ground(along, across, half,
headroom, on_road)` returns the shelf height if the footprint fits on one shelf, off the road,
under the roof. One MultiMesh per (category, variant) per tile, colours = tint. Residential:
per terrace, blocks low, houses higher, cottages at the top, lamps along roads; industrial per
terrace; bridges across the river.

## What has been checked

Godot 4.8 stable, in a cloud sandbox (4 CPU cores, software Vulkan, no real GPU), so no real frame
rates:

- All scripts compile (`tools/check_scripts.gd`).
- `tools/bench_field.gd` (single tunnel, extra large): a whole 64 m piece at full detail
  83 ms (all five parts; 71 ms before the UV unwrap and seam fix, same run), 4 ms at the
  coarsest level.
- `tools/stream_test.gd` (2 worker threads), single extra-large tunnel: first load 8.0 s
  (6.9 s before far blocks and the per-frame cap, same run), flight at 60 m/s worst frame
  22.8 ms (21.6 ms before), 99% detail near the camera; 742 parts on screen drawn as 235
  meshes (far blocks). Headless has no GPU, so the draw-call saving doesn't show here.
- After the December 22 speed-ups (same machine, run one after the other): first load 5.0 s
  instead of 8.8 s; at the demo start 3.1 million triangles a frame with `prop_shadows` off,
  10.1 million with it on.
- End wall scene and entrance gate scene: placed at the right spots with +Z out of the
  tunnel, `fit_tunnel` called with the tunnel's size (scratch headless test).
- Renders checked by eye (lavapipe): strata walls, river, town with lit windows, trees, LOD layout
  (`--lods`), every biome (farmland, pools, park, industrial, bare rock, residential) and a junction.
- Entrance on a real FloatingIsland (both addons in one scratch project, headless): the entrance
  places itself on the underside, the network moves into the belly, air inside the mouth.

- Updates from NoiseTerrain (23 December, 4 cores, no GPU): pieces with `swap_style` Off identical to before
  (150 builds compared by hash). First load 1.9 s, 4.4 s before (same machine, in turn).
  `frame_rate_test.gd` at 60 m/s with 6 builders, late frames with `target_fps` off / 60: 13-16% / 10-11%;
  at 250 m/s 39% / 22-24%. Most of the rest come from working out the wanted pieces on the
  main thread (`_select()`, about 23 ms in an extra large tunnel, every `reselect_distance`).
- `swap_test.gd`, rays that jumped over 30 cm in one frame, Off / Ease: small tunnel 46 / 3 (biggest 4.16 m /
  1.60 m, on ramps far off), medium 82 / 0, extra large 39 / 0. No holes, nothing drawn twice. Ease and Fade
  render without gaps part way through a change in Forward+ (lavapipe) and Compatibility.

Not checked: real frame rates on a GPU; the Compatibility renderer; collision in use; the
FloatingIslands cutout edit in that repo (not made: README explains the three lines).

## Known issues

- With Ease, a ramp between terraces can still jump by a metre or so far off (its twisted face has no
  points in the middle), and so can pieces that change by three or more levels at once.
- An end-wall scene must cover the whole oval itself; with `end_wall_scene` set there is no
  generated wall behind it.

- Volumetric fog: keep `volumetric_fog_length` short (demo: 400 m). At 1200 m its depth slices
  showed as nested rings on far walls. Depth fog covers the distance.
- Far coarse chunks look smooth (64 m cells at level 0); raise `lod_distance` for more detail
  further away (more chunks).
- The tunnel has a fixed length (`tunnel_length`); it is not endless.
- Looking straight down a long straight stretch, the end of the drawn range (8 km for extra
  large) shows as a disc of background; fog in the environment hides it.
- Loading the first view has a ~90 ms hitch on the main thread (working out the boxes of
  ~150 new pieces).
- The collar round an entrance is flat: on a strongly curved host it can leave a gap at the edge
  or sink too far.
- No floating origin yet (fine to tens of kilometres).

## Possible next steps (none agreed yet)

1. Real-machine numbers from the tools, then tune chunk sizes and job counts.
2. Floating origin (like NoiseTerrain's).
3. Your own building/tree meshes via `TunnelPropSet`; lamps that light the streets.
4. An endless tunnel (made in stretches ahead of the camera).
