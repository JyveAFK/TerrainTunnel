shader_type spatial;
render_mode cull_back, diffuse_burley;
// The props: plain vertex colours (as the placeholder models are made), tinted per
// instance. Windows (vertex alpha about 0.5 in the placeholders) glow warmly, so towns
// light up in the dark tunnel.

uniform float window_glow : hint_range(0.0, 8.0) = 1.6;
uniform vec3 window_colour : source_color = vec3(1.0, 0.78, 0.45);
uniform float lit_share : hint_range(0.0, 1.0) = 0.55; // Share of windows that are lit.

varying vec3 local_pos;
varying float instance_seed;

void vertex() {
	local_pos = VERTEX;
	instance_seed = fract(sin(dot(MODEL_MATRIX[3].xyz, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void fragment() {
	vec3 c = COLOR.rgb;
	ALBEDO = c;
	ROUGHNESS = 0.85;
	if (COLOR.a < 0.75) {
		// A window: lit or dark, picked per window cell from its position.
		vec3 cell = floor(local_pos * vec3(0.8, 0.35, 0.8));
		float r = fract(sin(dot(cell, vec3(12.9898, 78.233, 37.719)) + instance_seed * 91.7) * 43758.5453);
		float lit = step(r, lit_share);
		ALBEDO = mix(c * 0.4, window_colour * 0.6, lit);
		EMISSION = window_colour * window_glow * lit;
		ROUGHNESS = 0.2;
	}
}
