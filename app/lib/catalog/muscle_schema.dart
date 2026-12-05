// Public catalog contract C1 schemas (JSON Schema 2020-12), owned by the
// Animus coordination repository and embedded here minified, key order kept.
// Every schema is closed; `CatalogJsonSchema` below refuses any keyword it
// does not implement.

import 'dart:convert';

import 'catalog_bundle.dart';

/// `urn:alkion:public-exercise-catalog:schema:1`.
const publicCatalogSchemaJson =
    r'''{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"urn:alkion:public-exercise-catalog:schema:1","title":"Alkion public exercise catalog projection v1","description":"Closed allowlist (contract C1). No source references, evidence, legacy muscle profiles, review state or capture data. Cross-references and lineage need executable verification.","$ref":"#/$defs/catalog","$defs":{"uuid":{"type":"string","pattern":"^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"},"key":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[a-z][a-z0-9_]*$"},"label_id":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[a-z][a-z0-9_-]*$"},"revision":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[A-Za-z0-9][A-Za-z0-9._-]*$"},"positive_revision":{"type":"integer","minimum":1},"sha256":{"type":"string","pattern":"^[0-9a-f]{64}$"},"muscle_id":{"type":"string","pattern":"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$"},"names":{"type":"object","additionalProperties":false,"properties":{"en":{"type":"string","minLength":1,"maxLength":200},"it":{"type":"string","minLength":1,"maxLength":200}},"required":["en","it"]},"equipment_kind":{"enum":["band","barbell","cable","dumbbell","ez_bar","machine","neutral_grip_bar","smith_machine","ab_wheel","bicycle","bodyweight","cardio_machine","jump_rope","kettlebell","landmine","none","plate","safety_bar","sled","trap_bar","dowel","medicine_ball","wrist_roller","battle_rope","hand_gripper","tire","yoke","sandbag","axle","atlas_stone"]},"facets":{"type":"object","additionalProperties":false,"properties":{"angle":{"enum":["decline","flat","incline"]},"attachment":{"enum":["ankle_cuff","cuff","rope","single_handle","single_handle_pair","straight_bar","triangle_handle","v_bar","wide_bar"]},"curl_path":{"enum":["cross_body","drag"]},"grip":{"enum":["neutral","pronated","rotating","semi_supinated","supinated","phase_rotating","pinch"]},"grip_width":{"enum":["close","wide","snatch"]},"laterality":{"enum":["unilateral"]},"position":{"enum":["bent_over","kneeling","prone","seated","side_lying","standing","supine","pike","inverted","quadruped","half_kneeling","lying","supine_facing","deep_squat","high_plank","recumbent"]},"support":{"enum":["ankle_anchor","back_extension_bench","backrest","box","captains_chair","chest_pad","decline_bench","flat_bench","floor","hanging_bar","incline_bench","inner_thigh","integrated_preacher_pad","leg_press","parallel_bars","preacher_bench","rear_foot_bench","sliders","upper_back_bench","hands_elevated","feet_elevated","rings","wall","rack_pins","heel_wedge","hand_support","standing_platform","fixed_bar","suspension_trainer","strap","stability_ball","glute_ham_developer","bench_behind_body","chair","dumbbell_handles","smith_bar","climbing_rope","forearm_surface","medicine_ball","stairs","front_foot_platform","roller","half_ball","rear_foot_suspension","walking_poles"]},"arm_path":{"enum":["overhead","behind_body","upper_arm_elevated"]},"arm_position":{"enum":["straight"]},"bar_position":{"enum":["back","front","goblet","elbow_crook","overhead","behind_body"]},"cable_path":{"enum":["high_to_low","low_to_high","mid"]},"carry_position":{"enum":["farmer","rack","suitcase","overhead","shoulder_yoke","elbow_crook","bear_hug"]},"knee_position":{"enum":["bent","straight","nearly_straight"]},"lift_type":{"enum":["clean","clean_and_jerk","snatch","clean_pull","snatch_pull","jerk","snatch_balance"]},"load_attachment":{"enum":["belt"]},"load_mode":{"enum":["added","assistance","band_assistance","band_resistance","jump_assistance"]},"machine_path":{"enum":["hack","horizontal","pendulum","sled","vertical"]},"pull_path":{"enum":["high","behind_neck","rear_delt"]},"range":{"enum":["from_rack","from_floor","to_bar","wall_limited","board_limited","overhead","pin_limited"]},"sled_action":{"enum":["pull","push"]},"stance":{"enum":["conventional","sumo","wide","kickstand"]},"step_direction":{"enum":["forward","lateral","reverse","walking","cross_back"]},"trunk_action":{"enum":["pelvic_curl","upper_body_curl","rotation"]},"wrist_action":{"enum":["extension","flexion"]},"contraction":{"enum":["eccentric_only","isometric"]},"squat_style":{"enum":["pistol","sissy","cossack"]},"burpee_style":{"enum":["push_up_jump","step_back"]},"hip_setup":{"enum":["ninety_ninety","figure_four","butterfly","knee_to_chest","pigeon"]},"alternation":{"enum":["alternating"]},"plank_action":{"enum":["body_saw","jumping_feet_apart","forearm_to_hand","hip_lower_raise"]},"hip_action":{"enum":["internal_rotation","circumduction","open_close_rotation"]},"rope_action":{"enum":["alternating_waves","simultaneous_slam"]},"ergometer_action":{"enum":["double_pole","hand_crank","hand_foot_cycle","alternating_pole"]},"forearm_action":{"enum":["pronation","supination"]},"trunk_position":{"enum":["bent_over"]},"row_start":{"enum":["from_floor"]},"press_action":{"enum":["squeeze_forward","bent_press"]},"elbow_path":{"enum":["lateral","forward_outward"]},"press_start":{"enum":["behind_neck","front_rack"]},"landing":{"enum":["unilateral","bilateral"]},"jump_action":{"enum":["drop","knee_tuck","squat","split_switch","drop_rebound","pogo_rebound"]},"hand_action":{"enum":["finger_flexion"]},"pull_style":{"enum":["strict","kipping"]},"contact":{"enum":["chest_to_bar"]},"rope_passes":{"enum":["double"]},"transfer_path":{"enum":["around_legs","around_waist"]},"cable_height":{"enum":["eye_level"]},"rotation_path":{"enum":["leg_sweep","shoulder_rotation_only"]},"load_destination":{"enum":["platform","shoulder"]},"band_anchor":{"enum":["external_front"]},"hold_action":{"enum":["rocking"]},"throw_path":{"enum":["rotational","chest_forward","overhead_forward","overhead_backward"]},"jump_direction":{"enum":["lateral","vertical"]},"pause_position":{"enum":["above_chest"]},"push_up_style":{"enum":["plyometric","typewriter","hand_release"]},"lift_start":{"enum":["floor","hang","tall_pull_under","blocks"]},"catch_depth":{"enum":["power","squat"]},"catch_stance":{"enum":["parallel","split"]},"implement_count":{"enum":["two","one"]},"pull_action":{"enum":["hip_driven"]},"leg_position":{"enum":["l_hold"]},"travel_direction":{"enum":["backward","lateral"]},"running_path":{"enum":["shuttle"]},"raise_plane":{"enum":["scapular"]},"suspension_contact":{"enum":["hands","feet","heels"]},"press_sequence":{"enum":["pull_rotate_overhead"]},"arm_laterality":{"enum":["unilateral"]},"upper_arm_position":{"enum":["horizontal"]},"elbow_position":{"enum":["bent"]},"leg_support":{"enum":["extended_off_floor"]},"implement_orientation":{"enum":["bottoms_up"]},"body_orientation":{"enum":["face_up_horizontal","face_down_horizontal"]},"body_shape":{"enum":["straight"]},"swim_stroke":{"enum":["front_crawl","backstroke","breaststroke","butterfly"]}},"required":[]},"facet_vocabulary":{"type":"object","description":"Pruned: only the dimensions and values a public variant uses or a collection or label selector names, so a dimension may be absent. Same value enums as catalog v2.","additionalProperties":false,"properties":{"angle":{"type":"array","items":{"enum":["decline","flat","incline"]},"minItems":1,"uniqueItems":true},"attachment":{"type":"array","items":{"enum":["ankle_cuff","cuff","rope","single_handle","single_handle_pair","straight_bar","triangle_handle","v_bar","wide_bar"]},"minItems":1,"uniqueItems":true},"curl_path":{"type":"array","items":{"enum":["cross_body","drag"]},"minItems":1,"uniqueItems":true},"grip":{"type":"array","items":{"enum":["neutral","pronated","rotating","semi_supinated","supinated","phase_rotating","pinch"]},"minItems":1,"uniqueItems":true},"grip_width":{"type":"array","items":{"enum":["close","wide","snatch"]},"minItems":1,"uniqueItems":true},"laterality":{"type":"array","items":{"enum":["unilateral"]},"minItems":1,"uniqueItems":true},"position":{"type":"array","items":{"enum":["bent_over","kneeling","prone","seated","side_lying","standing","supine","pike","inverted","quadruped","half_kneeling","lying","supine_facing","deep_squat","high_plank","recumbent"]},"minItems":1,"uniqueItems":true},"support":{"type":"array","items":{"enum":["ankle_anchor","back_extension_bench","backrest","box","captains_chair","chest_pad","decline_bench","flat_bench","floor","hanging_bar","incline_bench","inner_thigh","integrated_preacher_pad","leg_press","parallel_bars","preacher_bench","rear_foot_bench","sliders","upper_back_bench","hands_elevated","feet_elevated","rings","wall","rack_pins","heel_wedge","hand_support","standing_platform","fixed_bar","suspension_trainer","strap","stability_ball","glute_ham_developer","bench_behind_body","chair","dumbbell_handles","smith_bar","climbing_rope","forearm_surface","medicine_ball","stairs","front_foot_platform","roller","half_ball","rear_foot_suspension","walking_poles"]},"minItems":1,"uniqueItems":true},"arm_path":{"type":"array","items":{"enum":["overhead","behind_body","upper_arm_elevated"]},"minItems":1,"uniqueItems":true},"arm_position":{"type":"array","items":{"enum":["straight"]},"minItems":1,"uniqueItems":true},"bar_position":{"type":"array","items":{"enum":["back","front","goblet","elbow_crook","overhead","behind_body"]},"minItems":1,"uniqueItems":true},"cable_path":{"type":"array","items":{"enum":["high_to_low","low_to_high","mid"]},"minItems":1,"uniqueItems":true},"carry_position":{"type":"array","items":{"enum":["farmer","rack","suitcase","overhead","shoulder_yoke","elbow_crook","bear_hug"]},"minItems":1,"uniqueItems":true},"knee_position":{"type":"array","items":{"enum":["bent","straight","nearly_straight"]},"minItems":1,"uniqueItems":true},"lift_type":{"type":"array","items":{"enum":["clean","clean_and_jerk","snatch","clean_pull","snatch_pull","jerk","snatch_balance"]},"minItems":1,"uniqueItems":true},"load_attachment":{"type":"array","items":{"enum":["belt"]},"minItems":1,"uniqueItems":true},"load_mode":{"type":"array","items":{"enum":["added","assistance","band_assistance","band_resistance","jump_assistance"]},"minItems":1,"uniqueItems":true},"machine_path":{"type":"array","items":{"enum":["hack","horizontal","pendulum","sled","vertical"]},"minItems":1,"uniqueItems":true},"pull_path":{"type":"array","items":{"enum":["high","behind_neck","rear_delt"]},"minItems":1,"uniqueItems":true},"range":{"type":"array","items":{"enum":["from_rack","from_floor","to_bar","wall_limited","board_limited","overhead","pin_limited"]},"minItems":1,"uniqueItems":true},"sled_action":{"type":"array","items":{"enum":["pull","push"]},"minItems":1,"uniqueItems":true},"stance":{"type":"array","items":{"enum":["conventional","sumo","wide","kickstand"]},"minItems":1,"uniqueItems":true},"step_direction":{"type":"array","items":{"enum":["forward","lateral","reverse","walking","cross_back"]},"minItems":1,"uniqueItems":true},"trunk_action":{"type":"array","items":{"enum":["pelvic_curl","upper_body_curl","rotation"]},"minItems":1,"uniqueItems":true},"wrist_action":{"type":"array","items":{"enum":["extension","flexion"]},"minItems":1,"uniqueItems":true},"contraction":{"type":"array","items":{"enum":["eccentric_only","isometric"]},"minItems":1,"uniqueItems":true},"squat_style":{"type":"array","items":{"enum":["pistol","sissy","cossack"]},"minItems":1,"uniqueItems":true},"burpee_style":{"type":"array","items":{"enum":["push_up_jump","step_back"]},"minItems":1,"uniqueItems":true},"hip_setup":{"type":"array","items":{"enum":["ninety_ninety","figure_four","butterfly","knee_to_chest","pigeon"]},"minItems":1,"uniqueItems":true},"alternation":{"type":"array","items":{"enum":["alternating"]},"minItems":1,"uniqueItems":true},"plank_action":{"type":"array","items":{"enum":["body_saw","jumping_feet_apart","forearm_to_hand","hip_lower_raise"]},"minItems":1,"uniqueItems":true},"hip_action":{"type":"array","items":{"enum":["internal_rotation","circumduction","open_close_rotation"]},"minItems":1,"uniqueItems":true},"rope_action":{"type":"array","items":{"enum":["alternating_waves","simultaneous_slam"]},"minItems":1,"uniqueItems":true},"ergometer_action":{"type":"array","items":{"enum":["double_pole","hand_crank","hand_foot_cycle","alternating_pole"]},"minItems":1,"uniqueItems":true},"forearm_action":{"type":"array","items":{"enum":["pronation","supination"]},"minItems":1,"uniqueItems":true},"trunk_position":{"type":"array","items":{"enum":["bent_over"]},"minItems":1,"uniqueItems":true},"row_start":{"type":"array","items":{"enum":["from_floor"]},"minItems":1,"uniqueItems":true},"press_action":{"type":"array","items":{"enum":["squeeze_forward","bent_press"]},"minItems":1,"uniqueItems":true},"elbow_path":{"type":"array","items":{"enum":["lateral","forward_outward"]},"minItems":1,"uniqueItems":true},"press_start":{"type":"array","items":{"enum":["behind_neck","front_rack"]},"minItems":1,"uniqueItems":true},"landing":{"type":"array","items":{"enum":["unilateral","bilateral"]},"minItems":1,"uniqueItems":true},"jump_action":{"type":"array","items":{"enum":["drop","knee_tuck","squat","split_switch","drop_rebound","pogo_rebound"]},"minItems":1,"uniqueItems":true},"hand_action":{"type":"array","items":{"enum":["finger_flexion"]},"minItems":1,"uniqueItems":true},"pull_style":{"type":"array","items":{"enum":["strict","kipping"]},"minItems":1,"uniqueItems":true},"contact":{"type":"array","items":{"enum":["chest_to_bar"]},"minItems":1,"uniqueItems":true},"rope_passes":{"type":"array","items":{"enum":["double"]},"minItems":1,"uniqueItems":true},"transfer_path":{"type":"array","items":{"enum":["around_legs","around_waist"]},"minItems":1,"uniqueItems":true},"cable_height":{"type":"array","items":{"enum":["eye_level"]},"minItems":1,"uniqueItems":true},"rotation_path":{"type":"array","items":{"enum":["leg_sweep","shoulder_rotation_only"]},"minItems":1,"uniqueItems":true},"load_destination":{"type":"array","items":{"enum":["platform","shoulder"]},"minItems":1,"uniqueItems":true},"band_anchor":{"type":"array","items":{"enum":["external_front"]},"minItems":1,"uniqueItems":true},"hold_action":{"type":"array","items":{"enum":["rocking"]},"minItems":1,"uniqueItems":true},"throw_path":{"type":"array","items":{"enum":["rotational","chest_forward","overhead_forward","overhead_backward"]},"minItems":1,"uniqueItems":true},"jump_direction":{"type":"array","items":{"enum":["lateral","vertical"]},"minItems":1,"uniqueItems":true},"pause_position":{"type":"array","items":{"enum":["above_chest"]},"minItems":1,"uniqueItems":true},"push_up_style":{"type":"array","items":{"enum":["plyometric","typewriter","hand_release"]},"minItems":1,"uniqueItems":true},"lift_start":{"type":"array","items":{"enum":["floor","hang","tall_pull_under","blocks"]},"minItems":1,"uniqueItems":true},"catch_depth":{"type":"array","items":{"enum":["power","squat"]},"minItems":1,"uniqueItems":true},"catch_stance":{"type":"array","items":{"enum":["parallel","split"]},"minItems":1,"uniqueItems":true},"implement_count":{"type":"array","items":{"enum":["two","one"]},"minItems":1,"uniqueItems":true},"pull_action":{"type":"array","items":{"enum":["hip_driven"]},"minItems":1,"uniqueItems":true},"leg_position":{"type":"array","items":{"enum":["l_hold"]},"minItems":1,"uniqueItems":true},"travel_direction":{"type":"array","items":{"enum":["backward","lateral"]},"minItems":1,"uniqueItems":true},"running_path":{"type":"array","items":{"enum":["shuttle"]},"minItems":1,"uniqueItems":true},"raise_plane":{"type":"array","items":{"enum":["scapular"]},"minItems":1,"uniqueItems":true},"suspension_contact":{"type":"array","items":{"enum":["hands","feet","heels"]},"minItems":1,"uniqueItems":true},"press_sequence":{"type":"array","items":{"enum":["pull_rotate_overhead"]},"minItems":1,"uniqueItems":true},"arm_laterality":{"type":"array","items":{"enum":["unilateral"]},"minItems":1,"uniqueItems":true},"upper_arm_position":{"type":"array","items":{"enum":["horizontal"]},"minItems":1,"uniqueItems":true},"elbow_position":{"type":"array","items":{"enum":["bent"]},"minItems":1,"uniqueItems":true},"leg_support":{"type":"array","items":{"enum":["extended_off_floor"]},"minItems":1,"uniqueItems":true},"implement_orientation":{"type":"array","items":{"enum":["bottoms_up"]},"minItems":1,"uniqueItems":true},"body_orientation":{"type":"array","items":{"enum":["face_up_horizontal","face_down_horizontal"]},"minItems":1,"uniqueItems":true},"body_shape":{"type":"array","items":{"enum":["straight"]},"minItems":1,"uniqueItems":true},"swim_stroke":{"type":"array","items":{"enum":["front_crawl","backstroke","breaststroke","butterfly"]},"minItems":1,"uniqueItems":true}}},"measurement_profile":{"type":"object","additionalProperties":false,"properties":{"key":{"enum":["load_reps","distance_duration","distance_duration_load","duration_distance_optional","duration_load_optional","duration_reps_optional","reps_distance_optional","reps_duration_optional_load"]},"load_policy":{"enum":["as_entered"]},"repetition_policy":{"enum":["as_entered"]},"convention_policy":{"enum":["optional_explicit_or_unknown"]},"bar_plate_accounting_required":{"const":false},"required_metrics":{"type":"array","items":{"enum":["reported_load","repetitions","duration","distance"]},"uniqueItems":true,"minItems":1},"optional_metrics":{"type":"array","items":{"enum":["reported_load","repetitions","duration","distance"]},"uniqueItems":true},"progression_policy":{"enum":["load_reps_only","unsupported"]},"notes":{"type":"string","minLength":1,"maxLength":2000}},"required":["key","load_policy","repetition_policy","convention_policy","bar_plate_accounting_required","required_metrics","optional_metrics","progression_policy","notes"]},"selector_facets":{"type":"object","additionalProperties":false,"properties":{"angle":{"type":"array","items":{"enum":["decline","flat","incline"]},"minItems":1,"uniqueItems":true},"attachment":{"type":"array","items":{"enum":["ankle_cuff","cuff","rope","single_handle","single_handle_pair","straight_bar","triangle_handle","v_bar","wide_bar"]},"minItems":1,"uniqueItems":true},"curl_path":{"type":"array","items":{"enum":["cross_body","drag"]},"minItems":1,"uniqueItems":true},"grip":{"type":"array","items":{"enum":["neutral","pronated","rotating","semi_supinated","supinated","phase_rotating","pinch"]},"minItems":1,"uniqueItems":true},"grip_width":{"type":"array","items":{"enum":["close","wide","snatch"]},"minItems":1,"uniqueItems":true},"laterality":{"type":"array","items":{"enum":["unilateral"]},"minItems":1,"uniqueItems":true},"position":{"type":"array","items":{"enum":["bent_over","kneeling","prone","seated","side_lying","standing","supine","pike","inverted","quadruped","half_kneeling","lying","supine_facing","deep_squat","high_plank","recumbent"]},"minItems":1,"uniqueItems":true},"support":{"type":"array","items":{"enum":["ankle_anchor","back_extension_bench","backrest","box","captains_chair","chest_pad","decline_bench","flat_bench","floor","hanging_bar","incline_bench","inner_thigh","integrated_preacher_pad","leg_press","parallel_bars","preacher_bench","rear_foot_bench","sliders","upper_back_bench","hands_elevated","feet_elevated","rings","wall","rack_pins","heel_wedge","hand_support","standing_platform","fixed_bar","suspension_trainer","strap","stability_ball","glute_ham_developer","bench_behind_body","chair","dumbbell_handles","smith_bar","climbing_rope","forearm_surface","medicine_ball","stairs","front_foot_platform","roller","half_ball","rear_foot_suspension","walking_poles"]},"minItems":1,"uniqueItems":true},"arm_path":{"type":"array","items":{"enum":["overhead","behind_body","upper_arm_elevated"]},"minItems":1,"uniqueItems":true},"arm_position":{"type":"array","items":{"enum":["straight"]},"minItems":1,"uniqueItems":true},"bar_position":{"type":"array","items":{"enum":["back","front","goblet","elbow_crook","overhead","behind_body"]},"minItems":1,"uniqueItems":true},"cable_path":{"type":"array","items":{"enum":["high_to_low","low_to_high","mid"]},"minItems":1,"uniqueItems":true},"carry_position":{"type":"array","items":{"enum":["farmer","rack","suitcase","overhead","shoulder_yoke","elbow_crook","bear_hug"]},"minItems":1,"uniqueItems":true},"knee_position":{"type":"array","items":{"enum":["bent","straight","nearly_straight"]},"minItems":1,"uniqueItems":true},"lift_type":{"type":"array","items":{"enum":["clean","clean_and_jerk","snatch","clean_pull","snatch_pull","jerk","snatch_balance"]},"minItems":1,"uniqueItems":true},"load_attachment":{"type":"array","items":{"enum":["belt"]},"minItems":1,"uniqueItems":true},"load_mode":{"type":"array","items":{"enum":["added","assistance","band_assistance","band_resistance","jump_assistance"]},"minItems":1,"uniqueItems":true},"machine_path":{"type":"array","items":{"enum":["hack","horizontal","pendulum","sled","vertical"]},"minItems":1,"uniqueItems":true},"pull_path":{"type":"array","items":{"enum":["high","behind_neck","rear_delt"]},"minItems":1,"uniqueItems":true},"range":{"type":"array","items":{"enum":["from_rack","from_floor","to_bar","wall_limited","board_limited","overhead","pin_limited"]},"minItems":1,"uniqueItems":true},"sled_action":{"type":"array","items":{"enum":["pull","push"]},"minItems":1,"uniqueItems":true},"stance":{"type":"array","items":{"enum":["conventional","sumo","wide","kickstand"]},"minItems":1,"uniqueItems":true},"step_direction":{"type":"array","items":{"enum":["forward","lateral","reverse","walking","cross_back"]},"minItems":1,"uniqueItems":true},"trunk_action":{"type":"array","items":{"enum":["pelvic_curl","upper_body_curl","rotation"]},"minItems":1,"uniqueItems":true},"wrist_action":{"type":"array","items":{"enum":["extension","flexion"]},"minItems":1,"uniqueItems":true},"contraction":{"type":"array","items":{"enum":["eccentric_only","isometric"]},"minItems":1,"uniqueItems":true},"squat_style":{"type":"array","items":{"enum":["pistol","sissy","cossack"]},"minItems":1,"uniqueItems":true},"burpee_style":{"type":"array","items":{"enum":["push_up_jump","step_back"]},"minItems":1,"uniqueItems":true},"hip_setup":{"type":"array","items":{"enum":["ninety_ninety","figure_four","butterfly","knee_to_chest","pigeon"]},"minItems":1,"uniqueItems":true},"alternation":{"type":"array","items":{"enum":["alternating"]},"minItems":1,"uniqueItems":true},"plank_action":{"type":"array","items":{"enum":["body_saw","jumping_feet_apart","forearm_to_hand","hip_lower_raise"]},"minItems":1,"uniqueItems":true},"hip_action":{"type":"array","items":{"enum":["internal_rotation","circumduction","open_close_rotation"]},"minItems":1,"uniqueItems":true},"rope_action":{"type":"array","items":{"enum":["alternating_waves","simultaneous_slam"]},"minItems":1,"uniqueItems":true},"ergometer_action":{"type":"array","items":{"enum":["double_pole","hand_crank","hand_foot_cycle","alternating_pole"]},"minItems":1,"uniqueItems":true},"forearm_action":{"type":"array","items":{"enum":["pronation","supination"]},"minItems":1,"uniqueItems":true},"trunk_position":{"type":"array","items":{"enum":["bent_over"]},"minItems":1,"uniqueItems":true},"row_start":{"type":"array","items":{"enum":["from_floor"]},"minItems":1,"uniqueItems":true},"press_action":{"type":"array","items":{"enum":["squeeze_forward","bent_press"]},"minItems":1,"uniqueItems":true},"elbow_path":{"type":"array","items":{"enum":["lateral","forward_outward"]},"minItems":1,"uniqueItems":true},"press_start":{"type":"array","items":{"enum":["behind_neck","front_rack"]},"minItems":1,"uniqueItems":true},"landing":{"type":"array","items":{"enum":["unilateral","bilateral"]},"minItems":1,"uniqueItems":true},"jump_action":{"type":"array","items":{"enum":["drop","knee_tuck","squat","split_switch","drop_rebound","pogo_rebound"]},"minItems":1,"uniqueItems":true},"hand_action":{"type":"array","items":{"enum":["finger_flexion"]},"minItems":1,"uniqueItems":true},"pull_style":{"type":"array","items":{"enum":["strict","kipping"]},"minItems":1,"uniqueItems":true},"contact":{"type":"array","items":{"enum":["chest_to_bar"]},"minItems":1,"uniqueItems":true},"rope_passes":{"type":"array","items":{"enum":["double"]},"minItems":1,"uniqueItems":true},"transfer_path":{"type":"array","items":{"enum":["around_legs","around_waist"]},"minItems":1,"uniqueItems":true},"cable_height":{"type":"array","items":{"enum":["eye_level"]},"minItems":1,"uniqueItems":true},"rotation_path":{"type":"array","items":{"enum":["leg_sweep","shoulder_rotation_only"]},"minItems":1,"uniqueItems":true},"load_destination":{"type":"array","items":{"enum":["platform","shoulder"]},"minItems":1,"uniqueItems":true},"band_anchor":{"type":"array","items":{"enum":["external_front"]},"minItems":1,"uniqueItems":true},"hold_action":{"type":"array","items":{"enum":["rocking"]},"minItems":1,"uniqueItems":true},"throw_path":{"type":"array","items":{"enum":["rotational","chest_forward","overhead_forward","overhead_backward"]},"minItems":1,"uniqueItems":true},"jump_direction":{"type":"array","items":{"enum":["lateral","vertical"]},"minItems":1,"uniqueItems":true},"pause_position":{"type":"array","items":{"enum":["above_chest"]},"minItems":1,"uniqueItems":true},"push_up_style":{"type":"array","items":{"enum":["plyometric","typewriter","hand_release"]},"minItems":1,"uniqueItems":true},"lift_start":{"type":"array","items":{"enum":["floor","hang","tall_pull_under","blocks"]},"minItems":1,"uniqueItems":true},"catch_depth":{"type":"array","items":{"enum":["power","squat"]},"minItems":1,"uniqueItems":true},"catch_stance":{"type":"array","items":{"enum":["parallel","split"]},"minItems":1,"uniqueItems":true},"implement_count":{"type":"array","items":{"enum":["two","one"]},"minItems":1,"uniqueItems":true},"pull_action":{"type":"array","items":{"enum":["hip_driven"]},"minItems":1,"uniqueItems":true},"leg_position":{"type":"array","items":{"enum":["l_hold"]},"minItems":1,"uniqueItems":true},"travel_direction":{"type":"array","items":{"enum":["backward","lateral"]},"minItems":1,"uniqueItems":true},"running_path":{"type":"array","items":{"enum":["shuttle"]},"minItems":1,"uniqueItems":true},"raise_plane":{"type":"array","items":{"enum":["scapular"]},"minItems":1,"uniqueItems":true},"suspension_contact":{"type":"array","items":{"enum":["hands","feet","heels"]},"minItems":1,"uniqueItems":true},"press_sequence":{"type":"array","items":{"enum":["pull_rotate_overhead"]},"minItems":1,"uniqueItems":true},"arm_laterality":{"type":"array","items":{"enum":["unilateral"]},"minItems":1,"uniqueItems":true},"upper_arm_position":{"type":"array","items":{"enum":["horizontal"]},"minItems":1,"uniqueItems":true},"elbow_position":{"type":"array","items":{"enum":["bent"]},"minItems":1,"uniqueItems":true},"leg_support":{"type":"array","items":{"enum":["extended_off_floor"]},"minItems":1,"uniqueItems":true},"implement_orientation":{"type":"array","items":{"enum":["bottoms_up"]},"minItems":1,"uniqueItems":true},"body_orientation":{"type":"array","items":{"enum":["face_up_horizontal","face_down_horizontal"]},"minItems":1,"uniqueItems":true},"body_shape":{"type":"array","items":{"enum":["straight"]},"minItems":1,"uniqueItems":true},"swim_stroke":{"type":"array","items":{"enum":["front_crawl","backstroke","breaststroke","butterfly"]},"minItems":1,"uniqueItems":true}},"required":[],"minProperties":1},"selector":{"type":"object","additionalProperties":false,"properties":{"family_ids":{"type":"array","items":{"$ref":"#/$defs/uuid"},"minItems":1,"uniqueItems":true},"equipment_kinds":{"type":"array","items":{"$ref":"#/$defs/equipment_kind"},"minItems":1,"uniqueItems":true},"facets":{"$ref":"#/$defs/selector_facets"},"excluded_facets":{"$ref":"#/$defs/selector_facets"}},"required":[],"minProperties":1},"target":{"type":"object","additionalProperties":false,"properties":{"kind":{"enum":["family","variant","collection"]},"id":{"$ref":"#/$defs/uuid"}},"required":["kind","id"]},"label":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/label_id"},"locale":{"enum":["en","it"]},"text":{"type":"string","minLength":1,"maxLength":200},"target":{"$ref":"#/$defs/target"},"selector":{"$ref":"#/$defs/selector"},"qualifier":{"type":"boolean"}},"required":["id","locale","text","target"]},"family":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/uuid"},"key":{"$ref":"#/$defs/key"},"names":{"$ref":"#/$defs/names"}},"required":["id","key","names"]},"variant":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/uuid"},"key":{"$ref":"#/$defs/key"},"family_id":{"$ref":"#/$defs/uuid"},"revision":{"$ref":"#/$defs/positive_revision"},"names":{"$ref":"#/$defs/names"},"equipment_kind":{"$ref":"#/$defs/equipment_kind"},"facets":{"$ref":"#/$defs/facets"},"measurement_profile":{"enum":["load_reps","distance_duration","distance_duration_load","duration_distance_optional","duration_load_optional","duration_reps_optional","reps_distance_optional","reps_duration_optional_load"]}},"required":["id","key","family_id","revision","names","equipment_kind","facets","measurement_profile"]},"collection":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/uuid"},"key":{"$ref":"#/$defs/key"},"names":{"$ref":"#/$defs/names"},"selector":{"$ref":"#/$defs/selector"}},"required":["id","key","names","selector"]},"anatomy_node":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/key"},"parent_id":{"anyOf":[{"$ref":"#/$defs/key"},{"type":"null"}]},"kind":{"enum":["group","muscle","muscle_region"]},"names":{"$ref":"#/$defs/names"}},"required":["id","parent_id","kind","names"]},"muscle_bundle_ref":{"type":"object","additionalProperties":false,"properties":{"namespace":{"const":"alkion.exercise-catalog"},"revision":{"$ref":"#/$defs/muscle_id"},"sha256":{"$ref":"#/$defs/sha256"}},"required":["namespace","revision","sha256"]},"catalog":{"type":"object","additionalProperties":false,"properties":{"format":{"const":"alkion-public-exercise-catalog"},"schema_version":{"const":1},"catalog_revision":{"$ref":"#/$defs/revision"},"search_revision":{"$ref":"#/$defs/revision"},"anatomy_revision":{"$ref":"#/$defs/revision"},"equipment_kinds":{"type":"array","items":{"$ref":"#/$defs/equipment_kind"},"minItems":1,"uniqueItems":true},"facet_vocabulary":{"$ref":"#/$defs/facet_vocabulary"},"measurement_profiles":{"type":"array","items":{"$ref":"#/$defs/measurement_profile"},"minItems":1},"families":{"type":"array","items":{"$ref":"#/$defs/family"},"minItems":1},"variants":{"type":"array","items":{"$ref":"#/$defs/variant"},"minItems":1},"collections":{"type":"array","items":{"$ref":"#/$defs/collection"},"minItems":0},"aliases":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0},"scoped_terms":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0},"abbreviations":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0},"anatomy_nodes":{"type":"array","items":{"$ref":"#/$defs/anatomy_node"},"minItems":0},"muscle_bundle_ref":{"$ref":"#/$defs/muscle_bundle_ref"}},"required":["format","schema_version","catalog_revision","search_revision","anatomy_revision","equipment_kinds","facet_vocabulary","measurement_profiles","families","variants","collections","aliases","scoped_terms","abbreviations","anatomy_nodes","muscle_bundle_ref"]}}}''';

/// `urn:alkion:public-muscle-bundle:schema:1`.
const publicMuscleSchemaJson =
    r'''{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"urn:alkion:public-muscle-bundle:schema:1","title":"Alkion public muscle projection v1","description":"Closed allowlist (contract C1): coverage, roles, anatomy, scope binding, lineage and structured citations only. No free text, actors, search logs, legacy evidence, review rationale or percentages.","$ref":"#/$defs/bundle","$defs":{"id":{"type":"string","pattern":"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$"},"key":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[a-z][a-z0-9_]*$"},"uuid":{"type":"string","pattern":"^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"},"sha256":{"type":"string","pattern":"^[0-9a-f]{64}$"},"revision":{"type":"integer","minimum":1},"url":{"type":"string","minLength":10,"maxLength":2000,"format":"uri","pattern":"^https://[^\\s]+$"},"names":{"type":"object","additionalProperties":false,"properties":{"en":{"type":"string","minLength":1,"maxLength":200},"it":{"type":"string","minLength":1,"maxLength":200}},"required":["en","it"]},"kind":{"enum":["strength","stretch_target","mobility_target","conditioning_participation"]},"role":{"anyOf":[{"enum":["primary","secondary","stabilizer"]},{"type":"null"}]},"action":{"type":"string","minLength":1,"maxLength":200,"pattern":"^[a-z][a-z0-9_ /-]*$"},"access":{"enum":["accessible","blocked","missing","error"]},"scope_ref":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"revision":{"$ref":"#/$defs/revision"},"sha256":{"$ref":"#/$defs/sha256"}},"required":["id","revision","sha256"]},"anatomy_node":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/key"},"parent_id":{"anyOf":[{"$ref":"#/$defs/key"},{"type":"null"}]},"kind":{"enum":["group","muscle","muscle_region"]},"names":{"$ref":"#/$defs/names"}},"required":["id","parent_id","kind","names"]},"region":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/key"},"names":{"$ref":"#/$defs/names"},"view":{"enum":["front","back"]},"side_scope":{"enum":["combined","left","right"]}},"required":["id","names","view","side_scope"]},"mapping":{"type":"object","additionalProperties":false,"properties":{"anatomy_node_id":{"$ref":"#/$defs/key"},"render_region_ids":{"type":"array","items":{"$ref":"#/$defs/key"},"minItems":1,"uniqueItems":true}},"required":["anatomy_node_id","render_region_ids"]},"source":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"url":{"$ref":"#/$defs/url"},"title":{"type":"string","minLength":1,"maxLength":300},"publisher_id":{"$ref":"#/$defs/id"},"publication_status":{"enum":["current","retracted","withdrawn","unverified"]},"source_kind":{"enum":["official_reference","research_publication","anatomy_reference","equipment_manual"]},"doi":{"type":"string","maxLength":200,"pattern":"^10\\.[0-9]{4,9}/[^\\s]+$"},"year":{"type":"integer","minimum":1000}},"required":["id","url","title","publisher_id","publication_status","source_kind"]},"claim":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"source_id":{"$ref":"#/$defs/id"},"claim_kind":{"enum":["execution_relationship","execution_mechanics","anatomy_action","scope_exclusion"]},"variant_id":{"anyOf":[{"$ref":"#/$defs/uuid"},{"type":"null"}]},"variant_revision":{"anyOf":[{"$ref":"#/$defs/revision"},{"type":"null"}]},"execution_sha256":{"anyOf":[{"$ref":"#/$defs/sha256"},{"type":"null"}]},"anatomy_node_id":{"anyOf":[{"$ref":"#/$defs/key"},{"type":"null"}]},"kind":{"anyOf":[{"$ref":"#/$defs/kind"},{"type":"null"}]},"role":{"$ref":"#/$defs/role"},"action":{"$ref":"#/$defs/action"},"granularity":{"enum":["group","muscle","muscle_region","movement_only"]},"exact_setup_match":{"type":"boolean"},"support_status":{"enum":["supports","contradicts","rejected","unverified"]},"access_result":{"$ref":"#/$defs/access"}},"required":["id","source_id","claim_kind","variant_id","variant_revision","execution_sha256","anatomy_node_id","kind","role","action","granularity","exact_setup_match","support_status","access_result"]},"relationship":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"cell_id":{"$ref":"#/$defs/id"},"anatomy_node_id":{"$ref":"#/$defs/key"},"kind":{"$ref":"#/$defs/kind"},"role":{"$ref":"#/$defs/role"},"confidence":{"enum":["unassessed","low","moderate","high"]},"evidence_basis":{"enum":["direct","biomechanical_inference"]},"claim_ids":{"type":"array","items":{"$ref":"#/$defs/id"},"minItems":1,"uniqueItems":true}},"required":["id","cell_id","anatomy_node_id","kind","role","confidence","evidence_basis","claim_ids"]},"profile":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"revision":{"$ref":"#/$defs/revision"},"variant_id":{"$ref":"#/$defs/uuid"},"variant_revision":{"$ref":"#/$defs/revision"},"execution_sha256":{"$ref":"#/$defs/sha256"},"scope_ref":{"$ref":"#/$defs/scope_ref"},"assessment_id":{"$ref":"#/$defs/id"},"coverage":{"enum":["unknown","partial","complete"]},"side_scope":{"enum":["unspecified","bilateral","left","right"]},"relationships":{"type":"array","items":{"$ref":"#/$defs/relationship"},"minItems":0}},"required":["id","revision","variant_id","variant_revision","execution_sha256","scope_ref","assessment_id","coverage","side_scope","relationships"],"allOf":[{"if":{"properties":{"coverage":{"const":"unknown"}}},"then":{"properties":{"relationships":{"maxItems":0}}}},{"if":{"properties":{"coverage":{"enum":["partial","complete"]}}},"then":{"properties":{"relationships":{"minItems":1}}}}]},"assessment":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"variant_id":{"$ref":"#/$defs/uuid"},"variant_revision":{"$ref":"#/$defs/revision"},"execution_sha256":{"$ref":"#/$defs/sha256"},"profile_id":{"$ref":"#/$defs/id"},"profile_revision":{"$ref":"#/$defs/revision"},"profile_sha256":{"$ref":"#/$defs/sha256"},"catalog_revision":{"$ref":"#/$defs/id"},"execution_catalog_sha256":{"$ref":"#/$defs/sha256"},"anatomy_revision":{"$ref":"#/$defs/id"},"scope_ref":{"$ref":"#/$defs/scope_ref"},"assessment_status":{"enum":["pending","assessed"]}},"required":["id","variant_id","variant_revision","execution_sha256","profile_id","profile_revision","profile_sha256","catalog_revision","execution_catalog_sha256","anatomy_revision","scope_ref","assessment_status"]},"bundle":{"type":"object","additionalProperties":false,"properties":{"format":{"const":"alkion-public-muscle-bundle"},"schema_version":{"const":1},"namespace":{"const":"alkion.exercise-catalog"},"revision":{"$ref":"#/$defs/id"},"catalog_binding":{"type":"object","additionalProperties":false,"properties":{"catalog_namespace":{"const":"alkion-exercises"},"catalog_revision":{"$ref":"#/$defs/id"},"execution_catalog_sha256":{"$ref":"#/$defs/sha256"}},"required":["catalog_namespace","catalog_revision","execution_catalog_sha256"]},"scope_registry_ref":{"type":"object","additionalProperties":false,"properties":{"revision":{"$ref":"#/$defs/id"},"sha256":{"$ref":"#/$defs/sha256"}},"required":["revision","sha256"]},"anatomy":{"type":"object","additionalProperties":false,"properties":{"revision":{"$ref":"#/$defs/id"},"nodes":{"type":"array","items":{"$ref":"#/$defs/anatomy_node"},"minItems":1}},"required":["revision","nodes"]},"semantic_map":{"type":"object","additionalProperties":false,"properties":{"revision":{"$ref":"#/$defs/id"},"regions":{"type":"array","items":{"$ref":"#/$defs/region"},"minItems":0},"mappings":{"type":"array","items":{"$ref":"#/$defs/mapping"},"minItems":0}},"required":["revision","regions","mappings"]},"sources":{"type":"array","items":{"$ref":"#/$defs/source"},"minItems":0},"claims":{"type":"array","items":{"$ref":"#/$defs/claim"},"minItems":0},"profiles":{"type":"array","items":{"$ref":"#/$defs/profile"},"minItems":1},"assessments":{"type":"array","items":{"$ref":"#/$defs/assessment"},"minItems":1}},"required":["format","schema_version","namespace","revision","catalog_binding","scope_registry_ref","anatomy","semantic_map","sources","claims","profiles","assessments"]}}}''';

/// `urn:alkion:public-muscle-scope-registry:schema:1`.
const publicScopeRegistrySchemaJson =
    r'''{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"urn:alkion:public-muscle-scope-registry:schema:1","title":"Alkion public muscle scope registry v1","description":"Closed allowlist (contract C1). No declaring agent ids. rationale and exclusions are optional and ship only after the public free-text screen.","$ref":"#/$defs/scope_registry","$defs":{"id":{"type":"string","pattern":"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$"},"key":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[a-z][a-z0-9_]*$"},"uuid":{"type":"string","pattern":"^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"},"sha256":{"type":"string","pattern":"^[0-9a-f]{64}$"},"revision":{"type":"integer","minimum":1},"timestamp":{"type":"string","pattern":"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$","format":"date-time"},"kind":{"enum":["strength","stretch_target","mobility_target","conditioning_participation"]},"role":{"anyOf":[{"enum":["primary","secondary","stabilizer"]},{"type":"null"}]},"action":{"type":"string","minLength":1,"maxLength":200,"pattern":"^[a-z][a-z0-9_ /-]*$"},"text":{"type":"string","minLength":1,"maxLength":2000},"cell":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"anatomy_node_id":{"$ref":"#/$defs/key"},"kind":{"$ref":"#/$defs/kind"},"role":{"$ref":"#/$defs/role"},"action":{"$ref":"#/$defs/action"}},"required":["id","anatomy_node_id","kind","role","action"]},"execution_binding":{"type":"object","additionalProperties":false,"properties":{"variant_id":{"$ref":"#/$defs/uuid"},"variant_revision":{"$ref":"#/$defs/revision"},"execution_sha256":{"$ref":"#/$defs/sha256"}},"required":["variant_id","variant_revision","execution_sha256"]},"scope":{"type":"object","additionalProperties":false,"properties":{"id":{"$ref":"#/$defs/id"},"revision":{"$ref":"#/$defs/revision"},"anatomy_revision":{"$ref":"#/$defs/id"},"declared_on":{"$ref":"#/$defs/timestamp"},"applicable_actions":{"type":"array","items":{"$ref":"#/$defs/action"},"minItems":1,"uniqueItems":true},"cells":{"type":"array","items":{"$ref":"#/$defs/cell"},"minItems":1},"execution_bindings":{"type":"array","items":{"$ref":"#/$defs/execution_binding"},"minItems":1},"rationale":{"$ref":"#/$defs/text"},"exclusions":{"type":"array","items":{"$ref":"#/$defs/text"},"minItems":0}},"required":["id","revision","anatomy_revision","declared_on","applicable_actions","cells","execution_bindings"]},"scope_registry":{"type":"object","additionalProperties":false,"properties":{"format":{"const":"alkion-public-muscle-scope-registry"},"schema_version":{"const":1},"revision":{"$ref":"#/$defs/id"},"scopes":{"type":"array","items":{"$ref":"#/$defs/scope"},"minItems":1}},"required":["format","schema_version","revision","scopes"]}}}''';

/// `urn:alkion:public-catalog-browse:schema:1`.
const publicBrowseSchemaJson =
    r'''{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"urn:alkion:public-catalog-browse:schema:1","title":"Alkion public browse classification v1","description":"The existing alkion-catalog-browse shape (en, it, de, es), closed. projection_sha256 binds the public catalog file bytes; source_sha256 binds the source catalog the projection was made from, recorded in the manifest source_artifacts.","$ref":"#/$defs/browse","$defs":{"sha256":{"type":"string","pattern":"^[0-9a-f]{64}$"},"uuid":{"type":"string","pattern":"^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"},"revision":{"type":"integer","minimum":1},"catalog_revision":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[A-Za-z0-9][A-Za-z0-9._-]*$"},"classification_revision":{"type":"string","pattern":"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$"},"group_key":{"enum":["chest","back","shoulders","biceps","triceps","forearms","quads","hamstrings","glutes","calves","core","adductors","abductors","mobility","conditioning","whole_body"]},"label":{"type":"string","minLength":1,"maxLength":200,"pattern":"[^\\s]"},"group_names":{"type":"object","additionalProperties":false,"properties":{"en":{"$ref":"#/$defs/label"},"it":{"$ref":"#/$defs/label"},"de":{"$ref":"#/$defs/label"},"es":{"$ref":"#/$defs/label"}},"required":["en","it","de","es"]},"group_synonyms":{"type":"object","additionalProperties":false,"properties":{"en":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0,"uniqueItems":true},"it":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0,"uniqueItems":true},"de":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0,"uniqueItems":true},"es":{"type":"array","items":{"$ref":"#/$defs/label"},"minItems":0,"uniqueItems":true}},"required":["en","it","de","es"]},"group":{"type":"object","additionalProperties":false,"properties":{"key":{"$ref":"#/$defs/group_key"},"kind":{"enum":["muscle","activity"]},"names":{"$ref":"#/$defs/group_names"},"synonyms":{"$ref":"#/$defs/group_synonyms"}},"required":["key","kind","names","synonyms"],"allOf":[{"if":{"properties":{"kind":{"const":"muscle"}}},"then":{"properties":{"key":{"enum":["chest","back","shoulders","biceps","triceps","forearms","quads","hamstrings","glutes","calves","core","adductors","abductors"]}}}},{"if":{"properties":{"kind":{"const":"activity"}}},"then":{"properties":{"key":{"enum":["mobility","conditioning","whole_body"]}}}}]},"variant":{"type":"object","additionalProperties":false,"properties":{"variant_id":{"$ref":"#/$defs/uuid"},"variant_revision":{"$ref":"#/$defs/revision"},"status":{"enum":["reviewed","unresolved"]},"target_groups":{"type":"array","items":{"$ref":"#/$defs/group_key"},"minItems":0,"uniqueItems":true},"secondary_groups":{"type":"array","items":{"$ref":"#/$defs/group_key"},"minItems":0,"uniqueItems":true},"activity_groups":{"type":"array","items":{"$ref":"#/$defs/group_key"},"minItems":0,"uniqueItems":true}},"required":["variant_id","variant_revision","status","target_groups","secondary_groups","activity_groups"]},"browse":{"type":"object","additionalProperties":false,"properties":{"format":{"const":"alkion-catalog-browse"},"schema_version":{"const":1},"classification_revision":{"$ref":"#/$defs/classification_revision"},"source_sha256":{"$ref":"#/$defs/sha256"},"catalog_revision":{"$ref":"#/$defs/catalog_revision"},"projection_sha256":{"$ref":"#/$defs/sha256"},"groups":{"type":"array","items":{"$ref":"#/$defs/group"},"minItems":1},"variants":{"type":"array","items":{"$ref":"#/$defs/variant"},"minItems":1}},"required":["format","schema_version","classification_revision","source_sha256","catalog_revision","projection_sha256","groups","variants"]}}}''';

/// `urn:alkion:public-catalog-manifest:schema:1`.
const publicManifestSchemaJson =
    r'''{"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"urn:alkion:public-catalog-manifest:schema:1","title":"Alkion public catalog manifest alkion-public-catalog-manifest/1","description":"Closed. Readers refuse any other format or schema_version, unlisted files and digest mismatches. export_digest is SHA-256 over the sha256sum-style lines of the listed files in path order (README).","$ref":"#/$defs/manifest","$defs":{"sha256":{"type":"string","pattern":"^[0-9a-f]{64}$"},"muscle_id":{"type":"string","pattern":"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$"},"catalog_revision":{"type":"string","minLength":1,"maxLength":100,"pattern":"^[A-Za-z0-9][A-Za-z0-9._-]*$"},"path":{"type":"string","minLength":1,"maxLength":200,"pattern":"^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*$"},"count":{"type":"integer","minimum":0},"status_counts":{"type":"object","additionalProperties":false,"properties":{"unreviewed":{"$ref":"#/$defs/count"},"reviewed":{"$ref":"#/$defs/count"}},"required":["unreviewed","reviewed"]},"file":{"type":"object","additionalProperties":false,"properties":{"path":{"$ref":"#/$defs/path"},"sha256":{"$ref":"#/$defs/sha256"}},"required":["path","sha256"]},"manifest":{"type":"object","additionalProperties":false,"properties":{"format":{"const":"alkion-public-catalog-manifest"},"schema_version":{"const":1},"licence":{"const":"CC-BY-SA-4.0"},"catalog_revision":{"$ref":"#/$defs/catalog_revision"},"search_revision":{"$ref":"#/$defs/catalog_revision"},"execution_catalog_sha256":{"$ref":"#/$defs/sha256"},"muscle_bundle_ref":{"type":"object","additionalProperties":false,"properties":{"namespace":{"const":"alkion.exercise-catalog"},"revision":{"$ref":"#/$defs/muscle_id"},"sha256":{"$ref":"#/$defs/sha256"}},"required":["namespace","revision","sha256"]},"scope_registry_ref":{"type":"object","additionalProperties":false,"properties":{"revision":{"$ref":"#/$defs/muscle_id"},"sha256":{"$ref":"#/$defs/sha256"}},"required":["revision","sha256"]},"browse_classification_revision":{"$ref":"#/$defs/muscle_id"},"source_artifacts":{"type":"object","additionalProperties":false,"properties":{"catalog_sha256":{"$ref":"#/$defs/sha256"},"muscle_bundle_sha256":{"$ref":"#/$defs/sha256"},"scope_registry_sha256":{"$ref":"#/$defs/sha256"},"browse_classification_sha256":{"$ref":"#/$defs/sha256"}},"required":["catalog_sha256","muscle_bundle_sha256","scope_registry_sha256","browse_classification_sha256"]},"counts":{"type":"object","additionalProperties":false,"properties":{"families":{"$ref":"#/$defs/count"},"variants":{"$ref":"#/$defs/count"},"collections":{"$ref":"#/$defs/count"},"aliases":{"$ref":"#/$defs/count"},"scoped_terms":{"$ref":"#/$defs/count"},"abbreviations":{"$ref":"#/$defs/count"},"measurement_profiles":{"$ref":"#/$defs/count"},"anatomy_nodes":{"$ref":"#/$defs/count"},"muscle_anatomy_nodes":{"$ref":"#/$defs/count"},"semantic_mappings":{"$ref":"#/$defs/count"},"profiles":{"$ref":"#/$defs/count"},"relationships":{"$ref":"#/$defs/count"},"claims":{"$ref":"#/$defs/count"},"sources":{"$ref":"#/$defs/count"},"scopes":{"$ref":"#/$defs/count"},"browse_groups":{"$ref":"#/$defs/count"}},"required":["families","variants","collections","aliases","scoped_terms","abbreviations","measurement_profiles","anatomy_nodes","muscle_anatomy_nodes","semantic_mappings","profiles","relationships","claims","sources","scopes","browse_groups"]},"editorial_status":{"type":"object","additionalProperties":false,"properties":{"families":{"$ref":"#/$defs/status_counts"},"variants":{"$ref":"#/$defs/status_counts"},"collections":{"$ref":"#/$defs/status_counts"},"aliases":{"$ref":"#/$defs/status_counts"},"scoped_terms":{"$ref":"#/$defs/status_counts"},"abbreviations":{"$ref":"#/$defs/status_counts"},"anatomy_nodes":{"$ref":"#/$defs/status_counts"},"muscle_anatomy_nodes":{"$ref":"#/$defs/status_counts"},"semantic_mappings":{"$ref":"#/$defs/status_counts"},"profiles":{"$ref":"#/$defs/status_counts"}},"required":["families","variants","collections","aliases","scoped_terms","abbreviations","anatomy_nodes","muscle_anatomy_nodes","semantic_mappings","profiles"]},"files":{"type":"array","items":{"$ref":"#/$defs/file"},"minItems":4,"uniqueItems":true},"export_digest":{"$ref":"#/$defs/sha256"}},"required":["format","schema_version","licence","catalog_revision","search_revision","execution_catalog_sha256","muscle_bundle_ref","scope_registry_ref","browse_classification_revision","source_artifacts","counts","editorial_status","files","export_digest"]}}}''';

/// Offline validator for the JSON Schema 2020-12 keywords the embedded public
/// schemas use. It fetches nothing: only local `#/...` references resolve.
/// A schema that uses any other keyword, format or type is refused when it is
/// first used, so an unimplemented rule can never pass silently.
final class CatalogJsonSchema {
  CatalogJsonSchema._(this.root) {
    _checkSchema(root, '#');
  }

  /// Parses and checks [text]; throws [CatalogFormatException] when the schema
  /// uses anything this validator does not implement.
  factory CatalogJsonSchema.parse(String text) {
    final root = jsonDecode(text);
    if (root is! Map<String, dynamic>) {
      throw const CatalogFormatException('Unsupported schema');
    }
    return CatalogJsonSchema._(root);
  }

  final Map<String, dynamic> root;
  final _nodes = <String, dynamic>{};
  final _patterns = <String, RegExp>{};

  static const _annotations = {r'$schema', r'$id', 'title', 'description'};
  static const _keywords = {
    r'$defs',
    r'$ref',
    'type',
    'const',
    'enum',
    'anyOf',
    'allOf',
    'if',
    'then',
    'else',
    'properties',
    'required',
    'additionalProperties',
    'minProperties',
    'items',
    'minItems',
    'maxItems',
    'uniqueItems',
    'minLength',
    'maxLength',
    'pattern',
    'format',
    'minimum',
  };
  static const _types = {
    'object',
    'array',
    'string',
    'integer',
    'number',
    'boolean',
    'null',
  };
  static const _formats = {'date', 'date-time', 'uri'};

  String get id => root[r'$id'] as String? ?? '';

  /// Throws [CatalogFormatException] unless [value] satisfies the schema at
  /// [pointer] (a local JSON pointer such as `#/$defs/profile`).
  void validate(dynamic value, {String pointer = '#'}) {
    if (!accepts(value, pointer: pointer)) {
      throw CatalogFormatException('Invalid public schema: $pointer');
    }
  }

  bool accepts(dynamic value, {String pointer = '#'}) =>
      _check(value, _node(pointer));

  dynamic _node(String pointer) => _nodes.putIfAbsent(pointer, () {
    if (pointer != '#' && !pointer.startsWith('#/')) {
      throw const CatalogFormatException('Unsupported schema reference');
    }
    dynamic node = root;
    if (pointer.length > 1) {
      for (final raw in pointer.substring(2).split('/')) {
        final key = raw.replaceAll('~1', '/').replaceAll('~0', '~');
        if (node is! Map || !node.containsKey(key)) {
          throw const CatalogFormatException('Unresolved schema reference');
        }
        node = node[key];
      }
    }
    if (node is! bool && node is! Map<String, dynamic>) {
      throw const CatalogFormatException('Unsupported schema reference');
    }
    return node;
  });

  RegExp _pattern(String source) =>
      _patterns.putIfAbsent(source, () => RegExp(source));

  void _checkSchema(dynamic node, String at) {
    Never fail() =>
        throw CatalogFormatException('Unsupported schema keyword: $at');
    if (node is bool) return;
    if (node is! Map<String, dynamic>) fail();
    for (final entry in node.entries) {
      final key = entry.key, value = entry.value, here = '$at/$key';
      if (_annotations.contains(key)) continue;
      if (!_keywords.contains(key)) fail();
      switch (key) {
        case r'$defs' || 'properties':
          if (value is! Map<String, dynamic>) fail();
          for (final child in value.entries) {
            _checkSchema(child.value, '$here/${child.key}');
          }
        case 'items' || 'additionalProperties' || 'if' || 'then' || 'else':
          _checkSchema(value, here);
        case 'anyOf' || 'allOf':
          if (value is! List || value.isEmpty) fail();
          for (final (i, child) in value.indexed) {
            _checkSchema(child, '$here/$i');
          }
        case r'$ref':
          if (value is! String) fail();
          _node(value);
        case 'type':
          final types = value is List ? value : [value];
          if (types.isEmpty || !types.every(_types.contains)) fail();
        case 'format':
          if (!_formats.contains(value)) fail();
        case 'pattern':
          if (value is! String) fail();
          _pattern(value);
        case 'required':
          if (value is! List || !value.every((k) => k is String)) fail();
        case 'enum':
          if (value is! List) fail();
        case 'uniqueItems':
          if (value is! bool) fail();
        case 'minimum':
          if (value is! num) fail();
        case 'minProperties' ||
            'minItems' ||
            'maxItems' ||
            'minLength' ||
            'maxLength':
          if (value is! int || value < 0) fail();
        case 'const':
          break;
      }
    }
  }

  static bool _same(dynamic a, dynamic b) => a is Map || a is List
      ? catalogCanonicalJson(a) == catalogCanonicalJson(b)
      : a == b && (a is bool) == (b is bool);

  bool _check(dynamic v, dynamic s) {
    if (s is bool) return s;
    final schema = s as Map<String, dynamic>;
    final ref = schema[r'$ref'];
    if (ref != null && !_check(v, _node(ref as String))) return false;
    if (schema.containsKey('const') && !_same(v, schema['const'])) {
      return false;
    }
    final options = schema['enum'] as List?;
    if (options != null && !options.any((e) => _same(v, e))) return false;
    final anyOf = schema['anyOf'] as List?;
    if (anyOf != null && !anyOf.any((e) => _check(v, e))) return false;
    final allOf = schema['allOf'] as List?;
    if (allOf != null && !allOf.every((e) => _check(v, e))) return false;
    if (schema.containsKey('if')) {
      final branch = _check(v, schema['if']) ? schema['then'] : schema['else'];
      if (branch != null && !_check(v, branch)) return false;
    }
    final type = schema['type'];
    if (type != null &&
        !(type is List ? type : [type]).any((t) => _isType(v, t as String))) {
      return false;
    }
    if (v is Map) {
      final properties = schema['properties'] as Map<String, dynamic>?;
      final additional = schema['additionalProperties'];
      if (v.length < (schema['minProperties'] as int? ?? 0) ||
          (schema['required'] as List? ?? const []).any(
            (k) => !v.containsKey(k),
          )) {
        return false;
      }
      for (final entry in v.entries) {
        if (properties != null && properties.containsKey(entry.key)) {
          if (!_check(entry.value, properties[entry.key])) return false;
        } else if (additional != null && !_check(entry.value, additional)) {
          return false;
        }
      }
    }
    if (v is List) {
      if (v.length < (schema['minItems'] as int? ?? 0) ||
          v.length > (schema['maxItems'] as int? ?? v.length)) {
        return false;
      }
      if (schema['uniqueItems'] == true &&
          v.map(catalogCanonicalJson).toSet().length != v.length) {
        return false;
      }
      final items = schema['items'];
      if (items != null && !v.every((e) => _check(e, items))) return false;
    }
    if (v is String) {
      final length = v.runes.length;
      if (length < (schema['minLength'] as int? ?? 0) ||
          length > (schema['maxLength'] as int? ?? length)) {
        return false;
      }
      final pattern = schema['pattern'] as String?;
      if (pattern != null && !_pattern(pattern).hasMatch(v)) return false;
      final ok = switch (schema['format']) {
        null => true,
        'date' => _validDate(v),
        'date-time' => _validTimestamp(v),
        'uri' => Uri.tryParse(v)?.hasScheme ?? false,
        _ => false,
      };
      if (!ok) return false;
    }
    final minimum = schema['minimum'] as num?;
    if (minimum != null && v is num && v < minimum) return false;
    return true;
  }

  static bool _isType(dynamic v, String type) => switch (type) {
    'object' => v is Map<String, dynamic>,
    'array' => v is List,
    'string' => v is String,
    'integer' => v is int,
    'number' => v is num,
    'boolean' => v is bool,
    'null' => v == null,
    _ => false,
  };

  static bool _validDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final year = int.parse(value.substring(0, 4)),
        month = int.parse(value.substring(5, 7)),
        day = int.parse(value.substring(8, 10));
    final parsed = DateTime.utc(year, month, day);
    return year > 0 &&
        parsed.year == year &&
        parsed.month == month &&
        parsed.day == day;
  }

  static bool _validTimestamp(String value) =>
      RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$').hasMatch(value) &&
      _validDate(value.substring(0, 10)) &&
      int.parse(value.substring(11, 13)) < 24 &&
      int.parse(value.substring(14, 16)) < 60 &&
      int.parse(value.substring(17, 19)) < 60;
}

/// `alkion-public-exercise-catalog` 1 (`catalog.json`).
final publicCatalogSchema = CatalogJsonSchema.parse(publicCatalogSchemaJson);

/// `alkion-public-muscle-bundle` 1 (`muscles.json`).
final publicMuscleSchema = CatalogJsonSchema.parse(publicMuscleSchemaJson);

/// `alkion-public-muscle-scope-registry` 1 (`muscle-scopes.json`).
final publicScopeRegistrySchema = CatalogJsonSchema.parse(
  publicScopeRegistrySchemaJson,
);

/// `alkion-catalog-browse` 1 (`browse.json`).
final publicBrowseSchema = CatalogJsonSchema.parse(publicBrowseSchemaJson);

/// `alkion-public-catalog-manifest` 1 (`manifest.json`).
final publicManifestSchema = CatalogJsonSchema.parse(publicManifestSchemaJson);
