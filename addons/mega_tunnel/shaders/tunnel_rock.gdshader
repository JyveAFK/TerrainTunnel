shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// The tunnel rock: horizontal strata in reds, rusts, greys and creams, warped so the layers
// wander and tilt, with triplanar grain and bumps (no UV seams anywhere). The floor takes
// the biome's ground: paving and streets (residential), concrete (industrial), grass (park),
// the SolarPunkGlider field patchwork (farmland), wet mud and stone (pools), and a gravel
// river bed.
//
// Vertex data (see TunnelMesher): COLOR = residential, industrial, park, farmland weights;
// UV = metres along the tunnel, metres across from the middle; UV2 = pools weight, metres
// above the floor. Terraced sections (TunnelSectionMesher) also set CUSTOM0 = metres from
// the terrace's front edge, road on this terrace, ramp share, 1; roads run along the front
// of terraces and up the ramps between them.

#include "res://addons/mega_tunnel/shaders/tunnel_fields.gdshaderinc"

uniform sampler2D detail_noise : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_normal : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;

group_uniforms strata;
uniform vec3 strata_a : source_color = vec3(0.55, 0.24, 0.16); // deep red
uniform vec3 strata_b : source_color = vec3(0.68, 0.40, 0.26); // rust
uniform vec3 strata_c : source_color = vec3(0.47, 0.44, 0.42); // grey
uniform vec3 strata_d : source_color = vec3(0.74, 0.64, 0.50); // cream
uniform vec3 strata_e : source_color = vec3(0.30, 0.25, 0.24); // dark
uniform float strata_spacing = 16.0;  // Metres per layer (match TunnelSettings.ledge_spacing).
uniform float strata_warp = 6.0;     // How far the layers wander up and down (metres).
uniform float strata_tilt = 0.015;    // Dip of the layers.
uniform float grain_strength : hint_range(0.0, 1.0) = 0.35;
uniform float bump_strength : hint_range(0.0, 2.0) = 0.8;
uniform float ceiling_soot : hint_range(0.0, 1.0) = 0.35;
group_uniforms;

group_uniforms ground;
uniform vec3 bare_ground : source_color = vec3(0.56, 0.46, 0.38);
uniform vec3 paving : source_color = vec3(0.58, 0.55, 0.50);
uniform vec3 street : source_color = vec3(0.24, 0.24, 0.25);
uniform vec3 concrete : source_color = vec3(0.46, 0.45, 0.43);
uniform vec3 grass_a : source_color = vec3(0.26, 0.42, 0.14);
uniform vec3 grass_b : source_color = vec3(0.38, 0.52, 0.20);
uniform vec3 mud : source_color = vec3(0.42, 0.36, 0.28);
uniform vec3 river_bed : source_color = vec3(0.52, 0.48, 0.40);
uniform float channel_half_width = 20.0;
uniform float pool_widening = 2.5;
uniform float road_width = 9.0;
uniform vec3 road_line : source_color = vec3(0.78, 0.74, 0.62);
uniform vec3 terrace_kerb : source_color = vec3(0.62, 0.58, 0.52);
group_uniforms;

// Set per chunk by TunnelWorld when debug_lods is on: tints each detail level.
instance uniform float debug_lod = -1.0;

varying vec3 world_pos;
varying vec3 world_normal;
varying vec4 terrace;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	terrace = CUSTOM0;
}

vec3 strata_colour(float i) {
	float h = fract(sin(i * 12.9898) * 43758.5453);
	if (h < 0.24) return strata_a;
	if (h < 0.46) return strata_b;
	if (h < 0.68) return strata_c;
	if (h < 0.86) return strata_d;
	return strata_e;
}

// Triplanar sample of a grey texture.
float tri_grey(vec3 p, vec3 w, float scale) {
	return texture(detail_noise, p.zy / scale).r * w.x
		+ texture(detail_noise, p.xz / scale).r * w.y
		+ texture(detail_noise, p.xy / scale).r * w.z;
}

void fragment() {
	vec3 n = normalize(world_normal);
	vec3 w = pow(abs(n), vec3(4.0));
	w /= (w.x + w.y + w.z);
	vec3 p = world_pos;
	float dist = length(VERTEX);

	// Layers: height, warped by big slow noise and dipping gently.
	float big = texture(detail_noise, p.xz / 1400.0).r - 0.5;
	float mid = tri_grey(p, w, 90.0) - 0.5;
	float h = p.y + big * strata_warp * 2.0 + mid * 3.0 + p.x * strata_tilt;
	float band = h / strata_spacing;
	float bi = floor(band);
	float bf = fract(band);
	vec3 rock = mix(strata_colour(bi), strata_colour(bi + 1.0), smoothstep(0.82, 1.0, bf));
	// Thin sub-layers and a dark seam at each layer's base.
	float sub = sin(h * 2.1 + mid * 4.0) * 0.5 + 0.5;
	rock *= 0.88 + 0.16 * sub;
	rock *= mix(0.6, 1.0, smoothstep(0.0, 0.06, bf));
	float grain = tri_grey(p, w, 7.0);
	float grain2 = tri_grey(p, w, 31.0);
	rock *= 1.0 - grain_strength * 0.5 + grain_strength * (grain * 0.6 + grain2 * 0.4);
	// Soot and damp on the ceiling, dust on ledges.
	rock *= 1.0 - ceiling_soot * smoothstep(0.2, -0.7, n.y);
	rock = mix(rock, rock * 1.12 + vec3(0.03), smoothstep(0.75, 0.95, n.y) * 0.5);

	// The floor: blend to the biome's ground.
	float above = UV2.y;
	float floorness = smoothstep(0.6, 0.85, n.y) * (1.0 - smoothstep(3.0, 9.0, above));
	vec3 colour = rock;
	float rough = 0.92;
	if (floorness > 0.001) {
		float res = COLOR.r;
		float ind = COLOR.g;
		float park = COLOR.b;
		float farm = COLOR.a;
		float pools = UV2.x;
		float along = UV.x;
		float across = UV.y;
		float ch = channel_half_width * mix(1.0, pool_widening, pools);
		float n_fine = texture(detail_noise, p.xz / 9.0).r;
		float n_mid = texture(detail_noise, p.xz / 70.0).r;
		vec3 ground = bare_ground * (0.75 + 0.5 * n_mid) * (0.85 + 0.3 * grain);
		float bare = clamp(1.0 - res - ind - park - farm - pools, 0.0, 1.0);
		vec3 g = ground * bare;
		// Residential: paving, a street along each bank (cave-field floors) and cross streets.
		bool section = terrace.w > 0.5;
		float bank = abs(across) - ch;
		float lane = section ? 0.0 : 1.0 - smoothstep(4.0, 6.0, abs(bank - 9.0));
		float cross_st = 1.0 - smoothstep(3.0, 4.5, abs(mod(along, 120.0) - 60.0));
		vec3 town = paving * (0.85 + 0.3 * n_fine);
		town = mix(town, street * (0.9 + 0.2 * n_fine), max(lane, cross_st * step(0.0, bank)));
		g += town * res;
		// Industrial: concrete slabs with joints and oil stains.
		vec2 slab = abs(fract(vec2(along, across) / 12.0) - 0.5);
		float joint = smoothstep(0.47, 0.5, max(slab.x, slab.y));
		vec3 conc = concrete * (0.8 + 0.3 * n_mid) * (1.0 - 0.35 * joint) * (1.0 - 0.4 * smoothstep(0.62, 0.8, n_fine));
		g += conc * ind;
		// Park: grass.
		g += mix(grass_a, grass_b, n_mid) * (0.85 + 0.3 * n_fine) * park;
		// Farmland: the field patchwork.
		g += farm_ground(vec2(across, along), n_fine, n_mid, grass_a) * farm;
		// Pools: wet mud and stone.
		g += mud * (0.8 + 0.4 * n_fine) * pools;
		// Terraces: a pale kerb along each front edge, a road behind it, roads up the ramps.
		if (section) {
			float kerb = (1.0 - smoothstep(0.6, 1.2, terrace.x)) * (1.0 - step(0.01, terrace.z));
			float road_mid = 1.5 + road_width * 0.5;
			float on_road = (1.0 - smoothstep(road_width * 0.5 - 0.4, road_width * 0.5 + 0.4, abs(terrace.x - road_mid))) * terrace.y;
			on_road = max(on_road, smoothstep(0.82, 0.95, terrace.z) * terrace.y * step(n.y, 0.995));
			vec3 asphalt = street * (0.9 + 0.2 * n_fine);
			float dash = step(abs(terrace.x - road_mid), 0.15) * step(0.5, fract(along / 7.0)) * terrace.y;
			asphalt = mix(asphalt, road_line, dash);
			g = mix(g, asphalt, on_road);
			g = mix(g, terrace_kerb * (0.85 + 0.3 * n_fine), kerb * (1.0 - on_road));
		}
		// The river bed and banks.
		float bed = 1.0 - smoothstep(ch * 0.85, ch * 1.15, abs(across));
		g = mix(g, river_bed * (0.75 + 0.5 * n_fine), bed);
		colour = mix(rock, g, floorness);
		rough = mix(0.92, mix(0.85, 0.55, bed + pools * 0.5), floorness);
	}

	// Bumps: triplanar normal map, faded out with distance.
	vec3 bx = texture(detail_normal, p.zy / 19.0).rgb * 2.0 - 1.0;
	vec3 by = texture(detail_normal, p.xz / 19.0).rgb * 2.0 - 1.0;
	vec3 bz = texture(detail_normal, p.xy / 19.0).rgb * 2.0 - 1.0;
	vec3 bump = vec3(0.0, bx.y, bx.x) * w.x + vec3(by.x, 0.0, by.y) * w.y + vec3(bz.x, bz.y, 0.0) * w.z;
	float fade = bump_strength * (1.0 - floorness * 0.6) * smoothstep(900.0, 20.0, dist);
	vec3 nn = normalize(n + bump * fade);

	if (debug_lod >= 0.0) {
		vec3 tints[6] = vec3[](vec3(1.0, 0.2, 0.2), vec3(1.0, 0.7, 0.1), vec3(0.3, 1.0, 0.3), vec3(0.2, 0.8, 1.0), vec3(0.4, 0.3, 1.0), vec3(1.0, 0.3, 1.0));
		colour = mix(colour, tints[int(debug_lod) % 6] * 0.6, 0.6);
	}
	ALBEDO = colour;
	ROUGHNESS = rough;
	NORMAL = normalize((VIEW_MATRIX * vec4(nn, 0.0)).xyz);
}
