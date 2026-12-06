"""Independently authored ELF-header/ZIP fixtures, never real binary assets."""
import copy
import hashlib
from contextlib import redirect_stderr, redirect_stdout
import io
import importlib.util
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest import mock
import warnings
from zipfile import ZipFile

spec = importlib.util.spec_from_file_location(
    'catalog_apk_verifier', Path(__file__).with_name('verify_catalog_apk.py'))
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)
# Synthetic public bundles come from the importer tests, never from the export.
spec = importlib.util.spec_from_file_location(
    'public_catalog_importer_test', Path(__file__).with_name('test_import_public_catalog.py'))
bundles = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bundles)


def synthetic_elf(machine, suffix=b'synthetic-current-library'):
    header = bytearray(64)
    header[:7] = b'\x7fELF\x02\x01\x01'
    struct.pack_into('<H', header, 16, 3)  # Shared object; not a usable binary.
    struct.pack_into('<H', header, 18, machine)
    struct.pack_into('<I', header, 20, 1)
    struct.pack_into('<H', header, 52, 64)
    return bytes(header) + suffix


def synthetic_manifest(target):
    return {'format-version': [1, 0, 0], 'native-assets': {
        target: {key: ['absolute', library]
                 for key, library in verifier.SQLITE_LOADERS.items()}}}


class CatalogApkTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='catalog-apk-synthetic-')
        self.root = Path(self.temp.name)
        self.apk = self.root / 'synthetic.apk'
        self.generated = self.root / 'generated-jni'
        self.bundle = bundles.synthetic_bundle()
        self.pair = bundles.pair(self.bundle)
        self.catalog = bundles.write(self.bundle, self.root / 'catalog')

    def tearDown(self):
        self.temp.cleanup()

    def catalog_entries(self):
        return {verifier.CATALOG_PREFIX + path: data for path, data in self.bundle.items()}

    def fixture(self, platform='android-arm64'):
        target, abi, machine = verifier.TARGETS[platform]
        entries = {verifier.MANIFEST: json.dumps(synthetic_manifest(target)).encode(),
                   **self.catalog_entries()}
        for library in verifier.REQUIRED_LIBRARIES:
            data = synthetic_elf(machine, f'synthetic-current-{library}'.encode())
            entries[f'lib/{abi}/{library}'] = data
            if library in verifier.SQLITE_LOADERS.values():
                output = self.generated / abi / library
                output.parent.mkdir(parents=True, exist_ok=True)
                output.write_bytes(data)
        return entries

    def write(self, entries):
        with ZipFile(self.apk, 'w') as archive:
            for name, data in entries.items():
                archive.writestr(name, data)

    def verify(self, platform='android-arm64'):
        return verifier.verify(self.apk, platform, self.generated, self.pair, self.catalog)

    def test_accepts_both_selected_abis_and_unrelated_foreign_abi_plugins(self):
        for platform, (_, abi, machine) in verifier.TARGETS.items():
            with self.subTest(platform=platform):
                entries = self.fixture(platform)
                # Debug APKs legitimately retain other-ABI plugin outputs.
                entries['lib/armeabi-v7a/libsynthetic_plugin.so'] = b'synthetic-plugin'
                self.write(entries)
                receipt = self.verify(platform)
                self.assertEqual(receipt['abi'], abi)
                self.assertEqual(receipt['elf_machine'], machine)
                self.assertEqual(set(receipt['sha256']), set(verifier.REQUIRED_LIBRARIES))

    def test_rejects_observed_arm_manifest_with_only_x64_sqlite_payloads(self):
        entries = self.fixture()
        for library in verifier.SQLITE_LOADERS.values():
            del entries[f'lib/arm64-v8a/{library}']
            entries[f'lib/x86_64/{library}'] = synthetic_elf(62)
        self.write(entries)
        with self.assertRaisesRegex(ValueError, 'Missing selected-ABI'):
            self.verify()

    def test_rejects_stale_same_abi_bytes_for_either_sqlite_library(self):
        for library in verifier.SQLITE_LOADERS.values():
            with self.subTest(library=library):
                entries = self.fixture()
                entries[f'lib/arm64-v8a/{library}'] = synthetic_elf(183, b'synthetic-old-library')
                self.write(entries)
                with self.assertRaisesRegex(ValueError, 'Stale packaged library'):
                    self.verify()

    def test_rejects_wrong_machine_in_any_selected_library(self):
        for library in verifier.REQUIRED_LIBRARIES:
            with self.subTest(library=library):
                entries = self.fixture()
                entries[f'lib/arm64-v8a/{library}'] = synthetic_elf(62)
                self.write(entries)
                with self.assertRaisesRegex(ValueError, 'Wrong ELF machine'):
                    self.verify()

    def test_rejects_missing_required_member_including_manifest(self):
        for member in [verifier.MANIFEST, *(f'lib/arm64-v8a/{name}'
                                           for name in verifier.REQUIRED_LIBRARIES)]:
            with self.subTest(member=member):
                entries = self.fixture()
                del entries[member]
                self.write(entries)
                with self.assertRaisesRegex(ValueError, 'Missing'):
                    self.verify()

    def test_rejects_missing_or_wrong_loader_mapping_and_wrong_target(self):
        base = synthetic_manifest('android_arm64')
        loader = next(iter(verifier.SQLITE_LOADERS))
        missing = copy.deepcopy(base)
        del missing['native-assets']['android_arm64'][loader]
        wrong = copy.deepcopy(base)
        wrong['native-assets']['android_arm64'][loader] = ['absolute', 'libwrong.so']
        for manifest in [missing, wrong, synthetic_manifest('android_x64')]:
            with self.subTest(manifest=manifest):
                entries = self.fixture()
                entries[verifier.MANIFEST] = json.dumps(manifest).encode()
                self.write(entries)
                with self.assertRaisesRegex(ValueError, 'mapping|target'):
                    self.verify()

    def test_rejects_non_elf_truncated_32bit_big_endian_or_versioned_headers(self):
        valid = synthetic_elf(183)
        cases = [b'not-an-elf' * 8, valid[:24],
                 valid[:4] + b'\x01' + valid[5:],
                 valid[:5] + b'\x02' + valid[6:],
                 valid[:6] + b'\x02' + valid[7:],
                 valid[:20] + b'\x02\x00\x00\x00' + valid[24:]]
        for data in cases:
            with self.subTest(header=data[:24]):
                entries = self.fixture()
                entries['lib/arm64-v8a/libflutter.so'] = data
                self.write(entries)
                with self.assertRaisesRegex(ValueError, 'ELF'):
                    self.verify()

    def test_rejects_duplicate_zip_names_and_duplicate_json_keys(self):
        self.write(self.fixture())
        with warnings.catch_warnings():
            warnings.simplefilter('ignore', UserWarning)
            with ZipFile(self.apk, 'a') as archive:
                archive.writestr(verifier.MANIFEST, b'{}')
        with self.assertRaisesRegex(ValueError, 'Duplicate APK'):
            self.verify()
        entries = self.fixture()
        entries[verifier.MANIFEST] = b'{"format-version": [1,0,0], "format-version": [1,0,0]}'
        self.write(entries)
        with self.assertRaisesRegex(ValueError, 'Duplicate native manifest'):
            self.verify()

    def test_bounds_native_manifest_and_rejects_non_json(self):
        for data in [b' ' * (verifier.MAX_MANIFEST_BYTES + 1), b'{not-json}', b'\xff']:
            with self.subTest(length=len(data)):
                entries = self.fixture()
                entries[verifier.MANIFEST] = data
                self.write(entries)
                with self.assertRaises((ValueError, UnicodeError)):
                    self.verify()

    def cli(self, *arguments):
        stdout, stderr = io.StringIO(), io.StringIO()
        with redirect_stdout(stdout), redirect_stderr(stderr):
            status = verifier.main(['--apk', str(self.apk), '--expect-export-digest', self.pair[0],
                                    '--expect-manifest-sha256', self.pair[1],
                                    '--catalog-dir', str(self.catalog), *arguments])
        return status, stdout.getvalue(), stderr.getvalue()

    def test_cli_returns_failure_before_an_invalid_artifact_can_be_named(self):
        entries = self.fixture()
        entries['lib/arm64-v8a/libsqlite3.so'] = synthetic_elf(183, b'synthetic-old')
        self.write(entries)
        status, stdout, stderr = self.cli('--platform', 'android-arm64',
                                          '--generated-jni-dir', str(self.generated))
        self.assertEqual((status, stdout), (1, ''))
        self.assertIn('Stale packaged library', stderr)

    def test_rejects_missing_or_wrong_machine_current_generated_library(self):
        library = 'libsqlite3.so'
        for data in [None, synthetic_elf(62)]:
            with self.subTest(missing=data is None):
                self.write(self.fixture())
                current = self.generated / 'arm64-v8a' / library
                if data is None:
                    current.unlink()
                else:
                    current.write_bytes(data)
                with self.assertRaisesRegex(ValueError, 'Missing current|Wrong ELF machine'):
                    self.verify()

    def test_cli_requires_the_pair_and_native_inputs_unless_catalog_only(self):
        self.write(self.fixture())
        for arguments in (
                ['--apk', str(self.apk), '--platform', 'android-arm64',
                 '--generated-jni-dir', str(self.generated)],
                ['--apk', str(self.apk), '--expect-export-digest', self.pair[0],
                 '--expect-manifest-sha256', 'A' * 64, '--catalog-only'],
                ['--apk', str(self.apk), '--expect-export-digest', self.pair[0],
                 '--expect-manifest-sha256', self.pair[1], '--platform', 'android-arm64'],
                ['--apk', str(self.apk), '--expect-export-digest', self.pair[0],
                 '--expect-manifest-sha256', self.pair[1], '--catalog-only',
                 '--platform', 'android-arm64']):
            with self.subTest(arguments=arguments), redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as error:
                    verifier.main(arguments)
                self.assertEqual(error.exception.code, 2)

    def test_cli_prints_the_receipt_of_a_verified_apk(self):
        self.write(self.fixture())
        for arguments in (['--catalog-only'], ['--platform', 'android-arm64',
                                               '--generated-jni-dir', str(self.generated)]):
            with self.subTest(arguments=arguments):
                status, stdout, stderr = self.cli(*arguments)
                self.assertEqual((status, stderr), (0, ''))
                receipt = json.loads(stdout)
                self.assertEqual(receipt['catalog']['manifest_sha256'], self.pair[1])
                self.assertEqual(set(receipt['catalog']['files']), set(self.bundle))

    def test_every_apk_carries_the_exact_public_catalog(self):
        self.write(self.fixture())
        receipt = self.verify()['catalog']
        self.assertEqual((receipt['export_digest'], receipt['manifest_sha256']), self.pair)
        self.assertEqual(set(receipt['files']), bundles.importer.BUNDLE_FILES)
        self.assertEqual(receipt['size'], sum(len(data) for data in self.bundle.values()))
        # Any build mode or flavor: the catalog check alone.
        self.write({**self.catalog_entries(), 'assets/flutter_assets/assets/icon/a.png': b'icon'})
        self.assertEqual(verifier.verify_catalog_only(self.apk, self.pair, self.catalog)['catalog'],
                         receipt)

    def test_rejects_missing_changed_or_extra_packaged_catalog_files(self):
        base = self.fixture()
        prefix = verifier.CATALOG_PREFIX
        cases = {}
        for path in self.bundle:
            missing = dict(base)
            del missing[prefix + path]
            changed = dict(base)
            changed[prefix + path] = base[prefix + path] + b' '
            cases[f'missing {path}'] = (missing, 'inventory differs')
            cases[f'changed {path}'] = (changed, 'differs from the approved bundle')
        for extra in ('review.json', 'catalog.dev.json', 'schemas/review.schema.json',
                      'private/catalog.json'):
            cases[f'extra {extra}'] = ({**base, prefix + extra: b'{}'}, 'inventory differs')
        for name, (entries, message) in cases.items():
            with self.subTest(name):
                self.write(entries)
                with self.assertRaisesRegex(ValueError, message):
                    self.verify()
                with self.assertRaisesRegex(ValueError, message):
                    verifier.verify_catalog_only(self.apk, self.pair, self.catalog)

    def test_rejects_source_or_private_catalog_data_outside_the_bundle(self):
        for member in ('assets/flutter_assets/assets/catalog_staged/catalog.json',
                       'assets/flutter_assets/assets/catalog_staged/README.md',
                       'assets/flutter_assets/assets/catalog.json',
                       'assets/flutter_assets/assets/exercise_artwork/browse.dev.json',
                       'assets/catalog-source/muscles.json',
                       'assets/manifest.dev.json'):
            with self.subTest(member=member):
                self.write({**self.fixture(), member: b'synthetic-private'})
                with self.assertRaisesRegex(ValueError, 'Other catalog data'):
                    self.verify()
                with self.assertRaisesRegex(ValueError, 'Other catalog data'):
                    verifier.verify_catalog_only(self.apk, self.pair, self.catalog)

    def test_source_bundle_must_be_the_approved_pair_without_redirects(self):
        self.write(self.fixture())
        for pair in ((self.pair[0], 'e' * 64), ('e' * 64, self.pair[1])):
            with self.subTest(pair=pair):
                with self.assertRaisesRegex(ValueError, 'Source catalog bundle refused'):
                    verifier.verify_catalog_only(self.apk, pair, self.catalog)
        link = self.root / 'redirected-catalog'
        link.symlink_to(self.catalog, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'Source catalog bundle refused'):
            verifier.verify_catalog_only(self.apk, self.pair, link)
        notice = self.catalog / 'NOTICE.md'
        target = self.root / 'redirected-notice.md'
        target.write_bytes(notice.read_bytes())
        notice.unlink()
        notice.symlink_to(target)
        with self.assertRaisesRegex(ValueError, 'Source catalog bundle refused'):
            verifier.verify_catalog_only(self.apk, self.pair, self.catalog)

    def code_fixture(self, mode='debug'):
        entries = self.fixture()
        variant = 'devDebug' if mode == 'debug' else 'devRelease'
        capital = 'DevDebug' if mode == 'debug' else 'DevRelease'
        intermediates = self.root / 'intermediates'
        libraries = [*verifier.SQLITE_LOADERS.values()]
        if mode == 'release':
            libraries.append('libapp.so')
        transformed = {}
        for library in libraries:
            data = synthetic_elf(183, ('current-unstripped-' + library).encode())
            generated = self.generated / 'arm64-v8a' / library
            generated.parent.mkdir(parents=True, exist_ok=True)
            generated.write_bytes(data)
            source = (self.generated.parent / 'arm64-v8a/app.so' if library == 'libapp.so'
                      else self.generated.parent / 'native_assets/jniLibs/lib/arm64-v8a' / library)
            source.parent.mkdir(parents=True, exist_ok=True)
            source.write_bytes(data)
            for directory in (
                    intermediates / 'merged_jni_libs' / variant /
                    f'merge{capital}JniLibFolders/out/arm64-v8a',
                    intermediates / 'merged_native_libs' / variant /
                    f'merge{capital}NativeLibs/out/lib/arm64-v8a'):
                directory.mkdir(parents=True, exist_ok=True)
                (directory / library).write_bytes(data)
            output = (synthetic_elf(183, ('independently-stripped-' + library).encode())
                      if mode == 'release' else data)
            directory = (intermediates / 'stripped_native_libs' / variant /
                         f'strip{capital}DebugSymbols/out/lib/arm64-v8a')
            directory.mkdir(parents=True, exist_ok=True)
            (directory / library).write_bytes(output)
            entries['lib/arm64-v8a/' + library] = output
            transformed['app.so' if library == 'libapp.so' else library] = hashlib.sha256(output).hexdigest()
        if mode == 'debug':
            for name in verifier.DEBUG_CODE:
                data = ('current-code-' + name).encode()
                for directory in (self.generated.parent / 'flutter_assets',
                                  intermediates / 'assets/devDebug/mergeDevDebugAssets/flutter_assets'):
                    directory.mkdir(parents=True, exist_ok=True)
                    (directory / name).write_bytes(data)
                entries['assets/flutter_assets/' + name] = data
        self.write(entries)
        return entries, intermediates, transformed

    def verify_code(self, intermediates, mode='debug'):
        return verifier.verify(self.apk, 'android-arm64', self.generated, self.pair, self.catalog,
                               build_mode=mode, intermediates_dir=intermediates)

    def test_debug_dev_binds_all_jit_code_and_native_merge_layers(self):
        entries, intermediates, _ = self.code_fixture()
        receipt = self.verify_code(intermediates)
        self.assertEqual(set(receipt['code_chain']['debug_code_sha256']), set(verifier.DEBUG_CODE))
        entries['assets/flutter_assets/kernel_blob.bin'] = b'stale-code'
        self.write(entries)
        with self.assertRaisesRegex(ValueError, 'debug code asset'):
            self.verify_code(intermediates)

    def test_release_dev_binds_current_aot_and_independent_strip_transform(self):
        _, intermediates, transformed = self.code_fixture('release')
        with mock.patch.object(verifier, '_stripped_hash', side_effect=lambda source, *_: transformed[source.name]):
            receipt = self.verify_code(intermediates, 'release')
            self.assertIn('libapp.so', receipt['code_chain']['libraries'])
            upstream = self.generated.parent / 'arm64-v8a/app.so'
            upstream.write_bytes(synthetic_elf(183, b'fresh-aot-but-stale-jni'))
            with self.assertRaisesRegex(ValueError, 'upstream/generated/merged'):
                self.verify_code(intermediates, 'release')

    def test_rejects_stale_each_merge_layer_and_stripped_aot(self):
        for layer, suffix in (
                ('merged_jni_libs', 'mergeDevReleaseJniLibFolders/out/arm64-v8a'),
                ('merged_native_libs', 'mergeDevReleaseNativeLibs/out/lib/arm64-v8a'),
                ('stripped_native_libs', 'stripDevReleaseDebugSymbols/out/lib/arm64-v8a')):
            with self.subTest(layer=layer):
                _, intermediates, transformed = self.code_fixture('release')
                (intermediates / layer / 'devRelease' / suffix / 'libapp.so').write_bytes(
                    synthetic_elf(183, b'stale-aot'))
                with mock.patch.object(verifier, '_stripped_hash', side_effect=lambda source, *_: transformed[source.name]):
                    with self.assertRaisesRegex(ValueError, 'Stale'):
                        self.verify_code(intermediates, 'release')

    def test_rejects_missing_or_foreign_machine_aot(self):
        entries, intermediates, transformed = self.code_fixture('release')
        for data in (None, synthetic_elf(62)):
            changed = dict(entries)
            member = 'lib/arm64-v8a/libapp.so'
            if data is None:
                del changed[member]
            else:
                changed[member] = data
            self.write(changed)
            with mock.patch.object(verifier, '_stripped_hash', side_effect=lambda source, *_: transformed[source.name]):
                with self.assertRaisesRegex(ValueError, 'Missing selected-ABI|Wrong ELF machine'):
                    self.verify_code(intermediates, 'release')

    def test_strip_requires_explicit_pinned_ndk_before_invoking_tool(self):
        source = self.root / 'synthetic.so'
        source.write_bytes(synthetic_elf(183))
        with self.assertRaisesRegex(ValueError, 'explicit pinned NDK'):
            verifier._stripped_hash(source, 183, None)
        ndk = self.root / 'wrong-ndk'
        ndk.mkdir()
        (ndk / 'source.properties').write_text('Pkg.Revision = 0.0.0\n')
        with self.assertRaisesRegex(ValueError, 'pinned Flutter NDK'):
            verifier._stripped_hash(source, 183, ndk)

    def test_strip_uses_pinned_tool_and_independent_output_not_gradle_stripped_copy(self):
        source = self.root / 'current.so'
        source.write_bytes(synthetic_elf(183, b'current-unstripped'))
        expected = synthetic_elf(183, b'independent-stripped-output')
        ndk = self.root / 'pinned-ndk'
        bin_dir = ndk / 'toolchains/llvm/prebuilt/linux-x86_64/bin'
        bin_dir.mkdir(parents=True)
        (ndk / 'source.properties').write_text(f'Pkg.Revision = {verifier.PINNED_NDK}\n')
        (bin_dir / 'llvm-objcopy').write_bytes(b'synthetic-not-executable')
        (bin_dir / 'llvm-strip').symlink_to('llvm-objcopy')

        def transform(command, **kwargs):
            self.assertEqual(command[0], str(bin_dir / 'llvm-strip'))
            self.assertEqual(command[1:3], ['--strip-unneeded', '-o'])
            self.assertEqual(command[4], str(source))
            self.assertTrue(kwargs['check'])
            Path(command[3]).write_bytes(expected)

        with mock.patch.object(verifier.subprocess, 'run', side_effect=transform) as strip:
            digest = verifier._stripped_hash(source, 183, ndk)
        self.assertEqual(digest, hashlib.sha256(expected).hexdigest())
        self.assertEqual(strip.call_count, 1)
        self.assertEqual(source.read_bytes(), synthetic_elf(183, b'current-unstripped'))


if __name__ == '__main__':
    unittest.main()
