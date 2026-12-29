shader_type canvas_item;

uniform float grain_strength : hint_range(0.0, 0.2) = 0.024;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.34;
uniform float pulse_strength : hint_range(0.0, 1.0) = 0.0;
uniform float pulse_speed : hint_range(0.5, 10.0) = 4.2;
uniform vec4 pulse_tint : source_color = vec4(0.32, 0.07, 0.06, 1.0);

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 centered = UV - vec2(0.5);
	float dist = length(centered * vec2(1.18, 1.0));
	float edge = smoothstep(0.34, 0.88, dist);

	float t_step = floor(TIME * 14.0);
	float grain = (hash12(FRAGCOORD.xy + vec2(t_step * 17.3, t_step * 31.7)) - 0.5) * grain_strength;

	float pulse_wave = 0.5 + 0.5 * sin(TIME * pulse_speed);
	float pulse = edge * pulse_strength * (0.45 + 0.55 * pulse_wave);

	float vignette_alpha = edge * vignette_strength;
	float total_alpha = clamp(vignette_alpha + pulse * 0.42 + abs(grain) * 0.65, 0.0, 0.82);

	vec3 base_rgb = mix(vec3(0.0), pulse_tint.rgb, clamp(pulse * 0.85, 0.0, 1.0));
	vec3 final_rgb = clamp(base_rgb + vec3(grain * 0.5), vec3(0.0), vec3(1.0));

	COLOR = vec4(final_rgb, total_alpha);
}
