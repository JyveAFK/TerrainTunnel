class_name TunnelShaft
extends Node3D
## A hand-placed skylight. Put this node where the shaft should open at the top (on the
## ground of a floating island, say); the shaft runs straight down to the ceiling of the
## terraced tunnel below. This one node drives all three parts:
## - the hole in the tunnel's ceiling (TunnelWorld cuts it out of the section under it);
## - the cutout in the host's ground: give the host's materials the cutout include
##   (shaders/tunnel_cutout.gdshaderinc) and list them in `host_materials`, as for
##   TunnelEntrance;
## - the lining between them, with a structural collar round the top and round the bottom
##   (which also hides the ragged edge of the hole in the ceiling).
## Call refresh() after moving it.

@export var world: TunnelWorld
## Radius of the shaft (metres).
@export var radius: float = 24.0
## Width of the collars at the top and bottom (metres).
@export var collar_width: float = 8.0
## Host materials (ShaderMaterials with the cutout include) to keep the opening cut out of.
@export var host_materials: Array[ShaderMaterial] = []

## Height of the tunnel ceiling under the shaft (world), NAN if there is no tunnel below.
var ceiling: float = NAN

var _lining: MeshInstance3D


func _ready() -> void:
	if world == null:
		push_warning("TunnelShaft %s has no world set." % name)
		return
	if world.is_node_ready():
		world.add_shaft(self)
	else:
		world.ready.connect(func() -> void: world.add_shaft(self), CONNECT_ONE_SHOT)


func _exit_tree() -> void:
	if world != null and is_instance_valid(world):
		world.remove_shaft(self)


## Finds the ceiling again and rebuilds the hole, the cutout and the lining.
func refresh() -> void:
	if world != null and world.is_node_ready():
		world.add_shaft(self)


## Called by the world: the ceiling hole as Vector4(x, z, radius, lowest y), network-local
## (radius 0 if there is no tunnel ceiling under the shaft).
func get_hole(w: TunnelWorld) -> Vector4:
	var local := w.to_local(global_position)
	var top_local := local.y
	var c := w.get_ceiling_height(local)
	if is_nan(c) or c > top_local:
		ceiling = NAN
		push_warning("TunnelShaft %s: no terraced tunnel ceiling below it." % name)
		_build_lining(w)
		return Vector4.ZERO
	ceiling = w.to_global(Vector3(local.x, c, local.z)).y
	_build_lining(w)
	return Vector4(local.x, local.z, radius, c - 60.0)


## Called by the world: the host cutout as (radius, depth below the top, reach above, 0).
func get_cut() -> Vector4:
	var depth := global_position.y - ceiling + 30.0 if not is_nan(ceiling) else 60.0
	return Vector4(radius + 0.5, depth, 40.0, 0.0)


func _build_lining(w: TunnelWorld) -> void:
	if _lining != null:
		_lining.queue_free()
		_lining = null
	if is_nan(ceiling):
		return
	var bottom := ceiling - global_position.y - 6.0 # local, below the ceiling surface
	var top := 2.0
	var segs := maxi(24, ceili(TAU * radius / 4.0))
	var walls := _Builder.new()
	var collars := _Builder.new()
	var outer := radius + collar_width
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		var d0 := Vector3(cos(a0), 0.0, sin(a0))
		var d1 := Vector3(cos(a1), 0.0, sin(a1))
		var inward := -(d0 + d1).normalized()
		# Lining wall, seen from inside the shaft.
		walls.quad(d0 * radius + Vector3.UP * bottom, d1 * radius + Vector3.UP * bottom, d1 * radius + Vector3.UP * top, d0 * radius + Vector3.UP * top, inward)
		# Top collar: a flat ring on the ground with a low outer rim.
		var y_top := 0.4
		collars.quad(d0 * radius + Vector3.UP * y_top, d1 * radius + Vector3.UP * y_top, d1 * outer + Vector3.UP * y_top, d0 * outer + Vector3.UP * y_top, Vector3.UP)
		collars.quad(d0 * outer + Vector3.UP * y_top, d1 * outer + Vector3.UP * y_top, d1 * outer + Vector3.UP * (y_top - 3.0), d0 * outer + Vector3.UP * (y_top - 3.0), -inward)
		collars.quad(d0 * radius + Vector3.UP * y_top, d1 * radius + Vector3.UP * y_top, d1 * radius + Vector3.UP * (y_top - 2.0), d0 * radius + Vector3.UP * (y_top - 2.0), inward)
		# Bottom collar: a ring under the ceiling, facing down into the tunnel.
		collars.quad(d0 * radius + Vector3.UP * bottom, d1 * radius + Vector3.UP * bottom, d1 * outer + Vector3.UP * bottom, d0 * outer + Vector3.UP * bottom, Vector3.DOWN)
		collars.quad(d0 * outer + Vector3.UP * bottom, d1 * outer + Vector3.UP * bottom, d1 * outer + Vector3.UP * (bottom + 8.0), d0 * outer + Vector3.UP * (bottom + 8.0), -inward)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, walls.arrays())
	mesh.surface_set_material(0, w.get_rock_material())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, collars.arrays())
	mesh.surface_set_material(1, w.get_rib_material())
	_lining = MeshInstance3D.new()
	_lining.name = "Lining"
	_lining.mesh = mesh
	add_child(_lining)


class _Builder:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()

	## Quad a b c d (in order round it), front towards `toward`.
	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, toward: Vector3) -> void:
		var n := (b - a).cross(d - a)
		var i := verts.size()
		verts.append_array(PackedVector3Array([a, b, c, d]))
		var faces_out := n.dot(toward) > 0.0
		var fn := n.normalized() if faces_out else -n.normalized()
		normals.append_array(PackedVector3Array([fn, fn, fn, fn]))
		if faces_out:
			indices.append_array(PackedInt32Array([i, i + 3, i + 1, i + 1, i + 3, i + 2]))
		else:
			indices.append_array(PackedInt32Array([i, i + 1, i + 3, i + 1, i + 2, i + 3]))

	func arrays() -> Array:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_NORMAL] = normals
		arr[Mesh.ARRAY_INDEX] = indices
		return arr
