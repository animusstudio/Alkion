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
	@echo "Alkion: get, analyze, test [TEST=<path>], test-shard SHARD=<n>, test-bundles-check, format, fmt FORMAT_FILES=<owned paths>, alkion-driver-qualification ALKION_OUTPUT=<fresh /tmp path>"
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
# The new sync connection (ALKION_SYNC=1, optional ALKION_SYNC_DEFAULT_SERVER):
# Gradle reads ALKION_SYNC from the environment (INTERNET, cleartext and its
# network security config), Dart gets the same defines. Off by default; never
# together with the Animus build options (build-apk-animus and Gradle refuse).
# The two values reach the shell only as environment variables, never as text
# of a command: a hostile value cannot run inside the guard.
export ALKION_SYNC ALKION_SYNC_DEFAULT_SERVER
SYNC_DEFINES = $(if $(filter 1,$(ALKION_SYNC)), --dart-define=ALKION_SYNC=1$(if $(ALKION_SYNC_DEFAULT_SERVER), --dart-define=ALKION_SYNC_DEFAULT_SERVER="$${ALKION_SYNC_DEFAULT_SERVER}"))
define SYNC_CHECK
@case "$${ALKION_SYNC}" in ''|0|1) ;; *) echo 'ALKION_SYNC must be 0 or 1.' >&2; exit 2 ;; esac
@case "$${ALKION_SYNC_DEFAULT_SERVER}" in *[!A-Za-z0-9.:/_-]*) echo 'ALKION_SYNC_DEFAULT_SERVER holds characters outside an address.' >&2; exit 2 ;; esac
@test -z "$${ALKION_SYNC_DEFAULT_SERVER}" -o "$${ALKION_SYNC}" = 1 || (echo 'ALKION_SYNC_DEFAULT_SERVER needs ALKION_SYNC=1.' >&2; exit 2)
@test "$${ALKION_SYNC}" != 1 -o "$${ALKION_ANIMUS_NATIVE}$${ALKION_ANIMUS_PRIVATE_HTTP}$${ALKION_ANIMUS_LOOPBACK_HTTP}" = "" || (echo 'ALKION_SYNC=1 cannot be combined with the Animus connection options.' >&2; exit 2)
endef
build-apk:
	@case "$(ALKION_FLAVOR)" in dev|supported) ;; *) echo 'ALKION_FLAVOR must be dev or supported.' >&2; exit 2 ;; esac
	$(SYNC_CHECK)
	$(MAKE) verify-catalog-bundle
	@if test "$${ALKION_PRIVATE_BODY_ASSETS}" = 1; then $(MAKE) verify-character-body; fi
	$(FLUTTER) build apk --debug --no-pub --flavor "$(ALKION_FLAVOR)"$(SYNC_DEFINES)
	python3 tool/verify_catalog_apk.py --apk "build/app/outputs/flutter-apk/app-$(ALKION_FLAVOR)-debug.apk" $(CATALOG_APPROVED_PAIR) --catalog-only
build-apk-dev:
	$(MAKE) build-apk ALKION_FLAVOR=dev
build-apk-supported:
	$(MAKE) build-apk ALKION_FLAVOR=supported
# Dart defines of the two local test routes: ALKION_NOTIFICATION_TRACE=1 adds
# the notification trace and ALKION_TIMING=1 the startup and frame timing log.
LOCAL_TEST_DEFINES = $(if $(filter 1,$(ALKION_NOTIFICATION_TRACE)), --dart-define=ALKION_NOTIFICATION_TRACE=true)$(if $(filter 1,$(ALKION_TIMING)), --dart-define=ALKION_TIMING=true)
# Release-mode ARM64 Dev APK signed with the disposable debug certificate only.
# ALKION_PRIVATE_BODY_ASSETS=1 adds the verified staged body models.
# ANDROID_NDK_DIR is the Flutter-pinned NDK the APK verifier strips with.
build-apk-local-test-release:
	@test "$${ALKION_LOCAL_RELEASE_TEST}" = 1 || (echo 'Set ALKION_LOCAL_RELEASE_TEST=1 for a private release-mode test APK.' >&2; exit 2)
	@test "$${ALKION_LOCAL_PROFILE_TEST}" != 1 || (echo 'Unset ALKION_LOCAL_PROFILE_TEST for the release route.' >&2; exit 2)
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set ANDROID_USER_HOME to the existing disposable debug-key directory.' >&2; exit 2)
	@test -n "$${ANDROID_NDK_DIR}" || (echo 'Set ANDROID_NDK_DIR to the explicit Flutter-pinned NDK 28.2.13676358 directory.' >&2; exit 2)
	$(SYNC_CHECK)
	$(MAKE) verify-catalog-bundle
	@if test "$${ALKION_PRIVATE_BODY_ASSETS}" = 1; then $(MAKE) verify-character-body; fi
	$(FLUTTER) build apk --release --no-pub --flavor dev --target-platform android-arm64$(LOCAL_TEST_DEFINES)$(SYNC_DEFINES)
	python3 tool/verify_catalog_apk.py --apk build/app/outputs/flutter-apk/app-dev-release.apk $(CATALOG_APPROVED_PAIR) --platform android-arm64 --generated-jni-dir build/app/intermediates/flutter/devRelease/jniLibs --ndk-dir "$${ANDROID_NDK_DIR}"
# Profile-mode ARM64 Dev APK for Flutter timeline and timing runs, signed like
# a debug build with the disposable debug certificate only. Same options as
# the release route; the APK verifier checks its catalog.
build-apk-local-test-profile:
	@test "$${ALKION_LOCAL_PROFILE_TEST}" = 1 || (echo 'Set ALKION_LOCAL_PROFILE_TEST=1 for a private profile-mode test APK.' >&2; exit 2)
	@test "$${ALKION_LOCAL_RELEASE_TEST}" != 1 || (echo 'Unset ALKION_LOCAL_RELEASE_TEST for the profile route.' >&2; exit 2)
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set ANDROID_USER_HOME to the existing disposable debug-key directory.' >&2; exit 2)
	$(SYNC_CHECK)
	$(MAKE) verify-catalog-bundle
	@if test "$${ALKION_PRIVATE_BODY_ASSETS}" = 1; then $(MAKE) verify-character-body; fi
	$(FLUTTER) build apk --profile --no-pub --flavor dev --target-platform android-arm64$(LOCAL_TEST_DEFINES)$(SYNC_DEFINES)
	python3 tool/verify_catalog_apk.py --apk build/app/outputs/flutter-apk/app-dev-profile.apk $(CATALOG_APPROVED_PAIR) --catalog-only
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
.PHONY: get-online-update analyze-animus
get-online-update:
	$(FLUTTER) pub get
ANIMUS_ANALYZE_FILES ?= lib/animus test/animus
analyze-animus:
	$(DART) analyze $(ANIMUS_ANALYZE_FILES)

# The sync reference server (a test and example tool); options in
# docs/alkion/sync-reference-server.md, for example
# make -C app sync-reference-server SYNC_REFERENCE_ARGS="--port 8080 --policy merge"
.PHONY: sync-reference-server
sync-reference-server:
	$(DART) run tool/sync_reference/main.dart $(SYNC_REFERENCE_ARGS)

# Real synthetic provider/API opt-in. Input contains only the public client
# configuration and a private test bridge; it never contains bearer credentials.
.PHONY: test-animus-live
test-animus-live:
	@test -n "$${ANIMUS_LIVE_FIXTURE}" && test -f "$${ANIMUS_LIVE_FIXTURE}" || (echo 'Set private ANIMUS_LIVE_FIXTURE to a disposable live fixture contract.' >&2; exit 2)
	$(FLUTTER) test --no-pub test/animus/live_connection_integration_test.dart --reporter expanded

# Standalone plugin checkpoint; never launches the normal app or opens a store.
.PHONY: build-animus-native-checkpoint-linux build-animus-native-checkpoint-android
build-animus-native-checkpoint-linux:
	@test -n "$(ANIMUS_NATIVE_CONFIG)" && test -f "$(ANIMUS_NATIVE_CONFIG)" || (echo 'Set ANIMUS_NATIVE_CONFIG to explicit disposable checkpoint JSON.' >&2; exit 2)
	$(FLUTTER) build linux --debug --no-pub --target tool/animus_native_checkpoint.dart --dart-define-from-file="$(ANIMUS_NATIVE_CONFIG)"
build-animus-native-checkpoint-android:
	@test -n "$(ANIMUS_NATIVE_CONFIG)" && test -f "$(ANIMUS_NATIVE_CONFIG)" || (echo 'Set ANIMUS_NATIVE_CONFIG to explicit disposable checkpoint JSON.' >&2; exit 2)
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set the existing disposable Android debug signer directory.' >&2; exit 2)
	ALKION_ANIMUS_NATIVE=1 ALKION_ANIMUS_LOOPBACK_HTTP=1 $(FLUTTER) build apk --debug --no-pub --flavor dev --target-platform android-x64 --target tool/animus_native_checkpoint.dart --dart-define-from-file="$(ANIMUS_NATIVE_CONFIG)"

# Public setup values only; never put credentials/tokens in a Dart define file.
.PHONY: build-animus build-apk-animus
ANIMUS_TARGET_PLATFORM ?= android-arm64
build-animus:
	@test -n "$(ANIMUS_CONFIG)" && test -f "$(ANIMUS_CONFIG)" || (echo 'Set ANIMUS_CONFIG to an explicit setup JSON file.' >&2; exit 2)
	$(FLUTTER) build linux --debug --no-pub --dart-define-from-file="$(ANIMUS_CONFIG)"
build-apk-animus:
	@test "$(ALKION_SYNC)" != 1 || (echo 'ALKION_SYNC=1 cannot be combined with the Animus connection build.' >&2; exit 2)
	@test -n "$(ANIMUS_CONFIG)" && test -f "$(ANIMUS_CONFIG)" || (echo 'Set ANIMUS_CONFIG to an explicit setup JSON file.' >&2; exit 2)
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set the existing disposable Android debug signer directory.' >&2; exit 2)
	@case "$(ANIMUS_PRIVATE_HTTP)" in ''|0|1) ;; *) echo 'ANIMUS_PRIVATE_HTTP must be 0 or 1.' >&2; exit 2 ;; esac
	@case "$(ANIMUS_LOOPBACK_HTTP)" in ''|0|1) ;; *) echo 'ANIMUS_LOOPBACK_HTTP must be 0 or 1.' >&2; exit 2 ;; esac
	@case "$(ANIMUS_TARGET_PLATFORM)" in android-arm64|android-x64) ;; *) echo 'ANIMUS_TARGET_PLATFORM must be android-arm64 or android-x64.' >&2; exit 2 ;; esac
	ALKION_ANIMUS_NATIVE=1 ALKION_ANIMUS_PRIVATE_HTTP="$(ANIMUS_PRIVATE_HTTP)" ALKION_ANIMUS_LOOPBACK_HTTP="$(ANIMUS_LOOPBACK_HTTP)" $(FLUTTER) build apk --debug --no-pub --flavor dev --target-platform "$(ANIMUS_TARGET_PLATFORM)" --dart-define-from-file="$(ANIMUS_CONFIG)"

# Isolated synthetic artwork checkpoint; does not open an Alkion store.
.PHONY: build-character-body-preview stage-character-body verify-character-body
build-character-body-preview:
	ALKION_BODY_PREVIEW_OFFLINE=1 $(FLUTTER) build apk --debug --no-pub --flavor dev --target lib/character_body_preview.dart
stage-character-body:
	@test -n "$(BODY_MALE_ASSETS)" -a -n "$(BODY_FEMALE_ASSETS)" || (echo 'Supply explicit private BODY_MALE_ASSETS and BODY_FEMALE_ASSETS.' >&2; exit 2)
	python3 tool/stage_character_body.py --male-assets "$(BODY_MALE_ASSETS)" --female-assets "$(BODY_FEMALE_ASSETS)"
verify-character-body:
	python3 tool/stage_character_body.py --verify

# Separate offline, synthetic ARM64 artifact. Build only; never install a device.
.PHONY: build-character-body-preview-isolated
build-character-body-preview-isolated:
	@test -n "$${ANDROID_USER_HOME}" && test -f "$${ANDROID_USER_HOME}/debug.keystore" || (echo 'Set ANDROID_USER_HOME to the existing disposable debug signer directory.' >&2; exit 2)
	@if test "$${ALKION_PRIVATE_BODY_ASSETS}" = 1; then $(MAKE) verify-character-body; fi
	ALKION_ISOLATED_BODY_PREVIEW=1 ALKION_BODY_PREVIEW_OFFLINE=1 $(FLUTTER) build apk --debug --no-pub --flavor dev --target-platform android-arm64 --target lib/character_body_preview.dart
	cp -- build/app/outputs/flutter-apk/app-dev-debug.apk build/app/outputs/flutter-apk/alkion-body-preview-isolated-debug.apk

# Rebuild approved brand PNGs, then the existing Android resource set.
.PHONY: brand-icons
brand-icons:
	node tool/generate_brand_assets.mjs
	$(DART) run flutter_launcher_icons -f flutter_launcher_icons.yaml

# Decorative first-use frames only; preserves launcher and master assets.
.PHONY: brand-entry-frames
brand-entry-frames:
	node tool/generate_entry_frames.mjs

# Approved public catalog export in assets/catalog/ (CC BY-SA 4.0 data). The
# pair is the owner's approval; a different export needs a new approval first.
# lib/catalog/catalog_loader.dart and tool/test_import_public_catalog.py repeat
# it; test/catalog/catalog_loader_test.dart keeps the three equal.
override CATALOG_APPROVED_EXPORT_DIGEST := a8d847744b53799167da880939018c4f2ad2df300b54b536b540059c19f33e28
override CATALOG_APPROVED_MANIFEST_SHA256 := 074a1e5117b03b12c34de834c543552e33f3e2e85cf62bd5a9a558e8df5479ed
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
