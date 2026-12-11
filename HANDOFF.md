# TerrainTunnel: handoff notes

For whoever continues this project (person or AI). Read with `README.md`, which explains how
to use the nodes. This file covers the goal, how the code works, what has been checked, and
what is left.

## Goal

A procedurally generated mega-tunnel for Godot 4.8 (GDScript and shaders), after a reference
image: a huge cylindrical rock tunnel with layered red and grey strata, a flattened valley floor
with a river down the middle, buildings and fields on the lower half, light shafts from the
ceiling. Long and weaving over long distances, with forks, connections and side tunnels, and
biomes along it (residential, industrial, parks, bare rock, farmland, pools).

The owner's decisions (December 2026):

1. Network: seeded spline graph (Curve3D edges, junction nodes), meandering, forks, loops and
   side tunnels, deterministic per seed and region. An entrance option to attach the tunnel to
   an existing scene, folded into an existing mesh or mountain: the target is tunnel entrances
   in the sides of the owner's FloatingIslands.
2. Chunk streaming like NoiseTerrain's (background-threaded builds, far chunks freed), adapted
   for the tunnel and an SDF.
3. Geometry (revised 11 December 2026, for speed and the terraced look): the tunnel body is a
   heightfield in tunnel-local space (along x across) with terraces climbing both walls, the
   river as the lowest band, roads on terraces, ramps, bridges, and a roof arch that meets the
   terraces. The SDF is kept only at forks, joins, side-tunnel branches and entrances, with
   structural ribs (rock or sci-fi) over the seams. Tunnels never pass over each other; they
   sit inside FloatingIslands, whose own heightmap terrain is separate geometry (no clash).
   No random skylights: optional hand-placed `TunnelShaft`s, one record driving the roof hole,
   the island cutout and a collar.
4. Biomes zoned along spline distance with blended transitions; MultiMeshInstance3D props; the
   tunnel's twisting does the occlusion. Town buildings from Downhill Surf's placeholders, fields
   from SolarPunkGlider, water from NoiseTerrain.
5. Triplanar layered-rock strata shader. **No SDFGI.** The owner tunes the DirectionalLight and
   WorldEnvironment themselves.
6. No GitHub Actions or CI. The owner downloads and runs locally; when numbers are needed, give
   them a script that prints them.

## Files

| File | Role |
| --- | --- |
| `addons/mega_tunnel/tunnel_settings.gd` | `TunnelSettings`: every number, hashing, the rock noises (thread-safe after `prepare()`). |
| `addons/mega_tunnel/tunnel_network.gd` | `TunnelNetwork`: regions, nodes, links, weaving edges (Curve3D), side tunnels, terraced stretches (sweeps), biome zones, entrances. Main thread. |
| `addons/mega_tunnel/tunnel_edge.gd` | `TunnelEdge`: one tunnel's baked data; immutable after `finish()`. |
| `addons/mega_tunnel/tunnel_profile.gd` | `TunnelProfile`: the terraced cross-section at one point of an edge (shelves, risers, ramps, roads, roof arch) and queries on it. |
| `addons/mega_tunnel/tunnel_section_mesher.gd` | `TunnelSectionMesher`: one section piece (strips per shelf/riser/channel/roof, shaft holes) plus ribs. |
| `addons/mega_tunnel/tunnel_sections.gd` | `TunnelSections`: section selection, LOD, threaded builds, collision. |
| `addons/mega_tunnel/tunnel_shaft.gd` | `TunnelShaft`: hand-placed skylight node. |
| `addons/mega_tunnel/tunnel_field.gd` | `TunnelField`: the SDF for a set of edges, restricted to the patches outside terraced stretches; one per job. |
| `addons/mega_tunnel/tunnel_mesher.gd` | `TunnelMesher`: surface nets for one chunk. |
| `addons/mega_tunnel/tunnel_world.gd` | `TunnelWorld`: chunk selection, threaded builds, show/hide rules, river and props hooks, entrances, helpers. |
| `addons/mega_tunnel/tunnel_water.gd` | `TunnelWater`: river ribbons and cavern pools. |
| `addons/mega_tunnel/tunnel_props.gd` | `TunnelProps`: prop tiles on worker threads, MultiMeshes. |
| `addons/mega_tunnel/tunnel_fields.gd` | `TunnelFields`: the farmland patchwork in GDScript (mirrors the shader include). |
| `addons/mega_tunnel/tunnel_opening.gd`, `tunnel_entrance.gd` | Entrance collar maths and the node. |
| `addons/mega_tunnel/integrations/floating_island_entrance.gd` | `TunnelIslandEntrance` (duck-typed against FloatingIslands). |
| `addons/mega_tunnel/placeholders/` | Copied placeholder models (Downhill Surf town, SolarPunkGlider farm) and new industrial/cave ones. |
| `addons/mega_tunnel/shaders/` | `tunnel_rock` (strata + biome ground), `tunnel_fields.gdshaderinc` (farmland), `tunnel_props`, `water` (NoiseTerrain's), `tunnel_cutout.gdshaderinc`. |
| `demo/` | Demo scenes (built by `tools/build_demo.gd`), fly camera, HUD, the entrance demo's cliff. |
| `tools/` | `check_scripts`, `bench_field`, `stream_test`, `screenshot`, `build_demo`. |

## How it works

**Network.** Region (i, j) has a node at a hashed jittered position and height. Links east and
south by `link_chance`, diagonals by `diagonal_chance`; a node with no base link is forced to
link to one neighbour (direction by hash), decided from both ends so neighbours agree. A region
owns its node's cavern (an edge with one point), its east/south/diagonal links and their side
tunnels; `ensure()` makes regions round the target and drops far ones. `edges_near(box)` looks
through regions within the edges' reach (1.5 regions + side tunnel length + radius).

**Edges.** Control points along the straight line, pushed sideways by two sine waves under a
sin(pi t) envelope (zero at both ends), into a `Curve3D` with Catmull-Rom-like handles, baked
every `bake_step`. Bend radius checked (three points four apart); the weave shrinks by 0.6 until
it is over 1.5 radii. Per point: radius (eased between the end nodes' radii, swelling by 1D value
noise away from the ends), floor drop (`floor_level` x the un-swollen radius, so the floor doesn't
bob), river half-width (widened by the pools weight). Biome zones: lengths
`biome_zone_length` x 0.6..1.4, biome by weighted hash, an immediate repeat re-rolled 60% of the
time.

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

**Terraced stretches (sweeps).** `TunnelEdge.sweeps` holds the s-intervals that are terraced.
`_clear_at_node()` moves the start/end off a junction until the centreline is clear of every
other link meeting there (projection distance > both radii + 2 x displacement + 10 m) and past
the cavern (+ `cut_margin`). Side tunnels leave a gap in the parent's sweep and start their own
once clear of the parent's band. Entrance tunnels start past the mouth collar and end short of
a dead end. `TunnelEdge.project(p)` gives (s, distance); `point_rights` are smoothed frames.

**Profile and sections.** `TunnelProfile.make(edge, settings, at)` is deterministic from the
edge id and `at` (value noise per side and along), so neighbouring pieces agree at their
shared ring. The mesher samples rings every step (2 m x 2^lod) along a 64 m piece; each strip
(channel, each shelf, each riser, roof) has its own vertices so creases stay sharp, and its
triangles are flipped to face the tunnel's centre. Skirt rings at both ends of a piece dip
outwards to hide cracks between LODs. Roof quads within a shaft's radius are dropped.
`TunnelSections` keys pieces by (edge id, index, stretch), picks LOD by box distance with 12%
hysteresis, shares the job limit with the SDF chunks, and re-sorts when the view turns > 15°.

**Mesher.** Grid of (n + 3)^3 samples (one cell past the chunk on each side). Coarse pass on
block corners (4 cells); a block whose corners are all one sign and far enough (more than half a
block diagonal x 1.35) is filled without sampling. Surface nets; quads only from active cells.
Normals from grid central differences (analytic where a needed sample was only estimated). The
ring of cells past the chunk edge is sunk into the rock (up to 1.5 cells), so it hides behind a
neighbour's surface but still covers cracks between detail levels.

**Streaming.** `_select()` walks the chunk octree from level-0 roots in the network's height band.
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
- `tools/bench_field.gd`: about 5 us per field sample; a 128 m chunk at a wall about 60 ms on one
  thread.
- `tools/stream_test.gd` (2 worker threads): first load of the demo view about 35 s. The flight
  now moves by real time and prints "detail near camera" (share of floor samples under and
  150 m ahead of the camera at the wanted level). 60 m/s: 85% (11% before the streaming
  rework); 20 m/s: 78%.
- Renders checked by eye (lavapipe): strata walls, river, town with lit windows, trees, LOD layout
  (`--lods`), every biome (farmland, pools, park, industrial, bare rock, residential) and a junction.
- Entrance on a real FloatingIsland (both addons in one scratch project, headless): the entrance
  places itself on the underside, the network moves into the belly, air inside the mouth.

Not checked: real frame rates on a GPU; the Compatibility renderer; collision in use; the
FloatingIslands cutout edit in that repo (not made: README explains the three lines).

## Known issues

- Volumetric fog: keep `volumetric_fog_length` short (demo: 400 m). At 1200 m its depth slices
  showed as nested rings on far walls. Depth fog covers the distance.
- Far coarse chunks look smooth (64 m cells at level 0); raise `lod_distance` for more detail
  further away (more chunks).
- Junction blends mix the field patterns of two tunnels in a smear where they meet.
- Water is one ribbon per tunnel at a level that follows the tunnel: no waterfalls between
  levels; where two tunnels' rivers meet in a cavern they end in its pool.
- The collar round an entrance is flat: on a strongly curved host it can leave a gap at the edge
  or sink too far.
- No floating origin yet (fine to tens of kilometres).

## Possible next steps (none agreed yet)

1. Real-machine numbers from the tools, then tune chunk sizes and job counts.
2. Floating origin (like NoiseTerrain's).
3. Smarter visibility: skip chunks of tunnels you can't see (graph distance from the camera's tunnel).
4. Your own building/tree meshes via `TunnelPropSet`; lamps that light the streets.
5. Waterfalls where the river drops between tunnels.
