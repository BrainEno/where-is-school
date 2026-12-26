# Playthrough screenshots

> **Historical.** This index and its frames are the last run written back to Git
> (`359ed4a`, 2026-11-11), before #88. They show the game as it was then; see
> `MANIFEST.json` and `README.md` in this folder for what is current. The opening line's
> current frame is `01_opening_line.jpg`.

Captured by `tests/capture_playthrough.gd` in a real Godot window under
Xvfb (`--rendering-driver opengl3`, 1600x900). Interaction, dialogue
advance, choice selection and the language switch were produced with
simulated key events; walking between scenes was shortened with
teleports so the capture fits in CI. Regenerate with the
`Playthrough capture` workflow.

## 01_opening_line

The first line of the opening conversation, in English. The frame of this run showed a
line the game no longer has and was replaced by a current capture (#186); the image below
is that capture, not this run's.

`01_opening_line.jpg` *(screenshot retired from Git; generated ephemerally in CI)*

## 02_walking

The player after holding the forward key.

`02_walking.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03_world_after_opening

The classroom with control returned and the objective set.

`03_world_after_opening.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03h_classroom_desks

The classroom from the back: six student desks with the imported model and their chairs, at the positions the room has always had.

`03h_classroom_desks.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03i_own_desk_stationery

The player's own desk (DeskB2) from the sitting side: the stationery set on the top.

`03i_own_desk_stationery.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03j_protagonist

The player's authored protagonist, standing on the classroom floor, head to feet, under the nameplate the game shows.

`03j_protagonist.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03k_q_in_the_classroom

Q in the classroom, wearing the authored model, from the side Q faces, under the nameplate the game shows.

`03k_q_in_the_classroom.png` *(screenshot retired from Git; generated ephemerally in CI)*

## cue_candidate_tick

Candidate tick: the floor-click mark, from the player's own camera at 2.4 m.

`cue_candidate_tick.png` *(screenshot retired from Git; generated ephemerally in CI)*

## cue_candidate_brackets

Candidate brackets: the floor-click mark, from the player's own camera at 2.4 m.

`cue_candidate_brackets.png` *(screenshot retired from Git; generated ephemerally in CI)*

## cue_candidate_commas

Candidate commas: the floor-click mark, from the player's own camera at 2.4 m.

`cue_candidate_commas.png` *(screenshot retired from Git; generated ephemerally in CI)*

## cue_candidates_abc

The three candidates side by side on the same floor, from one camera: A tick, B brackets, C commas. The shipped one is A.

`cue_candidates_abc.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03a_click_destination

A left click on the floor: the destination ring and the walk starting.

`03a_click_destination.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03b_click_walking

Mid-walk, after one click on the floor: no keys held.

`03b_click_walking.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03c_wasd_cancels

Holding a movement key during an automatic walk: the keys take over.

`03c_wasd_cancels.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03d_hover_cue

The hover cue on the timetable sheet: a dashed ring on the floor, a wider halo, and a shard floating above the object.

`03d_hover_cue.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03f_click_inspect

The timetable sheet opened by a click, with no key pressed.

`03f_click_inspect.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 03g_refused_click

A click on a wall: the cue collapses inward in the refusal colour and fades, and no walk starts.

`03g_refused_click.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 04_prompt_schoolbag

The interaction prompt with the key that is bound in the input map.

`04_prompt_schoolbag.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 05_inspection_text

The schoolbag description, reached by pressing E.

`05_inspection_text.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 06_chinese_world

The same classroom after switching to simplified Chinese at runtime.

`06_chinese_world.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 07_prompt_chinese

The interaction prompt after the switch: the prompt text is translated.

`07_prompt_chinese.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 08_repeat_read_chinese

The second read of the same object, in Chinese.

`08_repeat_read_chinese.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 09_prompt_talk_chinese

The prompt for a conversation, in Chinese.

`09_prompt_talk_chinese.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 09b_click_person_approach

Q clicked from out of reach: the character walks over to them.

`09b_click_person_approach.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 10_conversation_chinese

A conversation line in Chinese, started by clicking Q from a distance.

`10_conversation_chinese.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 11_back_to_english

The same scene after switching back to English.

`11_back_to_english.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 12_door_prompt

The classroom door is open: its prompt changed with the story.

`12_door_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 12b_click_door

The door clicked with the mouse: the transition starts without a key.

`12b_click_door.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13_corridor

The walkway outside the classroom.

`13_corridor.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13a_q_following

Q walking with the player in the walkway, at a natural distance.

`13a_q_following.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13b_hover_trolley

The pointer resting on the cleaning trolley: the cue ring, the prompt, and the object E would use are the same thing.

`13b_hover_trolley.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13c_trolley_line

Looking at the trolley, with Q's comment because Q is there.

`13c_trolley_line.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13d_corridor_speaker

The wall speaker: a short noise cue of its own, and a line about the class behind the wall.

`13d_corridor_speaker.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13e_yard_door_prompt

The end door of the walkway, reached on foot.

`13e_yard_door_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13f_schoolyard_from_corridor

The yard entered from the school side, with Q arriving beside the player.

`13f_schoolyard_from_corridor.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 13g_back_in_the_walkway

Back inside the walkway through the fire door.

`13g_back_in_the_walkway.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 14_street

The street outside the school gate, with the arrival line finished.

`14_street.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 15_street_prompt

A street object with its prompt.

`15_street_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 16_street_inspection

The street object's description.

`16_street_inspection.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 15b_stair_prompt

The way up to the residential area.

`15b_stair_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 17_residential

The courtyard behind the school: three blocks and the stair.

`17_residential.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 17b_mouse_choice_prompt

The stair conversation with its two options, opened by a mouse click.

`17b_mouse_choice_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 17c_mouse_choice_taken

The second option taken with the mouse; the panel shows the line it leads to.

`17c_mouse_choice_taken.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 18_animal_prompt

The green animal, with the prompt to look at it.

`18_animal_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 19_animal_conversation

Meeting the animal: the first line.

`19_animal_conversation.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 20_alley

The lane behind the flats, with its arrival line finished.

`20_alley.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 21_alley_notices_prompt

The notice wall in the alley, with its prompt.

`21_alley_notices_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 22_alley_notice_line

Reading the alley notices.

`22_alley_notice_line.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 24_gate_prompt

The estate gate at the end of the alley.

`24_gate_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 25_playground_wide

The open yard from the gate: court, hoops, bench, climbing frame, shed.

`25_playground_wide.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 26_hoop_prompt

The near hoop, with its prompt.

`26_hoop_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 27_hoop_inspection

The hoop's description.

`27_hoop_inspection.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 28_shed_prompt

The equipment shed, with its prompt.

`28_shed_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 32_far_gap_prompt

The gap in the fence at the far end of the yard.

`32_far_gap_prompt.png` *(screenshot retired from Git; generated ephemerally in CI)*

## 33_end_card

The end-of-slice card, now at the far end of the yard instead of the alley mouth.

`33_end_card.png` *(screenshot retired from Git; generated ephemerally in CI)*

