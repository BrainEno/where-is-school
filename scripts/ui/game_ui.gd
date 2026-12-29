class_name GameUI
extends CanvasLayer
## Typed access to the presentation nodes that travel with the session.
##
## Keeping the UI in one persistent CanvasLayer means dialogue, backlog, fades and
## the imagination frame survive location changes without re-wiring.

@onready var hud: GameHud = %HUD
@onready var fade: FadeLayer = %FadeLayer
@onready var overlay: ImaginationOverlay = %ImaginationOverlay
@onready var end_card: EndCard = %EndCard
@onready var dialogue_panel: DialoguePanel = %DialoguePanel
@onready var inspection_popup: InspectionPopup = %InspectionPopup
@onready var backlog: BacklogPanel = %BacklogPanel
@onready var check_overlay: CheckOverlay = %CheckOverlay
@onready var minimap_hud: MinimapCoordinateHud = %MinimapHud


func _ready() -> void:
	dialogue_panel.visibility_changed.connect(_on_dialogue_visibility_changed)
	if inspection_popup != null:
		inspection_popup.visibility_changed.connect(_on_dialogue_visibility_changed)
	_on_dialogue_visibility_changed()


func _on_dialogue_visibility_changed() -> void:
	var presenting := dialogue_panel.visible or (inspection_popup != null and inspection_popup.visible)
	hud.set_dialogue_open(presenting)
	if minimap_hud != null:
		minimap_hud.set_dialogue_open(presenting)
