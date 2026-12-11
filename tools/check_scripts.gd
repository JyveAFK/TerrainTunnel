extends SceneTree
## Loads every script so parse errors show up: godot --headless --path . -s tools/check_scripts.gd

func _init() -> void:
	var bad := 0
	for dir in ["res://addons/mega_tunnel", "res://addons/mega_tunnel/placeholders", "res://addons/mega_tunnel/integrations", "res://demo", "res://tools"]:
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".gd"):
				var s: Resource = load(dir + "/" + f)
				if s == null or not (s as Script).can_instantiate():
					print("FAILED: ", dir + "/" + f)
					bad += 1
	print("[check_scripts] %d failed" % bad)
	quit()
