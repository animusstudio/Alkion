# Alkion development source manifest

Source of version 1.0. The final application ID is `com.animusbase.alkion`
(decided 2026-12-26). Version 1.0.0 is the first release; each release is the
owner's decision. The
[current licensing contract](licensing.md) covers new owner-controlled
software under AGPL-3.0-only, with retained legacy MIT and third-party/font
permissions, and the 453 exercise stills and 453 films under CC BY-NC-ND 4.0. The
exercise illustrations of earlier published versions stay under CC BY-SA 4.0 in
those versions. A publication snapshot
is being prepared after public base `9366452b51e8d9f43a96ed361241ba90337dbc33`;
original unpublished history must be preserved privately before local-main
replacement. Dated source/qualification SHAs below remain historical evidence,
not a promise of public ancestry.

Original tracked source is commit `6207987b7b480cc38be7c5f5ff947778405bbc5a`, app
tree `3a41573cf36ff939e97e1faeb5a11e20dbacc95d`. At the original T1, reuse of the
unpublished source was not permission to publish its full delta; publication on
`main` was decided later (2026-10-16), under the MIT terms then recorded. Legacy
server, PowerSync service, infra, API and publishing workflows were retired by
the [2026-10-20 source cleanup](legacy-retirement.md); historical source and exact
evidence remain reviewable. No ignored/untracked source configuration or
personal data was imported. The mechanical manifests below are unchanged.

## Reviewed mechanical package prefix manifest

Prepared before mutation and independently accepted for exactly 180 tracked Dart files. Only literal `package:workout_tracker/` → `package:alkion/` replacement is permitted in this additional scope. All other bytes remain unchanged. The original manifest SHA-256 is `b8c905cc0d3e7bab21a8a2ce31d91d3d1975f6e2082170d202620f12bb90e6ad`.

| Path | Original SHA-256 | Expected replacement SHA-256 |
| --- | --- | --- |
| `app/integration_test/capture_platform_test.dart` | `cda7c17fbcd170b034b50c7a50e1506a3a5d1cd53230a042dd6c60a63d8e4f66` | `82d5850a4db93381d399e6338034dacc1a66e4b5ee97bb7c9c397d4e29d1cba3` |
| `app/integration_test/capture_recovery_child.dart` | `c95b1cda6439989ba14629476e4b59f80d24fa578bcb1dc24edd639106a6127e` | `1ff857391f0150bc94a2d44c5b32c9ba254da8191a1e649eef53fc24a31faa1c` |
| `app/integration_test/capture_recovery_test.dart` | `c9e547a728912c24462e387a24e574667424b4884885d52c7a6c02fac89e3a18` | `d6214118ccde032d7b9be2700a445fab967b1c5d6b83eea73600ff06900f3063` |
| `app/integration_test/support/background_gate.dart` | `caeca9916dd100376be00c741bb6ab9d3c34c75dea2e7cf8f78bf4cc3e8af408` | `04a1869b8a4486b6e03a63d6b9f4179f4594448cb602a3dc034eb5316831ea26` |
| `app/integration_test/support/capture_installation.dart` | `924836728e8a883cecb8db83467295746f7dfe09ca8a6196659e6120e0bf0ac1` | `7dcec654b53ac1a4d8a4c458edb243fd5a0eae9717ecc29a9906778a29249ea1` |
| `app/integration_test/support/native_sync_fixture.dart` | `2db35c3f7903a40cae5f627f0a3c067d9109544d48eef0bcd834e5751fcca7ac` | `d41ff2ae46bfb166e3db5badd22e26053f828bd36ee2ba4cfa34cda0aaaf1c72` |
| `app/test/auth/auth_store_register_test.dart` | `036dd31e0bd6cda06d49bf3c2e0551b567f05e2a8577c183c0bb24ad475dd52b` | `86b3fc1c0d59b180566a2f7fb42a90a1c5772d25afeafbf6ded183002fc724cc` |
| `app/test/auth/auth_store_test.dart` | `31029e3e091dcc799f223cdc7d04e5c555fb9a1b2682c193a4dddff178f055b5` | `196cb21e818d9ebaa3b1b53f72d16c6f2397b1b60b096b60d3e209ade2637f63` |
| `app/test/capture/capture_artifact_test.dart` | `a006488b50f1db87d835a19602aac477a7966afaa4f680abf343c8e16a03ff23` | `aa447ad7ce8fb23a5cca1d0fea42a910b8602f27549919843f4f14c51c9f6cd9` |
| `app/test/capture/capture_coordinator_test.dart` | `305f58dad3f4f6f79173f7b1218115ff1efac4fe7a7724e824e00ec762e3be25` | `bfb4fb002a37f8030b0d601ae9465a0d547e2d4f4d94d5a8b9d9ce639704f6be` |
| `app/test/capture/capture_export_test.dart` | `3fbee1163db811ad2288bcee68035d916eebc7174bfc71323b066ca3aceed0dc` | `dc1d37e12abe1eb0e4b3cf9fc180d7861c0f9039df71d2c1475a0c95c8f4dd3a` |
| `app/test/capture/capture_journal_test.dart` | `84f232b9396b4ce1713d083e0ec1598e1b13d5094a6c3cde94e176f9adef6feb` | `20506c910150384757f4d3877c849e9600e220f5568b8a68daa9f2cb94857afb` |
| `app/test/capture/capture_profile_test.dart` | `20cc8ee39b4a2982c1e4c5f59e989c63a3ab9526278c1a4708e2f2043461eb6d` | `bc1e805cce1f7a34cbce764a649c9994bdb459761e7c76c0be7029c2e600c3eb` |
| `app/test/capture/capture_reader_test.dart` | `d6a945abd778bb9405c7512d75819b56362a9ab3be5603ee9bd3f943311cd190` | `aad64bafef5e6c248cdba566434cdb7f8b31ef34c698aaf1232a9f90c88c3cc6` |
| `app/test/capture/capture_transport_test.dart` | `22a35225c920f1fd830c735401e7fddf6adbed789b35dcf763a8b3f9844044c5` | `b76b976478e1d9f8190c980f8e033ab4f86e5b650ec1c8eae5ff682d408db369` |
| `app/test/capture/native_sync_quiescence_test.dart` | `f684a80d16d3f374abd4dc750a861e93bdb703c447ec6443b24034a644123703` | `b9530c45722bc9deb300e23e1312f0f2a2335cda343e2eaa372ff27c3371cfbc` |
| `app/test/capture/preference_gate_test.dart` | `c25907c249cd33047e022d6daef8a71b8474e0f71c5a51f12fc9cfc84133de05` | `21753c15be8a2af718110ad6cf5186c61b25ba8fae78e37fc753d66e11d22df3` |
| `app/test/capture/session_capture_hooks_test.dart` | `d2b24e973b2e2cf22577a49f7f9614da82622f8fc0c4350bd5d88b5508b3bb9e` | `d0a2b74375fef2e0d6b58608f5d21f3f8eb88b2077e22d934e95c1aff964e037` |
| `app/test/capture/source_write_gate_test.dart` | `bd1828d0c64d6f50ed9b390caedd318ffeb9db2ac1a354aca2b886a2b3687b51` | `d3ae443e6213140f66685acabb92cd89e8337b9bf5c5a8d6faad74810af7e7c9` |
| `app/test/capture/startup_inventory_test.dart` | `9b16464de4fcc8db942eb3490ddf1c77b90b3009a6b211303c715f053f6b7a97` | `9c8594b39b1c01bd4f2082a8713a8fc82605f86b34cc937098aa15dc221429bf` |
| `app/test/data/bodyweight_write_test.dart` | `1b3fdde7299130526579b75936a66ceb06b613e8a653642e6fccdbf325ff5e03` | `bd1f95fdc2301a618f6a6096448d28b4a9f4ba0d3bc62b26d9d1e98c1c96bb2b` |
| `app/test/data/catalog_seed_test.dart` | `694fb4aad85ba9366f2803b84ed659863c2071aad7917301eabdf2644718efca` | `2323f0a7c19e46ef11152d83a2adf7be28634e10aa1d75876d644feae9437536` |
| `app/test/data/day_template_bad_row_test.dart` | `7a670a32553d0a972d5b689ac06316f2b3d3e774aab6a9354a2dd99693fefe56` | `7936d573f598b77423a0895740a016a1720a814d79ff44b7745033ac48bccace` |
| `app/test/data/est1rm_test.dart` | `5cf4889137cc969c0ef06c186f637584dbf85e508b710c6e841c6db9d7a69fc0` | `38540ef08ee21b6f580a90c04cb0021bf3ea12cac1fc256cba552f05b2a13675` |
| `app/test/data/exercise_delete_test.dart` | `bb0063b7e8004d87d65c5a4154a76b0e6dbc750327ad845b46bfe6bb63d36562` | `eb025d49d801b4027dede858a4ad25fb2f901a5782b3c4b2434070625d4a561e` |
| `app/test/data/exercise_order_integration_test.dart` | `77a67066a7c899f80ea6661128215ae107bdc8876c7763c92a6f9cc5f2c26f0d` | `885ff32f1926e78b713d28458a561c1caf7e9cbec5da2b0a6df507f29a06eae0` |
| `app/test/data/history_stats_test.dart` | `beee4f403b1aed1b1b77936c55aa7b84a84714d10e57806a06db31be269e5280` | `4e75ec9f2d2452aa1e4583b88ca117d2cb141619c4a94f481b27574e0bc2373f` |
| `app/test/data/json_file_store_test.dart` | `6657327fb4d274110468939ea1d8121fd4c866316ca666e6bdb74b01a8d5fdfb` | `894bb4f9e2969e9704f4f3d83f5ed10584f01720692d038a76dd7a1620d28ff1` |
| `app/test/data/models_test.dart` | `86e89936618a90c64ef7c15181e1e8688756ebf923f6ee5eb61a328adf63f129` | `343cd094e90156cf6694318e5f15fa162489eab81feb1f1daafcd2067344356e` |
| `app/test/data/muscle_target_edit_test.dart` | `818c5d4a1e20fe4bd9209ff8289ad6802ae8b62a9ae4a31afad155b0e81a4653` | `1a471e46f50d04edd715bec761aa3c0916e4befa96357267c88359f6151759cd` |
| `app/test/data/muscles_l10n_test.dart` | `57cf760bf27c35721a96695f733dc37b31a215d57881b49691adb219cfc1b358` | `5db6d1457a02a6e82c48d1561b12cf78d03a5e59a741b236b4f5737836a5a858` |
| `app/test/data/muscles_test.dart` | `88fedafd0f0f1d4fc479a541e390d733c9b6c5c1109682283d53655035d051f4` | `0498a9c5c74f95753bfa48a0e57e617f0dbb7235cd1b53847a5772c05badb150` |
| `app/test/data/offline_create_integration_test.dart` | `00ea5bb3f34e6651a428276043298db82f994617ee99fb887056294ad73379b8` | `dca467c3c11a066677fab8e6cdb464f392ab3aec6ab887f830e5ec3f45ca94b8` |
| `app/test/data/plan_write_test.dart` | `20942384663968060b869dd3f95d18fbcdd401017ac8f476386e83b6313b6442` | `6367d5d370a4d3b48993f3a8c078e2d7269f069f141c8616b4c533f925b70976` |
| `app/test/data/re_listenable_test.dart` | `0069fb6fd9036223a677de670814177bd969350091c0fedc84c130a069bdd39b` | `b9cca647d3be9763b10c557efd06d78fe77af08a3c72f3fafe35113d116388ca` |
| `app/test/data/repo_relisten_integration_test.dart` | `c571650c62923a56821fa56243ef4527dc5f8dee21b4c3b38e57196f24b740a5` | `a1fb24fdf95f134b5f2325e6d2fee4440da64ca3fed0950942ce2b8dc16b0427` |
| `app/test/data/resolve_slot_test.dart` | `65c5bb138f56224bcb9d269a52f2a03a1012de020515522f5e2e77788dbf3a29` | `33807b3e0a12600398ef90c6d82b9b03ad18ea2c0facba2c44bba3fef7bc5dc5` |
| `app/test/data/resume_integration_test.dart` | `fd5016b1f0c267458c7707fc85d7b8924a494f30210eb6e91f3cb22ea5cec7a8` | `365e56004e854c3abeab99a9789a2678e1fe5f871ad403660004bb52143dde64` |
| `app/test/data/rir_range_test.dart` | `8bdf999ea8caf8cddcf0e886aab49ecd93c7049ec65d045fda29399344c33719` | `a8d1853c9d0a9b1d039ffe89dae2dfee72b7007f046e3dd73827bb363ce22e0a` |
| `app/test/data/rotation_test.dart` | `319873f7a14a1cbbf868d0c27a8d1572aa0d999c3f4e2415d08fc30acaf09451` | `4b858853d05ab46fb318084a04f9f6de3032adbe41e6148023d1ba04dca1598f` |
| `app/test/data/session_repository_edit_test.dart` | `e0e7b95866a3234e2cfe42ede61bca57f24d4a600c8647a4a4fc41b005ad02ad` | `7df2f117aae8dec63f99d6f16eaa7c067d7d740d357ff8c28404c0b4e0d1a4ce` |
| `app/test/data/session_writer_test.dart` | `5390d630151fe241e3b8e4536c2669a7343d2ff0c758b11909ef665816fbf5a3` | `a68db29a255a6e8176c6272a62af56da842584cc77404189af8f2413b39a9e77` |
| `app/test/data/session_writer_top_set_test.dart` | `90f667b55a646ba2532b24e229ec401159159491652e43708b09c48ca3ba0fb9` | `dbe958ddd24ddb94d951a5746fda1a080d82ab9c9bbce9f64da866dd6d99ac68` |
| `app/test/data/stats_repository_integration_test.dart` | `59714976dea57bf23e7ce7612f81421581962698a2a3d5f82f8f0d0b9e8bc7ad` | `11d153c9cef9adfe81e403c95dd2b4b06fc46935b4ba976d2af5e051e1ede4a2` |
| `app/test/data/template_absorb_test.dart` | `fcad2afbaf41c11fe43ff76d418850fc8206e523f9e19a456ee6cbd20341e6e4` | `3387b4d2ce61fbc7598ce6a8b4f177565871ed25136b41aee6ce267dfd706067` |
| `app/test/data/top_set_backfill_test.dart` | `f98e23a9ac72848eb3bd86e32a9c549e46bf65a4ac66cd570e4c8a0c2bfc02ca` | `788fbc6f7cd8867481185b0fb50b27e353cd08fe21f1e3717e54b10619173145` |
| `app/test/export/export_builder_test.dart` | `b0b380af03eaeae521ac6b38925fac9a1e02557e1d406f3ee653768e7ccbab2e` | `3b12c9c3b9f939fe499d09f1db0f1ce88d8863ac08b58f0f74d9ddadc5140915` |
| `app/test/identity/identity_service_test.dart` | `c80b89e84ed92f86fd63b1224c48db7e6a449c24fdca761279fae05811be4c91` | `97776cb6e61cd6b28205a52ab8bda71c32a6113d3a040e7cb4cb0299829b7f04` |
| `app/test/l10n/locale_fallback_test.dart` | `60a0c1735919b6488a9afd627cd56bdc224b1378efef93e38aab910c81436d34` | `b47982ad7d3c8d311a65fb3b311109b06dd2b8d20344f55acd126ee57225173f` |
| `app/test/layout/capture_layout_test.dart` | `2818114a0a3e75b7ee98a7eb533b011f1b1bce70a7aa14981e12499ea003df57` | `7107fcb483dbb463a0bd02b2ead4d36ba6b36266dd21f9934f6d63115b064bcb` |
| `app/test/layout/lb_layout_test.dart` | `47ad402b7abe27d3923e59e000ce2bb53c5871f6d1805a96c036a09aebe22865` | `6e2a7b2eb391f8a7fb3b618433158f3f0ac43217341c45fdddc793de039f67b5` |
| `app/test/layout/live_layout_test.dart` | `eb5bed25c2606c26fe9dfbaffb9d9b72a2b8c0ea1f29d8a7cc5b556e2a102674` | `a8fa6e023d4b8a91d56ef50ac60137476d2b55cd4412d8230de9707260094a17` |
| `app/test/layout/profile_layout_test.dart` | `a34cd3fb313a8087f20363279001e5ac39011564866b92214b9d8b64eaca50ca` | `da0247c1a5c053a563c7728d1e554ab82da4bcc28618d40d03989416776c2f0c` |
| `app/test/layout/shell_layout_test.dart` | `e1982cdb93871c7acdf7835f7e757ac4bbf37422b91e6e962f38fa888c210fe9` | `eff31c5234ab077312011652f5a64b377b45b20e179b3862ed3d869f82ebd957` |
| `app/test/layout/summary_layout_test.dart` | `8e7b42cd6747f9281e3b3d3445e01e703566918b54166fa87063524ef16aaa10` | `8399a23985afee75eddb87eb48438b053c1564806dc2de2f1091b5fe91b0d7e8` |
| `app/test/main_routing_test.dart` | `68b6122e4f5c3ef6752d4cd7b489501c8b129a01b13df8beea978884ce462b42` | `c76dcf1175c5d25d6fd038096bf265a1eb7f69ea0072b145530055b7da0eb950` |
| `app/test/session/active_session_screen_test.dart` | `531c3315efe381c32e56c34c28b2a01f0410e28183e64b407c26ad628548f7d9` | `7f1e4bf319bdd8e14697e530a713e902b9aa687d0181b47852deb2f15b4bcd6f` |
| `app/test/session/add_exercise_button_layout_test.dart` | `ec26b3035ff7c106ba2cbe145ab3c03afaa29fa9ed617825b131cd7de5322f19` | `20acdb46431a26d44b43271c82985318fcd8d02234364af831ab8a5e33deff49` |
| `app/test/session/build_model_test.dart` | `5264ab8fe9102fab50fa45f1bc521052d4dc815b39c99e005bf0bdc186cbf10e` | `e4550f517160ac6c3342ad900f7e2193e388a0c0d96e8d76e00c5f1814dafa2d` |
| `app/test/session/controller_draft_access_test.dart` | `ceb5af88214c4e76fa4638c99e66dcbc845ed1da44949ea1c6c9f9a2951f16b4` | `d08b966b1d675dd0a9ffcb7a70e537634c6cc6e35216aa3886b246d3d4f961b8` |
| `app/test/session/controller_edit_test.dart` | `ea47f73f47a5ecf64f517257ac27d30466874d643becc8ca264e3f6f6ed7e977` | `77a8ae4749817d8399b1cdb2ce6bf2a38a45877dd9db1c7850f6f901de00ad78` |
| `app/test/session/controller_live_set_test.dart` | `89f8011a6a363abf4c1f03ed63206db4a8b140e7a14c60d2d914c1ddb99a5b8f` | `d48a7879a901b11793b49acec58064df8451200db913af60f16c821924d9a886` |
| `app/test/session/controller_rest_row_test.dart` | `c14d92411268505b3c0c3aff8256f9ff0b6d422827c730b36bfb7b79a534b880` | `a30a89826bd626f638d7bf27bf1f97382178c92de4fca2b7fa4560cdcd04c2c0` |
| `app/test/session/controller_session_lifecycle_test.dart` | `5ea2fd913b18e71e53a5378efc17603d3a85feb7a41ac697f16b708c388065fd` | `d5215975af48a134fc161e4be4071dda148bf7de651cc004d9993e18b1d4ef00` |
| `app/test/session/draft_json_test.dart` | `2781405e9cc84732abbfc72be06d21f3180709db263ba9dd63ff6b0d91a3a376` | `c6d52187e7485333183cbe869c6b4462555f0299e803e1ced459bd4f757f738e` |
| `app/test/session/exercise_block_accordion_test.dart` | `8e22a4149c1aea49b00e5d744203875b63f5801814143aff11b63b9e21ade6a3` | `981dca81773c4fa327128ecbf47f5c9545ce83867ae4eea1531d3baa1020b323` |
| `app/test/session/exercise_block_badge_test.dart` | `5073a4789f32b71496aeb2faf905745c9a6002f74846de401dc52425f532c95b` | `2a665984d162e8126112dbfaacab56de18dab9a91b198236d7fa1ec27d10b756` |
| `app/test/session/exercise_block_edit_test.dart` | `3c99d4012e4d677c2dfbdf27b3e2b7c98dca44420898c7f2389a15730c05f9f1` | `11552a560b4a8ff85da7f5488b1653c83823e76c34b5bb300b2e91675a3967f7` |
| `app/test/session/finish_resume_test.dart` | `5e42d0281480c77f6269366cde223bc721cea3a9eb55831c85fa72c693f571ae` | `3a34aff54677276b56d6bba60732a9915575f4ab693d65eec6500d382341db4a` |
| `app/test/session/finish_workout_test.dart` | `0ced695a9bdfd936654c8ff50f745cd7b397531a747d5989c43a56bac9aaa544` | `f79e6dca82af8535040bd8a18b7bd92fda498bfad95b11dca2dfb9a93e0f284e` |
| `app/test/session/live_set_card_test.dart` | `37b16058628ae5b4c20107ef82094eb8c9a4e2eff0e82e7ddb03d8eee391246b` | `30ef2ccaa61ab2055f4b04840842368ceb6c8415a41fae971774f6c6179e0b03` |
| `app/test/session/log_set_bar_test.dart` | `ac5fe018fa4bb85bb213c18f7087acd6e73175562d56505a5b3dd52ab5c2db73` | `95e1df80730f998384a871dbf9250d52939f743c27df99e49bcd09c3a72dc195` |
| `app/test/session/notif_strings_test.dart` | `ecb01c408978af4c13b4ed6c2aac2ef5e1c350830972a909f1c8811335108368` | `2f0c520bb1ca44a2e64b17f483ffd49e0f3a191fd6ab0d6e63ac0bd633d4fce3` |
| `app/test/session/reorder_exercises_sheet_test.dart` | `74899637690b536417227c2ab8d29aa12cf508a1d84b01f20d1a7f4c9b19e746` | `fb8fa2cbf240caa28c18c91f3b910f55f4385c7e1302a5b99d0bb064ee2fe605` |
| `app/test/session/resume_test.dart` | `1f91ce02b2f786617bed61a539eba752649fd22b6d66e138a5334655c0bb8aff` | `214a4eff2b99308307bff32e7962b900b2d426b960a4bc8636ecfab9ee34225f` |
| `app/test/session/session_header_test.dart` | `b7ea3b881dbaa04a98d90fe95eccfc07bc45a82d868eb5beb7eecff8d70cfcd5` | `15a818ee166483fe4adf99262890230239dba22215433e79e29939ea680d29ed` |
| `app/test/session/session_manager_finished_test.dart` | `c4aa4c35cac6ec358031431c2d4fcc52ee6c91a1d61d803b6ca9c6660c67f053` | `dc919c44b35bf1b6387c1e65a60a9a2edac8f6691f8c789fea4dcf021bd009a5` |
| `app/test/session/session_manager_test.dart` | `00af24a8a17a2af62b919fc294dbc4fe83902cfc3131e0f5553f9a3ab4b8be69` | `af877fab0a397d35bf57856c72471e8558f3201ed053b6e7ace5f8f837f251ff` |
| `app/test/session/session_summary_layout_test.dart` | `4b78125bc973f44d650c3d03f435f41a3b039c9bf9978fa86f60dbe9954285bb` | `b8842b651639517499039977d809c26c7404ebdd6398ed37fb91b33937713ab3` |
| `app/test/session/set_line_test.dart` | `9e85568d27b565b0db4e5008e0171ed4420d9d37cdc53354b4b4f5941faf318c` | `a11a6e7ee31ff041844fc547b74c69c549a38ce088182eb25bd7b51a3e62e8f4` |
| `app/test/session/set_values_editor_test.dart` | `e92492e8f67195b21f45d00b06528367f835c87a88221be5a7d9e0acc9c8ce4e` | `e0d71b2f4c5352f243e7a832b12a5f977810afc2c1380009a02aaee827a21804` |
| `app/test/session/workout_notification_test.dart` | `8619949f22de21560d1fad62fd09633a365035bdf5aacba47b9702e15ab85ed2` | `6604310fe6da73a51370a0c815beddc4ece78091c191dda700b88f638ffab522` |
| `app/test/settings/app_languages_test.dart` | `741868864109ab6004362a88bbc1ac70339e3bdefc8484145721233d4b9b7584` | `4763e4920e766568e75246747fe3574b466cf1c3fb718b105752191f6999592b` |
| `app/test/settings/auto_check_test.dart` | `af5ad1334f38bb5f04c6de87d99d73beff7c700024a89bdb49678e8632b69069` | `08e35cbace6d20a87b8c93a2a269831ff125776b01be8e1b51f8a9f021bf8dcb` |
| `app/test/settings/bodyweight_goal_test.dart` | `70aa6000b44ea2fa8af66b3914a2448a376ddade10735f50f77a7640c5f06618` | `ebb69b133d192f772ea90ffe93e25068e4672f3f870b7993c7cbaaf20b302fda` |
| `app/test/settings/initials_test.dart` | `a4a242bfa490fe5c0b0ed7115e49c64224eb919df941e29fa820bf402273c719` | `ece3a69822896399b844988e81947b93f7bd6609352d88a1e5490312b8cf3063` |
| `app/test/settings/locale_override_test.dart` | `6ccb5b993a47665cb37e7b40b60f0956b9c810de841fd97e31681d43ad3a8c75` | `57034b79af2c20d9318157d1ae3877be248de88c3dbb8b80f62039feed94fa40` |
| `app/test/settings/rest_defaults_test.dart` | `b35925c1232c67aa8d49907816ba37269c5c5742220d5c3118fc952bdd4c2964` | `a95266f0d1a2886959464d0c37cfd5344394240cbfec75b3a137bfe4369e7175` |
| `app/test/settings/settings_test.dart` | `9fa004c3095143d64add375c1702065cb50f2a5d5e0693faae80c5e379a60fbf` | `7a80dfeb6d2c27492de049de6be32e16f3e4589d37dca01bdf916f50de870f28` |
| `app/test/shell/back_dispatch_test.dart` | `4ccfe51566a9bf95d93b6b5c165476b4dd17410c6b2ffbee821e332ac4ae4738` | `23221d4f972c31022cadf0573d59cef369179da04b5ad7258669c3939b7f88c5` |
| `app/test/shell/plan_discard_test.dart` | `ec3e4c4d18e13a12b203a8bb37da72343c760e7f562e7b55ffbda063cfee48ff` | `1b61d22c08be00c78aaca831249538e0df9afbfe8d524c84035e678c32a7bfe6` |
| `app/test/shell/session_indicator_test.dart` | `65e8fba5632de1d654ea9a78be13940d6c86490b4bad24edf37be05ce5076e7a` | `215612c40ca42d6acf0facf3852ccd1f60b3c9f3aaf5b332d83da2535a5f3145` |
| `app/test/shell/w_tab_bar_layout_test.dart` | `b761b374d0e5c1e21a09b0dc63303d2c04c5b644674bb2222d8b6410f28631b3` | `b8e7401efb0cfd8b902f009b79990e1a756ec8d130f5d29c71cb34a4a7e5305c` |
| `app/test/support/app_fonts.dart` | `4a0a85693e3b29ea027fa35a458c6ce7f829dedefec9985f23d945cd7af02abb` | `e077a72fd2c51bb3f88816bd55d5cfc1916aee5bc7989aacdab17081a67f430a` |
| `app/test/support/capture_faults.dart` | `e3166986ed9dbb4ef0bd9cdbf3e2092bf31d8e5b8cc8be4726a1fcd5b5f8061f` | `5f0e734b0fe5139d3e782e427acaf0109b77ea9356a0ff80f619888b71c2e02c` |
| `app/test/support/capture_fixture.dart` | `0c4909402ff97748dd8d33949d331a76da5aba2707343d6dd3be6d7e76b6ee6e` | `6ef505510ed0ff3eb05f2aa389320fd08093bc1de4c805f901fa70589afe16f2` |
| `app/test/support/certified_capture_fixture.dart` | `927880251f656a70a743d03f5c92f177b9814b619cee29b3c11303cf75ce78bc` | `360c9b485139092ec5998eaaff1b9351312fb30e75934234f4238d5de40fcc2c` |
| `app/test/support/fake_capture_files.dart` | `676f0df40fc31496aa4e0444fbb6b1e56335b156a59067d20b8a4117e9773eb9` | `7f47985f91aa042beb5648d2afefd6ede0d2916ad2409726cf941a647926a9b8` |
| `app/test/support/fake_stores.dart` | `69cdde6888c20bffc810eb508a4f99349567b61f1c594b3551f4ae580357c21e` | `73810c69f7b1d3a06f9fbcfb3cfc806295852e8d20ee06baf4fb51a9341dad1f` |
| `app/test/support/gate_model.dart` | `b467ef1378f10a33485715a6b8af0dd946bd5fa39ea53fd66987c6a9f0763edc` | `dad5f2e9a740e5043adbd693189a90875f9b65440c56720e6f984d1e80974120` |
| `app/test/support/l10n_harness.dart` | `d0e4100c9e38a0a6a9c1087de4f13ac01a01e129375258e40be8c1a42e055ba0` | `452ac4d6d49e37f4eb39d05d523e07469d200a097ed7ada7b97d41cb16169152` |
| `app/test/support/layout_expect_test.dart` | `312aa302151b718296b542705f0e95e2de39b30e148105ab5cf3180e0ca94bd3` | `3d9c1b1e200c2ec94efd53f7df0db355e6228cf3229924f3811f956b9e2ad5f0` |
| `app/test/support/rir_expect.dart` | `6edc1298f9501f9260d4e575ab27971ed46dc11da806f58e5fd4509b6309ca72` | `24b37c3f58cbdad651bddb4c18b1be92f4c1b0007c98653b0cf1e46560230e61` |
| `app/test/support/screen_harness.dart` | `9702edc5ffe57c20451f21686d00854c7830a00200d8660a722f28ed7de3cce0` | `fd5ec62794bc7c91551696058edeffb044586c53464f1a26ec7275a733932134` |
| `app/test/support/screen_harness_test.dart` | `79c6278b74cb42e9326476ac05915ca2ef7a8f90fb5e0a97350346f7f1d21d7d` | `7acd0cec2753d04fce6719274558e58d6498f8401116dbd0bf19e5823a1c5565` |
| `app/test/sync/connector_test.dart` | `ce5dd06c73f44b6f6afec718eae9fe19f80d9b1ddfc4e4f5ee18fb9d76a1e682` | `9346d7d1587b3e751569aeafdc808991661ac12bc4b091743de84c40e6e29101` |
| `app/test/sync/pending_upload_count_test.dart` | `7ffe3d3dc868b929ad668d31c8bee22e3a3e34774f9d4cf16de1954ed1756683` | `e1fa99ee6e7bd2b375ec42433c232454f8f9f5aa3ae073174971efda64920878` |
| `app/test/sync/sync_health_test.dart` | `b73b2f0cfe032984f9cfd436b4a9346394e2162690bb462d6911f96deb5fbc05` | `99bcd651dbeb0424b53d6c00be448ab174be4c884dd4627d33d055f0b8919e1e` |
| `app/test/sync/sync_status_label_test.dart` | `71831437ae973642090e98720238cdafde05831717e12bf7c4dc0bf0480eb91e` | `200af42747fde4beb65ab2a1bab854f24587d2c6204d4f878031ed08cee90c5e` |
| `app/test/sync/sync_status_ui_test.dart` | `17842fd559917864410d79d7c9d5a027ef99be01dce94e6866af0b22c086593f` | `14f7c9305e9f29169de07fbe0b2f5d111dc2dfe080e69719f691f8401de29ce9` |
| `app/test/theme/accent_text_test.dart` | `1895b2d9d8318514a04223f85dc2a7e4ffbc4550ba049cff778d12a414cf7993` | `be48e3b35c53b011cf2ba507d198ecfcf5e7f741e71af83eb10e5e100c897872` |
| `app/test/theme/accent_usage_test.dart` | `7979cbbc92879e6b114f8afba66c9ebf5a1ebd5530579f2eaf794a2e167c9dd1` | `d84d13eef7f36a1ee39c0236b17d66e68670b3c46d051d8d2d52b2eb63f73685` |
| `app/test/theme/bottom_nav_inset_test.dart` | `f466d1d524c24f77d10229d692ecfb04db26a3f2a88a1c30cdef501a9820bde8` | `1cf50faff98f471b58c3dd27633a3b9c91f6d9c900b53e0761adddcf73789f7a` |
| `app/test/theme/bundled_fonts_test.dart` | `3b51f8de2a6f80036a04eb2a525e9c0131eb962baf2ac4905c5b53ebdfa6e3fb` | `eba7dd52cd8d0d481aba70ef4dc636fca9399b56c65ad94ee2289430695c615b` |
| `app/test/theme/theme_fonts_test.dart` | `23c5273c99cd44ecbf1f74c9b4cc80acfc1e71cb533af929e3c790a214b6807b` | `be2c9e8b767ac1856d7f425ee2ea8652e82f5d3eb7d67f518204de9887b4d1ee` |
| `app/test/theme/tokens_test.dart` | `089c41fb2d64a309c86daea3bcf47a096a6354159369e9753e5b6cb7fb188229` | `844ae151074ea1a1a59bb81318bc903a5d70bb47c6b4a330495c3695586ee9fd` |
| `app/test/ui/add_weight_sheet_test.dart` | `be710b032b8b724e18ffd714114a72d254adbd1ece86eed39852f678aec95c84` | `cd93607a78dea64580f7267b93eeb299a8078a756507c693904ae917300da0c0` |
| `app/test/ui/bodyweight_history_card_test.dart` | `6a8510dd31d73a4b303333d9610dd981882a0230c3bebded4c685790bc783766` | `7f8d176a1e97a8bd10dc9db5e3b1c44a1f50dfba680ed9a9932c6dc896951bd4` |
| `app/test/ui/capture_hold_entry_test.dart` | `5882497b9026f7c4ebc0439adb09b7a78bbe6ef0fd4cc6f4a592ef0629ee4adb` | `5c4da6b72338d62bb0039a07e58f2f8aae207e5242a4340c15a0babf078bc175` |
| `app/test/ui/capture_recovery_screen_test.dart` | `7c1e5b7d6696a939b5d12c31f5b78c500081a11ed720e5e45051f33a1cb71344` | `0fad5c79f708ddd4077da9cc5b1dda0d7082bd63fe9284b61d7e970492b92e57` |
| `app/test/ui/capture_screen_test.dart` | `48029b49556988b249c111016248abd911572d2e3c154ca9b6f7146e8db82976` | `01db04d2be6ef78eab2a5b374c05839304d38a7bb226fe5876852050348e900f` |
| `app/test/ui/day_editor_slot_row_test.dart` | `23eb12d7a27b0f1d8b0e876109d4167434ede4819fa5995098b48374d2930273` | `12ec08ce436d79192914d71685a6894abbcdc53b3e1e35cb34ad471a5cf6155e` |
| `app/test/ui/editor_guard_test.dart` | `9106824a4cd6328017e55b398475c14e471b23b1764fa60e58924c43b584789a` | `d8dd798a8649a0e670eafa02675312c066a001dcb6b0c450f2b244fe2b35e321` |
| `app/test/ui/exercise_editor_rir_test.dart` | `ba68c69038339054fcf7bcbe51804b2fca6b4d090ece9f299898dbf985c4afdb` | `2a16e317a4a90876477c3c4770761c27468967225db6aa34899f77539bda8cb7` |
| `app/test/ui/exercise_editor_start_weight_test.dart` | `47d0cfab8e043b9ff6e29e9740a7e3cfcea3d6c9bb73f6b42f95382280277736` | `bba4e37a46c44f884a1f7191d542148c7e7563a64a1e983070cf4d859a33234b` |
| `app/test/ui/exercise_sheet_test.dart` | `166192f011efc2724fb32448b212aa3aa9639e9a5a937e2f7a7986571b4d57ca` | `5efe060adb94a9b2a30699ce8556c48d3fe0f59f391d489f3e3f980b06949f8c` |
| `app/test/ui/history_layout_test.dart` | `628afdbb9c09f3bbe7b1776a1b7592f948d792084df0d8531dbf0cef3d965172` | `afcdbbbaa4cfcdb7bc21442c50a6262906afe4c3fee2807a7e02a9877db61276` |
| `app/test/ui/history_session_card_test.dart` | `5abd3029027fbe2a5afa50cee2b46feafa24f9011673db752fab12a70394e5bc` | `ccdfd118b1d460a3939e864308264f8a4453a3b9532823d738f6c6b37942c378` |
| `app/test/ui/onboarding_screen_test.dart` | `04f07a088920531ea049bb282644a27f4910b096522ebcec2bb1195f10f3f5ca` | `75b382261b1c7ad853ea23a734d7dfb5e3bb0f0b0a46a69cfae042b110cf3a0b` |
| `app/test/ui/plan_editor_dirty_test.dart` | `7fd84d9bb725e09a6a12fea33710d39f46a047cb38162ab424f432e2a205c891` | `5040216d214befe308c905f4ae50dabe5baa927c9b8f2db1943a8a3cda4dd4e7` |
| `app/test/ui/plan_eyebrow_test.dart` | `052f4926733247d67355b65775f393f36203763a96cf0e91ccdb36d0c2cd2ad3` | `9c518baa27940eca144c326922a6442308ed246b3a16f86a558701106a70601b` |
| `app/test/ui/plan_layout_test.dart` | `8198f3ef7ae910565acdd0041f5bde635276d4b30e0bfaf3dc2783650b3f0c1f` | `cef483276ea206579a7b8b5eb21a808c716b9bc1d1df80d9662a1939ffe1bd9a` |
| `app/test/ui/plan_profile_layout_test.dart` | `ecb5dfbbae4951b4e3df32ecb9b0d78d90298588a110195b63525cdaa487bf15` | `0ee79025426f6b5fe5ea57a6c9fb232403bc8dccd29620f76f82ff2c49e8f380` |
| `app/test/ui/profile_header_test.dart` | `cb61703f0017f250e57e5da9cf702cd610d35bd65cc41f5d11c2562595c821d6` | `38b7c69575004cdf4537052249e55af23e9202acf9f12b2e7deca12aa36e5837` |
| `app/test/ui/profile_layout_test.dart` | `82fb6856bb307a17a9f70cb61d734ff6646090f253623ab11432343196e4b829` | `472444da1aaed7d1dc65f11de2a5e16bccca2e41f0c969079c176a6b39c94291` |
| `app/test/ui/profile_pickers_test.dart` | `f72bbe5a06d218a839b910ceda376e5e6f1dff25718e0bf228661e247a9b9186` | `a6e78f73bf7e104e48660bfa35a6a0c92dbb5a7f48b1fad93d6317edb8ded818` |
| `app/test/ui/profile_row_tap_test.dart` | `d08c2ac0b50ff3d1bd83954816f3574e6db694043a162b813638b978c624f5b3` | `140df5bd6e31ba7a2cc3ecc9fab2feeee7a0e7557f2187026c69ffff5b128717` |
| `app/test/ui/profile_training_line_test.dart` | `4b4091cdad8fc8ab53c5529b8ec80cba1e8582c8cb1624e60a7a2aae1d3fff71` | `25cee8abf7f5c2abd16fbccdfa1f50fe75a6785660d086e54612ff39ccb1f533` |
| `app/test/ui/progress_change_test.dart` | `ffcf7b9d1e78c3425d6e9ac2b5c1ef9fa7781fcadaf49269debc6d2be62ea1c3` | `e462b47faea0e28bc8130fcc1ebd77b1da5575bb6dec98ca36d2055d62558174` |
| `app/test/ui/progress_layout_test.dart` | `635f65ba2b45c2d098a7d323d6fbaf45c2fd11902fb5b027dbe1ca0ac7ad2f9e` | `005b404bfac08a43ec26d27abfb5844f2e7c4b8cc48c455d9af27a52b7acc21d` |
| `app/test/ui/progress_screen_target_test.dart` | `3b060929344690575e044814c73546bda074b8ef3e2b2fa75a68394f0ebf6a0d` | `d539a53a0f015fbe1accbc509d99808181d71d12ce907355246e3c2d99e2c835` |
| `app/test/ui/set_editor_sheet_test.dart` | `f9da2cdb6641bb58c34d6c0695a07b4b117de01d2498e1a014fb318ab502b570` | `c59a4bf10271078f0fce2a42f5a380c8751ac1c2a3cf6d85696aadb7654dfc37` |
| `app/test/ui/split_tab_test.dart` | `49fa5be194d34cac62e28aebb6c53a51226e343719c4f4e40090ea4c73b1a47c` | `e834e4367865257cb101243f6429ac5503178f73006d55be4c9ab8723a3104f0` |
| `app/test/ui/targets_tab_test.dart` | `58e16125aa01b36f6a52a57e043362e84deaf7cb68bbd5efbabffec949f65143` | `e7f1e911f7f7984cee67b8341c0297025d0f38827e07b3f63224c43c26646e0c` |
| `app/test/ui/today_labels_test.dart` | `bed1b4b67af1c994984cdaf09376ff81bf36a27726938ba82597ed3a4e692e93` | `5a05caca0012290869cb83923220d37c8f912e36e86decad8d2055b3dc81a303` |
| `app/test/ui/unit_display_test.dart` | `65b6ee81d74f251dbb944414d615c4c47182baec7f1b158feafbdfac7b3f5d4c` | `0f0be8afdb3cfe15b582a8f85a520dea60d523eb61f9ed3a65b8c2e2205c389c` |
| `app/test/units/unit_format_test.dart` | `6e6133c5de5c9b71ee19a5702bca25bd13f5277f69b743f34bfae3394cc1c350` | `f7798d421e6f34ceae8bddd443a75de25461e69158c5ac16dea0cbabf7c59e56` |
| `app/test/units/unit_service_test.dart` | `6ff2c92d36d621a647541c09de48d6e0f62a2807d96c741357ec55866eaa6bdb` | `fbd8101255171af22d8b5878e191bf1a7fb6ae2cf2f9ce6c21a3c62e49ed17fa` |
| `app/test/update/update_service_test.dart` | `55a7b8d30b7b6b87789b1c6230ffa0347293dabd4402808061f9cf59e0c04f10` | `21d18f8a316c8d0ec8f26cfbdc48e49203b0a144989b523b608ca7b3c91d4e49` |
| `app/test/update/update_throttle_test.dart` | `a34ba11b1def0c9a8692dd26daf23d136b0df09e7e4173bf529d7da0d3bb13cb` | `a6f5b9568d974281b9da2a7c0077ba12e327e10284a9aa57b005c371da8bb435` |
| `app/test/util/dates_test.dart` | `52aaa48b128443569667a01163a7ad3382a79108064c62bcfe417c60d9122f0f` | `7de1c470afed5ef710462aa2ab11c8546ee5e2336fbf0f453ea4ef46821ca832` |
| `app/test/util/error_surface_test.dart` | `1d746dcc15f366aebaa8f4e703ddbb34c9f4a1a79a401f33b1a216971fc910c1` | `81ad331efa2f89b8c3ce8e0a7932c87fdaaba370c5ded49c0b88a34cec8718c9` |
| `app/test/util/number_input_test.dart` | `160b24c115c8573f1e34e5b3a55dd6795b134cd682b898c4b5f0e9fdad1ccf5d` | `b2f796ea0d705b8bc012321fd6f1f9df27423704219474031251d18fd20d85d4` |
| `app/test/widgets/big_stat_fit_test.dart` | `263dc9d8130d2a7ed03563c9ea6f207fba692a016a217cdd489a4eb56f5bbe73` | `298c1570b4c9bc8f73f0d15ee1dd7eba7e6cb47f99cc8a82b883a9e61b718cee` |
| `app/test/widgets/count_up_test.dart` | `41393b1972c4c9f199a06a0f237f69e73503631509e38a58d3323013b6b70a2f` | `1df9dcecf3033f5a271f41fc3b5d551f47bcd4dff424de78500a43430540202f` |
| `app/test/widgets/fit_label_test.dart` | `701b5e545a7622c103be6d760c7219479fcbe56cd0118a33d6c594f35faa8429` | `0d9e96828593e4cda66fd3e1a70c707c7afc1a9439caef8e7ba4fd1a3dc926c6` |
| `app/test/widgets/line_chart_fonts_test.dart` | `155d2d2eef53c2e3f73c2fa584ba34f40a3d407dca963b322f9bf5033a6bc0f1` | `85d4d423d328a2377788bcc1831c47eadabafa7e31a77d47e397571fa81f38c4` |
| `app/test/widgets/line_chart_math_test.dart` | `e059857a48d0cc4fa6f3ecd69344cd213aeeec6012de9a13856addc2ee40a014` | `58011e43a8e5ecf2fa9888c2fb5fa88813add73a610c11ca740ae69aa79832d8` |
| `app/test/widgets/line_chart_value_label_test.dart` | `ebf64beb253ae97f75b8722a1aad0e844a8637d1adc7d634de88a03404464308` | `053d399b5ce3197857147e5852282e57ffa3dcdbc3a45e5d46aa1afe349ef246` |
| `app/test/widgets/pressable_test.dart` | `03043f1547ada42a75eb94ab8d3039b6e0bf184699e3339077152f5d802cf6bc` | `892a4bb8dd3870dc99c674f6b67f3a113ec9bb86e5c5f7377f8deb7719612336` |
| `app/test/widgets/reveal_test.dart` | `f192e3af7f00a85fb43ebc02833a19d4260740285571f5e248d2de736b2f757f` | `b5bade9654268bda6f645efe0364acbf3e5932ebe2c0ced1b1a3ec22be70b228` |
| `app/test/widgets/rir_picker_test.dart` | `e49291e3c46135bd3482e9a5a204e6cb4aaf7bf3ab737cde7b43971e9e44a689` | `52e5830e20c43cc20fb5af880f7f2409dfda920a88107ab4c8656bd3a0df07c6` |
| `app/test/widgets/ruler_picker_test.dart` | `a03473213e9cee3ac7c9eb795e495162f80aca3d3cc92a9eb4ccffc15e11bd7c` | `bbb2200ab320a577ae87a097f2930eb69e2187a557784effbb11df3c351b9501` |
| `app/test/widgets/sliver_recycle_relisten_test.dart` | `611830a2f6cda56e9949359102fd46ccfff72bae32db854756e8bc6be528e2e0` | `2d4647c25466c84344bfb6c23bd46d7adf5a10c0674cba88b79580a8736a0b2f` |
| `app/test/widgets/sparkline_test.dart` | `2b5e83a72f35bfbe95f6515cb43a2712be0f7b3fb50468c84da25563d27d42cf` | `8808711e277437367c9ca3687c01bd3f34160271d1dced99dae80cea7e17be9a` |
| `app/test/widgets/split_card_layout_test.dart` | `09c31a8924214a874618dddc3f04f5e979287ccde23a415a98d25d40d775204f` | `86c0313a6ed0ffeff41b7abc3543160b7f196b34d49fdafbca57e2a4fded649e` |
| `app/test/widgets/split_card_test.dart` | `5d650a4f6367502c75a47137f1c93e5ff65b61a0b65ddf6b5b69a9fd7a25fc8b` | `1fe27d5d8fc855d89d5aec48eaa91e0783cabdba893a42e758a577ad87719d58` |
| `app/test/widgets/stepper_commit_test.dart` | `b128ade69ac610ae434933b9a928cbe933d02b3e015f6a98a9241fc3c015ccb3` | `1e7a7c9cefe6457372feb9297c00ac6b08811586c0d0dbc7c017f836a9280027` |
| `app/test/widgets/stepper_input_test.dart` | `a4add596cb8c33d390b90ca9ed651ed40807da10de1826e6c8aa185e21fd39db` | `4735304a9905a87449877e3acb21145155e9499b509b7a96d81f3ab6bf79115b` |
| `app/test/widgets/stepper_targets_test.dart` | `3882b4b23673650b026bdf64fd3135f9057f9a3e35a7355ac386b5481b5adae4` | `6ff5cb2c8745c33c088c940ec6e8b1a1b48ab0211130869d2b04076ec4ae5881` |
| `app/test/widgets/stepper_test.dart` | `e8e3c0b11529dcc55c744003fb63a2372784221f6d8e8d8a11331ea7d8c5e105` | `c47dffba9609c8cf6219c8cdae9cd75c02b929fd55e6346a8bedee76441cc8db` |
| `app/test/widgets/sync_at_risk_card_test.dart` | `50875552dfee264ed653b0169a30df47f832c7ab17b2adac214707441725631d` | `49ddc52beb78f16261263004b58ab2ce34b806e13a11d16cc208ace97b430a66` |
| `app/test/widgets/sync_paused_banner_test.dart` | `ce2f960eb5c523648df3931047d147394eb799ad49a842dd56e0761e2b63fc05` | `f35eb2eef7fdf4076ae093dfadcc0d5245c731353ba5e6dd4b3b8abb1464d6fd` |
| `app/test/widgets/tap_targets_test.dart` | `9dbdcaa34fb89124dd18beb85a5607b8d28a797d7fe1041965c2a10243b7d8c5` | `00601f7ad32f7c24c850c76b228429ee2904515ac6a381434ebdba334bae6416` |
| `app/test/widgets/today_layout_test.dart` | `45e5b7856e3f9d6850c29b973ad0125b60cc17bee3d84c9001c34fb998d2e8de` | `ed908f1a2f84e07e0e043b57ace6ffd0d54dc975e249503edee50e2f22dae1d1` |
| `app/test/widgets/today_widgets_test.dart` | `cc4e1417432126ad22ea0842628cd15095056d5f9e0fb823136831c63bef58dc` | `76056e2e96886daddf92d78134326406f41a2f4688bd4c0ffbdee7d1fad78d3a` |
| `app/test/widgets/unit_swap_test.dart` | `837060312a84051af26b4ab99ce506e432ef416cc3985152e53c7d59c3ea9a3e` | `310d8a62308455c4dabe347082285d843ce6b416bfc10b1ef713dab13c1a5271` |
| `app/test/widgets/volume_bars_test.dart` | `7da20ac5b5aee3e74c05c7b81c69e20d8b4b5d57809fdf952b634ee9d2ec1e6b` | `39ca562ccccd94afbf31c251261cafb997b7e186974defd6b19edf9bc3f9b22b` |
| `app/test/widgets/w_action_sheet_test.dart` | `051bed17e542dd27dcd4a0d7b93b9087975dc9220bb690ce7fe4d7726f3ac362` | `7f1a7e1fc8d0feb0c18c2aa184567bd0d494e8405b70f0f37268e797cdbd3f51` |
| `app/test/widgets/w_dialog_test.dart` | `10782b5447b5c3e211706bedcf004a4b41b61bdca80f5ae0bbf143dcbf77f4f9` | `52d2e3cf4ffa4f92eb1d35615764fb0eb8aa3c1529734917b023bf6486e09da7` |

## Original reused app files

All 399 tracked app files come from the exact app tree above. T1 changes only its reviewed paths and prefix-only manifest. Original blobs remain in the immutable local Git baseline and the untouched source checkout; no transition source is deleted at T1.

| Path | Original Git blob | Original SHA-256 |
| --- | --- | --- |
| `app/.fvmrc` | `457360f80661d694997014bf132873675dc1c88f` | `64823a2a3bc632d2d6b324d1a4052de12ed2d7264bd26a7c199e068d44bbc3ec` |
| `app/.gitignore` | `61be0f045d38c02af1b58d399f7ccaa3eb9c8ec8` | `83cd4b257436608cd46eccdab54638a8e1197594a8bd68142b5aed40dde3614e` |
| `app/.metadata` | `7a36f9ba52854f2c56d893801bdab8f55adc53de` | `18dd8942bf0a917d376228ee0d6eccd369650ff7b86d25b6bb7cc621fbfa1b48` |
| `app/AGENTS.md` | `bed5d51a4ed1a539144e070207092e0484b37a02` | `b9ec504172f6ad0e330de5e209ed86f1646f9feb2a7c1e213c1039674e635345` |
| `app/CLAUDE.md` | `43c994c2d3617f947bcb5adf1933e21dabe46bb5` | `336cc4fbf19beaada7ccf9986414fa91851a8d7a07dfb3ccbe800a69eed0ab49` |
| `app/Makefile` | `93fdd5052599ca0582b140f32c957696a101cd69` | `bb917c4530df573c5e2f94cb5a9acd6fb8bec7e5565a884b4cef4c7cd900a169` |
| `app/README.md` | `da68f43196c7c5eccb2e48484b7848719abd62db` | `fc11a23c2c8b2f8656ba382d25cff2e4c4c881f34d227544fa5201b8f695d4de` |
| `app/analysis_options.yaml` | `0d2902135caece481a035652d88970c80e29cc7e` | `e0ea485cfdbc3e12b93efb8679a5ea73ebfe20ea4ca0c473dc594fc2fb274ed5` |
| `app/android/.gitignore` | `be3943c96d8eed92e2a329ce8327616d5e7dc440` | `b027c9de1011765c015e5819bf857c0d75bfcd0886fb01721c091159012e50f1` |
| `app/android/RELEASE.md` | `3817fa76d212c84e8add21351091b3ae852a0b68` | `11f71880574e926a3baed73d9ea1d8d75033a4c4548e2084a381a17ba32cba6d` |
| `app/android/app/build.gradle.kts` | `dbb708d945246e3ce52335f7e1470c16194bb4eb` | `b3604de6c4ceb66e5b24dd386eb9115bb51cd72efe12ec0380ad60d00ffa606b` |
| `app/android/app/src/debug/AndroidManifest.xml` | `399f6981d5d35475eb18e6068ae67cdd7c731978` | `30b0832ed8b92dfbd6ae2abfa939ccf26333d37600056b1572bd4a397a18a74b` |
| `app/android/app/src/main/AndroidManifest.xml` | `b8c6c7d8cd9430f07d6c6e8dba17fb53df366548` | `2c4569309013d32ef7353469f1cf2e95c5d80c43489f91334a73b2997dce70fb` |
| `app/android/app/src/main/kotlin/io/github/psychonaut0/reps/MainActivity.kt` | `7d19dc12576d1c38190e3a5aa2085463bc3d350d` | `fe80cd8e961202bc20682cf7628e971670f0bea4c130ccde74911eef9be46fed` |
| `app/android/app/src/main/res/drawable-hdpi/ic_launcher_foreground.png` | `5bce33246e960ebf5a005f3813c1f015debc970c` | `6f1ed83443f31e59bc663f02052226814aaee74ec378bd38d3c07a4d52563128` |
| `app/android/app/src/main/res/drawable-mdpi/ic_launcher_foreground.png` | `956806cb18b173eaad9498192fc8d4d0f6a01fc3` | `d40a7b18410d8b5337d9ed8da027f26ccaada9f5ff0f5db6e03ebd1a6ebc5523` |
| `app/android/app/src/main/res/drawable-v21/launch_background.xml` | `f74085f3f6a2b995f8ad1f9ff7b2c46dc118a9e0` | `7ca6d5cec2169c5a98661a119db23a6f3399c8fef2256ff04f3a642831282478` |
| `app/android/app/src/main/res/drawable-xhdpi/ic_launcher_foreground.png` | `64c343f251864e398152164de941088009640f25` | `49f4cddd696f0a75dd7c0391126f976d0847e49594e7fb6d652a76db38a7ef64` |
| `app/android/app/src/main/res/drawable-xxhdpi/ic_launcher_foreground.png` | `3472a0bf3645bed31ce59e4aa8620ca32b842f1f` | `e2e6a8ac6aa7ab759f3f94d5ab191c29b11990e9f05b3f38774171cb547ec0eb` |
| `app/android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png` | `157ed0222df2d5ab4e1a650878ecde21e737ff67` | `be51577ce0780f4942a85522c78a2c951da08c5bbee446e9787aed9e9b27edd0` |
| `app/android/app/src/main/res/drawable/launch_background.xml` | `304732f8842013497e14bd02f67a55f2614fb8f7` | `94433756fe10005ddd6fc55cc5c0b1e9f3c10b66a08ceac795ece6713d34e28a` |
| `app/android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml` | `c79c58a322e6a435692ac419ce91e60a1532ff22` | `fe16ab84762f42e1166a008c9c77227fa3ba8399088bf9667e83d04bc4322af1` |
| `app/android/app/src/main/res/mipmap-hdpi/ic_launcher.png` | `6a3c486d32359b3fe7cc0c649f9ff51596f44ff7` | `addcadaa0de81db198766431fe112eea8ae5788ffec803d64c88f3415bc93e97` |
| `app/android/app/src/main/res/mipmap-mdpi/ic_launcher.png` | `cafe41c104c6b09024d5810f4131a9a43fe32f61` | `1218db52bebf8e3ae9f5d02c63a76f94c83b895ffc6e591023bd8bcd364ad9ca` |
| `app/android/app/src/main/res/mipmap-xhdpi/ic_launcher.png` | `9632bebad16de190986a7b6bfb1072627387d66e` | `d02fc86bb62c511fa2503c4fb7aba121ef05f4287dd8c02d4618d0cde694bc66` |
| `app/android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png` | `75c0b4a3fb4aa27d11351a9615a2711d3f2eb41e` | `269f0d71b9c7bf333d27f2cef896eb1f199d3c70c52fa831f6a033d44007d583` |
| `app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png` | `40205c71a8b7fd6d5591aee30d9017b213019226` | `6bd7553dd5a2f854b24af7a245df321df8a5663be61563d61237e43e32247c4c` |
| `app/android/app/src/main/res/values-night/styles.xml` | `06952be745f9fa6fa75196e830d9578eb2ee631d` | `8c5bad5152f217e837519f9c15211d19f39bd45f5f67faf6dd81cb4b299e518f` |
| `app/android/app/src/main/res/values/colors.xml` | `01e3bb6d324b68f7dc307f508fbf4aba25884441` | `be148708c87c099cd5baf14c8e8afd50eaae83c883067b6bd35079806c101e98` |
| `app/android/app/src/main/res/values/styles.xml` | `cb1ef88056edd1caf99a935e434e7ff6943a0ef6` | `937d7c82f539c72eb94fd3a3773f29b3d3fef1997213c92cb632298cedf4bda9` |
| `app/android/app/src/main/res/xml/filepaths.xml` | `ee81d9bf60f1bd51d5492771b8b91edc87ae1e7f` | `30ee1a839a193a1327f3a7f7f3aaa1330bfcd2fbe2b6be26c82c09259c2679a3` |
| `app/android/app/src/main/res/xml/network_security_config.xml` | `88d5b9f65fcdb9fe334ecf3578b3976fc9adb54b` | `141f2c136030cf51d2c1c54c382862eccbc1039a16214dcb9397ea53400c6f66` |
| `app/android/app/src/profile/AndroidManifest.xml` | `399f6981d5d35475eb18e6068ae67cdd7c731978` | `30b0832ed8b92dfbd6ae2abfa939ccf26333d37600056b1572bd4a397a18a74b` |
| `app/android/build.gradle.kts` | `dbee657bb5b9158516486b3a1b47ef8b6fc72a2a` | `6a26dba2cb8dfba1e74f540b0d17a89d96c1301d3c3bfda14348bed257fddcba` |
| `app/android/gradle.properties` | `e96108cfe4c4d200adab58b532e95774c88e485b` | `0f82b18017fba6bb5ce3aa4b2d1a00c9382fc8aae7b1d9326e44b18abd66d80b` |
| `app/android/gradle/wrapper/gradle-wrapper.properties` | `2d428bfb1672c0f71fc4c7d8cf87582085618e77` | `3221993eac1057198d652b7437105e2953ca4850d415eb0eb2b9625874fd059e` |
| `app/android/settings.gradle.kts` | `c21f0c5b497a12189b1566d04e9ca9ccfdacb79b` | `b76d554153a63772dddbe2ee91abdf582f5f871af40698b80a2ef7b70903d96f` |
| `app/android/workout_tracker_android.iml` | `3bc4b3b34071a59ebee0929f5990b427f3d8d704` | `90d961bc4ccb4b0ae3f75ce495c273f08745a55c50bd213e259723fc341d0193` |
| `app/assets/google_fonts/HankenGrotesk-Bold.ttf` | `aa848f4cfc584ded62e0a16f7cc51176d4366903` | `753c8c35eee400eb1a46e4a46012c1e50a1e3b95fe7668cece45411d7d957b47` |
| `app/assets/google_fonts/HankenGrotesk-ExtraBold.ttf` | `dcfaf0882c536bdeeb1852961da1c7adc7caf478` | `0be566fab5fdf4b52b257bcb10f7f831e17a74f73df9f420db4592676a5886d3` |
| `app/assets/google_fonts/HankenGrotesk-Medium.ttf` | `97a4551806a18398012dc37c5a5836688f4236f8` | `6343cd88c58a6c2f1156bbb86882e0c3f04db34be2bc66e7a294ef5c0a55f4f5` |
| `app/assets/google_fonts/HankenGrotesk-Regular.ttf` | `e78e64f2f5c877b922c86c6fb2802874a64f7d1c` | `956414e58193ccf0e310474863f25057523ad3572d5c9d6ba75ddf77b3babf12` |
| `app/assets/google_fonts/HankenGrotesk-SemiBold.ttf` | `d9d0fffeff6a9e587fa84ea8a07058bf68e13511` | `6dd6e94c87b1cfaac4fb7c3a50827eca02021238e3bb02d7a00bb5a94ea070a2` |
| `app/assets/google_fonts/JetBrainsMono-Bold.ttf` | `82a6d3cf5ff820154ba87ccc9ebcf347cef0cb41` | `b43a7dfebfb8816fb3859f6a7932824f594e115538ccd3f1ebc0ffc231b0acab` |
| `app/assets/google_fonts/JetBrainsMono-Medium.ttf` | `e060b1a1e679795c541b57bfc431f5a0a63216c8` | `ba10286722bd7dc2274b817575046e39ee816d6ba1e2ace48e22bcd068576941` |
| `app/assets/google_fonts/JetBrainsMono-Regular.ttf` | `c19a08086c42708e2ca66d07f2801ee683913e34` | `fc34426314d00825ccc768a0c4b1178fe704f04bd947882ef10c2b71b7e355e7` |
| `app/assets/google_fonts/JetBrainsMono-SemiBold.ttf` | `74811dba7aea321de9a715695314b03e3d879e5d` | `f833596d98e0e021dd43d993254658d0f32318f82f08afee0fc2e41c16ce9571` |
| `app/assets/google_fonts/OFL.txt` | `8e34fca11e1a25a159bac0fe6f01cb8fd7c8a306` | `c593bf04445258b9f85df8f09ba6de1b0836e3e9dea71a56857cdf80427b8f50` |
| `app/assets/google_fonts/SpaceGrotesk-Bold.ttf` | `6617b434e070d2ccbcfa8c2fd80ad73a99f14208` | `17d1b2f12f3a57623a66c38fda77109af0c721123e2140577f3293509bf1dc7a` |
| `app/assets/google_fonts/SpaceGrotesk-Medium.ttf` | `340afe5dce99a48599d2d1ff4c1ca052d8764410` | `47aa64aa8c6518f662fe0420784fa1e9cea29a4a820c245e6a11da57de7ae133` |
| `app/assets/google_fonts/SpaceGrotesk-Regular.ttf` | `06ffb2b86c7b6a359c45ad8d3777e24c832132e5` | `6897af7055705f7f92dedfa8bf0743124d1962a64c1dd0b74bf50b062c7eb936` |
| `app/assets/google_fonts/SpaceGrotesk-SemiBold.ttf` | `156c832ab42140faa770f227d964a6cea8b01033` | `7aa897b1b290336dbf3178a7baa371dc447a19eeb349689c4ed1d929c4c4eca1` |
| `app/assets/icon/reps-foreground-1024.png` | `2ebe48389f28ea75a00f6d444cb47fd13a4bc081` | `fe75f66470b80080e142bc3a12f8c9d77e6a6750b4067a417a2534a3db1ff802` |
| `app/assets/icon/reps-icon-1024.png` | `de7148dfb191b5b3665aae8c63e013b1c7089373` | `80b8101ed5dc0b15d9d3bd0fbe0e25ef83c497511cb44e0896f89724f2f79704` |
| `app/flutter_launcher_icons.yaml` | `b4d5e3c415b51d4584bebddca59bab3b750750f5` | `3e6129537338c80a2249f2f0a082ab0885974e4651e70987222a37731c0f078f` |
| `app/integration_test/capture_platform_test.dart` | `eac625da8b22a2acdf4c13fa76509397183f16eb` | `cda7c17fbcd170b034b50c7a50e1506a3a5d1cd53230a042dd6c60a63d8e4f66` |
| `app/integration_test/capture_recovery_child.dart` | `39b77d160393a938bccd40ac7caae8153cc5768c` | `c95b1cda6439989ba14629476e4b59f80d24fa578bcb1dc24edd639106a6127e` |
| `app/integration_test/capture_recovery_test.dart` | `24234ff094d131c0d6684becac381097a240e297` | `c9e547a728912c24462e387a24e574667424b4884885d52c7a6c02fac89e3a18` |
| `app/integration_test/support/background_gate.dart` | `d27659233b3789718df5951989845a84bb012626` | `caeca9916dd100376be00c741bb6ab9d3c34c75dea2e7cf8f78bf4cc3e8af408` |
| `app/integration_test/support/capture_installation.dart` | `a154165e590b4d42a1fc302fd9c731ab6f20cf6f` | `924836728e8a883cecb8db83467295746f7dfe09ca8a6196659e6120e0bf0ac1` |
| `app/integration_test/support/gate_helper_process.dart` | `9e36cf4883254d4457c21fc6097e607dfdc5b25a` | `699be62f4c450227f658cfc4c606e679d02a0bfb949f0c0554144832e96fb428` |
| `app/integration_test/support/native_sync_fixture.dart` | `3cfb59fb5710b74896155eac7a9f062ddff80f26` | `2db35c3f7903a40cae5f627f0a3c067d9109544d48eef0bcd834e5751fcca7ac` |
| `app/integration_test/support/recovery_child.dart` | `d5013bf7b46078e72e18e3ceee955c7ca42cf696` | `8bd89f394d1ba234bf4dd6c4c7a8a75ce41a36a8e7dc1127fab2b03e855dcd93` |
| `app/l10n.yaml` | `8fbc3d0abaddadc74eb50731b57d0568b1b317be` | `abc8fb30382d1f05526009ff6cbe27f3c93cc8935c39d4e492a02e36efe55b0f` |
| `app/lib/auth/auth_store.dart` | `67cd617657b29737b0e92384c23bed54c4df106a` | `c29019ed33ab935fbe5fa426c7e7c0cd104881f8955e0b890a888a51ab222fa6` |
| `app/lib/capture/capture_artifact.dart` | `47bad33d8a40434b43ce8286bc586ffd8e056e42` | `6ebf42fb40021a4498bdeb2460956d1ceb20ac3781a9138d040e0cd25dcbda47` |
| `app/lib/capture/capture_coordinator.dart` | `d010f57feac9f1cc103c8173b2766693dd748d89` | `d8e5dea653f827805bf915f826cfc374389a3ffd67223a0fcbee4085ca7e7b4e` |
| `app/lib/capture/capture_export.dart` | `ed93ec808e9653afd2890d19e594f38fab63d93b` | `a8fdbba43351c4e93972d8cd37f6610a22e60918330845297e8db3e82c82ebb8` |
| `app/lib/capture/capture_faults.dart` | `20f4bfb3608cecf42230c79bc1e974686897dc8e` | `7bca2bddff04db72a4ae77a837fa062e36057341c6926b2c463084df1ff2b8fe` |
| `app/lib/capture/capture_journal.dart` | `584907fd3d3bf4423b256b1a33eaacb2c6c5c9db` | `e37c024b08637b5f24328c25bcbf938a8d755d572c110fcf18fefb190edd05db` |
| `app/lib/capture/capture_manifest.dart` | `335a905e54e45c088d1b33df6b12815c390bb599` | `e31b65a6f48ee3c619c0fc8c4445b623291c8db2d741bcd05a8194cec17ac284` |
| `app/lib/capture/capture_profile.dart` | `39cdf8a05b9a0420c7631bca63054e1d2ec6889b` | `30770a50fd64f0065fe40ca733310ecb3fd4474abb6bd6c92e7871a61a0459db` |
| `app/lib/capture/capture_reader.dart` | `99d1f67be8c610373b1738ed9bec3755b6f2d380` | `e26b1eb80145fc73e3adb5db3cd972ea2877c986180a4d705130ebdbfecdc1fe` |
| `app/lib/capture/capture_service.dart` | `c905fefa0f9823685516d9db9002cd32bb35a363` | `3a885ef6fd85a8620a38c0b4ae53ef877031fcd5f0736cb8326813147afd4c3e` |
| `app/lib/capture/capture_startup.dart` | `2a97df019da1c9346de99b9071599631dc6582df` | `31e365519f9d49a09df90abc57377a94c086e06b17225dfe29290b946b3cd5b6` |
| `app/lib/capture/capture_transport.dart` | `5cd69eea4f5db9fa9279358d1a96e743203cf74a` | `13da82e61d3a7929225474486f94f979af6b15aa0536d7a8d208f91b8f46e116` |
| `app/lib/capture/native_sync_quiescence.dart` | `56f09cd0595138a8c038b8930c4223e4f2b74335` | `826829371af5390e26e331c1ed5ae7f19e07cd8f5298cdb1a2c203c21663883b` |
| `app/lib/capture/preference_writes.dart` | `e296f185e36f13b714c729210229dbb1b43115b2` | `2442d0683b121c69a0a327dc51fe7f4d6363d2797a499a3dda5d8e2b59f44380` |
| `app/lib/capture/session_capture_hooks.dart` | `505dffc46a6f382a97985f2d4e7bd959177f54cb` | `e98d876c8ab4083c5ae9ab6b636b0ecd7d4a24d762aa78e4e7e95eb23d08ae3a` |
| `app/lib/capture/source_write_gate.dart` | `45faa7dba3600ed871a53334a631976fcae6970d` | `f689d1d7a106fc88f5cbf1e2699895661356003e219788b1e37e85f522bf9056` |
| `app/lib/capture/startup_inventory.dart` | `8c14d43bfaa2642f2ca549ccd9e0f211f6314183` | `3d1ff5936260702bd35fc4b80964ff9bbb33e84d078d3f160375baf1e49a3d98` |
| `app/lib/data/active_session_draft.dart` | `fd42d2d66b619c84a5b461aadb40404db96778e3` | `06fc358b88a9bfb8f965e1928e1d54d50ae6d0a380b5e1d350bfe5fb5edf7d95` |
| `app/lib/data/bodyweight_repository.dart` | `184330d2c529b6f564f1f20ee881afcc1d54f4e1` | `815a693a385ec87b25690d92e9d9d168a76c53ad957c151468cb27a61a375f6e` |
| `app/lib/data/catalog_seed.dart` | `3701a29cd722270502cc3752959e2980a81cefba` | `7f14b5711beaf1ae076d6213955faba2972363afce1f8e52020391a6388cc5af` |
| `app/lib/data/day_template_repository.dart` | `a43e3e825f9a1659cba806ad3a4c2e90d19ad5ef` | `74aac538ed7325b74ccdcf5b16dc7962f714363451292e84939df0d3b3595a5f` |
| `app/lib/data/exercise_repository.dart` | `244ae4a2645e4aaac4d6603e04b0ddc0114d1abd` | `479384025243dd6ebf99b04e8d95de89c00d332a7e17f507a85f5efcc31cd90d` |
| `app/lib/data/finished_session_store.dart` | `8705d1ceb53c71644c25eed9e206a27d1f39e5d6` | `91c62162ad9a52fef700a5227b0a6f103cecf4292e3399f1b66761e37404da5e` |
| `app/lib/data/is_template_backfill.dart` | `205894fc98391b703d5c048636362d9038ca61c7` | `c2b10b83438a45a35397b4c32e3b2850dad6922591b29ad9f1535ede67e1708f` |
| `app/lib/data/json_file_store.dart` | `e71b07472deb4cd2597c456e254f745e540c4f08` | `8d3581c995c2cc1cd6710ed02fe413d10346278844b1485a32d864520c64bc53` |
| `app/lib/data/models.dart` | `5df443d1e45f09f29ffa1c2114e992f88f72d7ea` | `17a69585ca06a44bbed183fe1a357272ded2796eb23d571eb7a07ccb78cff2db` |
| `app/lib/data/muscle_target_repository.dart` | `41cb9476634b233224c2f384d28f24430bb2e480` | `3e1737b5d1b5bc8e76226244fcf34bb22b63086daa17dd449d5d221816f22b7e` |
| `app/lib/data/muscles.dart` | `3627756df5bf317430a3d46b3ae3e8963745bf7c` | `f072390cc848a44929460ffef7b82d89571cb7ed91e745b697312ff02a20f1f5` |
| `app/lib/data/progress_repository.dart` | `faa1154db902eeb2ffb49bb33443e37f3be6aba2` | `28af0bd4534e3f94f24db9e1b279fb35d89c92c992890bf23027e9aa46026a23` |
| `app/lib/data/re_listenable.dart` | `8c665d13433a1dcf5e494580dd63dedc621ae8f7` | `00f976f233d2439e734a80ed157cfddfab2d8147362fb0d5146751b2e45a4f8c` |
| `app/lib/data/session_repository.dart` | `c810af938b7dcba4aebc9e458fa32382708ed95c` | `cd0facd153c68f52e1db039eaaac818dcb6f42c5c2b631c31569b405e8beb7b8` |
| `app/lib/data/session_writer.dart` | `6d23b5d9678621edb9578efad905950cd607dd54` | `2ae18d6f0067ec6dfd916449b32891715e5288bbfb1670937d6cb50f399e9955` |
| `app/lib/data/stats_repository.dart` | `a358da75345f483eb55d709e77d216c453540abd` | `167d4755635cc1adf684e80233a4cda6678f9037318d526b786922d2e56ed152` |
| `app/lib/data/template_absorb.dart` | `c28c950e24d7a744dd08d8847af10bedad03e81a` | `158088697c61fe98ed005ffe44bdc2480f4d2c4dfd3345d10ac7cb369dc97610` |
| `app/lib/data/top_set_backfill.dart` | `28e9d78f114ca0a59e9ed9621f396fd03da7b8cd` | `5f3f605893bce3e5e1ddcb329992838ced9948918c85ad9a80d808e15c6b03af` |
| `app/lib/export/export_builder.dart` | `5cf6ca0e1922b7fbe5a9b57d907edee5868812ea` | `6651b820ae87997e30410acdeca7a6d470e9e67157361b359962b5e1c7eb0546` |
| `app/lib/export/export_service.dart` | `181186cd73fc43e9f98a56d8af6d0eb40fe5c0b4` | `6b7a49b4dcb1c3bedc71bfa54374290310966af40ff754efd36bad8a14c8311f` |
| `app/lib/identity/identity_service.dart` | `ce046deed380ddd7e6397189cf787e1ff87120dd` | `ef0d25fb70e00d0d8508d2b6cb69c5e6953feef73f9aa3cfa6ee01e4a7819e47` |
| `app/lib/l10n/app_de.arb` | `df8fb4a5d10904968ddc0d51170784b38e4f2dbd` | `e30c33ad35ad55108aa05424c7fbd74c0273c4ed2296195b2ad7afe2675f018d` |
| `app/lib/l10n/app_en.arb` | `dfbfaf6c47ea782beb621d2d4b4e408b79d47345` | `68326958b6b295b5b53f2dec43098ae606f80082f44e171ea4a66499f9bd0332` |
| `app/lib/l10n/app_es.arb` | `0b52191293862638f12b2d43ed0fc5607ae5613d` | `f02236be9c3e675dbe49d9d77133533e23c27d7130a3b24103880b32b15ccc5c` |
| `app/lib/l10n/app_it.arb` | `93efb67a9df18f062861af7b46ff36c1959e4603` | `a2b9e6687eef1523f70941eefa4f742826ebf28a0cb332716c2943cd35e43af0` |
| `app/lib/main.dart` | `17ca894aa5bd85ebb1d859b9bf738c95ca8eedb8` | `8d4f11fc80afe1f229952055dcfc1cfb4584cf84765af65a4a1aed5688d24e6b` |
| `app/lib/session/active_session_controller.dart` | `ec77b63d6b499a9d0e4f207df4f6674e80cd4af2` | `6de1dc82b5ca5df52107429572c069e191150a7c28625310971da1cc6aaa9f7e` |
| `app/lib/session/active_session_screen.dart` | `be4960f9a5468e41cc8a1184a8cc46da0a45ddc9` | `5120953e30bf5599d6fe11dfab4ad6d842ff10def33846c870d6dbe258517202` |
| `app/lib/session/exercise_block.dart` | `1fa5655c8e2cc4058d95b028449cb9f9933dece8` | `6180fc34fc4ccb999c1d02328bb8259c1cc3e4152a829192d732b56bee78d060` |
| `app/lib/session/exercise_picker_sheet.dart` | `ad6fc890033602ea685c980b75b44506b7d6bc86` | `2b7f3b1d6f214b3fa7e7af93c1df8bae520cb1404fc54f82a66b4c46ff045ac7` |
| `app/lib/session/live_set_card.dart` | `58e1ba2b01b4d2cc07d5bba60fdd4b9161f48438` | `187ebf0f2d5b844e63f51ba805724bbbe6fb49280b49bb93d9fb3d13d78e9b4a` |
| `app/lib/session/log_set_bar.dart` | `681c3b43320bb08481eabfd52615f4511d9889d1` | `81eafb56188c2609d6bad6e48fb4a4abdfa6ee9d2974065f63eabeded9015c28` |
| `app/lib/session/reorder_exercises_sheet.dart` | `2d0083310ccbfe00570a4c05bda1d8470f979ea6` | `1c7a185c6562ac7c7cab739d084cbd4bf61b0661f4f8ef2bff668bd8b0124b78` |
| `app/lib/session/resume.dart` | `31e255191c2f1e8d15d77f359f8c8f70622985be` | `85be142b143c2470ee6d773f39560d0a7e2c0a53ba87e6878ba9b89d1cb56b4c` |
| `app/lib/session/session_header.dart` | `db51d162f378fdd68043b5c1af4402ca8c300787` | `bd03d30a24311308d576c194c5ccf06e23c8f12c568b49087fc656230a172054` |
| `app/lib/session/session_manager.dart` | `6704e323d01e6c93697fe7df20a2a48ec2a03a52` | `d956a4d7a249dcbfa3147550bd716034719527f5ff96a14632b356920e994243` |
| `app/lib/session/session_summary_screen.dart` | `af43c96adc92b723e7fd247d5fc58c77921e065e` | `0fb443829d133a0d89d4262b043e108aee88c27d6130f6782443a68d8898546b` |
| `app/lib/session/set_line.dart` | `cb22b81ea35c8adfb5828a6fb7cabf3d66992a4a` | `5518ef34c7ac01a9c0d5a9e35969e2159075442f510646be5e7d637244088b32` |
| `app/lib/session/set_values_editor.dart` | `63da62937f5ca73ff5c7c4dbd0138dfd54d111d4` | `99cebfbeac46845966aeb1e77c5303c316ce316553cea7ebe103dd7a201f0e83` |
| `app/lib/session/workout_notification.dart` | `7834c5cee931bbdf544147dd771295557d34e0f8` | `faec3f56c9a3064e044d2eedd562276c12635ace24465faaa3aaffa35957ef4a` |
| `app/lib/settings/app_languages.dart` | `f449676a9d0b7645f3144a6c4ecb1c41ef171b99` | `5f2e8d7da9c2f8e8f15b1482bff7c20de765225532faa2d60e33493462e509e9` |
| `app/lib/settings/bodyweight_goal.dart` | `ec8b110f7ae2756f60ab1fc42a4d44399d10889a` | `4fb7b135bf274315af3d3092a047d3e9c56c967dfc81be47b9c9dfc94456212e` |
| `app/lib/settings/settings_service.dart` | `ac38456d16e104f29ff5dd30c55f41d1e38bf6ef` | `b10d2b8c2d41aefc35f03ebbce425023b23e24fce86cf0e768fb4ba93d929c29` |
| `app/lib/shell/app_shell.dart` | `bd03551cddf372b53ad0f3a6a3a8fb80be9a2c9a` | `de13e2e2d498c00bf2befa85cdf487c70f748ef8fb11874ae2e3e99fc0e5a508` |
| `app/lib/shell/back_dispatch.dart` | `9fc69e25745947c11bf575dc5ad1a73b4df5c6ae` | `16644aebfa30e015fbe8fbd3a73539cf300eb39a9563ffebd7d8b33a9acd047c` |
| `app/lib/shell/session_indicator.dart` | `32b7721572ab1056e600cde22c6e5d85dcb8c882` | `3ad2c5d058753c11578b2b799987ab3f219c2f1c076b8d8d4dc8712eabad8e17` |
| `app/lib/shell/session_launcher.dart` | `438cc377dc8662129494b5b83b4fa92edefecd9c` | `973fa40edb78298db89924c451c3875ec9a89f1037b9a70c9c915489ec8771ed` |
| `app/lib/shell/w_tab_bar.dart` | `61e9f03f054cd77efe7f4602e6cef3c80a61081e` | `9321768900f25c3220b9d06608bea0cc2b0ca64b9a8b16abe07d6e09466051fe` |
| `app/lib/sync/connector.dart` | `1416ef53bae6833cd6e68d2253445f2e8227f61d` | `7bd4f2905fcaa83b13379e91abeaf514ee066665ec05f89df2f9d664fb1396f8` |
| `app/lib/sync/db.dart` | `18966c328b3dbd1d6542350d3c6ea857dda4e8df` | `b8e9ec18194e4a2e3a5e65da4c6b2afee5be94cd5df50dddf98733aa4a3d0efa` |
| `app/lib/sync/schema.dart` | `40d31690a24806109b05c921fef8d4d408ab3bef` | `73ae9f6f738cc40987a327c34051d67841bc43cddd14041029449b28b59e5c01` |
| `app/lib/sync/sync_health.dart` | `8ca03b517759c2b04363b432b8784d7ecb5b24ca` | `cbf883eaeaf622e53b525d64fabf5c5ea0f152dc3621501e6fd5a31c5cf1181f` |
| `app/lib/sync/sync_status_label.dart` | `05cf9f423ae990549c3a4eb8f77ae227b966c799` | `61e0df822b9337f4552aaab38e75e547d2b14b1ed6a9f60ce93e458e21b6ec2b` |
| `app/lib/sync/sync_status_ui.dart` | `9bc14790c86e39529a4e00215b057920e613548a` | `4b3f83e0b85a9b7411bc7040f6566e89f2a7200363b970592de14819d2070758` |
| `app/lib/theme/app_theme.dart` | `7dc6f3b6466d6c99f7d409f0555cf55b706b0869` | `da33111fedf2bd987d0af87c306c5fb91b588506c1b114b09c4e61393cb8ab8a` |
| `app/lib/theme/icons.dart` | `962e37b98d5dda6a63fd231f0f94d81701744948` | `84b4502f847fc2aba722dc1f911cf7839f30d4fbc8eee290857380abcde95e39` |
| `app/lib/theme/motion.dart` | `44ff4afdff45f0df2c266809fc9fce5929a61273` | `3d55c3bc11db7795c834e0a5405ccc5904f2c6351ba5319a94ba5802dda2eafd` |
| `app/lib/theme/tokens.dart` | `20167bbfaf12708d4dc7c536c6ef12fa04741e98` | `1b4c17b7ea3e2686b405fc6134a7b2f8b79e53358515e0edf35f3528b71ea057` |
| `app/lib/theme/typography.dart` | `9e167106d9fe3a30a1e00e72ebf412679f788866` | `6c9e9b35e33cd9fc232d14dbc616891442c493c330a7eb4fa8174603ed14b7fd` |
| `app/lib/ui/add_weight_sheet.dart` | `c682c605bfb88ebc23057ed960fb87d28c7253bb` | `b22de83c1feddc8b11569a247d52d9b563246912ff54194bf6d35a1decdaf9d2` |
| `app/lib/ui/bodyweight_view.dart` | `c03bd6ee5d4aecc3c2a3b3b3f46f84e6ac98d4cf` | `4ab4850a0d8764ba8175c5b0ebb76ef02d0bb6f1b9de11a754760e5acd2ed772` |
| `app/lib/ui/capture_recovery_screen.dart` | `185c27a1bfaa1acbef34106f5526523e85ffc612` | `57c02d7353a43e471022f0a2e40c26c57c8ba47e966504944e0f34264971154a` |
| `app/lib/ui/capture_screen.dart` | `d283136bd3be3d0157bf2fc0c80a53fb9d37a4e3` | `0fa35df66545501a43bd40eb3ac6e6c9bf0b606f079e9c16aad8772904f83499` |
| `app/lib/ui/day_editor.dart` | `9f4df50618df622a32e0d1e62c89a923074d2c02` | `f565e2ef5e7529240cbaab84333a56c50ae334f608f7cfb5efa3a7a96e7cd480` |
| `app/lib/ui/editor_guard.dart` | `8610ea4cc65b19f1c9ce977a0c13b390649fc6af` | `5e2efbd24cf066f1c8bdaadc69531726ff9e6b52e0ffaf25fd94a201fa058243` |
| `app/lib/ui/exercise_editor.dart` | `aa76725272c231e696b0f0cd76296cf9c8287299` | `7630368aad645fdf0cfe28d1c497374cb2abf2c622ef7d90ab819db724973ce5` |
| `app/lib/ui/exercise_library_tab.dart` | `3d2eb863f758c419e4b8a7e974d37ddef00e663b` | `127c939a43662615d41a19623b23cca846e7f85576c2979628bfd51a74f6c760` |
| `app/lib/ui/exercise_sheet.dart` | `22ab9178c80ec221381c22d41aeff8825e4a0932` | `b49be01da4ce52463aa529fd668756e6da98374494a924dc609d906503fae8ee` |
| `app/lib/ui/history_screen.dart` | `efa2246e03ecc48625b9047e9896af589c599082` | `c71579115ea6925eec3425c3fff4a410832a38c58058d40780bfb3c5e5706648` |
| `app/lib/ui/login_screen.dart` | `cfc996a43babc057c15782aa03fa6ef954665689` | `a4569d1f4cc259704170ec4ddb5d8d8de05ee1ca8b87f5a5d811641b5aeb1911` |
| `app/lib/ui/onboarding_screen.dart` | `3be4a46c26bdb4bb1bf3d972af43d2ff1917a131` | `86bcebdf58ae0278d4759f7506256023d9d7e3454f005671d4f7ad308fa9e9e5` |
| `app/lib/ui/plan_screen.dart` | `5b09319c1ac5ee01e2a5f8496d059933d7f9dc0d` | `62978c4a0baf72ee1e7dfb647500588b1a73ebd744a35afd9981340c716ad18f` |
| `app/lib/ui/profile_screen.dart` | `83acc124dccebea159ea5cee9ae992d4b0cedb8a` | `7e567a8aa723780d8476dc62322e6cfec940b038828450878990252bea364825` |
| `app/lib/ui/progress_change.dart` | `6e4ab9da3b6a98567ae60dc79750d95665b34b47` | `fa0cfb1548bc46f6367b8d2bb0b94a58daa69448efef52c726060b2aff961e1e` |
| `app/lib/ui/progress_screen.dart` | `44a5aac8b439ffcbcdb7edb67d6ed45fb94dc4aa` | `a8336959352d3c1e2a21f164d73e81645b4119f7805afd2c7ec081279a4ca6d0` |
| `app/lib/ui/set_editor_sheet.dart` | `25a7730fed39877eff2b5d93cbac69a6da98da03` | `b8eea06874a23847e3b0b34c5590b4e7215c51b17931ffc6324b6d25c789b7ab` |
| `app/lib/ui/sign_in_again.dart` | `de75b9e9cae7f35817bb45e31379cae8e9ccea79` | `2da9fc2a4041e9234b0d9e0f2cd5d72431285a479d404c0daeef725698b19c60` |
| `app/lib/ui/split_tab.dart` | `b57bcde156b3aaea665369bc521880c71bdff260` | `21d7023c1120a93631d1901c46aed7a748efc148083a00eca316acc330e3c461` |
| `app/lib/ui/targets_tab.dart` | `f7f0bf1b9e8a0f52eb7fdf7b171b9ea1cea3e41d` | `c821d7e83dbf8beb70f169f72b493d740ba053b488f5905a0bee0e4f5a9c66a7` |
| `app/lib/ui/today_labels.dart` | `854082e3efd107005bfd5ad913a052e9651b63ca` | `9fcf0d6bcd94e6f7e44f7e256bc0c41c42b008c3c47740550c780f1aaa7b0976` |
| `app/lib/ui/today_screen.dart` | `7007bd64707edc1a9ebe93edda4ba60b7ba2db66` | `7c19d768caef58c6ae34a46fe8ddb186c749b8b8fcfce3023bb8e0391ebef7d1` |
| `app/lib/units/unit_format.dart` | `285228c6d96282234928e330ef2735ad16a9f9c6` | `ee7610bf7f643d679527d88c6868472230261f2a8b2e8b5924966686852adefb` |
| `app/lib/units/unit_service.dart` | `0bc893d5e1c6c4722b603ac58dcae6ad37fe0838` | `462ebc92b7708cd04b389fc9e2b5824290c8687deb04bc8e788feccd763c6ab2` |
| `app/lib/update/update_installer.dart` | `4f593452f2f9578a259a55a657a643760481c0fd` | `30a2c724f1ddc5744136375516a92319f4b122cf44de3c38588f21da3a80fa90` |
| `app/lib/update/update_service.dart` | `a5ed5acd63b9d4929aa4878d0442493ed2601a6b` | `1d04794ba9eba27d0315cb0f3d197500f4c00799980cf6201a68b5b8124d0694` |
| `app/lib/update/update_ui.dart` | `fc6e0ec429fe4f24f871f7b8481de0269ad2e842` | `9477a75db118d7d7c8dc44497eb58ddeddc473099c5fbad2e086d2cb3f96470d` |
| `app/lib/util/clock_format.dart` | `1d50b5af6bc8d93f77736b52255f469f734ab4c6` | `9f3c95f0658a8042fe0e84edc0792f0d654d864458b17db1723fe7e58523aed6` |
| `app/lib/util/dates.dart` | `4d53311358c3e4cfcebafd58ce84b49b39ab255d` | `e1cd2b0af105fa374373a4a6ec96556d2a6c49b0e16b4fb33fee5bf16f105806` |
| `app/lib/util/error_surface.dart` | `c978f4c5ee7891059a6f3023a613a1ac6a50f477` | `be67fd53fc5da40a0a5894ac9642489e298a06d445ccb54701a5910976e09a0c` |
| `app/lib/util/group_by_week.dart` | `9ab05231102e3691a2326a07617f6aac2d65cd51` | `5b4ced60eec7555db3a367f82262ba953f646bc05a86aacc34324e919882a258` |
| `app/lib/util/number_input.dart` | `414857b27dbbd1a1eaf1c3008bf4218e9bcb6bdd` | `2b3fa2cb5c624ee2b9343f6ddbcb285adacfe5f92bb18b3c18c454e2d337a30f` |
| `app/lib/widgets/card.dart` | `f2002bf0b8238e8939c3f5cc51f15c3a584eeb32` | `e1154f4abd2a8aca73bef92e59d8dc33324f2d534d9d51cb1cf4bc7f49ac3b60` |
| `app/lib/widgets/dashed_border.dart` | `2ae4b9d4dd896aa9a25a42c39311bf69375d6a53` | `b5906f395553a673b52affdcf62df0ce136bd0d671f390b8d422ef80bd9a9214` |
| `app/lib/widgets/delete_button.dart` | `d9bbb06494b0382aa6e74a77009ca0f4d877d901` | `2950df59e82376cc16a7a185d55c0d9d3e2659ce624522270f59c780a2de3720` |
| `app/lib/widgets/fit_label.dart` | `7be58fd0febb44eedb66755109176292e32bf6dc` | `344680457da634c50e486282e24cb8b2567528192d0b8232f8dfe9a424738ddd` |
| `app/lib/widgets/line_chart.dart` | `cf481ac1e25de1a423d8c8e950f15d216644cac4` | `be566dea16c9a814a48e5f3967732e01b9b48dd41adaf97ddd96d1839f93983f` |
| `app/lib/widgets/number_entry_sheet.dart` | `fdc003929def0b63d36f721549435ca5e830250a` | `78977c9a3851c3726df2fd3ad11124b9e6f904a2093129a509049139dda15b40` |
| `app/lib/widgets/pending_input.dart` | `ffa9a27b6e08da047939cae15d4a32f9ea3cdfa0` | `93aaa4f78374bd050877f5f1c4fc90bd6056f39cb4417a0972ecfa46119a0d7f` |
| `app/lib/widgets/plan_form.dart` | `a2ecfaacf446ff918f437827057ec06e5fcc45f6` | `c2f0d8e81acff8f0ec430ae54a2d7ddfb7fc58a09602a52f26af168fc37ff36e` |
| `app/lib/widgets/pr_badge.dart` | `5771deebc58c76d2640296bac4bfa15f8cab7b5e` | `50e28b71c72c14fe7fcb1e6ee9c795d09862c0e6a5a327cc8eae0c7682e05171` |
| `app/lib/widgets/pressable.dart` | `02d1cf6b04dd1f5462e5ff9a043e35a95abe2a43` | `c69623b7a8ac1c2ab5124b57aa9b8052db4b60822294459f4b520261942b8371` |
| `app/lib/widgets/progress_widgets.dart` | `82928733cf9597d2e45ac42e6e44061a6ec814ce` | `fe8b4ea80569c7aa1275f813cd7cd45de4b0fb7412a78bb6369465915f4fd6ba` |
| `app/lib/widgets/rir_picker.dart` | `0793c9ffdf6fa4ec2bdcdeb3ebb71cdb6bd16f4b` | `d82d3d2a95c27630924dcc7775dc9736509e041d6cdd2eda663988570e44fd11` |
| `app/lib/widgets/ruler_picker.dart` | `e0ed693eef837ad3ca208cf5980ca34058eae47b` | `2c3ea61e5f4f11c5cc59266381d3da15577f47788abe95dc6abf684d4e07cf35` |
| `app/lib/widgets/section_label.dart` | `cea4cf2d85927d4e2a78eea99463f60aad468d8f` | `d340327bf537b56479f3270409667c7798c2e79526b944d44459898bdcfd0356` |
| `app/lib/widgets/sparkline.dart` | `1bae11beab0ccdcee805cd9cce040ca30303e9fa` | `41645a917a2d9432c59468e63894cd89759dde725097e4c073a63331839d0ca8` |
| `app/lib/widgets/split_card.dart` | `57526c137f902adc442e12cbc42a8565ab204c0f` | `1fcb7ebf60d1267539cdd8fa530dfc5d11bcd5e59d0dcb06f8567773faed7a88` |
| `app/lib/widgets/stat_tile.dart` | `9cdad12c8fddc4180aa6ddcd87d404140a2c6138` | `aaf27195fda3a0a9c390cf7ef339842c2140e2cab24af98cb0d3e435dc37fca8` |
| `app/lib/widgets/stepper.dart` | `cfa841285f6592bd613f98531f5f9e40a80f00a4` | `e43d9806cedd743772fab74e2f032d0eedbb9c48c141fbbfb582c78dea41c07e` |
| `app/lib/widgets/sync_at_risk_card.dart` | `c4495ab078875ebb5ff9a83c8e31b328d27c12d4` | `bb735595494cd93fb81b236d62ead1e4fa493b7cbe9c7474f278a3cfd9279a4a` |
| `app/lib/widgets/sync_paused_banner.dart` | `4dc1b7d9859d5b9d83972e1988193993beae33ba` | `2f0e2b30dee49009d69158caea6e8f203ef606b718f66d4b8fbec42ac90568f5` |
| `app/lib/widgets/tag.dart` | `7fddbbad4b819610fbe6f829d58d218dfbf760d8` | `50c21a69fe0e6dcee422b08ad79242da4814a92c6eba59f9dd563d91fb3b7e6a` |
| `app/lib/widgets/volume_bars.dart` | `e42ebf917aaaa5f3598bf6f4b39140b488591297` | `6e6519f3c59c6fcd17cb00166aa6205d7d4d4355a567ecb40082ea6e8107d441` |
| `app/lib/widgets/w_action_sheet.dart` | `dd61ce440d7458b0953dc2e6b73d118e625f107d` | `08edef051780f471654960d3e9a9554a9d626b932b000511d661ecad71f66ed9` |
| `app/lib/widgets/w_dialog.dart` | `423b2baede3a9caf1d53be386551bc3b8cfad47f` | `e6903fe846f016af5725f9f0e4ad921268f460c99f3721ff629fad238c6c5fe8` |
| `app/lib/widgets/week_strip.dart` | `42fdd072d167a52c4d0ea3e0bf2e41201a9f4286` | `5aca38854c0640b633f93b1de9f58737c05836a369d61ab2f1f48401247c5eb9` |
| `app/linux/.gitignore` | `d3896c98444fbe7288d434169a28c532258a4466` | `5ded4f1a9d10d34bf6ee5beb0711d88ee2ef07b0f07ace9ed77935a246e8eb82` |
| `app/linux/CMakeLists.txt` | `08b3c94ac9421ec66d955c161dc74b5b4ad420f8` | `ef906f1a4c3a38348aa70147c8359570bd4d64daccf38ba2098d50f9156fcfc0` |
| `app/linux/flutter/CMakeLists.txt` | `d5bd01648a96d50136b2a97c8bb9aa5b711f6c39` | `787189e2623313cfee590a0b553338eb9fc68b3af922ddd77c5d39c75f989aeb` |
| `app/linux/flutter/generated_plugin_registrant.cc` | `a2fe04c6ed6696c6a6f332d21cef7c1239cca15c` | `6a0eb938bbfc7032efb4e4fe309114348ebb79172e039055244ba5519866f377` |
| `app/linux/flutter/generated_plugin_registrant.h` | `e0f0a47bc08f30b550b47b01de4c9206b6824dd9` | `00f93bb5b1faefdede8f6065df327522900fb0b8efee86bacf424fd947ed14bb` |
| `app/linux/flutter/generated_plugins.cmake` | `5bcc7aee40ab868d1cbe8fc1190719d85791d0e0` | `728bb14d2f6d417d6aef53f8bb869d44061586c2dfaf54138fb54a081c04c781` |
| `app/linux/runner/CMakeLists.txt` | `e97dabc7028e16c6d9ec74f1e2fb677a93ba81b5` | `8cdcfd911e770fd7d511c97c7bce6559486a815352a47c953f7ef632e236d2cc` |
| `app/linux/runner/main.cc` | `e7c5c54370372a4cdde7288a32733998d87bd767` | `ea23f7cdf74091d63bba29ef60486370b766157b848f0cfe62bd8b1c1695a0c1` |
| `app/linux/runner/my_application.cc` | `66a03360cee7aa4f2dc6cfa0ef97efd363cbfec3` | `acd3ab14ccfca03fc03ef5a6abb88f759c9cfbc0b52199c646f58534dc64b9d3` |
| `app/linux/runner/my_application.h` | `db16367a77d061e7c4b63e46b8aea134ade776d4` | `a4218d7ac0db8a9a6716daf216b2d4fc6bdc7ac647e3183078b2c962ebdfcf70` |
| `app/packages/reps_capture_platform/android/build.gradle` | `dcf613bdd71ff2e3a0af89ff2377fc9fba16f167` | `06fc489cd2ce8dbc3392de58e9837469b7f8a5b7310e0f1e6a5b472e1a38e9e5` |
| `app/packages/reps_capture_platform/android/src/main/AndroidManifest.xml` | `a2f47b6057db70071e9080281db29d78ac165e66` | `bfe643676c7bfecf2683b1ad8044a754bc53141c9e4fc6714ad58c1530937b6d` |
| `app/packages/reps_capture_platform/android/src/main/kotlin/io/github/psychonaut0/reps/capture/CaptureFiles.kt` | `5ec4b23dd7b524d62e2798251d371f8da72bef19` | `6900bae8bcd1a57e1ef2bd3b2981dc0f5a54c4e23d7e4b472d42ac623442dee2` |
| `app/packages/reps_capture_platform/android/src/main/kotlin/io/github/psychonaut0/reps/capture/RepsCapturePlatformPlugin.kt` | `014d3e79c8ff2aff6645f20f959669213ac6b166` | `ab260df632ef03a0f96ecbd811bc87cc1e63e7429cecb3a83343844429c5e2a5` |
| `app/packages/reps_capture_platform/android/src/main/kotlin/io/github/psychonaut0/reps/capture/SourceGate.kt` | `0262e8b04fb55605e8d3bb9c95be03149e95290b` | `595b57074ae2f5397fe164ce505fd439d31e64c17caf782ab6e64b7a9e6a95ef` |
| `app/packages/reps_capture_platform/lib/reps_capture_platform.dart` | `82db75524cb439f91f0f4414e2444b4c080e420e` | `c788d08e6b834a746f5f8a8700ef955220c006262363fe5182bf31ee3f4e02b9` |
| `app/packages/reps_capture_platform/linux/CMakeLists.txt` | `fa5bc8487093248c692e52db615b6d9a879b5a49` | `507d9d97ff1ad81de444409292f895dbdd99cb09090dc99ddc6b649e672f8238` |
| `app/packages/reps_capture_platform/linux/include/reps_capture_platform/reps_capture_platform_plugin.h` | `8273637885f91c0f6ebf4dd87559e907de0d9dc6` | `587659f46b3d768f61045883e38dbe35d327526bcc1bec46705883cc4911b116` |
| `app/packages/reps_capture_platform/linux/reps_capture_platform_plugin.cc` | `9e1187fcebac26516cfa9edf935f65540cecaec2` | `e82b4f29e83fda8c875e2d72812f0e237105a6d513cb907f7858db1c44d5f5ff` |
| `app/packages/reps_capture_platform/pubspec.yaml` | `6e2c39686fe75c63d3b2576d2bb6ebd1c8f19d3b` | `e9b72325c153f4354189e7a4cbd6cab7f51adbf6a7a2e32091ef123e30845142` |
| `app/pubspec.lock` | `e3a4d673a991e61f259e038965a398db252a33ae` | `733ff4921e7a41480bf7485f5a66f1050833c363f88676265ff1adad625839ec` |
| `app/pubspec.yaml` | `4d70e39c8d85e8911325049369d13808dc10aac5` | `d8b3a4fb6ea5ce599d2fd1f84b4606bf87d767aa4acf93c70d281dd8d380e3b1` |
| `app/test/auth/auth_store_register_test.dart` | `c313867d3bcceb3003cca023621b13130a5d889e` | `036dd31e0bd6cda06d49bf3c2e0551b567f05e2a8577c183c0bb24ad475dd52b` |
| `app/test/auth/auth_store_test.dart` | `841bb5d1be1ed44f0649c8a704567698ae5c27e6` | `31029e3e091dcc799f223cdc7d04e5c555fb9a1b2682c193a4dddff178f055b5` |
| `app/test/capture/capture_artifact_test.dart` | `603b3413cfd368617684bb4d3b2211729181db58` | `a006488b50f1db87d835a19602aac477a7966afaa4f680abf343c8e16a03ff23` |
| `app/test/capture/capture_coordinator_test.dart` | `839f51e96ff52e171f1763a83fcf804bf8e67c95` | `305f58dad3f4f6f79173f7b1218115ff1efac4fe7a7724e824e00ec762e3be25` |
| `app/test/capture/capture_export_test.dart` | `0ea8e07bd36b900cb5b3f8bc1604af7ead1f1399` | `3fbee1163db811ad2288bcee68035d916eebc7174bfc71323b066ca3aceed0dc` |
| `app/test/capture/capture_journal_test.dart` | `93659836c50320bb89062c4873124c23f5fa90c8` | `84f232b9396b4ce1713d083e0ec1598e1b13d5094a6c3cde94e176f9adef6feb` |
| `app/test/capture/capture_profile_test.dart` | `39a6e5511ff4ab0c7e4fe76d7be0b25bb5013e34` | `20cc8ee39b4a2982c1e4c5f59e989c63a3ab9526278c1a4708e2f2043461eb6d` |
| `app/test/capture/capture_reader_test.dart` | `f4c4300651e4929caa02be24efc2f04f1aebc154` | `d6a945abd778bb9405c7512d75819b56362a9ab3be5603ee9bd3f943311cd190` |
| `app/test/capture/capture_transport_test.dart` | `1cd54f1141b4fbac1ddbe920b6668fae2a7bc12a` | `22a35225c920f1fd830c735401e7fddf6adbed789b35dcf763a8b3f9844044c5` |
| `app/test/capture/native_sync_quiescence_test.dart` | `e0eb32c17a799ed2f15670698bf089d51df4c7a4` | `f684a80d16d3f374abd4dc750a861e93bdb703c447ec6443b24034a644123703` |
| `app/test/capture/preference_gate_test.dart` | `d0e20e1f22453b188ce7627e7459f3e164c1bf0d` | `c25907c249cd33047e022d6daef8a71b8474e0f71c5a51f12fc9cfc84133de05` |
| `app/test/capture/session_capture_hooks_test.dart` | `200bf957f1c4a3325ba72d82b8243ae4e0cf2a6a` | `d2b24e973b2e2cf22577a49f7f9614da82622f8fc0c4350bd5d88b5508b3bb9e` |
| `app/test/capture/source_write_gate_test.dart` | `07266d4addc54b6914d766e9462b88eb37b4d32f` | `bd1828d0c64d6f50ed9b390caedd318ffeb9db2ac1a354aca2b886a2b3687b51` |
| `app/test/capture/startup_inventory_test.dart` | `520bfdbe7b6ea0a2825f4a6e8f9213a6193b3bb7` | `9b16464de4fcc8db942eb3490ddf1c77b90b3009a6b211303c715f053f6b7a97` |
| `app/test/data/bodyweight_write_test.dart` | `e092d86bfbfa5c5b7676fa4340c8568bd7c06aee` | `1b3fdde7299130526579b75936a66ceb06b613e8a653642e6fccdbf325ff5e03` |
| `app/test/data/catalog_seed_test.dart` | `6c412fef11b5b34fd9614bc01cddca49aa6afdc4` | `694fb4aad85ba9366f2803b84ed659863c2071aad7917301eabdf2644718efca` |
| `app/test/data/day_template_bad_row_test.dart` | `47fc4314e8577d721952cf6790c1dd8af2e4acad` | `7a670a32553d0a972d5b689ac06316f2b3d3e774aab6a9354a2dd99693fefe56` |
| `app/test/data/est1rm_test.dart` | `865654ecf9d128ad266ed43e5c519a363b93fcd4` | `5cf4889137cc969c0ef06c186f637584dbf85e508b710c6e841c6db9d7a69fc0` |
| `app/test/data/exercise_delete_test.dart` | `ba280277e1f3d3371c4d1a2d6d8d6370931fc340` | `bb0063b7e8004d87d65c5a4154a76b0e6dbc750327ad845b46bfe6bb63d36562` |
| `app/test/data/exercise_order_integration_test.dart` | `adc335697c28003fcdc751f5a9efb0c8328ddf5f` | `77a67066a7c899f80ea6661128215ae107bdc8876c7763c92a6f9cc5f2c26f0d` |
| `app/test/data/history_stats_test.dart` | `9ad23b5ebae6d592db267ab73dc6307b86215fb2` | `beee4f403b1aed1b1b77936c55aa7b84a84714d10e57806a06db31be269e5280` |
| `app/test/data/json_file_store_test.dart` | `3f1571cd46148ec052a1cf6dba66fb14088bdda9` | `6657327fb4d274110468939ea1d8121fd4c866316ca666e6bdb74b01a8d5fdfb` |
| `app/test/data/models_test.dart` | `4f7d608085ce25d05f3565b2611d24f344785907` | `86e89936618a90c64ef7c15181e1e8688756ebf923f6ee5eb61a328adf63f129` |
| `app/test/data/muscle_target_edit_test.dart` | `41dccb675d6c3713669baf0444bbd79cd667c5dc` | `818c5d4a1e20fe4bd9209ff8289ad6802ae8b62a9ae4a31afad155b0e81a4653` |
| `app/test/data/muscles_l10n_test.dart` | `3e871fb8c3d1d761f6e664ff5aa8fa7452684410` | `57cf760bf27c35721a96695f733dc37b31a215d57881b49691adb219cfc1b358` |
| `app/test/data/muscles_test.dart` | `e6453deb1c8593fd94f18a471dfe51286e4e4e73` | `88fedafd0f0f1d4fc479a541e390d733c9b6c5c1109682283d53655035d051f4` |
| `app/test/data/offline_create_integration_test.dart` | `0450fec87bcc6df17706424357f2ef64cd6f6dfd` | `00ea5bb3f34e6651a428276043298db82f994617ee99fb887056294ad73379b8` |
| `app/test/data/plan_write_test.dart` | `90e327fa515a7652cd73910337476cd4f6594cb0` | `20942384663968060b869dd3f95d18fbcdd401017ac8f476386e83b6313b6442` |
| `app/test/data/re_listenable_test.dart` | `58445f5b9333f5f5dfc9a15f8c179b55520c6a23` | `0069fb6fd9036223a677de670814177bd969350091c0fedc84c130a069bdd39b` |
| `app/test/data/repo_relisten_integration_test.dart` | `d177e1265b546e9ade86b60348d1eb42d3e2a608` | `c571650c62923a56821fa56243ef4527dc5f8dee21b4c3b38e57196f24b740a5` |
| `app/test/data/resolve_slot_test.dart` | `c6d7d0ecd47acda9501bd0dcb1da2124028db614` | `65c5bb138f56224bcb9d269a52f2a03a1012de020515522f5e2e77788dbf3a29` |
| `app/test/data/resume_integration_test.dart` | `d053e49441bcad1399c70f4dcbd0e27d5d1e57e8` | `fd5016b1f0c267458c7707fc85d7b8924a494f30210eb6e91f3cb22ea5cec7a8` |
| `app/test/data/rir_range_test.dart` | `28e2bba84c0ce1b75fd5e10a21a1baa2409f29ad` | `8bdf999ea8caf8cddcf0e886aab49ecd93c7049ec65d045fda29399344c33719` |
| `app/test/data/rotation_test.dart` | `715b817e950b57ac842d2688e9d7c34ade0f5b87` | `319873f7a14a1cbbf868d0c27a8d1572aa0d999c3f4e2415d08fc30acaf09451` |
| `app/test/data/session_repository_edit_test.dart` | `851663b35d2d46e68bb30b2dabceed24f06af112` | `e0e7b95866a3234e2cfe42ede61bca57f24d4a600c8647a4a4fc41b005ad02ad` |
| `app/test/data/session_writer_test.dart` | `69622ac52d88b15d112e44608338e6867504e2e3` | `5390d630151fe241e3b8e4536c2669a7343d2ff0c758b11909ef665816fbf5a3` |
| `app/test/data/session_writer_top_set_test.dart` | `ca95317b60bb424f15d504b70a7f81187f7efbfc` | `90f667b55a646ba2532b24e229ec401159159491652e43708b09c48ca3ba0fb9` |
| `app/test/data/stats_repository_integration_test.dart` | `ba121963b878939010a2cdcb26e061e8b7292c4c` | `59714976dea57bf23e7ce7612f81421581962698a2a3d5f82f8f0d0b9e8bc7ad` |
| `app/test/data/template_absorb_test.dart` | `e624039541e3997b36dc2e4a28526a394dc78001` | `fcad2afbaf41c11fe43ff76d418850fc8206e523f9e19a456ee6cbd20341e6e4` |
| `app/test/data/top_set_backfill_test.dart` | `37f50c40cd4d8d5b653990d18d506698f5f2f447` | `f98e23a9ac72848eb3bd86e32a9c549e46bf65a4ac66cd570e4c8a0c2bfc02ca` |
| `app/test/export/export_builder_test.dart` | `abf8729005fca3b8badc0b2f7e056c7c6824a87e` | `b0b380af03eaeae521ac6b38925fac9a1e02557e1d406f3ee653768e7ccbab2e` |
| `app/test/identity/identity_service_test.dart` | `0f37bf5b9730354554ba724b58bb94acbb4d1fad` | `c80b89e84ed92f86fd63b1224c48db7e6a449c24fdca761279fae05811be4c91` |
| `app/test/l10n/arb_parity_test.dart` | `ad2743bead3ad907e4d2a97b252fe03b3d7224e9` | `122938cdbc55d711535dee749e79954afb2d35fe0d34792e8c34ee0077f08be6` |
| `app/test/l10n/locale_fallback_test.dart` | `7dbdc8c6c498ea5435fc269e0b4d70a3c45f142f` | `60a0c1735919b6488a9afd627cd56bdc224b1378efef93e38aab910c81436d34` |
| `app/test/layout/capture_layout_test.dart` | `7c84425ab1d001a0bc332ce8dba8330ce4ddff46` | `2818114a0a3e75b7ee98a7eb533b011f1b1bce70a7aa14981e12499ea003df57` |
| `app/test/layout/lb_layout_test.dart` | `1ae9a32c480c0508a8f217354d903547209e4251` | `47ad402b7abe27d3923e59e000ce2bb53c5871f6d1805a96c036a09aebe22865` |
| `app/test/layout/live_layout_test.dart` | `b38011995f416a0e7e08df5cc233e038dd286fe6` | `eb5bed25c2606c26fe9dfbaffb9d9b72a2b8c0ea1f29d8a7cc5b556e2a102674` |
| `app/test/layout/profile_layout_test.dart` | `b7dcdebc5e9f1fa05234356508be1b07643cf8d9` | `a34cd3fb313a8087f20363279001e5ac39011564866b92214b9d8b64eaca50ca` |
| `app/test/layout/shell_layout_test.dart` | `b191d9bd4e457ccf4fea976b6de0800d0f5b860a` | `e1982cdb93871c7acdf7835f7e757ac4bbf37422b91e6e962f38fa888c210fe9` |
| `app/test/layout/summary_layout_test.dart` | `660e91002ba86efe5aa227754821b1f214c73e80` | `8e7b42cd6747f9281e3b3d3445e01e703566918b54166fa87063524ef16aaa10` |
| `app/test/main_routing_test.dart` | `4604c0ee82131de1756f1328b7af1f185eea7eee` | `68b6122e4f5c3ef6752d4cd7b489501c8b129a01b13df8beea978884ce462b42` |
| `app/test/session/active_session_screen_test.dart` | `b35ed2b00d52e65e2a96fe419fd80b4990be45f7` | `531c3315efe381c32e56c34c28b2a01f0410e28183e64b407c26ad628548f7d9` |
| `app/test/session/add_exercise_button_layout_test.dart` | `e250e8028db4b57d4e23585e920069ccb586b3fd` | `ec26b3035ff7c106ba2cbe145ab3c03afaa29fa9ed617825b131cd7de5322f19` |
| `app/test/session/build_model_test.dart` | `ccdbdb12e97fa966dfd03741d836f4a68b182ddc` | `5264ab8fe9102fab50fa45f1bc521052d4dc815b39c99e005bf0bdc186cbf10e` |
| `app/test/session/controller_draft_access_test.dart` | `f99a7be19f6d885688e1f756ce2dbf9144bf9d47` | `ceb5af88214c4e76fa4638c99e66dcbc845ed1da44949ea1c6c9f9a2951f16b4` |
| `app/test/session/controller_edit_test.dart` | `02e9ace475529181fe2b47db1640ca17a478b09c` | `ea47f73f47a5ecf64f517257ac27d30466874d643becc8ca264e3f6f6ed7e977` |
| `app/test/session/controller_live_set_test.dart` | `4a705379664627a81f7368cf7740423f963e35e2` | `89f8011a6a363abf4c1f03ed63206db4a8b140e7a14c60d2d914c1ddb99a5b8f` |
| `app/test/session/controller_rest_row_test.dart` | `42924e8b572cf360c5c55bc51b47db9a8abde64f` | `c14d92411268505b3c0c3aff8256f9ff0b6d422827c730b36bfb7b79a534b880` |
| `app/test/session/controller_session_lifecycle_test.dart` | `dc77945ff33d116cb56a3e177d3175661dca9924` | `5ea2fd913b18e71e53a5378efc17603d3a85feb7a41ac697f16b708c388065fd` |
| `app/test/session/draft_json_test.dart` | `ed33a578480c48669ee4c8edf4ca4eb3aca5c72f` | `2781405e9cc84732abbfc72be06d21f3180709db263ba9dd63ff6b0d91a3a376` |
| `app/test/session/exercise_block_accordion_test.dart` | `1290cc791fe9c8a8eb1861cc2bac68b8c50394d7` | `8e22a4149c1aea49b00e5d744203875b63f5801814143aff11b63b9e21ade6a3` |
| `app/test/session/exercise_block_badge_test.dart` | `00cbe60f7814173ad2f56d6c6e8a227008a6fef0` | `5073a4789f32b71496aeb2faf905745c9a6002f74846de401dc52425f532c95b` |
| `app/test/session/exercise_block_edit_test.dart` | `62922df6e92adee94a67990c928fae795b25f966` | `3c99d4012e4d677c2dfbdf27b3e2b7c98dca44420898c7f2389a15730c05f9f1` |
| `app/test/session/finish_resume_test.dart` | `33948b5e724980000da16da24c7b16aee7433967` | `5e42d0281480c77f6269366cde223bc721cea3a9eb55831c85fa72c693f571ae` |
| `app/test/session/finish_workout_test.dart` | `74a79f27a49c550e54753b8e375ac4c1dada8999` | `0ced695a9bdfd936654c8ff50f745cd7b397531a747d5989c43a56bac9aaa544` |
| `app/test/session/live_set_card_test.dart` | `e34319c7dfd021a740338ac29e61f6b604bfc7b1` | `37b16058628ae5b4c20107ef82094eb8c9a4e2eff0e82e7ddb03d8eee391246b` |
| `app/test/session/log_set_bar_test.dart` | `bf170d328fa63b79926a54b2b637b921d768008e` | `ac5fe018fa4bb85bb213c18f7087acd6e73175562d56505a5b3dd52ab5c2db73` |
| `app/test/session/notif_strings_test.dart` | `b30aaa586f9640707087beada8aa0c0bbcb5b614` | `ecb01c408978af4c13b4ed6c2aac2ef5e1c350830972a909f1c8811335108368` |
| `app/test/session/reorder_exercises_sheet_test.dart` | `0bfb359371330e2e170be58368ec71662f49921d` | `74899637690b536417227c2ab8d29aa12cf508a1d84b01f20d1a7f4c9b19e746` |
| `app/test/session/resume_test.dart` | `64b2d596fb6f5ce53299f6ffce8dccaa9abb514d` | `1f91ce02b2f786617bed61a539eba752649fd22b6d66e138a5334655c0bb8aff` |
| `app/test/session/session_header_test.dart` | `d0ccb4ffc0d240f74cae9a3dd945a4d62d4b0862` | `b7ea3b881dbaa04a98d90fe95eccfc07bc45a82d868eb5beb7eecff8d70cfcd5` |
| `app/test/session/session_manager_finished_test.dart` | `45ae79b2605c72b960c9ca564d823dee389008cf` | `c4aa4c35cac6ec358031431c2d4fcc52ee6c91a1d61d803b6ca9c6660c67f053` |
| `app/test/session/session_manager_test.dart` | `d4b28be35210638b8a21967b712f25de76f93738` | `00af24a8a17a2af62b919fc294dbc4fe83902cfc3131e0f5553f9a3ab4b8be69` |
| `app/test/session/session_summary_layout_test.dart` | `dc5a01e9264045737fe88ef15b6a710e95a6b722` | `4b78125bc973f44d650c3d03f435f41a3b039c9bf9978fa86f60dbe9954285bb` |
| `app/test/session/set_line_test.dart` | `2472e61005ba7e63e3b4ff8f13a7eaffcc405984` | `9e85568d27b565b0db4e5008e0171ed4420d9d37cdc53354b4b4f5941faf318c` |
| `app/test/session/set_values_editor_test.dart` | `77c3900668c99e2dcb76f11ba10928e34e9d7be7` | `e92492e8f67195b21f45d00b06528367f835c87a88221be5a7d9e0acc9c8ce4e` |
| `app/test/session/workout_notification_test.dart` | `0b75fe30acaa56f8ce3bdb5cd569a2064c2b6ff3` | `8619949f22de21560d1fad62fd09633a365035bdf5aacba47b9702e15ab85ed2` |
| `app/test/settings/app_languages_test.dart` | `c1dadbccf30a4dd27896d944dc3d11cebacb2baa` | `741868864109ab6004362a88bbc1ac70339e3bdefc8484145721233d4b9b7584` |
| `app/test/settings/auto_check_test.dart` | `87f356ff4d7f469f08fb5ef3ec7fc2be210a6646` | `af5ad1334f38bb5f04c6de87d99d73beff7c700024a89bdb49678e8632b69069` |
| `app/test/settings/bodyweight_goal_test.dart` | `e84f51157cf011f4ca8402fba0494a740c490f14` | `70aa6000b44ea2fa8af66b3914a2448a376ddade10735f50f77a7640c5f06618` |
| `app/test/settings/initials_test.dart` | `67d75b211f9481ac1eb941109fd12c658d8fc684` | `a4a242bfa490fe5c0b0ed7115e49c64224eb919df941e29fa820bf402273c719` |
| `app/test/settings/locale_override_test.dart` | `91538aec1160d57a489fa60bdb8123319182110f` | `6ccb5b993a47665cb37e7b40b60f0956b9c810de841fd97e31681d43ad3a8c75` |
| `app/test/settings/rest_defaults_test.dart` | `7471eca2a17bab0995a8458017eb3c329e9ff96c` | `b35925c1232c67aa8d49907816ba37269c5c5742220d5c3118fc952bdd4c2964` |
| `app/test/settings/settings_test.dart` | `005c9b107e21554cf8e65a85bfb6e774e1fd735b` | `9fa004c3095143d64add375c1702065cb50f2a5d5e0693faae80c5e379a60fbf` |
| `app/test/shell/back_dispatch_test.dart` | `53701a65d3c4a994509b81ac83005ef01577397e` | `4ccfe51566a9bf95d93b6b5c165476b4dd17410c6b2ffbee821e332ac4ae4738` |
| `app/test/shell/plan_discard_test.dart` | `e68d67bea524cf7cbe71f0839648786bce1a61c7` | `ec3e4c4d18e13a12b203a8bb37da72343c760e7f562e7b55ffbda063cfee48ff` |
| `app/test/shell/session_indicator_test.dart` | `c31c69d54d8072b098711db4168d4ac71747311c` | `65e8fba5632de1d654ea9a78be13940d6c86490b4bad24edf37be05ce5076e7a` |
| `app/test/shell/w_tab_bar_layout_test.dart` | `47371004d8404bee98f03e6fd99f5380370d875a` | `b761b374d0e5c1e21a09b0dc63303d2c04c5b644674bb2222d8b6410f28631b3` |
| `app/test/support/app_fonts.dart` | `648c69a509ec1b22ae0d0ea01a0087461e21eee4` | `4a0a85693e3b29ea027fa35a458c6ce7f829dedefec9985f23d945cd7af02abb` |
| `app/test/support/capture_faults.dart` | `2f6481d2b778377fb54c503fd06839e3befecfda` | `e3166986ed9dbb4ef0bd9cdbf3e2092bf31d8e5b8cc8be4726a1fcd5b5f8061f` |
| `app/test/support/capture_fixture.dart` | `73a690313ee85029cfba4fed23b2f0240e402b7e` | `0c4909402ff97748dd8d33949d331a76da5aba2707343d6dd3be6d7e76b6ee6e` |
| `app/test/support/certified_capture_fixture.dart` | `4f29e611f3b15c5e444b893a106194464af124e3` | `927880251f656a70a743d03f5c92f177b9814b619cee29b3c11303cf75ce78bc` |
| `app/test/support/fake_capture_files.dart` | `35a0c119fc0de7cd42fe6b35d9e5116da5267b22` | `676f0df40fc31496aa4e0444fbb6b1e56335b156a59067d20b8a4117e9773eb9` |
| `app/test/support/fake_stores.dart` | `e757205752771acd80675b972a8b0ce0643e71ae` | `69cdde6888c20bffc810eb508a4f99349567b61f1c594b3551f4ae580357c21e` |
| `app/test/support/gate_model.dart` | `f228f6b065586cff4ea4032d58a0a73f090e0b3c` | `b467ef1378f10a33485715a6b8af0dd946bd5fa39ea53fd66987c6a9f0763edc` |
| `app/test/support/l10n_harness.dart` | `0dbe623dd325c6859c64c9564ccb43ae463d7738` | `d0e4100c9e38a0a6a9c1087de4f13ac01a01e129375258e40be8c1a42e055ba0` |
| `app/test/support/layout_expect.dart` | `b89950dbbc0e543201f021b59ed3e99aa638ff0d` | `c506a07935ec10138c3029856414eb14f2ef97b32ab430b5b85b27c9ea58e074` |
| `app/test/support/layout_expect_test.dart` | `cfb21386b8013df37525209ab6fb5c1d4b06c0c8` | `312aa302151b718296b542705f0e95e2de39b30e148105ab5cf3180e0ca94bd3` |
| `app/test/support/pump_until.dart` | `3704f350d98867dc9e8f9c0dd4b5d4ad43f5866a` | `6cc580832df899ecd668bf7784fbeecd5d380dc73c4481249ced485d952cae91` |
| `app/test/support/rir_expect.dart` | `2df596f76791f62c1b491cba53401e387185be8a` | `6edc1298f9501f9260d4e575ab27971ed46dc11da806f58e5fd4509b6309ca72` |
| `app/test/support/screen_harness.dart` | `a775cedf55bab29f3fb1b397569e73340d2f984d` | `9702edc5ffe57c20451f21686d00854c7830a00200d8660a722f28ed7de3cce0` |
| `app/test/support/screen_harness_test.dart` | `943e0e253d4b602f9a179fbc2eff442b7a6474a4` | `79c6278b74cb42e9326476ac05915ca2ef7a8f90fb5e0a97350346f7f1d21d7d` |
| `app/test/support/text_theme_slots.dart` | `91eb88128eca9866844499d3ee81630be1b61908` | `c1da69ffdc9773d3fe6caeb2ed8b55573e0041429c05ee80d54c1cfd87a153c0` |
| `app/test/support/zip_writer.dart` | `28b58a594039d6b3fff3fcb7874cabdcf8ffd792` | `7c6a37e71cb39c88d49d201bbe442d43156afeaf7c3955f8520f57a44aa93b5c` |
| `app/test/sync/connector_test.dart` | `4308fdb6a50fc178ecda25678a444cc6ea30ff3a` | `ce5dd06c73f44b6f6afec718eae9fe19f80d9b1ddfc4e4f5ee18fb9d76a1e682` |
| `app/test/sync/pending_upload_count_test.dart` | `81be1d6190e74bdfeaa76bee11b73174f8737fa2` | `7ffe3d3dc868b929ad668d31c8bee22e3a3e34774f9d4cf16de1954ed1756683` |
| `app/test/sync/sync_health_test.dart` | `93cd4fa873c6e80a56f09ba250a687af9d410963` | `b73b2f0cfe032984f9cfd436b4a9346394e2162690bb462d6911f96deb5fbc05` |
| `app/test/sync/sync_status_label_test.dart` | `230dd430b40c1bc702f2ddded15223680af98335` | `71831437ae973642090e98720238cdafde05831717e12bf7c4dc0bf0480eb91e` |
| `app/test/sync/sync_status_ui_test.dart` | `a4e86d88ac3e8263d7e7cda420300df6fc95434a` | `17842fd559917864410d79d7c9d5a027ef99be01dce94e6866af0b22c086593f` |
| `app/test/theme/accent_text_test.dart` | `5b69af1b267901daf9c438e2171196a02c11ee5f` | `1895b2d9d8318514a04223f85dc2a7e4ffbc4550ba049cff778d12a414cf7993` |
| `app/test/theme/accent_usage_test.dart` | `1ac56b14f54d2a6d388725073c20f74e5e95b35d` | `7979cbbc92879e6b114f8afba66c9ebf5a1ebd5530579f2eaf794a2e167c9dd1` |
| `app/test/theme/bottom_nav_inset_test.dart` | `1de03954a6fd64c0dece0b39e8554653bbaedcda` | `f466d1d524c24f77d10229d692ecfb04db26a3f2a88a1c30cdef501a9820bde8` |
| `app/test/theme/bundled_fonts_test.dart` | `7aaced3d154af34efac2e0db1cd642219c23e295` | `3b51f8de2a6f80036a04eb2a525e9c0131eb962baf2ac4905c5b53ebdfa6e3fb` |
| `app/test/theme/font_family_source_test.dart` | `73aa61266c2a529838b4afe574280a386aac33e5` | `26139f90340f70424aec9ebe0c0ee7e9d00073bda9f27ea494e19c753d0676eb` |
| `app/test/theme/theme_fonts_test.dart` | `1901a316b6c2cb48f074b3f43c15c2995807d94b` | `23c5273c99cd44ecbf1f74c9b4cc80acfc1e71cb533af929e3c790a214b6807b` |
| `app/test/theme/tokens_test.dart` | `10515aa6010d14a02a702fb8ce880a4f77ce5ef6` | `089c41fb2d64a309c86daea3bcf47a096a6354159369e9753e5b6cb7fb188229` |
| `app/test/ui/add_weight_sheet_test.dart` | `40bcdfb075f0f6015d827a88cf049b7f6e447ddb` | `be710b032b8b724e18ffd714114a72d254adbd1ece86eed39852f678aec95c84` |
| `app/test/ui/bodyweight_history_card_test.dart` | `8ec83b9c0b09db9cac48349e4b3091b559fa778d` | `6a8510dd31d73a4b303333d9610dd981882a0230c3bebded4c685790bc783766` |
| `app/test/ui/capture_hold_entry_test.dart` | `0d95630d16dc5a435dc1e9f2f5b0c8b66e7a5e88` | `5882497b9026f7c4ebc0439adb09b7a78bbe6ef0fd4cc6f4a592ef0629ee4adb` |
| `app/test/ui/capture_recovery_screen_test.dart` | `74cf19c23c9f5513d6dd1b8f5b7b4f2dc225f15a` | `7c1e5b7d6696a939b5d12c31f5b78c500081a11ed720e5e45051f33a1cb71344` |
| `app/test/ui/capture_screen_test.dart` | `5a0634d8e6ffb8ae5293af632cc1df49e713ade1` | `48029b49556988b249c111016248abd911572d2e3c154ca9b6f7146e8db82976` |
| `app/test/ui/day_editor_slot_row_test.dart` | `8c87b5bc90d33aa7bbb4064b8053a210173ec113` | `23eb12d7a27b0f1d8b0e876109d4167434ede4819fa5995098b48374d2930273` |
| `app/test/ui/editor_guard_test.dart` | `1e2548e7d13ea54b99e9a1792a76983e4c66c858` | `9106824a4cd6328017e55b398475c14e471b23b1764fa60e58924c43b584789a` |
| `app/test/ui/exercise_editor_rir_test.dart` | `87838b6deb5732d24348074bef3a5a43d6f4863d` | `ba68c69038339054fcf7bcbe51804b2fca6b4d090ece9f299898dbf985c4afdb` |
| `app/test/ui/exercise_editor_start_weight_test.dart` | `20f83867c19edc4a4f6a4f07e6370512f9e8f89f` | `47d0cfab8e043b9ff6e29e9740a7e3cfcea3d6c9bb73f6b42f95382280277736` |
| `app/test/ui/exercise_sheet_test.dart` | `04bca813ba2073580a2e1859b8255613b13f0f74` | `166192f011efc2724fb32448b212aa3aa9639e9a5a937e2f7a7986571b4d57ca` |
| `app/test/ui/history_layout_test.dart` | `fa88299b32dd5dd79839541ad4da300f8f2f1758` | `628afdbb9c09f3bbe7b1776a1b7592f948d792084df0d8531dbf0cef3d965172` |
| `app/test/ui/history_session_card_test.dart` | `085651a47bd28e4921bd0cf0c1eb332e1e3e6ecc` | `5abd3029027fbe2a5afa50cee2b46feafa24f9011673db752fab12a70394e5bc` |
| `app/test/ui/onboarding_screen_test.dart` | `73103b932336ede20480829c243e9b4ef16095f1` | `04f07a088920531ea049bb282644a27f4910b096522ebcec2bb1195f10f3f5ca` |
| `app/test/ui/plan_editor_dirty_test.dart` | `7b8789780857db06df714907b1754147efde062f` | `7fd84d9bb725e09a6a12fea33710d39f46a047cb38162ab424f432e2a205c891` |
| `app/test/ui/plan_eyebrow_test.dart` | `1bb5475e097a1b9a75b6ac5b4e18afcf4890640b` | `052f4926733247d67355b65775f393f36203763a96cf0e91ccdb36d0c2cd2ad3` |
| `app/test/ui/plan_layout_test.dart` | `927f479d185d63b7add680b867ac20d339ab46ca` | `8198f3ef7ae910565acdd0041f5bde635276d4b30e0bfaf3dc2783650b3f0c1f` |
| `app/test/ui/plan_profile_layout_test.dart` | `e7f41510245adb7dffc5c0a84eb21676c85167ce` | `ecb5dfbbae4951b4e3df32ecb9b0d78d90298588a110195b63525cdaa487bf15` |
| `app/test/ui/profile_header_test.dart` | `cd343388662a4d3877d257cbc65b25a3f4630c62` | `cb61703f0017f250e57e5da9cf702cd610d35bd65cc41f5d11c2562595c821d6` |
| `app/test/ui/profile_layout_test.dart` | `edbbcae77550bdae88310542dac68d50602874a5` | `82fb6856bb307a17a9f70cb61d734ff6646090f253623ab11432343196e4b829` |
| `app/test/ui/profile_pickers_test.dart` | `94c8f3e4087883384d3a6498eebe64f0cda0b6d7` | `f72bbe5a06d218a839b910ceda376e5e6f1dff25718e0bf228661e247a9b9186` |
| `app/test/ui/profile_row_tap_test.dart` | `657942ca7ffa0d7a885b7fedcf93d2a28a6349a3` | `d08c2ac0b50ff3d1bd83954816f3574e6db694043a162b813638b978c624f5b3` |
| `app/test/ui/profile_training_line_test.dart` | `5365ccba1171f035dd89ed3593fb6f587be818de` | `4b4091cdad8fc8ab53c5529b8ec80cba1e8582c8cb1624e60a7a2aae1d3fff71` |
| `app/test/ui/progress_change_test.dart` | `6eb3350447318d75bf47a4afa5d6456d71d70604` | `ffcf7b9d1e78c3425d6e9ac2b5c1ef9fa7781fcadaf49269debc6d2be62ea1c3` |
| `app/test/ui/progress_layout_test.dart` | `27b0161ef9fbc78e794303b771de2849ae4984b6` | `635f65ba2b45c2d098a7d323d6fbaf45c2fd11902fb5b027dbe1ca0ac7ad2f9e` |
| `app/test/ui/progress_screen_target_test.dart` | `e286fa2981df0e5bbacb297f2743e4669bad7e12` | `3b060929344690575e044814c73546bda074b8ef3e2b2fa75a68394f0ebf6a0d` |
| `app/test/ui/set_editor_sheet_test.dart` | `7fd446b95b8e91c4f7fee146555ba2fba3297083` | `f9da2cdb6641bb58c34d6c0695a07b4b117de01d2498e1a014fb318ab502b570` |
| `app/test/ui/split_tab_test.dart` | `6422fa2c6fbd9dbba6a99088cc79357a3033413b` | `49fa5be194d34cac62e28aebb6c53a51226e343719c4f4e40090ea4c73b1a47c` |
| `app/test/ui/targets_tab_test.dart` | `e0f8c2d3d1d68b4c2953ad33d1c8e1a14e6ee388` | `58e16125aa01b36f6a52a57e043362e84deaf7cb68bbd5efbabffec949f65143` |
| `app/test/ui/today_labels_test.dart` | `1f88161afdbfa7517f60ad17f30ee55b86dafc57` | `bed1b4b67af1c994984cdaf09376ff81bf36a27726938ba82597ed3a4e692e93` |
| `app/test/ui/unit_display_test.dart` | `417b80816dfeff1b790ab8dfd81cea6cc11902ff` | `65b6ee81d74f251dbb944414d615c4c47182baec7f1b158feafbdfac7b3f5d4c` |
| `app/test/units/unit_format_test.dart` | `20709fb68ec6e194316a55e65878b6150abbe3e8` | `6e6133c5de5c9b71ee19a5702bca25bd13f5277f69b743f34bfae3394cc1c350` |
| `app/test/units/unit_service_test.dart` | `c493e878d17a7caa3c8df5039e5140261cff6f25` | `6ff2c92d36d621a647541c09de48d6e0f62a2807d96c741357ec55866eaa6bdb` |
| `app/test/update/update_service_test.dart` | `87c6b4ebdc31d8a0b3706517e0c7543b2378fdf7` | `55a7b8d30b7b6b87789b1c6230ffa0347293dabd4402808061f9cf59e0c04f10` |
| `app/test/update/update_throttle_test.dart` | `3156616fa13b11808e183ba26be778253f4d09c0` | `a34ba11b1def0c9a8692dd26daf23d136b0df09e7e4173bf529d7da0d3bb13cb` |
| `app/test/util/dates_test.dart` | `3357b2e8f6dae3c0dd3b666eeffa09fe26282801` | `52aaa48b128443569667a01163a7ad3382a79108064c62bcfe417c60d9122f0f` |
| `app/test/util/error_surface_test.dart` | `4aae9bd96b75fc079263fd6c482f7e33be10db8d` | `1d746dcc15f366aebaa8f4e703ddbb34c9f4a1a79a401f33b1a216971fc910c1` |
| `app/test/util/number_input_test.dart` | `46ee58773ab7840bd29cd5e5131445a0d6d2565d` | `160b24c115c8573f1e34e5b3a55dd6795b134cd682b898c4b5f0e9fdad1ccf5d` |
| `app/test/widgets/big_stat_fit_test.dart` | `285fc0337d36f759fb732d649a922e140ab3c5d7` | `263dc9d8130d2a7ed03563c9ea6f207fba692a016a217cdd489a4eb56f5bbe73` |
| `app/test/widgets/count_up_test.dart` | `f08e11458099ceb1b9e99d43de09c26b2b09432f` | `41393b1972c4c9f199a06a0f237f69e73503631509e38a58d3323013b6b70a2f` |
| `app/test/widgets/fit_label_test.dart` | `80431bea15d9121481a3226409ba725f49410cca` | `701b5e545a7622c103be6d760c7219479fcbe56cd0118a33d6c594f35faa8429` |
| `app/test/widgets/line_chart_fonts_test.dart` | `a27b9d471af6b64c22e448fbb824579a1c8f56c1` | `155d2d2eef53c2e3f73c2fa584ba34f40a3d407dca963b322f9bf5033a6bc0f1` |
| `app/test/widgets/line_chart_math_test.dart` | `b254ee1dc5dd6676078894dee94d99ba54750c5c` | `e059857a48d0cc4fa6f3ecd69344cd213aeeec6012de9a13856addc2ee40a014` |
| `app/test/widgets/line_chart_value_label_test.dart` | `960a5e37325abac7722f6dcd4ffee018ac3f4ac7` | `ebf64beb253ae97f75b8722a1aad0e844a8637d1adc7d634de88a03404464308` |
| `app/test/widgets/pressable_test.dart` | `fd171fd7ba0c494b8b265c847b197a36cfb1a22e` | `03043f1547ada42a75eb94ab8d3039b6e0bf184699e3339077152f5d802cf6bc` |
| `app/test/widgets/reveal_test.dart` | `3437e4f365b16f3a27f39b3a4f5d71a87859416f` | `f192e3af7f00a85fb43ebc02833a19d4260740285571f5e248d2de736b2f757f` |
| `app/test/widgets/rir_picker_test.dart` | `5c153fcd57c8de6e42514284440630986323a26e` | `e49291e3c46135bd3482e9a5a204e6cb4aaf7bf3ab737cde7b43971e9e44a689` |
| `app/test/widgets/ruler_picker_test.dart` | `1603236848e0e5866d9bdda557f4a2a2ad48f6c3` | `a03473213e9cee3ac7c9eb795e495162f80aca3d3cc92a9eb4ccffc15e11bd7c` |
| `app/test/widgets/sliver_recycle_relisten_test.dart` | `b2d3778d1b02371a368739ea003fad7b57f1cbe6` | `611830a2f6cda56e9949359102fd46ccfff72bae32db854756e8bc6be528e2e0` |
| `app/test/widgets/sparkline_test.dart` | `31b047f48efc0a9a4b2c340584f0fb25a1bd752a` | `2b5e83a72f35bfbe95f6515cb43a2712be0f7b3fb50468c84da25563d27d42cf` |
| `app/test/widgets/split_card_layout_test.dart` | `009777ea7ebb86221be50108ce53ee154e32770a` | `09c31a8924214a874618dddc3f04f5e979287ccde23a415a98d25d40d775204f` |
| `app/test/widgets/split_card_test.dart` | `87704be1f11e96dcd544b7fd137dbb9b488dcff7` | `5d650a4f6367502c75a47137f1c93e5ff65b61a0b65ddf6b5b69a9fd7a25fc8b` |
| `app/test/widgets/stepper_commit_test.dart` | `aaebde7567d98f307431daf0fd4072c2f3c390d6` | `b128ade69ac610ae434933b9a928cbe933d02b3e015f6a98a9241fc3c015ccb3` |
| `app/test/widgets/stepper_input_test.dart` | `a251ba4e9efc394f73af4614cbb3889afbc9340d` | `a4add596cb8c33d390b90ca9ed651ed40807da10de1826e6c8aa185e21fd39db` |
| `app/test/widgets/stepper_targets_test.dart` | `ea006fea5a34cdd88f276e7b61b3ee57dc12a3e5` | `3882b4b23673650b026bdf64fd3135f9057f9a3e35a7355ac386b5481b5adae4` |
| `app/test/widgets/stepper_test.dart` | `3f3e0887ac4dcf6640b280e7f9c4de22f8f65482` | `e8e3c0b11529dcc55c744003fb63a2372784221f6d8e8d8a11331ea7d8c5e105` |
| `app/test/widgets/sync_at_risk_card_test.dart` | `9bb7ca7800882636fd183311edee0c785f02a7f2` | `50875552dfee264ed653b0169a30df47f832c7ab17b2adac214707441725631d` |
| `app/test/widgets/sync_paused_banner_test.dart` | `b98ee76f1ef4a347a91bcfaa1485953e334c6978` | `ce2f960eb5c523648df3931047d147394eb799ad49a842dd56e0761e2b63fc05` |
| `app/test/widgets/tap_targets_test.dart` | `add21b27311d37f849f97e3a44b10db4ce13e732` | `9dbdcaa34fb89124dd18beb85a5607b8d28a797d7fe1041965c2a10243b7d8c5` |
| `app/test/widgets/today_layout_test.dart` | `da11469589c0817d380dd42ba4b9d35d2fc81477` | `45e5b7856e3f9d6850c29b973ad0125b60cc17bee3d84c9001c34fb998d2e8de` |
| `app/test/widgets/today_widgets_test.dart` | `1b593ca252f1db709724f730452c1c08ef3b84ee` | `cc4e1417432126ad22ea0842628cd15095056d5f9e0fb823136831c63bef58dc` |
| `app/test/widgets/unit_swap_test.dart` | `e1522bd1aa110721c7818ac3a5c565a25cc87f96` | `837060312a84051af26b4ab99ce506e432ef416cc3985152e53c7d59c3ea9a3e` |
| `app/test/widgets/volume_bars_test.dart` | `e1ed8e89f40decc9e051770d756831f5f6c37658` | `7da20ac5b5aee3e74c05c7b81c69e20d8b4b5d57809fdf952b634ee9d2ec1e6b` |
| `app/test/widgets/w_action_sheet_test.dart` | `87eeb6626ec7fc4e524e016484766c673ace65bf` | `051bed17e542dd27dcd4a0d7b93b9087975dc9220bb690ce7fe4d7726f3ac362` |
| `app/test/widgets/w_dialog_test.dart` | `bf68e8e04d9b2cf0ac32100fcc8d142d7e242348` | `10782b5447b5c3e211706bedcf004a4b41b61bdca80f5ae0bbf143dcbf77f4f9` |

## Assets and inherited notices

| Path | Original SHA-256 |
| --- | --- |
| `LICENSE` | `f47a1b856bce9399c0f2a2b45ba50d1ff407d4a64c28684afe10cde2d21e58a5` |
| `app/assets/google_fonts/HankenGrotesk-Bold.ttf` | `753c8c35eee400eb1a46e4a46012c1e50a1e3b95fe7668cece45411d7d957b47` |
| `app/assets/google_fonts/HankenGrotesk-ExtraBold.ttf` | `0be566fab5fdf4b52b257bcb10f7f831e17a74f73df9f420db4592676a5886d3` |
| `app/assets/google_fonts/HankenGrotesk-Medium.ttf` | `6343cd88c58a6c2f1156bbb86882e0c3f04db34be2bc66e7a294ef5c0a55f4f5` |
| `app/assets/google_fonts/HankenGrotesk-Regular.ttf` | `956414e58193ccf0e310474863f25057523ad3572d5c9d6ba75ddf77b3babf12` |
| `app/assets/google_fonts/HankenGrotesk-SemiBold.ttf` | `6dd6e94c87b1cfaac4fb7c3a50827eca02021238e3bb02d7a00bb5a94ea070a2` |
| `app/assets/google_fonts/JetBrainsMono-Bold.ttf` | `b43a7dfebfb8816fb3859f6a7932824f594e115538ccd3f1ebc0ffc231b0acab` |
| `app/assets/google_fonts/JetBrainsMono-Medium.ttf` | `ba10286722bd7dc2274b817575046e39ee816d6ba1e2ace48e22bcd068576941` |
| `app/assets/google_fonts/JetBrainsMono-Regular.ttf` | `fc34426314d00825ccc768a0c4b1178fe704f04bd947882ef10c2b71b7e355e7` |
| `app/assets/google_fonts/JetBrainsMono-SemiBold.ttf` | `f833596d98e0e021dd43d993254658d0f32318f82f08afee0fc2e41c16ce9571` |
| `app/assets/google_fonts/OFL.txt` | `c593bf04445258b9f85df8f09ba6de1b0836e3e9dea71a56857cdf80427b8f50` |
| `app/assets/google_fonts/SpaceGrotesk-Bold.ttf` | `17d1b2f12f3a57623a66c38fda77109af0c721123e2140577f3293509bf1dc7a` |
| `app/assets/google_fonts/SpaceGrotesk-Medium.ttf` | `47aa64aa8c6518f662fe0420784fa1e9cea29a4a820c245e6a11da57de7ae133` |
| `app/assets/google_fonts/SpaceGrotesk-Regular.ttf` | `6897af7055705f7f92dedfa8bf0743124d1962a64c1dd0b74bf50b062c7eb936` |
| `app/assets/google_fonts/SpaceGrotesk-SemiBold.ttf` | `7aa897b1b290336dbf3178a7baa371dc447a19eeb349689c4ed1d929c4c4eca1` |
| `app/assets/icon/reps-foreground-1024.png` | `fe75f66470b80080e142bc3a12f8c9d77e6a6750b4067a417a2534a3db1ff802` |
| `app/assets/icon/reps-icon-1024.png` | `80b8101ed5dc0b15d9d3bd0fbe0e25ef83c497511cb44e0896f89724f2f79704` |

## Exact proposed T4 transition removal

The 79 preparation candidates plus the two dependent auth screens below are an **81-path removal proposal**, pending independent task review and the T4 ownership handoff. They remain present at T1. T4 must first adapt all retained importing files, preserving input drain/flush, stale-callback fences, malformed/orphan-byte preservation and post-COMMIT success semantics in the successor. Legacy capture qualification, transition UI, PowerSync queues and auth/update code are not successor runtime features. No original unpublished baseline is discarded.

| Proposed excluded path | Original SHA-256 |
| --- | --- |
| `app/integration_test/capture_platform_test.dart` | `cda7c17fbcd170b034b50c7a50e1506a3a5d1cd53230a042dd6c60a63d8e4f66` |
| `app/integration_test/capture_recovery_child.dart` | `c95b1cda6439989ba14629476e4b59f80d24fa578bcb1dc24edd639106a6127e` |
| `app/integration_test/capture_recovery_test.dart` | `c9e547a728912c24462e387a24e574667424b4884885d52c7a6c02fac89e3a18` |
| `app/integration_test/support/background_gate.dart` | `caeca9916dd100376be00c741bb6ab9d3c34c75dea2e7cf8f78bf4cc3e8af408` |
| `app/integration_test/support/capture_installation.dart` | `924836728e8a883cecb8db83467295746f7dfe09ca8a6196659e6120e0bf0ac1` |
| `app/integration_test/support/gate_helper_process.dart` | `699be62f4c450227f658cfc4c606e679d02a0bfb949f0c0554144832e96fb428` |
| `app/integration_test/support/native_sync_fixture.dart` | `2db35c3f7903a40cae5f627f0a3c067d9109544d48eef0bcd834e5751fcca7ac` |
| `app/integration_test/support/recovery_child.dart` | `8bd89f394d1ba234bf4dd6c4c7a8a75ce41a36a8e7dc1127fab2b03e855dcd93` |
| `app/lib/auth/auth_store.dart` | `c29019ed33ab935fbe5fa426c7e7c0cd104881f8955e0b890a888a51ab222fa6` |
| `app/lib/capture/capture_artifact.dart` | `6ebf42fb40021a4498bdeb2460956d1ceb20ac3781a9138d040e0cd25dcbda47` |
| `app/lib/capture/capture_coordinator.dart` | `d8e5dea653f827805bf915f826cfc374389a3ffd67223a0fcbee4085ca7e7b4e` |
| `app/lib/capture/capture_export.dart` | `a8fdbba43351c4e93972d8cd37f6610a22e60918330845297e8db3e82c82ebb8` |
| `app/lib/capture/capture_faults.dart` | `7bca2bddff04db72a4ae77a837fa062e36057341c6926b2c463084df1ff2b8fe` |
| `app/lib/capture/capture_journal.dart` | `e37c024b08637b5f24328c25bcbf938a8d755d572c110fcf18fefb190edd05db` |
| `app/lib/capture/capture_manifest.dart` | `e31b65a6f48ee3c619c0fc8c4445b623291c8db2d741bcd05a8194cec17ac284` |
| `app/lib/capture/capture_profile.dart` | `30770a50fd64f0065fe40ca733310ecb3fd4474abb6bd6c92e7871a61a0459db` |
| `app/lib/capture/capture_reader.dart` | `e26b1eb80145fc73e3adb5db3cd972ea2877c986180a4d705130ebdbfecdc1fe` |
| `app/lib/capture/capture_service.dart` | `3a885ef6fd85a8620a38c0b4ae53ef877031fcd5f0736cb8326813147afd4c3e` |
| `app/lib/capture/capture_startup.dart` | `31e365519f9d49a09df90abc57377a94c086e06b17225dfe29290b946b3cd5b6` |
| `app/lib/capture/capture_transport.dart` | `13da82e61d3a7929225474486f94f979af6b15aa0536d7a8d208f91b8f46e116` |
| `app/lib/capture/native_sync_quiescence.dart` | `826829371af5390e26e331c1ed5ae7f19e07cd8f5298cdb1a2c203c21663883b` |
| `app/lib/capture/preference_writes.dart` | `2442d0683b121c69a0a327dc51fe7f4d6363d2797a499a3dda5d8e2b59f44380` |
| `app/lib/capture/session_capture_hooks.dart` | `e98d876c8ab4083c5ae9ab6b636b0ecd7d4a24d762aa78e4e7e95eb23d08ae3a` |
| `app/lib/capture/source_write_gate.dart` | `f689d1d7a106fc88f5cbf1e2699895661356003e219788b1e37e85f522bf9056` |
| `app/lib/capture/startup_inventory.dart` | `3d1ff5936260702bd35fc4b80964ff9bbb33e84d078d3f160375baf1e49a3d98` |
| `app/lib/sync/connector.dart` | `7bd4f2905fcaa83b13379e91abeaf514ee066665ec05f89df2f9d664fb1396f8` |
| `app/lib/sync/db.dart` | `b8e9ec18194e4a2e3a5e65da4c6b2afee5be94cd5df50dddf98733aa4a3d0efa` |
| `app/lib/sync/schema.dart` | `73ae9f6f738cc40987a327c34051d67841bc43cddd14041029449b28b59e5c01` |
| `app/lib/sync/sync_health.dart` | `cbf883eaeaf622e53b525d64fabf5c5ea0f152dc3621501e6fd5a31c5cf1181f` |
| `app/lib/sync/sync_status_label.dart` | `61e0df822b9337f4552aaab38e75e547d2b14b1ed6a9f60ce93e458e21b6ec2b` |
| `app/lib/sync/sync_status_ui.dart` | `4b3f83e0b85a9b7411bc7040f6566e89f2a7200363b970592de14819d2070758` |
| `app/lib/ui/capture_recovery_screen.dart` | `57c02d7353a43e471022f0a2e40c26c57c8ba47e966504944e0f34264971154a` |
| `app/lib/ui/capture_screen.dart` | `0fa35df66545501a43bd40eb3ac6e6c9bf0b606f079e9c16aad8772904f83499` |
| `app/lib/update/update_installer.dart` | `30a2c724f1ddc5744136375516a92319f4b122cf44de3c38588f21da3a80fa90` |
| `app/lib/update/update_service.dart` | `1d04794ba9eba27d0315cb0f3d197500f4c00799980cf6201a68b5b8124d0694` |
| `app/lib/update/update_ui.dart` | `9477a75db118d7d7c8dc44497eb58ddeddc473099c5fbad2e086d2cb3f96470d` |
| `app/lib/widgets/sync_at_risk_card.dart` | `bb735595494cd93fb81b236d62ead1e4fa493b7cbe9c7474f278a3cfd9279a4a` |
| `app/lib/widgets/sync_paused_banner.dart` | `2f0e2b30dee49009d69158caea6e8f203ef606b718f66d4b8fbec42ac90568f5` |
| `app/packages/reps_capture_platform/android/build.gradle` | `06fc489cd2ce8dbc3392de58e9837469b7f8a5b7310e0f1e6a5b472e1a38e9e5` |
| `app/packages/reps_capture_platform/android/src/main/AndroidManifest.xml` | `bfe643676c7bfecf2683b1ad8044a754bc53141c9e4fc6714ad58c1530937b6d` |
| `app/packages/reps_capture_platform/android/src/main/kotlin/io/github/psychonaut0/reps/capture/CaptureFiles.kt` | `6900bae8bcd1a57e1ef2bd3b2981dc0f5a54c4e23d7e4b472d42ac623442dee2` |
| `app/packages/reps_capture_platform/android/src/main/kotlin/io/github/psychonaut0/reps/capture/RepsCapturePlatformPlugin.kt` | `ab260df632ef03a0f96ecbd811bc87cc1e63e7429cecb3a83343844429c5e2a5` |
| `app/packages/reps_capture_platform/android/src/main/kotlin/io/github/psychonaut0/reps/capture/SourceGate.kt` | `595b57074ae2f5397fe164ce505fd439d31e64c17caf782ab6e64b7a9e6a95ef` |
| `app/packages/reps_capture_platform/lib/reps_capture_platform.dart` | `c788d08e6b834a746f5f8a8700ef955220c006262363fe5182bf31ee3f4e02b9` |
| `app/packages/reps_capture_platform/linux/CMakeLists.txt` | `507d9d97ff1ad81de444409292f895dbdd99cb09090dc99ddc6b649e672f8238` |
| `app/packages/reps_capture_platform/linux/include/reps_capture_platform/reps_capture_platform_plugin.h` | `587659f46b3d768f61045883e38dbe35d327526bcc1bec46705883cc4911b116` |
| `app/packages/reps_capture_platform/linux/reps_capture_platform_plugin.cc` | `e82b4f29e83fda8c875e2d72812f0e237105a6d513cb907f7858db1c44d5f5ff` |
| `app/packages/reps_capture_platform/pubspec.yaml` | `e9b72325c153f4354189e7a4cbd6cab7f51adbf6a7a2e32091ef123e30845142` |
| `app/test/auth/auth_store_register_test.dart` | `036dd31e0bd6cda06d49bf3c2e0551b567f05e2a8577c183c0bb24ad475dd52b` |
| `app/test/auth/auth_store_test.dart` | `31029e3e091dcc799f223cdc7d04e5c555fb9a1b2682c193a4dddff178f055b5` |
| `app/test/capture/capture_artifact_test.dart` | `a006488b50f1db87d835a19602aac477a7966afaa4f680abf343c8e16a03ff23` |
| `app/test/capture/capture_coordinator_test.dart` | `305f58dad3f4f6f79173f7b1218115ff1efac4fe7a7724e824e00ec762e3be25` |
| `app/test/capture/capture_export_test.dart` | `3fbee1163db811ad2288bcee68035d916eebc7174bfc71323b066ca3aceed0dc` |
| `app/test/capture/capture_journal_test.dart` | `84f232b9396b4ce1713d083e0ec1598e1b13d5094a6c3cde94e176f9adef6feb` |
| `app/test/capture/capture_profile_test.dart` | `20cc8ee39b4a2982c1e4c5f59e989c63a3ab9526278c1a4708e2f2043461eb6d` |
| `app/test/capture/capture_reader_test.dart` | `d6a945abd778bb9405c7512d75819b56362a9ab3be5603ee9bd3f943311cd190` |
| `app/test/capture/capture_transport_test.dart` | `22a35225c920f1fd830c735401e7fddf6adbed789b35dcf763a8b3f9844044c5` |
| `app/test/capture/native_sync_quiescence_test.dart` | `f684a80d16d3f374abd4dc750a861e93bdb703c447ec6443b24034a644123703` |
| `app/test/capture/preference_gate_test.dart` | `c25907c249cd33047e022d6daef8a71b8474e0f71c5a51f12fc9cfc84133de05` |
| `app/test/capture/session_capture_hooks_test.dart` | `d2b24e973b2e2cf22577a49f7f9614da82622f8fc0c4350bd5d88b5508b3bb9e` |
| `app/test/capture/source_write_gate_test.dart` | `bd1828d0c64d6f50ed9b390caedd318ffeb9db2ac1a354aca2b886a2b3687b51` |
| `app/test/capture/startup_inventory_test.dart` | `9b16464de4fcc8db942eb3490ddf1c77b90b3009a6b211303c715f053f6b7a97` |
| `app/test/layout/capture_layout_test.dart` | `2818114a0a3e75b7ee98a7eb533b011f1b1bce70a7aa14981e12499ea003df57` |
| `app/test/support/capture_faults.dart` | `e3166986ed9dbb4ef0bd9cdbf3e2092bf31d8e5b8cc8be4726a1fcd5b5f8061f` |
| `app/test/support/capture_fixture.dart` | `0c4909402ff97748dd8d33949d331a76da5aba2707343d6dd3be6d7e76b6ee6e` |
| `app/test/support/certified_capture_fixture.dart` | `927880251f656a70a743d03f5c92f177b9814b619cee29b3c11303cf75ce78bc` |
| `app/test/support/fake_capture_files.dart` | `676f0df40fc31496aa4e0444fbb6b1e56335b156a59067d20b8a4117e9773eb9` |
| `app/test/sync/connector_test.dart` | `ce5dd06c73f44b6f6afec718eae9fe19f80d9b1ddfc4e4f5ee18fb9d76a1e682` |
| `app/test/sync/pending_upload_count_test.dart` | `7ffe3d3dc868b929ad668d31c8bee22e3a3e34774f9d4cf16de1954ed1756683` |
| `app/test/sync/sync_health_test.dart` | `b73b2f0cfe032984f9cfd436b4a9346394e2162690bb462d6911f96deb5fbc05` |
| `app/test/sync/sync_status_label_test.dart` | `71831437ae973642090e98720238cdafde05831717e12bf7c4dc0bf0480eb91e` |
| `app/test/sync/sync_status_ui_test.dart` | `17842fd559917864410d79d7c9d5a027ef99be01dce94e6866af0b22c086593f` |
| `app/test/ui/capture_hold_entry_test.dart` | `5882497b9026f7c4ebc0439adb09b7a78bbe6ef0fd4cc6f4a592ef0629ee4adb` |
| `app/test/ui/capture_recovery_screen_test.dart` | `7c1e5b7d6696a939b5d12c31f5b78c500081a11ed720e5e45051f33a1cb71344` |
| `app/test/ui/capture_screen_test.dart` | `48029b49556988b249c111016248abd911572d2e3c154ca9b6f7146e8db82976` |
| `app/test/update/update_service_test.dart` | `55a7b8d30b7b6b87789b1c6230ffa0347293dabd4402808061f9cf59e0c04f10` |
| `app/test/update/update_throttle_test.dart` | `a34ba11b1def0c9a8692dd26daf23d136b0df09e7e4173bf529d7da0d3bb13cb` |
| `app/test/widgets/sync_at_risk_card_test.dart` | `50875552dfee264ed653b0169a30df47f832c7ab17b2adac214707441725631d` |
| `app/test/widgets/sync_paused_banner_test.dart` | `ce2f960eb5c523648df3931047d147394eb799ad49a842dd56e0761e2b63fc05` |
| `app/lib/ui/login_screen.dart` | `a4569d1f4cc259704170ec4ddb5d8d8de05ee1ca8b87f5a5d811641b5aeb1911` |
| `app/lib/ui/sign_in_again.dart` | `2da9fc2a4041e9234b0d9e0f2cd5d72431285a479d404c0daeef725698b19c60` |

`login_screen.dart` and `sign_in_again.dart` depend on auth/sync types and offer unsupported legacy connection/account flows. T4 removes their entrypoints/imports in the already-owned shell/profile/today files before removing these two screens. No replacement login or successful placeholder is introduced.

Additional retained dependencies require explicit T4 adaptation, not deletion: `app/lib/widgets/w_dialog.dart` imports the capture error type and must use the new store error surface without losing existing dialogs; `app/test/support/screen_harness.dart` opens PowerSync and must exercise the real standalone adapter; `app/test/alkion/identity/isolation_test.dart` currently imports disabled legacy compatibility types and must replace those dependency assertions with the final absent-runtime-graph assertions. These are exact proposed added adaptation paths for a bounded handoff, not current T1 write ownership. Existing domain/session/screen tests and source-gate imports within T3/T4-owned files need adapter updates before removal. The full original runtime-coupling inventory remains available as source evidence.

The final package must remove PowerSync, OTA/auth/capture native dependencies/registration after these adaptations. T1 deliberately makes no final graph, Linux bundle, Android, signing, release, or publication claim. Newly generated localization Dart files contain only Flutter/intl references and local relative imports; no old package-prefix reference remains. Committed ARB/config/native-registration files are preserved.
