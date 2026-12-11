extends Camera3D
## Free-flight camera for the demo (from the NoiseTerrain demo). Right mouse button (or Tab)
## to look, WASD to fly, Q/E down/up, Shift to go fast, mouse wheel to change speed.
## With `world` set, it is kept out of the rock.

@export var speed: float = 40.0
@export var boost: float = 8.0
@export var world: TunnelWorld
@export var keep_out_of_rock: bool = true

var _looking := false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_set_looking(event.pressed)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			speed *= 1.25
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			speed /= 1.25
	elif event is InputEventKey and event.pressed and event.keycode == KEY_TAB:
		_set_looking(not _looking)
	elif event is InputEventMouseMotion and _looking:
		rotation.y -= event.relative.x * 0.0025
		rotation.x = clampf(rotation.x - event.relative.y * 0.0025, -1.5, 1.5)


func _set_looking(on: bool) -> void:
	_looking = on
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE


func _process(delta: float) -> void:
	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): move.z -= 1.0
	if Input.is_key_pressed(KEY_S): move.z += 1.0
	if Input.is_key_pressed(KEY_A): move.x -= 1.0
	if Input.is_key_pressed(KEY_D): move.x += 1.0
	if Input.is_key_pressed(KEY_E): move.y += 1.0
	if Input.is_key_pressed(KEY_Q): move.y -= 1.0
	var rate := speed * (boost if Input.is_key_pressed(KEY_SHIFT) else 1.0)
	var before := global_position
	global_position += global_transform.basis * move.normalized() * rate * delta
	if keep_out_of_rock and world != null and move != Vector3.ZERO:
		var local := world.to_local(global_position)
		if world.get_distance(local) > -1.5:
			global_position = before
