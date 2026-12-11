class_name TunnelEntrance
extends Node3D
## A way into the tunnels from an existing scene: put this node on the side of a mountain,
## a cliff or a floating island, origin in the middle of where the mouth should be, -Z
## pointing into the rock (so +Z faces out, the way you would walk out).
##
## It adds a tunnel that runs straight in, then weaves to the nearest junction of the
## network (or ends in a dead end after `tunnel_length` if none is in reach), and a rock
## collar round the mouth that bulges gently out of the host's surface and dives back under
## it, so the join is smooth. The host has to hide its own surface over the mouth: give its
## materials the cutout include (shaders/tunnel_cutout.gdshaderinc) and list them in
## `host_materials`; this node keeps their uniforms filled in.
##
## FloatingIslands: see README.md ("Entrances in floating islands").

@export var world: TunnelWorld
## Radius of the tunnel at the mouth (metres). It widens to the network's size further in.
@export var mouth_radius: float = 60.0
## Without a junction in reach, the tunnel ends this far in.
@export var tunnel_length: float = 1500.0
## How far to look for a junction to connect to.
@export var connect_distance: float = 6000.0
## Radius the tunnel grows to further in (0 = the network's main radius).
@export var tunnel_radius: float = 0.0
## Host materials (ShaderMaterials with the cutout include) to keep the mouth cut out of.
@export var host_materials: Array[ShaderMaterial] = []

## The tunnel this entrance made (after it is attached).
var edge: TunnelEdge


func _ready() -> void:
	if world == null:
		push_warning("TunnelEntrance %s has no world set." % name)
		return
	if world.is_node_ready():
		world.add_entrance(self)
	else:
		world.ready.connect(func() -> void: world.add_entrance(self), CONNECT_ONE_SHOT)


func _exit_tree() -> void:
	if world != null and is_instance_valid(world):
		world.remove_entrance(self)


## Called by the world: adds this entrance's tunnel and collar to its network.
func _attach(w: TunnelWorld) -> TunnelEdge:
	var xf := w.global_transform.affine_inverse() * global_transform
	var e := w.network.add_entrance(xf, mouth_radius, tunnel_length, connect_distance, tunnel_radius)
	w.push_cutouts(host_materials)
	return e
