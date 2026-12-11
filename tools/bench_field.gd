extends SceneTree
## Times the terraced sections (the whole tunnel body) on this machine, single thread:
## godot --headless --path . -s tools/bench_field.gd [-- --size=0..3]
## (size 0 small .. 3 extra large; default: the demo settings' size). Send the printed lines
## back if asked.

func _init() -> void:
	var settings: TunnelSettings = load("res://demo/tunnel_settings.tres")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--size="):
			settings.size = clampi(int(a.trim_prefix("--size=")), 0, 3) as TunnelSettings.Size
	settings.prepare()
	var net := TunnelNetwork.new(settings)
	var t0 := Time.get_ticks_usec()
	var edge := net.get_tunnel()
	print("[bench] size %d, radius %.0f m, width %.0f m, length %.0f m, made in %.1f ms, terraces %s" % [
		int(settings.size), settings.tunnel_radius(), settings.tunnel_radius() * settings.width_stretch * 2.0,
		edge.length, float(Time.get_ticks_usec() - t0) / 1000.0, edge.terraces])
	var s0: float = edge.sweeps[0].x + 1000.0
	var s1: float = s0 + settings.section_length
	for lod in settings.section_lod_max + 1:
		t0 = Time.get_ticks_usec()
		var sr: Dictionary = TunnelSectionMesher.build(edge, settings, s0, s1, lod, PackedVector4Array(), false, false)
		print("[bench] section %.0f m lod %d: %.2f ms, %d triangles" % [s1 - s0, lod, float(Time.get_ticks_usec() - t0) / 1000.0, sr.get("triangles", 0)])
	t0 = Time.get_ticks_usec()
	var acc := 0.0
	for i in 2000:
		var pr := TunnelProfile.make(edge, settings, s0 + float(i) * 0.03)
		acc += pr.floor_y(0.0)
	print("[bench] profile make %.1f us" % [float(Time.get_ticks_usec() - t0) / 2000.0])
	t0 = Time.get_ticks_usec()
	for i in 2000:
		acc += edge.project(edge.point_at(s0 + float(i) * 3.0) + Vector3(40.0, 0.0, 0.0)).x
	print("[bench] project onto the tunnel %.1f us" % [float(Time.get_ticks_usec() - t0) / 2000.0])
	quit()
