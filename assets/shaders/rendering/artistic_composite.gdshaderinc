// Where Is School — 艺术化合成层的实现。被两个变体包含：
//
//   artistic_composite.gdshader        全模块（桌面 Forward+ / Mobile）
//   artistic_composite_lite.gdshader   Performance 档：只留调色、墨色、颗粒、暗角
//
// 每个模块都由一个 #ifdef 包住：变体不定义某个宏时，那一段代码**不参与编译**，
// 而不是「算完再乘 0」。这是「模块化」在这套框架里最具体的含义。
//
// 采样的是本合成层之下的画面（`hint_screen_texture`）。合成层在 CanvasLayer -4，
// 因此在它之上的 3D 世界滤镜（脑震荡 -2、stench -3）、交互描边（0）与 UI 都不会被
// 调色 —— 这是层序协议，由 tests/rendering_artistic_layer_test.gd 断言。

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
// 屏幕像素的 UV 尺寸，用于边缘采样半径。控制器按 viewport 大小写入。
uniform vec2 pixel_size = vec2(0.000625, 0.001111);
// 合成层的整体强度：0 时输出原样（控制器在此情况下会直接隐藏节点，不进入本 shader）。
uniform float strength : hint_range(0.0, 1.0) = 1.0;
// 合成层自己的时钟（秒）。控制器在需要动画（流动/颗粒）时每帧写入；
// 静止的画面不更新它，画面就不该有呼吸。
uniform float flow_time = 0.0;

// --- 调色 -----------------------------------------------------------------------
uniform float exposure = 1.0;
uniform vec3 lift = vec3(0.0);
uniform vec3 gamma = vec3(1.0);
uniform vec3 gain = vec3(1.0);
uniform float saturation = 1.0;
uniform float contrast = 1.0;
uniform float temperature : hint_range(-1.0, 1.0) = 0.0;
uniform vec3 shadow_tint = vec3(0.0);
uniform vec3 highlight_tint = vec3(0.0);
uniform float split_strength : hint_range(0.0, 1.0) = 0.0;
uniform float split_balance : hint_range(0.0, 1.0) = 0.5;

// --- 墨色 -----------------------------------------------------------------------
uniform float ink : hint_range(0.0, 1.0) = 0.0;
uniform vec3 ink_color : source_color = vec3(0.09, 0.08, 0.12);

// --- 边缘 -----------------------------------------------------------------------
#ifdef ARTISTIC_EDGE
uniform float edge : hint_range(0.0, 1.0) = 0.0;
uniform vec3 edge_color : source_color = vec3(0.06, 0.05, 0.07);
uniform float edge_threshold : hint_range(0.0, 1.0) = 0.12;
#endif

// --- 颗粒 -----------------------------------------------------------------------
#ifdef ARTISTIC_GRAIN
uniform float grain : hint_range(0.0, 1.0) = 0.0;
uniform float grain_scale = 900.0;
#endif

// --- 色差 -----------------------------------------------------------------------
#ifdef ARTISTIC_CHROMA
uniform float chroma : hint_range(0.0, 0.03) = 0.0;
#endif

// --- 流动扰动 -------------------------------------------------------------------
#ifdef ARTISTIC_FLOW
uniform float flow_strength : hint_range(0.0, 0.05) = 0.0;
uniform float flow_scale = 6.0;
uniform float instability : hint_range(0.0, 1.0) = 0.0;
#endif

// --- 暗角 / 套色 ----------------------------------------------------------------
#ifdef ARTISTIC_VIGNETTE
uniform float vignette : hint_range(0.0, 1.0) = 0.0;
uniform float vignette_start : hint_range(0.0, 1.0) = 0.55;
#endif
#ifdef ARTISTIC_MISREGISTER
uniform float misregistration : hint_range(0.0, 0.01) = 0.0;
#endif

const float LUMA_R = 0.2126;
const float LUMA_G = 0.7152;
const float LUMA_B = 0.0722;

float luma(vec3 c) {
	return dot(c, vec3(LUMA_R, LUMA_G, LUMA_B));
}

float hash21(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yxz + 33.33);
	return fract((q.x + q.y) * q.z);
}

// 两倍频的平滑值噪声，用于流场。
float value_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 t = fract(p);
	t = t * t * (3.0 - 2.0 * t);
	float a = mix(hash21(cell), hash21(cell + vec2(1.0, 0.0)), t.x);
	float b = mix(hash21(cell + vec2(0.0, 1.0)), hash21(cell + vec2(1.0, 1.0)), t.x);
	return mix(a, b, t.y);
}

#ifdef ARTISTIC_FLOW
// 低频流场 + 偶发抖动。返回 UV 偏移量。
vec2 flow_offset(vec2 uv, float time) {
	vec2 p = uv * flow_scale;
	float warp = value_noise(p + vec2(time * 0.37, time * 0.21));
	float warp2 = value_noise(p * 1.7 - vec2(time * 0.19, time * 0.31));
	vec2 direction = vec2(warp, warp2) - 0.5;
	// 抖动：一层比流动更快、更小的噪声，乘 instability。它不是随机闪帧，
	// 而是让画面偶尔「呼吸」一下，幅度仍受 flow_strength 总闸控制。
	float jitter = value_noise(p * 3.1 + vec2(time * 1.7, -time * 1.3)) - 0.5;
	vec2 offset = direction * flow_strength * 2.0;
	offset += vec2(jitter, -jitter) * flow_strength * instability;
	return offset;
}
#endif

// 曝光 → lift/gamma/gain → 色温 → 分离色调。
vec3 grade(vec3 colour) {
	colour *= max(exposure, 0.001);
	// lift/gamma/gain，在 0..1 的显示域上做（采样到的已是色调映射后的画面）。
	colour = colour * (gain - lift) + lift;
	colour = pow(max(colour, vec3(0.0)), 1.0 / max(gamma, vec3(0.001)));
	if (temperature != 0.0) {
		// 类黑体位移：暖端加红减蓝，冷端相反。
		vec3 warm = vec3(1.0 + 0.10 * temperature, 1.0 + 0.02 * temperature, 1.0 - 0.12 * temperature);
		colour = clamp(colour * warm, vec3(0.0), vec3(1.0));
	}
	if (split_strength > 0.0) {
		float l = luma(colour);
		float shadow_weight = 1.0 - smoothstep(0.0, split_balance, l);
		float highlight_weight = smoothstep(split_balance, 1.0, l);
		colour += shadow_tint * shadow_weight * split_strength;
		colour += highlight_tint * highlight_weight * split_strength;
	}
	// 饱和度与对比度：对比度围绕 0.18 中灰展开，避免整幅画面被压暗。
	float l = luma(colour);
	colour = mix(vec3(l), colour, saturation);
	vec3 pivot = vec3(0.18);
	colour = (colour - pivot) * contrast + pivot;
	return clamp(colour, vec3(0.0), vec3(1.0));
}

#ifdef ARTISTIC_EDGE
// 亮度 Sobel。只读 8 个邻域样本；`edge` 为 0 时整段不参与编译。
float edge_mask(vec2 uv) {
	float tl = luma(texture(screen, uv + pixel_size * vec2(-1.0, 1.0)).rgb);
	float tc = luma(texture(screen, uv + pixel_size * vec2(0.0, 1.0)).rgb);
	float tr = luma(texture(screen, uv + pixel_size * vec2(1.0, 1.0)).rgb);
	float ml = luma(texture(screen, uv + pixel_size * vec2(-1.0, 0.0)).rgb);
	float mr = luma(texture(screen, uv + pixel_size * vec2(1.0, 0.0)).rgb);
	float bl = luma(texture(screen, uv + pixel_size * vec2(-1.0, -1.0)).rgb);
	float bc = luma(texture(screen, uv + pixel_size * vec2(0.0, -1.0)).rgb);
	float br = luma(texture(screen, uv + pixel_size * vec2(1.0, -1.0)).rgb);
	float gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
	float gy = (tl + 2.0 * tc + tr) - (bl + 2.0 * bc + br);
	return clamp(sqrt(gx * gx + gy * gy), 0.0, 1.0);
}
#endif

void fragment() {
	vec2 uv = SCREEN_UV;

#ifdef ARTISTIC_FLOW
	if (flow_strength > 0.0) {
		uv += flow_offset(SCREEN_UV, flow_time);
	}
#endif

	vec3 colour = texture(screen, uv).rgb;

#ifdef ARTISTIC_MISREGISTER
	if (misregistration > 0.0) {
		// 印刷套色不准：红、蓝版各偏一点，绿版居中。只偏横向，纵向错位更像显示故障。
		colour.r = texture(screen, uv + vec2(misregistration, 0.0)).r;
		colour.b = texture(screen, uv - vec2(misregistration, 0.0)).b;
	}
#endif

#ifdef ARTISTIC_GRADE
	colour = grade(colour);
#endif

#ifdef ARTISTIC_CHROMA
	if (chroma > 0.0) {
		// 径向色差：中心为零，越靠边越强。用 UV 中心距离而不是屏幕中心，与暗角一致。
		vec2 offset = (uv - vec2(0.5)) * chroma;
		colour.r = texture(screen, uv + offset).r;
		colour.b = texture(screen, uv - offset).b;
	}
#endif

	if (ink > 0.0) {
		// 墨色：把最暗的一档压向墨色，像印刷品把阴影收在一个颜色里。
		float l = luma(colour);
		float ink_mask = 1.0 - smoothstep(0.0, 0.32, l);
		colour = mix(colour, ink_color * (0.6 + 0.4 * l), ink_mask * ink);
	}

#ifdef ARTISTIC_EDGE
	if (edge > 0.0) {
		float mask = edge_mask(uv);
		float line = smoothstep(edge_threshold, min(edge_threshold + 0.25, 1.0), mask);
		colour = mix(colour, edge_color, line * edge);
	}
#endif

#ifdef ARTISTIC_VIGNETTE
	if (vignette > 0.0) {
		float distance_from_centre = length(uv - vec2(0.5)) * 1.4142;
		float falloff = smoothstep(vignette_start, 1.0, distance_from_centre);
		colour *= 1.0 - falloff * vignette;
	}
#endif

#ifdef ARTISTIC_GRAIN
	if (grain > 0.0) {
		vec2 p = uv * vec2(grain_scale, grain_scale * 0.62);
		// 两个频率的颗粒，避免单层噪声在 4K 上变成细沙。
		float noise = hash21(p + flow_time * 17.0) * 0.65 + hash21(p * 2.7 - flow_time * 9.0) * 0.35;
		// 中间调最多、极黑与极白最少：真实胶片的颗粒分布。
		float l = luma(colour);
		float weight = 1.0 - pow(abs(l * 2.0 - 1.0), 2.0);
		colour += (noise - 0.5) * grain * 0.18 * weight;
	}
#endif

	// 总闸：strength 在控制器里也会参与（0 时整层隐藏），这里再乘一次以支持淡出。
	COLOR = vec4(mix(texture(screen, SCREEN_UV).rgb, colour, strength), 1.0);
}
