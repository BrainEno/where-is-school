// Expressionist oil-painting surface shader for dev visual experiment only.
// Replaces flat Toon shading with layered multi-directional brushwork, broken
// palette-knife paint patches, impasto normal relief, and chromatic shadows.
shader_type spatial;
render_mode cull_disabled;

uniform vec3 base_color : source_color = vec3(0.74, 0.56, 0.64);
uniform vec3 wash_color : source_color = vec3(0.42, 0.24, 0.36);
uniform vec3 accent_color : source_color = vec3(0.48, 0.60, 0.72);
uniform vec3 stain_color : source_color = vec3(0.58, 0.11, 0.15);
uniform vec3 shadow_tint : source_color = vec3(0.11, 0.06, 0.16);

uniform float stroke_scale : hint_range(0.2, 8.0) = 1.55;
uniform float stroke_anisotropy : hint_range(1.0, 12.0) = 3.4;
uniform float stroke_angle : hint_range(-3.14159, 3.14159) = 0.24;
uniform float wash_strength : hint_range(0.0, 1.0) = 0.68;
uniform float accent_strength : hint_range(0.0, 1.0) = 0.38;
uniform float stain_strength : hint_range(0.0, 1.0) = 0.0;
uniform float impasto_strength : hint_range(0.0, 1.5) = 0.58;
uniform float knife_scrape : hint_range(0.0, 1.0) = 0.52;
uniform float edge_grime : hint_range(0.0, 1.0) = 0.48;
uniform float floor_y = 0.0;
uniform float wall_height = 3.35;

uniform float roughness_base : hint_range(0.15, 1.0) = 0.84;
uniform float roughness_var : hint_range(0.0, 0.6) = 0.24;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.0;
uniform float emission_boost : hint_range(0.0, 2.0) = 0.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
		mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.04 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

// Painterly Voronoi patch value: breaks smooth noise into choppy oil-paint dabs.
float paint_dab(vec2 p) {
	vec2 n = floor(p);
	vec2 f = fract(p);
	float best_d = 8.0;
	float best_v = 0.5;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = hash22(n + g);
			vec2 r = g + o - f;
			float d = dot(r, r);
			if (d < best_d) {
				best_d = d;
				best_v = hash12(n + g + vec2(4.7, 9.2));
			}
		}
	}
	return best_v;
}

vec2 rotate2d(vec2 p, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Multi-directional oil strokes + broken palette-knife dabs on a 2D plane.
vec3 sample_oil_plane(vec2 uv) {
	float warp_x = fbm(uv * 0.45 + vec2(3.2, 7.8)) - 0.5;
	float warp_y = fbm(uv * 0.45 + vec2(14.6, 2.1)) - 0.5;
	vec2 warped = uv + vec2(warp_x, warp_y) * 0.38;

	// Pass A: primary diagonal/vertical broad brush strokes.
	vec2 uv_a = rotate2d(warped, stroke_angle);
	float stroke_a = fbm(vec2(uv_a.x * stroke_scale, uv_a.y * stroke_scale * stroke_anisotropy));

	// Pass B: cross-angled palette-knife dabs (breaks any continuous wavy stripe).
	vec2 uv_b = rotate2d(warped, stroke_angle - 1.15);
	float dab_cell = paint_dab(vec2(uv_b.x * stroke_scale * 1.6, uv_b.y * stroke_scale * stroke_anisotropy * 0.9));
	float stroke_b = vnoise(vec2(uv_b.x * stroke_scale * 1.2 + dab_cell * 0.4, uv_b.y * stroke_scale * stroke_anisotropy * 1.1));

	float cross_mask = smoothstep(0.32, 0.70, fbm(uv * 0.62 + vec2(8.1, 2.4)));
	float broad = mix(stroke_a, mix(stroke_b, dab_cell, 0.48), cross_mask * 0.58);

	// Palette-knife stepped ridges + fine bristle tooth.
	float knife = smoothstep(0.34, 0.70, mix(dab_cell, stroke_a, 0.42));
	float bristle = vnoise(vec2(uv_a.x * stroke_scale * 3.6, uv_a.y * stroke_scale * stroke_anisotropy * 4.5));
	float tooth = vnoise(uv * 22.0) * 0.6 + vnoise(uv * 46.0) * 0.4;

	float height = mix(broad, knife, knife_scrape * 0.50) * 0.66 + bristle * 0.22 + tooth * 0.12;
	return vec3(broad, knife, height);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 wn = abs(normalize(v_world_normal));
	vec3 blend = pow(wn, vec3(4.0));
	blend /= max(blend.x + blend.y + blend.z, 0.0001);

	vec3 sx = sample_oil_plane(v_world_pos.zy);
	vec3 sy = sample_oil_plane(v_world_pos.xz);
	vec3 sz = sample_oil_plane(v_world_pos.xy);
	vec3 oil = sx * blend.x + sy * blend.y + sz * blend.z;

	float broad = oil.x;
	float knife = oil.y;
	float impasto_h = oil.z;

	// Large-scale emotional colour-field washes across walls and floor.
	vec2 macro_uv = v_world_pos.xz * 0.26 + vec2(v_world_pos.y * 0.24, -v_world_pos.y * 0.16);
	float macro_wash = fbm(macro_uv);
	float cool_patch = fbm(macro_uv * 1.40 + vec2(9.4, 4.7));

	vec3 col = mix(base_color, wash_color, smoothstep(0.28, 0.78, macro_wash) * wash_strength);
	col = mix(col, accent_color, smoothstep(0.48, 0.84, cool_patch) * accent_strength);

	// Brushstroke pigment separation: darker dragged troughs, chalky loaded ridges.
	float ridge = (broad - 0.5) * 0.38 + (knife - 0.5) * 0.30 * knife_scrape;
	col *= 1.0 + ridge;
	col = mix(col, col * vec3(1.08, 0.98, 1.04), smoothstep(0.60, 0.88, knife) * 0.26);

	// Optional crimson/dark-red smeared paint stains (strongest on floor).
	if (stain_strength > 0.001) {
		vec2 stain_uv = rotate2d(v_world_pos.xz * 0.48, -0.42);
		float s_warp = fbm(stain_uv * 1.15 + vec2(5.1, 11.3));
		float smear = fbm(vec2(stain_uv.x * 0.78 + s_warp * 0.85, stain_uv.y * 2.1));
		float smear_mask = smoothstep(0.50, 0.74, smear) * stain_strength;
		float patch_gate = smoothstep(0.32, 0.70, vnoise(v_world_pos.xz * 0.24 + vec2(2.3, 6.1)));
		col = mix(col, stain_color * (0.80 + 0.40 * knife), smear_mask * patch_gate);
	}

	// Grounding grime & charcoal-umber wash at wall bases and upper cornices.
	float rel_y = clamp((v_world_pos.y - floor_y) / max(wall_height, 0.5), 0.0, 1.0);
	float base_dark = (1.0 - smoothstep(0.0, 0.22, rel_y)) * (0.55 + 0.45 * broad);
	float top_dark = smoothstep(0.82, 1.0, rel_y) * (0.45 + 0.55 * macro_wash);
	float grime_mask = clamp((base_dark * 0.70 + top_dark * 0.48) * edge_grime, 0.0, 0.78);
	col = mix(col, shadow_tint * 1.35, grime_mask * (1.0 - blend.y * 0.65));

	// Distance-attenuated impasto normal perturbation so closeups feel thick without distant aliasing.
	float cam_dist = length(CAMERA_POSITION_WORLD - v_world_pos);
	float dist_fade = 1.0 - smoothstep(6.0, 22.0, cam_dist);
	float dh_dx = dFdx(impasto_h);
	float dh_dy = dFdy(impasto_h);
	vec3 dp_dx = dFdx(v_world_pos);
	vec3 dp_dy = dFdy(v_world_pos);
	vec3 surf_grad = normalize(cross(dp_dy, NORMAL) * dh_dx + cross(NORMAL, dp_dx) * dh_dy + vec3(0.00001));
	float grad_mag = clamp(length(vec2(dh_dx, dh_dy)) * 14.0, 0.0, 1.0);
	NORMAL = normalize(NORMAL - surf_grad * impasto_strength * grad_mag * 0.38 * mix(0.28, 1.0, dist_fade));

	ALBEDO = clamp(col, vec3(0.02), vec3(1.0));
	ROUGHNESS = clamp(roughness_base + (0.5 - impasto_h) * roughness_var - knife * 0.14 * stain_strength, 0.20, 0.98);
	METALLIC = metallic_val;
	SPECULAR = 0.34;
	if (emission_boost > 0.001) {
		EMISSION = ALBEDO * emission_boost;
	}
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lit = smoothstep(-0.20, 0.65, ndl);
	float wrap = clamp((ndl + 0.38) / 1.38, 0.0, 1.0);
	float diffuse_term = mix(wrap, lit, 0.45);

	// Chromatic shadow lift: unlit faces read as velvety deep purple-umber oil paint.
	vec3 lit_rgb = LIGHT_COLOR * ATTENUATION * diffuse_term * 0.92;
	vec3 shadow_fill = shadow_tint * (1.0 - diffuse_term) * 0.28 * ATTENUATION;
	DIFFUSE_LIGHT += (lit_rgb + shadow_fill) / PI;

	// Subtle oil-varnish sheen on grazing highlights (impasto ridges & stained floor).
	vec3 half_vec = normalize(LIGHT + VIEW);
	float ndh = max(dot(NORMAL, half_vec), 0.0);
	float spec_pow = mix(8.0, 38.0, 1.0 - ROUGHNESS);
	float spec = pow(ndh, spec_pow) * (1.0 - ROUGHNESS) * 0.28;
	SPECULAR_LIGHT += LIGHT_COLOR * ATTENUATION * spec * max(ndl, 0.0);
}
