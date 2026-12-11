extends SceneTree
## Times the cave field and one chunk build on this machine (single thread):
## godot --headless --path . -s tools/bench_field.gd
## Send the printed lines back if asked.

func _init() -> void:
	var settings: TunnelSettings = load("res://demo/tunnel_settings.tres")
	settings.prepare()
	var net := TunnelNetwork.new(settings)
	net.ensure(Vector3.ZERO, 4000.0)
	var edge: TunnelEdge = null
	for e in net.all_edges():
		if (e as TunnelEdge).kind == TunnelEdge.Kind.MAIN:
			edge = e
			break
	var at := edge.length * 0.5
	var c := edge.point_at(at)
	var wall := c + edge.right_at(at) * edge.floor_half_width_at(at)
	var box := AABB(wall, Vector3.ZERO).grow(40.0)
	var edges := net.edges_near(box)
	print("[bench] edges near a wall point: %d" % edges.size())
	var field := TunnelField.new(settings, edges, [], wall, true, box)
	var n := 20000
	var t0 := Time.get_ticks_usec()
	var acc := 0.0
	for i in n:
		acc += settings.wall_noise(wall + Vector3(i % 30, (i / 30) % 30, i / 900))
	var t_noise := float(Time.get_ticks_usec() - t0) / n
	t0 = Time.get_ticks_usec()
	for i in n:
		acc += field.distance(wall + Vector3(i % 30, (i / 30) % 30, i / 900) * 0.5)
	var t_dist := float(Time.get_ticks_usec() - t0) / n
	print("[bench] wall noise %.2f us, field distance %.2f us per sample" % [t_noise, t_dist])
	for size in [32.0, 128.0, 512.0]:
		var origin := (wall - Vector3(size, size, size) * 0.5).snapped(Vector3(size, size, size))
		var f2 := TunnelField.new(settings, net.edges_near(AABB(origin, Vector3(size, size, size)).grow(8.0)), [], origin + Vector3(size, size, size) * 0.5, true)
		t0 = Time.get_ticks_usec()
		var r := TunnelMesher.build(f2, origin, size, 16)
		print("[bench] chunk %.0f m: %.1f ms, %d field samples, %d triangles" % [size, float(Time.get_ticks_usec() - t0) / 1000.0, r.get("evals", 0), r.get("triangles", 0)])
	quit()
