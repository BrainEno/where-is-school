class_name RenderArtisticSettings
extends Resource
## 艺术化层配置：Where Is School 自己的画面语言，而不是又一个滤镜。
##
## 每一项都对应 `assets/shaders/rendering/artistic_composite.gdshaderinc` 里的一个
## `#ifdef` 模块，所以关掉一项时那一段代码根本不参与编译，不是「乘 0」。
##
## 结构上分三组，与 `docs/ART_BIBLE.md` §「Rules for stylistic discontinuity」一致：
##
## - **画面统一**（`ink`、`edge`）：让环境和人物落在同一套颜色逻辑里；
## - **受控扰动**（`flow_strength`、`flow_scale`、`instability`）：记忆/心理状态的空间表达；
## - **时间上的不稳定**（`grain`、`flicker`）：画面「没有完全定住」的暗示。
##
## 默认值全部是恒等变换：一份不填的实例 = 什么都不做。

## 整个艺术化层的开关。
@export var enabled: bool = false

## 墨色压缩：把最暗的几档亮度压向一个墨色（不是纯黑），让画面像印刷品。
@export_range(0.0, 1.0, 0.01) var ink: float = 0.0
## 墨色：与边缘墨色同一个理由，只在这里写一次。
const DEFAULT_INK_COLOR := Color(0.09, 0.08, 0.12)

@export var ink_color: Color = DEFAULT_INK_COLOR

## 屏幕空间边缘强调（亮度 Sobel）。**不是**几何轮廓：几何轮廓由
## `assets/shaders/characters/character_outline.gdshader` 与
## `assets/shaders/painterly/environment_outline.gdshader` 负责。
## 边缘墨色：整份渲染代码里只写这一次，合成层的「中性值」表引用它。
const DEFAULT_EDGE_COLOR := Color(0.06, 0.05, 0.07)

@export_range(0.0, 1.0, 0.01) var edge: float = 0.0
@export var edge_color: Color = DEFAULT_EDGE_COLOR
## 边缘只在亮度梯度超过这个阈值的地方出现；太低会把噪声当边缘。
@export_range(0.0, 1.0, 0.01) var edge_threshold: float = 0.12

## 纸张/画布质感的颗粒强度。
@export_range(0.0, 1.0, 0.01) var grain: float = 0.0
## 颗粒的尺度（每屏幕高度的像素数）；越大颗粒越细。
@export_range(40.0, 2000.0, 1.0) var grain_scale: float = 900.0

## 色差（仅横向，且随据屏幕中心距离增长）。保持极小：> 0.02 就会破坏 UI 可读性。
@export_range(0.0, 0.03, 0.0005) var chroma: float = 0.0

## 受控空间扰动：采样坐标沿一个低频流场偏移，幅度以屏幕高度的比例表示。
## 这是「记忆不稳定 / 梦境流动」的主要手段，静止画面也应有一点点呼吸。
@export_range(0.0, 0.05, 0.0005) var flow_strength: float = 0.0
## 流场的空间频率：越小越像大块空气在动。
@export_range(0.5, 40.0, 0.1) var flow_scale: float = 6.0
## 流场的时间速度（每秒相位）。
@export_range(0.0, 2.0, 0.01) var flow_speed: float = 0.08
## 不稳定度：在流场之外叠加一层时间噪声，让画面偶尔「抖一下」而不是匀速流动。
@export_range(0.0, 1.0, 0.01) var instability: float = 0.0

## 暗角。
@export_range(0.0, 1.0, 0.01) var vignette: float = 0.0
## 暗角从画面的哪里开始（0 = 中心，1 = 边缘）。
@export_range(0.0, 1.0, 0.01) var vignette_start: float = 0.55

## 投影抖动：画面轻微横向错位，模拟印刷套色不准。
@export_range(0.0, 0.01, 0.0002) var misregistration: float = 0.0

## 整层强度（0..1）。1 = 完全按上面的参数画；小于 1 时与原画面混合。
## 存在的理由：过场/镜头的淡入淡出可以只改这一个数，不必复制一份 Profile。
## 0 时并不等于「关闭」——关闭看 `enabled`，那样控制器会把整层隐藏、零开销。
@export_range(0.0, 1.0, 0.01) var strength: float = 1.0


## 是否与恒等变换完全相同。
func is_identity() -> bool:
	if not enabled:
		return true
	return (
		is_zero_approx(ink)
		and is_zero_approx(edge)
		and is_zero_approx(grain)
		and is_zero_approx(chroma)
		and is_zero_approx(flow_strength)
		and is_zero_approx(instability)
		and is_zero_approx(vignette)
		and is_zero_approx(misregistration)
		and is_equal_approx(strength, 1.0)
	)


## 是否含有任何需要着色器模块的项。控制器据此决定合成层的可见性：
## 全为 0 时合成层整层隐藏（零开销），而不是画一遍再乘 0。
func needs_composite_pass() -> bool:
	if not enabled:
		return false
	return (
		not is_zero_approx(ink)
		or not is_zero_approx(edge)
		or not is_zero_approx(grain)
		or not is_zero_approx(chroma)
		or not is_zero_approx(flow_strength)
		or not is_zero_approx(instability)
		or not is_zero_approx(vignette)
		or not is_zero_approx(misregistration)
	)


func blend(a: RenderArtisticSettings, b: RenderArtisticSettings, weight: float) -> RenderArtisticSettings:
	var out := RenderArtisticSettings.new()
	var w := clampf(weight, 0.0, 1.0)
	out.enabled = b.enabled if w > 0.0 else a.enabled
	out.ink = lerpf(a.ink, b.ink, w)
	out.ink_color = a.ink_color.lerp(b.ink_color, w)
	out.edge = lerpf(a.edge, b.edge, w)
	out.edge_color = a.edge_color.lerp(b.edge_color, w)
	out.edge_threshold = lerpf(a.edge_threshold, b.edge_threshold, w)
	out.grain = lerpf(a.grain, b.grain, w)
	out.grain_scale = lerpf(a.grain_scale, b.grain_scale, w)
	out.chroma = lerpf(a.chroma, b.chroma, w)
	out.flow_strength = lerpf(a.flow_strength, b.flow_strength, w)
	out.flow_scale = lerpf(a.flow_scale, b.flow_scale, w)
	out.flow_speed = lerpf(a.flow_speed, b.flow_speed, w)
	out.instability = lerpf(a.instability, b.instability, w)
	out.vignette = lerpf(a.vignette, b.vignette, w)
	out.vignette_start = lerpf(a.vignette_start, b.vignette_start, w)
	out.misregistration = lerpf(a.misregistration, b.misregistration, w)
	out.strength = lerpf(a.strength, b.strength, w)
	return out
