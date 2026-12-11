#!/usr/bin/env python3
"""Import an approved public catalog export into app/assets/catalog.

The export is the `alkion-public-catalog-manifest` 1 bundle: four data files,
their five schemas, LICENSE.txt, NOTICE.md, PROVENANCE.md and manifest.json.
The caller names the approval pair (the manifest's export digest and the
SHA-256 of manifest.json); nothing else is accepted.

Before anything is written, the importer checks:
- the file layout: exactly the 13 export files, regular files only, no
  symlinks, no other files or folders;
- the manifest: format and version, canonical bytes, closed schema, a sorted
  and unique listing, every file's SHA-256 (which also pins its size), the
  export digest and the approval pair;
- the schemas: each shipped copy equals the schema the app embeds
  (lib/catalog/muscle_schema.dart), and every data file validates against it,
  so any key outside the public allowlist is refused;
- keys: no known private-only key and no key naming a percentage anywhere in
  a data file, whatever the schema says;
- free text: no URL, host or e-mail outside a source url, no UUID, long
  hexadecimal run or row-ID-like string in names, labels, titles, notes or
  actions, no percentage or EMG figure in muscle and scope text, no quoted
  passage in notes, no control characters and no scope rationale or
  exclusions; source urls carry no user info, fragment or credential-like
  query parameter;
- lineage and muscle admission rules: the manifest against the files, the
  catalog's internal references and the muscle admission checks, ported from
  the former private contract check, that apply to the public format.
Malformed input (invalid UTF-8 or JSON, unpaired surrogates, nesting too deep
to check) is refused like any other failed check.

The destination is written into a temporary sibling folder and verified again
from disk. It then replaces the destination by rename with rollback: the old
folder is renamed aside, the new one renamed into place, and if that second
rename fails or is interrupted the old folder is renamed back. Only that folder
is replaced, and an existing destination holding anything other than export
files is refused. Removing the set-aside old folder afterwards is best effort.
The known-identifier leak scan is not done here: it runs in the coordination
repository with its private list. The importer reads only local files.

--verify rechecks the destination with the same checks and approval pair.
"""
import argparse
from datetime import date
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tempfile
from urllib.parse import urlsplit

APP = Path(__file__).resolve().parents[1]
DEFAULT_DESTINATION = APP / 'assets' / 'catalog'
EMBEDDED_SCHEMAS = APP / 'lib' / 'catalog' / 'muscle_schema.dart'

MANIFEST_FORMAT, MANIFEST_VERSION = 'alkion-public-catalog-manifest', 1
MANIFEST_FILE = 'manifest.json'
CATALOG_FILE, MUSCLE_FILE = 'catalog.json', 'muscles.json'
SCOPES_FILE, BROWSE_FILE = 'muscle-scopes.json', 'browse.json'
NOTICE_FILES = ('LICENSE.txt', 'NOTICE.md', 'PROVENANCE.md')
SCHEMA_DIR = 'schemas'
# Data file -> its schema, and schema file -> the Dart constant embedding it.
DATA_FILES = {
    BROWSE_FILE: 'browse.schema.json',
    CATALOG_FILE: 'catalog.schema.json',
    SCOPES_FILE: 'muscle-scopes.schema.json',
    MUSCLE_FILE: 'muscles.schema.json',
}
MANIFEST_SCHEMA = 'manifest.schema.json'
EMBEDDED_NAMES = {
    'browse.schema.json': 'publicBrowseSchemaJson',
    'catalog.schema.json': 'publicCatalogSchemaJson',
    'manifest.schema.json': 'publicManifestSchemaJson',
    'muscle-scopes.schema.json': 'publicScopeRegistrySchemaJson',
    'muscles.schema.json': 'publicMuscleSchemaJson',
}
SCHEMA_FILES = tuple(f'{SCHEMA_DIR}/{name}' for name in sorted(EMBEDDED_NAMES))
BUNDLE_FILES = frozenset({MANIFEST_FILE, *DATA_FILES, *NOTICE_FILES, *SCHEMA_FILES})
SHA256 = re.compile(r'[0-9a-f]{64}')

LABEL_TABLES = ('aliases', 'scoped_terms', 'abbreviations')
ROLES = ('primary', 'secondary', 'stabilizer')
NON_STRENGTH = ('stretch_target', 'mobility_target', 'conditioning_participation')
EXECUTION_NAMESPACE = 'alkion-exercises'
EDITORIAL_COUNTS = ('families', 'variants', 'collections', *LABEL_TABLES, 'measurement_profiles',
                    'anatomy_nodes')

# Human-readable strings by file (JSON pointer); every other string is an id,
# a digest, a revision, a citation url or schema vocabulary.
TEXT_FIELDS = {
    CATALOG_FILE: re.compile(r'/(?:families|variants|collections|anatomy_nodes)/[0-9]+/names/[a-z]{2}'
                             r'|/(?:aliases|scoped_terms|abbreviations)/[0-9]+/text'
                             r'|/measurement_profiles/[0-9]+/notes'),
    MUSCLE_FILE: re.compile(r'/(?:anatomy/nodes|semantic_map/regions)/[0-9]+/names/[a-z]{2}'
                            r'|/sources/[0-9]+/title|/claims/[0-9]+/action'),
    SCOPES_FILE: re.compile(r'/scopes/[0-9]+/(?:applicable_actions/[0-9]+|cells/[0-9]+/action)'),
    BROWSE_FILE: re.compile(r'/groups/[0-9]+/(?:names/[a-z]{2}|synonyms/[a-z]{2}/[0-9]+)'),
}
FREE_TEXT = {CATALOG_FILE: re.compile(r'/measurement_profiles/[0-9]+/notes')}
URL_FIELDS = {MUSCLE_FILE: re.compile(r'/sources/[0-9]+/url')}
SCOPE_TEXT_KEYS = ('rationale', 'exclusions')

URL = re.compile(r'(?i)\b[a-z][a-z0-9+.-]*://|\bwww\.|\bmailto:|[^\s@]+@[^\s@]+\.[a-z]{2,}')
HOST = re.compile(r'(?i)\b(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,63}\b')
UUID = re.compile(r'(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')
HEX_RUN = re.compile(r'(?i)[0-9a-f]{16,}')
ROW_ID = re.compile(r'(?i)\b(?:reps_compat1|legacy_local)_|\b[a-z]+[-_:][0-9a-f]{8,}\b')
CONTROL = re.compile('[\x00-\x1f\x7f-\x9f\u2028\u2029]')
# Ported from the coordination repository's export screen (contract C1, R6).
PERCENT = re.compile(r'[0-9]\s*%|%\s*(?:MVC|1RM)|\b[0-9]+(?:\.[0-9]+)?\s*[µu]V\b', re.I)
QUOTED = re.compile(r'"[^"\n]+"|“[^”\n]+”|‘[^’\n]+’|«[^»\n]+»|„[^“”\n]+[“”]'
                    r"|(?<![A-Za-z0-9])'[^'\n]+'(?![A-Za-z0-9])")
# Known private-only field names, ported from the coordination repository's
# export screen (contract C1 drop list). The closed schemas already refuse
# them; this is a second, schema-independent scan of every data file. A key
# containing "percent" is refused too.
FORBIDDEN_KEYS = frozenset('''
locator establishes setup_comparison rationale reasoning_chain limitations confidence_criteria
coverage_note change_rationale human_review reconciliation setup search_log searched_on dispositions
closure_rationale unresolved contradictions omitted_claims next_evidence_needed profile_history
previous_profile evidence_ids source_artifact_sha256 baseline_catalog_sha256 researcher_id
reconciler_id reviewer_id attestation_id declared_by actors legacy_evidence legacy_source_refs
legacy_muscle_profiles muscle_profiles source_refs evidence source_ref_ids source_record_id
review_status mapping_status snapshot source_rights_declaration phase
'''.split())
# Query parameter names that carry credentials, sessions or tracking; a
# citation url needs none of them (the approved sources use plain ids).
URL_SECRET_WORDS = frozenset('''
token secret password passwd pwd auth authorization session sessionid sid sig signature key apikey
credential credentials jwt otp code ticket fbclid gclid
'''.split())
URL_SECRET_PREFIXES = ('utm_', 'x-amz-', 'x-goog-')


class ImportRefused(Exception):
    """The bundle or destination is refused; the message says why."""


def _is_int(value):
    """An integer as the app's Dart reader requires (`is int`): not a bool, not 1.0."""
    return type(value) is int


# ---- canonical bytes and digests -------------------------------------------

def canonical(value):
    """Canonical JSON (contract C1) without the trailing newline."""
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode('utf-8')


def encode(value):
    """Canonical public file bytes: canonical JSON plus one newline."""
    return canonical(value) + b'\n'


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def digest(value):
    """SHA-256 of a value's canonical JSON (the scope, profile and execution digests)."""
    return sha256(canonical(value))


def export_digest(entries):
    """SHA-256 of `sha256sum`-style lines ("<hex>  <path>\\n"), sorted by path."""
    lines = ''.join(f"{e['sha256']}  {e['path']}\n" for e in sorted(entries, key=lambda e: e['path']))
    return sha256(lines.encode('utf-8'))


def decode(data, name):
    """Strict UTF-8 JSON: duplicate keys and non-JSON constants are refused."""
    def pairs(items):
        result = {}
        for key, value in items:
            if key in result:
                raise ImportRefused(f'{name}: duplicate JSON key {key!r}')
            result[key] = value
        return result

    def constant(text):
        raise ImportRefused(f'{name}: non-JSON constant {text}')
    try:
        value = json.loads(data.decode('utf-8'), object_pairs_hook=pairs, parse_constant=constant)
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ImportRefused(f'{name}: invalid JSON ({error})') from None
    except RecursionError:
        raise ImportRefused(f'{name}: JSON nested too deeply') from None
    try:
        # Every later check hashes canonical bytes: refuse here what cannot be encoded.
        canonical(value)
    except UnicodeEncodeError:
        raise ImportRefused(f'{name}: string with an unpaired surrogate') from None
    except RecursionError:
        raise ImportRefused(f'{name}: JSON nested too deeply') from None
    return value


def execution_snapshot(variant):
    """The execution a profile, claim or scope binding names (MUSCLE_V2)."""
    return {'variant_id': variant['id'], 'variant_revision': variant['revision'],
            **{k: variant[k] for k in ('family_id', 'equipment_kind', 'facets', 'measurement_profile')}}


def execution_catalog_sha256(catalog):
    executions = sorted((execution_snapshot(v) for v in catalog['variants']), key=lambda x: x['variant_id'])
    return digest({'namespace': EXECUTION_NAMESPACE, 'executions': executions,
                   'measurement_definitions': sorted(catalog['measurement_profiles'], key=lambda m: m['key'])})


# ---- JSON Schema 2020-12 subset --------------------------------------------

class SchemaError(Exception):
    """A schema uses something this validator does not implement."""


class JsonSchema:
    """Offline validator for the keywords the public schemas use, as the app's
    CatalogJsonSchema: only local references resolve, and any other keyword,
    type, format or regular-expression feature refuses the schema."""
    ANNOTATIONS = frozenset({'$schema', '$id', 'title', 'description'})
    KEYWORDS = frozenset({'$defs', '$ref', 'type', 'const', 'enum', 'anyOf', 'allOf', 'if', 'then', 'else',
                          'properties', 'required', 'additionalProperties', 'minProperties', 'items',
                          'minItems', 'maxItems', 'uniqueItems', 'minLength', 'maxLength', 'pattern',
                          'format', 'minimum'})
    TYPES = {'object': lambda v: isinstance(v, dict), 'array': lambda v: isinstance(v, list),
             'string': lambda v: isinstance(v, str), 'boolean': lambda v: isinstance(v, bool),
             'integer': lambda v: type(v) is int, 'number': lambda v: type(v) in (int, float),
             'null': lambda v: v is None}
    FORMATS = frozenset({'date', 'date-time', 'uri'})

    def __init__(self, root):
        if not isinstance(root, dict):
            raise SchemaError('schema root is not an object')
        self.root = root
        self._patterns = {}
        self._check_schema(root, '#')

    def errors(self, value, limit=50):
        out = []
        self._collect(value, self.root, '', out)
        return out[:limit]

    def _node(self, pointer):
        if not isinstance(pointer, str) or not (pointer == '#' or pointer.startswith('#/')):
            raise SchemaError(f'unsupported reference {pointer!r}')
        node = self.root
        for raw in pointer[2:].split('/') if len(pointer) > 1 else ():
            key = raw.replace('~1', '/').replace('~0', '~')
            if not isinstance(node, dict) or key not in node:
                raise SchemaError(f'unresolved reference {pointer!r}')
            node = node[key]
        if not isinstance(node, (bool, dict)):
            raise SchemaError(f'unsupported reference target {pointer!r}')
        return node

    def _pattern(self, source):
        """ECMA-262 `^...$` patterns: `$` is the end of input, as `\\Z` in Python."""
        if source not in self._patterns:
            out, i, in_class = [], 0, False
            while i < len(source):
                c = source[i]
                if c == '\\':
                    escaped = source[i + 1:i + 2]
                    if escaped not in ('s', 'S', '.', '-', '/', '\\', '[', ']', '(', ')', '{', '}',
                                       '*', '+', '?', '^', '$', '|'):
                        raise SchemaError(f'unsupported pattern escape in {source!r}')
                    out.append(source[i:i + 2])
                    i += 2
                    continue
                if c == '[' and not in_class:
                    in_class = True
                elif c == ']' and in_class:
                    in_class = False
                elif c == '$' and not in_class:
                    c = r'\Z'
                elif c == '(' and source[i + 1:i + 2] == '?':
                    raise SchemaError(f'unsupported pattern group in {source!r}')
                out.append(c)
                i += 1
            self._patterns[source] = re.compile(''.join(out))
        return self._patterns[source]

    def _check_schema(self, node, at):
        if isinstance(node, bool):
            return
        if not isinstance(node, dict):
            raise SchemaError(f'unsupported schema at {at}')
        for key, value in node.items():
            here = f'{at}/{key}'
            if key in self.ANNOTATIONS:
                continue
            if key not in self.KEYWORDS:
                raise SchemaError(f'unsupported keyword {here}')
            ok = True
            if key in ('$defs', 'properties'):
                ok = isinstance(value, dict)
                for child, sub in (value.items() if ok else ()):
                    self._check_schema(sub, f'{here}/{child}')
            elif key in ('items', 'additionalProperties', 'if', 'then', 'else'):
                self._check_schema(value, here)
            elif key in ('anyOf', 'allOf'):
                ok = isinstance(value, list) and bool(value)
                for i, sub in enumerate(value if ok else ()):
                    self._check_schema(sub, f'{here}/{i}')
            elif key == '$ref':
                self._node(value)
            elif key == 'type':
                types = value if isinstance(value, list) else [value]
                ok = bool(types) and all(t in self.TYPES for t in types)
            elif key == 'format':
                ok = value in self.FORMATS
            elif key == 'pattern':
                ok = isinstance(value, str)
                if ok:
                    self._pattern(value)
            elif key == 'required':
                ok = isinstance(value, list) and all(isinstance(k, str) for k in value)
            elif key == 'enum':
                ok = isinstance(value, list)
            elif key == 'uniqueItems':
                ok = isinstance(value, bool)
            elif key == 'minimum':
                ok = type(value) in (int, float)
            elif key in ('minProperties', 'minItems', 'maxItems', 'minLength', 'maxLength'):
                ok = type(value) is int and value >= 0
            if not ok:
                raise SchemaError(f'unsupported keyword value {here}')

    @staticmethod
    def _same(a, b):
        if isinstance(a, (dict, list)) or isinstance(b, (dict, list)):
            return canonical(a) == canonical(b)
        # Same value and same JSON type: 1.0 is not the integer 1, as in the Dart reader.
        return a == b and type(a) is type(b)

    def _accepts(self, value, node):
        out = []
        self._collect(value, node, '', out)
        return not out

    def _collect(self, v, s, path, out):
        where = path or '/'
        if s is True:
            return
        if s is False:
            out.append(f'{where}: not allowed')
            return
        if '$ref' in s:
            self._collect(v, self._node(s['$ref']), path, out)
        if 'const' in s and not self._same(v, s['const']):
            out.append(f'{where}: expected {s["const"]!r}')
        if 'enum' in s and not any(self._same(v, e) for e in s['enum']):
            out.append(f'{where}: value outside the public vocabulary')
        if 'anyOf' in s and not any(self._accepts(v, sub) for sub in s['anyOf']):
            out.append(f'{where}: matches no allowed form')
        for sub in s.get('allOf', ()):
            self._collect(v, sub, path, out)
        if 'if' in s:
            branch = s.get('then') if self._accepts(v, s['if']) else s.get('else')
            if branch is not None:
                self._collect(v, branch, path, out)
        if 'type' in s:
            types = s['type'] if isinstance(s['type'], list) else [s['type']]
            if not any(self.TYPES[t](v) for t in types):
                out.append(f'{where}: expected type {"/".join(types)}')
                return
        if isinstance(v, dict):
            properties = s.get('properties', {})
            additional = s.get('additionalProperties')
            if len(v) < s.get('minProperties', 0):
                out.append(f'{where}: too few keys')
            for key in s.get('required', ()):
                if key not in v:
                    out.append(f'{where}: missing required key {key!r}')
            for key, item in v.items():
                if key in properties:
                    self._collect(item, properties[key], f'{path}/{key}', out)
                elif additional is False:
                    out.append(f'{where}: key {key!r} is outside the public schema')
                elif additional is not None:
                    self._collect(item, additional, f'{path}/{key}', out)
        if isinstance(v, list):
            if not s.get('minItems', 0) <= len(v) <= s.get('maxItems', len(v)):
                out.append(f'{where}: item count outside the schema bounds')
            if s.get('uniqueItems') and len({canonical(x) for x in v}) != len(v):
                out.append(f'{where}: duplicate items')
            if 'items' in s:
                for i, item in enumerate(v):
                    self._collect(item, s['items'], f'{path}/{i}', out)
        if isinstance(v, str):
            if not s.get('minLength', 0) <= len(v) <= s.get('maxLength', len(v)):
                out.append(f'{where}: string length outside the schema bounds')
            if 'pattern' in s and not self._pattern(s['pattern']).search(v):
                out.append(f'{where}: string does not match its pattern')
            if 'format' in s and not self._format(s['format'], v):
                out.append(f'{where}: invalid {s["format"]}')
        if 'minimum' in s and type(v) in (int, float) and v < s['minimum']:
            out.append(f'{where}: below the minimum')

    @staticmethod
    def _format(name, value):
        """date and date-time as the app reads them (a four-digit year, real
        calendar day, UTC `Z` time)."""
        def valid_date(text):
            if not re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}', text):
                return False
            try:
                return date.fromisoformat(text).year > 0
            except ValueError:
                return False
        if name == 'date':
            return valid_date(value)
        if name == 'date-time':
            return (bool(re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z', value))
                    and valid_date(value[:10]) and int(value[11:13]) < 24
                    and int(value[14:16]) < 60 and int(value[17:19]) < 60)
        try:
            return bool(urlsplit(value).scheme)
        except ValueError:
            return False


def embedded_schemas(path=EMBEDDED_SCHEMAS):
    """{schema file name: parsed schema} from the constants the app embeds."""
    try:
        text = Path(path).read_text(encoding='utf-8')
    except OSError as error:
        raise ImportRefused(f'cannot read the embedded schemas: {error}') from None
    found = dict(re.findall(r"const (public\w+SchemaJson) =\s*r'''(.*?)''';", text, re.S))
    schemas = {}
    for name, constant in EMBEDDED_NAMES.items():
        if constant not in found:
            raise ImportRefused(f'embedded schema {constant} not found in {path}')
        schemas[name] = decode(found[constant].encode('utf-8'), constant)
    return schemas


# ---- reading ---------------------------------------------------------------

def read_bundle(directory):
    """{relative path: bytes} of every file below `directory`. Symlinks, special
    files and folders other than `schemas` are refused."""
    root = Path(directory)
    if root.is_symlink() or not root.is_dir():
        raise ImportRefused(f'not a plain directory: {root}')
    files = {}

    def walk(folder, prefix):
        for entry in sorted(os.scandir(folder), key=lambda e: e.name):
            relative = prefix + entry.name
            mode = entry.stat(follow_symlinks=False).st_mode
            if stat.S_ISLNK(mode):
                raise ImportRefused(f'symlink in bundle: {relative}')
            if stat.S_ISDIR(mode):
                if relative != SCHEMA_DIR:
                    raise ImportRefused(f'unexpected folder in bundle: {relative}')
                walk(entry.path, relative + '/')
            elif stat.S_ISREG(mode):
                with open(entry.path, 'rb') as handle:
                    files[relative] = handle.read()
            else:
                raise ImportRefused(f'not a regular file: {relative}')
    walk(root, '')
    return files


# ---- verification ----------------------------------------------------------

def _walk_strings(value, path=''):
    if isinstance(value, dict):
        for key, item in value.items():
            yield from _walk_strings(item, f'{path}/{key}')
    elif isinstance(value, list):
        for i, item in enumerate(value):
            yield from _walk_strings(item, f'{path}/{i}')
    elif isinstance(value, str):
        yield path, value


def _walk_keys(value, path=''):
    if isinstance(value, dict):
        for key, item in value.items():
            yield path or '/', key
            yield from _walk_keys(item, f'{path}/{key}')
    elif isinstance(value, list):
        for i, item in enumerate(value):
            yield from _walk_keys(item, f'{path}/{i}')


def key_errors(name, value):
    """Known private-only keys, or keys naming a percentage, anywhere in a data
    file (scope rationale and exclusions have their own message)."""
    skip = set(SCOPE_TEXT_KEYS) if name == SCOPES_FILE else set()
    return [f'{name}: forbidden key {key!r} at {path}' for path, key in _walk_keys(value)
            if (key in FORBIDDEN_KEYS and key not in skip) or 'percent' in key.lower()]


def url_errors(name, path, text):
    """A citation url carries no user info, fragment or credential-like query."""
    try:
        parts = urlsplit(text)
        parts.port  # noqa: B018 - raises ValueError on a malformed port
    except ValueError:
        return [f'{name}: malformed source url at {path}']
    errors = []
    if '@' in parts.netloc:
        errors.append(f'{name}: user info in source url at {path}')
    if parts.fragment or text.endswith('#'):
        errors.append(f'{name}: fragment in source url at {path}')
    names = [item.split('=', 1)[0] for item in re.split('[&;]', parts.query) if item]
    def words(n):
        # Split camelCase too, so accessToken and apiKey match like access_token.
        return set(re.split('[^a-z0-9]+', re.sub('([a-z0-9])([A-Z])', r'\1_\2', n).lower()))
    if any(n.lower().startswith(URL_SECRET_PREFIXES) or words(n) & URL_SECRET_WORDS for n in names):
        errors.append(f'{name}: credential or tracking query parameter in source url at {path}')
    return errors


def text_errors(name, value):
    """Importer-side free-text screens (contract C1 part A note)."""
    errors = []
    text_fields, free_text, url_fields = TEXT_FIELDS[name], FREE_TEXT.get(name), URL_FIELDS.get(name)
    if name == SCOPES_FILE:
        for i, scope in enumerate(value.get('scopes', ())):
            errors += [f'{name}: scope text {key!r} at /scopes/{i} is not admitted'
                       for key in SCOPE_TEXT_KEYS if isinstance(scope, dict) and key in scope]
    for path, text in _walk_strings(value):
        if CONTROL.search(text):
            errors.append(f'{name}: control character at {path}')
        if url_fields and url_fields.fullmatch(path):
            errors += url_errors(name, path, text)
        elif URL.search(text):
            errors.append(f'{name}: URL or e-mail address outside a source url at {path}')
        if text_fields.fullmatch(path):
            for pattern, what in ((HOST, 'host name'), (UUID, 'UUID'), (HEX_RUN, 'digest-like hex run'),
                                  (ROW_ID, 'row-ID-like string')):
                if pattern.search(text):
                    errors.append(f'{name}: {what} in text at {path}')
        free = bool(free_text and free_text.fullmatch(path))
        if ((name in (MUSCLE_FILE, SCOPES_FILE) or free) and path.rsplit('/', 1)[-1] not in ('url', 'doi')
                and PERCENT.search(text)):
            errors.append(f'{name}: percentage or EMG figure at {path}')
        if free and QUOTED.search(text):
            errors.append(f'{name}: quoted passage at {path}')
    return errors


def _role_valid(row):
    return ((row['kind'] == 'strength' and row['role'] in ROLES)
            or (row['kind'] in NON_STRENGTH and row['role'] is None))


def _unique(rows, key, label, errors):
    index = {}
    for row in rows:
        if row[key] in index:
            errors.append(f'duplicate {label} {row[key]}')
        index[row[key]] = row
    return index


def counts(catalog, muscles, scopes, browse):
    """The manifest counts as the files define them (contract C1)."""
    return {**{k: len(catalog[k]) for k in EDITORIAL_COUNTS},
            'muscle_anatomy_nodes': len(muscles['anatomy']['nodes']),
            'semantic_mappings': len(muscles['semantic_map']['mappings']),
            'profiles': len(muscles['profiles']),
            'relationships': sum(len(p['relationships']) for p in muscles['profiles']),
            'claims': len(muscles['claims']), 'sources': len(muscles['sources']),
            'scopes': len(scopes['scopes']), 'browse_groups': len(browse['groups'])}


def lineage_errors(manifest, files, catalog, muscles, scopes, browse):
    """The manifest against the files, and the files against each other."""
    errors = []

    def require(ok, message):
        if not ok:
            errors.append(message)
    execution = execution_catalog_sha256(catalog)
    binding = muscles['catalog_binding']
    require(manifest['catalog_revision'] == catalog['catalog_revision']
            and manifest['search_revision'] == catalog['search_revision'],
            'manifest catalog or search revision mismatch')
    require(manifest['execution_catalog_sha256'] == execution == binding['execution_catalog_sha256']
            and binding['catalog_revision'] == catalog['catalog_revision'], 'execution catalog digest mismatch')
    muscle_ref = {'namespace': muscles['namespace'], 'revision': muscles['revision'],
                  'sha256': sha256(files[MUSCLE_FILE])}
    require(catalog['muscle_bundle_ref'] == muscle_ref == manifest['muscle_bundle_ref'],
            'catalog muscle bundle pointer mismatch')
    scope_ref = {'revision': scopes['revision'], 'sha256': digest(scopes)}
    require(muscles['scope_registry_ref'] == scope_ref == manifest['scope_registry_ref'],
            'scope registry reference mismatch')
    require(browse['classification_revision'] == manifest['browse_classification_revision'],
            'browse classification revision mismatch')
    require(browse['catalog_revision'] == catalog['catalog_revision']
            and browse['projection_sha256'] == sha256(files[CATALOG_FILE]), 'browse catalog binding mismatch')
    require(browse['source_sha256'] == manifest['source_artifacts']['catalog_sha256'],
            'browse source binding mismatch')
    derived = counts(catalog, muscles, scopes, browse)
    require(manifest['counts'] == derived, 'manifest counts differ from the files')
    for name, status in sorted(manifest['editorial_status'].items()):
        require(status['reviewed'] + status['unreviewed'] == derived[name], f'editorial status total differs: {name}')
    return errors


def catalog_errors(catalog, browse):
    """Catalog references the loader relies on: ids, families, vocabulary,
    measurement profiles, label and collection targets, browse rows."""
    errors = []

    def require(ok, message):
        if not ok:
            errors.append(message)
    ids = set()
    for table in ('families', 'variants', 'collections', *LABEL_TABLES):
        for row in catalog[table]:
            require(row['id'] not in ids, f'duplicate catalog id {row["id"]}')
            ids.add(row['id'])
    families = {r['id'] for r in catalog['families']}
    variants = {r['id']: r for r in catalog['variants']}
    collections = {r['id'] for r in catalog['collections']}
    measurements = _unique(catalog['measurement_profiles'], 'key', 'measurement profile', errors)
    vocabulary = catalog['facet_vocabulary']
    for v in variants.values():
        require(v['family_id'] in families, f'variant without family {v["id"]}')
        require(v['equipment_kind'] in catalog['equipment_kinds'], f'unknown equipment kind {v["id"]}')
        require(v['measurement_profile'] in measurements, f'unknown measurement profile {v["id"]}')
        require(all(value in vocabulary.get(k, ()) for k, value in v['facets'].items()), f'unknown facet {v["id"]}')
    require(families == {v['family_id'] for v in variants.values()}, 'family without variants')
    targets = {'family': families, 'variant': set(variants), 'collection': collections}

    def selector_ok(selector):
        return (set(selector.get('family_ids', ())) <= families
                and set(selector.get('equipment_kinds', ())) <= set(catalog['equipment_kinds'])
                and all(set(values) <= set(vocabulary.get(k, ()))
                        for group in ('facets', 'excluded_facets') for k, values in selector.get(group, {}).items()))
    for row in catalog['collections']:
        require(selector_ok(row['selector']), f'dangling collection selector {row["id"]}')
    for table in LABEL_TABLES:
        for row in catalog[table]:
            require(row['target']['id'] in targets[row['target']['kind']], f'dangling label target {row["id"]}')
            require(selector_ok(row.get('selector', {})), f'dangling label selector {row["id"]}')
    nodes = _unique(catalog['anatomy_nodes'], 'id', 'catalog anatomy node', errors)
    require(all(n['parent_id'] is None or n['parent_id'] in nodes for n in nodes.values()),
            'unknown catalog anatomy parent')
    groups = _unique(browse['groups'], 'key', 'browse group', errors)
    rows = _unique(browse['variants'], 'variant_id', 'browse variant', errors)
    require(set(rows) == set(variants), 'browse must classify every catalog variant')
    for r in rows.values():
        v = variants.get(r['variant_id'])
        require(v is not None and r['variant_revision'] == v['revision'], f'stale browse variant {r["variant_id"]}')
        require(all(groups.get(k, {}).get('kind') == 'muscle' for k in r['target_groups'] + r['secondary_groups'])
                and all(groups.get(k, {}).get('kind') == 'activity' for k in r['activity_groups']),
                f'unknown browse group for {r["variant_id"]}')
    return errors


def muscle_errors(catalog, muscles, scopes):
    """The muscle admission rules, ported from the former private contract
    check, that apply to the public format. Dropped with the private fields:
    claim urls, reasoning chains, confidence criteria, dispositions, closure,
    reconciliation and searches."""
    errors = []

    def require(ok, message):
        if not ok:
            errors.append(message)
    variants = {v['id']: v for v in catalog['variants']}
    executions = {k: digest(execution_snapshot(v)) for k, v in variants.items()}
    anatomy = _unique(muscles['anatomy']['nodes'], 'id', 'muscle anatomy node', errors)
    require(all(n['parent_id'] is None or n['parent_id'] in anatomy for n in anatomy.values()),
            'unknown muscle anatomy parent')
    regions = _unique(muscles['semantic_map']['regions'], 'id', 'semantic-map region', errors)
    mappings = _unique(muscles['semantic_map']['mappings'], 'anatomy_node_id', 'semantic mapping', errors)
    require(set(mappings) <= set(anatomy)
            and all(set(m['render_region_ids']) <= set(regions) for m in mappings.values()),
            'semantic map names unknown anatomy or regions')
    sources = _unique(muscles['sources'], 'id', 'source', errors)
    claims = _unique(muscles['claims'], 'id', 'claim', errors)
    assessments = _unique(muscles['assessments'], 'id', 'assessment', errors)
    for c in claims.values():
        node = anatomy.get(c['anatomy_node_id']) if c['anatomy_node_id'] is not None else None
        require(c['source_id'] in sources, f'unknown claim source {c["id"]}')
        require(c['anatomy_node_id'] is None or (node is not None and c['granularity'] == node['kind']),
                f'unknown claim anatomy or granularity {c["id"]}')
        if c['claim_kind'] == 'anatomy_action':
            require(c['anatomy_node_id'] is not None and all(
                c[k] is None for k in ('variant_id', 'variant_revision', 'execution_sha256', 'kind', 'role')),
                f'general anatomy claim asserts an execution role {c["id"]}')
            continue
        v = variants.get(c['variant_id'])
        require(v is not None and c['variant_revision'] == v['revision']
                and c['execution_sha256'] == executions[v['id']], f'claim execution mismatch {c["id"]}')
        if c['claim_kind'] == 'execution_mechanics':
            require(all(c[k] is None for k in ('anatomy_node_id', 'kind', 'role'))
                    and c['granularity'] == 'movement_only', f'mechanics claim asserts a role {c["id"]}')
        else:
            require(c['anatomy_node_id'] is not None and _role_valid(c), f'invalid relationship claim {c["id"]}')
    registry = {}
    for s in scopes['scopes']:
        key = (s['id'], s['revision'])
        require(key not in registry, f'duplicate scope revision {s["id"]}')
        registry[key] = s
        require(s['anatomy_revision'] == muscles['anatomy']['revision'], f'scope anatomy revision mismatch {s["id"]}')
        _unique(s['cells'], 'id', f'scope cell in {s["id"]}', errors)
        for cell in s['cells']:
            require(cell['anatomy_node_id'] in anatomy and _role_valid(cell)
                    and cell['action'] in s['applicable_actions'], f'invalid scope cell {cell["id"]}')
        for b in s['execution_bindings']:
            v = variants.get(b['variant_id'])
            require(v is not None and b['variant_revision'] == v['revision']
                    and b['execution_sha256'] == executions[v['id']], f'stale scope execution binding {s["id"]}')
    profiles = _unique(muscles['profiles'], 'variant_id', 'muscle profile for variant', errors)
    _unique(muscles['profiles'], 'id', 'muscle profile', errors)
    require(set(profiles) == set(variants), 'every catalog variant needs exactly one muscle profile')
    require(len(assessments) == len(muscles['profiles']), 'assessment and profile counts differ')
    cited_claims, used_scopes = set(), set()
    for p in muscles['profiles']:
        label = f'{p["id"]}@{p["revision"]}'
        v = variants.get(p['variant_id'])
        require(v is not None and p['variant_revision'] == v['revision']
                and p['execution_sha256'] == executions.get(p['variant_id']), f'profile execution mismatch {label}')
        a = assessments.get(p['assessment_id'])
        require(a is not None and a['profile_sha256'] == digest(p)
                and (a['profile_id'], a['profile_revision']) == (p['id'], p['revision'])
                and all(a[k] == p[k] for k in ('variant_id', 'variant_revision', 'execution_sha256', 'scope_ref'))
                and a['catalog_revision'] == catalog['catalog_revision']
                and a['execution_catalog_sha256'] == muscles['catalog_binding']['execution_catalog_sha256']
                and a['anatomy_revision'] == muscles['anatomy']['revision'],
                f'invalid muscle profile assessment binding {label}')
        key = (p['scope_ref']['id'], p['scope_ref']['revision'])
        scope = registry.get(key)
        used_scopes.add(key)
        require(scope is not None and p['scope_ref']['sha256'] == digest(scope), f'untrusted profile scope {label}')
        relations = p['relationships']
        require(bool(relations) == (p['coverage'] != 'unknown'), f'coverage does not match relationships {label}')
        require(a is None or a['assessment_status'] == 'assessed' or (p['coverage'] == 'unknown' and not relations),
                f'pending assessment asserts coverage {label}')
        if scope is None:
            continue
        binding = {k: p[k] for k in ('variant_id', 'variant_revision', 'execution_sha256')}
        require(binding in scope['execution_bindings'], f'scope does not bind the execution {label}')
        cells = {c['id']: c for c in scope['cells']}
        require(len({r['id'] for r in relations}) == len({r['cell_id'] for r in relations}) == len(relations),
                f'duplicate relationship or scope cell {label}')
        for r in relations:
            cell = cells.get(r['cell_id'])
            if cell is None or any(r[k] != cell[k] for k in ('anatomy_node_id', 'kind', 'role')) or not _role_valid(r):
                errors.append(f'relationship outside declared scope {label}:{r["id"]}')
                continue
            linked = [claims[i] for i in r['claim_ids'] if i in claims]
            cited_claims.update(r['claim_ids'])
            require(len(linked) == len(r['claim_ids']), f'unknown relationship claim {label}:{r["id"]}')
            require(all(c['access_result'] == 'accessible' and c['support_status'] == 'supports'
                        and sources.get(c['source_id'], {}).get('publication_status') == 'current' for c in linked),
                    f'unavailable relationship evidence {label}:{r["id"]}')
            target = [c for c in linked if c['claim_kind'] != 'anatomy_action']
            require(all(c[k] == p[k] for c in target for k in ('variant_id', 'variant_revision', 'execution_sha256')),
                    f'claim bound to another execution {label}:{r["id"]}')
            if r['evidence_basis'] == 'direct':
                require(any(c['claim_kind'] == 'execution_relationship' and c['exact_setup_match']
                            and all(c[k] == r[k] for k in ('anatomy_node_id', 'kind', 'role'))
                            and c['action'] == cell['action'] for c in target),
                        f'missing direct relationship evidence {label}:{r["id"]}')
            else:
                require(any(c['claim_kind'] == 'execution_mechanics' and c['action'] == cell['action'] for c in target)
                        and any(c['claim_kind'] == 'anatomy_action' and c['anatomy_node_id'] == r['anatomy_node_id']
                                and c['action'] == cell['action'] for c in linked),
                        f'missing inference evidence {label}:{r["id"]}')
    require(set(claims) == cited_claims, 'claims not referenced by any relationship')
    require(set(sources) == {c['source_id'] for c in claims.values()}, 'sources not referenced by any claim')
    require(set(registry) == used_scopes, 'scopes not referenced by any profile')
    return errors


def bundle_errors(files, *, expected_export_digest, expected_manifest_sha256, schemas=None):
    """Every reason to refuse `files` ({relative path: bytes}); empty when admitted."""
    errors = [f'extra file: {p}' for p in sorted(set(files) - BUNDLE_FILES)]
    errors += [f'missing file: {p}' for p in sorted(BUNDLE_FILES - set(files))]
    if errors:
        return errors
    schemas = embedded_schemas() if schemas is None else schemas
    try:
        validators = {name: JsonSchema(value) for name, value in schemas.items()}
    except SchemaError as error:
        return [f'embedded schema: {error}']

    # Manifest, file digests, export digest and the approval pair.
    raw = files[MANIFEST_FILE]
    try:
        manifest = decode(raw, MANIFEST_FILE)
    except ImportRefused as error:
        return [str(error)]
    if (not isinstance(manifest, dict) or manifest.get('format') != MANIFEST_FORMAT
            or not _is_int(manifest.get('schema_version')) or manifest['schema_version'] != MANIFEST_VERSION):
        return ['unknown manifest format or version']
    if encode(manifest) != raw:
        errors.append('manifest.json is not canonical JSON')
    shape = validators[MANIFEST_SCHEMA].errors(manifest)
    if shape:
        return errors + [f'{MANIFEST_FILE} {e}' for e in shape]
    listed = [e['path'] for e in manifest['files']]
    if listed != sorted(listed) or len(listed) != len(set(listed)):
        errors.append('manifest files must be unique and path-sorted')
    if set(listed) != BUNDLE_FILES - {MANIFEST_FILE}:
        errors.append('manifest does not list exactly the export files')
    for entry in manifest['files']:
        if entry['path'] in files and sha256(files[entry['path']]) != entry['sha256']:
            errors.append(f'digest mismatch: {entry["path"]}')
    if export_digest(manifest['files']) != manifest['export_digest']:
        errors.append('export digest mismatch')
    if manifest['export_digest'] != expected_export_digest:
        errors.append(f'export digest {manifest["export_digest"]} is not the approved {expected_export_digest}')
    if sha256(raw) != expected_manifest_sha256:
        errors.append(f'manifest SHA-256 {sha256(raw)} is not the approved {expected_manifest_sha256}')
    if errors:
        return errors

    # Schema copies, notices and data files.
    for path in SCHEMA_FILES:
        try:
            copy = decode(files[path], path)
        except ImportRefused as error:
            errors.append(str(error))
            continue
        if canonical(copy) != canonical(schemas[path.split('/', 1)[1]]):
            errors.append(f'schema copy differs from the schema the app embeds: {path}')
    for path in NOTICE_FILES:
        try:
            text = files[path].decode('utf-8')
        except UnicodeDecodeError:
            text = None
        if not text or not text.strip():
            errors.append(f'{path}: empty or not UTF-8 text')
    data = {}
    for name, schema_name in DATA_FILES.items():
        try:
            value = decode(files[name], name)
        except ImportRefused as error:
            errors.append(str(error))
            continue
        if encode(value) != files[name]:
            errors.append(f'{name}: not canonical JSON')
        errors += key_errors(name, value)
        shape = validators[schema_name].errors(value)
        errors += [f'{name} {e}' for e in shape]
        if not shape:
            errors += text_errors(name, value)
            data[name] = value
    if errors:
        return errors
    catalog, muscles, scopes, browse = data[CATALOG_FILE], data[MUSCLE_FILE], data[SCOPES_FILE], data[BROWSE_FILE]
    errors += lineage_errors(manifest, files, catalog, muscles, scopes, browse)
    errors += catalog_errors(catalog, browse)
    errors += muscle_errors(catalog, muscles, scopes)
    return errors


def report(files):
    manifest = json.loads(files[MANIFEST_FILE])
    return {'export_digest': manifest['export_digest'], 'manifest_sha256': sha256(files[MANIFEST_FILE]),
            'files': {path: len(files[path]) for path in sorted(files)}, 'counts': manifest['counts']}


def verify(directory, pair, *, schemas=None):
    """Read and check `directory`; returns its files or raises ImportRefused."""
    files = read_bundle(directory)
    try:
        errors = bundle_errors(files, expected_export_digest=pair[0], expected_manifest_sha256=pair[1],
                               schemas=schemas)
    except RecursionError:
        raise ImportRefused('bundle nested too deeply to check') from None
    except UnicodeError:
        raise ImportRefused('bundle holds text that cannot be encoded as UTF-8') from None
    if errors:
        raise ImportRefused('; '.join(errors[:50]))
    return files


# ---- writing ---------------------------------------------------------------

def _overlaps(a, b):
    a, b = Path(a).resolve(), Path(b).resolve()
    return a == b or a.is_relative_to(b) or b.is_relative_to(a)


def _warn(message):
    print(f'import_public_catalog: warning: {message}', file=sys.stderr)


def _discard(folder):
    """Best-effort removal of a set-aside folder; a failure only warns."""
    shutil.rmtree(folder, ignore_errors=True)
    if os.path.lexists(folder):
        _warn(f'could not remove {folder}; delete it by hand')


def _roll_back(destination, retired):
    """Undo an unfinished swap: if the destination was renamed aside and the
    new folder is not in its place, rename the old folder back."""
    if retired is None or not os.path.lexists(retired):
        return
    if os.path.lexists(destination):
        # The swap never started (retired is the empty placeholder) or completed.
        _discard(retired)
        return
    try:
        os.rename(retired, destination)
    except OSError as error:
        _warn(f'could not restore the previous {destination.name} ({error}); it is kept at {retired}')


def install(files, destination, pair, *, schemas=None):
    """Write `files` into a temporary sibling of `destination`, verify it from
    disk and swap it into place by rename with rollback, replacing only
    `destination`."""
    if not isinstance(files, dict) or set(files) != BUNDLE_FILES:
        raise ImportRefused('install takes exactly the export files')
    for path, data in files.items():
        parts = path.split('/')
        if (not isinstance(data, bytes) or path.startswith('/') or '\\' in path
                or any(part in ('', '.', '..') for part in parts)):
            raise ImportRefused(f'unsafe bundle path or content: {path!r}')
    destination = Path(destination)
    parent = destination.parent
    if destination.is_symlink():
        raise ImportRefused(f'destination is a symlink: {destination}')
    if not parent.is_dir():
        raise ImportRefused(f'destination parent does not exist: {parent}')
    if destination.exists():
        if not destination.is_dir():
            raise ImportRefused(f'destination is not a directory: {destination}')
        stray = sorted(set(read_bundle(destination)) - BUNDLE_FILES)
        if stray:
            raise ImportRefused(f'destination holds files outside the export: {", ".join(stray)}')
    staging = Path(tempfile.mkdtemp(prefix=f'.{destination.name}.import-', dir=parent))
    retired = None
    try:
        os.chmod(staging, 0o755)
        for path in sorted(files):
            target = staging / path
            target.parent.mkdir(mode=0o755, exist_ok=True)
            with open(target, 'xb') as handle:
                handle.write(files[path])
                handle.flush()
                os.fsync(handle.fileno())
            os.chmod(target, 0o644)
        if read_bundle(staging) != files:
            raise ImportRefused('staged files differ from the verified bundle')
        verify(staging, pair, schemas=schemas)
        if destination.exists():
            retired = Path(tempfile.mkdtemp(prefix=f'.{destination.name}.replaced-', dir=parent))
            os.rename(destination, retired)
        os.rename(staging, destination)
    except BaseException:
        # Also on KeyboardInterrupt: never leave the destination missing.
        _roll_back(destination, retired)
        shutil.rmtree(staging, ignore_errors=True)
        raise
    if retired is not None:
        _discard(retired)
    return destination


def import_bundle(source, destination, pair, *, schemas=None):
    if _overlaps(source, destination):
        raise ImportRefused('source and destination overlap')
    files = verify(source, pair, schemas=schemas)
    install(files, destination, pair, schemas=schemas)
    return files


# ---- command line ----------------------------------------------------------

def _digest_argument(value):
    if not SHA256.fullmatch(value):
        raise argparse.ArgumentTypeError('expected 64 lowercase hexadecimal characters')
    return value


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--source', type=Path, help='approved export folder to import')
    mode.add_argument('--verify', action='store_true', help='recheck the destination instead of importing')
    parser.add_argument('--expect-export-digest', required=True, type=_digest_argument,
                        help='approved manifest export_digest')
    parser.add_argument('--expect-manifest-sha256', required=True, type=_digest_argument,
                        help='approved SHA-256 of manifest.json')
    parser.add_argument('--destination', type=Path, default=DEFAULT_DESTINATION,
                        help='bundle folder (default: app/assets/catalog)')
    args = parser.parse_args(argv)
    pair = (args.expect_export_digest, args.expect_manifest_sha256)
    try:
        if args.verify:
            files = verify(args.destination, pair)
        else:
            files = import_bundle(args.source, args.destination, pair)
    except ImportRefused as error:
        print(json.dumps({'status': 'FAIL', 'errors': str(error).split('; ')}, indent=2, ensure_ascii=False))
        return 1
    print(json.dumps({'status': 'PASS', 'mode': 'verify' if args.verify else 'import', **report(files)},
                     indent=2, ensure_ascii=False))
    return 0


if __name__ == '__main__':
    sys.exit(main())
