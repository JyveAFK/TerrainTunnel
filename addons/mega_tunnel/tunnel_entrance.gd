class_name TunnelEntrance
extends Node3D
## A way into the tunnel from an existing scene: put this node on the side of a mountain,
## a cliff or a floating island, origin in the middle of where the mouth should be, -Z
## pointing into the rock (so +Z faces out, the way you would walk out).
##
## The tunnel then starts here: it runs straight in, level with the mouth's floor, widens to
## its full size (TunnelSettings.size) and carries on, swinging left and right, to a closed
## end. Round the mouth there is a rock collar that bulges gently out of the host's surface
## and dives back under it, so the join is smooth. There is one tunnel, so one entrance. The host has to hide its own surface over the mouth: give its
## materials the cutout include (shaders/tunnel_cutout.gdshaderinc) and list them in
## `host_materials`; this node keeps their uniforms filled in.
##
## FloatingIslands: see README.md ("Entrances in floating islands").

@export var world: TunnelWorld
## Radius of the tunnel at the mouth (metres). It widens to its full size further in.
@export var mouth_radius: float = 60.0
## How far in the tunnel goes (metres). 0 = the settings' tunnel_length.
@export var tunnel_length: float = 0.0
## Host materials (ShaderMaterials with the cutout include) to keep the mouth cut out of.
@export var host_materials: Array[ShaderMaterial] = []

@export_group("Gate")
## Your gate / iris / airlock scene, put in the mouth as a child of this node. Author it
## with its origin in the middle of the mouth, -Z pointing into the tunnel, +Y up, and the
## floor at y = -mouth_radius * TunnelSettings.floor_level (the river and bank level; the
## mouth is round, radius mouth_radius). If its root has fit_tunnel(half_width, half_height,
## floor_y) that is called with mouth_radius, mouth_radius and that floor height.
@export var gate_scene: PackedScene
## How far into the tunnel the gate sits (metres along -Z).
@export var gate_offset: float = 0.0
## The scene is made for a mouth of radius 1 and is scaled up by mouth_radius (then
## fit_tunnel gets 1, 1 and floor_level instead). Off = the scene is in metres.
@export var gate_scale_to_mouth: bool = false

## The tunnel this entrance made (after it is attached).
var edge: TunnelEdge
## The instanced gate_scene (or null).
var gate: Node3D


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
	var e := w.network.add_entrance(xf, mouth_radius, tunnel_length)
	w.push_cutouts(host_materials)
	_place_gate(w)
	return e


func _place_gate(w: TunnelWorld) -> void:
	if gate != null and is_instance_valid(gate):
		remove_child(gate)
		gate.queue_free()
	gate = null
	if gate_scene == null:
		return
	var inst := gate_scene.instantiate()
	gate = inst as Node3D
	if gate == null:
		push_warning("TunnelEntrance %s: gate_scene's root must be a Node3D." % name)
		inst.free()
		return
	gate.name = "Gate"
	add_child(gate)
	var k := mouth_radius if gate_scale_to_mouth else 1.0
	gate.transform = Transform3D(Basis.from_scale(Vector3.ONE * k), Vector3(0.0, 0.0, -gate_offset))
	if gate.has_method("fit_tunnel"):
		var r := mouth_radius / k
		gate.call("fit_tunnel", r, r, -r * w.settings.floor_level)
