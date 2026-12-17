"""Check the synthetic catalog workout send fixtures.

Run from the repository root:

    python3 -m unittest discover -s tests -p 'test_animus_catalog_workout_upload_fixtures.py'

The bundle in app/test/fixtures/animus_catalog_workout_upload/ was captured over
HTTP from a disposable server loaded with a synthetic catalog manifest. This
checker verifies that every file is the one the manifest lists, that each case
has the request, response and canonical blocks the client tests read, and that
nothing in it is private: no host, URL, address, e-mail, home directory or
private path, no credential, no real catalog digest, ID or label (the bundled
catalog in app/assets/catalog/ is the real one) and no owner data. The two
synthetic catalog bundles in the fixture define the allowed catalog IDs.
"""

import functools
import hashlib
import json
import re
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "app/test/fixtures/animus_catalog_workout_upload"
REAL_CATALOG = ROOT / "app/assets/catalog"

MANIFEST = "manifest.json"
SELECTIONS = "alkion-selections.json"
CAPTURE_FORMAT = "alkion-catalog-workout-send-capture/1"
SELECTIONS_FORMAT = "animus-alkion-fixture-selections"
BUNDLES = {"revision_1": "catalog-revision-1", "revision_2": "catalog-revision-2"}
# The public Alkion main commit whose selections the bundle holds.
PUBLIC_ALKION_COMMIT = "7b62807639b4502d40e5215373da7835d467550c"
# The only hosts the synthetic bundles name.
ALLOWED_HOSTS = {"reference.example"}
CASE_KEYS = {"case", "acceptance", "note", "constructed", "server", "method", "path",
             "status", "response_headers", "request", "response", "canonical"}
HTTP_KEYS = ("method", "path", "status", "response_headers")
CANONICAL_KEYS = {"wire_bytes", "canonical_bytes", "canonical_limit", "prepared"}
SHA256 = re.compile(r"^[0-9a-f]{64}$")
TIMESTAMP = re.compile(r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$")

ID_TOKEN = re.compile(r"(?<![0-9a-f])(?:[0-9a-f]{64}|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-"
                      r"[0-9a-f]{4}-[0-9a-f]{12})(?![0-9a-f])")
COMMIT_TOKEN = re.compile(r"(?<![0-9a-f])[0-9a-f]{40}(?![0-9a-f])")
URL_HOST = re.compile(r"(?i)\b[a-z][a-z0-9+.-]*://([^/\s\"'?#]+)")
DOMAIN = re.compile(r"(?i)\b(?:[a-z0-9-]+\.)+(?:com|net|org|io|dev|app|cloud|example)\b")
PRIVATE = [
    ("home directory", re.compile(r"(?i)/home/|/Users/|/root/|[A-Z]:\\\\Users|~/")),
    ("private path", re.compile(r"(?i)(?:^|[\s\"'(=])/(?:tmp|var|etc|opt|mnt|srv|private|Volumes)/"
                                r"|file://|\.data/|/Documents/"
                                r"|(?-i:\b(?:apps|packages|internal|cmd)/[a-z0-9_.-]+/)")),
    ("e-mail address", re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")),
    ("IPv4 address", re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")),
    ("IPv6 address", re.compile(r"(?i)\b[0-9a-f]{1,4}(?::[0-9a-f]{0,4}){3,7}\b|::1\b")),
    ("private host name", re.compile(r"(?i)\blocalhost\b|\.ts\.net\b|tailscale|tailnet|\.lan\b"
                                     r"|\.local\b|\.internal\b|\.home\.arpa\b")),
    ("credential", re.compile(r"(?i)\bbearer\b|password|secret|-----BEGIN|access_token"
                              r"|refresh_token|id_token")),
    ("capture identity", re.compile(r"synthetic-owner|synthetic-alkion")),
    ("environment variable name", re.compile(r"\b[A-Z][A-Z0-9]*_[A-Z0-9_]*[A-Z0-9]\b")),
    ("server test name", re.compile(r"\bTest[A-Z][A-Za-z0-9_]+")),
]

# The contract the client relies on: status, error and reason per case.
CONTRACT = {
    "05-workout-finish": (200, "", ""),
    "08-workout-unnormalized-finish": (200, "", ""),
    "09-workout-identical-replay": (200, "", ""),
    "10-workout-changed-bytes-operation-reuse": (409, "operation_id_reuse", ""),
    "12-workout-two-setups-two-digests": (200, "", ""),
    "14-workout-first-digest-replay-after-upgrade": (200, "", ""),
    "16-workout-unknown-digest": (422, "unsupported_semantics", "unknown_catalog_revision"),
    "17-workout-variant-revision-mismatch": (400, "malformed_value", "catalog_pin_mismatch"),
    "18-workout-family-mismatch": (400, "malformed_value", "catalog_pin_mismatch"),
    "19-workout-partial-pins": (400, "malformed_value", "catalog_pin_mismatch"),
    "20-workout-muscle-pin-mismatch": (400, "malformed_value", "catalog_pin_mismatch"),
    "21-workout-metric-key-outside-profile": (400, "malformed_value", "measurement_mismatch"),
    "22-workout-metric-unit-outside-profile": (400, "malformed_value", "measurement_mismatch"),
    "23-workout-metric-missing-required": (400, "malformed_value", "measurement_mismatch"),
    "24-workout-metric-invalid-number": (400, "malformed_value", "measurement_mismatch"),
    "25-workout-metric-negative-load": (400, "malformed_value", "measurement_mismatch"),
    "26-workout-metric-zero-repetitions": (400, "malformed_value", "measurement_mismatch"),
    "27-workout-metric-zero-duration": (400, "malformed_value", "measurement_mismatch"),
    "28-workout-metric-non-digit-repetitions": (400, "malformed_value", "measurement_mismatch"),
    "29-workout-metric-required-empty": (400, "malformed_value", "measurement_mismatch"),
    "30-workout-optional-absent-missing-empty-zero-load": (200, "", ""),
    "34-workout-v1-definition": (422, "unsupported_semantics", "definition_not_v2"),
    "35-workout-deleted-definition": (409, "dependency_blocked", ""),
    "36-workout-missing-definition": (403, "forbidden", ""),
    "37-definition-custom-with-pin": (400, "malformed_value", "catalog_pin_mismatch"),
    "38-definition-v1-with-catalog-field": (400, "invalid_request", ""),
    "40-workout-stale-definition-revision": (409, "revision_conflict", ""),
    "41-workout-replay-after-definition-edit": (200, "", ""),
    "42-workout-replay-after-manifest-change": (200, "", ""),
    "43-workout-revision-unknown-to-server": (422, "unsupported_semantics", "unknown_catalog_revision"),
    "45-workout-lost-before-arrival-status": (404, "not_found", ""),
    "48-workout-retry-same-bytes": (200, "", ""),
    "50-workout-wrong-space": (403, "forbidden", ""),
    "51-workout-canonical-budget": (400, "malformed_value", ""),
    "52-workout-wire-budget": (413, "", ""),
    "57-workout-null-start-elapsed": (200, "", ""),
    "58-workout-null-start-replay": (200, "", ""),
}
REPLAYS = ("09-workout-identical-replay", "14-workout-first-digest-replay-after-upgrade",
           "41-workout-replay-after-definition-edit", "42-workout-replay-after-manifest-change",
           "48-workout-retry-same-bytes", "58-workout-null-start-replay")


def _load(path):
    return json.loads(Path(path).read_bytes())


def _walk(value, keys=True):
    """Every string of a JSON value, keys included unless keys is False."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from _walk(item, keys)
    elif isinstance(value, dict):
        for key, item in value.items():
            if keys:
                yield key
            yield from _walk(item, keys)


def _objects(value):
    """Every JSON object nested in value."""
    if isinstance(value, dict):
        yield value
        value = list(value.values())
    if isinstance(value, list):
        for item in value:
            yield from _objects(item)


def _files(root):
    out = {}
    for path in sorted(root.rglob("*")):
        rel = path.relative_to(root).as_posix()
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            out[rel] = None
        elif path.is_file():
            out[rel] = path.read_bytes()
    return out


def _cases(manifest):
    return {case.get("case"): case for case in manifest.get("cases", [])}


def integrity_problems(root):
    """Files against the manifest list, the selections and the two bundles."""
    root = Path(root)
    try:
        manifest = _load(root / MANIFEST)
    except (OSError, ValueError) as error:
        return [f"{MANIFEST}: unreadable ({error})"]
    problems = []
    if manifest.get("format") != CAPTURE_FORMAT:
        problems.append(f"{MANIFEST}: format is not {CAPTURE_FORMAT}")
    files = _files(root)
    listed = {}
    for entry in manifest.get("files", []):
        name = entry.get("file")
        if name in listed:
            problems.append(f"{name}: listed twice")
        listed[name] = entry
        raw = files.get(name)
        if name not in files:
            problems.append(f"{name}: listed but missing")
            continue
        if raw is None:
            problems.append(f"{name}: not a regular file")
            continue
        if len(raw) != entry.get("bytes"):
            problems.append(f"{name}: size {len(raw)} differs from the listed {entry.get('bytes')}")
        if hashlib.sha256(raw).hexdigest() != entry.get("sha256"):
            problems.append(f"{name}: SHA-256 differs from the listed one")
        try:
            json.loads(raw)
        except ValueError:
            problems.append(f"{name}: not JSON")
    for name, raw in files.items():
        if raw is None and name not in listed:
            problems.append(f"{name}: not a regular file")
        elif name != MANIFEST and name not in listed and raw is not None:
            problems.append(f"{name}: present but not listed in the manifest")
    if manifest.get("alkion_selections") != listed.get(SELECTIONS):
        problems.append(f"{MANIFEST}: alkion_selections differs from the file list")
    if manifest.get("alkion_commit") != PUBLIC_ALKION_COMMIT:
        problems.append(f"{MANIFEST}: alkion_commit is not the public Alkion commit {PUBLIC_ALKION_COMMIT}")
    try:
        selections = _load(root / SELECTIONS)
    except (OSError, ValueError):
        return problems + [f"{SELECTIONS}: unreadable"]
    if selections.get("format") != SELECTIONS_FORMAT:
        problems.append(f"{SELECTIONS}: format is not {SELECTIONS_FORMAT}")
    if selections.get("alkion_commit") != manifest.get("alkion_commit"):
        problems.append(f"{SELECTIONS}: alkion_commit differs from the manifest")
    if set(manifest.get("catalog_bundles", {})) != set(BUNDLES) or set(selections.get("bundles", {})) != set(BUNDLES):
        problems.append(f"{MANIFEST}: catalog bundles are not {sorted(BUNDLES)}")
    for name, folder in BUNDLES.items():
        raw = files.get(f"{folder}/catalog.json")
        digest = hashlib.sha256(raw).hexdigest() if raw else None
        if not (digest == manifest.get("catalog_bundles", {}).get(name) == selections.get("bundles", {}).get(name)):
            problems.append(f"{folder}/catalog.json: digest differs from the bundle {name} Alkion read")
    return problems


def structure_problems(root):
    """Each case has the blocks the client tests read, as the manifest describes them."""
    root = Path(root)
    manifest = _load(root / MANIFEST)
    listed = {entry["file"]: entry for entry in manifest.get("files", [])}
    selections = _load(root / SELECTIONS)
    alkion_objects = list(selections.get("selections", {}).values()) + list(selections.get("metrics", {}).values())
    synthetic_ids, synthetic_digests = set(), set(manifest.get("catalog_bundles", {}).values())
    for folder in BUNDLES.values():
        catalog = _load(root / folder / "catalog.json")
        for table in ("families", "variants", "collections"):
            synthetic_ids |= {row["id"] for row in catalog.get(table, [])}
    problems = []
    cases = _cases(manifest)
    if len(cases) != len(manifest.get("cases", [])):
        problems.append(f"{MANIFEST}: case names are not unique")
    for name, case in cases.items():
        where = f"{MANIFEST} case {name}"
        if not set(case) <= CASE_KEYS:
            problems.append(f"{where}: unknown keys {sorted(set(case) - CASE_KEYS)}")
        if not case.get("acceptance") or "response" not in case:
            problems.append(f"{where}: no acceptance labels or no response")
        for part in ("request", "response"):
            if part in case and listed.get(case[part].get("file")) != case[part]:
                problems.append(f"{where}: {part} differs from the file list")
        http = [key in case for key in HTTP_KEYS]
        if any(http) and not all(http):
            problems.append(f"{where}: method, path, status and response headers come together")
        if not any(http):
            if not case.get("constructed") or not case["response"]["file"].endswith(".constructed.json"):
                problems.append(f"{where}: a case without HTTP exchange must be a constructed body")
            continue
        if ("request" in case) != (case["method"] == "POST"):
            problems.append(f"{where}: a request body belongs to a POST and only to one")
        if "/data-spaces/" in case["path"] and not re.match(r"^/v1/data-spaces/\{(?:other-)?space\}/", case["path"]):
            problems.append(f"{where}: path names a data space")
        if ("request" in case) != ("canonical" in case):
            problems.append(f"{where}: a request has a canonical block and only a request")
        canonical = case.get("canonical")
        if canonical is not None:
            if not CANONICAL_KEYS <= set(canonical) <= CANONICAL_KEYS | {"canonical_sha256"}:
                problems.append(f"{where}: canonical block keys {sorted(canonical)}")
            elif canonical["wire_bytes"] != case["request"]["bytes"]:
                problems.append(f"{where}: canonical wire bytes differ from the request size")
            if "canonical_sha256" in canonical:
                if not SHA256.match(str(canonical["canonical_sha256"])):
                    problems.append(f"{where}: canonical hash is not a SHA-256")
            elif canonical.get("prepared") is not False:
                problems.append(f"{where}: a prepared request has no canonical hash")
        if "request" in case:
            body = _load(root / case["request"]["file"])
            if not all(key in body for key in ("operation_id", "semantic_version", "target")):
                problems.append(f"{case['request']['file']}: not a training action")
            draft = body.get("workout", {}).get("draft", {})
            if body.get("semantic_version") == "training-workout-v2" and not case.get("constructed"):
                objects = [s.get("selection") for s in draft.get("selections", [])]
                objects += [m for b in draft.get("blocks", []) for s in b.get("sets", [])
                            for m in s.get("measurements", {}).values()]
                if any(obj not in alkion_objects for obj in objects):
                    problems.append(f"{where}: an object is not Alkion's and the case is not constructed")
        for part in ("request", "response"):
            if part not in case:
                continue
            for obj in _objects(_load(root / case[part]["file"])):
                for key in ("variantId", "familyId"):
                    if obj.get(key) is not None and obj[key] not in synthetic_ids:
                        problems.append(f"{case[part]['file']}: {key} is not in a synthetic bundle")
                if obj.get("bundleDigest") not in (None, *synthetic_digests) and not case.get("constructed"):
                    problems.append(f"{case[part]['file']}: bundleDigest is not a synthetic bundle")
        if name.endswith(("-no-workout", "-no-operation")) and case["status"] != 404:
            problems.append(f"{where}: a refused send stored something")
    for name, (status, error, reason) in CONTRACT.items():
        case = cases.get(name)
        if case is None or case.get("status") != status:
            problems.append(f"{MANIFEST} case {name}: missing or status is not {status}")
            continue
        if error:
            body = _load(root / case["response"]["file"])
            if body.get("error") != error or body.get("reason", "") != reason:
                problems.append(f"{case['response']['file']}: error or reason is not {error} {reason}".rstrip())
    for name in REPLAYS:
        if name in cases and _load(root / cases[name]["response"]["file"]).get("replayed") is not True:
            problems.append(f"{MANIFEST} case {name}: response is not a replay")
    budget, wire = cases.get("51-workout-canonical-budget"), cases.get("52-workout-wire-budget")
    if not budget or not wire or budget["request"]["bytes"] > 1 << 20 \
            or budget["canonical"]["canonical_bytes"] <= budget["canonical"]["canonical_limit"] \
            or wire["request"]["bytes"] <= 1 << 20:
        problems.append(f"{MANIFEST}: budget cases do not exceed the canonical limit and the 1 MiB wire")
    return problems


@functools.lru_cache(maxsize=None)
def real_catalog_identity(catalog_root=REAL_CATALOG):
    """Digests, IDs and labels of the real bundled catalog."""
    values, labels = set(), set()
    for path in sorted(Path(catalog_root).glob("*.json")):
        raw = path.read_bytes()
        values.add(hashlib.sha256(raw).hexdigest())
        values |= set(ID_TOKEN.findall(raw.decode()))
    catalog = _load(Path(catalog_root) / "catalog.json")
    for table in ("families", "variants", "collections"):
        for row in catalog[table]:
            values.add(row["id"])
            labels.add(row["key"].strip().lower())
            labels |= {name.strip().lower() for name in row["names"].values()}
    return frozenset(values), frozenset(labels)


def privacy_problems(root, catalog_root=REAL_CATALOG):
    """No host, address, private path, credential, real catalog identity or owner data."""
    root = Path(root)
    real_values, real_labels = real_catalog_identity(catalog_root)
    problems = []
    if len(real_values) < 1000 or len(real_labels) < 1000:
        problems.append(f"{catalog_root}: real catalog scan list too small")
    for name, raw in _files(root).items():
        if raw is None:
            continue
        text = raw.decode("utf-8", errors="replace")
        for label, pattern in PRIVATE:
            if pattern.search(text):
                problems.append(f"{name}: {label}")
        for host in URL_HOST.findall(text) + DOMAIN.findall(text):
            if host.lower() not in ALLOWED_HOSTS:
                problems.append(f"{name}: host {host!r} outside the synthetic ones")
        if any(commit != PUBLIC_ALKION_COMMIT for commit in COMMIT_TOKEN.findall(text)):
            problems.append(f"{name}: a commit ID that is not the public Alkion commit")
        if not set(ID_TOKEN.findall(text)).isdisjoint(real_values):
            problems.append(f"{name}: a real catalog digest or ID")
        try:
            document = json.loads(raw)
        except ValueError:
            continue
        for value in set(_walk(document)):
            if value.strip().lower() in real_labels:
                problems.append(f"{name}: a real catalog label or key {value!r}")
        if name == MANIFEST or name.startswith(tuple(f"{folder}/" for folder in BUNDLES.values())):
            continue
        # Free text in the cases and selections is the synthetic workout's own.
        for value in set(_walk(document, keys=False)):
            if (" " in value or value != value.lower()) and not value.startswith("Synthetic") \
                    and not TIMESTAMP.match(value):
                problems.append(f"{name}: free text {value[:40]!r} is not synthetic")
    return problems


def _relist(root, name):
    """Record a changed file's size and SHA-256 in the manifest (tests only)."""
    path = Path(root) / MANIFEST
    manifest = _load(path)
    raw = (Path(root) / name).read_bytes()
    entry = {"file": name, "bytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest()}
    manifest["files"] = [entry if f["file"] == name else f for f in manifest["files"]]
    for case in manifest["cases"]:
        for part in ("request", "response"):
            if case.get(part, {}).get("file") == name:
                case[part] = dict(entry)
    path.write_text(json.dumps(manifest, indent=2))


class CatalogWorkoutUploadFixtureTest(unittest.TestCase):
    def test_bundle_matches_its_manifest(self):
        problems = integrity_problems(FIXTURES)
        self.assertEqual(problems, [], "\n".join(problems))
        manifest = _load(FIXTURES / MANIFEST)
        self.assertEqual(len(manifest["cases"]), 86)
        self.assertEqual(len(manifest["files"]) + 1, len(_files(FIXTURES)))

    def test_cases_have_the_blocks_the_client_reads(self):
        problems = structure_problems(FIXTURES)
        self.assertEqual(problems, [], "\n".join(problems))

    def test_bundle_is_synthetic_and_public(self):
        problems = privacy_problems(FIXTURES)
        self.assertEqual(problems, [], "\n".join(problems))


class CheckerCatchesViolationsTest(unittest.TestCase):
    """The checks fail on a temporary copy with one planted violation each."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name) / "bundle"
        shutil.copytree(FIXTURES, self.root)

    def rewrite(self, name, old, new):
        path = self.root / name
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, 1))

    def plant(self, name, value):
        """Add a field to a JSON file and list the new bytes, so only the privacy scan can object."""
        path = self.root / name
        document = _load(path)
        document["planted"] = value
        path.write_text(json.dumps(document))
        _relist(self.root, name)
        self.assertEqual(integrity_problems(self.root), [])

    def test_tampered_file(self):
        self.rewrite("05-workout-finish.request.json", "Synthetic push", "Synthetic pusH")
        problems = integrity_problems(self.root)
        self.assertEqual(problems, ["05-workout-finish.request.json: SHA-256 differs from the listed one"])

    def test_resized_missing_and_unlisted_files(self):
        with open(self.root / "06-workout-read.response.json", "ab") as handle:
            handle.write(b"\n")
        (self.root / "13-workout-two-digests-read.response.json").unlink()
        (self.root / "catalog-revision-1" / "extra.json").write_text("{}")
        problems = "\n".join(integrity_problems(self.root))
        self.assertIn("06-workout-read.response.json: size", problems)
        self.assertIn("13-workout-two-digests-read.response.json: listed but missing", problems)
        self.assertIn("catalog-revision-1/extra.json: present but not listed", problems)

    def test_private_commit_in_provenance(self):
        self.rewrite(SELECTIONS, PUBLIC_ALKION_COMMIT, "0123456789abcdef0123456789abcdef01234567")
        _relist(self.root, SELECTIONS)
        manifest = _load(self.root / MANIFEST)
        manifest["alkion_selections"] = next(f for f in manifest["files"] if f["file"] == SELECTIONS)
        (self.root / MANIFEST).write_text(json.dumps(manifest))
        self.assertIn(f"{SELECTIONS}: alkion_commit differs from the manifest", integrity_problems(self.root))
        self.assertIn(f"{SELECTIONS}: a commit ID that is not the public Alkion commit",
                      privacy_problems(self.root))

    def test_planted_private_path(self):
        self.plant("06-workout-read.response.json", "/" + "home/someone/projects/private/export.json")
        self.assertIn("06-workout-read.response.json: home directory", privacy_problems(self.root))
        self.rewrite(MANIFEST, '"provenance": "', '"provenance": "apps/server/internal/handlers ')
        problems = privacy_problems(self.root)
        self.assertIn(f"{MANIFEST}: private path", problems)

    def test_planted_host_email_and_server_names(self):
        self.plant("04-definition-press-read.response.json", "owner" + "@mail.example.com via https://api.example.net")
        self.rewrite(MANIFEST, '"provenance": "', '"provenance": "TestSomething SOME_ENV=development ')
        problems = "\n".join(privacy_problems(self.root))
        for expected in ("04-definition-press-read.response.json: e-mail address",
                         "host 'api.example.net' outside", f"{MANIFEST}: environment variable name",
                         f"{MANIFEST}: server test name"):
            self.assertIn(expected, problems)

    def test_planted_real_catalog_identity_and_owner_text(self):
        catalog = _load(REAL_CATALOG / "catalog.json")
        variant = catalog["variants"][0]
        self.plant("07-workout-operation-status.response.json",
                   {"variantId": variant["id"], "label": variant["names"]["en"], "note": "Leg day with Anna"})
        problems = "\n".join(privacy_problems(self.root))
        self.assertIn("07-workout-operation-status.response.json: a real catalog digest or ID", problems)
        self.assertIn("a real catalog label or key", problems)
        self.assertIn("free text 'Leg day with Anna' is not synthetic", problems)
        self.assertIn("07-workout-operation-status.response.json: variantId is not in a synthetic bundle",
                      structure_problems(self.root))

    def test_canonical_hash_only_missing_when_never_prepared(self):
        manifest = _load(self.root / MANIFEST)
        cases = _cases(manifest)
        del cases["05-workout-finish"]["canonical"]["canonical_sha256"]
        self.assertFalse(cases["19-workout-partial-pins"]["canonical"]["prepared"])
        self.assertNotIn("canonical_sha256", cases["19-workout-partial-pins"]["canonical"])
        (self.root / MANIFEST).write_text(json.dumps(manifest))
        self.assertEqual(structure_problems(self.root),
                         [f"{MANIFEST} case 05-workout-finish: a prepared request has no canonical hash"])

    def test_request_without_canonical_block(self):
        manifest = _load(self.root / MANIFEST)
        del _cases(manifest)["01-definition-press-create"]["canonical"]
        (self.root / MANIFEST).write_text(json.dumps(manifest))
        self.assertIn(f"{MANIFEST} case 01-definition-press-create: a request has a canonical block and only a request",
                      structure_problems(self.root))


if __name__ == "__main__":
    unittest.main()
