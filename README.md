<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/alkion-banner-dark.png">
  <img src="docs/assets/brand/alkion-banner-light.png" width="100%" alt="Alkion in very large letters. Behind them an arm made of small characters flexes, its biceps in orange.">
</picture>

# The training log for Android.

Free and open source. Works offline. No account, no ads.

<p>
  <a href="https://github.com/animusstudio/Alkion/releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/button-apk-dark.svg"><img src="docs/assets/brand/button-apk-light.svg" height="52" alt="Download APK"></picture></a>
  <a href="#install-it"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/button-google-play-dark.svg"><img src="docs/assets/brand/button-google-play-light.svg" height="52" alt="Coming soon on Google Play"></picture></a>
  <a href="#install-it"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/brand/button-app-store-dark.svg"><img src="docs/assets/brand/button-app-store-light.svg" height="52" alt="Coming soon on the App Store"></picture></a>
</p>

**The first Alkion release is on its way.** Until then the download is the old app, Reps 0.18.1.

<p>
  <img src="docs/assets/screens/today.png" width="33.3333%" alt="Today: the next training day with the sets for each muscle, and a 3D figure with these muscles in orange."
  ><img src="docs/assets/screens/workout.png" width="33.3333%" alt="A running workout: deadlift warm-ups and a top set are logged, the rest timer runs, and the next set is 2.5 kg heavier than last time."
  ><img src="docs/assets/screens/progress.png" width="33.3333%" alt="Progress of the back squat: a chart of the top set over a year, now 107.5 kg for 5 reps.">
</p>
<p>
  <img src="docs/assets/screens/muscles.png" width="33.3333%" alt="Sets for each muscle in the last 12 weeks, as orange areas on the 3D figure and as a list."
  ><img src="docs/assets/screens/explore.png" width="33.3333%" alt="The 3D figure from behind with the back chosen, and a button that shows its exercises."
  ><img src="docs/assets/screens/history.png" width="33.3333%" alt="History: workouts, records and volume of the last four weeks, and every workout by date.">
</p>

## What it does

- **Log it.** Weight and reps in a few taps, with last time's numbers beside them. Warm-ups, drop sets, supersets, and reps in reserve if you use them.
- **Rest.** The timer starts with the set you log and vibrates when it is over, also with the screen off.
- **See it.** Top sets, estimated max, volume and records for each exercise. Sets for each muscle on a 3D figure. Your bodyweight, and your year at a glance.
- **Plan it.** Training days in the order you want, with sets and rep ranges. Weekly targets for each muscle if you want them.
- **Find it.** 453 exercises with pictures. Search, tap a muscle, or add your own.

Kilograms or pounds, dark or light. In English, German, Spanish and Italian.

## Your data

- **It stays on your phone.** Alkion sends nothing unless you connect a server.
- **One backup file.** Keep it somewhere else and restore it on a new phone.
- **Take it with you.** Export every set as CSV, or share your history as a file.
- **Sync if you want it,** with a server you choose, while the app is open. The [protocol](docs/alkion/sync-protocol.md) is public, so you can write your own server. Sync is not a backup.

## Install it

You need Android 7 or newer on a 64-bit (arm64) phone.

1. Open the [newest release](https://github.com/animusstudio/Alkion/releases/latest) on your phone and tap the file that ends in `.apk`.
2. Open it. Android asks once whether your browser may install apps: allow it.
3. Tap **Install**.

A newer version goes over the old one, and your data stays. Google Play and the App Store come later.

## For developers

Alkion is a [Flutter](https://flutter.dev) app with SQLite on the phone. It needs no backend. Android is the target, Linux is the quick way to try a change, and iOS runs on a simulator so far ([what is missing](docs/alkion/development.md#ios)).

You need [FVM](https://fvm.app), Make and Python 3. Android also needs Java 21 and the Android SDK, Linux [Flutter's desktop tools](https://docs.flutter.dev/platform-integration/linux/setup) and libsecret.

```sh
git clone https://github.com/animusstudio/Alkion.git
cd Alkion
(cd app && fvm install)    # the pinned Flutter 3.44.0
make -C app get-online     # the packages, exactly as locked
make -C app analyze
make -C app test           # everything; one file: TEST=test/path/to/file_test.dart
make -C app build          # the Linux app
ANDROID_USER_HOME=/tmp/alkion-debug-user make -C app build-apk    # a debug APK, "Alkion Dev"
```

Every Flutter command goes through Make, so everybody uses the same version. "Alkion Dev" installs beside the real app and has its own data.

| Folder | What is in it |
| --- | --- |
| `app/lib/` | The app: store, workouts, backup, sync and screens |
| `app/test/` | Tests of units, screens and real SQLite files, all with made-up data |
| `app/tool/` | Checks, generators and an example sync server |
| `docs/alkion/` | How it works today |
| `docs/plans/` | Why it became this way, by date |

Read next: the [app guide](app/README.md), the [setup of a new computer](docs/alkion/continuing-development.md), the [development notes](docs/alkion/development.md), the [sync protocol](docs/alkion/sync-protocol.md) with its [example server](docs/alkion/sync-reference-server.md), and the [exercise catalog](docs/alkion/exercise-catalog.md).

Found a bug? Missing something? [Open an issue](https://github.com/animusstudio/Alkion/issues), also before you start a larger change.

## Where it comes from

Alkion grew out of Reps, a workout tracker with its own server. [Reps 0.18.1](https://github.com/animusstudio/Alkion/releases/tag/v0.18.1) was its last release. The server is no longer part of this repository; [what was removed](docs/alkion/legacy-retirement.md) is written down.

## License

- **Code:** [AGPL-3.0-only](LICENSE). What was published under MIT before [stays under MIT](LICENSES/MIT-legacy.txt).
- **Exercise pictures, exercise data and the 3D figure:** CC BY-SA 4.0, also where the screens above show them. The credits are in the [notices](NOTICE.md).
- **Fonts, icons and other parts from others:** their own terms, also in the [notices](NOTICE.md).
- **Name and logo:** not part of these licenses.

AGPL and CC BY-SA both allow commercial use if you follow their terms. More in the [licensing guide](docs/alkion/licensing.md).

Alkion, by Animus. It records your training and gives no medical advice.
