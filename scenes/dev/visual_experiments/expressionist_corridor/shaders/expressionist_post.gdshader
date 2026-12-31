// Subtle expressionist canvas & oil-brush post-process for dev experiment only.
// Breaks rigid 3D polygon edges with directional paint micro-smear, adds woven
// linen canvas tooth, and deepens shadows toward purple-black chiaroscuro.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform float brush_smear : hint_range(0.0, 2.5) = 0.85;
uniform float canvas_tooth : hint_range(0.0, 0.25) = 0.065;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.42;
uniform float shadow_purple : hint_range(0.0, 0.6) = 0.22;
uniform float warmth_split : hint_range(0.0, 0.4) = 0.12;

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

void fragment() {
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 uv = SCREEN_UV;

	// Local painterly stroke direction jittered by coarse noise so edges feel hand-brushed.
	float angle = (vnoise(uv * vec2(26.0, 18.0)) - 0.5) * 1.4 + 0.32;
	vec2 dir = vec2(cos(angle), sin(angle)) * px * brush_smear;
	vec2 perp = vec2(-dir.y, dir.x) * 0.55;

	vec3 c0 = texture(screen_tex, uv).rgb;
	vec3 c1 = texture(screen_tex, uv + dir).rgb;
	vec3 c2 = texture(screen_tex, uv - dir).rgb;
	vec3 c3 = texture(screen_tex, uv + dir * 1.9 + perp).rgb;
	vec3 c4 = texture(screen_tex, uv - dir * 1.9 - perp).rgb;

	// Edge-aware painterly blend: smudge similar pigments, preserve bold dark contours.
	float w1 = exp(-length(c1 - c0) * 6.5);
	float w2 = exp(-length(c2 - c0) * 6.5);
	float w3 = exp(-length(c3 - c0) * 8.0) * 0.55;
	float w4 = exp(-length(c4 - c0) * 8.0) * 0.55;
	vec3 col = (c0 + c1 * w1 + c2 * w2 + c3 * w3 + c4 * w4) / (1.0 + w1 + w2 + w3 + w4);

	// Woven linen canvas grain + uneven impasto speckle.
	vec2 sc = uv / px;
	float weave_x = sin(sc.x * 1.35 + vnoise(sc * 0.08) * 1.4);
	float weave_y = sin(sc.y * 1.35 + vnoise(sc * 0.08 + vec2(9.1, 3.4)) * 1.4);
	float tooth = (weave_x * weave_y) * 0.5 + (vnoise(sc * 0.22) - 0.5);
	col *= 1.0 + tooth * canvas_tooth;

	// Chromatic chiaroscuro grading: shadows sink toward purple-black, midtones keep magenta/cool split.
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	float dark_mask = 1.0 - smoothstep(0.04, 0.42, lum);
	col = mix(col, col * vec3(0.86, 0.62, 1.04) + vec3(0.025, 0.006, 0.042), dark_mask * shadow_purple);

	float mid_mask = smoothstep(0.18, 0.55, lum) * (1.0 - smoothstep(0.65, 0.95, lum));
	col *= mix(vec3(1.0), vec3(1.05, 0.95, 1.04), mid_mask * warmth_split);

	// Painterly dark-violet corner vignette.
	vec2 centered = (uv - vec2(0.5)) * vec2(1.18, 1.08);
	float vig = smoothstep(0.46, 0.98, length(centered));
	col = mix(col, vec3(0.045, 0.018, 0.068), vig * vignette_strength);

	COLOR = vec4(clamp(col, vec3(0.0), vec3(1.0)), 1.0);
}
