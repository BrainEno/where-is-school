# Public module index — search before implementing

This is a discovery map, not a second architecture or a promise that every Node is a
standalone utility. Read [AGENTS.md](../AGENTS.md) and the mandatory
[agent protocol](AGENT_PROTOCOL.md) first. Follow the source **and existing callers/tests**
before extending a module. Preserve its current owner and lifecycle instead of building
another controller, cache, state store or palette beside it.

## Find the existing owner

| If the task concerns… | Start here | Relevant checks / contracts |
|---|---|---|
| Menu colors, font, buttons, text size | `MenuStyle`, `UiTextScale` | [title/menu](../tests/title_menu_interaction_test.gd), [settings](../tests/settings_regression_test.gd) |
| Key/controller/mouse labels, language | `InputHint`, `L10n`, `Settings`, `Loc` | [input device](../tests/input_device_test.gd), [locale switching](../tests/language_switch_test.gd) |
| Headless setup, timeout, result collection | preload-only `TestHarness` below | [smoke](../tests/smoke_test.gd), [CI verdict helper](../tools/ci_run_check.sh) |
| Dialogue loading, traversal, auto/skip, read state | `DialogueLibrary`, `DialogueRuntime`, `DialoguePlayback`, `ReadLog` | [runtime](../tests/dialogue_runtime_test.gd), [playback](../tests/dialogue_playback_test.gd), [data schema](../data/dialogue_schema/README.md) |
| Knowledge, notebook or dice | `NarrativeEntry`, `JournalCatalog`, `JournalPage`, `CheckResolver` | [journal](../tests/journal_test.gd), [dice](../tests/check_resolver_test.gd) |
| Click-to-move, targeting, highlight or refusal | `PointerNavigator`, `InteractionController`, `WorldCue`, `OutlineOverlay` | [navigation](../tests/navigation_test.gd), [automatic activation](../tests/automatic_interaction_test.gd), [cue lifetime](../tests/destination_cue_lifecycle_test.gd) |
| Location swaps, Q following, opening/resume | `LocationHost`, `LocationFlow`, `CompanionController`, `OpeningSequence` | [transitions](../tests/location_transition_test.gd), [companion](../tests/companion_route_test.gd), [resume](../tests/opening_resume_test.gd) |
| Camera follow, occlusion or interaction focus | `CameraRig`, `CameraRigMotion`, `CameraOccluderFader`, `CameraShot`, `CameraFocusDirector`, `CameraZone` | [camera](../tests/camera_rig_test.gd), [prologue art](../tests/prologue_art_test.gd) |
| Character appearance or movement | `CharacterLook`, `CharacterLookApplier`, `CharacterAnimation`, `CharacterVisualAnimation` | [character art](CHARACTER_ART.md), [integration](CHARACTER_INTEGRATION.md), [animation](CHARACTER_ANIMATION.md), [animation test](../tests/character_animation_test.gd) |
| Asset imports, rights or model registration | Existing preparation/generator and verifier tools below | [provenance](ASSET_PROVENANCE.md), [pipeline](ASSET_PIPELINE.md), [model catalog](MODEL_LIBRARY.md) |
| Saves, new game, settings or music | Existing autoloads below; `SaveCodec` for typed values, `SaveFileStore` for the save file, `InputBindings`/`SettingsOutputs` for settings rules | [save validation](../tests/save_validation_test.gd), [new-game failure](../tests/new_game_failure_ui_test.gd), [music](../tests/music_test.gd) |

Search names **and behavior synonyms**, then inspect usages, not only declarations:

```sh
git grep -n -E 'MenuStyle|UiTextScale|TestHarness' -- scripts scenes tests tools addons
git grep -n -E 'font_size|text_scale|arm_watchdog|ensure_state_autoloads' -- scripts tests
python3 tools/check_agent_docs.py --list
```

Record the actual keywords/commands, useful hits and reuse/non-reuse reason in the PR
[**已检索** subsection](../.github/pull_request_template.md). An empty search does not prove
that the behavior is absent; check adjacent owners and tests first.

## Globally named GDScript types

Every tracked top-level `class_name`, including scene-local types, must have exactly one
row between the markers below. Nodes/resources are indexed for discoverability, not
permission to add duplicate instances or new autoloads. Source links are relative to this
file; descriptions state the responsibility/boundary rather than copying APIs that drift.

<!-- class-name-index:start -->

### Expressionist rendering framework

模块边界见 [RENDERING_ARCHITECTURE.zh-CN.md](rendering/RENDERING_ARCHITECTURE.zh-CN.md)。总则是：
Profile 只描述「画面应该是什么样」，控制器只写自己负责的那一组字段，人物材质只覆盖材质副本，
所有写入都能逐字段还原。渲染层不认识剧情；剧情侧只调用 `NarrativeRenderBridge`。

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `RenderingManager` | [`scripts/rendering/rendering_manager.gd`](../scripts/rendering/rendering_manager.gd) | 渲染框架入口：绑定场景、按模块分发 Profile、应用画质档位、提供 `bridge()` 与 `describe()`。不实现任何效果，不认识剧情；挂在 `main.tscn`，默认不指定 Profile 即不改变画面。 |
| `RenderingRoomTracker` | [`scripts/rendering/rendering_room_tracker.gd`](../scripts/rendering/rendering_room_tracker.gd) | 房间跟踪：按能力契约（`load_location()` + `location_entered`）找到 `LocationHost`、只接一次信号、离树时断开，并把已释放的节点变成 `null`。从 `RenderingManager` 拆出，不读 Profile、不碰 `Environment`、不认识剧情。 |
| `RenderingProfile` | [`scripts/rendering/rendering_profile.gd`](../scripts/rendering/rendering_profile.gd) | 一份可切换的画面配置（五个子资源）；提供模块内插值 `blend()`、能力降级 `enforce_capabilities()` 与深拷贝。五个出货 Profile 在 `assets/rendering/profiles/`。 |
| `RenderingQualityTier` | [`scripts/rendering/rendering_quality_tier.gd`](../scripts/rendering/rendering_quality_tier.gd) | 画质档位：阴影图集、渲染缩放、辉光层数、SSAO/体积雾/景深/GI 的预算。只削减不增加；三个档位在 `assets/rendering/quality/`。 |
| `RenderFrameworkSupport` | [`scripts/rendering/render_framework_support.gd`](../scripts/rendering/render_framework_support.gd) | 渲染能力探测的唯一入口（Forward+ / Mobile / Compatibility）。控制器与 Profile 的降级都通过它判断，不要在别处写 `if OS...`。 |
| `RenderLightingSettings` | [`scripts/rendering/settings/render_lighting_settings.gd`](../scripts/rendering/settings/render_lighting_settings.gd) | 光照模块配置：环境光/关键光/补光倍率、阴影、是否点亮被作者关掉的室内灯。默认恒等。 |
| `RenderAtmosphereSettings` | [`scripts/rendering/settings/render_atmosphere_settings.gd`](../scripts/rendering/settings/render_atmosphere_settings.gd) | 大气模块配置：雾密度/染色/高度雾、空气透视、体积雾（仅 Forward+）。默认恒等。 |
| `RenderPostSettings` | [`scripts/rendering/settings/render_post_settings.gd`](../scripts/rendering/settings/render_post_settings.gd) | 后处理配置：引擎侧色调映射/辉光/遮蔽/景深 + 合成层调色（曝光、lift/gamma/gain、饱和度、对比度、色温、分离色调）。 |
| `RenderArtisticSettings` | [`scripts/rendering/settings/render_artistic_settings.gd`](../scripts/rendering/settings/render_artistic_settings.gd) | 艺术化层配置：墨色、屏幕边缘、颗粒、色差、流动扰动、暗角、套色抖动。每项对应合成 shader 的一个 `#ifdef` 模块。 |
| `RenderCharacterSettings` | [`scripts/rendering/settings/render_character_settings.gd`](../scripts/rendering/settings/render_character_settings.gd) | 人物模块配置：皮肤散射近似、头发高光/轮廓光、眼睛角膜与虹膜、服装高光的环境强度。全 0 时不触碰任何材质。 |
| `RenderingEnvironmentController` | [`scripts/rendering/rendering_environment_controller.gd`](../scripts/rendering/rendering_environment_controller.gd) | 把 `RenderPostSettings` 的引擎侧字段写进当前 `WorldEnvironment`，并逐字段记录/还原。不拥有雾（大气控制器拥有）。 |
| `RenderingLightingController` | [`scripts/rendering/rendering_lighting_controller.gd`](../scripts/rendering/rendering_lighting_controller.gd) | 灯强度/阴影/环境光的倍率与还原；`render_key`/`render_fill` 组标记；显式点亮被作者关掉的室内灯；阴影预算。不创建、不删除灯。 |
| `RenderingAtmosphereController` | [`scripts/rendering/rendering_atmosphere_controller.gd`](../scripts/rendering/rendering_atmosphere_controller.gd) | `fog_*` 与 `volumetric_fog_*` 的唯一写者；场景原雾为基线做倍率与染色，不可用时记录原因。 |
| `RenderingPostProcessController` | [`scripts/rendering/rendering_post_process_controller.gd`](../scripts/rendering/rendering_post_process_controller.gd) | 组合引擎后处理与合成层：调色与艺术化在同一个 pass 内完成，返回是否绘制、用哪个变体。 |
| `RenderingArtisticLayer` | [`scripts/rendering/rendering_artistic_layer.gd`](../scripts/rendering/rendering_artistic_layer.gd) | 合成层节点本身（`CanvasLayer` −4 + 全屏 `ColorRect`）：持有 full/lite 两个 shader 变体、推进 `flow_time`、只在需要时显示。调色与艺术化在同一个 pass 内完成，不额外叠加滤镜。 |
| `CharacterMaterialSystem` | [`scripts/rendering/character_material_system.gd`](../scripts/rendering/character_material_system.gd) | 在 `CharacterLookApplier` 之后对角色材质做副本覆盖；不改几何/骨骼/look 资源；`revert()` 恢复原材质引用。 |
| `CharacterMaterialPreset` | [`scripts/rendering/character_material_preset.gd`](../scripts/rendering/character_material_preset.gd) | 按部位（皮肤/头发/眼/眼白/服装）的材质参数预设，供所有角色共享；预设资源在 `assets/rendering/materials/`。 |
| `ArtisticShaderLibrary` | [`scripts/rendering/artistic_shader_library.gd`](../scripts/rendering/artistic_shader_library.gd) | 框架 shader 的唯一登记处（路径、变体、include 校验）。别处不要重复 `preload` 同一个 shader 路径。 |
| `NarrativeRenderBridge` | [`scripts/rendering/narrative_render_bridge.gd`](../scripts/rendering/narrative_render_bridge.gd) | 叙事 → 渲染的唯一接口：带时长、可中断、可恢复的 Profile 过渡，以及会精确归零的瞬时扰动 `pulse()`。不认识剧情数据。 |
| `RenderingDebugTools` | [`scripts/rendering/rendering_debug_tools.gd`](../scripts/rendering/rendering_debug_tools.gd) | 运行时调试工具（叠层/切 Profile/单模块开关/原画对比/采样）。不是 autoload，不进玩家构建；只读与切画面，不改进度。GPU 帧时间不采集（引擎不提供），因此不伪造该栏。 |
| `RenderingConfigModel` | [`addons/expressionist_rendering/core/rendering_config_model.gd`](../addons/expressionist_rendering/core/rendering_config_model.gd) | 编辑器配置面板的数据层：只读整理五份 Profile、三个档位、人物预设与本机能力。不写资源、不碰编辑器 API，因此能在 headless 测试与截图里直接用真实数据跑。 |

### UI presentation and shared style

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `BacklogPanel` | [`scripts/ui/backlog_panel.gd`](../scripts/ui/backlog_panel.gd) | Render identity-based dialogue history and reword it on locale changes; no story-state ownership. |
| `CheckOverlay` | [`scripts/ui/check_overlay.gd`](../scripts/ui/check_overlay.gd) | Present visible dice checks; calculation remains in CheckResolver. |
| `ConfirmPrompt` | [`scripts/ui/confirm_prompt.gd`](../scripts/ui/confirm_prompt.gd) | Shared cancel-first confirmation surface for destructive actions. |
| `DialogueChoiceView` | [`scripts/ui/dialogue_choice_view.gd`](../scripts/ui/dialogue_choice_view.gd) | Build, style, focus, and highlight dialogue choice buttons for `DialoguePanel`; no graph ownership. |
| `DialogueModeBar` | [`scripts/ui/dialogue_mode_bar.gd`](../scripts/ui/dialogue_mode_bar.gd) | Mouse-accessible auto/skip controls in the dialogue hint line; preserve the reading-band layout contract. |
| `DialoguePanel` | [`scripts/ui/dialogue_panel.gd`](../scripts/ui/dialogue_panel.gd) | Render speakers, text, portraits, choices, typing and layout; it does not walk the content graph, and `presented_choices()` reports where the visible options sit so the live editor can place its own unpaused controls. |
| `DialoguePanelInput` | [`scripts/ui/dialogue_panel_input.gd`](../scripts/ui/dialogue_panel_input.gd) | Keyboard, mouse, wheel, and touch input dispatch for `DialoguePanel`; delegates intents back to the panel. |
| `DialoguePanelLayout` | [`scripts/ui/dialogue_panel_layout.gd`](../scripts/ui/dialogue_panel_layout.gd) | Responsive reading-band sizing, viewport breakpoints, and notebook rule alignment for `DialoguePanel`. |
| `DialoguePanelStyle` | [`scripts/ui/dialogue_panel_style.gd`](../scripts/ui/dialogue_panel_style.gd) | Theme, font, and ink/paper style builders for `DialoguePanel` referencing `Palette` and `DialoguePanel` tokens. |
| `DialoguePortraitView` | [`scripts/ui/dialogue_portrait_view.gd`](../scripts/ui/dialogue_portrait_view.gd) | Optional speaker identity portrait loading, outer-left edge placement aligned to the active speaker group, crossfade, and fallback handling beside the right notebook sheet. |
| `EndCard` | [`scripts/ui/end_card.gd`](../scripts/ui/end_card.gd) | Present the slice boundary and restart/title actions; delegate lifecycle changes to Session. |
| `FadeLayer` | [`scripts/ui/fade_layer.gd`](../scripts/ui/fade_layer.gd) | Presentation-only full-screen fades for beats and location transitions. |
| `GameHud` | [`scripts/ui/hud.gd`](../scripts/ui/hud.gd) | Localized objective, interaction hint and notebook notices; thin presentation of director-owned state. |
| `GameSessionHelpers` | [`scripts/ui/game_session_helpers.gd`](../scripts/ui/game_session_helpers.gd) | Stateless save-reset, scene-swap, and failure-report helpers extracted from `Session` (`game_session.gd`). |
| `GameUI` | [`scripts/ui/game_ui.gd`](../scripts/ui/game_ui.gd) | Typed access to the persistent HUD, dialogue, backlog, fades and overlays. |
| `MinimapCoordinateHud` | [`scripts/ui/minimap_coordinate_hud.gd`](../scripts/ui/minimap_coordinate_hud.gd) | Toggleable N/S/E/W minimap and live coordinate clipboard copy HUD. |
| `ImaginationOverlay` | [`scripts/ui/imagination_overlay.gd`](../scripts/ui/imagination_overlay.gd) | Mark subjective beats visibly as imagined, not observed world events. |
| `InputHint` | [`scripts/ui/input_hint.gd`](../scripts/ui/input_hint.gd) | Localized action labels from the active device and live bindings; do not hard-code key names in another UI. |
| `IntroScene` | [`scripts/ui/intro_scene.gd`](../scripts/ui/intro_scene.gd) | Black-screen opening monologue with timed audio hooks, `IntroSFX` low-pass muffle, and white-flash handoff into the classroom. |
| `InspectionPopup` | [`scripts/ui/inspection_popup.gd`](../scripts/ui/inspection_popup.gd) | Lightweight floating description card for inspecting world props without opening the full right-hand `DialoguePanel`. |
| `JournalEntryRenderer` | [`scripts/ui/journal_entry_renderer.gd`](../scripts/ui/journal_entry_renderer.gd) | Format notebook entries, route badges, and pair comparisons for `JournalPanel`; no knowledge-store ownership. |
| `JournalPanel` | [`scripts/ui/journal_panel.gd`](../scripts/ui/journal_panel.gd) | Render the notebook from existing knowledge, routes and reading progress; do not create a second knowledge store. |
| `Palette` | [`scripts/theme/palette.gd`](../scripts/theme/palette.gd) | Own the project's colour values as a leaf module (imports nothing). `tools/check_ui_palette.py` refuses duplicated literal values and loads from this file. |
| `MenuStyle` | [`scripts/ui/menu_style.gd`](../scripts/ui/menu_style.gd) | Menu type, entry buttons, labels, page/form styling and control factories; it re-exports `Palette`'s names, so `MenuStyle.INK` and `Palette.INK` are one value. Do not add a colour here - add it to `Palette`. |
| `NarrativeEntryRenderer` | [`scripts/ui/narrative_entry_renderer.gd`](../scripts/ui/narrative_entry_renderer.gd) | Shared literary entry renderer for both runtime `NarrativeStreamView` and the in-engine `NarrativePreviewPanel`; all colours come from `Palette`. |
| `NarrativeStreamView` | [`scripts/ui/narrative_stream_view.gd`](../scripts/ui/narrative_stream_view.gd) | Continuous scrolling right-side literary transcript with scroll-position preservation, unread-entry jump pill, and live tail emphasis; no story-state ownership. |
| `NewGameFailureText` | [`scripts/ui/new_game_failure_text.gd`](../scripts/ui/new_game_failure_text.gd) | Turn a Session failure report into localized player-facing text; keep technical details in the log. |
| `NotebookPaper` | [`scripts/ui/notebook_paper.gd`](../scripts/ui/notebook_paper.gd) | Draw the dialogue band's torn notebook sheet, rules, red margin and set-square wedge; never takes input; DialoguePanel sizes it and aligns its rules. |
| `PauseMenu` | [`scripts/ui/pause_menu.gd`](../scripts/ui/pause_menu.gd) | In-game pause, notebook, settings and save/quit UI; Session owns the transactions. |
| `PauseSheet` | [`scripts/ui/pause_sheet.gd`](../scripts/ui/pause_sheet.gd) | The pause menu's sheet and column placement: hand-cut desktop face, touch card on a phone. |
| `SettingsControlsBuilder` | [`scripts/ui/settings_controls_builder.gd`](../scripts/ui/settings_controls_builder.gd) | Construct settings rows, sliders, toggles, and key-rebinding widgets for `SettingsPanel`; `Settings` owns state. |
| `SettingsOptionsCatalog` | [`scripts/ui/settings_options_catalog.gd`](../scripts/ui/settings_options_catalog.gd) | Static option lists, display labels, and metadata tables for `SettingsPanel`. |
| `SettingsPanel` | [`scripts/ui/settings_panel.gd`](../scripts/ui/settings_panel.gd) | Shared settings and binding editor; Settings applies and persists changes. |
| `TitleScreen` | [`scripts/ui/title_screen.gd`](../scripts/ui/title_screen.gd) | Start/continue/settings/quit surface and save status; use Session for a new run. |
| `UiTextScale` | [`scripts/ui/ui_text_scale.gd`](../scripts/ui/ui_text_scale.gd) | Apply the Settings text multiplier from an authored base size (`apply`, `set_base`, `scaled`); repeated scaling must not compound. |

Phone-only button states and glyphs are the preload-only [handheld style](../scripts/ui/handheld_style.gd);
input ownership and safe-area sizing stay with the touch controls and layout. The pause menu's
[story editor entry](../scripts/ui/story_editor_entry.gd) binds the saved iOS opt-in to the optional
runtime without preloading resources omitted from other exports, is where a development run is
decided (`debug_run`, `development_run()`, the `--story-editor` override), and owns the `F9`
author key: `hotkey_pressed()` says what counts as a press, `hotkey_allowed()` who may use it, and
`toggle()` moves the saved switch through `Settings` and reports whether the file took it.

### Dialogue and reading

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `CharacterDirectory` | [`scripts/dialogue/character_directory.gd`](../scripts/dialogue/character_directory.gd) | Resolve ordinary and inner-voice speaker profiles from resources and the ability registry. |
| `ConversationRouter` | [`scripts/dialogue/conversation_router.gd`](../scripts/dialogue/conversation_router.gd) | Ordered, declarative story-flag lookup for NPC conversation selection. |
| `DialogueAuthorMode` | [`scripts/dialogue/dialogue_author_mode.gd`](../scripts/dialogue/dialogue_author_mode.gd) | Isolated author-mode library binding and live-editor hooks for `DialogueController`. |
| `DialogueController` | [`scripts/dialogue/dialogue_controller.gd`](../scripts/dialogue/dialogue_controller.gd) | Load content, drive runtime events and coordinate dialogue/inspection presentation and history. |
| `DialogueGraphValidator` | [`scripts/dialogue/dialogue_graph_validator.gd`](../scripts/dialogue/dialogue_graph_validator.gd) | Structural, reachability, and edge-contract validation extracted from `DialogueGraph`. |
| `DialogueInspectionHelper` | [`scripts/dialogue/dialogue_inspection_helper.gd`](../scripts/dialogue/dialogue_inspection_helper.gd) | Inspection line lookup, variant resolution, and record/effect dispatch for `DialogueController`. |
| `DialoguePresentationHelper` | [`scripts/dialogue/dialogue_presentation_helper.gd`](../scripts/dialogue/dialogue_presentation_helper.gd) | Line formatting, speaker metadata, and history-entry rendering for `DialogueController`. |
| `DialogueReadTracker` | [`scripts/dialogue/dialogue_read_tracker.gd`](../scripts/dialogue/dialogue_read_tracker.gd) | Read-log choice identity, playback tick dispatch, and corpus load-timing helpers for `DialogueController`. |
| `DialogueGraph` | [`scripts/dialogue/dialogue_graph.gd`](../scripts/dialogue/dialogue_graph.gd) | Strict parsing and validation of one chapter in one language, including runtime-reachable edges. |
| `DialogueHistory` | [`scripts/dialogue/dialogue_history.gd`](../scripts/dialogue/dialogue_history.gd) | Session history keyed by stable content identity; locale re-rendering must not append duplicates. |
| `DialogueLibrary` | [`scripts/dialogue/dialogue_library.gd`](../scripts/dialogue/dialogue_library.gd) | Load all chapters/locales and resolve conversations; reuse its validation and parity checks. |
| `DialogueParity` | [`scripts/dialogue/dialogue_parity.gd`](../scripts/dialogue/dialogue_parity.gd) | Compare bilingual content structure, branches, choices and effects while allowing translated text. |
| `DialoguePlayback` | [`scripts/dialogue/dialogue_playback.gd`](../scripts/dialogue/dialogue_playback.gd) | Pure auto/skip/manual pacing decisions; controller owns input and performs the returned action. |
| `DialogueRuntime` | [`scripts/dialogue/dialogue_runtime.gd`](../scripts/dialogue/dialogue_runtime.gd) | UI-independent graph walker with explicit story/knowledge references and subjective-world restrictions. |
| `DialogueRuntimeHelper` | [`scripts/dialogue/dialogue_runtime_helper.gd`](../scripts/dialogue/dialogue_runtime_helper.gd) | Extracted passive/active check resolution, choice-availability evaluation, and retry-policy helpers for `DialogueRuntime`. |
| `ReadLog` | [`scripts/dialogue/read_log.gd`](../scripts/dialogue/read_log.gd) | Cross-run read lines and taken choices; distinct from this session's DialogueHistory. |
| `ReadingProgress` | [`scripts/dialogue/reading_progress.gd`](../scripts/dialogue/reading_progress.gd) | Compute the shared reading-progress denominator and totals from loaded content and ReadLog. |

### Narrative content and notebook data

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `CharacterProfile` | [`scripts/narrative/character_profile.gd`](../scripts/narrative/character_profile.gd) | Speaker display/portrait resource; narrative text stays in content files. |
| `InspectionLibrary` | [`scripts/narrative/inspection_library.gd`](../scripts/narrative/inspection_library.gd) | Load and validate localized inspectable-object content, records and first-read effects. |
| `JsonTable` | [`scripts/narrative/json_table.gd`](../scripts/narrative/json_table.gd) | Standardised JSON file reading, syntax parsing, object validation and error reporting. |
| `JournalCatalog` | [`scripts/narrative/journal_catalog.gd`](../scripts/narrative/journal_catalog.gd) | Resolve entry ids to localized content; validate authored notebook pairs. |
| `JournalPage` | [`scripts/narrative/journal_page.gd`](../scripts/narrative/journal_page.gd) | Group, filter and compare already recorded entries without changing the log. |
| `JournalRoute` | [`scripts/narrative/journal_route.gd`](../scripts/narrative/journal_route.gd) | Derive visited places from catalog arrival flags already stored by GameState. |
| `RunRecapComposer` | [`scripts/narrative/run_recap_composer.gd`](../scripts/narrative/run_recap_composer.gd) | Pure end-of-slice run recap composer deriving counts, visited places, and check totals from existing state. |
| `NarrativeEntry` | [`scripts/narrative/narrative_entry.gd`](../scripts/narrative/narrative_entry.gd) | Observed/reported/recalled/imagined knowledge model; never silently convert one source into another. |
| `NarrativeStream` | [`scripts/narrative/narrative_stream.gd`](../scripts/narrative/narrative_stream.gd) | Unified chronological narrative stream owned by `NarrativeState` with typed entries, monotonic sequencing, identity updates, and save/load serialization. |
| `StoryFlags` | [`scripts/narrative/story_flags.gd`](../scripts/narrative/story_flags.gd) | Stable named flag constants and value contracts; renaming requires a save-migration plan. |

### Inner abilities and dice

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `CheckResolver` | [`scripts/rpg/check_resolver.gd`](../scripts/rpg/check_resolver.gd) | The single seeded dice/math core for visible and hidden checks; no UI or content ownership. |
| `InnerAbilities` | [`scripts/rpg/inner_abilities.gd`](../scripts/rpg/inner_abilities.gd) | Load and validate the data-driven inner-voice registry, values and passive rules. |

### Localization

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `Locales` | [`scripts/i18n/locales.gd`](../scripts/i18n/locales.gd) | Supported locale profiles, aliases and reading speeds; add language metadata here. |
| `L10n` | [`scripts/i18n/l10n.gd`](../scripts/i18n/l10n.gd) | Static interface-string lookup and locale tables; use Loc for persistent locale choice and change notifications. |
| `LocaleParity` | [`scripts/i18n/locale_parity.gd`](../scripts/i18n/locale_parity.gd) | Reusable key-set and entry parity comparison across languages. |

### Save encoding

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `SaveCodec` | [`scripts/save/save_codec.gd`](../scripts/save/save_codec.gd) | Typed JSON envelope/value encoding and strict decoding; Save owns payload selection and file I/O. |
| `InputBindings` | [`scripts/save/input_bindings.gd`](../scripts/save/input_bindings.gd) | Stateless binding rules: event encoding/labels, shared pairs, stored-list validation and rebind checks; Settings owns the state and re-exports the old names. |
| `SaveFileStore` | [`scripts/save/save_file_store.gd`](../scripts/save/save_file_store.gd) | The save file's bytes: verified writes, the non-destructive swap, staging, swap recovery and quarantine; Save owns payloads, timing and results. |
| `SettingsOutputs` | [`scripts/save/settings_outputs.gd`](../scripts/save/settings_outputs.gd) | Where settings reach the engine: bus levels from the volume dials and the 2D layer's UI scale; no stored state. |
| `SettingsStore` | [`scripts/save/settings_store.gd`](../scripts/save/settings_store.gd) | The preferences file and its keys (`user://settings.cfg`, `[display] locale`); Loc and Settings both read and write through it instead of keeping their own copy of the path. Also the checked readers for a choice and a percentage, the swap's leftover names by pattern (an occupied `settings.cfg.bak` cannot refuse a later write, #394), and a report naming the step a refusal came from. |

### Interaction and world cues

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `DestinationCue` | [`scripts/interaction/destination_cue.gd`](../scripts/interaction/destination_cue.gd) | Own the lifetime and gesture of the click destination/refusal mark; use WorldCue for its visual primitives. |
| `HoverCue` | [`scripts/interaction/hover_cue.gd`](../scripts/interaction/hover_cue.gd) | Present the currently usable object through OutlineOverlay; do not draw a second ground highlight. |
| `FlagBoundInspection` | [`scripts/interaction/flag_bound_inspection.gd`](../scripts/interaction/flag_bound_inspection.gd) | Swap one interactable's inspection (and therefore its prompt) while a story flag holds, the plain-inspection twin of an exit's `required_flag`. |
| `HighlightLayout` | [`scripts/interaction/highlight_layout.gd`](../scripts/interaction/highlight_layout.gd) | Pure classification, exit-label resolution, and screen-space de-overlapping rules for `HighlightOverlay`. |
| `HighlightOverlay` | [`scripts/interaction/highlight_overlay.gd`](../scripts/interaction/highlight_overlay.gd) | Hold-Tab screen-space overlay revealing visible objects, talk bubbles, and labelled exits with fade and overlap relaxation. |
| `TalkBubble` | [`scripts/interaction/talk_bubble.gd`](../scripts/interaction/talk_bubble.gd) | The screen-space talk bubble beside the pointer (or above the head), one shared node per tree, claimed by the talk target; not a second talk mark in the world. |
| `Interactable` | [`scripts/interaction/interactable.gd`](../scripts/interaction/interactable.gd) | Authored activation contract and outline meshes; emits requests, never opens UI or loads rooms itself. |
| `InteractionController` | [`scripts/interaction/interaction_controller.gd`](../scripts/interaction/interaction_controller.gd) | Sole owner of the highlighted target and E activation, reconciling pointer and facing selection. |
| `InteractionVisibility` | [`scripts/interaction/interaction_visibility.gd`](../scripts/interaction/interaction_visibility.gd) | Camera-line occlusion, reachability, and facing-score visibility queries for `InteractionController`. |
| `LocationExit` | [`scripts/interaction/location_exit.gd`](../scripts/interaction/location_exit.gd) | Declare destination scene/id/spawn and report exit intent; LocationFlow performs the transition. |
| `OutlineOverlay` | [`scripts/interaction/outline_overlay.gd`](../scripts/interaction/outline_overlay.gd) | Screen-space silhouette outline of the target's own meshes, with original visual layers restored on release. |
| `PointerCueHelper` | [`scripts/interaction/pointer_cue_helper.gd`](../scripts/interaction/pointer_cue_helper.gd) | Destination/refusal cue placement and world-point hint helpers for `PointerNavigator`. |
| `PointerNavApproach` | [`scripts/interaction/pointer_nav_approach.gd`](../scripts/interaction/pointer_nav_approach.gd) | Stand-point sampling and nav-mesh snapping when walking to an `Interactable` for `PointerNavigator`. |
| `PointerNavigator` | [`scripts/interaction/pointer_navigator.gd`](../scripts/interaction/pointer_navigator.gd) | Translate world clicks into navigation and the same Interactable activation used by the keyboard. |
| `StagedInteractable` | [`scripts/interaction/staged_interactable.gd`](../scripts/interaction/staged_interactable.gd) | Route an authored prop action through the sequence director's beat/lock boundary. |
| `WorldCue` | [`scripts/interaction/world_cue.gd`](../scripts/interaction/world_cue.gd) | Shared cue roles, palette, material cache and procedural mark meshes; callers own motion and targeting. |

### Actors, looks and animation

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `AnimationRetarget` | [`scripts/actors/animation_retarget.gd`](../scripts/actors/animation_retarget.gd) | Rest-relative semantic rig mapping and baking into real Animation resources; UAL inputs/derivatives remain dev-only. |
| `CharacterAnimation` | [`scripts/actors/character_animation.gd`](../scripts/actors/character_animation.gd) | Semantic-bone resolution, shared clips, authored layers and pose resets; never assume identical rigs. |
| `CharacterAnimationAuthored` | [`scripts/actors/character_animation_authored.gd`](../scripts/actors/character_animation_authored.gd) | Authored glTF clip inspection, retarget binding, and idle-layer synthesis for `CharacterAnimation`. |
| `CharacterDetailMaps` | [`scripts/actors/character_detail_maps.gd`](../scripts/actors/character_detail_maps.gd) | Optional UV-space albedo/normal maps one look material draws on a part that carries UVs; per material, off unless the look enables them. |
| `CharacterDialogueAnimation` | [`scripts/actors/character_dialogue_animation.gd`](../scripts/actors/character_dialogue_animation.gd) | Visible-speaker-to-animation bridge, explicitly opted into by the wrapper; no dialogue routing. |
| `CharacterFaceDirector` | [`scripts/actors/character_face_director.gd`](../scripts/actors/character_face_director.gd) | Presentation-to-face bridge: directed face states per visible incarnation and the close-up insert's gaze; requests states only, never morph weights. |
| `CharacterLimbContact` | [`scripts/actors/character_limb_contact.gd`](../scripts/actors/character_limb_contact.gd) | Resolve and solve two-joint wrist/boot contacts on a sampled pose, with no stretch or capsule movement. |
| `CharacterLook` | [`scripts/actors/character_look.gd`](../scripts/actors/character_look.gd) | Material-name, detail-map and resting-expression resource; source model geometry stays independent. |
| `CharacterLookApplier` | [`scripts/actors/character_look_applier.gd`](../scripts/actors/character_look_applier.gd) | Apply look treatments, stable paint coordinates and blink without changing the wrapper/rig contract. |
| `CharacterMotionProfile` | [`scripts/actors/character_motion_profile.gd`](../scripts/actors/character_motion_profile.gd) | Per-character semantic key tracks, tempo, posture and layers for the shared animation API. |
| `CharacterNameplate` | [`scripts/actors/character_nameplate.gd`](../scripts/actors/character_nameplate.gd) | Localized development-only name labels; not collision or click targets. |
| `CharacterVisualAnimation` | [`scripts/actors/character_visual_animation.gd`](../scripts/actors/character_visual_animation.gd) | One wrapper-level animation state machine for actions, seating, dialogue and locomotion (crouched locomotion where the rig binds it). |
| `NpcActor` | [`scripts/actors/npc/npc_actor.gd`](../scripts/actors/npc/npc_actor.gd) | Location actor visibility, facing, marker-path motion and model attachment; not the companion collision body. |
| `NpcGaze` | [`scripts/actors/npc/npc_gaze.gd`](../scripts/actors/npc/npc_gaze.gd) | SkeletonModifier3D gaze layered after animation with bounded trunk/neck/head turns. |
| `PlayerController` | [`scripts/actors/player/player_controller.gd`](../scripts/actors/player/player_controller.gd) | One camera-relative movement path shared by keyboard and automatic navigation, with explicit control locks and a beat-owned slow crouch (`set_crouching()`). |
| `PlayerPathFollower` | [`scripts/actors/player/player_path_follower.gd`](../scripts/actors/player/player_path_follower.gd) | Automatic nav-mesh path following, corner stepping, and stall/reroute budget for `PlayerController`. |
| `PlayerSeatHandler` | [`scripts/actors/player/player_seat_handler.gd`](../scripts/actors/player/player_seat_handler.gd) | Seated wake pose, chair-coupled stand/sit transitions, and foot planting for `PlayerController`. |
| `PushableChair` | [`scripts/environment/pushable_chair.gd`](../scripts/environment/pushable_chair.gd) | Authored seat mark, slide stops and layer-3 collision; a single supplied phase moves the chair with the actor. |

### Locations, sequencing, camera and presence

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `ActorPresence` | [`scripts/world/actor_presence.gd`](../scripts/world/actor_presence.gd) | Shared presence skeleton: signal wiring, the room's actor lookup and flag reads; Q/N/B subclasses keep their own placement rules. |
| `ScoreDirector` | [`scripts/world/score_director.gd`](../scripts/world/score_director.gd) | Selects the Music autoload's track from committed locations, prologue beats and ending; no second player. |
| `AmbiencePlayer` | [`scripts/world/ambience_player.gd`](../scripts/world/ambience_player.gd) | Per-location looping ambience and fade-in; session-wide background music belongs to Music. |
| `BPresence` | [`scripts/world/b_presence.gd`](../scripts/world/b_presence.gd) | Rebuild B's presence from existing story state when locations are instantiated. |
| `CameraBasisLatch` | [`scripts/world/camera_basis_latch.gd`](../scripts/world/camera_basis_latch.gd) | Latch the player's horizontal XZ movement basis while directional input stays held across camera azimuth jumps (#558). |
| `CameraFocusDirector` | [`scripts/world/camera_focus_director.gd`](../scripts/world/camera_focus_director.gd) | Engage/release interaction shots at the player-lock boundary; hover must not move the camera. |
| `CameraOccluderFader` | [`scripts/world/camera_occluder_fader.gd`](../scripts/world/camera_occluder_fader.gd) | Fade current camera blockers and restore the previous set; not a second target/highlight owner. |
| `CameraPrecisionMath` | [`scripts/world/camera_precision_math.gd`](../scripts/world/camera_precision_math.gd) | Pure camera math library: zenith-safe look-at basis, exact convex focus-layer composition, cylindrical offset blending, and CameraZone safety evaluation (#558, #559). |
| `CameraRig` | [`scripts/world/camera_rig.gd`](../scripts/world/camera_rig.gd) | Own follow framing, default movement axes, roll, framed points and composable focus layers. |
| `CameraRigMotion` | [`scripts/world/camera_rig_motion.gd`](../scripts/world/camera_rig_motion.gd) | Critically damped follow smoothing, subtle deadzone, wheel zoom and drag look-ahead pan helper for `CameraRig`. |
| `CameraShot` | [`scripts/world/camera_shot.gd`](../scripts/world/camera_shot.gd) | Relative interaction framing resource (center mix, distance, yaw, lens and glide times). |
| `CameraZone` | [`scripts/world/camera_zone.gd`](../scripts/world/camera_zone.gd) | Local camera offset override zone blended cylindrically by `CameraRig` when the target enters (e.g. stairwell turns). |
| `CampusBlueprintData` | [`scripts/world/spatial/campus_blueprint_data.gd`](../scripts/world/spatial/campus_blueprint_data.gd) | Load and query `data/locations/campus_architecture.json` (floors, rooms, portals, stairs, and axis-aligned bounds). |
| `CompanionAvoidance` | [`scripts/world/companion_avoidance.gd`](../scripts/world/companion_avoidance.gd) | Local steering around moving people for the companion: one shape query plus the `npc_actor` group, keep-right side choice with hysteresis, rate-limited blend, true stop when boxed in; never touches the route or the waiting band. |
| `CompanionController` | [`scripts/world/companion_controller.gd`](../scripts/world/companion_controller.gd) | Persistent Q follow/wait/resume body using the location navigation map; hides when the location authors its own Q. Stands on the player's floors (`walk_collision_mask` 33: world plus the walkable landing tops on layer 6) and climbs the mesh's steps (`max_step_height` 0.25). Tested by [stairs](../tests/companion_stairs_test.gd) on the porch, street and residence stairs. |
| `CompanionFollowLogic` | [`scripts/world/companion_follow_logic.gd`](../scripts/world/companion_follow_logic.gd) | Follow-distance hysteresis, waiting-band evaluation, and resume/arrival state rules for `CompanionController`. |
| `CompanionLocomotion` | [`scripts/world/companion_locomotion.gd`](../scripts/world/companion_locomotion.gd) | Physics stepping, gravity/floor snapping, turning, and animation sync for `CompanionController`. |
| `CompanionNavigation` | [`scripts/world/companion_navigation.gd`](../scripts/world/companion_navigation.gd) | Navigation-map queries, spawn placement, and route-building helpers for `CompanionController`. |
| `BodyStepUp` | [`scripts/actors/body_step_up.gd`](../scripts/actors/body_step_up.gd) | The one step-up rule for walking `CharacterBody3D`s (player and Q): a probe from past the body's edge lifts it onto a low, near-horizontal tread before `move_and_slide()`; `measure_capsule_radius()` reads the capsule radius. Owners keep their own `max_step_height`, which must equal the navigation mesh's `agent_max_climb`. Tested through the player by [step-up](../tests/step_up_test.gd) and through Q by [stairs](../tests/companion_stairs_test.gd). |
| `ConcussionView` | [`scripts/world/concussion_view.gd`](../scripts/world/concussion_view.gd) | Main-scene world filter for the dazed look after the hurt curtain landing: a static postmodern paste-up shader that fades over about four minutes of play (fast, then slow), heavier after a second fall and cleared by water at the yard tap, counted in `concussion_seconds_left`. See [CONCUSSION_VIEW.md](CONCUSSION_VIEW.md). |
| `ExitWatch` | [`scripts/world/exit_watch.gd`](../scripts/world/exit_watch.gd) | The blocked-exit staged watch and camera framing; use the host beat lifecycle. |
| `FloorplanOverlay` | [`scripts/world/spatial/floorplan_overlay.gd`](../scripts/world/spatial/floorplan_overlay.gd) | Multi-floor architectural floorplan viewer rendering `CampusBlueprintData` with `Palette`-only colours; presentation-only. |
| `InnerVoiceDirector` | [`scripts/world/inner_voice_director.gd`](../scripts/world/inner_voice_director.gd) | Schedule passive voices under rule/session caps and silence/beat constraints; CheckResolver owns dice. |
| `LocationCatalog` | [`scripts/world/location_catalog.gd`](../scripts/world/location_catalog.gd) | Load location/start/arrival metadata from data/story/locations.json, not a new hard-coded location switch. |
| `LocationFlow` | [`scripts/world/location_flow.gd`](../scripts/world/location_flow.gd) | Coordinate exit, fade, transactional load, arrival and checkpoint through the host's existing beat lock. |
| `CorridorNoticeboardState` | [`scenes/locations/corridor/corridor_noticeboard_state.gd`](../scenes/locations/corridor/corridor_noticeboard_state.gd) | Return-visit corridor noticeboard duty-slip prop and prompt state derived from playground outcome flags. |
| `LocationHost` | [`scripts/world/location_host.gd`](../scripts/world/location_host.gd) | Load/swap location scenes transactionally: validate scene/id/spawn/placement before replacing the old room. |
| `MinimapSnapshot` | [`scripts/world/minimap_snapshot.gd`](../scripts/world/minimap_snapshot.gd) | Shared read-only world sampler for `DebugMinimap` and `MinimapCoordinateHud`: reads `LocationHost.get_current()`, typed exits/interactables, and oriented structural footprints. |
| `LocationNavigation` | [`scripts/world/location_navigation.gd`](../scripts/world/location_navigation.gd) | Bake/query a location's own static-collider mesh and expose synchronization; never borrow a neighboring map. |
| `LocationRoot` | [`scripts/world/location_root.gd`](../scripts/world/location_root.gd) | Location-owned spawn, waypoint, actor and interactable lookup contract. |
| `NavMapUtil` | [`scripts/world/nav_map_util.gd`](../scripts/world/nav_map_util.gd) | The one answer to "does this map hold geometry?"; the player, the pointer and the companion call it instead of repeating the check. Region *counts* keep their own owners. |
| `NEntryEvent` | [`scripts/world/n_entry_event.gd`](../scripts/world/n_entry_event.gd) | The substitute teacher's arrival as one state machine: precondition, story delay, walk-in, completion and cancellation, with the repeat guards. |
| `NPresence` | [`scripts/world/n_presence.gd`](../scripts/world/n_presence.gd) | Restore substitute N at the room's authored lectern path endpoint from n_arrived. |
| `OccluderFadeCopies` | [`scripts/world/occluder_fade_copies.gd`](../scripts/world/occluder_fade_copies.gd) | Renderer-specific fade copies for the fader: alpha-blended BaseMaterial3D duplicates and wis_fade_alpha-injected spatial ShaderMaterial duplicates (#471); null when a material cannot fade, which the fader must then report. |
| `OpeningInteractions` | [`scripts/world/opening_interactions.gd`](../scripts/world/opening_interactions.gd) | Route an activation to an exit, staged moment, conversation or text through the director's beat lock. |
| `OpeningSave` | [`scripts/world/opening_save.gd`](../scripts/world/opening_save.gd) | The director's checkpoint, boot restore of the saved room and unreadable-save notice; Save owns the bytes. |
| `OpeningSequence` | [`scripts/world/opening_sequence.gd`](../scripts/world/opening_sequence.gd) | Flag-gated prologue sequencing, shared beat/player locks and checkpoint/resume coordination; do not copy its lock state. |
| `PrologueBeats` | [`scripts/world/prologue_beats.gd`](../scripts/world/prologue_beats.gd) | The authored prologue beats, timed on the director's story clock; the director chooses which runs. |
| `PrologueSteps` | [`scripts/world/prologue_steps.gd`](../scripts/world/prologue_steps.gd) | The prologue step table and the flags that prove each step; stateless, forward-only. |
| `QIntroApproach` | [`scripts/world/q_intro_approach.gd`](../scripts/world/q_intro_approach.gd) | Q's navigation-route walk to the desk before his first line; validates the landing and grounds the route. |
| `QPresence` | [`scripts/world/q_presence.gd`](../scripts/world/q_presence.gd) | Restore classroom Q and the talk anchor from story flags and room markers. |
| `SpatialGraph` | [`scripts/world/spatial/spatial_graph.gd`](../scripts/world/spatial/spatial_graph.gd) | Multi-floor room/stair/portal adjacency graph and shortest-path routing built from `CampusBlueprintData`. |
| `SpatialIntegrityValidator` | [`scripts/world/spatial/spatial_integrity_validator.gd`](../scripts/world/spatial/spatial_integrity_validator.gd) | Runtime zero-overlap (0.01 m epsilon), portal-symmetry, and stair-continuity audit over `CampusBlueprintData`. |
| `SpatialPrecisionAuditor` | [`scripts/world/spatial/spatial_precision_auditor.gd`](../scripts/world/spatial/spatial_precision_auditor.gd) | Runtime OBB-SAT solid-overlap, spawn-clearance, CameraZone geometry safety, Gym origin, and occluder eye-height synchronization auditor (#558–#563). |

### Environment prop behavior

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `ClassroomDoorDressing` | [`scripts/environment/classroom_door_dressing.gd`](../scripts/environment/classroom_door_dressing.gd) | Apply the classroom door wrapper's own materials to the approved imported assembly. |
| `PaperZone` | [`scripts/environment/paper_zone.gd`](../scripts/environment/paper_zone.gd) | Scoped paper-reveal overlay around the window; restores covered meshes and excludes actors. |
| `ProjectorScreen` | [`scripts/environment/projector_screen.gd`](../scripts/environment/projector_screen.gd) | Prop-local screen unroll amount and animation; no story-state ownership. |
| `SeeThroughProp` | [`scripts/environment/see_through_prop.gd`](../scripts/environment/see_through_prop.gd) | Thin collider-free suspended decoration when it hides the player. |
| `SuspendedStair` | [`scripts/environment/suspended_stair.gd`](../scripts/environment/suspended_stair.gd) | Retained unplaced staircase behavior for future authored use; not a new opening requirement. |
| `SwingDoor` | [`scripts/environment/swing_door.gd`](../scripts/environment/swing_door.gd) | Retained hinge behavior, currently unplaced; do not reintroduce the rejected rear-door opening. |
| `WindowCurtain` | [`scripts/environment/window_curtain.gd`](../scripts/environment/window_curtain.gd) | Prop-local curtain drawing and instant restore geometry; story sequencing stays in the location/director. |

### Audio lifecycle

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `AudioRelease` | [`scripts/audio/audio_release.gd`](../scripts/audio/audio_release.gd) | Stop audio players and allow a bounded audio mix to release playback at shutdown; do not hide leak output. |
| `VoiceDirector` | [`scripts/audio/voice_director.gd`](../scripts/audio/voice_director.gd) | Direct dialogue and inspection voiceover playback and character acoustic performance. |

### Scene-local globally named types

| Public type | Source | Responsibility / reuse boundary |
|---|---|---|
| `ClassroomAnomalies` | [`scenes/locations/classroom/classroom_anomalies.gd`](../scenes/locations/classroom/classroom_anomalies.gd) | Classroom-specific curtain/void/paper staging and restoration; use its authored props and story flags. |
| `ClassroomScreenControl` | [`scenes/locations/classroom/classroom_screen_control.gd`](../scenes/locations/classroom/classroom_screen_control.gd) | Classroom-specific staged projection-screen toggle; leaves story/save state unchanged. |
| `ClassroomChairControl` | [`scenes/locations/classroom/classroom_chair_control.gd`](../scenes/locations/classroom/classroom_chair_control.gd) | Classroom-specific staged sit/stand on the chair the protagonist wakes in; keeps the prompt in step with the body and leaves story/save state unchanged. |
| `ImaginedLesson` | [`scenes/locations/classroom/imagined_lesson.gd`](../scenes/locations/classroom/imagined_lesson.gd) | Classroom-only presentation of the imagined teacher B during `expected_b` (distorted figure, after-images, Munch screen filter); switched by `ClassroomPresentation`, never an actor and never saved. See [IMAGINED_LESSON.md](IMAGINED_LESSON.md). |
| `BFantasyBranchMachine` | [`scripts/narrative/b_fantasy_branch_machine.gd`](../scripts/narrative/b_fantasy_branch_machine.gd) | 5-path B fantasy state machine with lightweight imagination probability check and irony hooks. |
| `BullyEncounterMachine` | [`scripts/narrative/bully_encounter_machine.gd`](../scripts/narrative/bully_encounter_machine.gd) | Truancy bully encounter state machine with Q familiarity divergence and 4 response branches. |
| `RhizomeRoomHooks` | [`scripts/world/rhizome_room_hooks.gd`](../scripts/world/rhizome_room_hooks.gd) | Runtime location_entered dispatcher for corridor bully presence and archive name-mode hooks (#534, #535). |
| `BullyPresence` | [`scripts/world/bully_presence.gd`](../scripts/world/bully_presence.gd) | Runtime presence controller spawning court_classmate.glb near YardDoor on truancy. |
| `CustomNameModal` | [`scripts/ui/custom_name_modal.gd`](../scripts/ui/custom_name_modal.gd) | Modal text-input overlay for entering a custom fake name in Teacher N's name-question flow. |
| `NameIdentityFlow` | [`scripts/narrative/name_identity_flow.gd`](../scripts/narrative/name_identity_flow.gd) | 3-way Teacher N name-question flow, archive entrance hooks, and read-only CRT user echo. |
| `PrologueRhizomeState` | [`scripts/narrative/prologue_rhizome_state.gd`](../scripts/narrative/prologue_rhizome_state.gd) | Validated facade over GameState for prologue rhizome flags. |
| `StereotypeLedger` | [`scripts/narrative/stereotype_ledger.gd`](../scripts/narrative/stereotype_ledger.gd) | Catalog loader and state helpers for NPC stereotype impressions (active/struck). |
| `TerminalUpdateCascade` | [`scenes/locations/computer_room/terminal_update_cascade.gd`](../scenes/locations/computer_room/terminal_update_cascade.gd) | 2000s Windows / Dreamcore CRT endless update popup cascade with dual-interrupt exit. |
| `CheckDifficultyTier` | [`scripts/rpg/check_difficulty_tier.gd`](../scripts/rpg/check_difficulty_tier.gd) | Nine-tier Disco skill-check difficulty classifier, exact 2d6 probability math, crit detection, and margin descriptors. |
| `ChoiceCheckPreview` | [`scripts/dialogue/choice_check_preview.gd`](../scripts/dialogue/choice_check_preview.gd) | Lookahead dialogue choice analyzer exposing live visible check odds, modifiers, and retry status without leaking hidden checks. |
| `CheckDiceAnimator` | [`scripts/ui/check_dice_animator.gd`](../scripts/ui/check_dice_animator.gd) | Procedural `_draw()` 2d6 paper-and-ink dice roll animator with headless synchronous settle contract. |
| `NarrativeTypography` | [`scripts/narrative/narrative_typography.gd`](../scripts/narrative/narrative_typography.gd) | Recency dimming curve, speaker-turn spacing rhythm, scene divider detection, CJK+Latin reading-time estimator, and read-only span analysis. |
| `NarrativeStreamFilter` | [`scripts/narrative/narrative_stream_filter.gd`](../scripts/narrative/narrative_stream_filter.gd) | Category/speaker/scene filtering, case-insensitive excerpt search, scene bucketing, and session telemetry over `NarrativeStream`. |
| `PortraitMoodDirector` | [`scripts/ui/portrait_mood_director.gd`](../scripts/ui/portrait_mood_director.gd) | Reactive portrait mood border overlay, check-outcome flashes, and procedural geometric emblems for the six inner voices. |
| `DialogueAudioChoreographer` | [`scripts/audio/dialogue_audio_choreographer.gd`](../scripts/audio/dialogue_audio_choreographer.gd) | Pure procedural additive-synth dialogue, choice, dice, check-outcome, passive-chime, and bark audio engine with `AudioRelease` teardown. |

<!-- class-name-index:end -->

## Shared entry points without `class_name`

Do not make these globally named merely to fit the table above. Use their existing
preload, scene or autoload registration. The autoload registration source is
[project.godot](../project.godot); the list below describes ownership, not a new singleton
policy. See [ARCHITECTURE.md](ARCHITECTURE.md) for the dependency/lifecycle boundaries.

| Entry point | Source | Reuse boundary |
|---|---|---|
| `TestHarness` (local preload alias) | [tests/test_harness.gd](../tests/test_harness.gd) | Reuse `ensure_autoload`, `ensure_state_autoloads`, `clear_session_state`, `arm_watchdog`, `wait_until`, `finish`; setup clears shared test saves. `wait_until(condition, limit_seconds)` is the one place a test waits for a condition: it polls on process frames and reports the last observed state at the deadline, so a time-sensitive assertion does not race the frame rate (issue #207). Test-only, never a runtime dependency. |
| Capture evidence contract | [tests/evidence_contract.gd](../tests/evidence_contract.gd) | Shared authored-line/panel comparison and evidence fingerprints; capture/test-only, not fabricated images. |
| Classroom wall contract | [tests/classroom_wall_contract.gd](../tests/classroom_wall_contract.gd) | Reuse measured wall/render assertions rather than maintaining another wall specification. |
| `Diagnostics` | [scripts/autoload/diagnostics.gd](../scripts/autoload/diagnostics.gd) | Process-wide offline events, filters, bounded writes and player-initiated JSON export. The [event schema](../scripts/diagnostics/event_schema.gd) is the privacy allowlist; [the store](../scripts/diagnostics/log_store.gd) alone owns rotating files. See [offline diagnostics](OFFLINE_DIAGNOSTICS.md). |
| `VoiceMigration` (local preload alias) | [scripts/rpg/inner_voice_migration.gd](../scripts/rpg/inner_voice_migration.gd) | One-way, identity-scoped old voice/check/counter compatibility before GameState replaces a snapshot; no dice recalculation, speaker alias registry or file I/O. Cases in [inner_voice_migration_cases.gd](../tests/inner_voice_migration_cases.gd) run through the existing save-validation suite. |
| `Reader` (local preload alias) | [scripts/rpg/inner_ability_reader.gd](../scripts/rpg/inner_ability_reader.gd) | Reads the inner-voice JSON files and their integer fields, reporting into the caller's error list; the exception-declaration rule lives here too. No registry state, no `class_name`; split out of `inner_abilities.gd` to keep it under the size cap (#349). |
| `GameState` | [scripts/autoload/game_state.gd](../scripts/autoload/game_state.gd) | Named runtime flags and snapshots, not UI or file I/O. |
| `NarrativeState` | [scripts/autoload/narrative_state.gd](../scripts/autoload/narrative_state.gd) | Validated, identity-based knowledge and snapshots. |
| `Save` | [scripts/autoload/save_manager.gd](../scripts/autoload/save_manager.gd) | Versioned save payload, safe file writes, recovery and world binding. |
| `Loc` | [scripts/i18n/loc.gd](../scripts/i18n/loc.gd) | Persist locale choice and emit locale changes; delegate lookup to L10n. |
| `CueAudio` | [scripts/audio/cue_audio.gd](../scripts/audio/cue_audio.gd) | Shared interaction-cue buffers and players, not one copy per caller. |
| `WorldAudio` | [scripts/audio/world_audio.gd](../scripts/audio/world_audio.gd) | Sounds the world makes when touched (the world and SFX buses), separate from the pointer cues in `CueAudio`. |
| `Music` | [scripts/autoload/music_player.gd](../scripts/autoload/music_player.gd) | One background-music player across room changes. |
| `Settings` | [scripts/autoload/settings_manager.gd](../scripts/autoload/settings_manager.gd) | Preferences, bindings, active input device and change notifications. |
| `Session` | [scripts/ui/game_session.gd](../scripts/ui/game_session.gd) | Title/new-game/save-and-quit transactions; menus do not delete saves themselves. |
| Display mode scene script | [scripts/ui/display_mode.gd](../scripts/ui/display_mode.gd) | Shared window size/fullscreen state and guard; not a world controller. |
| Speaker cue scene script | [scripts/world/speaker_cue.gd](../scripts/world/speaker_cue.gd) | Prop-local conversation-triggered sound; not global music or dialogue logic. |
| `Landing` / `RoofEncounter` (local preload aliases) | [container_landing.gd](../scenes/locations/playground/container_landing.gd), [roof_encounter.gd](../scenes/locations/playground/roof_encounter.gd) | The arrival hook cues the yard-owned actor and print at real contact. Woken, he comes out, turns to the container's front and looks round, never up at the roof. The encounter restores only its visit's presentation; no separate dialogue, save writes or controls. |
| `RoofWayDown` / yard tap (local preload alias, scene scripts) | [roof_way_down.gd](../scenes/locations/playground/roof_way_down.gd), [yard_tap.gd](../scenes/locations/playground/yard_tap.gd) | Round 8/12: while the resident watches, the roof ladder asks ladder / jump / wait; the jump creeps bent over to the closed rear and falls behind it (heavier `ConcussionView`), then by the check `confront()`, or `RoofEncounter.search()` while the player hides in a slow crouch (`PlayerController.set_crouching()`) and is found if held in his sight. Water at the tap, drunk or washed, clears the look. Tested by `tests/roof_way_down_test.gd`. |

Example of the **existing** test-only import (the alias is not a `class_name`):

```gdscript
const TestHarness := preload("res://tests/test_harness.gd")
```

### Editor-only tools

The [narrative editor README](../addons/narrative_editor/README.md) maps `core/` paths,
JSON text edits, parity, writer, validator, store and dock. Reuse those editor components
through their existing local preloads; never add a global `class_name`, autoload, export
entry or runtime dependency to make them easier to find. I/O tests use `user://` copies,
not the shipped `res://data/`. Headless assertions live in
[narrative_editor_test.gd](../tests/narrative_editor_test.gd) and
[ability_validation_test.gd](../tests/ability_validation_test.gd).

### Repository / CI tools (Python and shell, not game runtime)

| Need | Existing owner | Important boundary |
|---|---|---|
| Tracked-file inventory and UID auditing | [godot_sidecars.py](../tools/godot_sidecars.py), including `tracked_files(root)` | Shared inventory already handles shallow checkouts and plain fixture trees; the documentation check reuses it. |
| CI pass/fail verdict | [ci_run_check.sh](../tools/ci_run_check.sh) | Preserve nonzero exits, script/parse errors and missing verdict failures. |
| Model inventory/import contract | [model_library.py](../tools/model_library.py) | Uses the existing pack verifier budgets; do not copy the limits. |
| Native mobile export and device smoke tests | [export_mobile.py](../tools/export_mobile.py), [iOS debug entry point](../tools/macos/ios/debug.sh), [ADB smoke](../tools/android/smoke.ps1) | One tracked-source pack/export path; device IPA, Simulator Debug app and unsigned archive are different artifacts. Shared ADB test checks the Android app without wiping logs or saves. |
| Pack contents and size | [verify_build.py](../tools/verify_build.py), [repo_size.py](../tools/repo_size.py) | Export and tracked-source limits are different contracts; no size exceptions. |
| Screenshot validity | [screenshot_evidence.py](../tools/screenshot_evidence.py), [classroom_render_evidence.py](../tools/classroom_render_evidence.py) | Authored-line/manifest evidence and render provenance, not a general Markdown/type index. |
| Clean import preflight for evidence jobs | [ci_import_godot.sh](../tools/ci_import_godot.sh), [contract](ASSET_PIPELINE.md#uids-what-is-tracked-and-how-it-is-checked-67) | After `setup-godot`, block until import finishes, then check a warm editor. Keep both logs and stop on engine exits or warm script errors before reporting evidence. |
| Engine noise attribution | [engine_noise_report.py](../tools/engine_noise_report.py) | Classify actual logs; do not filter them to invent a pass. |
| Character preparation / look generation | [prepare_q.py](../tools/prepare_q.py), [prepare_teacher_n.py](../tools/prepare_teacher_n.py), [build_character_looks.py](../art/characters/build_character_looks.py) | Check source/derived reproducibility and provenance; do not hand-edit generated output. |
| Q garment fix layer | [q_garment.py](../tools/q_garment.py), [garment_authoring.py](../art/character_models/q/garment_authoring.py) | `q_garment.apply()` replays the committed `garment_layers.json.gz` hoodie shell / rib / UV / weight fixes inside `prepare_q.prepare()` (stdlib, fingerprint-checked, byte-exact); `garment_authoring.py` (numpy, authoring-side) regenerates that layer and the fabric texture when the fixes change. |
| Generated environments | [build_outdoor_locations.py](../tools/build_outdoor_locations.py), [build_laboratory.py](../tools/build_laboratory.py) | Regenerate scenes from their owner rather than editing generated locations. |
| Campus spatial blueprint & overlap audit | [campus_spatial_blueprint.py](../tools/campus_spatial_blueprint.py), [tools/architecture/](../tools/architecture/campus_blueprint.py), [check_spatial_overlap.py](../tools/check_spatial_overlap.py), [spatial_precision_report.py](../tools/spatial_precision_report.py) | Single source of truth for multi-floor teaching-block/annex coordinates (`data/locations/campus_architecture.json`), strict zero-overlap verification (`--check` / `--strict`), and offline spatial/camera precision reporting (#558-#563). |
| Font coverage | [subset_font.py](../tools/subset_font.py) | Rebuild/check subsets when game-visible text changes; keep source fonts out of exports. |
| Arrival direction audit | [arrival_direction_audit.gd](../tools/arrival_direction_audit.gd) | Engine-side report of every connection's arrival heading read through the shipped camera; a report, not a gate, and it self-checks against the headings `tests/corridor_art_test.gd` pins. |
| Entry walk clearance | [entry_walk_clearance.py](../tools/entry_walk_clearance.py) | How much room each doorway's entry walk has against the player's capsule; fails when a walk runs into something, and checks the table in `docs/ARRIVAL_DIRECTION.md`. |
| Exit interaction matrix | [location_exit_matrix.py](../tools/location_exit_matrix.py) | Renders both exit reports from the scene parse: the `LOCATION_EXIT_MATRIX.md` summary and `LOCATION_EXIT_INTERACTION_MATRIX.md` (issue #470's 16 fields plus the six per-exit judgments, kept apart). `--check` is the CI gate; its arrival-facing rule is the static twin of `tests/arrival_heading_test.gd`. |
| External Action pins | [check_workflow_action_pins.py](../tools/check_workflow_action_pins.py) | Full commit pins with consistent version comments. |
| Interface palette duplication | [check_ui_palette.py](../tools/check_ui_palette.py) | Refuse one RGB literal in two files; the palette must stay a leaf; report pairs between allowlisted writers. |
| Classroom seat motion | [classroom_seat_motion.gd](../scripts/actors/player/classroom_seat_motion.gd) | Player-only hand and boot contacts, hip descent/rise and chair travel on a shared phase. |
| Seated chair interactable | [seated_chair_interactable.gd](../scripts/interaction/seated_chair_interactable.gd) | One chair, one offer: sit or stand; nothing mid-transfer. The chair advances its separate area and pick boxes with the same transform. |
| Classroom chair and bag control | [classroom_chair_control.gd](../scenes/locations/classroom/classroom_chair_control.gd), [schoolbag.gd](../scenes/environment/props/schoolbag.gd) | Capsule-clear approaches and prop choreography in existing director beats; the bag still returns its original inspection. |
| Seat/chair clearance | [check_seat_clearance.py](../tools/check_seat_clearance.py) | Reads the spawn marker, the chair's meshes and the body's capsule from three scenes and checks the chair's own push gets every part clear of the body: per part, and along the slide, so the chair cannot travel *through* the body on its way out. |
| Interface colour literals | [check_ui_literals.py](../tools/check_ui_literals.py) | The other half of the palette rule: no *new* `Color(<number>…)` inside `scripts/ui/`, per line rather than per file, with an allowlist that records why each remaining one is local. Pure white and pure black are tween endpoints and are skipped. |
| Fixed-frame waits under a scaled clock | [check_flaky_waits.py](../tools/check_flaky_waits.py) | A ratchet on a structural fact, not a semantic verdict: no test whose `Engine.time_scale` exceeds 1.0 may add a fixed-frame wait, and a converted file must leave `BASELINE`. Waits for a condition use `TestHarness.wait_until`. |
| Agent entry/index/template contracts | [check_agent_docs.py](../tools/check_agent_docs.py) | Check public type coverage and local discovery links without importing Godot or changing source files. |

## Keep this map current

1. Add, rename or move a global type? Update exactly one row in its subsystem, keeping
   the actual declaration name, repository-relative source path and a useful boundary.
2. Add a new preload-only/shared helper? Add it to the appropriate discovery section;
   global-type coverage alone cannot discover whether an unregistered script is reusable.
3. Update affected quick routes, callers/tests and relevant canonical design documents.
4. Stage newly added `.gd` files before the inventory check: it follows **tracked** files
   (outside Git it scans a fixture tree, excluding `.git/` and `.godot/`). Then run:

```sh
python3 tools/check_agent_docs.py --check
python3 tests/agent_docs_test.py
```

The independent [Agent documentation workflow](../.github/workflows/agent-docs.yml) runs
on every PR, including changes that introduce a type in a new directory. It rejects a
missing, stale, duplicated, wrongly linked or empty-description type row, duplicate
public declarations, broken local file links in the entry/index/protocol, an instruction
entry over 150 lines, and a PR template without **已检索** or its eight required sections.
It checks file targets, **not external websites, Markdown heading anchors or API semantics**;
existing syntax/runtime tests and human review still apply. A green index is not evidence
that every module is suitable for a particular task or that gameplay was tested.
