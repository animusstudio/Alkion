#!/usr/bin/env python3
"""Check the exercise stills and films, and write the Dart table of them.

Without an option: assets/exercise_media/ against its manifest, the bundled
catalog and the committed Dart table. With --write, the same checks and then
the table is written. With --apk, the same files inside that APK or app bundle
are checked against the manifest instead.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys
from zipfile import BadZipFile, ZipFile

APP = Path(__file__).resolve().parents[1]
MEDIA = APP / 'assets/exercise_media'
CATALOG = APP / 'assets/catalog/catalog.json'
TABLE = APP / 'lib/catalog/catalog_artwork_data.dart'
APK_ASSETS = 'assets/flutter_assets/assets/'

FORMAT = 'alkion-exercise-media-v1'
FIELDS = {'variant_key', 'variant_revision', 'equipment_kind', 'facets', 'person',
          'still_sha256', 'film_sha256'}
EXTRAS = ('NOTICE.md', 'noise.png')
SIDE = 960
MAIN_PROFILE = 77
MAX_LEVEL = 32
# Every file names its licensor, its license and the source of the muscles,
# whose own license asks for that credit.
CREDIT = (b'psychonaut0', b'CC BY-NC-ND 4.0', b'BodyParts3D', b'CC BY 4.0')
# Everything the Dart table repeats from the manifest is one of these.
NAME = re.compile(r'[a-z0-9]+(_[a-z0-9]+)*')
SHA256 = re.compile(r'[0-9a-f]{64}')


def number(value):
    return type(value) in (int, float)


def read_manifest(content):
    """The checked manifest of these bytes."""
    try:
        manifest = json.loads(content)
    except ValueError as error:
        raise ValueError(f'manifest.json: not JSON ({error})') from error
    if (not isinstance(manifest, dict)
            or manifest.keys() != {'format', 'catalog_revision', 'entries'}
            or manifest['format'] != FORMAT
            or not isinstance(manifest['catalog_revision'], str)
            or not isinstance(manifest['entries'], list)):
        raise ValueError(f'manifest.json: not {FORMAT}')
    previous = ''
    for index, entry in enumerate(manifest['entries']):
        if not isinstance(entry, dict) or entry.keys() != FIELDS:
            raise ValueError(f'manifest.json: entry {index} has other fields')
        key, facets, person = entry['variant_key'], entry['facets'], entry['person']
        if (not isinstance(facets, dict)
                or not all(isinstance(name, str) and NAME.fullmatch(name)
                           for name in (key, entry['equipment_kind'], *facets, *facets.values()))
                or type(entry['variant_revision']) is not int
                or not all(isinstance(entry[name], str) and SHA256.fullmatch(entry[name])
                           for name in ('still_sha256', 'film_sha256'))):
            raise ValueError(f'manifest.json: entry {index} has a wrong value')
        if key == previous:
            raise ValueError(f'manifest.json: {key} is there twice')
        if key < previous:
            raise ValueError(f'manifest.json: {key} is not in order')
        previous = key
        if (not isinstance(person, list) or len(person) != 4 or not all(map(number, person))
                or not (0 <= person[0] < person[2] <= 1 and 0 <= person[1] < person[3] <= 1)):
            raise ValueError(f'manifest.json: {key} has no person inside the still')
    return manifest


def media_files(manifest):
    """The path of every still and film with its SHA-256."""
    files = {}
    for entry in manifest['entries']:
        files[f"stills/{entry['variant_key']}.webp"] = entry['still_sha256']
        files[f"films/{entry['variant_key']}.mp4"] = entry['film_sha256']
    return files


def check_names(names, expected):
    names = Counter(names)
    for name in sorted(names.keys() | expected):
        if name not in names:
            raise ValueError(f'{name}: missing')
        if name not in expected:
            raise ValueError(f'{name}: not in the manifest')
        if names[name] > 1:
            raise ValueError(f'{name}: there twice')


def check_bytes(name, content, expected):
    if hashlib.sha256(content).hexdigest() != expected:
        raise ValueError(f'{name}: not the bytes of the manifest')


def check_catalog(manifest, catalog):
    if manifest['catalog_revision'] != catalog['catalog_revision']:
        raise ValueError('manifest.json: made for another catalog revision')
    entries = {entry['variant_key']: entry for entry in manifest['entries']}
    variants = {variant['key']: variant for variant in catalog['variants']}
    for key in sorted(entries.keys() | variants.keys()):
        if key not in entries:
            raise ValueError(f'{key}: in the catalog, not in the manifest')
        if key not in variants:
            raise ValueError(f'{key}: in the manifest, not in the catalog')
        entry, variant = entries[key], variants[key]
        for field, other in (('variant_revision', 'revision'),
                             ('equipment_kind', 'equipment_kind'), ('facets', 'facets')):
            if entry[field] != variant[other]:
                raise ValueError(f'{key}: {field} differs from the catalog')


def credited(text):
    return all(part in text for part in CREDIT)


def check_still(content):
    """One WebP picture of 960 x 960 with its credit."""
    if content[:4] != b'RIFF' or content[8:12] != b'WEBP':
        raise ValueError('not a WebP')
    chunks, at = {}, 12
    while at < len(content):
        size = int.from_bytes(content[at + 4:at + 8], 'little')
        chunks[content[at:at + 4]] = content[at + 8:at + 8 + size]
        at += 8 + size + size % 2
    if at != len(content):
        raise ValueError('not a whole WebP')
    # The extended header: flags, 3 reserved bytes, width - 1 and height - 1.
    # A WebP without it cannot hold metadata.
    header = chunks.get(b'VP8X', b'')
    if len(header) != 10:
        raise ValueError('no full credit')
    if header[0] & 2 or b'ANIM' in chunks or b'ANMF' in chunks:
        raise ValueError('animated')
    width, height = (int.from_bytes(header[start:start + 3], 'little') + 1 for start in (4, 7))
    if (width, height) != (SIDE, SIDE):
        raise ValueError(f'{width} x {height}, not {SIDE} x {SIDE}')
    if b'VP8 ' not in chunks and b'VP8L' not in chunks:
        raise ValueError('no picture')
    if not any(credited(chunks.get(name, b'')) for name in (b'XMP ', b'EXIF')):
        raise ValueError('no full credit')


def boxes(content):
    """The MP4 boxes of these bytes as (type, body)."""
    found, at = [], 0
    while at < len(content):
        size, start = int.from_bytes(content[at:at + 4], 'big'), 8
        if size == 1:
            size, start = int.from_bytes(content[at + 8:at + 16], 'big'), 16
        elif size == 0:
            size = len(content) - at
        if size < start or at + size > len(content):
            raise ValueError('not a whole MP4')
        found.append((content[at + 4:at + 8], content[at + start:at + size]))
        at += size
    return found


def box(content, *path):
    """The body of the first box at this path, empty when there is none."""
    for name in path:
        # `meta` starts with a version and flags before its boxes.
        content = next((body[4:] if name == b'meta' else body
                        for kind, body in boxes(content) if kind == name), b'')
    return content


def check_film(content):
    """One silent H.264 film of 960 x 960 with its credit."""
    if content[4:8] != b'ftyp':
        raise ValueError('not an MP4')
    movie = box(content, b'moov')
    tracks = [body for kind, body in boxes(movie) if kind == b'trak']
    if len(tracks) != 1:
        raise ValueError(f'{len(tracks)} tracks, not one')
    media = box(tracks[0], b'mdia')
    if box(media, b'hdlr')[8:12] != b'vide':
        raise ValueError('its track is not a video')
    # After version, flags and count: one sample entry per coding.
    codings = boxes(box(media, b'minf', b'stbl', b'stsd')[8:])
    if [kind for kind, _ in codings] != [b'avc1']:
        raise ValueError('not avc1')
    sample = codings[0][1]
    width, height = (int.from_bytes(sample[start:start + 2], 'big') for start in (24, 26))
    if (width, height) != (SIDE, SIDE):
        raise ValueError(f'{width} x {height}, not {SIDE} x {SIDE}')
    config = box(sample[78:], b'avcC')
    if config[1:2] != bytes([MAIN_PROFILE]):
        raise ValueError('not the Main profile')
    if not 0 < int.from_bytes(config[3:4], 'big') <= MAX_LEVEL:
        raise ValueError(f'level above {MAX_LEVEL / 10}')
    if not credited(box(movie, b'udta', b'meta', b'ilst', b'cprt', b'data')):
        raise ValueError('no full credit')


def dart_table(manifest):
    lines = ['// Generated by tool/exercise_media.py --write. Do not edit.',
             "part of 'catalog_artwork.dart';",
             '',
             '// One line for each exercise.',
             '// dart format off',
             'const _artwork = <String, _ArtworkRegistration>{']
    for entry in manifest['entries']:
        key = entry['variant_key']
        facets = ', '.join(f"'{name}': '{value}'" for name, value in entry['facets'].items())
        person = ', '.join(repr(float(value)) for value in entry['person'])
        lines.append(f"  '{key}': _ArtworkRegistration({entry['variant_revision']}, "
                     f"'{entry['equipment_kind']}', {{{facets}}}, "
                     f"CatalogExerciseArtwork('{key}', {person})),")
    return '\n'.join([*lines, '};', ''])


def verify(media=MEDIA, catalog=CATALOG, table=TABLE, write=False):
    """Check the source files and return how many exercises they hold."""
    manifest = read_manifest((media / 'manifest.json').read_bytes())
    check_catalog(manifest, json.loads(catalog.read_bytes()))
    files = media_files(manifest)
    # The whole folder, so that no working file gets into the repository.
    check_names((path.relative_to(media).as_posix()
                 for path in media.rglob('*') if not path.is_dir()),
                {'manifest.json', *EXTRAS, *files})
    for name, expected in files.items():
        content = (media / name).read_bytes()
        check_bytes(name, content, expected)
        try:
            (check_still if name.endswith('.webp') else check_film)(content)
        except ValueError as error:
            raise ValueError(f'{name}: {error}') from error
    expected = dart_table(manifest)
    if write:
        table.write_text(expected, encoding='utf-8')
    elif not table.is_file() or table.read_text(encoding='utf-8') != expected:
        raise ValueError(f'{table.name}: differs from the manifest; run {Path(__file__).name} --write')
    return len(manifest['entries'])


def verify_apk(apk_path, media=MEDIA):
    """Check the files inside an APK or bundle and return how many exercises it holds."""
    manifest = read_manifest((media / 'manifest.json').read_bytes())
    files = media_files(manifest)
    for name in EXTRAS:
        files[name] = hashlib.sha256((media / name).read_bytes()).hexdigest()
    with ZipFile(apk_path) as apk:
        names = apk.namelist()
        # A bundle keeps the files of the APK in its base module.
        assets = ('base/' if 'BundleConfig.pb' in names else '') + APK_ASSETS
        root = assets + 'exercise_media/'
        for name in names:
            if name.startswith(assets + 'exercise_artwork/'):
                raise ValueError(f'{name}: an earlier picture')
        check_names((name[len(root):] for name in names if name.startswith(root)), files.keys())
        for name, expected in files.items():
            check_bytes(name, apk.read(root + name), expected)
    return len(manifest['entries'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--write', action='store_true')
    mode.add_argument('--apk', type=Path)
    args = parser.parse_args()
    try:
        count = verify_apk(args.apk) if args.apk else verify(write=args.write)
    except (ValueError, OSError, BadZipFile) as error:
        sys.exit(f'Exercise media: {error}')
    print(f'Exercise media: {count} stills and {count} films verified')


if __name__ == '__main__':
    main()
