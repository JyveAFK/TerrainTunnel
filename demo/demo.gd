extends Node3D
## Puts the camera somewhere nice inside the tunnels at start (unless told not to).

@export var world: TunnelWorld
@export var camera: Camera3D
@export var place_camera := true


func _ready() -> void:
	if place_camera and world != null and camera != null:
		camera.global_transform = world.global_transform * world.find_start(35.0)
