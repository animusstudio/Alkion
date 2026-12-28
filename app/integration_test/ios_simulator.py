#!/usr/bin/env python3
"""Run a built app on one booted iOS simulator and judge it.

flow     the app flow program (app_flow.dart): passes only on its own PASS and
         with every picture there. No result, a crash or the time limit fails.
         While it runs it asks for pictures of the screen, to be sent to the
         background and for the end of the body figure's page, with the file
         request.txt in the output folder.
         After a PASS it leaves the program and its workout for `save`.
save     the app itself, installed over that program: real taps
         (ios_files/FilesTaps.swift) save a backup to "On My iPhone".
start    the app itself, freshly installed: after 30 seconds it still runs,
         shows the first start screen and has thrown nothing.
restore  the app itself, freshly installed: real taps choose the backup of
         `save`, in the same output folder, and find the workout in History.
         After a PASS it leaves the app and the workout for `sign-in`.
sign-in  the app with its workout: real taps (ios_files/SignInTaps.swift) sign in
         from Profile with name and password. The workout arrives at the
         reference server, and the app is still signed in after opening again.
browser  the app itself, freshly installed: real taps sign in through the
         system's sign-in window, to a server with the data of `sign-in`, in the
         same output folder, and find the workout in History. At last real
         touches (ios_files/FigureTaps.swift) select a muscle on the body figure
         and turn it.
workout  the app itself, freshly installed: real taps
         (ios_files/WorkoutTaps.swift) use a running workout from outside the
         app: iOS' question about notifications, the Dynamic Island, the lock
         screen's list with +30s and Skip rest, also after the app was ended,
         the alert at the end of a rest, and Finish. notes.txt says what was
         seen besides. Then, installed afresh, the app follows Reduce Motion.

The two sign-in checks run their server on this machine, whose addresses the
simulator shares, and stop it. The user and the password are made up.

Every command goes to `xcrun simctl`, or for the taps to `xcodebuild`, with the
given id, checked to be a booted simulator, never a phone. It removes the app
from that simulator. A backup that `save` made stays in the simulator's files.
"""
import argparse
import contextlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time
import urllib.request

BUNDLE = 'dev.animusstudio.alkion.dev'
OTHER_APP = 'com.apple.Preferences'
PICTURES = ('1-first-screen', '2-today', '3-plan', '4-history', '5-progress',
            '6-profile', '7-exercise', '8-explore', '9-explore-turned',
            '10-explore-after-background', '11-today-in-a-workout',
            '12-progress-muscles', '13-today-again', '14-today-turned',
            '15-explore-new-page', '16-explore-new-page-after-background')
FLOW_SECONDS = 900
BACKGROUND_SECONDS = 5
START_SECONDS = 30
APP_FOLDER = Path(__file__).resolve().parents[1]
TAPS = Path(__file__).resolve().parent / 'ios_files' / 'AlkionFiles.xcodeproj'
TAPS_BUILD = APP_FOLDER / 'build' / 'ios_files'
TAPS_SECONDS = 480
SAVE_PICTURES = ('1-save-dialog', '2-save-on-my-iphone', '3-saved')
RESTORE_PICTURES = ('4-open-dialog', '5-open-on-my-iphone', '6-restored')
SIGN_IN_PICTURES = ('1-name-and-password', '2-connected', '3-synced',
                    '4-still-signed-in')
BROWSER_PICTURES = ('1-sign-in-window', '2-window-closed', '3-connected',
                    '4-workout-in-history', '5-figure-tapped',
                    '6-figure-turned')
WORKOUT_PICTURES = ('1-explanation', '1-question', '2-rest', '3-island',
                    '3-island-open', '4-list', '5-more', '6-alert',
                    '6-list-after-the-rest', '7-ended-more', '7-opened',
                    '8-ended-skip', '8-opened', '9-finished', '9-list-empty')
# Its rests run in real time.
WORKOUT_SECONDS = 1200
FIRST_SCREEN_SECONDS = 90
SERVER_DATA = 'server-data.json'
SERVER_SECONDS = 120
USER, PASSWORD = 'sam', 'synthetic26'
VM_PORT = 50127


class Failed(Exception):
    """The app did not do what it should."""


def simctl(*arguments, check=True, timeout=120, **options):
    return subprocess.run(['xcrun', 'simctl', *arguments], check=check,
                          text=True, stdout=subprocess.PIPE, timeout=timeout,
                          **options).stdout


class Simulator:
    def __init__(self, identifier):
        booted = json.loads(simctl('list', 'devices', 'booted', '-j'))['devices']
        if not any(device['udid'] == identifier
                   for runtime, devices in booted.items() if '.iOS-' in runtime
                   for device in devices):
            sys.exit(f'{identifier!r} is not the id of a booted iOS simulator.')
        self.id = identifier

    def start(self, app, *arguments):
        """Install [app] with empty storage and start it."""
        self.install(app, fresh=True)
        self.since = time.strftime('%Y-%m-%d %H:%M:%S')
        self.pid = self.open(BUNDLE, *arguments)

    def open(self, bundle, *arguments):
        """Bring an app to the front, started if it does not run; its pid."""
        opened = simctl('launch', self.id, bundle, *arguments)
        return int(opened.rsplit(':', 1)[1])

    def has_app(self):
        return bool(simctl('get_app_container', self.id, BUNDLE, 'data',
                           check=False).strip())

    def install(self, app, *, fresh):
        """Install [app], over the installed one and its data unless [fresh]."""
        if fresh:
            self.remove()
        simctl('install', self.id, str(app))

    def alive(self):
        try:
            os.kill(self.pid, 0)
            return True
        except ProcessLookupError:
            return False

    def picture(self, file):
        """A picture of the screen, with a second try if the first one hangs.

        On a slow Mac one takes about 11 seconds. Two tries fit in the time that
        app_flow.dart waits for the Mac.
        """
        take = ('io', self.id, 'screenshot', '--type=png', str(file))
        try:
            simctl(*take, timeout=40)
        except subprocess.TimeoutExpired:
            print(f'No picture {file.name} after 40 seconds; once more.')
            simctl(*take, timeout=40)

    def end_pages(self):
        """End the process of every web page on this simulator, as iOS itself
        does to free memory.

        Only a child of this simulator's own launchd that also runs from the
        simulator's files: never a page of the Mac or of another simulator.
        """
        listed = subprocess.run(
            ['ps', '-axww', '-o', 'pid=', '-o', 'ppid=', '-o', 'command='],
            check=True, text=True, errors='replace', stdout=subprocess.PIPE,
            timeout=60).stdout
        rows = [row for row in (line.split(None, 2)
                                for line in listed.splitlines()) if len(row) == 3]
        launchd = {pid for pid, _, command in rows
                   if 'launchd_sim' in command and self.id in command}
        pages = [int(pid) for pid, parent, command in rows
                 if parent in launchd and 'WebContent' in command
                 and ('/CoreSimulator/' in command or '.simruntime/' in command)]
        if not pages:
            seen = [' '.join(row) for row in rows
                    if 'WebContent' in row[2] or 'launchd_sim' in row[2]]
            raise Failed('No web page runs on this simulator, only:\n'
                         + '\n'.join(seen))
        for pid in pages:
            with contextlib.suppress(ProcessLookupError):
                os.kill(pid, signal.SIGKILL)

    def log(self):
        return simctl('spawn', self.id, 'log', 'show', '--start', self.since,
                      '--info', '--debug', '--style', 'compact',
                      '--predicate', f'processID == {self.pid}')

    def stop(self):
        simctl('terminate', self.id, BUNDLE, check=False)

    def remove(self):
        self.stop()
        simctl('uninstall', self.id, BUNDLE, check=False)


def missing(pictures, output):
    return [name for name in pictures
            if not (output / f'{name}.png').is_file()
            or not (output / f'{name}.png').stat().st_size]


def answer(simulator, output):
    """Do what the program asks for in request.txt, then delete that file."""
    file = output / 'request.txt'
    if not file.exists():
        return
    request = file.read_text()
    try:
        # No `match`: the Python that comes with Xcode is older than that.
        if request.startswith('picture '):
            name = request.split()[1]
            part = output / f'{name}.part'
            simulator.picture(part)
            part.replace(output / f'{name}.png')
        elif request == 'end the page':
            simulator.end_pages()
            # The figure loads again, under its skeleton: to look at, no proof.
            time.sleep(1)
            simulator.picture(output / 'figure-loading.png')
        elif request in ('background', 'end the page in the background'):
            simulator.open(OTHER_APP)
            time.sleep(BACKGROUND_SECONDS)
            if request != 'background':
                simulator.end_pages()
            # Opened again, a running app comes back as it was.
            if simulator.open(BUNDLE) != simulator.pid:
                raise Failed('The app did not live through the background.')
        else:
            raise Failed(f'The program asked for {request!r}.')
    except (subprocess.SubprocessError, OSError) as error:
        raise Failed(f'The simulator refused {request!r}: {error}') from error
    file.unlink()


def flow(simulator, app, output):
    if any(output.iterdir()):
        sys.exit(f'{output} is not empty.')
    passed = False
    result = output / 'result.txt'
    simulator.start(app)
    try:
        end = time.monotonic() + FLOW_SECONDS
        while not result.exists():
            if not simulator.alive() and not result.exists():
                raise Failed('The app stopped before it gave a result.')
            if time.monotonic() > end:
                raise Failed(f'No result after {FLOW_SECONDS} seconds.')
            answer(simulator, output)
            time.sleep(.2)
        text = result.read_text()
        if text != 'PASS\n':
            raise Failed(text)
        if absent := missing(PICTURES, output):
            raise Failed(f'Pictures missing: {", ".join(absent)}')
        passed = True
    except Failed:
        steps = output / 'steps.txt'
        print('Steps begun:', steps.read_text().split('\n')[:-1]
              if steps.exists() else 'none')
        figure = output / 'figure.txt'
        print('What the body figure said:', figure.read_text()
              if figure.exists() else 'nothing')
        # The reason matters more than its picture.
        with contextlib.suppress(subprocess.SubprocessError):
            simulator.picture(output / 'at-the-failure.png')
        log = simulator.log()
        (output / 'flow.log').write_text(log)
        # What the program itself said, for a run that could not write.
        said = [line.split('flutter: ', 1)[1] for line in log.splitlines()
                if 'flutter: ' in line]
        print('\n'.join(said[:60]))
        raise
    finally:
        if passed:
            simulator.stop()
        else:
            simulator.remove()


def widgets(port=VM_PORT):
    """The widget tree of the running debug app, from its Dart VM service."""
    def ask(method):
        with urllib.request.urlopen(
                f'http://127.0.0.1:{port}/{method}', timeout=60) as answer:
            return json.load(answer)['result']
    isolates = ask('getVM')['isolates']
    main = next(i['id'] for i in isolates if i['name'] == 'main')
    return ask(f'ext.flutter.debugDumpApp?isolateId={main}')['data']


def start(simulator, app, output):
    # The two engine switches only open the service [widgets] reads.
    simulator.start(app, f'--vm-service-port={VM_PORT}',
                    '--disable-service-auth-codes')
    try:
        time.sleep(START_SECONDS)
        alive = simulator.alive()
        simulator.picture(output / '0-started.png')
        log = simulator.log()
        (output / 'start.log').write_text(log)
        if not alive:
            raise Failed(f'The app stopped within {START_SECONDS} seconds.')
        # Every debug start prints this line, so a log without it would hold no
        # exception either. The port ties the widget tree below to this app.
        if f'The Dart VM service is listening on http://127.0.0.1:{VM_PORT}/' not in log:
            raise Failed('The log has no line of the app: it proves nothing.')
        for mark in ('Unhandled Exception', 'EXCEPTION CAUGHT BY'):
            if mark in log:
                raise Failed('The app threw while it started:\n'
                             + log[log.index(mark):][:6000])
        # A launch failure is shown on its own screen and logged nowhere.
        tree = widgets()
        (output / 'widgets.txt').write_text(tree)
        if 'LaunchFailureScreen' in tree or 'FirstStartScreen' not in tree:
            raise Failed('The app does not show the first start screen; '
                         'see 0-started.png and widgets.txt.')
    finally:
        simulator.remove()


def xcodebuild(simulator, action, log, *arguments, given=None,
               seconds=TAPS_SECONDS):
    """Run the project of the taps; its whole output goes to [log].

    [given] are names and values for the tests, beside OUTPUT.
    """
    with log.open('w') as file:
        try:
            code = subprocess.run(
                ['xcodebuild', action, '-project', str(TAPS),
                 '-scheme', 'AlkionFiles',
                 '-destination', f'platform=iOS Simulator,id={simulator.id}',
                 '-derivedDataPath', str(TAPS_BUILD), *arguments],
                stdout=file, stderr=subprocess.STDOUT, timeout=seconds,
                # xcodebuild hands them to the tests without the prefix.
                env={**os.environ, 'TEST_RUNNER_OUTPUT': str(log.parent),
                     **{f'TEST_RUNNER_{name}': value
                        for name, value in (given or {}).items()}},
            ).returncode
        except subprocess.TimeoutExpired:
            code = f'no end after {seconds} seconds'
    if code != 0:
        lines = log.read_text(errors='replace').splitlines()
        print('\n'.join([line for line in lines if 'error:' in line][:20]
                        + ['...'] + lines[-20:]))
        raise Failed(f'xcodebuild {action}: {code}; see {log.name} and, where '
                     'the test got that far, the at-the-failure files.')


def taps(simulator, app, output, half, test, pictures, *, fresh, leave=False,
         given=None, seconds=TAPS_SECONDS):
    """Run one test of the taps; [leave] keeps the app after it passed."""
    passed = False
    # Nothing of an earlier run may pass for this one.
    for name in pictures:
        (output / f'{name}.png').unlink(missing_ok=True)
    for file in output.glob('at-the-failure*'):
        file.unlink()
    result = output / f'{half}.xcresult'
    shutil.rmtree(result, ignore_errors=True)
    # Before anything is removed: a mistake in the taps keeps the workout.
    xcodebuild(simulator, 'build-for-testing', output / f'{half}-build.log')
    try:
        simulator.install(app, fresh=fresh)
        try:
            xcodebuild(simulator, 'test-without-building',
                       output / f'{half}.log',
                       f'-only-testing:AlkionFiles/{test}',
                       '-resultBundlePath', str(result),
                       # A second test device would be a copy without the app.
                       '-parallel-testing-enabled', 'NO',
                       # Else a failure first collects system logs for minutes.
                       '-collect-test-diagnostics', 'never',
                       given=given, seconds=seconds)
        except Failed:
            simulator.picture(output / f'{half}-at-the-end.png')
            raise
        # The last one is taken at the end, so a test that did not run fails.
        if absent := missing(pictures, output):
            raise Failed(f'Pictures missing: {", ".join(absent)}')
        passed = True
    finally:
        if not (passed and leave):
            simulator.remove()


def save(simulator, app, output):
    if any(output.iterdir()):
        sys.exit(f'{output} is not empty.')
    if not simulator.has_app():
        raise Failed('The app is not there: `flow` leaves it, with its workout.')
    taps(simulator, app, output, 'save', 'FilesTaps/testSave', SAVE_PICTURES,
         fresh=False)


def restore(simulator, app, output):
    if not (output / 'backup.txt').is_file():
        raise Failed(f'{output} holds no backup.txt: `save` writes it.')
    taps(simulator, app, output, 'restore', 'FilesTaps/testRestore',
         RESTORE_PICTURES, fresh=True, leave=True)


@contextlib.contextmanager
def serving(dart, log, *command):
    """The address of a server program of app/tool, while the block runs.

    The program picks a free port and says its address; its output goes to
    [log].
    """
    with log.open('w') as file:
        process = subprocess.Popen(
            [*shlex.split(dart), *command], cwd=APP_FOLDER,
            stdin=subprocess.DEVNULL, stdout=file, stderr=subprocess.STDOUT,
            # A group of its own, so that stopping it reaches a wrapper's child.
            start_new_session=True)
    try:
        yield answering(process, log)
    finally:
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(process.pid, signal.SIGKILL)
        process.wait()


def answering(process, log):
    """Wait until the server of [process] answers; return its address."""
    end = time.monotonic() + SERVER_SECONDS
    while time.monotonic() < end:
        said = re.search(r' at (http://127\.0\.0\.1:\d+)$',
                         log.read_text(errors='replace'), re.MULTILINE)
        if said:
            with contextlib.suppress(OSError):
                with urllib.request.urlopen(
                        f'{said[1]}/.well-known/alkion-sync', timeout=10):
                    return said[1]
        if process.poll() is not None:
            break
        time.sleep(0.5)
    raise Failed(f'The server does not answer; see {log.name}:\n'
                 + log.read_text(errors='replace')[-2000:])


def has_workout(data):
    """Whether the reference server's file [data] holds a workout."""
    return data.is_file() and any(
        record['collection'] == 'workouts' and not record['deleted']
        for record in json.loads(data.read_text())['records'])


def sign_in(simulator, app, output, dart):
    if any(output.iterdir()):
        sys.exit(f'{output} is not empty.')
    if not simulator.has_app():
        raise Failed('The app is not there: `restore` leaves it, with its workout.')
    data = output / SERVER_DATA
    with serving(dart, output / 'reference-server.log',
                 'tool/sync_reference/main.dart', '--port', '0',
                 '--policy', 'merge', '--sign-in', 'credentials',
                 '--user', USER, '--password', PASSWORD,
                 '--data', str(data)) as address:
        taps(simulator, app, output, 'sign-in', 'SignInTaps/testSignIn',
             SIGN_IN_PICTURES, fresh=False,
             given={'SERVER': address, 'SERVER_USER': USER,
                    'SERVER_PASSWORD': PASSWORD})
    if not has_workout(data):
        raise Failed(f'The workout did not arrive: {SERVER_DATA} holds none.')


def browser(simulator, app, output, dart):
    data = output / SERVER_DATA
    if not has_workout(data):
        raise Failed(f'{data} holds no workout: `sign-in` leaves it.')
    with serving(dart, output / 'browser-server.log',
                 'tool/oidc_code_stand_in.dart', '--data', str(data)) as address:
        taps(simulator, app, output, 'browser', 'SignInTaps/testBrowser',
             BROWSER_PICTURES, fresh=True, given={'SERVER': address})


def workout(simulator, app, output):
    if any(output.iterdir()):
        sys.exit(f'{output} is not empty.')
    failures = []
    # Neither needs the other, so one run shows both.
    for check in (workout_taps, reduced_motion):
        try:
            check(simulator, app, output)
        except (Failed, subprocess.SubprocessError, OSError) as failure:
            failures.append(f'{check.__name__}: {failure}')
    if failures:
        raise Failed('\n'.join(failures))


def workout_taps(simulator, app, output):
    try:
        taps(simulator, app, output, 'workout', 'WorkoutTaps/testWorkout',
             WORKOUT_PICTURES, fresh=True, seconds=WORKOUT_SECONDS)
    finally:
        notes = output / 'notes.txt'
        print('What the taps noted:\n' + notes.read_text()
              if notes.exists() else 'The taps noted nothing.')


def reduced_motion(simulator, app, output):
    """The app's screens get iOS' own switch, off and on.

    Read in the app itself, because its binding (app/lib/util/reduced_motion.dart)
    is what puts the switch at the root, and app_flow.dart brings one of its own.
    simctl has no command for the switch, so it is written where iOS keeps it.
    """
    switch = 'com.apple.Accessibility', 'ReduceMotionEnabled'
    try:
        # A port of its own for each start: the first may not be free yet.
        for on, port in ((False, VM_PORT), (True, VM_PORT + 1)):
            simctl('spawn', simulator.id, 'defaults', 'write', *switch,
                   '-bool', 'true' if on else 'false')
            simulator.start(app, f'--vm-service-port={port}',
                            '--disable-service-auth-codes')
            tree = first_screen(simulator, port)
            name = f'reduce-motion-{"on" if on else "off"}'
            (output / f'{name}.txt').write_text(tree)
            simulator.picture(output / f'{name}.png')
            if stands_still(tree) != on:
                raise Failed(
                    'The app ignores Reduce Motion, or this iOS does not read '
                    'the switch where it was written' if on else
                    'The app stands still without Reduce Motion, or its widget '
                    f'tree does not say; see {name}.txt.')
        print('The app follows Reduce Motion.')
    finally:
        simulator.remove()
        simctl('spawn', simulator.id, 'defaults', 'delete', *switch,
               check=False)


def first_screen(simulator, port):
    """The widget tree, once it holds the first start screen."""
    end = time.monotonic() + FIRST_SCREEN_SECONDS
    seen = 'no answer'
    while time.monotonic() < end:
        # Until the app is up the service refuses, or knows no app yet.
        try:
            tree = widgets(port)
            if 'FirstStartScreen' in tree:
                return tree
            seen = 'another screen'
        except (OSError, KeyError, StopIteration, ValueError) as error:
            seen = repr(error)
        if not simulator.alive():
            raise Failed('The app stopped while it started.')
        time.sleep(1)
    raise Failed(f'No first start screen after {FIRST_SCREEN_SECONDS} '
                 f'seconds: {seen}')


def stands_still(tree):
    """What ReducedMotionQuery tells the screens below it; None if unknown."""
    below = tree.partition('ReducedMotionQuery')[2]
    # A long line is broken, with the tree's own lines at the start of the next.
    said = re.search(r'disableAnimations:\W*(true|false)', below)
    return said and said[1] == 'true'


CHECKS = {'flow': flow, 'save': save, 'start': start, 'restore': restore,
          'workout': workout}
# These also start a server, a Dart program.
SERVER_CHECKS = {'sign-in': sign_in, 'browser': browser}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('check', choices=[*CHECKS, *SERVER_CHECKS])
    parser.add_argument('--simulator', required=True)
    parser.add_argument('--app', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--dart', default='dart', help='the Dart command')
    arguments = parser.parse_args()
    simulator = Simulator(arguments.simulator)
    output = arguments.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    # A stopped CI step still stops the servers it started.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit('Stopped.'))
    try:
        if arguments.check in SERVER_CHECKS:
            SERVER_CHECKS[arguments.check](simulator, arguments.app, output,
                                           arguments.dart)
        else:
            CHECKS[arguments.check](simulator, arguments.app, output)
    except Failed as failure:
        sys.exit(f'FAIL: {failure}')
    print('PASS')


if __name__ == '__main__':
    main()
