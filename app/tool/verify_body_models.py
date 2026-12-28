#!/usr/bin/env python3
"""Check the bundled body figure against its approved SHA-256 values.

Every Android build packages app/android/app/src/main/assets/body_models/.
With --apk, the same files inside that APK or app bundle are checked instead.
Xcode copies that folder into the iOS app; --ios-app checks it in a built
Runner.app.
"""
import argparse
import hashlib
import json
from pathlib import Path
import sys
from zipfile import BadZipFile, ZipFile

FILES = {
    'figure/body.mesh.json': '4ec92caef6fb89d71b3025f80f79e0eb6460b039acc398366cf3ee1527e1eeea',
    'figure/body.mesh.bin': '71633dc50607d35912e049de1c4e2c0162242d1f978b5ff88d629caea937eeba',
    'figure/regions.png': '9ab63efe14f16038a171c6138a6eedb55ae96ee4f373bca12bacdc6c0fbe92a8',
}
NOTICE = 'NOTICE.md'
MODELS = Path(__file__).resolve().parents[1] / 'android/app/src/main/assets/body_models'


def verify(read, names, files=FILES):
    """Raise ValueError unless names holds only the approved files and the notice,
    and read(name) returns the approved bytes of each file."""
    names = set(names)
    for name in sorted(names - files.keys() - {NOTICE}):
        raise ValueError(f'{name}: not an approved file')
    if NOTICE not in names:
        raise ValueError(f'{NOTICE}: missing')
    for name, expected in files.items():
        try:
            content = read(name)
        except (OSError, KeyError) as error:
            raise ValueError(f'{name}: missing') from error
        if hashlib.sha256(content).hexdigest() != expected:
            raise ValueError(f'{name}: not the approved bytes')
        if name.endswith('.json'):
            binary = name.replace('body.mesh.json', 'body.mesh.bin')
            if json.loads(content).get('sha256') != files[binary]:
                raise ValueError(f'{name}: does not describe {binary}')


def verify_folder(folder, files=FILES):
    names = [path.relative_to(folder).as_posix() for path in folder.rglob('*')
             if not path.is_dir()]
    verify(lambda name: (folder / name).read_bytes(), names, files)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    built = parser.add_mutually_exclusive_group()
    built.add_argument('--apk', type=Path)
    built.add_argument('--ios-app', type=Path, metavar='RUNNER_APP')
    args = parser.parse_args()
    try:
        if args.apk:
            with ZipFile(args.apk) as apk:
                members = apk.namelist()
                bundle = 'BundleConfig.pb' in members
                root = 'base/assets/body_models/' if bundle else 'assets/body_models/'
                names = [name[len(root):] for name in members if name.startswith(root)]
                verify(lambda name: apk.read(root + name), names)
        else:
            verify_folder(args.ios_app / 'body_models' if args.ios_app else MODELS)
    except (ValueError, OSError, BadZipFile) as error:
        sys.exit(f'Body figure: {error}')
    print(f'Body figure: {len(FILES)} approved files verified')


if __name__ == '__main__':
    main()
