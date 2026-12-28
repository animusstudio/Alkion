#!/usr/bin/env python3
"""Check which release and profile builds app/android/app/build.gradle.kts lets run.

Runs the real Gradle build with --dry-run: every guard decides before a task
runs, so nothing is compiled or signed. The keys are throwaway ones made here,
in a temporary folder outside the repository. Needs android/gradlew, which
`make -C app test-release-guards` creates first.
"""
import base64
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ANDROID = Path(__file__).resolve().parents[1] / 'android'
PASSWORD = 'throwaway \\ pass=word'  # Taken as written, with no escapes.
WRONG = 'not-the-password'
APK, BUNDLE = 'assembleSupportedRelease', 'bundleSupportedRelease'
DEV_RELEASE, DEV_PROFILE = 'assembleDevRelease', 'assembleDevProfile'
RELEASE_TEST = {'ALKION_LOCAL_RELEASE_TEST': '1'}
PROFILE_TEST = {'ALKION_LOCAL_PROFILE_TEST': '1'}
BLOCKED = 'Release tasks require the opt-in local dev APK test route'
PROFILE_BLOCKED = 'Profile tasks require the opt-in local dev APK profile route'


def make_key(path, alias, subject):
    subprocess.run(
        ['keytool', '-genkeypair', '-keystore', str(path), '-storetype', 'PKCS12',
         '-storepass:env', 'THROWAWAY', '-alias', alias, '-dname', subject,
         '-keyalg', 'RSA', '-keysize', '2048', '-validity', '30'],
        check=True, capture_output=True, env={**os.environ, 'THROWAWAY': PASSWORD})
    return path


def signing_file(path, app, upload, **changed):
    entries = {}
    for group, key in (('app', app), ('upload', upload)):
        entries |= {f'{group}.storeFile': key, f'{group}.storePassword': PASSWORD,
                    f'{group}.keyAlias': group, f'{group}.keyPassword': PASSWORD}
    entries |= {name.replace('_', '.'): value for name, value in changed.items()}
    path.write_text('# Throwaway keys\n\n' + ''.join(
        f'{name}={value}\n' for name, value in entries.items() if value is not None))
    return path


def cases(home):
    """Yield (name, task arguments, environment, None or the refusal's text)."""
    app = make_key(home / 'app.p12', 'app', 'CN=Throwaway app')
    upload = make_key(home / 'upload.p12', 'upload', 'CN=Throwaway upload')
    debug = make_key(home / 'debug.p12', 'app', 'C=US, O=Android, CN=Android Debug')
    good = signing_file(home / 'signing.properties', app, upload)
    inside = ANDROID / 'app/build.gradle.kts'
    link = home / 'link.properties'
    link.symlink_to(inside)

    def store(kind, path=good, **more):
        return {'ALKION_STORE_BUILD': kind, 'ALKION_SIGNING_PROPERTIES': str(path), **more}

    def changed(name, **entries):
        return signing_file(home / f'{name}.properties', app, upload, **entries)

    yield 'bundle', [BUNDLE], store('bundle'), None
    yield 'APK', [f':app:{APK}'], store('apk'), None
    # Each file needs only its own key.
    yield 'bundle without the app key', [BUNDLE], store('bundle', changed(
        'upload-only', app_storeFile=None, app_storePassword=None,
        app_keyAlias=None, app_keyPassword=None)), None

    yield 'no signing file named', [BUNDLE], {'ALKION_STORE_BUILD': 'bundle'}, \
        'set ALKION_SIGNING_PROPERTIES'
    yield 'signing file missing', [APK], store('apk', home / 'none'), \
        'the signing file does not exist'
    yield 'signing file by relative path', [APK], store('apk', 'signing.properties'), \
        'the signing file must be a full path'
    yield 'signing file in the repository', [APK], store('apk', inside), \
        'the signing file must be outside the repository'
    yield 'signing file linked into the repository', [APK], store('apk', link), \
        'the signing file must be outside the repository'
    yield 'unknown entry', [APK], store('apk', changed('unknown', app_passphrase='x')), \
        'line 11 of the signing file is not a known entry'
    yield 'entry missing', [APK], store('apk', changed('entry', app_keyAlias=None)), \
        'the signing file has no app.keyAlias'
    yield 'key file missing', [BUNDLE], store('bundle', changed(
        'key-file', upload_storeFile=home / 'none.p12')), 'upload.storeFile does not exist'
    yield 'key file in the repository', [APK], store('apk', changed(
        'key-inside', app_storeFile=inside)), 'app.storeFile must be outside the repository'
    yield 'wrong store password', [APK], store('apk', changed(
        'store-password', app_storePassword=WRONG)), 'app.storePassword does not open app.storeFile'
    yield 'wrong key password', [APK], store('apk', changed(
        'key-password', app_keyPassword=WRONG)), 'app.keyPassword does not open the key'
    yield 'wrong key name', [APK], store('apk', changed('alias', app_keyAlias='other')), \
        'app.storeFile has no key named by app.keyAlias'
    yield 'debug certificate', [APK], store('apk', changed('debug', app_storeFile=debug)), \
        'app.storeFile holds the Android debug certificate'

    yield 'unknown kind', [APK], store('all'), 'ALKION_STORE_BUILD must be bundle or apk'
    yield 'bundle route, APK task', [APK], store('bundle'), f'runs only {BUNDLE}'
    yield 'APK route, dev task', [DEV_RELEASE], store('apk'), f'runs only {APK}'
    yield 'APK route, a second task', [APK, BUNDLE], store('apk'), f'runs only {APK}'
    yield 'store and release test', [APK], store('apk', **RELEASE_TEST), \
        'unset ALKION_LOCAL_RELEASE_TEST'
    yield 'store and profile test', [APK], store('apk', **PROFILE_TEST), \
        'unset ALKION_LOCAL_PROFILE_TEST'
    yield 'store with a server address', [APK], store(
        'apk', ALKION_SYNC_DEFAULT_SERVER='https://sync.example.org'), \
        'unset ALKION_SYNC_DEFAULT_SERVER'
    define = base64.b64encode(b'ALKION_SYNC_DEFAULT_SERVER=https://sync.example.org').decode()
    yield 'store with a Dart define', [APK, f'-Pdart-defines={define}'], store('apk'), \
        'no Dart define is allowed, found ALKION_SYNC_DEFAULT_SERVER'
    yield 'store with another target', [APK, '-Ptarget=lib/character_body_preview.dart'], \
        store('apk'), 'the target must be lib/main.dart'

    yield 'dev debug', ['assembleDevDebug'], {}, None
    yield 'supported debug', ['assembleSupportedDebug'], {}, None
    yield 'release test', [DEV_RELEASE], RELEASE_TEST, None
    yield 'profile test', [DEV_PROFILE], PROFILE_TEST, None
    yield 'both tests', [DEV_RELEASE], RELEASE_TEST | PROFILE_TEST, \
        'Choose one of the local release and local profile test routes'
    yield 'dev release alone', [DEV_RELEASE], {}, BLOCKED
    yield 'dev profile alone', [DEV_PROFILE], {}, PROFILE_BLOCKED
    yield 'signing file without the route', [BUNDLE], \
        {'ALKION_SIGNING_PROPERTIES': str(good)}, BLOCKED
    yield 'release test, supported', [APK], RELEASE_TEST, BLOCKED
    yield 'release test, dev bundle', ['bundleDevRelease'], RELEASE_TEST, BLOCKED
    yield 'release test, everything', ['assembleRelease'], RELEASE_TEST, BLOCKED
    yield 'profile test, supported', ['assembleSupportedProfile'], PROFILE_TEST, PROFILE_BLOCKED


def run(arguments, environment, home):
    clean = {name: value for name, value in os.environ.items() if not name.startswith('ALKION_')}
    result = subprocess.run(
        ['./gradlew', '--dry-run', '--console=plain', *arguments], cwd=ANDROID, text=True,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        env={**clean, 'ANDROID_USER_HOME': str(home), **environment})
    return result.returncode, result.stdout


def problem(arguments, refusal, code, output):
    if PASSWORD in output or WRONG in output:
        return 'a password is in the output'
    if refusal is None:
        task = f":app:{arguments[0].removeprefix(':app:')} SKIPPED"
        return None if code == 0 and task in output else 'was refused'
    if code == 0:
        return 'was allowed'
    return None if refusal in output else f'has no message {refusal!r}'


def main():
    if not (ANDROID / 'gradlew').is_file():
        sys.exit('Release guards: android/gradlew is missing, run make -C app test-release-guards')
    failed = count = 0
    with tempfile.TemporaryDirectory(prefix='alkion-release-guards-') as temporary:
        home = Path(temporary).resolve()
        for name, arguments, environment, refusal in cases(home):
            code, output = run(arguments, environment, home)
            count += 1
            if found := problem(arguments, refusal, code, output):
                failed += 1
                shown = output.replace(PASSWORD, '***').replace(WRONG, '***')
                print(f'FAILED {name}: {found}\n{shown[-3000:]}', flush=True)
            else:
                print(f"ok {name}: {'allowed' if refusal is None else 'refused'}", flush=True)
    if failed:
        sys.exit(f'Release guards: {failed} of {count} cases failed')
    print(f'Release guards: {count} cases checked')


if __name__ == '__main__':
    main()
