"""Synthetic texts and files only: no key, no built app."""
import base64
import gzip
import hashlib
import io
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest
from zipfile import ZIP_DEFLATED, ZipFile

import verify_store_build as store

VERSION = ('1.2.3', '45')
BADGING = '\n'.join([
    f"package: name='{store.ID}' versionCode='45' versionName='1.2.3' compileSdkVersion='36'",
    *(f"uses-permission: name='{name}'" for name in sorted(store.PERMISSIONS)),
    "application-label:'Alkion'",
    '',
])
TREE = f'''
  A: http://schemas.android.com/apk/res/android:scheme(0x01010027)="https" (Raw: "https")
  A: http://schemas.android.com/apk/res/android:scheme(0x01010027)="{store.ID}" (Raw: "x")
  A: http://schemas.android.com/apk/res/android:authorities(0x01010018)="{store.ID}.files" (Raw: "x")
'''


def library(alignment, kind=1, bits=2):
    """An ELF header and one program header: no usable library."""
    header = bytearray(64)
    header[:6] = b'\x7fELF' + bytes([bits, 1])
    struct.pack_into('<Q', header, 32, 64)
    struct.pack_into('<HH', header, 54, 56, 1)
    segment = bytearray(56)
    struct.pack_into('<I', segment, 0, kind)
    struct.pack_into('<Q', segment, 48, alignment)
    return bytes(header + segment)


def archive(**members):
    stream = io.BytesIO()
    with ZipFile(stream, 'w') as file:
        for name, data in members.items():
            file.writestr(name, data)
    return ZipFile(stream)

# The people and folders below are invented. Written in parts, so that a scan of
# this repository for real home folders finds none.
HOME = '/' + 'home'


class VerifyStoreBuildTest(unittest.TestCase):
    def refused(self, message, call, *arguments):
        with self.assertRaisesRegex(ValueError, message):
            call(*arguments)

    def test_reads_the_version(self):
        self.assertEqual(store.app_version('name: a\nversion: 1.2.3+45\n'), VERSION)
        self.refused('no version', store.app_version, 'version: 1.2.3\n')

    def test_accepts_the_store_manifest(self):
        store.check_manifest(BADGING, TREE, VERSION)

    def test_rejects_another_identity(self):
        for badging, tree, message in (
                (BADGING.replace(store.ID, f'{store.ID}.dev'), TREE, 'application ID'),
                (BADGING.replace("'45'", "'44'"), TREE, 'not the pubspec version'),
                (BADGING.replace("'Alkion'", "'Alkion Dev'"), TREE, 'not called Alkion'),
                (BADGING + 'application-debuggable\n', TREE, 'debuggable'),
                (BADGING + "testOnly='-1'\n", TREE, 'test-only'),
                (BADGING, TREE.replace(f'"{store.ID}"', '"other.app"'), 'sign-in returns to'),
                (BADGING, TREE.replace(f'"{store.ID}.files"', '"other.app.files"'),
                 'content provider is named other.app.files')):
            with self.subTest(message=message):
                self.refused(message, store.check_manifest, badging, tree, VERSION)

    def test_rejects_a_new_or_missing_permission(self):
        self.refused("new \\['android.permission.CAMERA'\\]", store.check_manifest,
                     BADGING + "uses-permission-sdk-23: name='android.permission.CAMERA'\n",
                     TREE, VERSION)
        self.refused("gone \\['android.permission.VIBRATE'\\]", store.check_manifest,
                     BADGING.replace("uses-permission: name='android.permission.VIBRATE'\n", ''),
                     TREE, VERSION)

    def test_checks_every_library(self):
        good = {'lib/arm64-v8a/a.so': library(1 << 14), 'lib/arm64-v8a/b.so': library(1 << 16)}
        store.check_libraries(archive(**good), '', {'arm64-v8a'})
        for name, data, message in (
                ('lib/arm64-v8a/c.so', library(1 << 12), 'c.so: not aligned to 16 KB'),
                ('lib/arm64-v8a/c.so', library(1 << 14, bits=1), 'c.so: not a 64-bit library'),
                ('lib/arm64-v8a/c.so', library(1 << 14, kind=2), 'c.so: a library without'),
                ('lib/x86/c.so', library(1 << 14), "libraries for \\['arm64-v8a', 'x86'\\]")):
            with self.subTest(message=message):
                self.refused(message, store.check_libraries,
                             archive(**good, **{name: data}), '', {'arm64-v8a'})
        self.refused('libraries for', store.check_libraries, archive(**good), 'base/',
                     {'arm64-v8a'})

    def test_a_bundle_must_ask_for_16_kb(self):
        # bundletool {version: "1"}, optimizations {uncompress_native_libraries}.
        head = b'\x0a\x03\x12\x01\x31'
        store.check_bundle_config(head + b'\x12\x06\x12\x04\x08\x01\x10\x02')
        for config in (b'', head, head + b'\x12\x04\x12\x02\x08\x01',
                       head + b'\x12\x06\x12\x04\x08\x01\x10\x01'):
            with self.subTest(config=config):
                self.refused('16 KB', store.check_bundle_config, config)

    def test_the_notices_are_the_reviewed_files(self):
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder)
            source.joinpath('NOTICE.md').write_text('notice')
            root = 'base/' + store.NOTICES
            store.check_notices(archive(**{root + 'NOTICE.md': 'notice'}), 'base/', source)
            for members in ({}, {root + 'NOTICE.md': 'other'},
                            {root + 'NOTICE.md': 'notice', root + 'new.txt': ''}):
                with self.subTest(members=members):
                    self.refused('license notices', store.check_notices,
                                 archive(**members), 'base/', source)

    def test_no_file_names_a_personal_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, 'app.apk')

            def check(members):
                with ZipFile(path, 'w', ZIP_DEFLATED) as file:
                    for name, data in members.items():
                        file.writestr(name, data)
                with ZipFile(path) as file:
                    store.check_folders(path, file, {b'/srv/ann/'})

            code = library(1 << 14) + b'\0' * 9
            check({'lib/arm64-v8a/libapp.so': code + b'file:///tmp/alkion/app/a.dart\0',
                   'assets/a.txt': f'/home/ and /Users/ alone, /srv/anna/b, https://a.org{HOME}/b',
                   'classes.dex': 'Landroid/media/session/A; content://media/external/file/1 '
                                  'https://a.org/modules/media/ann/',
                   'assets/NOTICES.Z': gzip.compress(b'a license')})
            for name, data in (
                    ('lib/arm64-v8a/libapp.so', code + f'file://{HOME}/ann/alkion/a.dart\0'.encode()),
                    ('lib/arm64-v8a/libsqlite3.so', code + b'/Users/ann/.pub-cache/a.c\0'),
                    ('assets/a.json', rb'"C:\\Users\\ann\\alkion\\a.dart"'),
                    ('assets/b.json', rb'C:\Users\ann\a.dart'),
                    ('assets/c.txt', b'/srv/ann/alkion/app'),
                    ('assets/d.txt', b'\0/media/ann/disk/a.dart'),
                    ('assets/e.txt', b'file:///media/ann/disk/a.dart'),
                    ('assets/f.txt', b'/run/media/ann/disk/a.dart'),
                    ('resources.arsc', f'{HOME}/ann/a.png'.encode('utf-16-le')),
                    ('assets/NOTICES.Z', gzip.compress(f'see {HOME}/ann/LICENSE'.encode()))):
                with self.subTest(name=name):
                    self.refused(f'^{name} names a personal folder: .*ann[^$]*neutral folder',
                                 check, {'assets/a.txt': 'a', name: data})
            # Also what is no entry's content, such as an entry's name.
            self.refused('^app.apk names', check, {f'{HOME}/ann/a.txt': ''})

    def test_judges_the_checkout_by_home_and_login_name(self):
        homes, names = {'/srv/homes/ann'}, {'ann'}
        for folder in (f'{HOME}/bob/alkion', '/srv/homes/ann/alkion', '/media/bob/disk/alkion',
                       '/run/media/bob/disk/alkion', '/mnt/data/ann/alkion', '/mnt/Ann/alkion',
                       '/tmp/x-home-ann-y/alkion'):
            with self.subTest(folder=folder):
                self.refused(f'personal folder.*{folder}/\n.*neutral folder',
                             store.check_checkout, Path(folder), homes, names)
        for folder in ('/tmp/alkion', '/srv/homes/bob/alkion', '/mnt/media/alkion'):
            store.check_checkout(Path(folder), homes, names)

    def test_looks_for_the_checkout_but_never_for_the_login_name(self):
        code = b'built by ann, root, runner\0file:///mnt/ann%20b/alkion/app/a.dart\0'
        named = store.own_folders(Path('/mnt/ann b/alkion'), {'/root'}, {'ann'})
        self.assertEqual(store.personal_folder(code, named), '/mnt/ann%20b/alkion/app/a.dart')
        # Another person's checkout there says nothing about who builds here.
        other = store.own_folders(Path('/mnt/ann b/alkion'), {'/root'}, {'runner'})
        self.assertIsNone(store.personal_folder(code, other))

    def test_knows_who_builds(self):
        homes, names = store.builder()
        self.assertIn(str(Path.home()), homes)
        self.assertFalse({None, ''} & names)

    def test_reads_values_as_written(self):
        self.assertEqual(
            store.signing_entries('# app\n\napp.storePassword = a\\b=c #d \nupload.keyAlias=x\n'),
            {'app.storePassword': 'a\\b=c #d', 'upload.keyAlias': 'x'})

    def test_names_a_missing_entry_but_no_value(self):
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder, 'signing.properties')
            file.write_text('app.storeFile=/none\napp.storePassword=secret\n')
            self.refused('^the signing file has no app.keyAlias$',
                         store.expected_certificate, file, 'app')

    def test_reads_the_certificate_of_a_bundle(self):
        certificates = ('Signer\n-----BEGIN CERTIFICATE-----\n' + base64.b64encode(b'first').decode()
                        + '\n-----END CERTIFICATE-----\n')
        names = ['META-INF/UPLOAD.SF', 'META-INF/UPLOAD.RSA', 'base/root/META-INF/a.RSA']
        self.assertEqual(store.bundle_certificate('\njar verified.\n', certificates, names),
                         hashlib.sha256(b'first').hexdigest())
        for verification, members, message in (
                ('jar is unsigned.', names, 'not completely signed'),
                ('jar verified.\nThis jar contains unsigned entries', names, 'not completely'),
                ('jar verified.', [*names, 'META-INF/OTHER.EC'], 'exactly one')):
            with self.subTest(message=message):
                self.refused(message, store.bundle_certificate, verification, certificates, members)

    def test_reads_the_certificate_of_an_apk(self):
        text = f'Verifies\nNumber of signers: 1\nSigner #1 certificate SHA-256 digest: {"ab" * 32}\n'
        self.assertEqual(store.apk_certificate(text), 'ab' * 32)
        for changed in (text.replace('signers: 1', 'signers: 2'), 'Number of signers: 1\n'):
            with self.subTest(text=changed):
                self.refused('exactly one', store.apk_certificate, changed)


class StoreTargetsTest(unittest.TestCase):
    """The Make targets with stand-ins for Flutter, Gradle and every check."""

    def make(self, target, fail=''):
        return subprocess.run(
            ['make', '-s', target, f'FLUTTER={self.app / "stand-in"} flutter'], cwd=self.app,
            capture_output=True, text=True,
            env={'PATH': os.environ['PATH'], 'HOME': os.environ.get('HOME', '/'), 'FAIL': fail,
                 'ALKION_SIGNING_PROPERTIES': str(self.app / 'pubspec.yaml'),
                 'ANDROID_HOME': str(self.app)})

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.app = Path(folder.name)
        for name in ('tool', 'android', 'build-tools'):
            self.app.joinpath(name).mkdir()
        shutil.copy(store.APP / 'Makefile', self.app)
        self.app.joinpath('pubspec.yaml').write_text('version: 1.2.3+45\n')
        # Writes what Flutter and Gradle write; fails as the step $FAIL.
        stand_in = self.app / 'stand-in'
        stand_in.write_text(f'''#!/bin/sh
cd "{self.app}/build/app/outputs" 2>/dev/null || mkdir -p "{self.app}/build/app/outputs"
cd "{self.app}/build/app/outputs"
case "$1 $3" in
  "flutter appbundle") mkdir -p bundle/supportedRelease
    echo new > bundle/supportedRelease/app-supported-release.aab;;
  "flutter apk") mkdir -p flutter-apk apk/supported/release
    for file in flutter-apk/app-supported-release.apk flutter-apk/app-supported-release.apk.sha1 \\
      apk/supported/release/app-supported-release.apk; do echo new > "$file"; done;;
esac
test "$1" != "$FAIL"
''')
        stand_in.chmod(0o755)
        shutil.copy(stand_in, self.app / 'android/gradlew')
        for name in ('import_public_catalog', 'verify_body_models', 'exercise_media', 'verify_catalog_apk',
                     'verify_android_libraries', 'verify_store_build'):
            self.app.joinpath(f'tool/{name}.py').write_text(
                'import os, sys\n'
                "of_a_file = {'--apk', '--bundle'} & set(sys.argv)\n"
                f"sys.exit(bool(of_a_file) and os.environ['FAIL'] == '{name}')\n")

    def files(self):
        return {str(path.relative_to(self.app / 'build')): path.read_text().strip()
                for path in self.app.glob('build/**/*') if path.is_file()}

    def test_only_a_checked_file_stays(self):
        for target, name in (('build-store-bundle', 'store/alkion-1.2.3-45.aab'),
                             ('build-store-apk', 'store/alkion-1.2.3-45.apk')):
            with self.subTest(target=target):
                shutil.rmtree(self.app / 'build', ignore_errors=True)
                result = self.make(target)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.files(), {name: 'new'})
                self.assertIn(f'For publishing: {self.app}/build/{name}', result.stdout)

    def test_nothing_stays_after_a_failure(self):
        for target, name in (('build-store-bundle', 'store/alkion-1.2.3-45.aab'),
                             ('build-store-apk', 'store/alkion-1.2.3-45.apk')):
            for step in ('flutter', 'verify_body_models', 'exercise_media', 'verify_catalog_apk',
                         'verify_store_build'):
                with self.subTest(target=target, step=step):
                    # An older file of this version goes too, another version stays.
                    self.app.joinpath('build/store').mkdir(parents=True, exist_ok=True)
                    self.app.joinpath('build', name).write_text('old')
                    self.app.joinpath('build/store/alkion-1.2.2-44.apk').write_text('old')
                    result = self.make(target, fail=step)
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertEqual(self.files(), {'store/alkion-1.2.2-44.apk': 'old'})
                    self.assertNotIn('For publishing', result.stdout)


if __name__ == '__main__':
    unittest.main()
