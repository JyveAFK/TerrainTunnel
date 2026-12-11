shader_type spatial;
render_mode cull_back;
// A plain rock shader for the demo's mountain, with the tunnel cutout: its surface is hidden
// over the tunnel mouth, where the tunnel's own collar takes over.

#include "res://addons/mega_tunnel/shaders/tunnel_cutout.gdshaderinc"

uniform vec3 rock_colour : source_color = vec3(0.5, 0.36, 0.28);
uniform vec3 grass_colour : source_color = vec3(0.3, 0.42, 0.18);

varying vec3 tunnel_world_pos;
varying vec3 world_normal;

void vertex() {
	tunnel_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	if (tunnel_cut(tunnel_world_pos)) {
		discard;
	}
	vec3 n = normalize(world_normal);
	float band = sin(tunnel_world_pos.y * 0.4 + sin(tunnel_world_pos.x * 0.01) * 3.0) * 0.5 + 0.5;
	vec3 rock = rock_colour * (0.8 + 0.3 * band);
	ALBEDO = mix(rock, grass_colour, smoothstep(0.8, 0.95, n.y));
	ROUGHNESS = 0.9;
}
