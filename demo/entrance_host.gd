extends MeshInstance3D
## The demo's host "mountain" for the tunnel entrance: a cliff face (+Z facing, at z = 0)
## with a plateau on top and flat ground in front. Its material has the tunnel cutout, so
## the TunnelEntrance on the cliff shows its own collar and mouth.

@export var cliff_height: float = 500.0
@export var ground_height: float = -30.0
@export var width: float = 6000.0


func _ready() -> void:
	var noise := FastNoiseLite.new()
	noise.frequency = 0.004
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := 20.0
	var half := width * 0.5
	# Cliff face: z wobbles a little, gently, so the mouth's flat collar still fits.
	var x := -half
	while x < half:
		var y := ground_height
		while y < cliff_height:
			var q := [Vector2(x, y), Vector2(x + step, y), Vector2(x + step, y + step), Vector2(x, y + step)]
			var pts := []
			for v in q:
				var vv: Vector2 = v
				var wob := noise.get_noise_2d(vv.x, vv.y) * 25.0 * smoothstep(150.0, 450.0, Vector2(vv.x, vv.y).length())
				pts.append(Vector3(vv.x, vv.y, wob))
			_quad(st, pts[0], pts[1], pts[2], pts[3])
			y += step
		x += step
	# Plateau and ground: big flat quads (cut into strips so lighting looks fine).
	var big := 400.0
	x = -half
	while x < half:
		var z := -9000.0
		while z < 0.0:
			_quad(st, Vector3(x, cliff_height, z + big), Vector3(x + big, cliff_height, z + big), Vector3(x + big, cliff_height, z), Vector3(x, cliff_height, z))
			z += big
		z = 0.0
		while z < 4000.0:
			_quad(st, Vector3(x, ground_height, z + big), Vector3(x + big, ground_height, z + big), Vector3(x + big, ground_height, z), Vector3(x, ground_height, z))
			z += big
		x += big
	st.generate_normals()
	mesh = st.commit()


## Adds a quad a-b-c-d, flipped if needed so it faces out of the mountain (+Z or up).
func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var n := (b - a).cross(c - a)
	var out := Vector3(0, 0, 1) if absf(n.y) < absf(n.z) else Vector3.UP
	if n.dot(out) > 0.0:
		for v in [a, c, b, a, d, c]:
			st.add_vertex(v)
	else:
		for v in [a, b, c, a, c, d]:
			st.add_vertex(v)
