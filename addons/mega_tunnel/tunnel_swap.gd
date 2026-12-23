class_name TunnelSwap
extends RefCounted
## How a tunnel piece on screen gives way to one at another level of detail
## (TunnelWorld.swap_style). TunnelSections decides what replaces what and when; this keeps
## the clock and tells the shaders (shaders/tunnel_swap.gdshaderinc).
##
## EASE: the finer piece does all the moving, since only it has the points for it. A finer piece
## starts in the coarser one's shape and eases into its own; before a coarser piece takes over,
## the finer one first eases into its shape. TunnelSectionMesher stores the shapes 1 and 2 levels coarser.
##
## FADE: the old piece stays a moment longer as a copy (a "ghost") that dissolves pixel by pixel
## while the new one takes the pixels it gives up.

## How many levels coarser a piece can ease to (it has room for two).
const SHAPES: int = 2

var style: int = 0 # A TunnelWorld.SwapStyle.
var seconds: float = 0.5
var clock: float = 0.0

var _materials: Array[ShaderMaterial] = [] # The ones that use the clock.
var _hidden: ShaderMaterial
var _ghosts: Array[Ghost] = []


class Ghost:
	var node: MeshInstance3D
	var start: float


## The shape a piece is moving between, in levels coarser than its own (0 = its own).
class Motion:
	var from: float = 0.0
	var to: float = 0.0
	var start: float = -100.0


## Call when the style, the time or the materials change.
func setup(p_style: int, p_seconds: float, materials: Array[Material]) -> void:
	style = p_style
	seconds = maxf(p_seconds, 0.01)
	_materials.clear()
	if style == TunnelWorld.SwapStyle.OFF:
		return
	for m: Material in materials:
		var sm: ShaderMaterial = m as ShaderMaterial
		if sm != null and not _materials.has(sm) and _swaps(sm):
			_materials.append(sm)
			sm.set_shader_parameter("swap_seconds", seconds)
			sm.set_shader_parameter("swap_clock", clock)


## True when a material's shader takes part in this style (see tunnel_swap.gdshaderinc).
func _swaps(m: ShaderMaterial) -> bool:
	return m.shader != null and m.shader.code.contains("#define " + ("SWAP_FADE" if style == TunnelWorld.SwapStyle.FADE else "SWAP_EASE"))


## Call every frame: moves the clock on and clears away ghosts that have dissolved.
func tick(delta: float) -> void:
	if style == TunnelWorld.SwapStyle.OFF:
		return
	clock += delta
	for m: ShaderMaterial in _materials:
		m.set_shader_parameter("swap_clock", clock)
	while not _ghosts.is_empty() and clock - _ghosts[0].start >= seconds:
		_ghosts[0].node.queue_free()
		_ghosts.pop_front()


func clear() -> void:
	for ghost: Ghost in _ghosts:
		ghost.node.queue_free()
	_ghosts.clear()


func is_moving(m: Motion) -> bool:
	return clock - m.start < seconds


# ------------------------------------------------------------------ ease

## Starts a piece in the shape `from` levels coarser, easing into its own.
func ease_in(node: MeshInstance3D, m: Motion, from: int) -> void:
	m.from = float(mini(from, SHAPES))
	m.to = 0.0
	m.start = clock
	_send(node, m)


## Moves a piece towards the shape `to` levels coarser (0 = its own). True once it is there.
func ease_to(node: MeshInstance3D, m: Motion, to: int) -> bool:
	var goal: float = float(mini(to, SHAPES))
	if m.to == goal:
		return not is_moving(m)
	if is_moving(m):
		if m.from != goal:
			return false # On its way somewhere else: let it get there first.
		# Turning back half way carries on from where the shape is now.
		m.start = clock - (seconds - (clock - m.start))
	else:
		m.start = clock
	m.from = m.to
	m.to = goal
	_send(node, m)
	return false


## Puts a piece at rest in its own shape.
func rest(node: MeshInstance3D, m: Motion) -> void:
	m.from = 0.0
	m.to = 0.0
	m.start = -100.0
	if style == TunnelWorld.SwapStyle.EASE:
		_send(node, m)
	elif style == TunnelWorld.SwapStyle.FADE:
		node.set_instance_shader_parameter("swap_fade", Vector2.ZERO)


func _send(node: MeshInstance3D, m: Motion) -> void:
	node.set_instance_shader_parameter("swap_ease", Vector3(m.from, m.to, m.start))


# ------------------------------------------------------------------ fade

func fade_in(node: MeshInstance3D, m: Motion) -> void:
	m.start = clock
	# x: 1 fading in, -1 fading out. y: when it began.
	node.set_instance_shader_parameter("swap_fade", Vector2(1.0, clock))


## Leaves a copy of a piece behind that dissolves. Surfaces whose material can't are left out.
func fade_out(node: MeshInstance3D) -> void:
	if node.mesh == null:
		return
	var ghost: Ghost = Ghost.new()
	ghost.start = clock
	ghost.node = MeshInstance3D.new()
	ghost.node.mesh = node.mesh
	ghost.node.position = node.position
	ghost.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for i: int in node.mesh.get_surface_count():
		if not _materials.has(node.mesh.surface_get_material(i)):
			ghost.node.set_surface_override_material(i, _hidden_material())
	ghost.node.set_instance_shader_parameter("swap_fade", Vector2(-1.0, clock))
	node.get_parent().add_child(ghost.node)
	_ghosts.append(ghost)


## Draws nothing.
func _hidden_material() -> ShaderMaterial:
	if _hidden == null:
		_hidden = ShaderMaterial.new()
		_hidden.shader = Shader.new()
		_hidden.shader.code = "shader_type spatial;\nrender_mode unshaded, shadows_disabled;\nvoid vertex() { VERTEX = vec3(0.0); }\n"
	return _hidden
