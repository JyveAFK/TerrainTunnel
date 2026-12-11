class_name TunnelIslandEntrance
extends TunnelEntrance
## A TunnelEntrance that places itself on a FloatingIsland (from the FloatingIslands addon,
## https://github.com/JyveAFK/FloatingIslands): pick a direction round the island and how
## far in from the edge, and it finds the underside there, turns its mouth to face out of
## the rock, and sits in the surface.
##
## The island's own rock has to hide its surface over the mouth: add the cutout include to
## the island's side and bottom shader (see README.md, "Entrances in floating islands") and
## list those materials in host_materials.
##
## configure_network() also sets a TunnelSettings up to keep the whole network inside the
## island's belly (an extent round the island's middle, at a height inside the rock).
##
## Works by name (duck typing), so this script loads without the FloatingIslands addon.

## The FloatingIsland node.
@export var island: Node3D
## Direction from the island's middle, degrees (0 = +X, 90 = +Z), in the island's space.
@export_range(-180.0, 180.0) var angle_degrees: float = 0.0
## How far in from the island's outline (metres). Further in, the rock is thicker.
@export var inset: float = 600.0
## 1 = the mouth faces straight out sideways, 0 = it faces along the underside's slope.
@export_range(0.0, 1.0) var keep_level: float = 0.75
## Set up the world's settings for this island when placed (see configure_network()).
@export var set_up_network := true


func _ready() -> void:
	if island != null:
		place_on_island()
		if set_up_network and world != null and world.settings != null:
			configure_network(world.settings)
	super._ready()


func _shape() -> Object:
	if island == null:
		return null
	if island.has_method("get_shape") and island.call("get_shape") != null:
		return island.call("get_shape")
	return island.get("shape")


## Moves this node onto the island's underside, facing out.
func place_on_island() -> void:
	var shape := _shape()
	if shape == null:
		push_warning("TunnelIslandEntrance: the island has no shape.")
		return
	var a := deg_to_rad(angle_degrees)
	var dir := Vector2(cos(a), sin(a))
	# March out to where the outline is first crossed (not an islet further out), then step
	# back in by `inset`.
	var r := 0.0
	var limit: float = shape.call("bounds_radius") + 50.0
	while r < limit and float(shape.call("edge", dir.x * (r + 20.0), dir.y * (r + 20.0))) > 0.0:
		r += 20.0
	var at := dir * maxf(r - inset, 0.0)
	var under := _underside(shape, at)
	var e := 6.0
	var dx := (_underside(shape, at + Vector2(e, 0)) - _underside(shape, at - Vector2(e, 0))) / (2.0 * e)
	var dz := (_underside(shape, at + Vector2(0, e)) - _underside(shape, at - Vector2(0, e))) / (2.0 * e)
	# Out of the rock: down and outwards from the underside surface.
	var normal := Vector3(dx, -1.0, dz).normalized()
	var flat := Vector3(dir.x, 0.0, dir.y)
	var out := normal.lerp(flat, keep_level).normalized()
	# Sit the mouth's middle where its axis meets the surface, raised by the radius so the
	# floor of the mouth is about at the surface.
	var p := Vector3(at.x, under + mouth_radius * 0.6 * keep_level, at.y)
	var basis := Basis.looking_at(-out, Vector3.UP if absf(out.y) < 0.95 else Vector3.FORWARD)
	global_transform = island.global_transform * Transform3D(basis, p)


func _underside(shape: Object, p: Vector2) -> float:
	var s: Vector3 = shape.call("sample", p.x, p.y)
	return s.z


## Keeps the network inside the island: nodes only within half its radius of its middle,
## the tunnels about 40% of the way down its belly, sized to fit.
func configure_network(s: TunnelSettings) -> void:
	var shape := _shape()
	if shape == null:
		return
	var centre := island.global_position
	if world != null:
		centre = world.to_local(centre)
	var radius: float = shape.get("radius")
	var depth: float = shape.get("underside_depth")
	s.extent_centre = Vector2(centre.x, centre.z)
	s.extent_radius = radius * 0.5
	s.region_size = minf(s.region_size, radius * 0.35)
	s.main_radius = minf(s.main_radius, depth * 0.12)
	s.base_height = centre.y - depth * 0.4
	s.height_range = minf(s.height_range, depth * 0.05)
	s.side_length_max = minf(s.side_length_max, radius * 0.2)
	s.side_length_min = minf(s.side_length_min, s.side_length_max * 0.5)
	# The island's rock is far thicker than any shaft could reach: no skylights.
	s.shaft_spacing = 0.0
	if world != null and world.is_node_ready():
		world.regenerate()
