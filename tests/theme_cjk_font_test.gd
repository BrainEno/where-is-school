extends SceneTree
## The two CJK fonts the game ships with, loaded the way the game loads them, after the
## import that produces them.
##
## The first import pass reports `app_theme.tres` pointing at a font that does not exist
## yet: the project theme loads at start-up, before the import queue has reached the file
## it names, and that error is caused by the import being the thing that is running
## (`tools/ci_run_check.sh` names it, and the import audit after the pass is the verdict).
## What the error must NOT mean is that a finished project cannot load its own theme: this
## check runs after the import, loads the theme and both font files, and asks each one for
## the Chinese characters the player actually reads. A font that imports but carries no
## CJK coverage, or a theme that still cannot resolve its ext_resource once the import is
## done, fails here.

const Harness = preload("res://tests/test_harness.gd")

const THEME_PATH := "res://assets/ui/app_theme.tres"
const SANS_PATH := "res://assets/fonts/NotoSansSC-Regular.ttf"
const SERIF_PATH := "res://assets/fonts/NotoSerifSC-Regular.otf"

## Characters the player reads in the shipped zh-CN text: the classroom's own name, the
## talk prompt, and the walk conversation's lines.
const SAMPLE_GLYPHS := "课校说话走。"

var _check := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "theme_cjk_font_test.gd")
	_check_fonts()
	Harness.finish(
		self, _check.failures,
		"The theme and both CJK fonts load after the import, with the Chinese glyphs the game reads."
	)


func _check_fonts() -> void:
	var theme := load(THEME_PATH) as Theme
	_check.expect(theme != null, "%s did not load as a Theme." % THEME_PATH)
	if theme == null:
		return
	var sans := theme.default_font as FontFile
	_check.expect(sans != null, "The theme's default font is not a FontFile.")
	if sans != null:
		_check.expect(
			sans.resource_path == SANS_PATH,
			"The theme's default font is '%s', expected '%s'." % [sans.resource_path, SANS_PATH]
		)
		_check_glyphs(sans, "NotoSansSC (theme default)")
	var serif := load(SERIF_PATH) as FontFile
	_check.expect(serif != null, "%s did not load as a FontFile." % SERIF_PATH)
	if serif != null:
		_check.expect(
			serif.resource_path == SERIF_PATH,
			"The dialogue font resolved to '%s'." % serif.resource_path
		)
		_check_glyphs(serif, "NotoSerifSC (dialogue)")


func _check_glyphs(font: FontFile, label: String) -> void:
	for glyph: String in SAMPLE_GLYPHS:
		_check.expect(
			font.has_char(glyph.unicode_at(0)),
			"%s is missing the glyph for '%s' (U+%04X)." % [label, glyph, glyph.unicode_at(0)]
		)
