// Farmland fields, from SolarPunkGlider (https://github.com/JyveAFK/SolarPunkGlider,
// game/farm/farm_terrain.gdshader and game/farm/farmland.gd): the same patchwork of
// columns cut into offset rows (T-junctions like old enclosures), some fields split, each
// field and edge picking its crop and hedge from a hash. Here the grid is laid out in
// tunnel coordinates (metres across, metres along), with no mask: the farmland biome
// weight decides where it shows. TunnelFields (tunnel_fields.gd) mirrors farm_field() for
// placing the hedgerow trees: keep the two in step.

uniform int field_seed = 0;
uniform vec4 field_grid = vec4(58.0, 70.0, 150.0, 0.35); // column width, row min, row max, split share
uniform vec4 field_shares = vec4(0.35, 0.45, 0.05, 3.5); // tree-lined edges, hedges, woods, tree strip half-width
uniform vec3 pasture_color_a : source_color = vec3(0.33, 0.52, 0.17);
uniform vec3 pasture_color_b : source_color = vec3(0.45, 0.62, 0.21);
uniform vec3 rapeseed_color : source_color = vec3(0.86, 0.79, 0.2);
uniform vec3 hay_color : source_color = vec3(0.74, 0.66, 0.36);
uniform vec3 ploughed_color : source_color = vec3(0.44, 0.33, 0.23);
uniform vec3 young_crop_color : source_color = vec3(0.5, 0.66, 0.26);
uniform vec3 hedge_color : source_color = vec3(0.15, 0.3, 0.1);
uniform vec3 wood_floor_color : source_color = vec3(0.17, 0.2, 0.09);

uint farm_hash(int a, int b, int c) {
	uint h = uint(a) * 374761393u + uint(b) * 668265263u + uint(c) * 1274126177u + uint(field_seed) * 2246822519u;
	h = (h ^ (h >> 13u)) * 1103515245u;
	h = (h ^ (h >> 16u)) * 1540483477u;
	h ^= h >> 15u;
	return h >> 8u;
}

float farm_h01(int a, int b, int c) {
	return float(farm_hash(a, b, c)) / 16777216.0;
}

float farm_column_edge(int i) {
	return (float(i) + (farm_h01(i, 0, 1) - 0.5) * 0.5) * field_grid.x;
}

float farm_row_edge(int i, int j, float rh, float off) {
	return (float(j) + off + (farm_h01(i, j, 4) - 0.5) * 0.5) * rh;
}

int farm_edge_kind(float r) {
	return r < field_shares.x ? 2 : (r < field_shares.x + field_shares.y ? 1 : 0);
}

// (field kind, metres to the nearest edge, that edge's kind, shade).
vec4 farm_field(vec2 p) {
	int i = int(floor(p.x / field_grid.x));
	if (p.x < farm_column_edge(i)) {
		i -= 1;
	} else if (p.x >= farm_column_edge(i + 1)) {
		i += 1;
	}
	float left = farm_column_edge(i);
	float right = farm_column_edge(i + 1);
	float rh = mix(field_grid.y, field_grid.z, farm_h01(i, 0, 2));
	float off = farm_h01(i, 0, 3);
	int j = int(floor(p.y / rh - off));
	if (p.y < farm_row_edge(i, j, rh, off)) {
		j -= 1;
	} else if (p.y >= farm_row_edge(i, j + 1, rh, off)) {
		j += 1;
	}
	float bottom = farm_row_edge(i, j, rh, off);
	float top = farm_row_edge(i, j + 1, rh, off);
	int left_kind = farm_edge_kind(farm_h01(i, 0, 7));
	int right_kind = farm_edge_kind(farm_h01(i + 1, 0, 7));
	int k = 0;
	if (farm_h01(i, j, 5) < field_grid.w) {
		float mid = mix(left, right, 0.4 + 0.2 * farm_h01(i, j, 6));
		int split_kind = farm_edge_kind(farm_h01(i, j, 9));
		if (p.x >= mid) {
			k = 1;
			left = mid;
			left_kind = split_kind;
		} else {
			right = mid;
			right_kind = split_kind;
		}
	}
	float r = farm_h01(i, j * 2 + k, 10);
	float kind = 0.0;
	if (r < field_shares.z) {
		kind = 6.0;
	} else {
		float t = (r - field_shares.z) / (1.0 - field_shares.z);
		kind = t < 0.42 ? 0.0 : (t < 0.52 ? 1.0 : (t < 0.64 ? 2.0 : (t < 0.74 ? 3.0 : (t < 0.9 ? 4.0 : 5.0))));
	}
	float e = p.x - left;
	int ek = left_kind;
	if (right - p.x < e) {
		e = right - p.x;
		ek = right_kind;
	}
	if (p.y - bottom < e) {
		e = p.y - bottom;
		ek = farm_edge_kind(farm_h01(i, j, 8));
	}
	if (top - p.y < e) {
		e = top - p.y;
		ek = farm_edge_kind(farm_h01(i, j + 1, 8));
	}
	return vec4(kind, e, float(ek), farm_h01(i, j * 2 + k, 11));
}

// How much of a pixel the strip along an edge covers, e metres from the edge. The strip runs on across the edge, as the
// field on the other side paints its half: stopping at 0 leaves a pale line along the middle.
float farm_strip(float e, float halfw, float pw) {
	return clamp((min(e + pw * 0.5, halfw) - max(e - pw * 0.5, -halfw)) / pw, 0.0, 1.0);
}

float farm_stripes(float x, float period) {
	float fw = fwidth(x) / period;
	return (0.5 + 0.5 * sin(x * TAU / period)) * (1.0 - smoothstep(0.25, 0.6, fw));
}

// The ground colour of the farmland at p = (metres across, metres along).
vec3 farm_ground(vec2 p, float n_fine, float n_mid, vec3 bank) {
	vec4 f = farm_field(p);
	int kind = int(f.x + 0.5);
	float shade = f.w;
	vec3 crop = mix(pasture_color_a, pasture_color_b, shade);
	if (kind == 1) {
		crop = rapeseed_color * (0.92 + 0.12 * shade);
	} else if (kind == 2) {
		crop = hay_color * (0.9 + 0.15 * shade) * (0.94 + 0.12 * farm_stripes(p.y, 9.0));
	} else if (kind == 3) {
		crop = ploughed_color * (0.9 + 0.15 * shade) * (0.8 + 0.3 * farm_stripes(p.y, 1.6));
	} else if (kind == 4) {
		crop = young_crop_color * (0.88 + 0.12 * shade) * mix(1.0, 0.8 + 0.3 * farm_stripes(p.y, 2.4), 0.8);
	} else if (kind == 5) {
		crop = mix(pasture_color_a, pasture_color_b, 0.7) * (0.9 + 0.2 * farm_stripes(p.y, 12.0));
	} else if (kind == 6) {
		crop = wood_floor_color * (0.8 + 0.4 * n_fine);
	}
	crop *= 0.85 + 0.3 * n_mid;
	float pw = max(fwidth(p.x) + fwidth(p.y), 0.05);
	int ek = int(f.z + 0.5);
	if (ek == 1) {
		crop = mix(crop, hedge_color * (0.8 + 0.4 * n_fine), farm_strip(f.y, 1.4 + n_fine * 0.5, pw));
	} else if (ek == 2) {
		crop = mix(crop, wood_floor_color * (0.8 + 0.4 * n_fine), farm_strip(f.y, field_shares.w, pw) * 0.8);
	}
	return crop;
}
