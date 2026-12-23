"""Regenerates the street and residential-area blockouts.

The geometry stays in one box table per space so it can be reviewed and edited
here instead of in a thousand-line .tscn. The green animal
(`scenes/environment/fauna/green_animal.tscn`) is authored by hand, because its
shape is a narrative decision, not a blockout.

Run from the repository root: `python3 tools/build_outdoor_locations.py [location ...]`
(no argument rewrites every location; see `main()` for why naming one matters).
"""
import math
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Layer 4 is included in LocationNavigation.geometry_collision_mask and the interaction
# occluder mask, but excluded from the player's collision mask. Visible stair blocks remain
# in the bake and still occlude sight while the player rides the smooth ramp.
NAVIGATION_ONLY_LAYER = 1 << 3
# Layer 5 is for invisible bake-only treads: they complete navigation over tall landings
# without colliding with the player or blocking interaction line-of-sight.
BAKE_ONLY_LAYER = 1 << 4
# Layer 3 is in the player's collision mask but not the navigation or interaction-occluder
# masks. The teaching block's glass safety panels use it (`build_teaching_block.py`). Q does not
# collide with it: the classroom chairs and those panels must not block her.
PLAYER_ONLY_LAYER = 1 << 2
# Layer 6 is the walkable-top layer: the player's and Q's collision masks both include it, and
# no navigation, interaction-occluder or pointer mask does. Thin landing-top colliders use it, so
# both walking bodies stand on a raised landing while the tall visible plinths stay non-solid. It
# is deliberately not layer 3, which Q must walk through.
LANDING_TOP_LAYER = 1 << 5

# Layer 8 is in no body mask but the camera occluder fader's (which casts against every
# layer): nothing walks into it, clicks on it, bakes it, or is hidden from an interaction by
# it. A dead tree's fader box is on it, so the tree fades when it stands between the camera
# and the player without its twigs becoming a wall.
FADE_ONLY_LAYER = 1 << 7

# The teaching block's long front, as the front yard sees it (x -11 is its face); the stage
# pass paints the barred windows across it. North of the glass entrance's recess.
STREET_SCHOOL_Z = (-8.3, 12.7)
# ... and south of it, to the yard's south wall.
SCHOOL_SOUTH_Z = (20.0, 32.3)

# The school wall (围墙) between the front yard and the street, and the gate in it (校门):
# the retractable gate's opening (伸缩门), its pier, the side door's opening (小门), its pier.
# The street sees the wall's east face at x -11.0 (SCHOOL_WALL_X); the front yard sees its west
# face at x 15.0 (YARD_WALL_X). Both share z, so the door is at the same place either side.
# docs/GLOSSARY.md has the names.
SCHOOL_WALL_X = -11.15
YARD_WALL_X = 15.15
SCHOOL_WALL_H = 2.6
GATE_PIER = 0.6
STREET_GATE_Z = (8.5, 14.65)
STREET_DOOR_Z = (15.25, 16.35)
GATE_HEIGHT = 1.75
DOOR_HEIGHT = 2.2

# The front yard (前操场): dirt from the teaching block (west, x -11) to the school wall
# (east), with a low railing north and south and more sports ground past it. The glass entrance is the
# street's old one, where it was, so the corridor's door still lands in the same recess.
FRONT_YARD_Z = (-8.3, 32.3)
# Round 25: the landing outside the glass doors and its three steps down to the dirt.
FRONT_PORCH_TOP = 0.6
FRONT_PORCH_STEPS = 3
FRONT_PORCH_RUN = 0.35
FRONT_PORCH_LANDING_X = (-11.0, -8.65)
FRONT_PORCH_LANDING_Z = (12.5, 19.1)
FRONT_PORCH_STEP_Z = (13.0, 18.6)
# Dead trees: (x, z, variant, yaw degrees; multiples of 90 keep the crown in its fader box).
# Round 26: the last three stand in the strip between the north railing and the school
# wall's new north run - the grove seen from the yard, out of reach behind the railing.
FRONT_YARD_TREES = (
    (-6.4, 4.2, "a", 0), (-6.8, -4.0, "b", 90), (6.2, -3.6, "c", 180), (10.2, 3.6, "a", 270),
    (-6.6, 26.4, "c", 0), (3.4, 22.8, "b", 270), (11.0, 27.6, "a", 90),
    # the last three stand in the strip behind the north railing, near the grove's
    # trees 9, 11 and 12 (a tenth of a metre off the strict mapping is invisible);
    # the middle one stands 1.4 m west of its strict mapping, out of the lane's
    # walk - the bake's 0.5 m agent radius needs the whole lane width clear
    (1.95, -17.9, "b", 180), (-2.05, -19.5, "c", 270), (-3.35, -17.9, "a", 0),
)
# The box each crown grows in (front_yard_meshes.TREE_BOUNDS), as the fader's collider.
FRONT_YARD_TREE_BOX = (5.4, 7.3)

# Round 26: the north grove (北面枯树小道), a new walkable location (docs/MAP_PLAN.md §5,
# school layout phase 2): a narrow strip of dead trees between iron railings (铁栏杆) and
# the school wall, a mirrored L hugging the grounds' north-east corner. The east leg starts
# beside the front yard's school gate and runs north along the wall; at the corner it turns
# west and runs above the front yard and the teaching block, ending where the wall stops
# and the court (playground) opens - the one gap the wall leaves on the west. The yards
# stay as they are; each reaches the strip through a click exit beside its own mouth.
# The strip's north wall sits at z -20.7 (its inner face z -20.55), the same line the front
# yard's own north wall is drawn on; the court's back wall and the strip's floor carry on
# at the same heights, so both yards' edges read as the same grounds.
# Round 34: the lane's mouth in the NorthRail (小树林窄通道的口), x range of the gap the
# north rail splits around - the fenced walk behind the teaching block runs north from
# here to the wall's lane door at x -0.6.
FRONT_LANE_MOUTH = (-1.6, 0.4)
GROVE_WALL_H = 2.6
GROVE_STRIP_W = 3.4             # railing line to wall face
GROVE_CORNER_Z = -20.55         # the north wall's inner face
GROVE_SOUTH_Z = 3.4             # the strip's south end, where the mouth opening stands
GROVE_MOUTH_Z = (0.0, 1.4)      # the opening in the east wall, one person wide
GROVE_RAIL_Z = -17.15           # the horizontal run's railing line
GROVE_WEST_X = -23.6            # where the railing ends and the court opens
GROVE_RAIL_V_LEN = 20.55        # the west railing run, mouth post to the corner
GROVE_RAIL_H_LEN = 23.6         # the south railing run, corner post to the west end post
# Round 28, the gym's bleacher tiers (看台): four steps rising north from the court,
# a full-width run on the north wall's foot (build_gym).
BLEACHER_TIERS = 4
BLEACHER_RISE = 0.45
BLEACHER_RUN = 0.9
BLEACHER_C_X = 8.0
BLEACHER_WIDTH = 10.4
BLEACHER_Z0 = -29.0
# A crown box on its own layer: in the camera_occluder group so the fader finds it, but on
# a layer neither the bake (mask 25) nor the body (mask 5) reads - a crown that fades
# without sealing the strip the route has to weave through.
GROVE_FADE_LAYER = 1 << 10
# Far trees across the railings, out of reach: the yard's east margin seen from the
# strip. Each stands in a fading crown box and a fading trunk box (the grove's fade
# layer, in the camera_occluder group), so a sight line that crosses one fades it the
# way the front yard fades its own trees.
GROVE_FAR_TREES = (
    (-1.55, -4.3, "a", 270), (-18.15, -3.7, "a", 0), (-18.55, -11.9, "b", 90),
    (-5.55, -11.5, "c", 180), (-3.0, -12.4, "c", 90), (-8.0, -14.6, "b", 270),
    (-13.4, -13.2, "a", 0),
)
# Dead trees along the L: (x, z, variant, yaw; multiples of 90 keep the crown in its box).
# The trunks stand clear of the walked lines (x 1.7 down the east leg, z -18.85 along the
# north leg) and of each other's weave gaps: trunks at x 0.85 / 2.55 leave a 1.28 m band
# for the agent between them, and along the north leg the z -17.9 / -19.5 pairs leave a
# 1.18 m one at z -18.11..-19.29.
GROVE_TREES = (
    (0.85, -3.6, "a", 0), (2.55, -6.2, "b", 90), (0.85, -8.8, "c", 180), (2.55, -11.4, "a", 270),
    (0.85, -14.0, "b", 0), (2.55, -16.4, "c", 90), (2.85, -20.0, "a", 180),
    (-1.6, -19.5, "b", 270), (-4.3, -17.9, "c", 0), (-7.0, -19.5, "a", 90), (-9.7, -17.9, "b", 180),
    (-12.4, -19.5, "c", 270), (-15.1, -17.9, "a", 0), (-17.6, -19.6, "b", 90), (-20.6, -17.8, "c", 180),
)

MATS = {
    "asphalt": "res://assets/materials/outdoor_asphalt.tres",
    "concrete": "res://assets/materials/outdoor_concrete.tres",
    "brick": "res://assets/materials/outdoor_brick.tres",
    "hedge": "res://assets/materials/outdoor_hedge.tres",
    "shutter": "res://assets/materials/shutter_metal.tres",
    "soil": "res://assets/materials/outdoor_soil.tres",
    "lamp": "res://assets/materials/lamp_glow.tres",
    "metal": "res://assets/materials/metal_dark.tres",
    "glass": "res://assets/materials/glass_pane.tres",
    "dusk": "res://assets/materials/dusk_glow.tres",
    "wall": "res://assets/materials/wall_paint.tres",
    "floor": "res://assets/materials/floor_concrete.tres",
    "wood": "res://assets/materials/desk_wood.tres",
    "trim": "res://assets/materials/wall_trim.tres",
    "slate": "res://assets/materials/board_slate.tres",
    "paper": "res://assets/materials/paper_pale.tres",
    "green": "res://assets/materials/animal_green.tres",
}


class Scene:
    def __init__(self, root_name, location_id):
        self.root_name = root_name
        self.location_id = location_id
        self.boxes = []      # (name, pos, size, mat, group, body, collision_layer, rotation, shadow)
        self.extras = []     # literal node blocks
        self.env = None
        self.sun = None
        self.props = []      # (name, scene path, pos, degrees) — an imported model wrapper
        self.interactables = []
        self.exits = []
        self.spawns = []
        self.ambience = None
        self.ramps = []      # (name, pos, size, rotation, collision_layer) - see _ramp/_tread
        self.shapes = []     # (name, body, pos, size) - an extra shape-only collider on a box


    def box(self, name, pos, size, mat, group=None, body=True, collision_layer=1,
            rotation=None, shadow=True, parent=".", shape_size=None, shape_pos=None):
        """One box, square to the scene. `rotation` (degrees) turns the node for a staged
        piece that must face the fixed camera; `shadow` False keeps a glow card from
        shading the ground (emits `cast_shadow = 0`). `shape_size`/`shape_pos` move the
        body's collider off the mesh box (body-local position) when the solid must differ
        from what is drawn: the school back wall stops at the east block's face while the
        drawn wall keeps its full length."""
        self.boxes.append((name, pos, size, mat, group, body, collision_layer, rotation, shadow, parent,
                           size if shape_size is None else shape_size, shape_pos))

    def shape(self, name, body, pos, size):
        """An extra collider on a body `box()` already declared, with no mesh of its own.

        For art hung above a body's own box (a coping on a pier): the collider is as wide
        as the hung art, so a sight line that crosses the art also crosses a collider of
        the same camera_occluder body and the fader fades it. `pos` is body-local."""
        self.shapes.append((name, body, pos, size))

    def ramp(self, name, pos, size, rotation, collision_layer=1):
        self.ramps.append((name, pos, size, rotation, collision_layer))

    def extra(self, text):
        self.extras.append(text)

    def emit(self):
        used = []
        for _, _, _, mat, *_ in self.boxes:
            if mat not in used:
                used.append(mat)
        for item in self.interactables + self.exits:
            if item.get("mat") and item["mat"] not in used:
                used.append(item["mat"])

        lines = []
        ext = []
        ext.append(('Script', 'res://scripts/world/location_root.gd', '1_location_root'))
        for i, mat in enumerate(used):
            ext.append(('StandardMaterial3D', MATS[mat], f'{i + 2}_{mat}'))
        base = len(used) + 2
        ext.append(('PackedScene', 'res://scenes/interaction/interactable.tscn', f'{base}_interactable'))
        ext.append(('PackedScene', 'res://scenes/interaction/location_exit.tscn', f'{base + 1}_location_exit'))
        ext.append(('AudioStream', 'res://assets/audio/room_tone_walkway.wav', f'{base + 2}_ambience'))
        ext.append(('Script', 'res://scripts/world/ambience_player.gd', f'{base + 3}_ambience_player'))
        ext.append(('Script', 'res://scripts/world/location_navigation.gd', f'{base + 5}_navigation'))
        has_animal = any(i.get('animal') for i in self.interactables)
        if has_animal:
            ext.append(('PackedScene', 'res://scenes/environment/fauna/green_animal.tscn', f'{base + 4}_animal'))

        # Model wrappers are hand-authored scenes under scenes/environment/, never files
        # this script writes: the generator only decides *where* one stands, so a
        # regeneration cannot overwrite the wrapper or its collision (issue #21).
        prop_ids = {}
        for item in self.props:
            if item[1] not in prop_ids:
                prop_ids[item[1]] = f'{base + 6 + len(prop_ids)}_prop'
                ext.append(('PackedScene', item[1], prop_ids[item[1]]))

        shot_ids = {}
        for item in self.interactables:
            shot = item.get("shot")
            if shot and shot not in shot_ids:
                shot_ids[shot] = f"shot_{len(shot_ids)}"
                ext.append(('Resource', shot, shot_ids[shot]))

        # An interactable whose use is staged by its own script (a StagedInteractable
        # subclass that sets its handler) keeps the shared scene and swaps the script.
        script_ids = {}
        for item in self.interactables + self.exits:
            script = item.get("script")
            if script and script not in script_ids:
                script_ids[script] = f"staged_{len(script_ids)}"
                ext.append(('Script', script, script_ids[script]))

        mat_res = {mat: f'{i + 2}_{mat}' for i, mat in enumerate(used)}

        # sub resources: one shape + one mesh per box
        subs = []
        sub_ids = []
        for index, (name, pos, size, mat, group, body, collision_layer, _rotation, _shadow, _parent,
                    shape_size, _shape_pos) in enumerate(self.boxes):
            shape_id = f'BoxShape3D_{index}' if body else None
            mesh_id = f'BoxMesh_{index}'
            if body:
                subs.append((shape_id, 'BoxShape3D', 'size = Vector3(%s, %s, %s)' % tuple(shape_size)))
            subs.append((mesh_id, 'BoxMesh', 'size = Vector3(%s, %s, %s)' % tuple(size)))
            sub_ids.append((shape_id, mesh_id))
        for index, (name, pos, size, rotation, collision_layer) in enumerate(self.ramps):
            subs.append((f'RampShape_{index}', 'BoxShape3D', 'size = Vector3(%s, %s, %s)' % tuple(size)))
        shape_subs = []
        for index, (_, _, _, size) in enumerate(self.shapes):
            sid = f'ExtraShape_{index}'
            shape_subs.append(sid)
            subs.append((sid, 'BoxShape3D', 'size = Vector3(%s, %s, %s)' % tuple(size)))

        lines.append('[gd_scene load_steps=%d format=3]\n' % (len(ext) + len(subs) + 2))
        for kind, path, rid in ext:
            lines.append(f'[ext_resource type="{kind}" path="{path}" id="{rid}"]')
        lines.append('')
        lines.append('[sub_resource type="Environment" id="Environment_1"]')
        lines.append('background_mode = 1')
        lines.append('background_color = %s' % self.env['sky'])
        lines.append('ambient_light_source = 2')
        lines.append('ambient_light_color = %s' % self.env['ambient'])
        lines.append('ambient_light_energy = %s' % self.env['energy'])
        lines.append('tonemap_mode = 2')
        lines.append('fog_enabled = true')
        lines.append('fog_light_color = %s' % self.env['fog'])
        lines.append('fog_density = %s' % self.env['fog_density'])
        lines.append('adjustment_enabled = true')
        lines.append('adjustment_saturation = %s' % self.env['saturation'])
        lines.append('')
        for sid, stype, body in subs:
            lines.append(f'[sub_resource type="{stype}" id="{sid}"]')
            lines.append(body)
            lines.append('')

        def v3(v):
            return 'Vector3(%s, %s, %s)' % tuple(v)

        lines.append(f'[node name="{self.root_name}" type="Node3D"]')
        lines.append('script = ExtResource("1_location_root")')
        lines.append(f'location_id = &"{self.location_id}"')
        lines.append('')
        lines.append('[node name="WorldEnvironment" type="WorldEnvironment" parent="."]')
        lines.append('environment = SubResource("Environment_1")')
        lines.append('')
        lines.append('[node name="Navigation" type="NavigationRegion3D" parent="."]')
        lines.append(f'script = ExtResource("{base + 5}_navigation")')
        lines.append('')
        lines.append('[node name="Sun" type="DirectionalLight3D" parent="."]')
        lines.append('rotation_degrees = %s' % v3(self.sun['rotation']))
        lines.append('light_color = %s' % self.sun['color'])
        lines.append('light_energy = %s' % self.sun['energy'])
        lines.append('shadow_enabled = true')
        lines.append('directional_shadow_max_distance = 90.0')
        lines.append('')

        shapes_of_body = {}
        for index, (name, body, pos, size) in enumerate(self.shapes):
            shapes_of_body.setdefault(body, []).append((name, pos, shape_subs[index]))

        for index, (name, pos, size, mat, group, body, collision_layer, rotation, shadow, parent,
                    _shape_size, shape_pos) in enumerate(self.boxes):
            shape_id, mesh_id = sub_ids[index]
            group_text = f' groups=[{", ".join(chr(34) + g + chr(34) for g in group)}]' if group else ''
            if body:
                lines.append(f'[node name="{name}" type="StaticBody3D" parent="{parent}"{group_text}]')
                lines.append('position = %s' % v3(pos))
                if rotation is not None:
                    lines.append('rotation_degrees = %s' % v3(rotation))
                if collision_layer != 1:
                    lines.append(f'collision_layer = {collision_layer}')
                lines.append('')
                lines.append(f'[node name="CollisionShape3D" type="CollisionShape3D" parent="{name}"]')
                if shape_pos is not None:
                    lines.append('position = %s' % v3(shape_pos))
                lines.append(f'shape = SubResource("{shape_id}")')
                lines.append('')
                for shape_name, shape_pos, shape_sid in shapes_of_body.get(name, []):
                    lines.append(f'[node name="{shape_name}" type="CollisionShape3D" parent="{name}"]')
                    lines.append('position = %s' % v3(shape_pos))
                    lines.append(f'shape = SubResource("{shape_sid}")')
                    lines.append('')
                lines.append(f'[node name="MeshInstance3D" type="MeshInstance3D" parent="{name}"]')
                lines.append(f'mesh = SubResource("{mesh_id}")')
                lines.append(f'material_override = ExtResource("{mat_res[mat]}")')
                if not shadow:
                    lines.append('cast_shadow = 0')
            else:
                lines.append(f'[node name="{name}" type="MeshInstance3D" parent="{parent}"{group_text}]')
                lines.append('position = %s' % v3(pos))
                if rotation is not None:
                    lines.append('rotation_degrees = %s' % v3(rotation))
                lines.append(f'mesh = SubResource("{mesh_id}")')
                lines.append(f'material_override = ExtResource("{mat_res[mat]}")')
                if not shadow:
                    lines.append('cast_shadow = 0')
            lines.append('')

        for index, (name, pos, size, rotation, collision_layer) in enumerate(self.ramps):
            lines.append(f'[node name="{name}" type="StaticBody3D" parent="."]')
            lines.append('position = %s' % v3(pos))
            lines.append('rotation = %s' % v3(rotation))
            if collision_layer != 1:
                lines.append(f'collision_layer = {collision_layer}')
            lines.append('')
            lines.append(f'[node name="CollisionShape3D" type="CollisionShape3D" parent="{name}"]')
            lines.append(f'shape = SubResource("RampShape_{index}")')
            lines.append('')

        for name, scene_path, pos, degrees in self.props:
            lines.append(f'[node name="{name}" parent="." instance=ExtResource("{prop_ids[scene_path]}")]')
            lines.append('position = %s' % v3(pos))
            if degrees:
                lines.append('rotation = Vector3(0, %s, 0)' % round(math.radians(degrees), 6))
            lines.append('')

        if self.interactables or self.exits:
            lines.append('[node name="Interactables" type="Node3D" parent="."]')
            lines.append('')
        for item in self.interactables:
            lines.append(f'[node name="{item["name"]}" parent="Interactables" instance=ExtResource("{base}_interactable")]')
            if item.get('script'):
                lines.append(f'script = ExtResource("{script_ids[item["script"]]}")')
            lines.append('position = %s' % v3(item['pos']))
            lines.append(f'interact_id = &"{item["id"]}"')
            if item.get('prompt_key'):
                lines.append(f'prompt_key = "{item["prompt_key"]}"')
            if item.get('prompt'):
                lines.append(f'prompt_text = "{item["prompt"]}"')
            if item.get('inspection'):
                lines.append(f'inspection_id = &"{item["inspection"]}"')
            if item.get('route'):
                lines.append(f'conversation_route = &"{item["route"]}"')
            lines.append(f'radius = {item.get("radius", 1.1)}')
            if item.get('shot'):
                lines.append(f'camera_shot = ExtResource("{shot_ids[item["shot"]]}")')
            _support_lines(lines, item)
            _outline_lines(lines, item)
            lines.append('')
            if item.get('animal'):
                lines.append(f'[node name="GreenAnimal" parent="Interactables/{item["name"]}" instance=ExtResource("{base + 4}_animal")]')
                lines.append('position = Vector3(0, -0.35, 0)')
                lines.append('')
        for item in self.exits:
            lines.append(f'[node name="{item["name"]}" parent="Interactables" instance=ExtResource("{base + 1}_location_exit")]')
            if item.get('script'):
                lines.append(f'script = ExtResource("{script_ids[item["script"]]}")')
            lines.append('position = %s' % v3(item['pos']))
            lines.append(f'interact_id = &"{item["id"]}"')
            if item.get('prompt_key'):
                lines.append(f'prompt_key = "{item["prompt_key"]}"')
            if item.get('prompt'):
                lines.append(f'prompt_text = "{item["prompt"]}"')
            lines.append(f'radius = {item.get("radius", 1.2)}')
            _support_lines(lines, item)
            _outline_lines(lines, item)
            if item.get('scene'):
                lines.append(f'destination_scene = "{item["scene"]}"')
                lines.append(f'destination_spawn = &"{item["spawn"]}"')
                lines.append(f'destination_id = &"{item["id_dest"]}"')
            if item.get('required_flag'):
                lines.append(f'required_flag = &"{item["required_flag"]}"')
                lines.append(f'blocked_inspection_id = &"{item["blocked_inspection"]}"')
            if item.get('milestone'):
                lines.append('is_milestone_end = true')
                lines.append(f'end_card_key = "{item["milestone"]}"')
            lines.append('')

        lines.append('[node name="SpawnPoints" type="Node3D" parent="."]')
        lines.append('')
        for spawn in self.spawns:
            # (name, pos) keeps the legacy "keep the previous heading" behaviour. A third
            # element may declare the arrival heading: {"rotation": (x, y, z)} is written as
            # rotation_degrees, and "entry_facing": True marks it as authoritative (see
            # location_host.gd ENTRY_FACING_META). Doors into and out of the teaching block use it.
            name, pos = spawn[0], spawn[1]
            options = spawn[2] if len(spawn) > 2 else {}
            lines.append(f'[node name="{name}" type="Marker3D" parent="SpawnPoints" groups=["spawn_point"]]')
            lines.append('position = %s' % v3(pos))
            if 'rotation' in options:
                lines.append('rotation_degrees = %s' % v3(options['rotation']))
            if options.get('entry_facing'):
                lines.append('metadata/entry_facing = true')
            if options.get('entry_walk'):
                # Metres walked straight ahead as part of arriving (LocationHost.ENTRY_WALK_META).
                lines.append('metadata/entry_walk = %s' % float(options['entry_walk']))
            lines.append('')
        lines.append('[node name="Ambience" type="AudioStreamPlayer" parent="."]')
        lines.append(f'stream = ExtResource("{base + 2}_ambience")')
        lines.append('volume_db = %s' % self.ambience['volume'])
        lines.append(f'script = ExtResource("{base + 3}_ambience_player")')
        lines.append('target_db = %s' % self.ambience['target'])
        lines.append('')
        return '\n'.join(lines)


def build_street():
    s = Scene("Street", "street")
    s.env = {
        'sky': 'Color(0.243, 0.196, 0.176, 1)',
        'ambient': 'Color(0.52, 0.43, 0.36, 1)',
        'energy': '1.05',
        'fog': 'Color(0.34, 0.27, 0.22, 1)',
        'fog_density': '0.004',
        'saturation': '0.85',
    }
    s.sun = {'rotation': (-14, 38, 0), 'color': 'Color(1, 0.72, 0.5, 1)', 'energy': 2.1}
    s.ambience = {'volume': -16.0, 'target': -24.0}

    # ground and pavements
    s.box("Road", (0, -0.1, -8), (22, 0.2, 56), "asphalt")
    s.box("PavementEast", (13, 0.075, -8), (8, 0.15, 56), "concrete")
    s.box("KerbEast", (8.9, 0.12, -8), (0.35, 0.24, 56), "concrete")
    s.box("PavementWest", (-10.5, 0.075, -8), (1.0, 0.15, 56), "concrete")
    s.box("KerbWest", (-9.9, 0.12, -8), (0.35, 0.24, 56), "concrete")
    # The west side is the school wall (围墙), not the school: the teaching block stands back
    # behind it across the front yard (前操场), painted by the stage pass and out of reach.
    # The gate (校门) is in the wall at the south end: the retractable gate, shut, and beside
    # it the side door (小门) that goes back in. docs/GLOSSARY.md has the names.
    _school_wall(s, SCHOOL_WALL_X, (-36.0, 19.6), 1)
    # the wall's ivory foot along the street, where the receipt hatch is set
    s.box("SchoolWallDado", (-11.15, 0.6, (-36.0 + STREET_GATE_Z[0] - GATE_PIER) / 2),
          (0.5, 1.2, STREET_GATE_Z[0] - GATE_PIER + 36.0), "concrete")
    # the camera on a bracket that the school wall conversation points out, on the gate's
    # north pier, looking down past the gate at the foot of the wall
    pier_z = STREET_GATE_Z[0] - GATE_PIER / 2
    s.box("WallCameraBracket", (-10.62, 2.9, pier_z), (0.46, 0.06, 0.06), "metal", None, False)
    s.box("WallCamera", (-10.36, 2.82, pier_z), (0.3, 0.16, 0.18), "metal", None, False)
    # east side buildings
    s.box("FlatBlockA", (17, 5.5, 6), (10, 11, 16), "brick", ["camera_occluder"])
    s.box("FlatBlockB", (16, 7.0, -12), (8, 14, 14), "brick", ["camera_occluder"])
    s.box("ShopBlock", (14, 3.6, -24), (8, 7.2, 10), "concrete", ["camera_occluder"])
    s.box("ShopShutter", (9.85, 1.6, -24), (0.2, 3.2, 6), "shutter", ["camera_occluder"])
    # windows (dark glass) on the west faces of the blocks
    for i, z in enumerate((12.5, 9.5, 6.5, 3.5, 0.5)):
        for j, y in enumerate((4.2, 7.4)):
            s.box(f"WindowA_{i}_{j}", (11.9, y, z), (0.12, 1.6, 1.4), "glass", None, False)
    for i, z in enumerate((-7.0, -10.0, -13.0, -16.0)):
        for j, y in enumerate((3.6, 6.8, 10.0)):
            s.box(f"WindowB_{i}_{j}", (11.9, y, z), (0.12, 1.5, 1.3), "glass", None, False)
    s.box("LitWindow", (11.85, 6.8, -13.0), (0.14, 1.5, 1.3), "dusk", None, False)
    # street furniture
    s.box("LampPost", (10.6, 3.1, -18), (0.24, 6.2, 0.24), "metal")
    s.box("LampHead", (10.6, 6.1, -18), (1.5, 0.3, 0.5), "metal", None, False)
    s.box("LampGlow", (10.5, 5.95, -18), (1.2, 0.06, 0.4), "lamp", None, False)
    # Round 30, street deepening: a second lamp down the road, the crossing's zebra, a
    # manhole, bollards on the kerb line, a bench by the shop, and the shopfront's blank
    # sign under an awning - mesh-only, so the road's walk and the shape counts stay.
    s.box("LampPost2", (10.6, 3.1, 6), (0.24, 6.2, 0.24), "metal")
    s.box("LampHead2", (10.6, 6.1, 6), (1.5, 0.3, 0.5), "metal", None, False)
    s.box("LampGlow2", (10.5, 5.95, 6), (1.2, 0.06, 0.4), "lamp", None, False)
    for i in range(12):
        s.box(f"Zebra{i}", (-7.9 + i * 1.5, 0.03, -30.0), (0.75, 0.06, 2.4), "paper", None, False)
    s.box("Manhole", (1.0, 0.03, -4.0), (1.1, 0.06, 0.9), "metal", None, False)
    for i, z in enumerate((-19.5, -18.0, -16.5)):
        s.box(f"Bollard{i}", (8.55, 0.375, z), (0.16, 0.75, 0.16), "metal")
    s.box("ShopBenchSeat", (10.5, 0.48, -20.2), (0.45, 0.07, 1.8), "wood")
    s.box("ShopBenchLegNorth", (10.5, 0.225, -20.9), (0.4, 0.45, 0.08), "metal")
    s.box("ShopBenchLegSouth", (10.5, 0.225, -19.5), (0.4, 0.45, 0.08), "metal")
    s.box("ShopAwning", (9.5, 2.9, -24.0), (0.85, 0.08, 6.0), "trim")
    s.box("ShopSign", (9.82, 3.5, -24.0), (0.08, 0.7, 4.6), "paper")
    s.box("ShopPoster", (9.83, 1.6, -21.0), (0.04, 0.8, 0.55), "paper", None, False)
    s.box("FlatPoster", (11.83, 1.8, 9.8), (0.04, 1.0, 0.7), "paper", None, False)
    s.box("NoticePole", (9.4, 1.4, 2.0), (0.14, 2.8, 0.14), "metal")
    s.box("NoticeSheet", (9.32, 2.0, 2.0), (0.04, 0.6, 0.42), "paper", None, False)
    s.box("BinsA", (10.9, 0.55, -2), (0.7, 1.1, 0.7), "shutter")
    s.box("BinsB", (11.8, 0.55, -2), (0.7, 1.1, 0.7), "metal")
    # Round 31, the rough models refined: the two flat blocks stop being brick boxes with
    # glass stuck on them - every window gets a frame (two jambs, a head, a proud sill), the
    # west face grows air-conditioners, a drainpipe with brackets and a shoe, a parapet at
    # the roofline, and block B a water tank on legs and a vent - and the shopfront grows a
    # glazed door in its own frame with a threshold, guide rails for the shutter, a sign
    # that projects on two arms, a stack of crates, a lamp over the door and a valance under
    # the awning. The wall gains its coping and a lamp at the crossing. All mesh-only except
    # the two crates the player could walk into, which is the round's whole shape delta.
    for i, z in enumerate((12.5, 9.5, 6.5, 3.5, 0.5)):
        for j, y in enumerate((4.2, 7.4)):
            for side, dz in (("JamN", -1.0), ("JamS", 1.0)):
                s.box(f"WinFrameA_{i}_{j}_{side}", (11.85, y, z + dz * 0.77), (0.3, 1.9, 0.14), "concrete", None, False)
            s.box(f"WinFrameA_{i}_{j}_Head", (11.85, y + 0.88, z), (0.3, 0.16, 1.82), "concrete", None, False)
            s.box(f"WinFrameA_{i}_{j}_Sill", (11.78, y - 0.87, z), (0.36, 0.14, 1.9), "concrete", None, False)
    for i, z in enumerate((-7.0, -10.0, -13.0, -16.0)):
        for j, y in enumerate((3.6, 6.8, 10.0)):
            for side, dz in (("JamN", -1.0), ("JamS", 1.0)):
                s.box(f"WinFrameB_{i}_{j}_{side}", (11.85, y, z + dz * 0.72), (0.3, 1.8, 0.14), "concrete", None, False)
            s.box(f"WinFrameB_{i}_{j}_Head", (11.85, y + 0.83, z), (0.3, 0.16, 1.72), "concrete", None, False)
            s.box(f"WinFrameB_{i}_{j}_Sill", (11.78, y - 0.82, z), (0.36, 0.14, 1.8), "concrete", None, False)
    for i, z in enumerate((6.5, 9.5)):
        s.box(f"AirConA_{i}", (11.72, 2.95, z), (0.5, 0.45, 0.6), "metal", None, False)
    s.box("DrainPipe", (11.87, 5.5, 13.7), (0.16, 10.8, 0.16), "metal", None, False)
    for y in (2.6, 6.6, 10.4):
        s.box(f"DrainPipeBracket_{y}", (11.96, y, 13.7), (0.2, 0.06, 0.06), "metal", None, False)
    s.box("DrainPipeShoe", (11.87, 0.32, 13.7), (0.2, 0.35, 0.24), "metal", None, False)
    s.box("FlatParapetA", (12.05, 11.15, 6.0), (0.25, 0.3, 16.0), "concrete", None, False)
    s.box("FlatParapetB", (12.05, 14.15, -12.0), (0.25, 0.3, 14.0), "concrete", None, False)
    for dx, dz in ((-0.55, -0.55), (0.55, -0.55), (-0.55, 0.55), (0.55, 0.55)):
        s.box(f"WaterTankLeg_{dx}_{dz}", (16.4 + dx, 14.25, -14.8 + dz), (0.12, 0.5, 0.12), "metal", None, False)
    s.box("WaterTank", (16.4, 15.15, -14.8), (1.7, 1.3, 1.7), "metal", None, False)
    s.box("RoofVent", (18.2, 14.25, -8.0), (0.7, 0.5, 0.7), "metal", None, False)
    s.box("ShopDoor", (9.96, 1.15, -20.0), (0.1, 2.3, 1.0), "glass", None, False)
    s.box("ShopDoorJambN", (9.87, 1.21, -20.57), (0.26, 2.42, 0.14), "concrete", None, False)
    s.box("ShopDoorJambS", (9.87, 1.21, -19.43), (0.26, 2.42, 0.14), "concrete", None, False)
    s.box("ShopDoorHead", (9.87, 2.44, -20.0), (0.26, 0.14, 1.28), "concrete", None, False)
    s.box("ShopDoorThreshold", (9.79, 0.045, -20.0), (0.5, 0.09, 1.2), "concrete", None, False)
    s.box("ShutterRailN", (9.9, 1.65, -26.9), (0.12, 3.3, 0.12), "metal", None, False)
    s.box("ShutterRailS", (9.9, 1.65, -21.1), (0.12, 3.3, 0.12), "metal", None, False)
    s.box("ShopSignArmN", (9.72, 3.18, -20.9), (0.5, 0.05, 0.05), "metal", None, False)
    s.box("ShopSignArmS", (9.72, 3.18, -20.6), (0.5, 0.05, 0.05), "metal", None, False)
    s.box("ShopHangingSign", (9.45, 2.86, -20.75), (0.55, 0.75, 0.06), "paper", None, False)
    s.box("ShopCrateA", (10.15, 0.425, -22.7), (0.55, 0.55, 0.55), "wood")
    s.box("ShopCrateB", (10.2, 0.4, -23.35), (0.5, 0.5, 0.5), "wood")
    s.box("ShopCrateTop", (10.15, 0.925, -22.7), (0.45, 0.45, 0.45), "wood", None, False)
    s.box("ShopDoorLamp", (9.93, 2.62, -20.0), (0.3, 0.1, 0.18), "metal", None, False)
    s.box("ShopDoorLampGlow", (9.9, 2.55, -20.0), (0.22, 0.05, 0.12), "lamp", None, False)
    s.box("ShopAwningValance", (9.5, 2.74, -24.0), (0.87, 0.24, 6.0), "trim", None, False)
    s.box("WallCopingNorth", (-11.15, 2.65, -14.05), (0.46, 0.1, 43.9), "concrete", None, False)
    s.box("WallCopingSouth", (-11.15, 2.65, 18.275), (0.46, 0.1, 2.65), "concrete", None, False)
    s.box("WallLampArm", (-10.82, 2.55, -28.5), (0.18, 0.05, 0.05), "metal", None, False)
    s.box("WallLamp", (-10.72, 2.5, -28.5), (0.34, 0.12, 0.2), "metal", None, False)
    s.box("WallLampGlow", (-10.72, 2.44, -28.5), (0.26, 0.05, 0.14), "lamp", None, False)
    # The gutter is an open ditch along the west kerb, 0.625 m wide (the kerb's face to
    # x -9.1), its water 0.38 m down. Its lining, the bank and the slabs over it are the stage
    # pass's (build_stage_art.py); the Road collider is left whole, so the walk is unchanged.
    # `Gutter` is the water from the street's north end to the slabs at the crossing.
    s.box("Gutter", (-9.4125, -0.385, -14.25), (0.625, 0.01, 43.5), "glass", None, False)
    # The cover it runs towards sits on the road, higher than the water that runs to it.
    s.box("DrainCover", (-9.4125, 0.03, -30), (0.64, 0.08, 0.8), "metal", None, False)
    # the standing water the gutter inspection is about: backed up against the cover
    s.box("GutterPool", (-9.4125, -0.375, -25.5), (0.625, 0.01, 8.2), "glass", None, False)
    # The stair up to the residential area, at the north end, and where it goes.
    #
    # It used to climb nine slabs to a landing against a 3.2 m garden wall: a flight of
    # steps up to the top of a wall, with the way on left to the player's imagination. Now
    # the steps are solid, the landing runs up to the front of the flats, and the front has
    # a doorway with a short passage behind it whose far end is lit - the courtyard.
    # Twelve risers of 12.3 cm to a landing one riser higher: gentle enough for the
    # navigation bake to climb (see `_ramp`), and still clearly a flight from the street.
    flight = {"steps": 12, "rise": 1.6 / 13, "run": 0.34, "start": -34.6 + 12 * 0.34}
    street_steps = _stair(s, "Step", flight["steps"], flight["rise"], flight["run"], (8.5, 12.5),
                          None, "z", -1, flight["start"], 0.0)
    _ramp(s, "StairRamp", flight["steps"], flight["rise"], flight["run"], (8.5, 12.5), None, "z",
          -1, flight["start"], 0.0)
    # Keep the solid plinth visible, but do not make its full-height front face a wall
    # to the player. A 5 cm top collider lets the ramp meet the landing without the
    # step-up helper popping the capsule up the remaining ~12 cm at the last frame.
    s.box("StairLanding", (10.5, 0.8, -35.8), (4.0, 1.6, 2.4), "concrete", body=False)
    # The player collider starts 30 cm behind the visible lip: the capsule reaches the
    # landing height before its radius finds this edge; the bake tread still reaches the lip.
    # The physical top covers the tread's footprint (z to -34.6): the ramp's top edge is there,
    # and a 0.3 m gap between it and the top made the mesh walkable where the body had no floor.
    _landing_surface(s, "StairLandingSurface", (8.5, 12.5), (-37.0, -34.6), 1.6)
    _tread(s, "StairLandingTread", (8.5, 12.5), (-37.0, -34.6), 1.6)
    for step in range(0, flight["steps"], 3):
        s.box(f"StairPost_{step}",
              (12.42, round(flight["rise"] * (step + 1) + 0.45, 3),
               round(flight["start"] - flight["run"] * (step + 0.5), 3)),
              (0.06, 0.9, 0.06), "metal", None, False)
    s.box("StairRail", (12.42, 2.5, -35.8), (0.06, 0.06, 2.4), "metal", None, False)
    s.box("StairRailPost", (12.42, 2.05, -34.7), (0.06, 0.9, 0.06), "metal", None, False)
    # the front of the flats, with the doorway at the head of the stair
    s.box("FlatsFrontWest", (6.3, 3.75, -37.2), (4.6, 7.5, 0.4), "brick", ["camera_occluder"])
    s.box("FlatsFrontEast", (14.7, 3.75, -37.2), (4.6, 7.5, 0.4), "brick", ["camera_occluder"])
    s.box("FlatsFrontHeader", (10.5, 5.95, -37.2), (3.8, 3.1, 0.4), "brick", ["camera_occluder"])
    s.box("FlatsFrontPlinth", (10.5, 0.8, -37.2), (3.8, 1.6, 0.4), "concrete", ["camera_occluder"])
    s.box("DoorwayLintel", (10.5, 4.5, -36.96), (4.2, 0.2, 0.1), "concrete", None, False)
    s.box("DoorwayJambWest", (8.5, 3.0, -36.96), (0.2, 2.8, 0.1), "concrete", None, False)
    s.box("DoorwayJambEast", (12.5, 3.0, -36.96), (0.2, 2.8, 0.1), "concrete", None, False)
    # the passage through the block: roofed scenery, lit at the far end. Its floor is
    # deliberately NOT a nav tread (round 33): baking it walkable let a click on the lit
    # doorway send the character in past the exit anchor, where the un-occluded ceiling
    # filled the camera - a black screen with no way out, the round-33 stuck report. The
    # exit is the doorway itself; the passage behind it stays scenery, its walls, ceiling
    # and back are camera occluders like the flats' front, and a click into it snaps back
    # to the landing's nav mesh.
    s.box("PassageFloor", (10.5, 0.8, -39.3), (3.8, 1.6, 4.2), "concrete")
    s.box("PassageWallWest", (8.5, 3.0, -39.3), (0.2, 2.8, 4.2), "brick", ["camera_occluder"])
    s.box("PassageWallEast", (12.5, 3.0, -39.3), (0.2, 2.8, 4.2), "brick", ["camera_occluder"])
    s.box("PassageCeiling", (10.5, 4.5, -39.3), (4.2, 0.2, 4.2), "concrete", ["camera_occluder"], True)
    s.box("PassageBack", (10.5, 3.0, -41.5), (4.2, 2.8, 0.2), "metal", ["camera_occluder"])
    s.box("PassageLight", (10.5, 2.7, -41.38), (1.4, 2.2, 0.04), "dusk", None, False)
    # Round 34: the flats' mass behind their front (居民楼) - the front wall stood alone
    # in the haze north of the stair; now the wings return north at both ends and the
    # back closes the block, so the street's north end reads as a building. The school
    # grounds' back wall carries on north from the street run to the flats' west face,
    # and the ground under it all catches a fall (the road ends at the stair).
    s.box("FlatsSideWest", (2.75, 3.8, -39.95), (2.5, 7.6, 5.1), "brick", ["camera_occluder"])
    s.box("FlatsSideEast", (18.25, 3.8, -39.95), (2.5, 7.6, 5.1), "brick", ["camera_occluder"])
    s.box("FlatsBack", (10.5, 3.8, -42.7), (18.0, 7.6, 0.4), "brick", ["camera_occluder"])
    s.box("SchoolWallNorth", (-4.75, 1.3, -39.45), (12.5, 2.6, 6.9), "wall", ["camera_occluder"])
    s.box("NorthGround", (4.25, 0.1, -39.45), (30.5, 0.2, 6.9), "concrete")
    # the sliver of ground between the front's foot and the pavements' north end, flush
    # with the pavement top so the fall catch reads as one surface
    s.box("FlatsFrontBand", (15.25, 0.075, -36.5), (8.5, 0.15, 1.0), "concrete")
    # Round 34: the street furniture the owner asked for north of the school gate - a
    # rusting shipping container on the east pavement (its two leaves shut, lock rods
    # and all), a stack of three truck tyres beside it, and pull-up bars on the west
    # pavement against the school wall.
    s.box("Container", (15.5, 1.45, -33.2), (2.4, 2.6, 5.6), "metal", ["camera_occluder"])
    s.box("ContainerDoorL", (14.27, 1.45, -32.9), (0.06, 2.1, 1.0), "metal", ["camera_occluder"])
    s.box("ContainerDoorR", (14.27, 1.45, -31.9), (0.06, 2.1, 1.0), "metal", ["camera_occluder"])
    s.box("TyreStack0", (13.5, 0.46, -32.0), (1.1, 0.62, 1.1), "metal")
    s.box("TyreStack1", (13.5, 1.08, -32.0), (1.1, 0.62, 1.1), "metal")
    s.box("TyreStack2", (13.5, 1.7, -32.0), (1.1, 0.62, 1.1), "metal")
    s.box("PullUpPostNorth", (-10.3, 0.9, -26.0), (0.12, 1.5, 0.12), "metal")
    s.box("PullUpPostSouth", (-10.3, 0.9, -27.6), (0.12, 1.5, 0.12), "metal")
    s.box("PullUpBar", (-10.3, 1.6, -26.8), (0.12, 0.12, 1.8), "metal")

    s.interactables = [
        {"name": "SchoolWallLook", "pos": (-9.5, 1.2, 7.4), "id": "street_school_wall",
         "route": "street_wall", "prompt": "Look at the school wall", "radius": 1.4,
         "outline": ("WallCamera", "WallCameraBracket")},
        {"name": "NoticeLook", "pos": (9.4, 1.2, 2.0), "id": "street_notice_pole",
         "route": "street_notice", "prompt": "Read the notice", "radius": 1.2,
         "support": ("../../NoticePole",), "outline": ("NoticePole", "NoticeSheet")},
        {"name": "GutterLook", "pos": (-9.2, 0.4, -22.0), "id": "street_gutter",
         "inspection": "street_gutter", "radius": 1.3, "outline": ("GutterPool",)},
        {"name": "ShutterLook", "pos": (9.8, 1.0, -24.0), "id": "street_shutter",
         "inspection": "street_shutter", "radius": 1.4, "outline": ("ShopShutter",)},
        {"name": "BinsLook", "pos": (11.3, 0.7, -2.0), "id": "street_bins",
         "inspection": "street_bin", "radius": 1.1, "outline": ("BinsA", "BinsB")},
        {"name": "LampLook", "pos": (10.6, 1.2, -18.0), "id": "street_lamp",
         "inspection": "street_lamp", "radius": 1.2, "support": ("../../LampPost",),
         "outline": ("LampPost", "LampHead", "LampGlow")},
        {"name": "ReturnPlateLook", "pos": (-10.39, 1.43, -10.8), "id": "street_return_plate",
         "inspection": "street_return_plate", "radius": 1.45,
         "outline": ("SchoolWall/StageReturnPlate/Case",)},
        {"name": "ReceiptSlotLook", "pos": (-10.37, 1.02, -24.7), "id": "street_receipt_slot",
         "inspection": "street_receipt_slot", "radius": 1.3,
         "outline": ("SchoolWallDado/StageReceiptSlot/Housing",)},
        # Round 34: the north end's new furniture - texts are placeholders until the
        # owner writes them (data/inspections/*/street.json).
        {"name": "ContainerLook", "pos": (14.6, 1.1, -32.4), "id": "street_container",
         "inspection": "street_container", "radius": 1.3,
         "support": ("../../Container",),
         "outline": ("ContainerDoorL/MeshInstance3D", "ContainerDoorR/MeshInstance3D")},
        {"name": "TyresLook", "pos": (13.5, 0.7, -32.0), "id": "street_tyres",
         "inspection": "street_tyres", "radius": 1.2,
         "support": ("../../TyreStack0", "../../TyreStack1", "../../TyreStack2"),
         "outline": ("TyreStack2/MeshInstance3D",)},
        {"name": "PullUpBarsLook", "pos": (-10.3, 1.0, -26.8), "id": "street_pullup_bars",
         "inspection": "street_pullup_bars", "radius": 1.2,
         "outline": ("PullUpBar/MeshInstance3D",)},
    ]
    s.exits = [
        # Back in through the side door, to the front yard. Same id as when this was the
        # teaching block's own door: saves and the journal know the street's way back by it.
        {"name": "BackToSchool", "pos": (-10.4, 0.9, sum(STREET_DOOR_Z) / 2), "id": "street_back_to_school",
         "prompt_key": "prompt.back_to_school", "radius": 1.25,
         "support": ("../../SideDoor", "../../GatePierSouth", "../../SideDoorPier"),
         "outline": ("SideDoor/StageDoor/Frame", "SideDoor/StageDoor/Bars"),
         "scene": "res://scenes/locations/front_yard/front_yard.tscn", "spawn": "FromStreet",
         "id_dest": "front_yard"},
        # The anchor stands in the doorway at the head of the stair, so a click on the stair
        # walks the player up it and through the door instead of stopping at the bottom.
        {"name": "ToResidential", "pos": (10.5, 2.5, -36.6), "id": "street_to_residential",
         "prompt_key": "prompt.stairs_up", "radius": 1.5,
         "support": tuple(f"../../{name}" for name in street_steps) + (
             "../../StairRamp", "../../StairLanding", "../../StairLandingSurface",
         ),
         "outline": tuple(street_steps) + ("StairLanding", "DoorwayLintel", "DoorwayJambWest",
                                           "DoorwayJambEast"),
         "scene": "res://scenes/locations/residential/residential.tscn", "spawn": "FromStreet",
         "id_dest": "residential"},
    ]
    # `FromCorridor` is outside the side door now; it keeps the name the route used to give it,
    # because saves taken in the street name it. Out of the side door the player faces east
    # along the pavement, away from the door they came through (`entry_facing`).
    # Back from the flats the player stands on the landing, on the very stair that is the way
    # up again, so the arrival walks them down the flight and 0.9 m past its foot (round 24).
    s.spawns = [("FromCorridor", (-7.4, 0, 15.2),
                 {"rotation": (0, -90, 0), "entry_facing": True}),
                ("FromResidential", (10.5, 1.6, -35.4),
                 {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 5.8})]
    # The painted distance keeps going, but neither the asphalt nor the pavements
    # do. A low works barrier makes the playable southern edge physical and legible.
    s.box("SouthWorksBarrier", (0, 0.53, 19.79), (34, 1.06, 0.28), "concrete", ["camera_occluder"])
    s.box("SouthWorksCap", (0, 1.085, 19.79), (34, 0.12, 0.31), "metal", body=False)
    for i in range(8):
        s.box(f"SouthWorksJoint{i}", (-14.7+4.2*i, 0.53, 19.647), (.055, .90, .028), "metal", body=False)
    return s


def _school_wall(s, x, span, face):
    """The school wall along z at `x`, with the gate in it (docs/GLOSSARY.md, 校门).

    North to south: the wall, the gate's north pier, the retractable gate (伸缩门, shut: one
    collider the height of its lattice), the south pier, the side door (小门, shut until it
    is used as an exit: its leaf is the collider), the door's pier, and the wall again. The
    stage pass hides the gate's and the door's graybox and draws them (build_stage_art.py).
    `face` is +1 when the side the player walks is east of the wall, -1 when west.
    Everything is a camera occluder, so the stage pieces hung on it fade with it."""
    occ = ["camera_occluder"]
    g0, g1 = STREET_GATE_Z
    d0, d1 = STREET_DOOR_Z
    h, p = SCHOOL_WALL_H, GATE_PIER
    north = (span[0], g0 - p)
    south = (d1 + p, span[1])
    s.box("SchoolWall", (x, h / 2, sum(north) / 2), (0.3, h, north[1] - north[0]), "wall", occ)
    s.box("GatePierNorth", (x, (h + 0.3) / 2, g0 - p / 2), (p, h + 0.3, p), "wall", occ)
    s.box("RetractableGate", (x, GATE_HEIGHT / 2, (g0 + g1) / 2), (0.3, GATE_HEIGHT, g1 - g0), "metal", occ)
    s.box("GatePierSouth", (x, (h + 0.3) / 2, (g1 + d0) / 2), (p, h + 0.3, d0 - g1), "wall", occ)
    s.box("SideDoor", (x, DOOR_HEIGHT / 2, (d0 + d1) / 2), (0.1, DOOR_HEIGHT, d1 - d0), "metal", occ)
    s.box("SideDoorPier", (x, (h + 0.3) / 2, d1 + p / 2), (p, h + 0.3, p), "wall", occ)
    s.box("SchoolWallSouth", (x, h / 2, sum(south) / 2), (0.3, h, south[1] - south[0]), "wall", occ)
    # The lintel over the side door, which keeps it a door and not a gap. Its collider is on
    # the fade-only layer: nothing walks into it or clicks on it, but the camera occluder fader
    # finds it, so it fades with the wall when the camera looks through the gate at the player.
    # It is as wide as its coping (build_stage_art.py), so a sight line that crosses the
    # coping crosses the collider too.
    s.box("SideDoorLintel", (x, h + 0.05, (d0 + d1) / 2), (0.5, 0.5, d1 - d0 + 0.04), "wall", occ, True,
          FADE_ONLY_LAYER)
    # The stage pass caps each pier with a coping a lip wider than the pier's own box
    # (build_stage_art.py). A sight line through such a cap meets no collider of the pier
    # body, so the fader left the cap opaque while it covered the player. Each body gets a
    # second, mesh-less collider as wide as its coping, so the cap fades with the body the
    # same way a sight line through the lintel crosses the lintel's collider above.
    for pier, depth in (("GatePierNorth", p), ("GatePierSouth", d0 - g1), ("SideDoorPier", p)):
        s.shape("CopingShape", pier, (0, h / 2 + 0.21, 0), (p + 0.12, 0.12, depth + 0.12))


def _teaching_front(s):
    """The teaching block's front with the glass entrance, as the front yard sees it.

    This is the street's old west side, moved here unchanged: the long front north of the
    entrance, the return round the recess with the glass doors, and now the front south of it
    too. Its numbers are the ones the corridor's door was aligned to."""
    occ = ["camera_occluder"]
    z_school = sum(STREET_SCHOOL_Z) / 2
    length = STREET_SCHOOL_Z[1] - STREET_SCHOOL_Z[0]
    s.box("SchoolBlock", (-16, 6.5, z_school), (10, 13, length), "wall", occ)
    s.box("SchoolPlinth", (-16, 0.6, z_school), (10.2, 1.2, length), "concrete")
    z_south = sum(SCHOOL_SOUTH_Z) / 2
    south = SCHOOL_SOUTH_Z[1] - SCHOOL_SOUTH_Z[0]
    s.box("SchoolBlockSouth", (-16, 6.5, z_south), (10, 13, south), "wall", occ)
    s.box("SchoolPlinthSouth", (-16, 0.6, z_south), (10.2, 1.2, south), "concrete")
    # Keep a shallow recess behind the shared glass entrance instead of putting a doorway
    # over the side of the solid school block. Round 25: the doors stand on the porch
    # landing (_front_porch), so the recess floor, its end wall and the mat rise with it.
    top = FRONT_PORCH_TOP
    s.box("SchoolEntryReturn", (-15.9, 5.4, 16.35), (7.8, 10.8, 7.3), "wall", occ)
    s.box("SchoolEntryEnd", (-11.45, top + 1.34, 19.22), (1.66, 2.68, 0.20), "wall", occ)
    s.box("SchoolEntryMat", (-10.79, top, 15.8), (1.46, 0.025, 3.04), "metal", None, False)
    s.props.append(("SchoolGlassEntrance", "res://scenes/environment/props/teaching_block_entrance.tscn",
                    (-10.62, top, 15.8), 90))


def _front_porch(s):
    """Round 25: the landing and steps outside the glass doors (双开玻璃大门).

    You come out of the doors (a click inside, corridor EntranceToStreet) onto a landing
    two metres deep in front of them, 60 cm up, and the arrival walks you down three steps
    onto the dirt (`entry_walk` on FromCorridor). Solid steps on the navigation layer, a
    thin ramp through their nosings for the body (`_ramp`), a thin top on the landing.
    """
    top, run = FRONT_PORCH_TOP, FRONT_PORCH_RUN
    rise = top / (FRONT_PORCH_STEPS + 1)
    x_land, z_land = FRONT_PORCH_LANDING_X, FRONT_PORCH_LANDING_Z
    foot = x_land[1] + FRONT_PORCH_STEPS * run
    s.box("PorchLanding", (sum(x_land) / 2, top / 2, sum(z_land) / 2),
          (x_land[1] - x_land[0], top, z_land[1] - z_land[0]), "concrete", body=False)
    _landing_surface(s, "PorchLandingSurface", (x_land[0], x_land[1] - 0.3), z_land, top)
    _tread(s, "PorchLandingTread", x_land, z_land, top)
    # The recess floor behind the doors, level with the landing.
    s.box("PavementSchoolEntry", (-11.5, top / 2, 16.35), (1.0, top, 7.3), "concrete")
    steps = _stair(s, "PorchStep", FRONT_PORCH_STEPS, rise, run, None, FRONT_PORCH_STEP_Z, "x", -1, foot, 0.0)
    _ramp(s, "PorchRamp", FRONT_PORCH_STEPS, rise, run, None, FRONT_PORCH_STEP_Z, "x", -1, foot, 0.0)
    # Low steel rails along the landing's open sides, carried on past the steps' foot so
    # the flanks of the flight are railed too; the steps' front is the way down. Round 26:
    # two short rails close the ~0.5 m gaps between the rail ends and the steps' edges -
    # east of the landing the 0.6 m drop ran unrailed north and south of the flight.
    rail_x0, rail_x1 = x_land[0] + 0.45, foot + 0.05
    for name, z in (("PorchRailNorth", z_land[0] + 0.04), ("PorchRailSouth", z_land[1] - 0.04)):
        s.box(name, ((rail_x0 + rail_x1) / 2, top + 0.45, z), (rail_x1 - rail_x0, 0.9, 0.06),
              "metal", ["camera_occluder"])
    for name, z0, z1 in (("PorchRailNorthGap", z_land[0] + 0.04, FRONT_PORCH_STEP_Z[0]),
                         ("PorchRailSouthGap", FRONT_PORCH_STEP_Z[1], z_land[1] - 0.04)):
        s.box(name, (x_land[1] - 0.03, top + 0.45, (z0 + z1) / 2), (0.06, 0.9, z1 - z0),
              "metal", ["camera_occluder"])
    return steps


def build_front_yard():
    """The front yard (前操场): out of the teaching block's glass doors onto bare dirt.

    The owner's picture: no road outside the school, a dirt playground either side, dead
    trees, and the school gate - a parking-lot retractable gate, shut, and beside it a door
    one person wide with a card reader just inside it. The street starts past that door.
    The ground, the trees, the gate and the reader are drawn by the stage pass
    (build_stage_art.py, FRONT_YARD); here are the walk, the walls and the routes."""
    s = Scene("FrontYard", "front_yard")
    s.env = {
        'sky': 'Color(0.243, 0.196, 0.176, 1)',
        'ambient': 'Color(0.52, 0.43, 0.36, 1)',
        'energy': '1.05',
        'fog': 'Color(0.34, 0.27, 0.22, 1)',
        'fog_density': '0.004',
        'saturation': '0.85',
    }
    s.sun = {'rotation': (-14, 38, 0), 'color': 'Color(1, 0.72, 0.5, 1)', 'energy': 2.1}
    s.ambience = {'volume': -18.0, 'target': -26.0}
    z0, z1 = FRONT_YARD_Z
    x0, x1 = -11.0, YARD_WALL_X + 0.15
    occ = ["camera_occluder"]
    # the dirt, and a concrete apron along the block's foot and into the entrance's recess
    s.box("YardGround", ((x0 + x1) / 2, -0.1, (z0 + z1) / 2), (x1 - x0, 0.2, z1 - z0), "soil")
    s.box("SchoolApron", (-10.3, 0.075, (z0 + z1) / 2), (1.4, 0.15, z1 - z0), "concrete")
    _front_porch(s)
    _teaching_front(s)
    # North and south, a low railing (栏杆): the sports ground goes on past it, dirt and dead
    # trees into the haze, so the block has playground on both sides. East, the school wall
    # with the gate in it. Round 27: the north rail starts past the block's north door
    # (北门) - the door's fenced threshold pocket stands against the block's north face,
    # and the rail leaves the pocket's mouth open onto the dirt.
    s.box("NorthRailWest", ((-8.8 + FRONT_LANE_MOUTH[0]) / 2, 0.6, z0 + 0.15),
          (FRONT_LANE_MOUTH[0] + 8.8, 1.2, 0.1), "metal", occ)
    s.box("NorthRailEast", ((FRONT_LANE_MOUTH[1] + x1) / 2, 0.6, z0 + 0.15),
          (x1 - FRONT_LANE_MOUTH[1], 1.2, 0.1), "metal", occ)
    s.box("SouthRail", ((x0 + x1) / 2, 0.6, z1 - 0.15), (x1 - x0, 1.2, 0.1), "metal", occ)
    _school_wall(s, YARD_WALL_X, (z0 + 0.3, z1 - 0.3), -1)
    # Round 26: the school wall's north run (校墙) so the teaching block stands inside the
    # wall: the east wall carried on past the yard's north rail to the grounds' north-east
    # corner, and the north wall west from there, behind the grove strip's dead trees. The
    # strip itself (between this wall and the NorthRail) is the north_grove location's walk;
    # from the yard it reads as the tree line the wall closes. The wall stops at the block's
    # north-west corner - west of the court it never closes, the one gap the owner allowed.
    s.box("SchoolWallNorthExt", (YARD_WALL_X, SCHOOL_WALL_H / 2, -14.425), (0.3, SCHOOL_WALL_H, 12.85), "wall", occ)
    # Round 28: the wall's north run carries the gym's door (体育馆的门) - the strip's east
    # leg ends against it, and the leaf fills its gap full height. The yard's ground ends
    # at the NorthRail, so the door is dressing here (the exit lives on the strip's side,
    # in the grove); the stage pass frames it on both faces (build_stage_art.py).
    # Round 34: the north run splits around the lane door (小树林窄通道的门) - a shut
    # metal door in the wall at x -0.6, the far end of the fenced lane below; the grove
    # scene carries the twin door on its side of the wall. The stub keeps the run's line
    # east of the door, on to the east run and the gym's door.
    s.box("SchoolWallNorthWest", (-6.3, SCHOOL_WALL_H / 2, -20.7), (9.4, SCHOOL_WALL_H, 0.3), "wall", occ)
    s.box("SchoolWallNorthStub", (0.7, SCHOOL_WALL_H / 2, -20.7), (0.6, SCHOOL_WALL_H, 0.3), "wall", occ)
    s.box("SchoolWallNorthEast", (8.95, SCHOOL_WALL_H / 2, -20.7), (12.7, SCHOOL_WALL_H, 0.3), "wall", occ)
    s.box("SchoolWallNorthDoor", (1.8, GROVE_WALL_H / 2, -20.7), (1.6, GROVE_WALL_H, 0.12), "metal", occ)
    s.box("SchoolWallNorthLaneDoor", (-0.6, 1.05, -20.7), (2.0, 2.1, 0.12), "metal", occ)
    s.box("SchoolWallNorthLaneDoorHeader", (-0.6, 2.35, -20.7), (2.0, 0.5, 0.12), "wall", occ)
    # Round 34: the lane (小树林的窄通道) - the narrow way the owner asked for between
    # the teaching block's north face and the strip: north over the rail gap under the
    # beam gate, one person wide between the rails, to the wall's lane door. The floors
    # are the walk (the yard's ground ends at the NorthRail); the strip tree at
    # (-0.65, -19.5) stands in the last stretch, so the walk threads it on the east.
    s.box("GroveLaneFloor", (-0.55, 0.1, -12.4), (2.3, 0.2, 8.2), "concrete")
    s.box("GroveLaneFloorNorth", (-0.25, 0.1, -18.59), (2.5, 0.2, 4.18), "concrete")
    s.box("GroveLaneRailWest", (-1.55, 0.6, -12.425), (0.12, 1.2, 8.25), "metal", occ)
    s.box("GroveLaneRailEast", (0.45, 0.6, -12.425), (0.12, 1.2, 8.25), "metal", occ)
    for lane_x, lane_z in ((-1.55, -8.5), (0.45, -8.5)):
        s.box(f"GroveLaneRailPost{'W' if lane_x < 0 else 'E'}8",
              (lane_x, 0.65, lane_z), (0.16, 1.3, 0.16), "metal", occ)
    # the beam gate stands on two full-height posts just outside the rail lines, so the
    # gate reads as a real portal over the walk. The bake quantizes headroom to 0.25 m
    # voxel rows measured from the scene's lowest source vertex - here the yard ground's
    # -0.2 bottom - so the lane floor's 0.2 top and a beam foot 2.25 m up were only seven
    # rows apart, one short of the agent's 2.0 m height, and the bake sealed the lane
    # behind the gate (round 34's four unreachable spawns). The foot now sits 2.70 m up:
    # nine rows over the floor top, one row of spare change whatever the scene's phase.
    for lane_x, name in ((-1.65, "GroveLaneArchPostWest"), (0.55, "GroveLaneArchPostEast")):
        s.box(name, (lane_x, 1.35, -16.55), (0.18, 2.7, 0.18), "metal", occ)
    s.box("GroveLaneBeam", (-0.55, 2.95, -16.55), (2.5, 0.5, 0.45), "wall", occ)
    # the dead trees: a trunk to walk round, and a fader box round the crown (layer 8 only)
    bw, bh = FRONT_YARD_TREE_BOX
    for i, (x, z, _variant, _yaw) in enumerate(FRONT_YARD_TREES):
        s.box(f"DeadTree{i}", (x, bh / 2 - 0.1, z), (bw, bh, bw), "soil", occ, True, FADE_ONLY_LAYER)
        s.box(f"DeadTree{i}Trunk", (x, 1.0, z), (0.42, 2.0, 0.42), "soil")
    d_mid = sum(STREET_DOOR_Z) / 2
    g_mid = sum(STREET_GATE_Z) / 2
    tx = FRONT_YARD_TREES[0][0]

    # Round 26: the grove's mouth beside the gate's north pier - one tree of the strip, and
    # the exit that walks it. The crown box is on the grove's fade layer: it may not carve
    # a hole into the bake here, where the only route along the east wall passes it.
    s.box("GroveHintTree", (12.6, 3.55, 4.3), (5.4, 7.3, 5.4), "soil", occ, True, GROVE_FADE_LAYER)
    s.box("GroveHintTreeTrunk", (12.6, 1.0, 4.3), (0.42, 2.0, 0.42), "soil")

    # Round 27, phase 3 (docs/MAP_PLAN.md §5): the equipment room (器材室) in the yard's
    # north-east corner beside the grove's mouth, with the yard's stored gear beside it -
    # two backboards stacked flat, two poles, and the ball cart. The gym (体育馆) rises
    # beyond the school wall's north-east corner, where the block's future north door will
    # face. Both are shells: the gym's interior is a later room, and the room's text is the
    # owner's to write (data/inspections/*/front_yard.json). The stage pass dresses the
    # gym's windows and shut doors and lines up the distant rows south
    # (build_stage_art.py, FRONT_YARD).
    s.box("EquipmentRoom", (10.5, 1.9, -5.9), (4.2, 3.8, 3.4), "wall", occ)
    s.box("EquipmentRoomPlinth", (10.5, 0.6, -5.9), (4.4, 1.2, 3.6), "concrete", occ)
    s.box("EquipmentRoomDoor", (10.5, 2.35, -4.16), (1.3, 2.3, 0.08), "metal", ["camera_occluder"])
    s.box("EquipmentRoomLintel", (10.5, 3.65, -4.14), (1.6, 0.3, 0.14), "concrete")
    # Round 29: the sketch's changing room (更衣室) directly south of it, the same shell:
    # teal room on an ivory plinth, a shut iron door on the south face under a lintel, the
    # stage pass framing the door (build_stage_art.py). Nothing walkable - the room's own
    # text is the owner's to write (data/inspections/*/front_yard.json).
    s.box("ChangingRoom", (10.5, 1.9, -2.5), (4.2, 3.8, 3.4), "wall", occ)
    s.box("ChangingRoomPlinth", (10.5, 0.6, -2.5), (4.4, 1.2, 3.6), "concrete", occ)
    s.box("ChangingRoomDoor", (10.5, 2.35, -0.76), (1.3, 2.3, 0.08), "metal", ["camera_occluder"])
    s.box("ChangingRoomLintel", (10.5, 3.65, -0.74), (1.6, 0.3, 0.14), "concrete")
    s.box("HoopBoard0", (8.15, 0.08, -5.3), (1.8, 0.16, 1.1), "concrete")
    s.box("HoopBoard1", (8.15, 0.24, -5.3), (1.8, 0.16, 1.1), "concrete")
    s.box("HoopPole0", (9.6, 0.06, -5.55), (3.2, 0.12, 0.12), "metal")
    s.box("HoopPole1", (9.6, 0.18, -5.55), (3.2, 0.12, 0.12), "metal")
    s.box("BallCart", (11.5, 0.28, -3.7), (0.9, 0.55, 0.6), "metal")
    s.box("Gym", (6.5, 4.3, -28.0), (14.0, 8.6, 9.0), "wall", occ)
    s.box("GymPlinth", (6.5, 0.6, -28.0), (14.4, 1.2, 9.4), "concrete", occ)

    # The block's north door (北门, phase 3 part 2): a two-leaf glass door in the block
    # face's north run, its whole assembly west of the face's north-east corner (the
    # graybox block ends at x -11), opening north onto the dirt toward the gym. The
    # wrapper (scenes/environment/props/teaching_block_north_door.tscn, the same assembly
    # the corridor turns east in its glazing) carries the leaves and their collision; here
    # is the threshold it opens onto: a concrete pocket over the void north of the yard's
    # ground, fenced on three sides. Its floor laps 0.4 m into the yard east of the block,
    # which is the pocket's mouth onto the dirt; the east rail runs back to the yard's
    # north rail and closes the pocket's east side.
    s.box("BlockNorthApron", (-12.0, 0.03, -9.3), (6.4, 0.06, 2.8), "concrete")
    for name, pos, size in (
        ("BlockNorthRailNorth", (-12.0, 0.51, -10.66), (6.4, 0.9, 0.06)),
        ("BlockNorthRailWest", (-15.14, 0.51, -9.51), (0.06, 0.9, 2.3)),
        ("BlockNorthRailEast", (-8.86, 0.51, -9.405), (0.06, 0.9, 2.51)),
    ):
        s.box(name, pos, size, "metal", occ)
    s.props.append(("BlockNorthDoor", "res://scenes/environment/props/teaching_block_north_door.tscn",
                    (-13.05, 0.06, -8.3), 0))

    s.interactables = [
        # placeholders until the owner writes them (data/inspections/*/front_yard.json)
        {"name": "CardReaderLook", "pos": (14.62, 1.3, STREET_DOOR_Z[1] + GATE_PIER / 2), "id": "front_yard_card_reader",
         "inspection": "front_yard_card_reader", "radius": 0.95,
         "support": ("../../SideDoorPier",), "outline": ("SideDoorPier/StageCardReader/Body",)},
        {"name": "GateLook", "pos": (14.55, 1.0, g_mid - 1.2), "id": "front_yard_gate",
         "inspection": "front_yard_gate", "radius": 1.4,
         "support": ("../../RetractableGate",), "outline": ("RetractableGate/StageGate/Head",)},
        {"name": "DeadTreeLook", "pos": (tx + 0.45, 1.2, FRONT_YARD_TREES[0][1] + 0.45), "id": "front_yard_dead_tree",
         "inspection": "front_yard_dead_tree", "radius": 1.3,
         "support": ("../../DeadTree0Trunk",), "outline": ("DeadTree0/StageTree/Trunk",)},
        # Round 29: the changing room's shut door (更衣室), south of the equipment room.
        {"name": "ChangingRoomLook", "pos": (10.5, 1.1, 0.2), "id": "front_yard_changing_room",
         "inspection": "front_yard_changing_room", "radius": 1.3,
         "support": ("../../ChangingRoomDoor",),
         "outline": ("ChangingRoomDoor/MeshInstance3D",)},
        # Round 27: the equipment room's shut door (器材室), with the stored gear beside it.
        {"name": "EquipmentRoomLook", "pos": (10.5, 1.1, -3.3), "id": "front_yard_equipment_room",
         "inspection": "front_yard_equipment_room", "radius": 1.3,
         "outline": ("EquipmentRoomDoor/MeshInstance3D",)},
    ]
    s.exits = [
        {"name": "BackInside", "pos": (-9.6, FRONT_PORCH_TOP + 0.75, 15.8), "id": "front_yard_back_inside",
         "prompt_key": "prompt.back_inside", "radius": 1.25,
         "support": ("../../SchoolGlassEntrance/Left", "../../SchoolGlassEntrance/Right",
                     "../../SchoolGlassEntrance/Header"),
         "outline": tuple(f"SchoolGlassEntrance/{side}/{part}" for side in ("Left", "Right")
                          for part in ("LeafMeet", "LeafHinge", "LeafTop", "LeafKick")),
         "scene": "res://scenes/locations/corridor/corridor.tscn", "spawn": "FromTeachingEntrance",
         "id_dest": "corridor"},
        # Out through the side door; nobody has to swipe (the reader is only to look at).
        # Close to the leaf, so the camera's line to it crosses the door and not the pier
        {"name": "ToStreet", "pos": (14.75, 0.9, d_mid), "id": "front_yard_to_street",
         "prompt_key": "prompt.out_gate", "radius": 1.25,
         "support": ("../../SideDoor", "../../GatePierSouth", "../../SideDoorPier"),
         "outline": ("SideDoor/StageDoor/Frame", "SideDoor/StageDoor/Bars"),
         "scene": "res://scenes/locations/street/street.tscn", "spawn": "FromCorridor",
         "id_dest": "street"},
        # Round 34: into the north grove through the lane's door behind the teaching
        # block - the narrow way the owner asked for. The mouth by the gate's north
        # pier stays as dressing (the equipment room keeps its story beat beside it).
        {"name": "ToNorthGrove", "pos": (-0.1, 0.9, -19.9), "id": "front_yard_to_grove",
         "prompt_key": "prompt.to_grove", "radius": 0.9,
         "outline": ("SchoolWallNorthLaneDoor/MeshInstance3D",),
         "support": ("../../SchoolWallNorthLaneDoor",),
         "scene": "res://scenes/locations/north_grove/north_grove.tscn", "spawn": "FromFrontYard",
         "id_dest": "north_grove"},
        # Round 27, phase 3: back inside through the block's north door (北门), from its
        # fenced threshold pocket.
        {"name": "BlockNorthInside", "pos": (-13.05, 0.96, -9.0), "id": "front_yard_north_inside",
         "prompt_key": "prompt.back_inside", "radius": 1.25,
         "support": ("../../BlockNorthDoor/Left", "../../BlockNorthDoor/Right",
                     "../../BlockNorthDoor/Header"),
         "outline": tuple(f"BlockNorthDoor/{side}/{part}" for side in ("Left", "Right")
                          for part in ("LeafMeet", "LeafHinge", "LeafTop", "LeafKick")),
         "scene": "res://scenes/locations/corridor/corridor.tscn", "spawn": "FromBlockNorth",
         "id_dest": "corridor"},
    ]
    # Round 25: out of the glass doors onto the porch landing, facing east toward the school
    # gate, and the arrival walks down the three steps onto the dirt (3 m, ending 0.45 m past
    # the foot of the ramp), so the doors (the way back in) are well behind.
    s.spawns = [("FromCorridor", (-9.8, FRONT_PORCH_TOP, 15.8),
                 {"rotation": (0, -90, 0), "entry_facing": True, "entry_walk": 3.0}),
                # Round 30: in through the gate's side door, facing west onto the dirt and
                # walking clear of the wall - the arrival stood still, facing north along it.
                ("FromStreet", (12.0, 0, d_mid),
                 {"rotation": (0, 90, 0), "entry_facing": True, "entry_walk": 2.4}),
                # Round 34: back from the grove through the lane door, standing in the
                # lane's pocket just south of it, facing south onto the walk - the arrival
                # is an arm's reach from the exit that leads back, not the old gym-door
                # corner 31 m away (the transition pairing limit is 6 m).
                ("FromGrove", (-0.6, 0.21, -19.5),
                 {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 2.4}),
                # Round 27: out of the block's north door (北门) into its fenced threshold
                # pocket, facing south-east onto the dirt; the arrival walks 2.6 m through
                # the pocket's opening and clear of the rails.
                ("FromBlockNorth", (-11.3, 0.06, -9.2),
                 {"rotation": (0, 225, 0), "entry_facing": True, "entry_walk": 2.6})]
    return s


def build_residential():
    s = Scene("Residential", "residential")
    s.env = {
        'sky': 'Color(0.22, 0.18, 0.17, 1)',
        'ambient': 'Color(0.5, 0.42, 0.35, 1)',
        'energy': '1.0',
        'fog': 'Color(0.32, 0.26, 0.21, 1)',
        'fog_density': '0.005',
        'saturation': '0.82',
    }
    s.sun = {'rotation': (-10, 208, 0), 'color': 'Color(1, 0.7, 0.48, 1)', 'energy': 1.9}
    s.ambience = {'volume': -16.0, 'target': -24.0}

    s.box("Courtyard", (0, -0.1, -2), (34, 0.2, 40), "concrete")
    # Three blocks around the courtyard — but the north one is split, because the alley
    # behind the flats is a passage the player walks through, not a painted strip on a
    # solid wall (issue #33). The gap (x 2.8..9.2) matches the lane's own retaining walls,
    # and the lintel keeps the facade in one piece above the first two metres of it: from
    # the courtyard this reads as a 3.4 m arch, not as a missing wall.
    s.box("BlockNorthWest", (-7.1, 8.5, -22), (19.8, 17, 10), "brick", ["camera_occluder"])
    s.box("BlockNorthEast", (13.1, 8.5, -22), (7.8, 17, 10), "brick", ["camera_occluder"])
    s.box("AlleyLintel", (6.0, 10.2, -18.0), (6.4, 13.6, 2.0), "brick", ["camera_occluder"])
    s.box("BlockWest", (-16, 7.0, -2), (10, 14, 26), "brick", ["camera_occluder"])
    s.box("BlockEast", (16, 7.5, 0), (10, 15, 22), "brick", ["camera_occluder"])
    # The north windows skip the mouth: x = 5 was the wall the alley now passes through.
    for i, x in enumerate((-10.0, -5.0, 0.0, 11.0, 14.0)):
        for j, y in enumerate((3.5, 6.5, 9.5, 12.5)):
            s.box(f"WinN_{i}_{j}", (x, y, -16.9), (1.5, 1.3, 0.12), "glass", None, False)
    for i, z in enumerate((-11.0, -6.0, -1.0, 4.0, 9.0)):
        for j, y in enumerate((3.2, 6.2, 9.2)):
            s.box(f"WinW_{i}_{j}", (-10.9, y, z), (0.12, 1.2, 1.4), "glass", None, False)
    for i, z in enumerate((-8.0, -3.0, 2.0, 7.0)):
        for j, y in enumerate((3.4, 6.4, 9.4)):
            s.box(f"WinE_{i}_{j}", (10.9, y, z), (0.12, 1.2, 1.4), "glass", None, False)
    s.box("LitWindowN", (1.0, 6.5, -16.85), (1.5, 1.3, 0.14), "dusk", None, False)
    # The stair up the west block: fourteen steps, a landing and the door they lead to.
    #
    # It used to stand at x = -13.6, which is inside the west block (x -21..-11): the
    # player was offered "Look up the stairs" in front of a blank wall, and the landing sat
    # 35 cm past the top step, so the spawn on it could not be routed to. It now runs up the
    # block's east face, every step solid, with the landing butted against the top step.
    # Fourteen risers of 12 cm to a landing one riser higher (see `_ramp` for why not
    # fewer, steeper ones).
    flight = {"steps": 14, "rise": 1.8 / 15, "run": 0.32, "start": -12.35 + 14 * 0.32}
    res_steps = _stair(s, "Step", flight["steps"], flight["rise"], flight["run"], (-11.0, -8.8),
                       None, "z", -1, flight["start"], 0.0)
    _ramp(s, "StairRamp", flight["steps"], flight["rise"], flight["run"], (-11.0, -8.8), None,
          "z", -1, flight["start"], 0.0)
    s.box("StairLanding", (-9.9, 0.9, -13.55), (2.2, 1.8, 2.4), "concrete", body=False)
    # Covers the tread's footprint (z to -12.35), up to the top end of the ramp: the 0.3 m gap
    # this used to leave is where a body walking down the residence stair stopped.
    _landing_surface(s, "StairLandingSurface", (-11.0, -8.8), (-14.75, -12.35), 1.8)
    _tread(s, "StairLandingTread", (-11.0, -8.8), (-14.75, -12.35), 1.8)
    for step in range(0, flight["steps"], 3):
        s.box(f"StairPost_{step}",
              (-8.86, round(flight["rise"] * (step + 1) + 0.45, 3),
               round(flight["start"] - flight["run"] * (step + 0.5), 3)),
              (0.06, 0.9, 0.06), "metal", None, False)
    s.box("StairRail", (-8.86, 2.7, -13.55), (0.06, 0.06, 2.4), "metal", None, False)
    s.box("StairDoor", (-10.95, 2.85, -13.55), (0.1, 2.1, 1.1), "metal", None, False)
    s.box("StairDoorLamp", (-10.9, 4.1, -13.55), (0.12, 0.15, 0.4), "lamp", None, False)

    # The way down to the street, at the courtyard's south-west corner.
    #
    # "Back to the street" used to be a point on the open south edge of the courtyard with
    # nothing there - and behind the camera, which looks north-west. It is now a stairwell
    # the camera can see: a gate at the head, thirteen solid steps going down to the west, and a
    # lit doorway at the bottom onto the street. The street's own stair comes up the same
    # 1.6 m, so the two flights agree.
    street_steps = _stair(s, "StreetStep", 13, -1.6 / 13, 0.32, None, (11.0, 14.6), "x", -1,
                          -17.0, -1.8)
    _ramp(s, "StreetStairRamp", 13, -1.6 / 13, 0.32, None, (11.0, 14.6), "x", -1, -17.0, -1.8)
    s.box("StreetStairFoot", (-21.8, -1.7, 12.8), (3.2, 0.2, 3.6), "concrete")
    s.box("StairwellWallSouth", (-20.2, -0.9, 14.8), (6.4, 1.8, 0.4), "concrete", ["camera_occluder"])
    s.box("StairwellBalustrade", (-20.2, 0.5, 14.8), (6.4, 1.0, 0.05), "metal")
    s.box("StairwellWallNorth", (-22.2, 0.6, 10.8), (2.4, 4.8, 0.4), "brick", ["camera_occluder"])
    # under the west block's south end: the flight is cut into the ground, so its north
    # side is a retaining wall up to courtyard level, not an open drop under the block
    s.box("StairwellRetainingNorth", (-19.0, -0.9, 10.8), (4.0, 1.8, 0.4), "concrete", ["camera_occluder"])
    # and the courtyard's own west edge south of the stairwell gets a rail, not a drop
    s.box("CourtyardWestRail", (-16.95, 0.5, 16.5), (0.1, 1.0, 3.0), "metal")
    s.box("StairwellWallWestNorth", (-23.2, -0.4, 11.1), (0.4, 2.8, 1.0), "brick", ["camera_occluder"])
    s.box("StairwellWallWestSouth", (-23.2, -0.4, 14.5), (0.4, 2.8, 1.0), "brick", ["camera_occluder"])
    s.box("StreetDoorHeader", (-23.2, 0.8, 12.8), (0.4, 0.4, 2.4), "brick", None, False)
    s.box("StreetDoorGlow", (-23.5, -0.5, 12.8), (0.2, 2.2, 2.4), "dusk", ["camera_occluder"])
    s.box("StreetGatePostNorth", (-16.9, 1.3, 11.15), (0.3, 2.6, 0.3), "concrete")
    s.box("StreetGatePostSouth", (-16.9, 1.3, 14.45), (0.3, 2.6, 0.3), "concrete")
    s.box("StreetGateLintel", (-16.9, 2.7, 12.8), (0.3, 0.2, 3.6), "concrete", None, False)
    s.box("StreetGateSign", (-16.72, 2.3, 12.8), (0.04, 0.4, 1.1), "paper", None, False)
    # courtyard furniture
    s.box("SlideRamp", (-6.0, 0.9, -8.0), (1.2, 0.2, 4.0), "metal", None, False)
    s.box("SlideLegs", (-6.0, 0.45, -6.2), (0.9, 0.9, 0.2), "metal")
    # The courtyard bench is an authored model now (see s.props below), not three
    # boxes. Its seat plane is the same 0.51 m the grey-box seat top was, so nothing
    # that leaned on the old seat moves.
    # planter with a cut hedge, and the wet patch where something was lying
    s.box("PlanterWall", (6.0, 0.25, -2.0), (5.0, 0.5, 3.0), "concrete")
    s.box("PlanterSoil", (6.0, 0.52, -2.0), (4.6, 0.1, 2.6), "soil", None, False)
    s.box("Hedge", (6.0, 1.0, -2.6), (4.6, 0.9, 1.6), "hedge", None, False)
    s.box("WetPatch", (7.2, 0.51, -0.9), (1.6, 0.02, 1.0), "asphalt", None, False)
    # washing line between two north-block windows
    s.box("LineA", (-2.0, 4.2, -16.4), (0.03, 0.03, 3.0), "metal", None, False)
    for i, x in enumerate((-2.9, -2.2, -1.5, -0.8)):
        s.box(f"Shirt_{i}", (x, 3.6, -16.0), (0.05, 1.0, 0.7), "paper", None, False)
    s.box("Towel", (0.1, 3.5, -16.0), (0.05, 1.2, 0.9), "concrete", None, False)
    # two identical wall fragments with the same stain: the courtyard repeats itself
    s.box("WallFragmentA", (8.6, 1.3, 10.0), (0.4, 2.6, 4.0), "concrete", ["camera_occluder"])
    s.box("WallFragmentB", (8.6, 1.3, -12.0), (0.4, 2.6, 4.0), "concrete", ["camera_occluder"])
    for name, z in (("StainA", 10.2), ("StainB", -11.8)):
        s.box(name, (8.4, 1.5, z), (0.06, 0.5, 0.35), "soil", None, False)
    # the alley the animal walks towards
    # The lane runs from the courtyard's north edge to a back wall, and both retaining
    # walls reach the courtyard edge: a wall that stopped short would leave a 0.4 m slot
    # with no floor under it, and a player walking the edge would fall out of the world.
    s.box("AlleyWallWest", (3.0, 2.0, -29.0), (0.4, 4.0, 14.0), "brick", ["camera_occluder"])
    s.box("AlleyWallEast", (9.0, 2.0, -29.0), (0.4, 4.0, 14.0), "brick", ["camera_occluder"])
    # The lane goes on: the back wall is two piers and a lintel with the lane's continuation
    # behind them, lit at its far end, instead of a blank wall the exit was pinned to.
    s.box("AlleyBackPierWest", (3.8, 2.0, -35.8), (2.0, 4.0, 0.4), "brick", ["camera_occluder"])
    s.box("AlleyBackPierEast", (8.2, 2.0, -35.8), (2.0, 4.0, 0.4), "brick", ["camera_occluder"])
    s.box("AlleyBackLintel", (6.0, 3.5, -35.8), (2.4, 1.0, 0.4), "brick", None, False)
    s.box("AlleyBeyondGround", (6.0, -0.05, -37.6), (2.4, 0.1, 3.2), "asphalt")
    s.box("AlleyBeyondWallWest", (4.7, 1.5, -37.6), (0.2, 3.0, 3.2), "brick", ["camera_occluder"])
    s.box("AlleyBeyondWallEast", (7.3, 1.5, -37.6), (0.2, 3.0, 3.2), "brick", ["camera_occluder"])
    s.box("AlleyBeyondLight", (6.0, 1.4, -39.15), (2.4, 2.8, 0.1), "dusk", ["camera_occluder"])
    # Real ground, flush with the courtyard's top face (y = 0) and butted against its
    # north edge at z = -22, so there is no step to fall off and nothing to fall through:
    # the lane is walkable, and the navmesh can bake it (issue #33).
    s.box("AlleyGround", (6.0, -0.05, -29.0), (6.4, 0.1, 14.0), "asphalt")
    s.box("Drain", (4.0, 0.03, 2.0), (1.2, 0.06, 0.6), "metal", None, False)

    # Imported-model hook-ups. The generator only decides *where* a wrapper stands: the
    # wrapper, its collision and its anchors are hand-authored under
    # scenes/environment/props/, so a regeneration cannot overwrite them (issue #21).
    #
    # The chair stands in a corner nobody walks through, so the pipeline keeps a real
    # instance to measure and the courtyard keeps its empty middle. The bench replaces
    # the three boxes that used to stand here, and faces -Z, towards the planter: the
    # model's back is on its -Z side, so 180 degrees turns it round. The table carries a
    # yaw only, which doubles as a guard against a prop being dropped in sideways.
    s.props = [
        ("SampleChair", "res://scenes/environment/props/sample_chair.tscn", (10.3, 0.0, 13.5), 26.0),
        ("CourtyardBench", "res://scenes/environment/props/playground_bench.tscn", (-3.2, 0.0, 6.0), 180.0),
    ]

    s.interactables = [
        {"name": "PlanterLook", "pos": (6.0, 0.8, 0.6), "id": "res_planter",
         "inspection": "res_planter", "radius": 1.4,
         "outline": ("PlanterWall", "PlanterSoil", "Hedge")},
        # The anchor sits just off the seat's front edge rather than in the middle of the
        # bench: a 1.04 m body owns its whole footprint, and an anchor inside it is hidden
        # from every standing position by the bench itself.
        {"name": "BenchLook", "pos": (-3.2, 0.63, 5.6), "id": "res_bench",
         "inspection": "res_bench", "radius": 1.2, "outline": ("CourtyardBench",)},
        {"name": "WashingLook", "pos": (-1.6, 3.4, -14.6), "id": "res_washing",
         "inspection": "res_washing", "radius": 1.6,
         "outline": ("LineA", "Shirt_0", "Shirt_1", "Shirt_2", "Shirt_3", "Towel")},
        {"name": "StainLookA", "pos": (7.8, 1.4, 10.2), "id": "res_stain_a",
         "inspection": "res_stain", "radius": 1.2, "outline": ("StainA",)},
        {"name": "StainLookB", "pos": (7.8, 1.4, -11.8), "id": "res_stain_b",
         "inspection": "res_stain", "radius": 1.2, "outline": ("StainB",)},
        {"name": "StairLook", "pos": (-9.9, 1.0, -7.0), "id": "res_stair",
         "route": "residential_stair", "prompt": "Look up the stairs", "radius": 1.5,
         "outline": tuple(res_steps) + ("StairLanding", "StairDoor")},
        {"name": "AnimalLook", "pos": (7.6, 0.9, -1.6), "id": "green_animal",
         "route": "green_animal", "prompt_key": "prompt.animal", "radius": 1.3, "animal": True},
    ]
    s.exits = [
        # On the flight itself, a few steps down: a click on the gate walks the player into
        # the stairwell before the street loads, instead of fading out on the courtyard.
        {"name": "BackToStreet", "pos": (-19.0, -0.3, 12.8), "id": "res_back_to_street",
         "prompt_key": "prompt.back_to_street", "radius": 1.4,
         "support": tuple(f"../../{name}" for name in street_steps) + (
             "../../StreetStairRamp", "../../StreetGatePostNorth", "../../StreetGatePostSouth",
         ),
         "outline": tuple(street_steps) + ("StreetGatePostNorth", "StreetGatePostSouth",
                                           "StreetGateLintel", "StreetGateSign"),
         "scene": "res://scenes/locations/street/street.tscn", "spawn": "FromResidential",
         "id_dest": "street"},
        {"name": "AlleyEnd", "pos": (6.0, 0.9, -34.6), "id": "res_alley_end",
         "prompt_key": "prompt.milestone", "radius": 1.6,
         "support": ("../../AlleyBackPierWest", "../../AlleyBackPierEast", "../../AlleyBeyondLight"),
         "outline": ("AlleyBackPierWest", "AlleyBackPierEast", "AlleyBackLintel", "AlleyBeyondLight"),
         "scene": "res://scenes/locations/alley/alley.tscn", "spawn": "FromCourtyard",
         "id_dest": "alley"},
    ]
    s.spawns = [
        # Arrival from the street is at the head of the stairwell it comes up: the stair
        # gate is west of the marker, so the body faces east into the courtyard.
        ("FromStreet", (-14.6, 0, 13.2),
         {"rotation": (0, -90, 0), "entry_facing": True}),
        ("FromStair", (-9.9, 1.8, -13.6)),
        # Out of the alley mouth (due south of the marker), facing down the courtyard
        # the way the lane opens into it.
        ("FromAlley", (6.0, 0, -31.0),
         {"rotation": (0, 180, 0), "entry_facing": True}),
    ]
    return s


def build_alley():
    """The lane behind the flats: short, walled, and with one bay wide enough
    that it is not a tube. Everything the player can reach is within a few steps
    of the gate, because an alley is a place you pass through, not a level."""
    s = Scene("Alley", "alley")
    s.env = {
        'sky': 'Color(0.2, 0.17, 0.16, 1)',
        'ambient': 'Color(0.48, 0.41, 0.35, 1)',
        'energy': '0.95',
        'fog': 'Color(0.3, 0.25, 0.21, 1)',
        'fog_density': '0.008',
        'saturation': '0.8',
    }
    s.sun = {'rotation': (-8, 196, 0), 'color': 'Color(1, 0.7, 0.48, 1)', 'energy': 1.3}
    s.ambience = {'volume': -18.0, 'target': -26.0}

    # the lane runs north from the courtyard
    s.box("LaneGround", (0, -0.1, -4), (7, 0.2, 38), "asphalt")
    s.box("LanePaving", (0, 0.01, -4), (1.4, 0.04, 38), "concrete", None, False)
    # walls, tall enough to keep the lane a lane
    s.box("WallWest", (-3.9, 2.0, -4), (0.5, 4.0, 38), "brick", ["camera_occluder"])
    s.box("WallEast", (3.9, 2.0, -4), (0.5, 4.0, 38), "brick", ["camera_occluder"])
    s.box("WallCopingWest", (-3.9, 4.1, -4), (0.7, 0.2, 38), "concrete", None, False)
    s.box("WallCopingEast", (3.9, 4.1, -4), (0.7, 0.2, 38), "concrete", None, False)
    # one bay on the west side: wider than the lane, so the space opens once
    s.box("BayBackWall", (-8.4, 2.0, -12), (0.5, 4.0, 8), "brick", ["camera_occluder"])
    s.box("BayNorthWall", (-6.2, 2.0, -16.2), (5.0, 4.0, 0.5), "brick", ["camera_occluder"])
    s.box("BaySouthWall", (-6.2, 2.0, -7.8), (5.0, 4.0, 0.5), "brick", ["camera_occluder"])
    s.box("BayGround", (-6.2, -0.09, -12), (5.0, 0.2, 8.4), "concrete")
    # service door and its plaque
    s.box("ServiceDoor", (-8.1, 1.2, -12), (0.15, 2.4, 1.2), "metal", None, False)
    s.box("ServicePlaque", (-8.0, 2.1, -12.9), (0.06, 0.3, 0.4), "paper", None, False)
    # the notices: paper stapled over paper
    for i, z in enumerate((-1.0, -1.35, -1.7, -2.05, -2.4, -2.75)):
        s.box(f"Notice_{i}", (3.62, 1.7 - (0.02 * i), z), (0.03, 0.42, 0.3), "paper", None, False)
    # skip and bins
    s.box("SkipBody", (-2.2, 0.75, -2.5), (2.0, 1.3, 3.2), "shutter")
    s.box("SkipRim", (-2.2, 1.42, -2.5), (2.1, 0.1, 3.3), "metal", None, False)
    s.box("ChairInSkip", (-2.2, 1.55, -3.2), (0.45, 0.5, 0.45), "floor", None, False)
    s.box("BinA", (2.9, 0.55, -9.0), (0.6, 1.1, 0.6), "metal")
    s.box("BinB", (2.9, 0.55, -9.8), (0.6, 1.1, 0.6), "shutter")
    # drain grate and a puddle that never dries
    s.box("Grate", (0.0, 0.02, -6.0), (0.9, 0.06, 0.9), "metal", None, False)
    s.box("Puddle", (-1.0, 0.03, -14.0), (2.2, 0.02, 1.4), "glass", None, False)
    # the estate gate at the far end: an opening in a fence, not a fortress
    s.box("FenceWest", (-2.2, 1.1, -22.6), (2.6, 2.2, 0.16), "metal", ["camera_occluder"])
    s.box("FenceEast", (2.2, 1.1, -22.6), (2.6, 2.2, 0.16), "metal", ["camera_occluder"])
    s.box("GatePostWest", (-1.0, 1.2, -22.6), (0.2, 2.4, 0.2), "metal")
    s.box("GatePostEast", (1.0, 1.2, -22.6), (0.2, 2.4, 0.2), "metal")
    s.box("GateLeaf", (-0.55, 1.05, -22.4), (1.1, 2.1, 0.08), "metal", None, False)
    # The way back: the arch out of the north block, seen from the lane side. The lane used
    # to stop at a ground edge with nothing on it, and the exit there was a prompt in the air.
    s.box("MouthPierWest", (-3.2, 2.0, 14.8), (1.6, 4.0, 0.5), "brick", ["camera_occluder"])
    s.box("MouthPierEast", (3.2, 2.0, 14.8), (1.6, 4.0, 0.5), "brick", ["camera_occluder"])
    s.box("MouthLintel", (0.0, 3.7, 14.8), (4.8, 0.6, 0.5), "brick", None, False)
    s.box("MouthThreshold", (0.0, 0.02, 14.6), (4.8, 0.04, 0.3), "concrete", None, False)
    s.box("MouthCourtyardLight", (0.0, 1.7, 15.3), (4.8, 3.4, 0.1), "dusk", ["camera_occluder"])

    s.interactables = [
        {"name": "NoticesLook", "pos": (3.2, 1.6, -1.9), "id": "alley_notice_wall",
         "inspection": "alley_notices", "radius": 1.3,
         "outline": tuple(f"Notice_{i}" for i in range(6))},
        {"name": "SkipLook", "pos": (-2.2, 1.0, -2.5), "id": "alley_skip",
         "inspection": "alley_bins", "radius": 1.5,
         "outline": ("SkipBody", "SkipRim", "ChairInSkip")},
        {"name": "ServiceDoorLook", "pos": (-7.4, 1.2, -12.0), "id": "alley_service_door",
         "inspection": "alley_door", "radius": 1.4, "outline": ("ServiceDoor", "ServicePlaque")},
        {"name": "ReturnPlateLook", "pos": (-3.12, 1.43, -18.55), "id": "alley_return_plate",
         "inspection": "alley_return_plate", "radius": 1.4,
         "outline": ("WallWest/StageReturnPlate/Case",)},
        {"name": "TrolleyGuideLook", "pos": (-3.12, 0.76, 5.6), "id": "alley_trolley_guide",
         "inspection": "alley_trolley_guide", "radius": 1.25,
         "outline": ("WallWest/StageTrolleyGuide/Rail",)},
    ]
    s.exits = [
        {"name": "BackToCourtyard", "pos": (0.0, 0.9, 12.5), "id": "alley_back_to_courtyard",
         "prompt_key": "prompt.back_to_courtyard", "radius": 1.4,
         "support": ("../../MouthPierWest", "../../MouthPierEast", "../../MouthCourtyardLight"),
         "outline": ("MouthPierWest", "MouthPierEast", "MouthLintel", "MouthCourtyardLight"),
         "scene": "res://scenes/locations/residential/residential.tscn", "spawn": "FromAlley",
         "id_dest": "residential"},
        {"name": "ToPlayground", "pos": (0.0, 0.9, -21.6), "id": "alley_to_playground",
         "prompt_key": "prompt.alley_gate", "radius": 1.6,
         "support": ("../../GatePostWest", "../../GatePostEast"),
         "outline": ("GateLeaf", "GatePostWest", "GatePostEast"),
         "scene": "res://scenes/locations/playground/playground.tscn", "spawn": "FromAlley",
         "id_dest": "playground"},
    ]
    s.spawns = [
        # Out of the courtyard mouth (due south of the marker): the body takes the lane's
        # own -Z, down the alley towards the gate, instead of keeping whatever heading
        # the click on the courtyard door left it with (TRANS-001).
        ("FromCourtyard", (0.0, 0, 10.5),
         {"rotation": (0, 0, 0), "entry_facing": True}),
        # Round 36: the yard gate is a doorway arrival: the body takes the lane's heading
        # (+Z, into the alley) and walks 2 m clear of the gate before control returns,
        # whatever heading the moment of pressing E left. The pair's other end (the court's
        # FromAlley) declares its entry the same way.
        ("FromPlayground", (0.0, 0, -20.0),
         {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 2.0}),
    ]
    return s


# Round 20 layout: the shed in the north-east, against the fence before the teaching block,
# beside the container; its tyres by its footings; the cactus plot where it used to stand.
# x leaves 0.6 m clear of the container's closed rear end, where the roof drop lands
# (`RoofWayDown.HIDE`, (8.4, 0, -15.3) in the yard).
SHED_CENTRE = (4.8, 1.5, -16.9)
TYRES = (-2.4, -15.3)
CACTUS_PLOT = (-16.0, 0.0, -4.0)
# The razor-wire fences on the open edges (round 21): (body centre, body size). The west
# one runs from the school plinth to the building site's north side (z 7); the east one
# fills the gap between the flats' south face (z 18) and the south fence. Along the site
# (z 7 to the south fence) the hoarding is the fence and the edge is a thin invisible body:
# it keeps clear of the gate and climb anchors at x -22.6, and with nothing drawn on it it
# hides neither the gate nor the sand pile from the pointer (interaction_controller.gd).
RAZOR_WIRE_WEST = ((-22.75, 1.4, -6.35), (0.6, 2.8, 26.7))
SITE_EDGE_WEST = ((-22.95, 1.4, 13.3), (0.2, 2.8, 12.6))
RAZOR_WIRE_EAST = ((22.75, 1.4, 18.76), (0.6, 2.8, 1.52))


def build_playground(for_courtyard_view: bool = False):
    """The open yard.

    Deliberately not a corridor and not a circuit: it is a rectangle you can walk
    across in any direction, with four things worth stopping for placed on three
    different sides so the player has to choose an order. The middle is left
    empty on purpose: that is the room later events and NPCs need.
    """
    s = Scene("Playground", "playground")
    container_origin = (12, 0, -15.5)
    s.env = {
        'sky': 'Color(0.26, 0.22, 0.2, 1)',
        'ambient': 'Color(0.54, 0.46, 0.38, 1)',
        'energy': '1.05',
        'fog': 'Color(0.34, 0.28, 0.23, 1)',
        'fog_density': '0.004',
        'saturation': '0.84',
    }
    s.sun = {'rotation': (-12, 32, 0), 'color': 'Color(1, 0.74, 0.52, 1)', 'energy': 1.9}
    s.ambience = {'volume': -17.0, 'target': -25.0}

    # ground, and the painted court on it
    s.box("YardGround", (0, -0.1, 0), (46, 0.2, 40), "concrete")
    s.box("CourtSurface", (0, 0.005, -2), (22, 0.02, 26), "asphalt", None, False)
    s.box("CourtLineSouth", (0, 0.02, 11), (22, 0.012, 0.14), "paper", None, False)
    s.box("CourtLineNorth", (0, 0.02, -15), (22, 0.012, 0.14), "paper", None, False)
    s.box("CourtLineWest", (-11, 0.02, -2), (0.14, 0.012, 26), "paper", None, False)
    s.box("CourtLineEast", (11, 0.02, -2), (0.14, 0.012, 26), "paper", None, False)
    s.box("CourtCentre", (0, 0.02, -2), (22, 0.012, 0.12), "paper", None, False)
    for name, z in (("KeyNear", 7.2), ("KeyFar", -11.2)):
        s.box(name, (0, 0.02, z), (5.0, 0.012, 3.2), "paper", None, False)
    # the far half was painted later: a slightly darker wash over it
    s.box("CourtFarHalf", (0, 0.008, -9.5), (21.8, 0.012, 11.0), "dusk", None, False)

    # the school behind the yard: a back wall, barred windows, a fire door
    # Terminates cleanly at the east gable (x = 10.0, width 33.0 over x = [-23, 10]) so the
    # open passage behind the shipping container to the container yard (x = 13.0) and north
    # grove (x = 18.6) no longer runs straight into solid brick.
    s.box("SchoolBackWall", (0, 6.0, -21), (33, 12, 2.0), "wall", ["camera_occluder"],
          shape_size=(33, 12, 2.0), shape_pos=(-6.5, 0, 0))
    s.box("SchoolPlinth", (0, 0.6, -19.9), (33, 1.2, 0.4), "concrete",
          shape_size=(33, 1.2, 0.4), shape_pos=(-6.5, 0, 0))
    for i, x in enumerate((-16.0, -9.0, 7.5)):
        for j, y in enumerate((3.2, 6.2)):
            s.box(f"BackWindow_{i}_{j}", (x, y, -19.85), (2.2, 1.4, 0.14), "glass", None, False)
            s.box(f"BackBars_{i}_{j}", (x, y, -19.75), (2.2, 0.05, 0.04), "metal", None, False)
    s.box("FireDoor", (-3.0, 1.3, -19.9), (1.4, 2.6, 0.14), "metal", None, False)
    s.box("FireStep", (-3.0, 0.12, -19.3), (2.0, 0.24, 1.0), "concrete", None, False)
    # the gap in the fence at the north-west: the slice ends past it
    s.box("FenceRunNorth", (10.0, 1.0, -18.6), (24, 2.0, 0.14), "metal", None, False)
    s.box("FenceRunGap", (-14.0, 1.0, -18.6), (11, 2.0, 0.14), "metal", None, False)
    s.box("FencePostGapWest", (-8.4, 1.1, -18.6), (0.16, 2.2, 0.2), "metal")
    s.box("FencePostGapEast", (-19.4, 1.1, -18.6), (0.16, 2.2, 0.2), "metal")

    # south side: the fence the gate comes through, and the estate behind it
    s.box("SouthFenceWest", (-12.5, 1.1, 19.6), (21, 2.2, 0.16), "metal", ["camera_occluder"])
    s.box("SouthFenceEast", (12.5, 1.1, 19.6), (21, 2.2, 0.16), "metal", ["camera_occluder"])
    s.box("EstateBlockSouth", (0, 5.0, 26), (46, 10, 8), "brick", ["camera_occluder"])
    # the estate gate the alley comes in through: posts, a bar over it, and the lane's light
    # beyond, so the gap in the fence reads as a way through and not as a missing panel
    # (decoration only: `tests/playground_art_slice_test.gd` pins the yard's solids and its
    # baked navigation, and the fence ends already stop the body)
    s.box("SouthGatePostWest", (-2.0, 1.25, 19.6), (0.2, 2.5, 0.2), "metal", None, False)
    s.box("SouthGatePostEast", (2.0, 1.25, 19.6), (0.2, 2.5, 0.2), "metal", None, False)
    s.box("SouthGateLintel", (0.0, 2.45, 19.6), (4.2, 0.12, 0.12), "metal", None, False)
    # Round 36: the lane's light is a staged glow card, not a slab. It sat square to the
    # fence and close behind it, so the fixed camera (which looks along -X-Z and only
    # catches this gate at the frame's left edge) stretched it into a leaning board bigger
    # than the gate itself. The card now faces the camera like the painted distance
    # (45 deg), sits just past the posts at gate height, casts no shadow on the lane, and
    # is no longer traced by the exit's outline (its alley-side twin never is).
    s.box("SouthGateLight", (0.0, 1.4, 21.2), (3.2, 2.8, 0.06), "dusk", None, False,
          rotation=(0, 45, 0), shadow=False)
    # east side: the flats (the hedge that hides what is under the shed moved with it, round 20)
    s.box("EstateBlockEast", (24, 6.0, -2), (8, 12, 40), "brick", ["camera_occluder"])
    # Round 21: the yard's open edges, closed. The owner could walk off the west side (and
    # the gap between the east flats and the south fence): a prison fence of chain-link
    # under concertina razor wire, with a second coil along its foot on the yard side,
    # stands on each. The art pass hangs the posts, mesh and coils on these bodies and hides
    # their boxes; the body is as deep as the foot coil. The estate gate keeps its way out
    # (the alley exit), but a threshold stops a body walking through it off the ground.
    s.box("RazorWireWest", RAZOR_WIRE_WEST[0], RAZOR_WIRE_WEST[1], "metal", ["camera_occluder"])
    s.box("RazorWireEast", RAZOR_WIRE_EAST[0], RAZOR_WIRE_EAST[1], "metal", ["camera_occluder"])
    s.box("SiteEdgeWest", SITE_EDGE_WEST[0], SITE_EDGE_WEST[1], "metal", ["camera_occluder"])
    s.box("AlleyThreshold", (0.0, 1.1, 19.6), (3.8, 2.2, 0.16), "metal", ["camera_occluder"])

    # the two hoops
    for name, x in (("HoopNear", -8.0), ("HoopFar", 8.0)):
        z = 7.5 if name == "HoopNear" else -11.5
        s.box(f"{name}Pole", (x, 1.6, z), (0.18, 3.2, 0.18), "metal")
        s.box(f"{name}Board", (x, 3.05, z), (1.8, 1.1, 0.08), "paper", None, False)
        s.box(f"{name}Rim", (x, 2.6, z - 0.3), (0.05, 0.05, 0.45), "metal")
        s.box(f"{name}Footing", (x, 0.1, z), (1.2, 0.2, 1.2), "concrete")

    # The equipment shed, round 20: moved from the west side into the north-east of the yard,
    # its back against the fence in front of the teaching block and its east end tucked in
    # beside the blue container (the corner itself is the container's, with its cabin doors
    # and ladder, so the shed takes the run of fence just west of it). The door now faces
    # south, across the court. Its old place on the west side holds the cactus plot.
    s.box("ShedBody", SHED_CENTRE, (6.0, 3.0, 3.1), "wall", ["camera_occluder"])
    # Both views use the actual roof slab. The yard art pass adds seams and a gutter
    # to it and replaces the distant door, glazing and sign with detailed wall trim.
    s.box("ShedRoof", (SHED_CENTRE[0], 3.1, SHED_CENTRE[2]), (6.4, 0.2, 3.5), "metal", None, False)
    if for_courtyard_view:
        face = SHED_CENTRE[2] + 1.55
        s.box("ShedDoor", (SHED_CENTRE[0], 1.1, face + 0.06), (1.1, 2.2, 0.12), "hedge", None, False)
        s.box("ShedWindow", (SHED_CENTRE[0] + 1.85, 1.9, face + 0.05), (1.2, 0.8, 0.1), "glass", None, False)
        s.box("ShedSheet", (SHED_CENTRE[0] + 1.85, 1.9, face + 0.1), (0.9, 0.5, 0.08), "paper", None, False)
    # two footings off the shed's west end, and the gap is only on the left one
    s.box("ShedFootingWest", (-1.3, 0.2, -16.4), (1.4, 0.4, 1.4), "concrete")
    s.box("ShedFootingEast", (1.05, 0.3, -16.4), (1.4, 0.6, 1.4), "concrete")
    s.box("ShedHedge", (-0.4, 0.55, -17.9), (2.6, 1.1, 1.4), "hedge", None, False)
    s.box("PaleUnderHedge", (0.2, 0.45, -17.9), (0.9, 0.05, 0.16), "paper", None, False)
    s.box("PingPongBall", (-0.15, 0.16, -16.4), (0.06, 0.06, 0.06), "paper", None, False)

    # climbing frame on the east side
    for i, z in enumerate((7.0, 9.0, 11.0)):
        s.box(f"FramePost_{i}", (18.0, 1.4, z), (0.14, 2.8, 0.14), "metal")
    for i, y in enumerate((0.9, 1.4, 1.9, 2.4)):
        s.box(f"FrameRung_{i}", (18.0, y, 9.0), (0.12, 0.12, 4.0), "metal", None, False)
    s.box("FrameTopBar", (18.0, 2.85, 9.0), (0.14, 0.14, 4.2), "metal", None, False)

    # tyres stacked by the shed's footings: the yard's older gym, painted over twice
    for i, y in enumerate((0.12, 0.36, 0.6)):
        s.box(f"TyreStack_{i}", (TYRES[0], y, TYRES[1]), (1.0, 0.22, 0.42), "metal", None, False)
    s.box("TyreLoose", (TYRES[0] + 1.1, 0.12, TYRES[1] + 0.9), (0.92, 0.22, 0.4), "metal", None, False)

    # In the distant teaching-wing view keep the same cheap three-mesh silhouette.
    # The playable yard instances the full shell at the same footprint and roof height.
    if for_courtyard_view:
        s.box("ContainerBody", (12.0, 1.3, -15.5), (6.0, 2.6, 2.4), "metal", ["camera_occluder"])
        s.box("ContainerDoorLine", (12.0, 1.3, -14.28), (5.0, 2.2, 0.06), "shutter", None, False)
        s.box("ContainerBar", (9.4, 1.3, -14.24), (0.1, 2.2, 0.08), "metal", None, False)
    s.box("ContainerFootingA", (9.4, 0.1, -15.5), (0.8, 0.2, 2.6), "concrete")
    s.box("ContainerFootingB", (14.6, 0.1, -15.5), (0.8, 0.2, 2.6), "concrete")

    # outdoor fitness equipment along the west wall: two bars and a sit-up bench
    for i, dz in enumerate((-1.2, 1.2)):
        s.box(f"FitnessPost_{i}", (-20.6, 1.0, 6.0 + dz), (0.14, 2.0, 0.14), "metal")
    s.box("FitnessBarHigh", (-20.6, 1.95, 6.0), (0.12, 0.12, 2.6), "metal", None, False)
    s.box("FitnessBarLow", (-20.6, 1.05, 6.0), (0.12, 0.12, 2.6), "metal", None, False)
    s.box("SitupFrame", (-20.4, 0.42, 9.4), (0.9, 0.1, 1.6), "metal")
    s.box("SitupFootBar", (-20.4, 0.62, 10.2), (0.6, 0.5, 0.1), "metal", None, False)

    # birds: three silhouettes on the fence and one wire, still and unlit
    # Two of them sit on the front edge of the shed roof, now that the shed has the fence.
    for i, (x, y, z) in enumerate(((4.6, 3.26, -15.3), (5.5, 3.26, -15.25), (-3.0, 1.75, -18.5))):
        s.box(f"Bird_{i}", (x, y, z), (0.16, 0.12, 0.22), "metal", None, False)
    s.box("BirdWire", (2.0, 2.9, -18.55), (16.0, 0.02, 0.02), "metal", None, False)

    # Keep the standpipe solid. The art pass supplies a round pipe, bibcock and grating.
    s.box("TapPost", (-6.0, 0.9, 14.0), (0.16, 1.8, 0.16), "metal")
    s.box("TreeTrunk", (20.0, 2.0, 15.0), (0.5, 4.0, 0.5), "soil")
    s.box("TreeCrown", (20.0, 4.6, 15.0), (3.6, 2.2, 3.6), "hedge", None, False)

    # The wooden bench faces the court. The split film rests on the existing
    # 0.51 m slats. It does not need the old backpack's collider inside the bench.
    s.props = [
        ("YardBench", "res://scenes/environment/props/playground_bench.tscn", (11.0, 0.0, 3.2), -90.0),
    ]
    if not for_courtyard_view:
        s.props.extend([
            ("YardNoodleWrapper", "res://scenes/environment/props/playground_art/noodle_wrapper.tscn",
             (10.99, 0.51, 3.74), -14.0),
            ("ContainerBody", "res://scenes/environment/props/playground_art/container.tscn", container_origin, 0),
            # Same origin, separate from the shell so occlusion fading never dissolves the resident.
            ("RoofEncounter", "res://scenes/locations/playground/roof_encounter.tscn", container_origin, 0),
            # Round 20: where the shed stood, a square of soil let into the concrete, a giant
            # saguaro in it and a girl skipping beside it (playground_art/source/cactus_plot.py).
            ("CactusPlot", "res://scenes/environment/props/playground_art/cactus_plot.tscn", CACTUS_PLOT, 0),
        ])

    s.interactables = [
        {"name": "HoopLook", "pos": (-8.0, 1.4, 8.8), "id": "pg_hoop_near",
         "inspection": "pg_hoop", "radius": 1.5,
         "outline": ("HoopNearPole", "HoopNearBoard", "HoopNearRim", "PlaygroundArt/Equipment/HoopNearRing")},
        {"name": "CourtLook", "pos": (0.0, 0.9, 2.0), "id": "pg_court_middle",
         "inspection": "pg_court", "radius": 1.8,
         # The painted court markings: what "the court" is, as opposed to the ground it is on.
         "outline": ("PlaygroundArt/Court",)},
        {"name": "BenchLook", "pos": (10.2, 1.0, 3.2), "id": "pg_bench_look",
         "inspection": "pg_bench", "radius": 1.4,
         "shot": "res://assets/camera/shots/playground_bench.tres",
         "outline": ("YardBench", "YardNoodleWrapper/Film")},
        {"name": "FrameLook", "pos": (17.0, 1.4, 9.0), "id": "pg_frame_look",
         "inspection": "pg_frame", "radius": 1.5,
         "outline": tuple(f"FramePost_{i}" for i in range(3)) + tuple(f"FrameRung_{i}" for i in range(4))
                    + ("FrameTopBar",)},
        {"name": "ShedLook", "pos": (SHED_CENTRE[0], 1.1, SHED_CENTRE[2] + 2.35), "id": "pg_shed_door",
         "route": "pg_shed", "prompt": "Try the shed", "radius": 1.5,
         "shot": "res://assets/camera/shots/playground_shed.tres",
         "outline": ("ShedBody/Facade/Door", "ShedBody/Facade/Hasp", "ShedBody/Facade/Padlock")},
        {"name": "BallLook", "pos": (0.05, 0.8, -15.7), "id": "pg_ball_look",
         "route": "pg_ball", "prompt": "The ball under the shed", "radius": 1.4,
         "outline": ("PingPongBall",)},
        {"name": "TapLook", "pos": (-5.58, 1.08, 14.0), "id": "pg_tap",
         "inspection": "pg_tap", "radius": 1.3,
         "script": "res://scenes/locations/playground/yard_tap.gd",
         "shot": "res://assets/camera/shots/playground_tap.tres",
         "outline": ("PlaygroundArt/TapDetail/Standpipe", "PlaygroundArt/TapDetail/Bib",
                     "PlaygroundArt/TapDetail/Wheel/Rim", "PlaygroundArt/TapDetail/Cap")},
        {"name": "ContainerLook", "pos": (15.25, 1.05, -15.5), "id": "pg_container_look",
         "inspection": "pg_container", "radius": 1.4,
         "shot": "res://assets/camera/shots/container_cabin.tres",
         "outline": ("ContainerBody/EndHeader", "ContainerBody/DoorNorth/Panel", "ContainerBody/DoorSouth/Panel")},
        {"name": "CabinPapersLook", "pos": (14.21, 0.32, -14.91), "id": "pg_cabin_papers_look",
         "inspection": "pg_cabin_papers", "radius": 0.95,
         "shot": "res://assets/camera/shots/container_papers.tres",
         "outline": ("ContainerBody/Cabin/Papers/ClippedPage/Paper",)},
        {"name": "TyreLook", "pos": (TYRES[0] + 0.6, 1.1, TYRES[1] + 0.3), "id": "pg_tyre_look",
         "inspection": "pg_tyres", "radius": 1.4,
         # The ring tyres the art pass adds; the graybox stack they replace is hidden, and
         # hidden meshes are skipped, so listing both keeps the outline right either way.
         "outline": tuple(f"PlaygroundArt/Equipment/Tyre_{i}" for i in range(4))
                    + ("PlaygroundArt/Equipment/TyreLoose",)},
        # The building under construction stands too tall for the default framing; this
        # shot backs the camera off and lifts its aim until the whole shell is in view.
        {"name": "SiteLook", "pos": (-22.6, 1.0, 13.2), "id": "pg_site_look",
         "inspection": "pg_site", "radius": 1.4,
         "shot": "res://assets/camera/shots/building_site.tres",
         "outline": ("PlaygroundArt/BuildingSite/Gate/LeafNorth/Frame",
                     "PlaygroundArt/BuildingSite/Gate/LeafSouth/Frame")},
    ]
    s.exits = [
        {"name": "BackToAlley", "pos": (0.0, 0.9, 18.2), "id": "pg_back_to_alley",
         "prompt_key": "prompt.alley_gate", "radius": 1.8,
         # Round 36: the glow card is not outlined (its alley-side twin never is) - the
         # highlight traced a floating board at the frame edge instead of the gate.
         "outline": ("SouthGatePostWest", "SouthGatePostEast", "SouthGateLintel"),
         "scene": "res://scenes/locations/alley/alley.tscn", "spawn": "FromPlayground",
         "id_dest": "alley"},
        {"name": "BackToCorridor", "pos": (-3.0, 0.9, -19.2), "id": "pg_to_corridor",
         "prompt_key": "prompt.yard_to_corridor", "radius": 1.6, "outline": ("FireDoor", "FireStep"),
         "scene": "res://scenes/locations/corridor/corridor.tscn", "spawn": "FromSchoolyard",
         "id_dest": "corridor"},
        {"name": "FarGap", "pos": (-14.0, 0.9, -18.2), "id": "pg_gap_in_fence",
         "prompt_key": "prompt.gate_far", "radius": 1.8, "milestone": "end.slice",
         "outline": ("FenceRunGap",)},
        # The building site (round 11). The gate is padlocked: until the key from inside
        # the building is held, `site_gate.gd` keeps this exit off and `SiteLook` answers
        # at the same spot. The south sand pile is the way in without it, over the
        # hoarding; from inside there is no climbing back, so the porch door wants the key.
        {"name": "SiteGate", "pos": (-22.6, 0.9, 13.2), "id": "pg_site_gate",
         "script": "res://scenes/locations/playground/site_gate.gd",
         "prompt_key": "prompt.site_gate", "radius": 1.8,
         "outline": ("PlaygroundArt/BuildingSite/Gate/LeafNorth/Frame",
                     "PlaygroundArt/BuildingSite/Gate/LeafSouth/Frame"),
         "scene": "res://scenes/locations/site_interior/site_interior.tscn", "spawn": "FromPorch",
         "id_dest": "site_interior", "required_flag": "site_gate_key", "blocked_inspection": "pg_site"},
        {"name": "SiteClimb", "pos": (-22.7, 0.9, 17.05), "id": "pg_site_climb",
         "prompt_key": "prompt.site_climb", "radius": 1.6,
         "outline": ("PlaygroundArt/BuildingSite/Sand/PileSouth/Body",),
         "scene": "res://scenes/locations/site_interior/site_interior.tscn", "spawn": "FromPorch",
         "id_dest": "site_interior"},
        # The container yard (round 13), through the chain-link behind the blue container.
        # The bent-back sheet it outlines is added by the art pass (build_playground_art.py).
        {"name": "ToContainerYard", "pos": (13.0, 0.9, -18.2), "id": "pg_container_yard",
         "prompt_key": "prompt.container_yard", "radius": 1.6, "outline": ("FenceRunNorth/YardGapFlap",),
         "scene": "res://scenes/locations/container_yard/container_yard.tscn", "spawn": "FromPlayground",
         "id_dest": "container_yard"},
        # Round 26: into the north grove, at the east end of the strip between the fence and
        # the school's back wall (the grove's west opening is this strip carried on past the
        # corner; docs/MAP_PLAN.md §5, phase 2).
        {"name": "ToNorthGrove", "pos": (18.6, 0.9, -17.9), "id": "playground_to_grove",
         "prompt_key": "prompt.court_to_grove", "radius": 1.3,
         "outline": ("GroveStubTree", "GroveStubRail"),
         "scene": "res://scenes/locations/north_grove/north_grove.tscn", "spawn": "FromPlayground",
         "id_dest": "north_grove"},
    ]
    # Round 26: the grove's mouth at the strip's east end - a dead trunk and a rail stub
    # against the flats. Mesh only: the bake and the pinned polygon count must not move,
    # and nothing walks here that the trunk would need to stop.
    s.box("GroveStubTree", (19.55, 1.0, -19.7), (0.42, 2.0, 0.42), "soil", None, False)
    s.box("GroveStubRail", (19.9, 0.6, -19.7), (0.5, 1.2, 0.1), "metal", None, False)
    s.spawns = [
        # Round 36: entering the court from the alley is a doorway arrival too: the body
        # faces into the court (-Z, the marker's own heading) and walks 2 m off the gate.
        ("FromAlley", (0.0, 0, 16.0), {"entry_facing": True, "entry_walk": 2.0}),
        # The walkway's end door: this is the intended way into the yard, so the
        # player arrives from the school side rather than from the estate gate.
        # Round 24: arriving from the teaching block, the player walks out from under the fire
        # door and off its step before control comes back. Standing on the spawn, the way
        # back in (fire door and step, a 1.6 m sphere) was under every click at their feet.
        ("FromCorridor", (-3.0, 0, -17.6),
         {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 1.6}),
        # Arrival from classroom window curtain fall: lands on top of the blue container.
        ("FromSchool", (12.0, 2.6, -15.5)),
        # Out of the building site's gate, on the yard side of it: the gate is west of
        # the marker, so the body faces east into the yard (TRANS-001).
        ("FromSite", (-21.6, 0, 13.2),
         {"rotation": (0, -90, 0), "entry_facing": True}),
        # Back from the container yard, behind the blue container: the fence gap is north
        # of the marker, so the body takes the court's heading (south, yaw 180) like its
        # neighbour FromGrove.
        ("FromContainerYard", (13.0, 0, -17.6),
         {"rotation": (0, 180, 0), "entry_facing": True}),
        # Round 26: back from the grove, in the strip east of the container, facing south
        # onto the court; the arrival walks 2.4 m out from under the exit.
        ("FromGrove", (18.6, 0, -17.9),
         {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 2.6}),
    ]
    return s


def build_north_grove():
    """Round 26: the north grove (北面枯树小道) as its own walkable location.

    A mirrored L of dead trees between iron railings and the school wall, hugging the
    grounds' north-east corner (docs/MAP_PLAN.md §5, phase 2): the east leg starts beside
    the front yard's school gate and runs north along the wall; at the corner it turns west
    and runs above the front yard and the teaching block, ending where the wall stops and
    the court (playground) opens - the one gap the wall leaves on the west. The ground, the
    trees and the railings are dressed by the stage pass (build_stage_art.py, NORTH_GROVE);
    here are the walk, the walls, the routes and the trees' colliders."""
    s = Scene("NorthGrove", "north_grove")
    s.env = {
        'sky': 'Color(0.243, 0.196, 0.176, 1)',
        'ambient': 'Color(0.52, 0.43, 0.36, 1)',
        'energy': '1.05',
        'fog': 'Color(0.34, 0.27, 0.22, 1)',
        'fog_density': '0.004',
        'saturation': '0.85',
    }
    s.sun = {'rotation': (-14, 38, 0), 'color': 'Color(1, 0.72, 0.5, 1)', 'energy': 2.1}
    s.ambience = {'volume': -18.0, 'target': -26.0}
    occ = ["camera_occluder"]
    corner = GROVE_CORNER_Z
    # The dirt of the L, one box per leg sharing the corner edge (never overlapping), the
    # east one carrying on south past the mouth to the strip's south end.
    s.box("GroveGroundEast", (1.875, -0.1, (corner - 0.3 + GROVE_SOUTH_Z) / 2),
          (4.05, 0.2, GROVE_SOUTH_Z - corner + 0.3), "soil")
    s.box("GroveGroundNorth", (-12.4, -0.1, -18.95), (24.5, 0.2, 3.8), "soil")
    # The school wall: the east wall carried on north from the gate to the grounds' corner -
    # with the mouth opening (口) left in it at the strip's south end - and the north wall
    # west from the corner, ending where the court opens (the one gap).
    m0, m1 = GROVE_MOUTH_Z
    s.box("GroveWallEast", (3.6, GROVE_WALL_H / 2, (corner - 0.3 + m0) / 2),
          (0.4, GROVE_WALL_H, m0 - corner + 0.3), "wall", occ)
    s.box("GroveWallSouth", (3.6, GROVE_WALL_H / 2, (m1 + GROVE_SOUTH_Z + 0.4) / 2),
          (0.4, GROVE_WALL_H, GROVE_SOUTH_Z - m1 + 0.4), "wall", occ)
    # Round 34: the north run splits around the lane door - the twin of the front yard's
    # lane door at x -0.6, the narrow way in from behind the teaching block (the owner's
    # lane between the block and the grove). The stub keeps the line east of the door, on
    # to the gym's door and the east run; the posts and beam gate the walk side.
    s.box("GroveWallNorthWest", (-12.85, GROVE_WALL_H / 2, corner - 0.15), (22.5, GROVE_WALL_H, 0.3), "wall", occ)
    s.box("GroveWallNorthStub", (0.7, GROVE_WALL_H / 2, corner - 0.15), (0.6, GROVE_WALL_H, 0.3), "wall", occ)
    s.box("GroveWallNorthEast", (3.0, GROVE_WALL_H / 2, corner - 0.15), (0.8, GROVE_WALL_H, 0.3), "wall", occ)
    s.box("GroveLaneDoors", (-0.6, 1.05, corner - 0.15), (2.0, 2.1, 0.14), "metal", occ)
    s.box("GroveLaneDoorsHeader", (-0.6, 2.35, corner - 0.15), (2.0, 0.5, 0.14), "wall", occ)
    s.box("GroveLanePostWest", (-1.75, 1.35, -20.0), (0.5, 2.7, 0.5), "wall", occ)
    s.box("GroveLanePostEast", (0.55, 1.35, -20.0), (0.5, 2.7, 0.5), "wall", occ)
    # the same portal pair as the front yard's lane gate, and the same foot: 2.70 m over
    # the strip's ground. 2.25 left exactly the eight rows the agent needs - a pass with
    # nothing in hand, one new scene vertex away from sealing the lane's walk again.
    s.box("GroveLaneBeam", (-0.6, 2.95, -20.0), (2.9, 0.5, 0.5), "wall", occ)
    # Round 28: the gym's door (体育馆的门) in the north wall, where the east leg's walk
    # ends against it; through it the porch runs to the gym's south face (the stage pass
    # frames the leaf and draws the porch and the shell beyond, both scenes see them).
    s.box("GroveWallDoor", (1.8, GROVE_WALL_H / 2, corner - 0.15), (1.6, GROVE_WALL_H, 0.12), "metal", occ)
    # Beyond the railing at the west end, the teaching block's north face with its plinth:
    # the corner the strip rounds on its way out to the court (the front yard sees the same
    # block face ten metres east, so the strip runs just past its north wall).
    s.box("GroveBlockFacade", (-27.75, 6.5, -16.85), (10.0, 13, 0.4), "wall", occ)
    s.box("GroveBlockPlinth", (-27.75, 0.6, -16.85), (10.2, 1.2, 0.6), "concrete", occ)
    # Round 28: the gym's shell (体育馆) beyond the school wall's north run - the front
    # yard's graybox again, seen over the wall from the strip; the terrace between wall
    # and shell, and the stage pass paints the plinth, the doors and the window band on
    # the shell's south face (build_stage_art.py).
    s.box("GymYardBand", (6.4, -0.25, -22.0), (14.6, 0.2, 3.6), "soil")
    s.box("GymShellFar", (6.5, 4.3, -28.0), (14.0, 8.6, 9.0), "wall", occ)
    s.box("GymPlinthFar", (6.5, 0.6, -28.0), (14.4, 1.2, 9.4), "concrete", occ)
    # The iron railings (铁栏杆): the west run from the mouth post to the corner and the
    # south run from the corner to the west end post, with a post covering each end, the
    # joint and the mouth. The stage pass hides the runs and hangs the railing meshes on them.
    s.box("GroveRailRunWest", (0.06, 0.6, (GROVE_RAIL_Z + GROVE_SOUTH_Z) / 2),
          (0.12, 1.2, GROVE_RAIL_V_LEN), "metal", occ)
    s.box("GroveRailRunSouth", (-11.8, 0.6, GROVE_RAIL_Z), (GROVE_RAIL_H_LEN, 1.2, 0.12), "metal", occ)
    s.box("GroveRailPostMouth", (0.06, 0.65, GROVE_SOUTH_Z), (0.16, 1.3, 0.16), "metal", occ)
    s.box("GroveRailPostCorner", (0.06, 0.65, GROVE_RAIL_Z), (0.2, 1.3, 0.2), "metal", occ)
    s.box("GroveRailPostWest", (GROVE_WEST_X, 0.65, GROVE_RAIL_Z), (0.16, 1.3, 0.16), "metal", occ)
    # The dead trees: a trunk to walk round, and a crown box on the grove's fade layer.
    bw, bh = 5.4, 7.3
    for i, (x, z, _variant, _yaw) in enumerate(GROVE_TREES):
        s.box(f"GroveTree{i}", (x, bh / 2 - 0.1, z), (bw, bh, bw), "soil", occ, True, GROVE_FADE_LAYER)
        s.box(f"GroveTree{i}Trunk", (x, 1.0, z), (0.42, 2.0, 0.42), "soil")
    for i, (x, z, _variant, _yaw) in enumerate(GROVE_FAR_TREES):
        s.box(f"GroveFarTree{i}", (x, bh / 2 - 0.1, z), (bw, bh, bw), "soil", occ, True, GROVE_FADE_LAYER)
        s.box(f"GroveFarTree{i}Trunk", (x, 1.0, z), (0.42, 2.0, 0.42), "soil", occ, True, GROVE_FADE_LAYER)

    s.interactables = [
        # One look for now; the strip's own texts are the owner's to write
        # (data/inspections/*/north_grove.json).
        {"name": "GroveTreeLook", "pos": (1.3, 1.2, -3.15), "id": "north_grove_tree",
         "inspection": "north_grove_tree", "radius": 1.3,
         "support": ("../../GroveTree0Trunk",), "outline": ("GroveTree0/StageTree/Trunk",)},
    ]
    s.exits = [
        # Back out to the front yard, standing in the mouth: the wall's south stub and the
        # railing's last post frame the opening, and the mouth's dark inset outlines it.
        # Round 34: back through the lane door - the narrow way out to the yard behind
        # the teaching block. The mouth by the gate pier stays dressing; the yard's
        # equipment room keeps its story beat beside it.
        {"name": "ToFrontYard", "pos": (-0.6, 0.9, -19.6), "id": "north_grove_to_front_yard",
         "prompt_key": "prompt.grove_to_yard", "radius": 0.8,
         "outline": ("GroveLaneDoors/MeshInstance3D",),
         "support": ("../../GroveLaneDoors",),
         "scene": "res://scenes/locations/front_yard/front_yard.tscn", "spawn": "FromGrove",
         "id_dest": "front_yard"},
        # Out to the court, at the strip's west end: the wall stops here (the one gap) and
        # the railing's last post marks where the trees give up.
        {"name": "ToPlayground", "pos": (-23.3, 0.9, -18.85),
         "id": "north_grove_to_playground",
         "prompt_key": "prompt.grove_to_court", "radius": 1.3,
         "outline": ("GroveRailPostWest",),
         "support": ("../../GroveRailPostWest",),
         "scene": "res://scenes/locations/playground/playground.tscn", "spawn": "FromGrove",
         "id_dest": "playground"},
        # Round 28: through the gym's door (体育馆的门) into the porch it opens on - the
        # strip's east leg ends against it, a step south of the wall's foot.
        {"name": "ToGym", "pos": (1.8, 0.9, -20.05), "id": "north_grove_to_gym",
         "prompt_key": "prompt.to_gym", "radius": 1.2,
         "outline": ("GroveWallDoor",),
         "support": ("../../GroveWallDoor",),
         "scene": "res://scenes/locations/gym/gym.tscn", "spawn": "FromGrove",
         "id_dest": "gym"},
    ]
    s.spawns = [
        # Round 26 arrivals: each walks straight up its leg, away from the exit it came in by,
        # so the way back is behind the player and not under the cursor (round 24b's pattern).
        # Round 34: in through the lane door, walking south out of the lane onto the
        # strip's walk, away from the door it came through (the round-26 pattern).
        ("FromFrontYard", (-0.6, 0, -19.2),
         {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 1.6}),
        ("FromPlayground", (-23.8, 0, -18.85),
         {"rotation": (0, -90, 0), "entry_facing": True, "entry_walk": 2.6}),
        # Round 28, corrected in round 30: back out of the gym's door, walking SOUTH down
        # the east leg toward the mouth - the arrival must leave the door it came through
        # behind it (the round-26 pattern; facing north walked it into the door again).
        ("FromGym", (1.8, 0, -19.0),
         {"rotation": (0, 180, 0), "entry_facing": True, "entry_walk": 2.6}),
    ]
    return s


def _support_lines(lines, item):
    """Emits `support_paths`, the props an interactable may be seen through.

    The generated scenes used to be hand-edited for this, which meant the next run of
    this script quietly deleted it: a notice on a pole would then be occluded by its own
    pole. It belongs in the table like every other interaction property.
    """
    support = item.get('support')
    if not support:
        return
    quoted = ", ".join(f'"{path}"' for path in support)
    lines.append(f'support_paths = PackedStringArray({quoted})')


def _outline_lines(lines, item):
    """Emits `outline_paths`: the meshes the highlight outline traces for this object.

    Names in the table are node paths under the location root, the same names the box
    table uses; the interactable sits under `Interactables/`, hence the `../../`. The
    schoolyard's art pass adds nodes under `PlaygroundArt/` after this script has run, and
    an object can list both its graybox box and its art replacement: the outline skips
    whichever one is hidden.
    """
    outline = item.get('outline')
    if not outline:
        return
    quoted = ", ".join(f'"../../{path}"' for path in outline)
    lines.append(f'outline_paths = PackedStringArray({quoted})')


def _stair(s, prefix, steps, rise, run, x_range, z_range, axis, direction, start, base, mat="concrete", edge=True):
    """A flight of solid steps, one box per step, each standing on `base`.

    `axis` is "x" or "z", the direction the flight climbs or descends along; `direction`
    is +1 or -1 along it; `start` is where the first step begins on that axis. `rise` is
    signed: negative for a flight that goes down. Every step is a solid block down to
    `base`, not a floating slab: seen from the side, a flight of slabs reads as a shelf. The
    block remains in the navigation bake but uses the navigation-only layer; the player rides
    `_ramp` instead of switching contact surfaces between the slope and each riser.
    Returns the names of the steps, for the outline tables.
    """
    names = []
    for step in range(steps):
        top = rise * (step + 1)
        near = start + direction * run * step
        far = start + direction * run * (step + 1)
        centre = (near + far) / 2.0
        height = top - base
        y = base + height / 2.0
        if axis == "x":
            pos = (round(centre, 3), round(y, 3), round((z_range[0] + z_range[1]) / 2.0, 3))
            size = (run, round(height, 3), round(z_range[1] - z_range[0], 3))
        else:
            pos = (round((x_range[0] + x_range[1]) / 2.0, 3), round(y, 3), round(centre, 3))
            size = (round(x_range[1] - x_range[0], 3), round(height, 3), run)
        name = f"{prefix}_{step}"
        s.box(name, pos, size, mat, ["camera_occluder"], collision_layer=NAVIGATION_ONLY_LAYER)
        names.append(name)
        if edge:
            # A pale strip along the nosing of every tread, as on real outdoor steps. Seen
            # from the camera's height, flat-lit treads of one colour merge into a ramp; the
            # strips are what make a flight read as steps at a glance.
            # Going up, the edge a tread drops off is the one nearer the start; going down,
            # it is the far one. The strip sits on the tread, 3 cm in from that edge.
            inset = near + direction * 0.03 if rise > 0 else far - direction * 0.03
            if axis == "x":
                strip_pos = (round(inset, 3), round(top + 0.006, 3), pos[2])
                strip_size = (0.06, 0.012, size[2])
            else:
                strip_pos = (pos[0], round(top + 0.006, 3), round(inset, 3))
                strip_size = (size[0], 0.012, 0.06)
            # The strip rides its step: a fading step that leaves its pale nosing
            # behind is a row of floating lines (#471).
            local = tuple(round(strip_pos[i] - pos[i], 3) for i in range(3))
            s.box(f"{prefix}Edge_{step}", local, strip_size, "paper", None, False, parent=name)
    return names


def _tread(s, name, x_range, z_range, top):
    """An invisible 10 cm slab whose top is the walking surface of a solid box under it.

    `LocationNavigation._add_shape` hands Recast each box's faces in an order that makes
    the box's underside, not its top, the face that points up. A box therefore counts as
    floor only when it is thinner than one climb voxel (0.25 m), so that its top and bottom
    land in the same span: the road, the pavements, the kerbs and the slab floors do; a
    landing 1.6 m tall does not, and neither does anything standing on it. Rather than
    change what every existing room bakes, a solid box someone has to walk on gets a thin
    slab at its top (and a flight gets a thin slope, `_ramp`). The body stands on the box
    exactly as before; only the bake sees the difference.
    """
    thickness = 0.1
    pos = (round((x_range[0] + x_range[1]) / 2.0, 4), round(top - thickness / 2.0, 4),
           round((z_range[0] + z_range[1]) / 2.0, 4))
    size = (round(x_range[1] - x_range[0], 3), thickness, round(z_range[1] - z_range[0], 3))
    s.ramp(name, pos, size, (0, 0, 0), BAKE_ONLY_LAYER)


def _landing_surface(s, name, x_range, z_range, top):
    """A thin physical top at a landing, without the tall plinth's blocking front face.

    The visual plinth remains a mesh. This 5 cm collider is on `LANDING_TOP_LAYER`, which the
    player and Q both walk on, inset behind the stair-side lip so the capsule reaches landing
    height before touching its edge. Navigation uses `_tread`, and interaction rays do not see
    the support surface.
    """
    thickness = 0.05
    pos = (round((x_range[0] + x_range[1]) / 2.0, 4), round(top - thickness / 2.0, 4),
           round((z_range[0] + z_range[1]) / 2.0, 4))
    size = (round(x_range[1] - x_range[0], 3), thickness, round(z_range[1] - z_range[0], 3))
    s.ramp(name, pos, size, (0, 0, 0), LANDING_TOP_LAYER)


def _ramp(s, name, steps, rise, run, x_range, z_range, axis, direction, start, base):
    """An invisible walking slope over a flight built by `_stair`, through its nosings.

    The player collides with this continuous ramp on the world layer; the visible stair
    blocks are navigation-only, so the body never alternates between the ramp and individual
    treads. Both layers are retained in the navigation bake. The bake only treats a collision
    box as floor when it is thin: see `_tread`. A solid step is not floor, so a flight of
    them is drawn but cannot be routed up, and an exit at its head sits metres off the mesh.
    A thin slope the bake sees is the answer. Its top surface runs through the front edge of
    every tread (for a flight that goes down, through the edge each tread drops off), so it
    is never below a step and the feet stay at most one riser above a tread. It ends level
    with the top of the flight, which `_stair` callers put one riser above the last step
    (the landing or the floor the flight leads to).
    """
    thickness = 0.1
    if rise > 0:
        # up: from the floor one run before the first nosing to the landing's front edge
        a0, h0 = start - direction * run, base
        a1, h1 = start + direction * run * steps, rise * (steps + 1)
    else:
        # down: from the edge of the floor above to the floor at the foot
        a0, h0 = start, 0.0
        a1, h1 = start + direction * run * steps, rise * steps
    if a1 < a0:
        a0, h0, a1, h1 = a1, h1, a0, h0
    da, dh = a1 - a0, h1 - h0
    length = math.hypot(da, dh)
    # the box hangs under the line: its centre is half a thickness below it, on the normal
    na, nh = -dh / length, da / length
    ca = (a0 + a1) / 2.0 - na * thickness / 2.0
    ch = (h0 + h1) / 2.0 - nh * thickness / 2.0
    if axis == "z":
        width = x_range[1] - x_range[0]
        pos = (round((x_range[0] + x_range[1]) / 2.0, 4), round(ch, 4), round(ca, 4))
        size = (round(width, 3), thickness, round(length, 4))
        # local +Z onto (0, dh, da): a rotation about X of atan2(-dh, da)
        rotation = (round(math.atan2(-dh, da), 6), 0, 0)
    else:
        width = z_range[1] - z_range[0]
        pos = (round(ca, 4), round(ch, 4), round((z_range[0] + z_range[1]) / 2.0, 4))
        size = (round(length, 4), thickness, round(width, 3))
        # local +X onto (da, dh, 0): a rotation about Z of atan2(dh, da)
        rotation = (0, 0, round(math.atan2(dh, da), 6))
    s.ramp(name, pos, size, rotation, collision_layer=1)


def write(scene, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(scene.emit())
    print("wrote", path.replace(ROOT + "/", ""))


def build_gym():
    """Round 28: inside the gym (体育馆), through the doors in its south face.

    The shell is the front yard's graybox (build_front_yard): 14 by 9 m at (6.5, -28.0),
    standing on a 1.2 m plinth, so the hall's floor is the plinth top and the steel double
    doors the yard paints sit at walking height. The grove's door in the school wall (its
    north run) opens onto the plinth terrace behind it; its exit drops the player here,
    inside the doors, walking north up the court's mid line. The room: the court floor,
    four bleacher tiers against the north wall, a stage platform against the west wall,
    the stacked mats and the ball cage in the east corner, the scoreboard on the east
    wall, and the window band glowing on the south face (docs/MAP_PLAN.md §5, phase 3).
    The shell's dressing is the stage pass's (build_stage_art.py, GYM); here are the room,
    the walls, the props, the route and the exit back out to the strip.
    """
    s = Scene("Gym", "gym")
    s.env = {
        'sky': 'Color(0.243, 0.196, 0.176, 1)',
        'ambient': 'Color(0.55, 0.46, 0.4, 1)',
        'energy': '1.1',
        'fog': 'Color(0.34, 0.27, 0.22, 1)',
        'fog_density': '0.0035',
        'saturation': '0.85',
    }
    s.sun = {'rotation': (-14, 38, 0), 'color': 'Color(1, 0.72, 0.5, 1)', 'energy': 1.6}
    s.ambience = {'volume': -20.0, 'target': -27.0}
    occ = ["camera_occluder"]
    # The room, standing on the plinth: the floor box is the bounds (a third kind keeps
    # the nav bake inside and the player on the ground); the walls are camera occluders.
    # The south face carries the door bay (x 5.7..7.3), split round it, its head filled.
    s.box("GymFloor", (6.5, 1.05, -28.0), (13.8, 0.3, 8.8), "floor")
    s.box("GymCeiling", (6.5, 8.45, -28.0), (14.4, 0.3, 9.4), "concrete", occ)
    s.box("GymWallSouthWest", (2.5, 4.825, -23.65), (6.4, 7.25, 0.3), "wall", occ)
    s.box("GymWallSouthEast", (10.5, 4.825, -23.65), (6.4, 7.25, 0.3), "wall", occ)
    s.box("GymDoorHead", (6.5, 6.075, -23.65), (1.6, 4.75, 0.3), "wall", occ)
    s.box("GymWallNorth", (6.5, 4.825, -32.35), (14.0, 7.25, 0.3), "wall", occ)
    s.box("GymWallWest", (-0.35, 4.825, -28.0), (0.3, 7.25, 9.0), "wall", occ)
    s.box("GymWallEast", (13.35, 4.825, -28.0), (0.3, 7.25, 9.0), "wall", occ)
    # The steel double doors, shut and clickable (the way out): the same leaves the yard
    # paints on the face outside, flush with the room's side of the wall.
    s.box("GymDoorWest", (6.14, 2.45, -23.86), (0.72, 2.5, 0.12), "metal", occ)
    s.box("GymDoorEast", (6.86, 2.45, -23.86), (0.72, 2.5, 0.12), "metal", occ)
    # The bleacher tiers (看台), four steps rising north on the north wall's foot.
    for i in range(BLEACHER_TIERS):
        step = (i + 1) * BLEACHER_RISE
        s.box(f"Bleacher{i}", (BLEACHER_C_X, 1.2 + step / 2, BLEACHER_Z0 - i * BLEACHER_RUN),
              (BLEACHER_WIDTH, step, BLEACHER_RUN), "wood", occ)
    # The stage platform (舞台, the Deck) against the west wall, mid court. Its name
    # avoids the Stage prefix: the dressing pass recycles every Stage* node it finds.
    s.box("Deck", (1.05, 1.65, -28.0), (2.5, 0.9, 5.0), "wood", occ)
    # The stacked mats (垫子) and the ball cage (球架) in the court's east corner.
    s.box("MatStack", (11.9, 1.7, -24.8), (1.9, 1.0, 1.3), "trim", occ)
    s.box("MatStack2", (11.95, 2.4, -24.75), (1.5, 0.4, 1.1), "trim", occ)
    s.box("BallCage", (9.1, 1.95, -24.5), (2.2, 1.5, 1.2), "metal", occ)
    # The scoreboard (记分牌) hangs off the east wall, mid court.
    s.box("Scoreboard", (13.05, 4.6, -28.0), (0.24, 1.5, 3.0), "metal", occ)
    s.exits = [
        # Out through the steel double doors: the strip's terrace and the school wall's
        # door lie beyond them, and the leaves frame the way out.
        {"name": "ToGrove", "pos": (6.5, 2.1, -24.2), "id": "gym_to_grove",
         "prompt_key": "prompt.gym_to_grove", "radius": 1.25,
         "outline": ("GymDoorWest", "GymDoorEast"),
         "support": ("../../GymDoorWest", "../../GymDoorEast"),
         "scene": "res://scenes/locations/north_grove/north_grove.tscn", "spawn": "FromGym",
         "id_dest": "north_grove"},
    ]
    s.spawns = [
        # Round 28: in from the grove, just inside the doors, walking north up the court's
        # mid line; the way back (the doors) stays behind.
        ("FromGrove", (6.5, 1.2, -25.2), {"rotation": (0, 0, 0), "entry_facing": True, "entry_walk": 2.8}),
    ]
    s.interactables = [
        # One look for now; the gym's own texts are the owner's to write
        # (data/inspections/*/gym.json).
        {"name": "ScoreboardLook", "pos": (12.0, 3.8, -28.0), "id": "gym_scoreboard",
         "inspection": "gym_scoreboard", "radius": 1.7,
         "support": ("../../Scoreboard",), "outline": ("Scoreboard",)},
        {"name": "MatStackLook", "pos": (11.0, 1.7, -24.8), "id": "gym_mat_stack",
         "inspection": "gym_mat_stack", "radius": 1.4,
         "support": ("../../MatStack",), "outline": ("MatStack", "MatStack2")},
        {"name": "BallCageLook", "pos": (8.2, 1.95, -24.5), "id": "gym_ball_cage",
         "inspection": "gym_ball_cage", "radius": 1.3,
         "support": ("../../BallCage",), "outline": ("BallCage",)},
    ]
    return s


BUILDERS = {
    "front_yard": build_front_yard,
    "street": build_street,
    "residential": build_residential,
    "alley": build_alley,
    "playground": build_playground,
    "north_grove": build_north_grove,
    "gym": build_gym,
}


def main(names):
    """Writes the named locations, or every location when none is named.

    The playground carries an art pass on top of the graybox
    (`scenes/environment/props/playground_art/README.md`), so rewriting it without
    re-applying that pass loses the art. Naming only the locations that changed avoids it.
    """
    unknown = [name for name in names if name not in BUILDERS]
    if unknown:
        raise SystemExit("unknown location(s): %s (known: %s)" % (", ".join(unknown), ", ".join(BUILDERS)))
    for name in names or list(BUILDERS):
        write(BUILDERS[name](), f"{ROOT}/scenes/locations/{name}/{name}.tscn")


if __name__ == "__main__":
    main(sys.argv[1:])
