import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import tempfile
import unittest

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

    def test_committed_bundle_verifies_against_the_approved_pair(self):
        committed = importer.DEFAULT_DESTINATION
        files = importer.verify(committed, (APPROVED_EXPORT_DIGEST, APPROVED_MANIFEST_SHA256))
        self.assertEqual(set(files), importer.BUNDLE_FILES)
        for name in importer.NOTICE_FILES:
            self.assertTrue(files[name].strip(), name)
        self.assertEqual([n for n in os.listdir(committed.parent) if n.startswith('.catalog')], [])


if __name__ == '__main__':
    unittest.main()
