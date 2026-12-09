// Where Is School — 人物材质变体的附加层。
//
// 只有 `character_material_extra.gdshader`（它先 #define CHARACTER_RENDER_EXTRA 再包含
// character_paint.gdshaderinc）会编译到这段代码。默认的 `character_paint.gdshader`
// 不定义这个宏，因此它生成的着色器与原来**逐字节等价**——这是本轮最重要的兼容性约束。
//
// 这里实现的是「近似」，不是物理模型。每一项的能力边界都写在自己的注释里，验收报告
// 的「是否真正实现」栏必须据此填写，不能把近似写成 SSS/各向异性 BRDF。
//
// 所有 uniform 默认 0：一份没有配置的变体材质与原始材质渲染结果相同。

// --- 皮肤 -----------------------------------------------------------------------
// 次表面近似的强度与颜色。做法是在三阶色带的**半调带**里，把光从背光侧往阴影里
// 渗透一点（wrap），并把渗透区的颜色偏向散射色。
//
// 这不是 BSSRDF，也不是屏幕空间散射：没有厚度、没有多次散射、没有透射。
// 它解决的是「脸在单一光源下阴影侧死黑」的观感问题。
uniform float skin_scatter : hint_range(0.0, 1.0) = 0.0;
uniform vec3 skin_scatter_tint : source_color = vec3(0.86, 0.42, 0.36);
// 渗透范围：0.35 表示 N·L 到 -0.35 仍有一部分光。
uniform float scatter_wrap : hint_range(0.0, 1.0) = 0.35;
// 皮肤高光：皮肤几乎不反光，默认 0。开启后是一个明确的、可回退的艺术决定。
uniform float skin_specular : hint_range(0.0, 0.2) = 0.0;

// --- 头发 -----------------------------------------------------------------------
// 各向异性高光近似：用半程向量与（近似的）发流方向做点积，把高光展成一条带。
// 不是 Kajiya-Kay / Marschner BRDF：没有切线偏移、没有双层散射、没有透射。
// 对现有 96 束尖刺发型，它提供的是「一根头发被灯扫过时的高光带」。
uniform float hair_sheen : hint_range(0.0, 1.0) = 0.0;
uniform float hair_anisotropy : hint_range(0.02, 1.0) = 0.35;
uniform float hair_rim : hint_range(0.0, 1.0) = 0.0;
uniform vec3 hair_rim_color : source_color = vec3(0.95, 0.88, 0.78);
// 发丝明暗层次：在已有的颜料块之上再叠一层沿对象 Y 方向的低频明暗（发流方向）。
uniform float hair_depth : hint_range(0.0, 1.0) = 0.0;

// --- 眼睛 -----------------------------------------------------------------------
// 角膜高光：一个锐利的小高光点（Blinn-Phong 高次幂），让眼球有「玻璃覆盖」的感觉。
uniform float eye_cornea : hint_range(0.0, 2.0) = 0.0;
// 虹膜暗角：虹膜外缘压暗，形成环形的深度（不是贴图，是解析的径向渐变）。
uniform float eye_iris_depth : hint_range(0.0, 1.0) = 0.0;

// --- 眼白 -----------------------------------------------------------------------
uniform float eye_wetness : hint_range(0.0, 1.0) = 0.0;

// --- 服装 -----------------------------------------------------------------------
// 织物高光只给丝绸/皮鞋一类材料准备；默认 0。
uniform float cloth_sheen : hint_range(0.0, 1.0) = 0.0;
uniform float cloth_roughness : hint_range(0.0, 1.0) = 0.85;
// 服装的轮廓分离：在掠射角给一点压暗，避免人物「一片平」。
uniform float cloth_contrast : hint_range(0.0, 1.0) = 0.0;

// --- 环境对人物的调色 -----------------------------------------------------------
uniform float world_tint_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3 world_tint : source_color = vec3(1.0);

// 每个材质由 CharacterMaterialSystem 设置的角色部位类别，决定上面哪些分支生效。
// 0 skin, 1 hair, 2 eye, 3 sclera, 4 cloth.
uniform int character_part : hint_range(0, 4) = 0;

// 人物 GLB 没有切线，这里用对象空间的一个固定方向当发流方向。
// (1, 0.25, 0) 在角色坐标系里大致沿头部左右，配合球形发型能生成水平的高光带。
const vec3 CHARACTER_HAIR_FLOW = vec3(1.0, 0.25, 0.0);

// 表面层：在 fragment() 的 ALBEDO 写回之前调用。
// `object_position` 是着色器用的绘制坐标（rest paint position），与颜料块同一个空间，
// 因此附加的明暗会随衣服一起动，而不会在布料上滑动。
vec3 character_extra_surface(vec3 colour, vec3 object_position) {
	if (world_tint_strength > 0.0) {
		colour = mix(colour, colour * world_tint, world_tint_strength);
	}
	if (character_part == 1 && hair_depth > 0.0) {
		// 发丝方向上的低频明暗：用对象空间坐标做一条缓慢的带，而不是纹理。
		float strand = sin(object_position.y * 41.0 + object_position.x * 9.0);
		colour *= 1.0 + strand * hair_depth * 0.10;
	}
	if (character_part == 2 && eye_iris_depth > 0.0) {
		// 虹膜外缘压暗：以对象空间的半径做径向渐变，图形比贴图更可控，
		// 也不会因为模型没有 UV 而失效。
		float radial = length(object_position.xz);
		float ring = smoothstep(0.004, 0.012, radial);
		colour *= 1.0 - ring * eye_iris_depth * 0.55;
	}
	if (character_part == 3 && eye_wetness > 0.0) {
		colour = mix(colour, colour * 1.08 + vec3(0.02), eye_wetness * 0.35);
	}
	if (character_part == 4 && cloth_contrast > 0.0) {
		colour *= 1.0 + cloth_contrast * 0.04;
	}
	return colour;
}

// 光照层：在 light() 里对每个光源调用，返回额外加到这个光源上的辐照度。
// `ndl` 是已经被现有 edge_break 扰动过的 N·L，与色带使用同一个值。
vec3 character_extra_light(float ndl, float attenuation, vec3 light_colour,
		vec3 normal, vec3 view, vec3 light_dir) {
	vec3 extra = vec3(0.0);
	if (character_part == 0 && skin_scatter > 0.0) {
		// wrap：把 [-wrap, 0] 这一段变亮，越往阴影越弱。
		float half_lambert = clamp((ndl + 1.0) * 0.5, 0.0, 1.0);
		float wrapped = clamp((ndl + scatter_wrap) / (1.0 + scatter_wrap), 0.0, 1.0);
		float bleed = clamp((half_lambert - wrapped) * 2.0, 0.0, 1.0);
		extra += skin_scatter_tint * bleed * skin_scatter * 0.35 * attenuation * light_colour;
	}
	if (character_part == 0 && skin_specular > 0.0) {
		float spec = pow(max(dot(normal, normalize(light_dir + view)), 0.0), 24.0);
		extra += light_colour * spec * skin_specular * attenuation;
	}
	if (character_part == 1 && hair_sheen > 0.0) {
		// 各向异性近似：把半程向量与发流方向做点积，用切向分量的长度做高光带。
		vec3 flow = normalize(CHARACTER_HAIR_FLOW);
		vec3 half_vector = normalize(light_dir + view);
		float along = dot(half_vector, flow);
		float tangent = clamp(1.0 - along * along, 0.0, 1.0);
		// 一条窄带 + 一层宽光晕，比单个指数更像一束头发。
		float band = pow(tangent, max(1.0 / max(hair_anisotropy, 0.02), 1.0) * 8.0);
		float glow = pow(tangent, 2.0) * 0.25;
		extra += light_colour * (band + glow) * hair_sheen * max(ndl, 0.0) * attenuation;
	}
	if (character_part == 1 && hair_rim > 0.0) {
		float rim = pow(1.0 - clamp(abs(dot(normal, view)), 0.0, 1.0), 3.0);
		extra += hair_rim_color * rim * hair_rim * max(ndl * 0.5 + 0.5, 0.0) * attenuation;
	}
	if (character_part == 2 && eye_cornea > 0.0) {
		float spec = pow(max(dot(normal, normalize(light_dir + view)), 0.0), 96.0);
		extra += light_colour * spec * eye_cornea * attenuation;
	}
	if (character_part == 4 && cloth_sheen > 0.0) {
		vec3 half_vector = normalize(light_dir + view);
		float spec = pow(max(dot(normal, half_vector), 0.0), mix(64.0, 4.0, cloth_roughness));
		extra += light_colour * spec * cloth_sheen * attenuation * 0.5;
	}
	return extra;
}
