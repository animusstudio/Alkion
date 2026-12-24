#!/usr/bin/env python3
"""Run a built app on one booted iOS simulator and judge it.

flow   the app flow program (app_flow.dart): passes only on its own PASS and
       with every picture there. No result, a crash or the time limit fails.
start  the app itself, freshly installed: after 30 seconds it still runs, shows
       the first start screen and has thrown nothing.

Every command goes to `xcrun simctl` with the given id, which reaches booted
simulators only, never a phone. It removes the app from that simulator.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time
import urllib.request

BUNDLE = 'dev.animusstudio.alkion.dev'
PICTURES = ('1-first-screen', '2-today', '3-plan', '4-history', '5-progress',
            '6-profile')
FLOW_SECONDS = 600
START_SECONDS = 30
VM_PORT = 50127


class Failed(Exception):
    """The app did not do what it should."""


def simctl(*arguments, check=True, **options):
    return subprocess.run(['xcrun', 'simctl', *arguments], check=check,
                          text=True, stdout=subprocess.PIPE, timeout=120,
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
        """Install [app] with empty storage, start it, return its process id."""
        simctl('uninstall', self.id, BUNDLE, check=False)
        simctl('install', self.id, str(app))
        self.since = time.strftime('%Y-%m-%d %H:%M:%S')
        started = simctl('launch', self.id, BUNDLE, *arguments)
        self.pid = int(started.rsplit(':', 1)[1])

    def alive(self):
        try:
            os.kill(self.pid, 0)
            return True
        except ProcessLookupError:
            return False

    def picture(self, file):
        simctl('io', self.id, 'screenshot', str(file))

    def log(self):
        return simctl('spawn', self.id, 'log', 'show', '--start', self.since,
                      '--info', '--debug', '--style', 'compact',
                      '--predicate', f'processID == {self.pid}')

    def remove(self):
        simctl('terminate', self.id, BUNDLE, check=False)
        simctl('uninstall', self.id, BUNDLE, check=False)


def flow(simulator, app, output):
    if any(output.iterdir()):
        sys.exit(f'{output} is not empty.')
    result = output / 'result.txt'
    simulator.start(app)
    try:
        end = time.monotonic() + FLOW_SECONDS
        while not result.exists():
            if not simulator.alive() and not result.exists():
                raise Failed('The app stopped before it gave a result.')
            if time.monotonic() > end:
                raise Failed(f'No result after {FLOW_SECONDS} seconds.')
            time.sleep(1)
        text = result.read_text()
        if text != 'PASS\n':
            raise Failed(text)
        missing = [name for name in PICTURES
                   if not (output / f'{name}.png').is_file()
                   or not (output / f'{name}.png').stat().st_size]
        if missing:
            raise Failed(f'Pictures missing: {", ".join(missing)}')
    except Failed:
        steps = output / 'steps.txt'
        print('Steps begun:', steps.read_text().split('\n')[:-1]
              if steps.exists() else 'none')
        simulator.picture(output / 'at-the-failure.png')
        log = simulator.log()
        (output / 'flow.log').write_text(log)
        # What the program itself said, for a run that could not write.
        said = [line.split('flutter: ', 1)[1] for line in log.splitlines()
                if 'flutter: ' in line]
        print('\n'.join(said[:60]))
        raise
    finally:
        simulator.remove()


def widgets():
    """The widget tree of the running debug app, from its Dart VM service."""
    def ask(method):
        with urllib.request.urlopen(
                f'http://127.0.0.1:{VM_PORT}/{method}', timeout=60) as answer:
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('check', choices=('flow', 'start'))
    parser.add_argument('--simulator', required=True)
    parser.add_argument('--app', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    arguments = parser.parse_args()
    simulator = Simulator(arguments.simulator)
    output = arguments.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    try:
        (flow if arguments.check == 'flow' else start)(
            simulator, arguments.app, output)
    except Failed as failure:
        sys.exit(f'FAIL: {failure}')
    print('PASS')


if __name__ == '__main__':
    main()
