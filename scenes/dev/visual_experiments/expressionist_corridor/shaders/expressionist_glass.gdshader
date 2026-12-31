// Expressionist painted window glass for dev visual experiment only.
// Evokes cold blue-grey reflective exterior, hazy pink-grey sky, and warm
// orange-red foliage hints seen through dark-mullioned school windows.
shader_type spatial;
render_mode cull_disabled;

uniform vec3 sky_top : source_color = vec3(0.28, 0.36, 0.48);
uniform vec3 sky_horizon : source_color = vec3(0.68, 0.56, 0.62);
uniform vec3 water_blue : source_color = vec3(0.32, 0.50, 0.66);
uniform vec3 foliage_red : source_color = vec3(0.76, 0.31, 0.22);
uniform float emission_energy : hint_range(0.0, 4.0) = 1.25;
uniform float glass_opacity : hint_range(0.15, 1.0) = 0.86;

varying vec3 v_world_pos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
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
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(11.3, 19.7);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Vertical gradient across window height (y ~ 0.9m to 2.5m on 1F).
	float h = clamp((v_world_pos.y - 0.90) / 1.65, 0.0, 1.0);
	float stroke = fbm(vec2(v_world_pos.z * 0.95, v_world_pos.y * 2.4));
	float smudge = fbm(vec2(v_world_pos.z * 2.1 + stroke * 0.7, v_world_pos.y * 1.5));

	// Hazy sky above, cold reflective blue-grey ground/courtyard below.
	vec3 col = mix(water_blue, sky_horizon, smoothstep(0.28, 0.65, h + (stroke - 0.5) * 0.20));
	col = mix(col, sky_top, smoothstep(0.62, 0.98, h));

	// Painterly orange-red / dusty pink foliage dabs near mid-horizon.
	float band = exp(-pow((h - 0.42) * 3.8, 2.0));
	float dab = smoothstep(0.46, 0.74, smudge) * band;
	col = mix(col, foliage_red, dab * 0.72);

	// Vertical rain/brush streaks and subtle dark glass-edge patina.
	float streak = vnoise(vec2(v_world_pos.z * 6.5, v_world_pos.y * 1.4));
	col *= 0.80 + 0.34 * streak;

	ALBEDO = col * 0.42;
	EMISSION = col * emission_energy;
	ROUGHNESS = 0.20;
	METALLIC = 0.0;
	ALPHA = glass_opacity;
}
