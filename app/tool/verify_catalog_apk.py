#!/usr/bin/env python3
"""Verify the bundled public catalog and the native payloads of an Alkion APK.

Every APK must carry the approved public catalog byte-identical to
app/assets/catalog/ (checked first with the importer and the approval pair)
and no other catalog data: no other catalog folder or file and no *.dev.json
anywhere. --catalog-only stops there; otherwise the selected native ABI and
fresh SQLite (and, in release mode, AOT) payloads are verified too.

This reads explicitly supplied build artifacts only, without extracting the APK
or invoking Android tools other than the pinned NDK llvm-strip in release mode.
Other ABI plugin libraries may legitimately coexist.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from zipfile import BadZipFile, ZipFile

TARGETS = {
    'android-arm64': ('android_arm64', 'arm64-v8a', 183),
    'android-x64': ('android_x64', 'x86_64', 62),
}
MANIFEST = 'assets/flutter_assets/NativeAssetsManifest.json'
MAX_MANIFEST_BYTES = 64 * 1024
SQLITE_LOADERS = {
    'package:sqlite3/src/ffi/libsqlite3.g.dart': 'libsqlite3.so',
    'package:sqlite3_connection_pool/sqlite3_connection_pool.dart':
        'libsqlite3_connection_pool.so',
}
REQUIRED_LIBRARIES = ('libflutter.so', *SQLITE_LOADERS.values())
PINNED_NDK = '28.2.13676358'  # Flutter 3.44.0's pinned default.
DEBUG_CODE = ('kernel_blob.bin', 'isolate_snapshot_data', 'vm_snapshot_data')
CATALOG_DIR = Path(__file__).resolve().parents[1] / 'assets' / 'catalog'
CATALOG_PREFIX = 'assets/flutter_assets/assets/catalog/'
SHA256 = re.compile(r'[0-9a-f]{64}')


def _object_pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('Duplicate native manifest JSON key')
        result[key] = value
    return result


def _invalid_constant(_):
    raise ValueError('Non-JSON numeric constant in native manifest')


def _verify_manifest(archive, entry, target):
    if entry.file_size > MAX_MANIFEST_BYTES:
        raise ValueError('Native manifest exceeds size limit')
    with archive.open(entry) as stream:
        data = stream.read(MAX_MANIFEST_BYTES + 1)
    if len(data) > MAX_MANIFEST_BYTES:
        raise ValueError('Native manifest exceeds size limit')
    manifest = json.loads(data.decode('utf-8'),
                          object_pairs_hook=_object_pairs,
                          parse_constant=_invalid_constant)
    if not isinstance(manifest, dict) or manifest.get('format-version') != [1, 0, 0]:
        raise ValueError('Unsupported native manifest format')
    platforms = manifest.get('native-assets')
    if not isinstance(platforms, dict) or not isinstance(platforms.get(target), dict):
        raise ValueError('Missing selected native manifest target')
    loaders = platforms[target]
    for loader, library in SQLITE_LOADERS.items():
        if loaders.get(loader) != ['absolute', library]:
            raise ValueError(f'Incorrect native loader mapping for {library}')


def _elf_hash(stream, machine, label):
    # ELF64's fixed header is 64 bytes. e_machine is the uint16 at offset 18;
    # byte order must be established before interpreting that value.
    header = stream.read(64)
    if len(header) != 64:
        raise ValueError(f'Truncated ELF header: {label}')
    if header[:4] != b'\x7fELF' or header[4] != 2 or header[5] != 1 or header[6] != 1:
        raise ValueError(f'Expected ELF64 little-endian version 1: {label}')
    if struct.unpack_from('<H', header, 18)[0] != machine:
        raise ValueError(f'Wrong ELF machine: {label}')
    if struct.unpack_from('<I', header, 20)[0] != 1:
        raise ValueError(f'Unsupported ELF header version: {label}')
    digest = hashlib.sha256(header)
    while chunk := stream.read(1024 * 1024):
        digest.update(chunk)
    return digest.hexdigest()


def _importer():
    spec = importlib.util.spec_from_file_location(
        'public_catalog_importer', Path(__file__).with_name('import_public_catalog.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _apk_entries(archive):
    entries = {}
    for entry in archive.infolist():
        if entry.filename in entries:
            raise ValueError('Duplicate APK ZIP member')
        entries[entry.filename] = entry
    return entries


def _other_catalog_data(name):
    """A member outside the public bundle that looks like catalog data: a
    *.dev.json file, or any file or folder whose name starts with `catalog`
    (such as an older staged catalog folder)."""
    return name.endswith('.dev.json') or any(part.startswith('catalog')
                                             for part in name.split('/'))


def _verify_catalog(archive, entries, catalog_dir, pair):
    """Bind the packaged catalog to the approved bundle in `catalog_dir`."""
    importer = _importer()
    try:
        files = importer.verify(catalog_dir, pair)
    except importer.ImportRefused as error:
        raise ValueError(f'Source catalog bundle refused: {error}') from None
    if set(files) != importer.BUNDLE_FILES:
        raise ValueError('Source catalog bundle is not the export file set')
    members = {name for name in entries if not name.endswith('/')}
    packaged = {name for name in members if name.startswith(CATALOG_PREFIX)}
    expected = {CATALOG_PREFIX + path for path in files}
    if packaged != expected:
        missing = sorted(expected - packaged)
        extra = sorted(packaged - expected)
        raise ValueError(f'Packaged catalog inventory differs: missing {missing}, extra {extra}')
    other = sorted(name for name in members - expected if _other_catalog_data(name))
    if other:
        raise ValueError(f'Other catalog data in the APK: {other}')
    receipt = {}
    for path, data in sorted(files.items()):
        entry = entries[CATALOG_PREFIX + path]
        if entry.file_size != len(data) or archive.read(entry) != data:
            raise ValueError(f'Packaged catalog file differs from the approved bundle: {path}')
        receipt[path] = {'sha256': hashlib.sha256(data).hexdigest(), 'size': len(data),
                         'compressed_size': entry.compress_size}
    return {'export_digest': pair[0], 'manifest_sha256': pair[1], 'files': receipt,
            'size': sum(item['size'] for item in receipt.values()),
            'compressed_size': sum(item['compressed_size'] for item in receipt.values())}


def verify_catalog_only(apk, pair, catalog_dir=CATALOG_DIR):
    """Any APK (debug or release, either flavor): the public catalog alone."""
    with ZipFile(apk) as archive:
        entries = _apk_entries(archive)
        return {'catalog': _verify_catalog(archive, entries, catalog_dir, pair)}


def _regular_file(path):
    path = Path(path)
    if any(item.is_symlink() for item in (path, *path.parents)) or not path.is_file():
        raise ValueError(f'Missing or redirected current build artifact: {path.name}')
    return path


def _file_elf_hash(path, machine):
    with _regular_file(path).open('rb') as stream:
        return _elf_hash(stream, machine, path.name)


def _stripped_hash(source, machine, ndk_dir):
    """Independently reproduce AGP's strip transform with the pinned NDK."""
    if ndk_dir is None:
        raise ValueError('Release verification requires the explicit pinned NDK directory')
    ndk = Path(ndk_dir)
    properties = _regular_file(ndk / 'source.properties').read_text()
    if not any(line.strip() == f'Pkg.Revision = {PINNED_NDK}'
               for line in properties.splitlines()):
        raise ValueError('Release verification requires the pinned Flutter NDK revision')
    bin_dir = ndk / 'toolchains/llvm/prebuilt/linux-x86_64/bin'
    tool = bin_dir / 'llvm-strip'
    # The official NDK llvm-strip is a same-directory llvm-objcopy symlink.
    if not tool.is_file() or tool.resolve().parent != bin_dir.resolve():
        raise ValueError('Missing or redirected pinned NDK llvm-strip')
    with tempfile.TemporaryDirectory(prefix='catalog-apk-strip-') as temp:
        output = Path(temp) / source.name
        subprocess.run([str(tool), '--strip-unneeded', '-o', str(output), str(source)],
                       check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        return _file_elf_hash(output, machine)


def _verify_code_chain(archive, entries, generated_jni, platform, build_mode,
                       intermediates_dir=None, ndk_dir=None):
    if build_mode not in ('debug', 'release'):
        raise ValueError('Unsupported catalog APK build mode')
    _, abi, machine = TARGETS[platform]
    generated_jni = Path(generated_jni)
    variant = 'devDebug' if build_mode == 'debug' else 'devRelease'
    capital = 'DevDebug' if build_mode == 'debug' else 'DevRelease'
    intermediates = (Path(intermediates_dir) if intermediates_dir is not None
                     else generated_jni.parents[2])
    libraries = [*SQLITE_LOADERS.values()]
    if build_mode == 'release':
        libraries.append('libapp.so')
    elif any(name.startswith('lib/') and name.endswith('/libapp.so') for name in entries):
        raise ValueError('Unexpected AOT library in a debug catalog APK')
    receipt = {}
    for library in libraries:
        source = (generated_jni.parent / abi / 'app.so' if library == 'libapp.so'
                  else generated_jni.parent / 'native_assets/jniLibs/lib' / abi / library)
        upstream = _file_elf_hash(source, machine)
        generated = _file_elf_hash(generated_jni / abi / library, machine)
        merged_jni = _file_elf_hash(
            intermediates / 'merged_jni_libs' / variant /
            f'merge{capital}JniLibFolders/out' / abi / library, machine)
        merged_native = _file_elf_hash(
            intermediates / 'merged_native_libs' / variant /
            f'merge{capital}NativeLibs/out/lib' / abi / library, machine)
        if len({upstream, generated, merged_jni, merged_native}) != 1:
            raise ValueError(f'Stale upstream/generated/merged JNI library: {library}')
        transformed = (_stripped_hash(source, machine, ndk_dir)
                       if build_mode == 'release' else generated)
        stripped = _file_elf_hash(
            intermediates / 'stripped_native_libs' / variant /
            f'strip{capital}DebugSymbols/out/lib' / abi / library, machine)
        member = f'lib/{abi}/{library}'
        if member not in entries:
            raise ValueError(f'Missing selected-ABI library: {library}')
        with archive.open(entries[member]) as stream:
            packaged = _elf_hash(stream, machine, f'APK {library}')
        if transformed != stripped or stripped != packaged:
            raise ValueError(f'Stale stripped/packaged library: {library}')
        receipt[library] = {'upstream_sha256': upstream, 'packaged_sha256': packaged}
    code = {}
    if build_mode == 'debug':
        generated_assets = generated_jni.parent / 'flutter_assets'
        merged_assets = intermediates / 'assets' / variant / f'merge{capital}Assets/flutter_assets'
        for name in DEBUG_CODE:
            source = _regular_file(generated_assets / name).read_bytes()
            merged = _regular_file(merged_assets / name).read_bytes()
            member = 'assets/flutter_assets/' + name
            if member not in entries or archive.read(entries[member]) != source or merged != source:
                raise ValueError(f'Stale or missing debug code asset: {name}')
            code[name] = hashlib.sha256(source).hexdigest()
    elif any('assets/flutter_assets/' + name in entries for name in DEBUG_CODE):
        raise ValueError('Unexpected debug code assets in a release catalog APK')
    return {'build_mode': build_mode, 'libraries': receipt, 'debug_code_sha256': code}


def verify(apk, platform, generated_jni_dir, pair, catalog_dir=CATALOG_DIR, *,
           build_mode=None, intermediates_dir=None, ndk_dir=None):
    """Return the verified catalog and selected-ABI library digests, or fail closed."""
    if platform not in TARGETS:
        raise ValueError('Unsupported Android platform')
    target, abi, machine = TARGETS[platform]
    apk = Path(apk)
    generated_jni_dir = Path(generated_jni_dir)
    with ZipFile(apk) as archive:
        entries = _apk_entries(archive)
        if MANIFEST not in entries:
            raise ValueError('Missing NativeAssetsManifest.json')
        _verify_manifest(archive, entries[MANIFEST], target)
        catalog = _verify_catalog(archive, entries, catalog_dir, pair)
        digests = {}
        for library in REQUIRED_LIBRARIES:
            member = f'lib/{abi}/{library}'
            if member not in entries:
                raise ValueError(f'Missing selected-ABI library: {library}')
            with archive.open(entries[member]) as stream:
                digests[library] = _elf_hash(stream, machine, f'APK {library}')
        for library in (() if build_mode == 'release' else SQLITE_LOADERS.values()):
            generated = generated_jni_dir / abi / library
            if not generated.is_file() or generated.is_symlink():
                raise ValueError(f'Missing current generated library: {library}')
            with generated.open('rb') as stream:
                current = _elf_hash(stream, machine, f'generated {library}')
            if current != digests[library]:
                raise ValueError(f'Stale packaged library differs from generated JNI: {library}')
        code_chain = None
        if build_mode is not None:
            code_chain = _verify_code_chain(archive, entries, generated_jni_dir, platform,
                                           build_mode, intermediates_dir, ndk_dir)
    receipt = {'platform': platform, 'abi': abi, 'elf_machine': machine,
               'sha256': digests, 'catalog': catalog}
    if code_chain is not None:
        receipt['code_chain'] = code_chain
    return receipt


def _digest_argument(value):
    if not SHA256.fullmatch(value):
        raise argparse.ArgumentTypeError('expected 64 lowercase hexadecimal characters')
    return value


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--apk', type=Path, required=True)
    parser.add_argument('--expect-export-digest', required=True, type=_digest_argument,
                        help='approved manifest export_digest')
    parser.add_argument('--expect-manifest-sha256', required=True, type=_digest_argument,
                        help='approved SHA-256 of manifest.json')
    parser.add_argument('--catalog-dir', type=Path, default=CATALOG_DIR,
                        help='approved bundle folder (default: app/assets/catalog)')
    parser.add_argument('--catalog-only', action='store_true',
                        help='verify only the packaged catalog (any build mode or flavor)')
    parser.add_argument('--platform', choices=TARGETS)
    parser.add_argument('--generated-jni-dir', type=Path)
    parser.add_argument('--build-mode', choices=('debug', 'release'))
    parser.add_argument('--intermediates-dir', type=Path)
    parser.add_argument('--ndk-dir', type=Path)
    args = parser.parse_args(argv)
    native = (args.platform, args.generated_jni_dir, args.build_mode, args.intermediates_dir,
              args.ndk_dir)
    if args.catalog_only and any(native):
        parser.error('--catalog-only accepts only the APK, the approval pair and the catalog folder')
    if not args.catalog_only and not all((args.platform, args.generated_jni_dir)):
        parser.error('Explicit platform and generated JNI are required (or --catalog-only)')
    pair = (args.expect_export_digest, args.expect_manifest_sha256)
    try:
        receipt = (verify_catalog_only(args.apk, pair, args.catalog_dir) if args.catalog_only else
                   verify(args.apk, args.platform, args.generated_jni_dir, pair, args.catalog_dir,
                          build_mode=args.build_mode, intermediates_dir=args.intermediates_dir,
                          ndk_dir=args.ndk_dir))
    except (OSError, ValueError, BadZipFile, RuntimeError, subprocess.CalledProcessError) as error:
        print(f'Catalog APK verification failed: {error}', file=sys.stderr)
        return 1
    print(json.dumps(receipt, sort_keys=True))
    return 0


if __name__ == '__main__':
    sys.exit(main())
