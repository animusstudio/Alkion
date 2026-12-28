# Run from the repository root: make -C app <target>.
# Every Flutter/Dart execution resolves the preserved FVM 3.44.0 pin.
FLUTTER := fvm flutter
DART := fvm dart
ALKION_FLAVOR ?= dev
# Tool subprocesses must not refresh the reviewed Git index opportunistically.
export GIT_OPTIONAL_LOCKS := 0
override export ALKION_BACKUP := $(value ALKION_BACKUP)
override export ALKION_OUTPUT := $(value ALKION_OUTPUT)

.PHONY: help get get-online analyze test fmt format build build-apk build-apk-dev build-apk-supported alkion-driver-qualification alkion-store-recovery run run-android build-apk-release build-capture-apk-release capture-integration capture-recovery capture-go-compat install doctor devices scaffold-linux scaffold-android clean
.PHONY: alkion-verify-backup build-apk-local-test-release build-apk-local-test-profile
help:
	@echo "Alkion: get, analyze, test [TEST=<path>], test-shard SHARD=<n>, test-bundles-check, test-ios-simulator, save-ios-backup, start-ios-simulator, restore-ios-backup, sign-in-ios-simulator, browser-sign-in-ios-simulator and workout-ios-simulator SIMULATOR=<booted id> ALKION_OUTPUT=<folder>, build-ios-simulator, build-ios-preview, format, fmt FORMAT_FILES=<owned paths>, alkion-driver-qualification ALKION_OUTPUT=<fresh /tmp path>"
get:
	$(FLUTTER) pub get --offline --enforce-lockfile
# Explicit connected bootstrap for a fresh dependency cache; never upgrades.
get-online:
	$(FLUTTER) pub get --enforce-lockfile
# Owner-approved native close/fault correction; keep unrelated packages locked.
.PHONY: upgrade-sqlite-recovery
upgrade-sqlite-recovery:
	$(FLUTTER) pub upgrade sqlite3 sqlite_async sqlite3_connection_pool
analyze:
	$(FLUTTER) analyze --no-pub
# Tests regenerate localizations when they are missing or older than their
# sources, so stale generated classes cannot fail compilation. Only then: tests
# that run make in a child process must not rewrite them under a compile.
L10N_OUTPUT := lib/l10n/app_localizations.dart
$(L10N_OUTPUT): l10n.yaml $(wildcard lib/l10n/*.arb)
	$(FLUTTER) gen-l10n
	touch $@
# TEST with a path (`test`, a word with a `/` or ending in `.dart`) runs
# exactly those paths, each file compiled on its own. TEST with only flags (or
# none) runs the whole suite as TEST_BUNDLES bundles, one compile each
# (tool/test_bundles.dart); those flags pass through.
TEST_BUNDLES := 24
TEST_SHARDS := 4
TEST_BUNDLE_DIR := .dart_tool/test_bundles
TEST_BUNDLES_WRITE = $(DART) run tool/test_bundles.dart --bundles $(TEST_BUNDLES) --shards $(TEST_SHARDS)
TEST_PATHS = $(filter test %.dart,$(TEST)) $(foreach w,$(filter-out -%,$(TEST)),$(if $(findstring /,$(w)),$(w)))
test: $(L10N_OUTPUT)
ifeq ($(strip $(TEST_PATHS)),)
	$(TEST_BUNDLES_WRITE)
	$(FLUTTER) test --no-pub $(TEST) $$(cat $(TEST_BUNDLE_DIR)/all.txt)
else
	$(FLUTTER) test --no-pub $(TEST)
endif
# One CI job: the bundles of shard SHARD (1 to TEST_SHARDS), one fewer side by
# side than the runner has cores: the next bundle compiles while tests run, and
# a full machine starves the wall-clock responsiveness tests. Shard 1 also runs
# the isolated files.
TEST_SHARD_CONCURRENCY := 3
.PHONY: test-shard test-bundles-check
test-shard: $(L10N_OUTPUT)
	@case "$(SHARD)" in [1-9]) test "$(SHARD)" -le $(TEST_SHARDS) ;; *) false ;; esac || (echo 'Set SHARD to a shard number from 1 to $(TEST_SHARDS).' >&2; exit 2)
	$(TEST_BUNDLES_WRITE)
	$(FLUTTER) test --no-pub --concurrency=$(TEST_SHARD_CONCURRENCY) $(TEST) $$(cat $(TEST_BUNDLE_DIR)/shard_$(SHARD).txt)
# Writes the bundles and fails when a test file runs in none or in two places.
test-bundles-check:
	$(TEST_BUNDLES_WRITE)
# The iOS checks (macOS only), each on one explicit booted simulator, never on
# a phone (integration_test/ios_simulator.py). Each removes the app from it.
# test: the whole app with synthetic data (integration_test/app_flow.dart);
# result and pictures go to the empty folder ALKION_OUTPUT. After a PASS it
# leaves the app and its workout.
# save, after test: the app as it is over that one, a backup saved with real
# taps through the system's dialog (integration_test/ios_files/), to an empty
# ALKION_OUTPUT. The simulator must be in English, and old backups in its "On My
# iPhone" can push the new one off the screen: erase it now and then.
# start: the app as it is, freshly installed, for 30 seconds.
# restore, after save and with its ALKION_OUTPUT: that backup in a fresh install.
# After a PASS it leaves the app and its workout.
# sign-in, after restore: name and password from Profile with real taps, to the
# reference server on this Mac; to an empty ALKION_OUTPUT.
# browser-sign-in, after sign-in and with its ALKION_OUTPUT: a fresh install, the
# system's sign-in window (tool/oidc_code_stand_in.dart) and the workout back,
# then a real tap and drag on the body figure.
# workout: a fresh install and real taps on what iOS shows of a running workout
# outside the app; needs an iPhone with a Dynamic Island and iOS 17 or newer.
# Then the app with Reduce Motion off and on. To an empty ALKION_OUTPUT.
# The last six build the app first, unless IOS_APP names a built one.
# build-ios-simulator also checks the body figure's files in the built app.
.PHONY: test-ios-simulator build-ios-simulator save-ios-backup start-ios-simulator restore-ios-backup sign-in-ios-simulator browser-sign-in-ios-simulator workout-ios-simulator
IOS_SIMULATOR_APP := build/ios/iphonesimulator/Runner.app
IOS_APP ?=
IOS_SIMULATOR_BUILD = $(FLUTTER) build ios --simulator --debug --no-pub
define IOS_SIMULATOR_CHECK
@test -n "$${SIMULATOR}" || (echo 'Set SIMULATOR to the id of a booted iOS simulator (xcrun simctl list devices booted).' >&2; exit 2)
@case "$${ALKION_OUTPUT}" in /*) ;; *) echo 'Set ALKION_OUTPUT to the full path of a folder for the result and the pictures.' >&2; exit 2 ;; esac
endef
define IOS_SIMULATOR_RUN
$(IOS_SIMULATOR_CHECK)
$(if $(IOS_APP),,$(IOS_SIMULATOR_BUILD))
python3 integration_test/ios_simulator.py $(1) --simulator "$${SIMULATOR}" --app "$(or $(IOS_APP),$(IOS_SIMULATOR_APP))" --output "$${ALKION_OUTPUT}" --dart "$(DART)"
endef
test-ios-simulator: $(L10N_OUTPUT)
	$(IOS_SIMULATOR_CHECK)
	$(FLUTTER) build ios --simulator --debug --no-pub --target integration_test/app_flow.dart --dart-define=ALKION_OUTPUT="$${ALKION_OUTPUT}"
	python3 integration_test/ios_simulator.py flow --simulator "$${SIMULATOR}" --app $(IOS_SIMULATOR_APP) --output "$${ALKION_OUTPUT}"
build-ios-simulator: $(L10N_OUTPUT)
	$(IOS_SIMULATOR_BUILD)
	python3 tool/verify_body_models.py --ios-app $(IOS_SIMULATOR_APP)
# The development app as a release build for a real iPhone, unsigned (macOS only).
# Whoever installs it signs it with their own Apple account. Needs a checkout
# that holds no earlier one.
.PHONY: build-ios-preview
IOS_PREVIEW_APP := build/ios/iphoneos/Runner.app
IOS_PREVIEW_FOLDER := build/ios/preview
IOS_PREVIEW_ACTIVITY := Payload/Runner.app/PlugIns/WorkoutActivity.appex/WorkoutActivity
IOS_PREVIEW_NAME = $(notdir $(STORE_CHECKED))-ios-preview.ipa
build-ios-preview: $(L10N_OUTPUT)
	@test ! -e $(IOS_PREVIEW_FOLDER) || (echo 'app/$(IOS_PREVIEW_FOLDER) exists already; use a fresh checkout.' >&2; exit 2)
	$(MAKE) verify-catalog-bundle
	$(MAKE) verify-exercise-media
	$(FLUTTER) build ios --release --no-codesign --no-pub
	python3 tool/verify_body_models.py --ios-app $(IOS_PREVIEW_APP)
	mkdir -p $(IOS_PREVIEW_FOLDER)/Payload
	cp -R $(IOS_PREVIEW_APP) $(IOS_PREVIEW_FOLDER)/Payload/
	cd $(IOS_PREVIEW_FOLDER) && zip -qry $(IOS_PREVIEW_NAME) Payload
	@cd $(IOS_PREVIEW_FOLDER) && unzip -l $(IOS_PREVIEW_NAME) $(IOS_PREVIEW_ACTIVITY) || (echo 'The file lacks the lock screen view (WorkoutActivity).' >&2; exit 1)
	cd $(IOS_PREVIEW_FOLDER) && shasum -a 256 $(IOS_PREVIEW_NAME)
save-ios-backup: $(L10N_OUTPUT)
	$(call IOS_SIMULATOR_RUN,save)
start-ios-simulator: $(L10N_OUTPUT)
	$(call IOS_SIMULATOR_RUN,start)
restore-ios-backup: $(L10N_OUTPUT)
	$(call IOS_SIMULATOR_RUN,restore)
sign-in-ios-simulator: $(L10N_OUTPUT)
	$(call IOS_SIMULATOR_RUN,sign-in)
browser-sign-in-ios-simulator: $(L10N_OUTPUT)
	$(call IOS_SIMULATOR_RUN,browser)
workout-ios-simulator: $(L10N_OUTPUT)
	$(call IOS_SIMULATOR_RUN,workout)
format:
	$(DART) format --output=none --set-exit-if-changed .
fmt:
	@test -n "$(FORMAT_FILES)" || (echo 'Specify owned FORMAT_FILES; broad formatting is not authorized.' >&2; exit 2)
	$(DART) format $(FORMAT_FILES)
alkion-driver-qualification:
	@test -n "$(ALKION_OUTPUT)" || (echo 'Set ALKION_OUTPUT to a fresh owned /tmp directory.' >&2; exit 2)
	$(DART) run tool/alkion_driver_qualification.dart --output "$(ALKION_OUTPUT)"
alkion-store-recovery:
	@test -n "$(ALKION_OUTPUT)" || (echo 'Set ALKION_OUTPUT to a fresh owned /tmp directory.' >&2; exit 2)
	$(DART) run tool/alkion_store_recovery.dart --output "$(ALKION_OUTPUT)" $(ALKION_CASE_ARGS)
alkion-verify-backup:
	@test -n "$${ALKION_BACKUP}" || (echo 'Set ALKION_BACKUP to the explicitly received backup file.' >&2; exit 2)
	@test -n "$${ALKION_OUTPUT}" || (echo 'Set ALKION_OUTPUT to a fresh inspection directory.' >&2; exit 2)
	$(DART) run tool/alkion_verify_backup.dart --backup "$${ALKION_BACKUP}" --output "$${ALKION_OUTPUT}"
alkion-driver-diagnose:
	@test -n "$(ALKION_OUTPUT)" || (echo 'Set fresh ALKION_OUTPUT.' >&2; exit 2)
	$(DART) run tool/alkion_driver_qualification.dart --diagnose "$(ALKION_OUTPUT)"
alkion-toolchain:
	$(FLUTTER) --version --machine
	$(DART) --version
# Local builds do not install or launch a device.
build:
	$(FLUTTER) build linux --no-pub
# The sync connection is in every build. ALKION_SYNC_DEFAULT_SERVER optionally
# names the address the sign-in screen starts with (a Dart define). The value
# reaches the shell only as an environment variable, never as text of a
# command: a hostile value cannot run inside the guard.
export ALKION_SYNC_DEFAULT_SERVER
SYNC_DEFINES = $(if $(ALKION_SYNC_DEFAULT_SERVER), --dart-define=ALKION_SYNC_DEFAULT_SERVER="$${ALKION_SYNC_DEFAULT_SERVER}")
define SYNC_CHECK
@case "$${ALKION_SYNC_DEFAULT_SERVER}" in *[!A-Za-z0-9.:/_-]*) echo 'ALKION_SYNC_DEFAULT_SERVER holds characters outside an address.' >&2; exit 2 ;; esac
endef
build-apk:
	@case "$(ALKION_FLAVOR)" in dev|supported) ;; *) echo 'ALKION_FLAVOR must be dev or supported.' >&2; exit 2 ;; esac
	$(SYNC_CHECK)
	$(MAKE) verify-catalog-bundle
	$(MAKE) verify-body-models
	$(MAKE) verify-exercise-media
	$(FLUTTER) build apk --debug --no-pub --flavor "$(ALKION_FLAVOR)"$(SYNC_DEFINES)
	python3 tool/verify_body_models.py --apk "build/app/outputs/flutter-apk/app-$(ALKION_FLAVOR)-debug.apk"
	python3 tool/exercise_media.py --apk "build/app/outputs/flutter-apk/app-$(ALKION_FLAVOR)-debug.apk"
	python3 tool/verify_catalog_apk.py --apk "build/app/outputs/flutter-apk/app-$(ALKION_FLAVOR)-debug.apk" $(CATALOG_APPROVED_PAIR) --catalog-only
build-apk-dev:
	$(MAKE) build-apk ALKION_FLAVOR=dev
build-apk-supported:
	$(MAKE) build-apk ALKION_FLAVOR=supported
# Dart defines of the two local test routes: ALKION_NOTIFICATION_TRACE=1 adds
# the notification trace and ALKION_TIMING=1 the startup and frame timing log.
LOCAL_TEST_DEFINES = $(if $(filter 1,$(ALKION_NOTIFICATION_TRACE)), --dart-define=ALKION_NOTIFICATION_TRACE=true)$(if $(filter 1,$(ALKION_TIMING)), --dart-define=ALKION_TIMING=true)
# Release-mode ARM64 Dev APK signed with the disposable debug certificate only.
# ANDROID_NDK_DIR is the Flutter-pinned NDK the APK verifier strips with.
build-apk-local-test-release:
	@test "$${ALKION_LOCAL_RELEASE_TEST}" = 1 || (echo 'Set ALKION_LOCAL_RELEASE_TEST=1 for a private release-mode test APK.' >&2; exit 2)
	@test "$${ALKION_LOCAL_PROFILE_TEST}" != 1 || (echo 'Unset ALKION_LOCAL_PROFILE_TEST for the release route.' >&2; exit 2)
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set ANDROID_USER_HOME to the existing disposable debug-key directory.' >&2; exit 2)
	@test -n "$${ANDROID_NDK_DIR}" || (echo 'Set ANDROID_NDK_DIR to the explicit Flutter-pinned NDK 28.2.13676358 directory.' >&2; exit 2)
	$(SYNC_CHECK)
	$(MAKE) verify-catalog-bundle
	$(MAKE) verify-body-models
	$(MAKE) verify-exercise-media
	$(FLUTTER) build apk --release --no-pub --flavor dev --target-platform android-arm64$(LOCAL_TEST_DEFINES)$(SYNC_DEFINES)
	python3 tool/verify_body_models.py --apk build/app/outputs/flutter-apk/app-dev-release.apk
	python3 tool/exercise_media.py --apk build/app/outputs/flutter-apk/app-dev-release.apk
	python3 tool/verify_catalog_apk.py --apk build/app/outputs/flutter-apk/app-dev-release.apk $(CATALOG_APPROVED_PAIR) --platform android-arm64 --generated-jni-dir build/app/intermediates/flutter/devRelease/jniLibs --ndk-dir "$${ANDROID_NDK_DIR}"
	$(MAKE) verify-android-libraries
# Profile-mode ARM64 Dev APK for Flutter timeline and timing runs, signed like
# a debug build with the disposable debug certificate only. Same options as
# the release route; the APK verifier checks its catalog.
build-apk-local-test-profile:
	@test "$${ALKION_LOCAL_PROFILE_TEST}" = 1 || (echo 'Set ALKION_LOCAL_PROFILE_TEST=1 for a private profile-mode test APK.' >&2; exit 2)
	@test "$${ALKION_LOCAL_RELEASE_TEST}" != 1 || (echo 'Unset ALKION_LOCAL_RELEASE_TEST for the profile route.' >&2; exit 2)
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set ANDROID_USER_HOME to the existing disposable debug-key directory.' >&2; exit 2)
	$(SYNC_CHECK)
	$(MAKE) verify-catalog-bundle
	$(MAKE) verify-body-models
	$(MAKE) verify-exercise-media
	$(FLUTTER) build apk --profile --no-pub --flavor dev --target-platform android-arm64$(LOCAL_TEST_DEFINES)$(SYNC_DEFINES)
	python3 tool/verify_body_models.py --apk build/app/outputs/flutter-apk/app-dev-profile.apk
	python3 tool/exercise_media.py --apk build/app/outputs/flutter-apk/app-dev-profile.apk
	python3 tool/verify_catalog_apk.py --apk build/app/outputs/flutter-apk/app-dev-profile.apk $(CATALOG_APPROVED_PAIR) --catalog-only
# The store build (README, "Store build"): the signed bundle for a store and the
# signed arm64 APK of the same version, supported flavor. The signing file that
# ALKION_SIGNING_PROPERTIES names lies outside the repository;
# android/app/build.gradle.kts checks it and lets no other task run.
# A file that passed every check moves to build/store/ under a name with its
# version. None stays at Flutter's and Gradle's own paths, also after a failure,
# so that nobody takes an unchecked file for it.
.PHONY: build-store-bundle build-store-apk store-bundle-steps store-apk-steps test-store-build test-release-guards
STORE_BUNDLE := build/app/outputs/bundle/supportedRelease/app-supported-release.aab
STORE_APK := build/app/outputs/flutter-apk/app-supported-release.apk
STORE_UNCHECKED := $(STORE_BUNDLE) $(STORE_APK) $(STORE_APK).sha1 build/app/outputs/apk/supported/release/app-supported-release.apk
STORE_CHECKED = build/store/alkion-$(shell sed -n 's/^version: \(.*\)+\(.*\)$$/\1-\2/p' pubspec.yaml)
STORE_BUILD_OPTIONS := --release --no-pub --flavor supported --target-platform
define STORE_CHECK
@test -f "$${ALKION_SIGNING_PROPERTIES}" || (echo 'Set ALKION_SIGNING_PROPERTIES to the full path of the signing file (README, "Store build").' >&2; exit 2)
@test -z "$${ALKION_SYNC_DEFAULT_SERVER}" || (echo 'Unset ALKION_SYNC_DEFAULT_SERVER: the server address of a store build is empty.' >&2; exit 2)
@python3 tool/verify_store_build.py --checkout
@test -d "$${ANDROID_HOME}/build-tools" || (echo 'Set ANDROID_HOME to the Android SDK.' >&2; exit 2)
$(MAKE) verify-catalog-bundle
$(MAKE) verify-body-models
$(MAKE) verify-exercise-media
endef
STORE_VERIFY_CATALOG = python3 tool/verify_catalog_apk.py $(CATALOG_APPROVED_PAIR) --variant supportedRelease --generated-jni-dir build/app/intermediates/flutter/supportedRelease/jniLibs --ndk-dir "$${ANDROID_NDK_DIR:-$${ANDROID_HOME}/ndk/28.2.13676358}" --apk
STORE_VERIFY = python3 tool/verify_store_build.py --signing-file "$${ALKION_SIGNING_PROPERTIES}" --sdk-dir "$${ANDROID_HOME}"
build-store-bundle: STORE_KIND := bundle
build-store-bundle: STORE_FILE = $(STORE_CHECKED).aab
build-store-apk: STORE_KIND := apk
build-store-apk: STORE_FILE = $(STORE_CHECKED).apk
build-store-bundle build-store-apk:
	$(STORE_CHECK)
	rm -f -- $(STORE_UNCHECKED) $(STORE_FILE)
	$(MAKE) store-$(STORE_KIND)-steps; status=$$?; rm -f -- $(STORE_UNCHECKED); exit $$status
	@echo 'For publishing: $(CURDIR)/$(STORE_FILE)'
store-bundle-steps:
	ALKION_STORE_BUILD=bundle $(FLUTTER) build appbundle $(STORE_BUILD_OPTIONS) android-arm64,android-x64
	python3 tool/verify_body_models.py --apk $(STORE_BUNDLE)
	python3 tool/exercise_media.py --apk $(STORE_BUNDLE)
	$(STORE_VERIFY_CATALOG) $(STORE_BUNDLE) --platform android-arm64
	$(STORE_VERIFY_CATALOG) $(STORE_BUNDLE) --platform android-x64
	$(MAKE) verify-android-libraries ANDROID_LIBRARIES_OF=supportedRelease
	$(STORE_VERIFY) --bundle $(STORE_BUNDLE)
	mkdir -p build/store
	mv -- $(STORE_BUNDLE) $(STORE_CHECKED).aab
store-apk-steps:
	ALKION_STORE_BUILD=apk $(FLUTTER) build apk $(STORE_BUILD_OPTIONS) android-arm64
	python3 tool/verify_body_models.py --apk $(STORE_APK)
	python3 tool/exercise_media.py --apk $(STORE_APK)
	$(STORE_VERIFY_CATALOG) $(STORE_APK) --platform android-arm64
	$(MAKE) verify-android-libraries ANDROID_LIBRARIES_OF=supportedRelease
	$(STORE_VERIFY) --apk $(STORE_APK)
	mkdir -p build/store
	mv -- $(STORE_APK) $(STORE_CHECKED).apk
test-store-build:
	python3 -m unittest discover -s tool -p test_verify_store_build.py
# Which release and profile builds Gradle lets run, with throwaway keys and
# without building. The first line writes android/gradlew.
test-release-guards:
	$(FLUTTER) build apk --config-only --debug --no-pub --flavor dev
	python3 tool/check_release_guards.py
# Implicit app/device/scaffold actions and retired capture/release routes
# remain unavailable; use explicit build and qualification routes above.
run run-android build-apk-release build-capture-apk-release capture-integration capture-recovery capture-go-compat install doctor devices scaffold-linux scaffold-android clean:
	@echo 'Unavailable in the current Alkion development phase.' >&2
	@exit 2

# Scoped localization generation through the same pinned FVM route.
gen-l10n:
	$(FLUTTER) gen-l10n

# Scoped dependency removal refresh; no upgrade or network resolution.
get-offline-update:
	$(FLUTTER) pub get --offline

# Explicit dependency changes only; normal bootstrap continues to enforce lock.
.PHONY: get-online-update
get-online-update:
	$(FLUTTER) pub get

# The sync reference server (a test and example tool); options in
# docs/alkion/sync-reference-server.md, for example
# make -C app sync-reference-server SYNC_REFERENCE_ARGS="--port 8080 --policy merge"
.PHONY: sync-reference-server
sync-reference-server:
	$(DART) run tool/sync_reference/main.dart $(SYNC_REFERENCE_ARGS)

# Isolated synthetic artwork checkpoint; does not open an Alkion store.
.PHONY: build-character-body-preview verify-body-models test-body-models
build-character-body-preview:
	$(MAKE) verify-body-models
	$(MAKE) verify-exercise-media
	ALKION_BODY_PREVIEW_OFFLINE=1 $(FLUTTER) build apk --debug --no-pub --flavor dev --target lib/character_body_preview.dart
	python3 tool/verify_body_models.py --apk build/app/outputs/flutter-apk/app-dev-debug.apk
	python3 tool/exercise_media.py --apk build/app/outputs/flutter-apk/app-dev-debug.apk
# Fails when the release app holds an Android library that the licenses page
# does not list. Needs android/gradlew, which the first APK build creates.
.PHONY: verify-android-libraries test-android-libraries
ANDROID_LIBRARIES_OF ?= devRelease
verify-android-libraries:
	cd android && ./gradlew -q :app:dependencies --configuration $(ANDROID_LIBRARIES_OF)RuntimeClasspath | python3 ../tool/verify_android_libraries.py
test-android-libraries:
	python3 -m unittest discover -s tool -p test_verify_android_libraries.py
verify-body-models:
	python3 tool/verify_body_models.py
test-body-models:
	python3 -m unittest discover -s tool -p test_verify_body_models.py
# The stills and films of assets/exercise_media/. After a new set, write the
# Dart table with `python3 tool/exercise_media.py --write` in this folder.
.PHONY: verify-exercise-media test-exercise-media
verify-exercise-media:
	python3 tool/exercise_media.py
test-exercise-media:
	python3 -m unittest discover -s tool -p test_exercise_media.py

# Separate offline, synthetic ARM64 artifact. Build only; never install a device.
.PHONY: build-character-body-preview-isolated
build-character-body-preview-isolated:
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set ANDROID_USER_HOME to the existing disposable debug signer directory.' >&2; exit 2)
	$(MAKE) verify-body-models
	$(MAKE) verify-exercise-media
	ALKION_ISOLATED_BODY_PREVIEW=1 ALKION_BODY_PREVIEW_OFFLINE=1 $(FLUTTER) build apk --debug --no-pub --flavor dev --target-platform android-arm64 --target lib/character_body_preview.dart
	python3 tool/verify_body_models.py --apk build/app/outputs/flutter-apk/app-dev-debug.apk
	python3 tool/exercise_media.py --apk build/app/outputs/flutter-apk/app-dev-debug.apk
	cp -- build/app/outputs/flutter-apk/app-dev-debug.apk build/app/outputs/flutter-apk/alkion-body-preview-isolated-debug.apk

# Rebuild approved brand PNGs, then the existing Android resource set and the
# iOS icon, which is the same picture.
.PHONY: brand-icons
brand-icons:
	node tool/generate_brand_assets.mjs
	cp -- assets/icon/alkion-icon-1024.png ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-1024.png
	$(DART) run flutter_launcher_icons -f flutter_launcher_icons.yaml

# Decorative first-use frames only; preserves launcher and master assets.
.PHONY: brand-entry-frames
brand-entry-frames:
	node tool/generate_entry_frames.mjs

# Approved public catalog export in assets/catalog/ (CC BY-SA 4.0 data). The
# pair is the owner's approval; a different export needs a new approval first.
# lib/catalog/catalog_loader.dart and tool/test_import_public_catalog.py repeat
# it; test/catalog/catalog_loader_test.dart keeps the three equal.
override CATALOG_APPROVED_EXPORT_DIGEST := 9055c07639a9f488355afa3c1fe100f9765abbacc9fbdd730c9ebc299f4fe61d
override CATALOG_APPROVED_MANIFEST_SHA256 := 65d98d9922fd2a98541503bb3318e2be1e0f5aa15e5b3f21289048363fed11ea
override CATALOG_APPROVED_PAIR := --expect-export-digest $(CATALOG_APPROVED_EXPORT_DIGEST) --expect-manifest-sha256 $(CATALOG_APPROVED_MANIFEST_SHA256)
.PHONY: import-catalog verify-catalog-bundle test-catalog-import verify-catalog-apk test-catalog-apk
import-catalog:
	@test -n "$${CATALOG_EXPORT}" || (echo 'Set explicit CATALOG_EXPORT to the approved export folder (absolute path).' >&2; exit 2)
	python3 tool/import_public_catalog.py --source "$${CATALOG_EXPORT}" $(CATALOG_APPROVED_PAIR)
verify-catalog-bundle:
	python3 tool/import_public_catalog.py --verify $(CATALOG_APPROVED_PAIR)
test-catalog-import:
	python3 -m unittest discover -s tool -p test_import_public_catalog.py
# Any built APK: its packaged catalog is exactly the approved bundle.
verify-catalog-apk:
	@test -n "$(CATALOG_APK)" || (echo 'Set CATALOG_APK to an explicit built APK.' >&2; exit 2)
	python3 tool/verify_catalog_apk.py --apk "$(CATALOG_APK)" $(CATALOG_APPROVED_PAIR) --catalog-only
test-catalog-apk:
	python3 -m unittest discover -s tool -p test_verify_catalog_apk.py
