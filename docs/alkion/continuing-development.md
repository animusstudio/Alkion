# Continuing Alkion development

How to set up a computer for work on Alkion. Development happens on `main`.

The UI/UX source through `84aa2fd96e6bb5f310d16f6eed9bd663f2248407` (2026-10-26)
was published here as one snapshot on top of the public baseline. Its original
commits and reference studies stay private; what was left out is named
[below](#body-figure).

## Fresh checkout

Clone the repository and install [FVM](https://fvm.app), Make and Python 3; FVM
brings Flutter 3.44.0. Android also needs Java 21 and an Android SDK. The Linux app
needs Clang, CMake, Ninja, `pkg-config`, GTK 3 and libsecret with their development
files. The full tests also call a C compiler, `cc`. Node.js is only for the checks
of the 3D figure and for redrawing the app icon and the frames of the first start.
From the repository root:

```sh
cd app
fvm install
cd ..
make -C app get-online
make -C app alkion-toolchain
make -C app analyze
make -C app test TEST=--concurrency=2
make -C app format
make -C app build
```

`fvm install` reads the committed Flutter 3.44.0 pin. `get-online` is an explicit
connected bootstrap with the committed dependency lock enforced; it does not
upgrade dependencies. After the cache is populated, use the default offline
`make -C app get`. All local Flutter/Dart execution goes through Make and FVM.
`format` checks only. Builds do not install or launch the app. See the
[app README](../../app/README.md) and [development guide](development.md).

For Android, configure Java 21 and your SDK, then select an explicit disposable
directory for debug signing:

```sh
ANDROID_USER_HOME=/absolute/disposable/alkion-debug-user make -C app build-apk
```

The default package is Alkion Dev. Keep the same disposable debug signer when
updating a test installation. Final signing and releases are separate decisions of
the owner.

## Body figure

The body figure is in `app/android/app/src/main/assets/body_models/`, so every
Android build shows the 3D body. It is licensed CC BY-SA 4.0
([notice and credits](../../app/android/app/src/main/assets/body_models/NOTICE.md)).
`make -C app verify-body-models` checks its files against their approved hashes
and rejects any other file beside them. Every APK route runs it before the build
and again on the finished APK. See
[character-body runtime](character-body-runtime.md).

The traced `body-map-study` and contour-derived `body-volume-study` reference
trees are omitted from this publication because their source reuse rights are
unresolved. They remain preserved privately; dated plans and check outcomes
describe those historical trees. The CC0 MakeHuman `body-3d-study` and generic
`body-glb-study` conversion/rendering tools remain in `docs/design/`. The latter
still requires explicit private inputs for source/pose checks and previews.
