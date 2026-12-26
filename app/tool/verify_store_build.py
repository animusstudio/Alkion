#!/usr/bin/env python3
"""Check a built store bundle or store APK before it goes anywhere.

Checks the application ID and version, that nothing in the manifest carries
another app's name, the permissions, the ABIs, the 16 KB page alignment, the
bundled license notices, that nothing names a personal folder of the computer
that built it, and that the file is signed with the key the signing file names
(README, "Store build"). Only reads; no password is printed or put into the
arguments of a process.
"""
import argparse
import base64
import gzip
import hashlib
import os
from pathlib import Path
import pwd
import re
import struct
import subprocess
import sys
import tempfile
from urllib.parse import quote
from zipfile import BadZipFile, ZipFile

APP = Path(__file__).resolve().parents[1]
ID = 'com.animusbase.alkion'
LABEL = 'Alkion'
PERMISSIONS = {
    'android.permission.INTERNET',
    'android.permission.POST_NOTIFICATIONS',
    'android.permission.SCHEDULE_EXACT_ALARM',
    'android.permission.VIBRATE',
    f'{ID}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION',
}
ABIS = {'apk': {'arm64-v8a'}, 'bundle': {'arm64-v8a', 'x86_64'}}
PAGE = 16 * 1024
NOTICES = 'assets/flutter_assets/assets/licenses/'
SIGNATURE = re.compile(r'META-INF/[^/]+\.(RSA|DSA|EC)$', re.IGNORECASE)
# A folder below somebody's home or on somebody's mounted disk, on any computer.
# The libraries of a store build name none (Flutter's debug library has examples
# in comments); one that turns up and is harmless would be listed here on purpose.
# Android's Landroid/media/Image; and content://media/external/ are no folders.
PERSONAL_ROOTS = (b'/home/', b'/Users/', b'\\Users\\', b'/media/')
PERSONAL = re.compile(
    rb'(?:/home/|/Users/|\\Users\\+|/run/media/|(?:(?<=file://)|(?<![\w./-]))/media/)'
    rb'[^/\\\s\x00-\x1f"\'<>|:*?]+[/\\]')
NEUTRAL = ('a clone in a neutral folder, such as /tmp/alkion, whose path holds no login name '
           '(README, "Store build")')
DIGEST = re.compile(r'^Signer #1 certificate SHA-256 digest: ([0-9a-f]{64})$', re.MULTILINE)


def app_version(pubspec):
    """(versionName, versionCode) of the `version:` line."""
    found = re.search(r'^version: (\S+)\+(\d+)$', pubspec, re.MULTILINE)
    if not found:
        raise ValueError('pubspec.yaml has no version like 1.2.3+4')
    return found.groups()


def check_manifest(badging, tree, version):
    """`badging` and `tree` are aapt2's texts of the packaged manifest."""
    package = re.search(r"^package: name='([^']*)' versionCode='([^']*)' versionName='([^']*)'",
                        badging, re.MULTILINE)
    if not package or package[1] != ID:
        raise ValueError(f'the application ID is not {ID}')
    if (package[3], package[2]) != version:
        raise ValueError(f'version {package[3]}+{package[2]} is not the pubspec version '
                         f'{"+".join(version)}')
    if f"application-label:'{LABEL}'" not in badging.splitlines():
        raise ValueError(f'the app is not called {LABEL}')
    if re.search(r'^(application-debuggable|testOnly)', badging, re.MULTILINE):
        raise ValueError('a debuggable or test-only build')
    asked = set(re.findall(r"^uses-permission[\w-]*: name='([^']+)'", badging, re.MULTILINE))
    if asked != PERMISSIONS:
        raise ValueError(f'permissions differ: new {sorted(asked - PERMISSIONS)}, '
                         f'gone {sorted(PERMISSIONS - asked)}')
    # Names that two installed apps cannot share: the sign-in's return address
    # and the content providers.
    schemes = set(re.findall(r':scheme\(0x\w+\)="([^"]*)"', tree)) - {'https'}
    if schemes != {ID}:
        raise ValueError(f'the sign-in returns to {sorted(schemes)}, not to {ID}')
    for names in re.findall(r':authorities\(0x\w+\)="([^"]*)"', tree):
        for name in names.split(';'):
            if not name.startswith(f'{ID}.'):
                raise ValueError(f'a content provider is named {name}')


def load_alignment(library):
    """The smallest alignment of a 64-bit ELF file's loaded segments."""
    if library[:6] != b'\x7fELF\x02\x01':
        raise ValueError('not a 64-bit library')
    table, = struct.unpack_from('<Q', library, 32)
    size, count = struct.unpack_from('<HH', library, 54)
    loaded = [struct.unpack_from('<Q', library, table + index * size + 48)[0]
              for index in range(count)
              if struct.unpack_from('<I', library, table + index * size)[0] == 1]
    if not loaded:
        raise ValueError('a library without loaded segments')
    return min(loaded)


def check_libraries(archive, root, abis):
    names = [name for name in archive.namelist()
             if name.startswith(f'{root}lib/') and not name.endswith('/')]
    found = {name.removeprefix(f'{root}lib/').split('/')[0] for name in names}
    if found != abis:
        raise ValueError(f'libraries for {sorted(found)}, not for {sorted(abis)}')
    for name in names:
        try:
            alignment = load_alignment(archive.read(name))
        except (ValueError, struct.error) as error:
            raise ValueError(f'{name}: {error}') from None
        if alignment % PAGE:
            raise ValueError(f'{name}: not aligned to 16 KB pages')


def _varint(data, at):
    value = shift = 0
    while True:
        value |= (data[at] & 127) << shift
        shift += 7
        at += 1
        if data[at - 1] < 128:
            return value, at


def message_fields(data):
    """The fields of a protobuf message that are numbers, texts or messages."""
    fields, at = {}, 0
    while at < len(data):
        key, at = _varint(data, at)
        value, at = _varint(data, at)
        if key & 7 == 2:
            value, at = data[at:at + value], at + value
        elif key & 7:
            raise ValueError('unknown field in BundleConfig.pb')
        fields[key >> 3] = value
    return fields


def check_bundle_config(data):
    """The store must align the uncompressed libraries of its APKs to 16 KB:
    BundleConfig.optimizations.uncompress_native_libraries.alignment is
    PAGE_ALIGNMENT_16K (2) in bundletool's config.proto."""
    optimizations = message_fields(message_fields(data).get(2, b''))
    if message_fields(optimizations.get(2, b'')).get(2) != 2:
        raise ValueError('the bundle does not ask for 16 KB aligned libraries')


def check_notices(archive, root, source=APP / 'assets/licenses'):
    """The notices the licenses page shows are the reviewed files."""
    expected = {path.name: path.read_bytes() for path in source.iterdir()}
    packaged = {name.removeprefix(root + NOTICES): archive.read(name)
                for name in archive.namelist() if name.startswith(root + NOTICES)}
    if packaged != expected:
        raise ValueError('the license notices differ from assets/licenses')


def builder():
    """The home folders and the login names of who runs this."""
    homes = {os.path.expanduser('~')}
    names = {os.environ.get('USER'), os.environ.get('LOGNAME')}
    try:
        user = pwd.getpwuid(os.getuid())
        homes.add(user.pw_dir)
        names.add(user.pw_name)
    except KeyError:
        pass  # A container may run under a number that has no name.
    homes |= {os.path.realpath(home) for home in homes}
    return {home for home in homes if len(home) > 1}, names - {None, ''}


def own_folders(checkout, homes, names):
    """What no file may name, as bytes: the home folders, and the checkout if a
    login name stands anywhere in its path. Only that path is judged by the login
    name: root, runner or build are ordinary words in the files."""
    folders = set(homes)
    if any(name.lower() in str(checkout).lower() for name in names):
        folders.add(str(checkout))
    return {os.fsencode(f'{path}/') for folder in folders for path in (folder, quote(folder))}


def personal_folder(data, own):
    """The first path in `data` that lies in one of the `own` folders, in any
    /home/<name>/, /Users/<name>/ or C:\\Users\\<name>\\, or on a disk mounted at
    /media/<name>/ or /run/media/<name>/, else None. Without its zero bytes, a
    text of two-byte characters reads like any other."""
    for text in (data, data.replace(b'\0', b'')) if b'\0' in data else (data,):
        found = [text.find(folder) for folder in own if folder in text]
        if any(root in text for root in PERSONAL_ROOTS):
            found += [match.start() for match in [PERSONAL.search(text)] if match]
        if found:
            path = re.match(rb'[^\x00-\x1f"\'<>]*', text[min(found):min(found) + 120])
            return path[0].decode(errors='replace')
    return None


def check_checkout(checkout, homes, names):
    """Refuses a checkout that a file built in it would give a person away by."""
    folder = f'{checkout}/'
    if personal_folder(os.fsencode(folder), own_folders(checkout, homes, names)):
        raise ValueError(f'this checkout lies in a personal folder, and the made file would '
                         f'name it: {folder}\nBuild from {NEUTRAL}.')


def check_folders(path, archive, own):
    """Whoever gets the file must not learn who built it and where: the
    compiled code names the folder of the checkout. Reads every entry unpacked,
    then the file as it is."""
    def contents():
        for name in archive.namelist():
            data = archive.read(name)
            yield name, data
            if data.startswith(b'\x1f\x8b'):
                yield name, gzip.decompress(data)
        yield path.name, path.read_bytes()
    for name, data in contents():
        folder = personal_folder(data, own)
        if folder:
            raise ValueError(
                f'{name} names a personal folder: {folder}\n'
                f'Do not publish this file. Build it again from {NEUTRAL}.')


def signing_entries(text):
    """name=value lines, the value as written; android/app/build.gradle.kts
    reads the same format and checks it before the build."""
    lines = [line for line in text.splitlines() if line.strip() and not line.startswith('#')]
    return {name.strip(): value.strip() for name, _, value in
            (line.partition('=') for line in lines)}


def expected_certificate(signing_file, group):
    entries = signing_entries(signing_file.read_text())
    try:
        store, password, alias = (entries[f'{group}.{name}']
                                  for name in ('storeFile', 'storePassword', 'keyAlias'))
    except KeyError as error:
        raise ValueError(f'the signing file has no {error.args[0]}') from None
    result = subprocess.run(
        [java_tool('keytool'), '-exportcert', '-keystore', store, '-alias', alias,
         '-storepass:env', 'ALKION_STORE_PASSWORD'],
        capture_output=True, env={**os.environ, 'ALKION_STORE_PASSWORD': password})
    if result.returncode:
        raise ValueError(f'keytool cannot read the certificate of {group}.storeFile')
    return hashlib.sha256(result.stdout).hexdigest()


def java_tool(name):
    home = os.environ.get('JAVA_HOME')
    return str(Path(home, 'bin', name)) if home else name


def run(*command):
    result = subprocess.run([str(part) for part in command], text=True, capture_output=True)
    if result.returncode:
        raise ValueError(f'{Path(command[0]).name} failed: '
                         f'{(result.stderr or result.stdout).strip()[-500:]}')
    return result.stdout


def bundle_certificate(verification, certificates, names):
    """SHA-256 of the certificate that signed every entry of a bundle, from the
    texts of `jarsigner -verify` and `keytool -printcert -rfc`."""
    if 'jar verified.' not in verification or 'unsigned entries' in verification:
        raise ValueError('the bundle is not completely signed')
    if len([name for name in names if SIGNATURE.match(name)]) != 1:
        raise ValueError('the bundle does not have exactly one signature')
    found = re.search(r'-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----',
                      certificates, re.DOTALL)
    return hashlib.sha256(base64.b64decode(found[1])).hexdigest()


def apk_certificate(verification):
    """SHA-256 of the only certificate, from `apksigner verify`."""
    found = DIGEST.search(verification)
    if not found or 'Number of signers: 1' not in verification.splitlines():
        raise ValueError('the APK does not have exactly one signature')
    return found[1]


def verify(path, kind, signing_file, sdk):
    tools = max((sdk / 'build-tools').iterdir(),
                key=lambda folder: [int(part) for part in re.findall(r'\d+', folder.name)])
    root = 'base/' if kind == 'bundle' else ''
    with ZipFile(path) as archive, tempfile.TemporaryDirectory() as temporary:
        manifest = path
        if kind == 'bundle':
            # aapt2 reads a bundle's manifest once it lies where an APK has it.
            manifest = Path(temporary, 'manifest.apk')
            with ZipFile(manifest, 'w') as copy:
                copy.writestr('AndroidManifest.xml',
                              archive.read('base/manifest/AndroidManifest.xml'))
                copy.writestr('resources.pb', archive.read('base/resources.pb'))
        check_manifest(
            run(tools / 'aapt2', 'dump', 'badging', manifest),
            run(tools / 'aapt2', 'dump', 'xmltree', '--file', 'AndroidManifest.xml', manifest),
            app_version((APP / 'pubspec.yaml').read_text()))
        check_libraries(archive, root, ABIS[kind])
        check_notices(archive, root)
        check_folders(path, archive, own_folders(APP.parent, *builder()))
        if kind == 'bundle':
            check_bundle_config(archive.read('BundleConfig.pb'))
            english = '-J-Duser.language=en'
            signer = bundle_certificate(
                run(java_tool('jarsigner'), english, '-verify', path),
                run(java_tool('keytool'), english, '-printcert', '-rfc', '-jarfile', path),
                archive.namelist())
        else:
            run(tools / 'zipalign', '-c', '-P', '16', '4', path)
            signer = apk_certificate(run(tools / 'apksigner', 'verify', '-v', '--print-certs', path))
    group = 'upload' if kind == 'bundle' else 'app'
    if signer != expected_certificate(signing_file, group):
        raise ValueError(f'signed with another key than {group}.keyAlias')
    return signer


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    built = parser.add_mutually_exclusive_group(required=True)
    built.add_argument('--bundle', type=Path)
    built.add_argument('--apk', type=Path)
    built.add_argument('--checkout', action='store_true',
                       help='only check, before a build, where this checkout lies')
    parser.add_argument('--signing-file', type=Path)
    parser.add_argument('--sdk-dir', type=Path)
    args = parser.parse_args()
    if not args.checkout and not (args.signing_file and args.sdk_dir):
        parser.error('--signing-file and --sdk-dir are needed')
    path, kind = (args.bundle, 'bundle') if args.bundle else (args.apk, 'apk')
    try:
        if args.checkout:
            check_checkout(APP.parent, *builder())
            return
        signer = verify(path, kind, args.signing_file, args.sdk_dir)
        with path.open('rb') as stream:
            digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    except (ValueError, KeyError, OSError, BadZipFile) as error:
        sys.exit(f'Store build: {error}')
    print(f'Store build: {kind} {"+".join(app_version((APP / "pubspec.yaml").read_text()))} '
          f'of {ID} verified\n  file    {path.resolve()}\n  size    {path.stat().st_size} bytes\n'
          f'  SHA-256 {digest}\n  signer  {signer}')


if __name__ == '__main__':
    main()
