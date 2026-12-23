// Smooth changes of detail (TunnelWorld.swap_style). The built-in rock shader uses this; to give
// your own roof or floor shader the same, define the style before including this file,
//     #define SWAP_EASE      (or SWAP_FADE, whichever swap_style is)
//     #include "res://addons/mega_tunnel/shaders/tunnel_swap.gdshaderinc"
// then in vertex():   swap_ease_vertex(VERTEX, NORMAL, CUSTOM2, CUSTOM3);
// and in fragment():  if (!IN_SHADOW_PASS && swap_hides(FRAGCOORD.xy)) { discard; }
// (the first for SWAP_EASE, the second for SWAP_FADE). Without either #define this adds nothing.

#if defined(SWAP_EASE) || defined(SWAP_FADE)
uniform float swap_clock = 0.0; // Seconds, from TunnelWorld.
uniform float swap_seconds = 0.5;

float swap_progress(float start) {
	return smoothstep(0.0, 1.0, (swap_clock - start) / swap_seconds);
}
#endif

#ifdef SWAP_EASE
// x, y: the shape it comes from and goes to, in levels coarser than the piece (0 = its own).
// z: when it began.
instance uniform vec3 swap_ease = vec3(0.0, 0.0, -100.0);

// The normal packed in a shape's w by TunnelSectionMesher._pack_normal() (0 = none stored).
vec3 swap_normal(float packed, vec3 own) {
	if (packed < 0.5) {
		return own;
	}
	vec2 o = vec2(floor(packed / 4096.0), mod(packed, 4096.0)) / 4095.0 * 2.0 - 1.0;
	vec3 n = vec3(o, 1.0 - abs(o.x) - abs(o.y));
	float t = max(-n.z, 0.0);
	n.x += n.x >= 0.0 ? -t : t;
	n.y += n.y >= 0.0 ? -t : t;
	return normalize(n);
}

vec4 swap_shape(vec4 one, vec4 two, float levels) {
	return levels < 0.5 ? vec4(0.0) : (levels < 1.5 ? one : two);
}

// one, two: how far the point moves, and its packed normal, 1 and 2 levels coarser.
void swap_ease_vertex(inout vec3 vertex, inout vec3 normal, vec4 one, vec4 two) {
	float t = swap_progress(swap_ease.z);
	if ((swap_ease.x > 0.0 && t < 1.0) || swap_ease.y > 0.0) {
		vec4 a = swap_shape(one, two, swap_ease.x);
		vec4 b = swap_shape(one, two, swap_ease.y);
		vertex += mix(a.xyz, b.xyz, t);
		normal = normalize(mix(swap_normal(a.w, normal), swap_normal(b.w, normal), t));
	}
}
#endif

#ifdef SWAP_FADE
// x: 1 fading in, -1 fading out, 0 neither. y: when it began.
instance uniform vec2 swap_fade = vec2(0.0);

// The new piece takes exactly the pixels the old one gives up.
bool swap_hides(vec2 pixel) {
	if (swap_fade.x == 0.0) {
		return false;
	}
	float dither = fract(52.9829189 * fract(dot(floor(pixel), vec2(0.06711056, 0.00583715))));
	return (dither < swap_progress(swap_fade.y)) != (swap_fade.x > 0.0);
}
#endif
