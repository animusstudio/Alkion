import hashlib
import json
from pathlib import Path
import tempfile
import unittest
import warnings
from zipfile import ZipFile

import exercise_media as media

CREDIT = b'Synthetic psychonaut0, CC BY-NC-ND 4.0, BodyParts3D, CC BY 4.0'
STILL = 'stills/a_press.webp'
FILM = 'films/a_press.mp4'


def digest(content):
    return hashlib.sha256(content).hexdigest()


def chunk(name, body):
    return name + len(body).to_bytes(4, 'little') + body + b'\0' * (len(body) % 2)


def still(side=960, flags=4, rights=CREDIT, extra=b''):
    size = (side - 1).to_bytes(3, 'little')
    body = b'WEBP' + chunk(b'VP8X', bytes([flags, 0, 0, 0]) + size + size)
    body += chunk(b'VP8 ', b'synthetic') + extra
    if rights:
        body += chunk(b'XMP ', rights)
    return b'RIFF' + len(body).to_bytes(4, 'little') + body


def box(name, *parts):
    body = b''.join(parts)
    return (len(body) + 8).to_bytes(4, 'big') + name + body


def track(kind=b'vide', coding=b'avc1', side=960, profile=77, level=32):
    size = side.to_bytes(2, 'big')
    sample = bytes(24) + size + size + bytes(50)
    config = box(b'avcC', bytes([1, profile, 0x40, level]))
    return box(b'trak', box(
        b'mdia',
        box(b'hdlr', bytes(8), kind, bytes(13)),
        box(b'minf', box(b'stbl', box(b'stsd', bytes(7), b'\1', box(coding, sample, config))))))


def film(*tracks, rights=CREDIT):
    notice = box(b'udta', box(b'meta', bytes(4), box(b'ilst', box(
        b'cprt', box(b'data', bytes(8), rights))))) if rights else b''
    return (box(b'ftyp', b'isom') + box(b'moov', *(tracks or [track()]), notice)
            + box(b'mdat', b'synthetic'))


class ExerciseMediaTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.media = self.root / 'exercise_media'
        self.apk = self.root / 'app.apk'
        self.files = {'NOTICE.md': b'Synthetic notice', 'noise.png': b'Synthetic noise'}
        self.manifest = {'format': media.FORMAT, 'catalog_revision': 'synthetic.1', 'entries': []}
        self.catalog = {'catalog_revision': 'synthetic.1', 'variants': []}
        for key, facets in (('a_press', {'angle': 'flat', 'grip': 'wide'}), ('b_row', {})):
            self.manifest['entries'].append({
                'variant_key': key, 'variant_revision': 1, 'equipment_kind': 'barbell',
                'facets': facets, 'person': [0.0, 0.125, 0.5, 1.0],
                'still_sha256': '', 'film_sha256': ''})
            self.catalog['variants'].append({
                'key': key, 'revision': 1, 'equipment_kind': 'barbell', 'facets': dict(facets),
                'names': {'en': 'Synthetic'}})
            self.replace(f'stills/{key}.webp', still())
            self.replace(f'films/{key}.mp4', film())
        self.check(write=True)

    @property
    def entry(self):
        return self.manifest['entries'][0]

    def replace(self, name, content):
        """This file with these bytes, and its checksum in the manifest."""
        self.files[name] = content
        folder, key = name.split('.')[0].split('/')
        for entry in self.manifest['entries']:
            if entry['variant_key'] == key:
                entry[f'{folder[:-1]}_sha256'] = digest(content)

    def check(self, write=False):
        for path in self.media.rglob('*.*'):
            path.unlink()
        for name, content in {**self.files,
                              'manifest.json': json.dumps(self.manifest).encode()}.items():
            path = self.media / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
        catalog = self.root / 'catalog.json'
        catalog.write_text(json.dumps(self.catalog))
        return media.verify(self.media, catalog, self.root / 'table.dart', write)

    def refuses(self, message):
        with self.assertRaisesRegex(ValueError, message):
            self.check()

    def test_accepts_a_good_set_and_its_written_table(self):
        self.assertEqual(self.check(), 2)
        self.assertIn(
            "  'a_press': _ArtworkRegistration(1, 'barbell', {'angle': 'flat', 'grip': 'wide'}, "
            "CatalogExerciseArtwork('a_press', 0.0, 0.125, 0.5, 1.0)),\n",
            (self.root / 'table.dart').read_text())

    def test_rejects_another_table(self):
        self.entry['person'] = [0.0, 0.1, 0.5, 1.0]
        self.refuses('table.dart: differs from the manifest')

    def test_a_refused_set_writes_no_table(self):
        before = (self.root / 'table.dart').read_text()
        self.entry['person'] = [0.0, 0.1, 0.5, 1.0]
        del self.files['noise.png']
        with self.assertRaisesRegex(ValueError, 'noise.png: missing'):
            self.check(write=True)
        self.assertEqual((self.root / 'table.dart').read_text(), before)

    def test_rejects_a_manifest_of_another_format(self):
        self.manifest['format'] = 'alkion-exercise-media-v2'
        self.refuses('manifest.json: not alkion-exercise-media-v1')

    def test_rejects_other_or_wrong_fields(self):
        for change, message in (
                ({'note': 'x'}, 'has other fields'),
                ({'variant_revision': '1'}, 'has a wrong value'),
                ({'equipment_kind': "bar'bell"}, 'has a wrong value'),
                ({'facets': {'angle': 1}}, 'has a wrong value'),
                ({'film_sha256': 'abc'}, 'has a wrong value')):
            with self.subTest(change):
                before = dict(self.entry)
                self.entry.update(change)
                self.refuses(f'entry 0 {message}')
                self.manifest['entries'][0] = before

    def test_rejects_entries_out_of_order(self):
        self.manifest['entries'].reverse()
        self.refuses('a_press is not in order')

    def test_rejects_an_entry_that_is_there_twice(self):
        self.manifest['entries'].insert(0, self.entry)
        self.refuses('a_press is there twice')

    def test_rejects_a_person_outside_the_still_or_empty(self):
        for person in ([-0.1, 0, 1, 1], [0, 0, 1, 1.1], [0.5, 0, 0.5, 1], [0, 0.6, 1, 0.5],
                       [0, 0, 1], [0, 0, 1, None], [0, 0, 1, float('nan')]):
            with self.subTest(person):
                self.entry['person'] = person
                self.refuses('a_press has no person inside the still')

    def test_rejects_missing_and_other_files(self):
        for name in (STILL, FILM):
            with self.subTest(name):
                content = self.files.pop(name)
                self.refuses(f'{name}: missing')
                self.files[name] = content
        for name in ('films/c_curl.mp4', 'films/.a_press.mp4', 'manifest-old.json', 'work/a.txt'):
            with self.subTest(name):
                self.files[name] = film()
                self.refuses(f'{name}: not in the manifest')
                del self.files[name]

    def test_rejects_a_missing_noise_or_notice(self):
        for name in media.EXTRAS:
            with self.subTest(name):
                content = self.files.pop(name)
                self.refuses(f'{name}: missing')
                self.files[name] = content

    def test_rejects_changed_bytes(self):
        for name, content in ((STILL, still(rights=CREDIT + b'!')),
                              (FILM, film(rights=CREDIT + b'!'))):
            with self.subTest(name):
                before = self.files[name]
                self.files[name] = content
                self.refuses(f'{name}: not the bytes of the manifest')
                self.files[name] = before

    def test_rejects_wrong_stills(self):
        for content, message in (
                (b'\x89PNG synthetic', 'not a WebP'),
                (still()[:-1], 'not a whole WebP'),
                (still(side=640), '640 x 640, not 960 x 960'),
                (still(flags=6), 'animated'),
                (still(extra=chunk(b'ANMF', b'frame')), 'animated'),
                (still(rights=b''), 'no full credit'),
                *((still(rights=CREDIT.replace(part, b'x')), 'no full credit')
                  for part in media.CREDIT)):
            with self.subTest(content):
                self.replace(STILL, content)
                self.refuses(f'{STILL}: {message}')

    def test_rejects_wrong_films(self):
        for content, message in (
                (still(), 'not an MP4'),
                (film()[:-1], 'not a whole MP4'),
                (film(track(), track(kind=b'soun')), '2 tracks, not one'),
                (film(track(kind=b'soun')), 'its track is not a video'),
                (film(track(coding=b'hvc1')), 'not avc1'),
                (film(track(side=640)), '640 x 640, not 960 x 960'),
                (film(track(profile=100)), 'not the Main profile'),
                (film(track(level=40)), 'level above 3.2'),
                (film(rights=b''), 'no full credit'),
                *((film(rights=CREDIT.replace(part, b'x')), 'no full credit')
                  for part in media.CREDIT)):
            with self.subTest(content):
                self.replace(FILM, content)
                self.refuses(f'{FILM}: {message}')

    def test_rejects_any_difference_from_the_catalog(self):
        variant = self.catalog['variants'][0]
        for change, message in (
                ({'key': 'a_pull'}, 'a_press: in the manifest, not in the catalog|'
                                    'a_pull: in the catalog, not in the manifest'),
                ({'revision': 2}, 'a_press: variant_revision differs'),
                ({'equipment_kind': 'cable'}, 'a_press: equipment_kind differs'),
                ({'facets': {'angle': 'flat'}}, 'a_press: facets differs')):
            with self.subTest(message):
                self.catalog['variants'][0] = {**variant, **change}
                self.refuses(message)
        self.catalog['variants'] = self.catalog['variants'][1:]
        self.refuses('a_press: in the manifest, not in the catalog')
        self.catalog['variants'] += [variant, {**variant, 'key': 'c_curl'}]
        self.refuses('c_curl: in the catalog, not in the manifest')
        self.catalog['variants'].pop()
        self.catalog['catalog_revision'] = 'synthetic.2'
        self.refuses('another catalog revision')

    def write_apk(self, files, *others, module=''):
        root = module + 'assets/flutter_assets/assets/exercise_media/'
        with warnings.catch_warnings(), ZipFile(self.apk, 'w') as apk:
            warnings.simplefilter('ignore')  # A name that is there twice.
            for name, content in [*((root + name, body) for name, body in files), *others]:
                apk.writestr(name, content)

    def test_apk_holds_exactly_the_files_of_the_manifest(self):
        good = list(self.files.items())
        self.write_apk(good, ('classes.dex', b'x'))
        self.assertEqual(media.verify_apk(self.apk, self.media), 2)
        without = {name: [item for item in good if item[0] != name] for name in self.files}
        old = ('assets/flutter_assets/assets/exercise_artwork/images/a_press.webp', b'x')
        for files, others, message in (
                (without[FILM], [], f'{FILM}: missing'),
                (without['noise.png'], [], 'noise.png: missing'),
                (good + [('manifest.json', b'{}')], [], 'manifest.json: not in the manifest'),
                (good + [(STILL, b'x')], [], f'{STILL}: there twice'),
                (without[STILL] + [(STILL, b'x')], [], f'{STILL}: not the bytes'),
                (without['NOTICE.md'] + [('NOTICE.md', b'x')], [], 'NOTICE.md: not the bytes'),
                (good, [old], 'exercise_artwork/images/a_press.webp: an earlier picture')):
            with self.subTest(message):
                self.write_apk(files, *others)
                with self.assertRaisesRegex(ValueError, message):
                    media.verify_apk(self.apk, self.media)

    def test_a_bundle_holds_them_in_its_base_module(self):
        good, config = list(self.files.items()), ('BundleConfig.pb', b'x')
        self.write_apk(good, config, module='base/')
        self.assertEqual(media.verify_apk(self.apk, self.media), 2)
        self.write_apk(good, config)
        with self.assertRaisesRegex(ValueError, 'missing'):
            media.verify_apk(self.apk, self.media)


if __name__ == '__main__':
    unittest.main()
