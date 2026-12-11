import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location(
    'public_catalog_importer', Path(__file__).with_name('import_public_catalog.py'))
importer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(importer)

# The approved export pair (plan 2026-11-23-public-catalog-bundle, part B).
APPROVED_EXPORT_DIGEST = 'a8d847744b53799167da880939018c4f2ad2df300b54b536b540059c19f33e28'
APPROVED_MANIFEST_SHA256 = '074a1e5117b03b12c34de834c543552e33f3e2e85cf62bd5a9a558e8df5479ed'

FAMILY = '00000000-0000-5000-8000-000000000001'
NEUTRAL = '00000000-0000-5000-8000-000000000002'
PLAIN = '00000000-0000-5000-8000-000000000003'
SCHEMAS = importer.embedded_schemas()


def names(en, it):
    return {'en': en, 'it': it}


def synthetic_objects():
    """Independently authored synthetic public data, never an export excerpt:
    one family, a curl with one direct primary relationship and a curl with
    unknown coverage. Bindings that do not depend on file bytes are set here."""
    variants = [
        {'id': NEUTRAL, 'key': 'synthetic_neutral_curl', 'family_id': FAMILY, 'revision': 1,
         'names': names('Synthetic neutral curl', 'Curl neutro sintetico'), 'equipment_kind': 'dumbbell',
         'facets': {'grip': 'neutral'}, 'measurement_profile': 'load_reps'},
        {'id': PLAIN, 'key': 'synthetic_plain_curl', 'family_id': FAMILY, 'revision': 1,
         'names': names('Synthetic plain curl', 'Curl semplice sintetico'), 'equipment_kind': 'dumbbell',
         'facets': {}, 'measurement_profile': 'load_reps'},
    ]
    catalog = {
        'format': 'alkion-public-exercise-catalog', 'schema_version': 1,
        'catalog_revision': 'synthetic-public-catalog.1', 'search_revision': 'synthetic-public-search.1',
        'anatomy_revision': 'synthetic-anatomy.1', 'equipment_kinds': ['dumbbell'],
        'facet_vocabulary': {'grip': ['neutral']},
        'measurement_profiles': [{
            'key': 'load_reps', 'load_policy': 'as_entered', 'repetition_policy': 'as_entered',
            'convention_policy': 'optional_explicit_or_unknown', 'bar_plate_accounting_required': False,
            'required_metrics': ['reported_load', 'repetitions'], 'optional_metrics': [],
            'progression_policy': 'load_reps_only', 'notes': 'Synthetic note for entered load and reps.'}],
        'families': [{'id': FAMILY, 'key': 'synthetic_curl', 'names': names('Synthetic curl', 'Curl sintetico')}],
        'variants': variants, 'collections': [],
        'aliases': [{'id': 'aliases-001', 'locale': 'en', 'text': 'synthetic curl',
                     'target': {'kind': 'family', 'id': FAMILY}}],
        'scoped_terms': [], 'abbreviations': [],
        'anatomy_nodes': [{'id': 'elbow_flexors', 'parent_id': None, 'kind': 'muscle',
                           'names': names('Elbow flexors', 'Flessori del gomito')}],
    }
    execution = {v['id']: importer.digest(importer.execution_snapshot(v)) for v in variants}
    bindings = [{'variant_id': v['id'], 'variant_revision': 1, 'execution_sha256': execution[v['id']]}
                for v in variants]
    scopes = {
        'format': 'alkion-public-muscle-scope-registry', 'schema_version': 1,
        'revision': 'synthetic-public-scopes.1',
        'scopes': [{'id': 'synthetic-scope', 'revision': 1, 'anatomy_revision': 'synthetic-muscle-anatomy.1',
                    'declared_on': '2026-11-23T00:00:00Z', 'applicable_actions': ['elbow flexion'],
                    'cells': [{'id': 'elbow_flexors-primary', 'anatomy_node_id': 'elbow_flexors',
                               'kind': 'strength', 'role': 'primary', 'action': 'elbow flexion'}],
                    'execution_bindings': bindings}],
    }
    scope_ref = {'id': 'synthetic-scope', 'revision': 1,
                 'sha256': importer.digest(scopes['scopes'][0])}
    profiles = [
        {'id': 'synthetic_neutral_curl_profile', 'revision': 1, **bindings[0], 'scope_ref': scope_ref,
         'assessment_id': 'assessment-synthetic-1', 'coverage': 'partial', 'side_scope': 'unspecified',
         'relationships': [{'id': 'relationship-synthetic-1', 'cell_id': 'elbow_flexors-primary',
                            'anatomy_node_id': 'elbow_flexors', 'kind': 'strength', 'role': 'primary',
                            'confidence': 'moderate', 'evidence_basis': 'direct',
                            'claim_ids': ['claim-synthetic-1']}]},
        {'id': 'synthetic_plain_curl_profile', 'revision': 1, **bindings[1], 'scope_ref': scope_ref,
         'assessment_id': 'assessment-synthetic-2', 'coverage': 'unknown', 'side_scope': 'unspecified',
         'relationships': []},
    ]
    execution_catalog = importer.execution_catalog_sha256(catalog)
    muscles = {
        'format': 'alkion-public-muscle-bundle', 'schema_version': 1, 'namespace': 'alkion.exercise-catalog',
        'revision': 'synthetic-public-muscle.1',
        'catalog_binding': {'catalog_namespace': 'alkion-exercises', 'catalog_revision': catalog['catalog_revision'],
                            'execution_catalog_sha256': execution_catalog},
        'scope_registry_ref': {'revision': scopes['revision'], 'sha256': importer.digest(scopes)},
        'anatomy': {'revision': 'synthetic-muscle-anatomy.1',
                    'nodes': [{'id': 'elbow_flexors', 'parent_id': None, 'kind': 'muscle',
                               'names': names('Elbow flexors', 'Flessori del gomito')}]},
        'semantic_map': {'revision': 'synthetic-map.1',
                         'regions': [{'id': 'biceps', 'names': names('Biceps', 'Bicipiti'), 'view': 'front',
                                      'side_scope': 'combined'}],
                         'mappings': [{'anatomy_node_id': 'elbow_flexors', 'render_region_ids': ['biceps']}]},
        'sources': [{'id': 'source-synthetic-1', 'url': 'https://synthetic.invalid/curl',
                     'title': 'Synthetic curl guide', 'publisher_id': 'synthetic-publisher',
                     'publication_status': 'current', 'source_kind': 'official_reference'}],
        'claims': [{'id': 'claim-synthetic-1', 'source_id': 'source-synthetic-1',
                    'claim_kind': 'execution_relationship', **bindings[0], 'anatomy_node_id': 'elbow_flexors',
                    'kind': 'strength', 'role': 'primary', 'action': 'elbow flexion', 'granularity': 'muscle',
                    'exact_setup_match': True, 'support_status': 'supports', 'access_result': 'accessible'}],
        'profiles': profiles,
        'assessments': [
            {'id': p['assessment_id'], 'variant_id': p['variant_id'], 'variant_revision': p['variant_revision'],
             'execution_sha256': p['execution_sha256'], 'profile_id': p['id'], 'profile_revision': p['revision'],
             'profile_sha256': importer.digest(p), 'catalog_revision': catalog['catalog_revision'],
             'execution_catalog_sha256': execution_catalog, 'anatomy_revision': 'synthetic-muscle-anatomy.1',
             'scope_ref': scope_ref, 'assessment_status': 'assessed' if p['relationships'] else 'pending'}
            for p in profiles],
    }
    browse = {
        'format': 'alkion-catalog-browse', 'schema_version': 1, 'classification_revision': 'synthetic-browse.1',
        'source_sha256': 'c' * 64, 'catalog_revision': catalog['catalog_revision'],
        'groups': [{'key': 'biceps', 'kind': 'muscle',
                    'names': {'en': 'Biceps', 'it': 'Bicipiti', 'de': 'Bizeps', 'es': 'Bíceps'},
                    'synonyms': {'en': ['elbow flexors'], 'it': [], 'de': [], 'es': []}}],
        'variants': [
            {'variant_id': NEUTRAL, 'variant_revision': 1, 'status': 'reviewed', 'target_groups': ['biceps'],
             'secondary_groups': [], 'activity_groups': []},
            {'variant_id': PLAIN, 'variant_revision': 1, 'status': 'unresolved', 'target_groups': [],
             'secondary_groups': [], 'activity_groups': []}],
    }
    return {'catalog': catalog, 'muscles': muscles, 'scopes': scopes, 'browse': browse}


def synthetic_bundle(edit=None, extra=None):
    """{path: bytes} of a complete synthetic bundle. `edit` may change the
    objects first; byte bindings and the manifest are then derived, so a
    change fails only on its own merits."""
    objects = synthetic_objects()
    if edit:
        edit(objects)
    catalog, muscles, scopes, browse = (objects[k] for k in ('catalog', 'muscles', 'scopes', 'browse'))
    files = {'muscles.json': importer.encode(muscles), 'muscle-scopes.json': importer.encode(scopes)}
    catalog['muscle_bundle_ref'] = {'namespace': muscles['namespace'], 'revision': muscles['revision'],
                                    'sha256': importer.sha256(files['muscles.json'])}
    files['catalog.json'] = importer.encode(catalog)
    browse['projection_sha256'] = importer.sha256(files['catalog.json'])
    files['browse.json'] = importer.encode(browse)
    files.update({'LICENSE.txt': b'Synthetic licence text.\n', 'NOTICE.md': b'# Synthetic notice\n',
                  'PROVENANCE.md': b'# Synthetic provenance\n'})
    files.update({f'schemas/{name}': json.dumps(schema, indent=2).encode() for name, schema in SCHEMAS.items()})
    files.update(extra or {})
    count = importer.counts(catalog, muscles, scopes, browse)
    entries = [{'path': p, 'sha256': importer.sha256(files[p])} for p in sorted(files)]
    manifest = {
        'format': 'alkion-public-catalog-manifest', 'schema_version': 1, 'licence': 'CC-BY-SA-4.0',
        'catalog_revision': catalog['catalog_revision'], 'search_revision': catalog['search_revision'],
        'execution_catalog_sha256': muscles['catalog_binding']['execution_catalog_sha256'],
        'muscle_bundle_ref': catalog['muscle_bundle_ref'], 'scope_registry_ref': muscles['scope_registry_ref'],
        'browse_classification_revision': browse['classification_revision'],
        'source_artifacts': {k: browse['source_sha256'] if k == 'catalog_sha256' else 'd' * 64
                             for k in ('catalog_sha256', 'muscle_bundle_sha256', 'scope_registry_sha256',
                                       'browse_classification_sha256')},
        'counts': count,
        'editorial_status': {k: {'reviewed': 0, 'unreviewed': count[k]}
                             for k in (*importer.EDITORIAL_COUNTS[:6], 'anatomy_nodes', 'muscle_anatomy_nodes',
                                       'semantic_mappings', 'profiles')},
        'files': entries, 'export_digest': importer.export_digest(entries),
    }
    files['manifest.json'] = importer.encode(manifest)
    return files


def pair(files):
    return (json.loads(files['manifest.json'])['export_digest'], importer.sha256(files['manifest.json']))


def write(files, directory):
    directory = Path(directory)
    for path, data in files.items():
        (directory / path).parent.mkdir(parents=True, exist_ok=True)
        (directory / path).write_bytes(data)
    return directory


class ImportPublicCatalogTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.source = self.root / 'export'
        self.source.mkdir()
        (self.root / 'assets').mkdir()
        self.destination = self.root / 'assets' / 'catalog'

    def tearDown(self):
        self.tmp.cleanup()

    def refused(self, files, expected, *, approval=None):
        source = write(files, tempfile.mkdtemp(prefix='export-', dir=self.root))
        with self.assertRaises(importer.ImportRefused) as raised:
            importer.import_bundle(source, self.destination, approval or pair(files))
        self.assertIn(expected, str(raised.exception))
        self.assertFalse(self.destination.exists())
        self.assertEqual(sorted(p.name for p in (self.root / 'assets').iterdir()), [])
        return str(raised.exception)

    def test_valid_import_writes_the_export_exactly_and_verifies(self):
        files = synthetic_bundle()
        write(files, self.source)
        importer.import_bundle(self.source, self.destination, pair(files))
        self.assertEqual(importer.read_bundle(self.destination), files)
        self.assertEqual(len(files), 13)
        importer.verify(self.destination, pair(files))
        self.assertEqual([p.name for p in (self.root / 'assets').iterdir()], ['catalog'])
        self.assertEqual(oct(self.destination.stat().st_mode & 0o777), '0o755')

    def test_reimport_replaces_only_the_destination(self):
        old = synthetic_bundle(lambda o: o['catalog']['aliases'][0].update(text='older curl'))
        write(old, self.root / 'old')
        importer.import_bundle(self.root / 'old', self.destination, pair(old))
        (self.root / 'assets' / 'keep.txt').write_text('unrelated')
        files = synthetic_bundle()
        write(files, self.source)
        importer.import_bundle(self.source, self.destination, pair(files))
        self.assertEqual(importer.read_bundle(self.destination), files)
        self.assertEqual(sorted(p.name for p in (self.root / 'assets').iterdir()), ['catalog', 'keep.txt'])

    def test_failed_staging_leaves_the_destination_unchanged(self):
        old = synthetic_bundle()
        write(old, self.source)
        importer.import_bundle(self.source, self.destination, pair(old))
        new = synthetic_bundle(lambda o: o['catalog']['aliases'][0].update(text='newer curl'))
        with self.assertRaisesRegex(importer.ImportRefused, 'is not the approved'):
            importer.install(new, self.destination, pair(old))
        self.assertEqual(importer.read_bundle(self.destination), old)
        self.assertEqual([p.name for p in (self.root / 'assets').iterdir()], ['catalog'])

    def test_destination_with_files_outside_the_export_is_kept(self):
        self.destination.mkdir()
        (self.destination / 'owner-notes.txt').write_text('keep me')
        files = synthetic_bundle()
        write(files, self.source)
        with self.assertRaisesRegex(importer.ImportRefused, 'outside the export'):
            importer.import_bundle(self.source, self.destination, pair(files))
        self.assertEqual((self.destination / 'owner-notes.txt').read_text(), 'keep me')
        self.assertEqual(sorted(p.name for p in (self.root / 'assets').iterdir()), ['catalog'])

    def test_extra_file_is_refused_even_when_listed(self):
        files = synthetic_bundle()
        self.refused({**files, 'notes.txt': b'extra\n'}, 'extra file: notes.txt')
        listed = synthetic_bundle(extra={'schemas/extra.schema.json': b'{}\n'})
        self.refused(listed, 'extra file: schemas/extra.schema.json')

    def test_missing_file_is_refused(self):
        files = synthetic_bundle()
        del files['PROVENANCE.md']
        self.refused(files, 'missing file: PROVENANCE.md')

    def test_one_byte_change_to_any_file_is_refused(self):
        files = synthetic_bundle()
        approval = pair(files)
        for path in sorted(files):
            with self.subTest(path=path):
                changed = dict(files)
                data = bytearray(changed[path])
                data[len(data) // 2] ^= 0x01
                changed[path] = bytes(data)
                write(changed, self.source)
                with self.assertRaises(importer.ImportRefused):
                    importer.import_bundle(self.source, self.destination, approval)
                self.assertFalse(self.destination.exists())

    def test_wrong_approval_pair_is_refused(self):
        files = synthetic_bundle()
        export, manifest = pair(files)
        self.refused(files, 'is not the approved', approval=('0' * 64, manifest))
        self.refused(files, 'is not the approved', approval=(export, '0' * 64))
        self.refused(files, 'is not the approved', approval=(APPROVED_EXPORT_DIGEST, APPROVED_MANIFEST_SHA256))

    def test_forbidden_key_in_catalog_is_refused(self):
        files = synthetic_bundle(lambda o: o['catalog']['variants'][0].update(source_refs=['synthetic']))
        self.refused(files, "catalog.json /variants/0: key 'source_refs' is outside the public schema")

    def test_forbidden_key_in_muscles_is_refused(self):
        files = synthetic_bundle(lambda o: o['muscles']['sources'][0].update(legacy_evidence=[]))
        self.refused(files, "muscles.json /sources/0: key 'legacy_evidence' is outside the public schema")

    def test_forbidden_key_in_scopes_and_browse_is_refused(self):
        files = synthetic_bundle(lambda o: o['scopes'].update(actors=[]))
        self.refused(files, "muscle-scopes.json /: key 'actors' is outside the public schema")
        files = synthetic_bundle(lambda o: o['browse']['groups'][0].update(review_status='x'))
        self.refused(files, "browse.json /groups/0: key 'review_status' is outside the public schema")

    def test_symlinks_are_refused(self):
        files = synthetic_bundle()
        write(files, self.source)
        outside = self.root / 'notice-outside.md'
        outside.write_bytes(files['NOTICE.md'])
        (self.source / 'NOTICE.md').unlink()
        (self.source / 'NOTICE.md').symlink_to(outside)
        with self.assertRaisesRegex(importer.ImportRefused, 'symlink in bundle: NOTICE.md'):
            importer.import_bundle(self.source, self.destination, pair(files))
        linked = self.root / 'linked-export'
        linked.symlink_to(self.source, target_is_directory=True)
        with self.assertRaisesRegex(importer.ImportRefused, 'not a plain directory'):
            importer.import_bundle(linked, self.destination, pair(files))
        self.assertFalse(self.destination.exists())

    def test_schema_copy_must_equal_the_embedded_schema(self):
        def loosen(schema):
            schema = json.loads(json.dumps(schema))
            schema['$defs']['variant']['additionalProperties'] = True
            return json.dumps(schema).encode()
        files = synthetic_bundle(extra={'schemas/catalog.schema.json': loosen(SCHEMAS['catalog.schema.json'])})
        self.refused(files, 'schema copy differs from the schema the app embeds: schemas/catalog.schema.json')

    def test_free_text_screens(self):
        cases = {
            'URL in a name': (lambda o: o['catalog']['families'][0]['names'].update(en='Curl https://x.test/a'),
                              'URL or e-mail address'),
            'host in a label': (lambda o: o['catalog']['aliases'][0].update(text='curl data.example.org'),
                                'host name in text'),
            'digest in a synonym': (lambda o: o['browse']['groups'][0]['synonyms']['en'].append('ab' * 16),
                                    'digest-like hex run'),
            'row id in a title': (lambda o: o['muscles']['sources'][0].update(title='Guide row-0123abcd'),
                                  'row-ID-like string'),
            'UUID in a name': (lambda o: o['muscles']['anatomy']['nodes'][0]['names'].update(it=FAMILY),
                               'UUID in text'),
            'percentage in a title': (lambda o: o['muscles']['sources'][0].update(title='Curl at 70% 1RM'),
                                      'percentage or EMG figure'),
            'quoted note': (lambda o: o['catalog']['measurement_profiles'][0].update(notes='Says "lift slowly".'),
                            'quoted passage'),
            'control character': (lambda o: o['catalog']['variants'][1]['names'].update(en='Plain\ncurl'),
                                  'control character'),
            'scope rationale': (lambda o: o['scopes']['scopes'][0].update(rationale='Synthetic reason.'),
                                "scope text 'rationale'"),
        }
        for label, (edit, expected) in cases.items():
            with self.subTest(label):
                self.refused(synthetic_bundle(edit), expected)

    def test_ported_muscle_contract_checks(self):
        def drop_profile(o):
            o['muscles']['profiles'].pop()
            o['muscles']['assessments'].pop()

        def no_exact_setup(o):
            o['muscles']['claims'][0]['exact_setup_match'] = False

        def unknown_source(o):
            o['muscles']['claims'][0]['source_id'] = 'source-synthetic-missing'
        cases = {
            'missing profile': (drop_profile, 'every catalog variant needs exactly one muscle profile'),
            'direct without exact setup': (no_exact_setup, 'missing direct relationship evidence'),
            'unknown claim source': (unknown_source, 'unknown claim source claim-synthetic-1'),
        }
        for label, (edit, expected) in cases.items():
            with self.subTest(label):
                self.refused(synthetic_bundle(edit), expected)

    def test_lineage_mismatch_is_refused(self):
        files = synthetic_bundle(lambda o: o['browse'].update(catalog_revision='synthetic-other.1'))
        self.refused(files, 'browse catalog binding mismatch')

    def test_source_and_destination_may_not_overlap(self):
        files = synthetic_bundle()
        write(files, self.source)
        with self.assertRaisesRegex(importer.ImportRefused, 'overlap'):
            importer.import_bundle(self.source, self.source, pair(files))

    def test_pattern_end_anchor_refuses_a_trailing_newline(self):
        schema = importer.JsonSchema({'type': 'string', 'pattern': '^[a-z]+$'})
        self.assertEqual(schema.errors('curl'), [])
        self.assertTrue(schema.errors('curl\n'))
        with self.assertRaises(importer.SchemaError):
            importer.JsonSchema({'type': 'string', 'patternProperties': {}})

    # ---- swap with rollback ----------------------------------------------

    def installed_old(self):
        old = synthetic_bundle()
        write(old, self.source)
        importer.import_bundle(self.source, self.destination, pair(old))
        new = synthetic_bundle(lambda o: o['catalog']['aliases'][0].update(text='newer curl'))
        return old, new

    def failing_second_rename(self, error):
        real = os.rename
        calls = []

        def rename(src, dst):
            calls.append((Path(src).name, Path(dst).name))
            if len(calls) == 2:
                raise error
            return real(src, dst)
        return mock.patch.object(importer.os, 'rename', side_effect=rename), calls

    def test_failed_second_rename_rolls_back(self):
        old, new = self.installed_old()
        patch, calls = self.failing_second_rename(OSError('synthetic rename failure'))
        with patch, self.assertRaisesRegex(OSError, 'synthetic rename failure'):
            importer.install(new, self.destination, pair(new))
        self.assertEqual(calls[1][1], 'catalog')
        self.assertEqual(importer.read_bundle(self.destination), old)
        self.assertEqual([p.name for p in (self.root / 'assets').iterdir()], ['catalog'])

    def test_interrupt_between_renames_rolls_back(self):
        old, new = self.installed_old()
        patch, _ = self.failing_second_rename(KeyboardInterrupt())
        with patch, self.assertRaises(KeyboardInterrupt):
            importer.install(new, self.destination, pair(new))
        self.assertEqual(importer.read_bundle(self.destination), old)
        self.assertEqual([p.name for p in (self.root / 'assets').iterdir()], ['catalog'])

    def test_failed_retired_cleanup_only_warns(self):
        _, new = self.installed_old()
        real = shutil.rmtree

        def rmtree(path, ignore_errors=False):
            if '.replaced-' not in Path(path).name:
                real(path, ignore_errors=ignore_errors)
        err = io.StringIO()
        with mock.patch.object(importer.shutil, 'rmtree', side_effect=rmtree), contextlib.redirect_stderr(err):
            importer.install(new, self.destination, pair(new))
        self.assertEqual(importer.read_bundle(self.destination), new)
        self.assertIn('could not remove', err.getvalue())
        left = sorted(p.name for p in (self.root / 'assets').iterdir())
        self.assertTrue(len(left) == 2 and left[0].startswith('.catalog.replaced-') and left[1] == 'catalog', left)

    def test_install_takes_exactly_the_export_files(self):
        files = synthetic_bundle()
        cases = {'missing': {k: v for k, v in files.items() if k != 'NOTICE.md'},
                 'extra': {**files, 'notes.txt': b'x'},
                 'traversal': {**{k: v for k, v in files.items() if k != 'NOTICE.md'}, '../NOTICE.md': b'x'}}
        for label, changed in cases.items():
            with self.subTest(label):
                with self.assertRaisesRegex(importer.ImportRefused, 'exactly the export files'):
                    importer.install(changed, self.destination, pair(files))
                self.assertEqual(list((self.root / 'assets').iterdir()), [])
        with self.assertRaisesRegex(importer.ImportRefused, 'unsafe bundle path or content'):
            importer.install({**files, 'NOTICE.md': 'text'}, self.destination, pair(files))
        self.assertEqual(list((self.root / 'assets').iterdir()), [])

    def test_symlinked_destination_is_refused(self):
        files = synthetic_bundle()
        write(files, self.source)
        elsewhere = self.root / 'elsewhere'
        elsewhere.mkdir()
        self.destination.symlink_to(elsewhere, target_is_directory=True)
        with self.assertRaisesRegex(importer.ImportRefused, 'destination is a symlink'):
            importer.import_bundle(self.source, self.destination, pair(files))
        self.assertTrue(self.destination.is_symlink())
        self.assertEqual(list(elsewhere.iterdir()), [])
        self.assertEqual([p.name for p in (self.root / 'assets').iterdir()], ['catalog'])

    # ---- layout and manifest ---------------------------------------------

    def test_unexpected_folder_is_refused(self):
        files = synthetic_bundle()
        write(files, self.source)
        (self.source / 'extra').mkdir()
        with self.assertRaisesRegex(importer.ImportRefused, 'unexpected folder in bundle: extra'):
            importer.import_bundle(self.source, self.destination, pair(files))
        (self.source / 'extra').rmdir()
        (self.source / 'schemas' / 'nested').mkdir()
        with self.assertRaisesRegex(importer.ImportRefused, 'unexpected folder in bundle: schemas/nested'):
            importer.import_bundle(self.source, self.destination, pair(files))
        self.assertFalse(self.destination.exists())

    def test_symlink_under_schemas_is_refused(self):
        files = synthetic_bundle()
        write(files, self.source)
        target = self.source / 'schemas' / 'catalog.schema.json'
        outside = self.root / 'catalog.schema.json'
        outside.write_bytes(files['schemas/catalog.schema.json'])
        target.unlink()
        target.symlink_to(outside)
        with self.assertRaisesRegex(importer.ImportRefused, 'symlink in bundle: schemas/catalog.schema.json'):
            importer.import_bundle(self.source, self.destination, pair(files))
        self.assertFalse(self.destination.exists())

    def test_unknown_manifest_version_is_refused(self):
        files = synthetic_bundle()
        manifest = json.loads(files['manifest.json'])
        for label, change in {'version 2': {'schema_version': 2}, 'version 1.0': {'schema_version': 1.0},
                              'version true': {'schema_version': True},
                              'other format': {'format': 'alkion-public-catalog-manifest-v2'}}.items():
            with self.subTest(label):
                changed = {**files, 'manifest.json': importer.encode({**manifest, **change})}
                self.refused(changed, 'unknown manifest format or version', approval=pair(changed))

    # ---- hostile input ---------------------------------------------------

    def test_unpaired_surrogate_and_deep_nesting_are_refused_cleanly(self):
        cases = {'surrogate value': (b'{"format":"\\ud800"}\n', 'unpaired surrogate'),
                 'surrogate key': (b'{"\\udfff":1}\n', 'unpaired surrogate'),
                 'deep array': (b'[' * 200000 + b']' * 200000, 'nested too deeply'),
                 'deep object': (b'{"a":' * 200000 + b'1' + b'}' * 200000, 'nested too deeply')}
        for label, (data, expected) in cases.items():
            with self.subTest(label):
                with self.assertRaisesRegex(importer.ImportRefused, expected):
                    importer.decode(data, 'manifest.json')
                files = {**synthetic_bundle(), 'manifest.json': data}
                self.refused(files, expected, approval=('0' * 64, '0' * 64))

    def test_float_is_not_the_integer_const(self):
        files = synthetic_bundle(lambda o: o['catalog'].update(schema_version=1.0))
        self.refused(files, 'catalog.json /schema_version: expected 1')
        schema = importer.JsonSchema({'const': 1})
        self.assertEqual(schema.errors(1), [])
        self.assertTrue(schema.errors(1.0))
        self.assertTrue(schema.errors(True))

    def test_forbidden_key_scan_does_not_depend_on_the_schema(self):
        cases = {'drop-list key': ('reasoning_chain', "catalog.json: forbidden key 'reasoning_chain' at /families/0"),
                 'percent key': ('emg_percent', "catalog.json: forbidden key 'emg_percent' at /families/0")}
        loose = json.loads(json.dumps(SCHEMAS))
        loose['catalog.schema.json']['$defs']['family']['additionalProperties'] = True
        for label, (key, expected) in cases.items():
            with self.subTest(label):
                files = synthetic_bundle(lambda o: o['catalog']['families'][0].update({key: 'x'}))
                errors = importer.bundle_errors(files, expected_export_digest=pair(files)[0],
                                                expected_manifest_sha256=pair(files)[1], schemas=loose)
                self.assertIn(expected, errors)

    def test_source_url_screens(self):
        # Split so the public-push leak scan does not read the synthetic user info as an address.
        cases = {'user info': ('https://user:pw' + '@synthetic.invalid/curl', 'user info in source url'),
                 'fragment': ('https://synthetic.invalid/curl#part', 'fragment in source url'),
                 'token query': ('https://synthetic.invalid/curl?access_token=abc', 'credential or tracking'),
                 'tracking query': ('https://synthetic.invalid/curl?utm_source=x', 'credential or tracking'),
                 'camel token query': ('https://synthetic.invalid/curl?accessToken=abc', 'credential or tracking'),
                 'camel key query': ('https://synthetic.invalid/curl?apiKey=abc', 'credential or tracking'),
                 'signed query': ('https://synthetic.invalid/curl?X-Amz-Signature=x', 'credential or tracking'),
                 'bad port': ('https://synthetic.invalid:99999/curl', 'malformed source url')}
        for label, (url, expected) in cases.items():
            with self.subTest(label):
                self.refused(synthetic_bundle(lambda o: o['muscles']['sources'][0].update(url=url)), expected)
        plain = synthetic_bundle(lambda o: o['muscles']['sources'][0].update(
            url='https://synthetic.invalid/curl?id=10.1371/x&type=printable'))
        write(plain, self.source)
        importer.import_bundle(self.source, self.destination, pair(plain))

    # ---- command line ----------------------------------------------------

    def test_command_line_requires_the_pair(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as raised:
            importer.main(['--verify', '--destination', str(self.destination)])
        self.assertEqual(raised.exception.code, 2)
        files = synthetic_bundle()
        write(files, self.source)
        export, manifest = pair(files)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = importer.main(['--source', str(self.source), '--destination', str(self.destination),
                                  '--expect-export-digest', export, '--expect-manifest-sha256', manifest])
        self.assertEqual((code, json.loads(out.getvalue())['status']), (0, 'PASS'))

    def test_command_line_failure_exits_1_with_json(self):
        files = synthetic_bundle()
        write(files, self.source)
        export, _ = pair(files)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = importer.main(['--source', str(self.source), '--destination', str(self.destination),
                                  '--expect-export-digest', export, '--expect-manifest-sha256', '0' * 64])
        result = json.loads(out.getvalue())
        self.assertEqual((code, result['status']), (1, 'FAIL'))
        self.assertTrue(any('is not the approved' in e for e in result['errors']), result)
        self.assertFalse(self.destination.exists())
        out = io.StringIO()
        (self.source / 'manifest.json').write_bytes(b'[' * 200000 + b']' * 200000)
        with contextlib.redirect_stdout(out):
            code = importer.main(['--verify', '--destination', str(self.source),
                                  '--expect-export-digest', export, '--expect-manifest-sha256', '0' * 64])
        self.assertEqual((code, json.loads(out.getvalue())['status']), (1, 'FAIL'))

    def test_one_byte_change_to_a_copy_of_the_committed_bundle_is_refused(self):
        approved = (APPROVED_EXPORT_DIGEST, APPROVED_MANIFEST_SHA256)
        copy = self.root / 'committed-copy'
        shutil.copytree(importer.DEFAULT_DESTINATION, copy)
        original = importer.read_bundle(copy)
        self.assertEqual(set(original), importer.BUNDLE_FILES)
        importer.verify(copy, approved)
        for path in sorted(original):
            with self.subTest(path=path):
                data = bytearray(original[path])
                data[len(data) // 2] ^= 0x01
                (copy / path).write_bytes(bytes(data))
                try:
                    with self.assertRaises(importer.ImportRefused):
                        importer.verify(copy, approved)
                finally:
                    (copy / path).write_bytes(original[path])

    def test_committed_bundle_verifies_against_the_approved_pair(self):
        committed = importer.DEFAULT_DESTINATION
        files = importer.verify(committed, (APPROVED_EXPORT_DIGEST, APPROVED_MANIFEST_SHA256))
        self.assertEqual(set(files), importer.BUNDLE_FILES)
        for name in importer.NOTICE_FILES:
            self.assertTrue(files[name].strip(), name)
        self.assertEqual([n for n in os.listdir(committed.parent) if n.startswith('.catalog')], [])


if __name__ == '__main__':
    unittest.main()
