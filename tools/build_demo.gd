extends SceneTree
## Rebuilds demo/demo.tscn and demo/tunnel_settings.tres. Edit this, not the .tscn, then run:
## godot --headless --path . -s tools/build_demo.gd


func _init() -> void:
	var settings := TunnelSettings.new()
	settings.seed = 7
	ResourceSaver.save(settings, "res://demo/tunnel_settings.tres")
	settings = load("res://demo/tunnel_settings.tres")

	var root := Node3D.new()
	root.name = "Demo"
	root.set_script(load("res://demo/demo.gd"))

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.56, 0.5)
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.1
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	env.fog_enabled = true
	env.fog_light_color = Color(0.2, 0.16, 0.13)
	env.fog_density = 0.0006
	env.fog_sky_affect = 0.85
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0012
	env.volumetric_fog_albedo = Color(0.9, 0.85, 0.78)
	# Long fog volumes spread the 64 depth slices tens of metres apart, which shows as
	# nested rings on far walls. Depth fog covers the distance instead.
	env.volumetric_fog_length = 400.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_sky_affect = 0.0
	env.ssao_enabled = true
	env.ssao_radius = 3.0
	env.sdfgi_enabled = false
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	root.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-62.0, 35.0, 0.0)
	sun.light_energy = 2.2
	sun.light_color = Color(1.0, 0.93, 0.82)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 2500.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.shadow_bias = 0.05
	sun.light_volumetric_fog_energy = 4.0
	root.add_child(sun)

	var world := TunnelWorld.new()
	world.name = "TunnelWorld"
	world.settings = settings
	root.add_child(world)

	var cam := Camera3D.new()
	cam.name = "FlyCamera"
	cam.set_script(load("res://demo/fly_camera.gd"))
	cam.far = 20000.0
	cam.near = 0.5
	cam.fov = 70.0
	root.add_child(cam)
	cam.set("world", world)
	world.target = cam

	var layer := CanvasLayer.new()
	layer.name = "HUD"
	root.add_child(layer)
	var hud := Label.new()
	hud.name = "Info"
	hud.set_script(load("res://demo/hud.gd"))
	hud.position = Vector2(12, 8)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(hud)
	hud.set("world", world)
	hud.set("camera", cam)

	root.set("world", world)
	root.set("camera", cam)
	for n in [we, sun, world, cam, layer, hud]:
		_own(n, root)
	var packed := PackedScene.new()
	packed.pack(root)
	ResourceSaver.save(packed, "res://demo/demo.tscn")
	print("[build_demo] saved demo/demo.tscn")
	_build_entrance_demo(env, settings)
	quit()


## demo/entrance_demo.tscn: a cliff with a tunnel mouth in it, leading into a network
## kept behind the cliff (extent_radius), skylights off (the mountain would cover them).
func _build_entrance_demo(env: Environment, base: TunnelSettings) -> void:
	var settings: TunnelSettings = base.duplicate()
	settings.extent_centre = Vector2(0.0, -6500.0)
	settings.extent_radius = 5200.0
	settings.shaft_spacing = 0.0
	ResourceSaver.save(settings, "res://demo/entrance_settings.tres")
	settings = load("res://demo/entrance_settings.tres")
	var root := Node3D.new()
	root.name = "EntranceDemo"
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-40.0, 20.0, 0.0)
	sun.light_energy = 2.0
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 3000.0
	root.add_child(sun)
	var world := TunnelWorld.new()
	world.name = "TunnelWorld"
	world.settings = settings
	root.add_child(world)
	var host := MeshInstance3D.new()
	host.name = "Mountain"
	host.set_script(load("res://demo/entrance_host.gd"))
	var mat := ShaderMaterial.new()
	mat.shader = load("res://demo/host_rock.gdshader")
	host.material_override = mat
	root.add_child(host)
	var ent := TunnelEntrance.new()
	ent.name = "TunnelEntrance"
	ent.position = Vector3(0.0, 0.0, 0.0)
	ent.mouth_radius = 60.0
	ent.world = world
	ent.host_materials = [mat]
	root.add_child(ent)
	var cam := Camera3D.new()
	cam.name = "FlyCamera"
	cam.set_script(load("res://demo/fly_camera.gd"))
	cam.far = 20000.0
	cam.near = 0.5
	cam.fov = 70.0
	cam.position = Vector3(120.0, 40.0, 420.0)
	cam.rotation_degrees = Vector3(-4.0, 14.0, 0.0)
	root.add_child(cam)
	cam.set("world", world)
	cam.set("keep_out_of_rock", false)
	world.target = cam
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	root.add_child(layer)
	var hud := Label.new()
	hud.name = "Info"
	hud.set_script(load("res://demo/hud.gd"))
	hud.position = Vector2(12, 8)
	hud.add_theme_color_override("font_outline_color", Color.BLACK)
	hud.add_theme_constant_override("outline_size", 4)
	layer.add_child(hud)
	hud.set("world", world)
	hud.set("camera", cam)
	for n in [we, sun, world, host, ent, cam, layer, hud]:
		n.owner = root
	var packed := PackedScene.new()
	packed.pack(root)
	ResourceSaver.save(packed, "res://demo/entrance_demo.tscn")
	print("[build_demo] saved demo/entrance_demo.tscn")


func _own(n: Node, root: Node) -> void:
	n.owner = root
