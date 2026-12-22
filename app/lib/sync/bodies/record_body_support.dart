// Pure Dart: no Flutter import (sync engine plan E1). Shared by the record
// body formats of task C4: exercises, splits and workouts.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../catalog/catalog_bundle.dart' show CatalogBundle;
import '../../data/catalog_execution_repository.dart'
    show catalogLocalId, catalogMusclePinRows, insertCatalogPinRows;
import '../../data/exercise_repository.dart'
    show domainUuid, projectionFields, putDomain;
import '../../data/session_writer.dart' show putWorkoutSet;
import '../../domain/catalog_execution.dart';
import '../../domain/evidence.dart' show OperationInstant, localBytes;
import '../../domain/local_action.dart';
import '../../store/local_store.dart';
import '../../store/schema.dart' show supersetsColumns;
import '../engine/body_format.dart';
import '../engine/canonical_json.dart';
import '../engine/sync_storage.dart' show LocalRevision;

/// Local data a body cannot carry (a value outside the protocol's shape, or
/// a stored column the body has no member for). [SyncBodyFormat.read]
/// throws it, so the record stays on the phone and the engine marks it as
/// unreadable; nothing is dropped silently.
final class UnsendableRecord implements Exception {
  const UnsendableRecord(this.reason);
  final String reason;
  @override
  String toString() => 'The record cannot travel: $reason';
}

/// A refusal found while parsing a body; caught at `check` and `apply`.
final class BodyRefusal implements Exception {
  const BodyRefusal(this.refusal);
  final SyncApplyRefused refusal;
}

Never malformedBody() => throw const BodyRefusal(SyncApplyRefused.malformed());
Never unknownBodyMembers() =>
    throw const BodyRefusal(SyncApplyRefused.unknownMembers());
Never unknownBodyVersion() =>
    throw const BodyRefusal(SyncApplyRefused.unknownVersion());

/// Runs [parse], turning a [BodyRefusal] into its refusal and any other
/// parse failure into `malformed`.
SyncApplyRefused? refusalOf(void Function() parse) {
  try {
    parse();
    return null;
  } on BodyRefusal catch (refusal) {
    return refusal.refusal;
  } on Object {
    return const SyncApplyRefused.malformed();
  }
}

// ------------------------------------------------------------ strict parse

final _wireIdPattern = RegExp(r'^[A-Za-z0-9._~-]{1,64}$');
final _calendarDay = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
final offsetInstantPattern = RegExp(
  r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$',
);

/// The body object [value], whose members must all be in [known] and
/// include [required]. An unknown member refuses the whole body (protocol
/// 7.8); a missing or mistyped one makes it malformed.
Map<String, Object?> bodyObject(
  Object? value,
  Set<String> known, {
  Set<String> required = const {},
}) {
  if (value is! Map) malformedBody();
  final object = <String, Object?>{};
  for (final MapEntry(:key, :value) in value.entries) {
    if (key is! String) malformedBody();
    object[key] = value;
  }
  if (!object.keys.every(known.contains)) unknownBodyMembers();
  if (!required.every(object.containsKey)) malformedBody();
  return object;
}

/// The `format` and `version` of a body or an app object: [format] must
/// match, and a version other than one of [versions] is unknown.
void bodyEnvelope(
  Map<String, Object?> object,
  String format,
  Set<int> versions,
) {
  if (object['format'] != format || object['version'] is! int) {
    malformedBody();
  }
  if (!versions.contains(object['version'])) unknownBodyVersion();
}

String? bodyText(Object? value, {int? max, bool nullable = true, int min = 0}) {
  if (value == null && nullable) return null;
  if (value is! String || value.length < min) malformedBody();
  if (max != null && value.length > max) malformedBody();
  return value;
}

int? bodyInt(Object? value, {bool nullable = true, int? min, int? max}) {
  if (value == null && nullable) return null;
  if (value is! int) malformedBody();
  if ((min != null && value < min) || (max != null && value > max)) {
    malformedBody();
  }
  return value;
}

bool? bodyBool(Object? value, {bool nullable = false}) {
  if (value == null && nullable) return null;
  if (value is! bool) malformedBody();
  return value;
}

String bodyWireId(Object? value) {
  if (value is! String || !_wireIdPattern.hasMatch(value)) malformedBody();
  return value;
}

String? bodyWireIdOrNull(Object? value) =>
    value == null ? null : bodyWireId(value);

String bodyCalendarDay(Object? value) {
  if (value is! String || !_calendarDay.hasMatch(value)) malformedBody();
  return value;
}

String? bodyInstantOrNull(Object? value) {
  if (value == null) return null;
  if (value is! String || !offsetInstantPattern.hasMatch(value)) {
    malformedBody();
  }
  return value;
}

/// A recorded time: text of at most 64 characters, or null.
String? bodyRecordedTime(Object? value) => bodyText(value, max: 64);

/// The entries of [list] in the order of their `id`s: the form in which a
/// list without an `order` part is compared (protocol 6.2). Null when
/// [list] is not a list of objects with distinct text IDs.
List<Object?>? entriesById(Object? list) {
  if (list is! List) return null;
  final byId = <String, Object?>{};
  for (final entry in list) {
    final id = entry is Map ? entry['id'] : null;
    if (id is! String || byId.containsKey(id)) return null;
    byId[id] = entry;
  }
  return [for (final id in byId.keys.toList()..sort()) byId[id]];
}

List<Object?> bodyList(Object? value) {
  if (value is! List) malformedBody();
  return value;
}

/// An app object the server keeps unchanged (`opaqueObject`): a JSON object
/// with a text `format` and a whole `version` of at least 1.
Map<String, Object?> bodyOpaque(Object? value) {
  if (value is! Map || value.keys.any((k) => k is! String)) malformedBody();
  final object = Map<String, Object?>.from(value);
  if (object['format'] is! String ||
      (object['format'] as String).isEmpty ||
      object['version'] is! int ||
      (object['version'] as int) < 1) {
    malformedBody();
  }
  return object;
}

// ----------------------------------------------- the app's own objects

const _profileMembers = {
  'format',
  'version',
  'key',
  'requiredMetrics',
  'optionalMetrics',
  'progressionPolicy',
};

/// A measurement profile (`alkion-catalog-measurement-profile`), checked as
/// the app reads it.
CatalogMeasurementProfileEvidence bodyMeasurementProfile(Object? value) {
  final object = bodyObject(value, _profileMembers, required: _profileMembers);
  bodyEnvelope(object, 'alkion-catalog-measurement-profile', const {1});
  try {
    return CatalogMeasurementProfileEvidence.fromJson(object);
  } on Object {
    malformedBody();
  }
}

/// An execution definition (`alkion-execution-definition`).
Map<String, Object?> bodyDefinition(Object? value) {
  const members = {
    'format',
    'version',
    'profile',
    'displayLabel',
    'personalGroups',
  };
  final object = bodyObject(value, members, required: members);
  bodyEnvelope(object, 'alkion-execution-definition', const {1});
  bodyMeasurementProfile(object['profile']);
  try {
    CatalogExecutionDefinition.fromJson(object);
  } on Object {
    malformedBody();
  }
  return object;
}

const _selectionMembers = {
  'format',
  'version',
  'musclePinNamespace',
  'musclePinDigest',
  'executionSha256',
  'exerciseId',
  'contextId',
  'contextRevision',
  'bindingId',
  'bindingRevision',
  'familyId',
  'variantId',
  'variantRevision',
  'bundleDigest',
  'catalogNamespace',
  'labelPolicy',
  'displayLabel',
  'contextLabel',
  'profile',
  'resistanceSource',
  'loadConvention',
};

/// A catalog selection as it travels (protocol 7.7): wire IDs, checked only
/// against itself. A catalog selection's exercise ID is the one its
/// namespace and variant derive; its binding is `binding` or null.
CatalogSelectionEvidence bodyWireSelection(Object? value) {
  final object = bodyObject(value, _selectionMembers);
  bodyEnvelope(object, 'alkion-catalog-selection', const {1, 2});
  bodyMeasurementProfile(object['profile']);
  final CatalogSelectionEvidence selection;
  try {
    selection = CatalogSelectionEvidence.fromJson(object);
  } on Object {
    malformedBody();
  }
  bodyWireId(selection.exerciseId);
  bodyWireId(selection.contextId);
  if (selection.bindingId != null && selection.bindingId != 'binding') {
    malformedBody();
  }
  if (selection.variantId != null &&
      selection.exerciseId !=
          catalogExerciseWireId(
            selection.catalogNamespace,
            selection.variantId!,
          )) {
    malformedBody();
  }
  // The selection must keep its exact members when read back.
  if (canonicalJson(selection.toJson()) != canonicalJson(object)) {
    malformedBody();
  }
  return selection;
}

const _metricMembers = {'state', 'raw', 'unit'};
const syncMetricNames = {
  'reported_load',
  'repetitions',
  'duration',
  'distance',
};
const _metricUnits = {'kg', 'lb', 'count', 's', 'm'};

/// One measured value exactly as entered (`metric`).
CatalogMetricEvidence bodyMetric(Object? value) {
  final object = bodyObject(value, _metricMembers, required: _metricMembers);
  if (object['raw'] != null && object['raw'] is! String) malformedBody();
  if (!_metricUnits.contains(object['unit'])) malformedBody();
  try {
    return CatalogMetricEvidence.fromJson(object);
  } on Object {
    malformedBody();
  }
}

/// Measured values by metric name; a name the protocol does not list is a
/// member this app does not know.
Map<String, CatalogMetricEvidence> bodyMetrics(Object? value) {
  final object = bodyObject(value, syncMetricNames);
  return {
    for (final MapEntry(:key, :value) in object.entries) key: bodyMetric(value),
  };
}

/// The `drops` of a workout set, each its values by metric; none when the
/// member is missing, null or empty. An entry with a member this app does
/// not know refuses the body, as anywhere in it.
List<Map<String, CatalogMetricEvidence>> bodyDrops(Object? value) {
  if (value == null) return const [];
  final drops = bodyList(value);
  if (drops.length > maxCatalogDrops) malformedBody();
  return [
    for (final drop in drops)
      bodyMetrics(
        bodyObject(
          drop,
          const {'measurements'},
          required: const {'measurements'},
        )['measurements'],
      ),
  ];
}

/// The `superset_id` of a split item or a workout set; null when it is
/// missing, null or empty. Any other text is kept, whether or not it forms a
/// superset.
String? bodySupersetId(Object? value) {
  final id = bodyText(value, max: 64);
  return id == null || id.isEmpty ? null : id;
}

/// The stored superset ID as `superset_id`, or null when the body leaves the
/// member out.
String? sendableSupersetId(Object? value) {
  final id = sendableText(value, 'superset_id', max: 64);
  return id == null || id.isEmpty ? null : id;
}

/// [values] of the columns [supersetsColumns] for a row a body writes over
/// [stored]. A null is named only to clear a value the row holds, so a row
/// that uses none of them is written as before they existed.
Map<String, Object?> supersetsFields(
  Map<String, dynamic>? stored,
  Map<String, Object?> values,
) => {
  for (final MapEntry(key: column, :value) in values.entries)
    if (value != null || stored?[column] != null) column: value,
};

/// [entry], an item or a set of a body, for comparing: without a
/// `superset_id` that holds nothing, which means the same as none.
Map<String, Object?> comparableEntry(Map<Object?, Object?> entry) => {
  for (final MapEntry(:key, :value) in entry.entries)
    if (key != 'superset_id' || (value != null && value != ''))
      key as String: value,
};

/// Catalog targets (`alkion-catalog-targets`), checked against [selection].
Map<String, Object?> bodyCatalogTargets(
  Object? value,
  CatalogSelectionEvidence selection,
) {
  const members = {'format', 'version', 'metrics'};
  final object = bodyObject(value, members, required: members);
  bodyEnvelope(object, 'alkion-catalog-targets', const {1});
  final metrics = bodyMetrics(object['metrics']);
  try {
    CatalogSetEvidence(selection: selection, metrics: metrics);
  } on Object {
    malformedBody();
  }
  return object;
}

/// Whether [evidence] can travel as `measurements` and `drops`.
bool setExpressible(CatalogSetEvidence evidence) =>
    metricsExpressible(evidence.metrics) &&
    evidence.drops.every(metricsExpressible);

/// Whether [metrics] can travel as `measurements`: every name and unit the
/// protocol lists, and a raw value that is text or null.
bool metricsExpressible(Map<String, CatalogMetricEvidence> metrics) =>
    metrics.entries.every(
      (e) =>
          syncMetricNames.contains(e.key) &&
          _metricUnits.contains(e.value.unit) &&
          (e.value.raw == null || e.value.raw is String),
    );

// ------------------------------------------------------------- wire IDs

final _derived = <String, String>{};

/// The derived wire ID of the catalog exercise [variant] in [namespace]
/// (protocol 6.7).
String catalogExerciseWireId(String namespace, String variant) =>
    _derived['$namespace:$variant'] ??= derivedSyncWireId(
      'exercise:$namespace:$variant',
    );

/// The local IDs a profile gives catalog records, and the translation of
/// tracking contexts and selections between local and wire IDs. Local IDs
/// of catalog records are the catalog repository's ([catalogLocalId]); a
/// custom exercise's and a user-made context's local ID is its wire ID.
final class CatalogLocalIds {
  const CatalogLocalIds(this.profileId);
  final String profileId;

  String exercise(String namespace, String variant) =>
      catalogLocalId(profileId, 'exercise:$namespace:$variant');
  String binding(String namespace, String variant) =>
      catalogLocalId(profileId, 'binding:$namespace:$variant');
  String defaultContext(String exercise) =>
      catalogLocalId(profileId, 'context:$exercise:default');

  /// The wire ID of the local context [context] of the local exercise
  /// [exercise]: `default` for its default context, otherwise its own.
  String? contextToWire(String exercise, String? context) =>
      context != null && context == defaultContext(exercise)
      ? 'default'
      : context;

  String? contextToLocal(String exercise, String? context) =>
      context == 'default' ? defaultContext(exercise) : context;

  /// A stored selection as it travels: its exercise, context and binding by
  /// wire ID; every other member, labels included, as stored.
  Map<String, Object?> selectionToWire(CatalogSelectionEvidence selection) {
    final variant = selection.variantId;
    return {
      ...selection.toJson(),
      'exerciseId': variant == null
          ? selection.exerciseId
          : catalogExerciseWireId(selection.catalogNamespace, variant),
      'contextId': contextToWire(selection.exerciseId, selection.contextId),
      'bindingId': selection.bindingId == null ? null : 'binding',
    };
  }

  /// A travelling selection (already checked by [bodyWireSelection]) with
  /// this profile's local IDs: derived from the selection itself, never
  /// looked up.
  CatalogSelectionEvidence selectionToLocal(CatalogSelectionEvidence wire) {
    final variant = wire.variantId;
    final exercise = variant == null
        ? wire.exerciseId
        : this.exercise(wire.catalogNamespace, variant);
    try {
      return CatalogSelectionEvidence.fromJson({
        ...wire.toJson(),
        'exerciseId': exercise,
        'contextId': contextToLocal(exercise, wire.contextId),
        'bindingId': wire.bindingId == null
            ? null
            : binding(wire.catalogNamespace, variant!),
      });
    } on Object {
      malformedBody();
    }
  }
}

/// The ID a workout body gives a selection: the SHA-256 of its canonical
/// bytes (protocol 7.3).
String wireSelectionId(Map<String, Object?> selection) =>
    sha256.convert(canonicalJsonBytes(selection)).toString();

// ---------------------------------------------------------- local reads

/// Decodes stored JSON bytes; null for none.
Object? decodeStoredJson(Object? bytes) =>
    bytes == null ? null : jsonDecode(utf8.decode((bytes as List).cast<int>()));

/// A stored app object that must be a JSON object with `format` and
/// `version`, as the protocol's opaque objects are.
Map<String, Object?> storedOpaque(Object? bytes, String what) {
  final Object? value;
  try {
    value = decodeStoredJson(bytes);
  } on Object {
    throw UnsendableRecord('$what is not JSON');
  }
  if (value is! Map<String, Object?> ||
      value['format'] is! String ||
      value['version'] is! int ||
      (value['version'] as int) < 1) {
    throw UnsendableRecord('$what is not an app object');
  }
  return value;
}

/// Text of at most [max] characters (or null) for a body member, else the
/// record cannot travel.
String? sendableText(Object? value, String what, {int? max, int min = 0}) {
  if (value == null) return null;
  if (value is! String ||
      value.length < min ||
      (max != null && value.length > max)) {
    throw UnsendableRecord(what);
  }
  return value;
}

int? sendableInt(Object? value, String what, {int? min, int? max}) {
  if (value == null) return null;
  if (value is! int ||
      (min != null && value < min) ||
      (max != null && value > max)) {
    throw UnsendableRecord(what);
  }
  return value;
}

bool sendableBool(Object? value, String what) => switch (value) {
  0 => false,
  1 => true,
  _ => throw UnsendableRecord(what),
};

String sendableWireId(Object? value, String what) {
  if (value is! String || !_wireIdPattern.hasMatch(value)) {
    throw UnsendableRecord(what);
  }
  return value;
}

/// The kind of value a legacy column holds, and the value a body without
/// it stands for.
final class LegacyColumn {
  const LegacyColumn.text() : integer = false, absent = null, onlyNull = false;
  const LegacyColumn.integer({this.absent}) : integer = true, onlyNull = false;

  /// A column whose only value besides [absent] is null: `is_template`,
  /// which is set only on built-in template rows. Any other value is
  /// unsendable, and a body carrying one is kept aside, so a record never
  /// becomes a template (leaving Library and Plan and no longer syncing).
  const LegacyColumn.unsetFlag() : integer = true, absent = 0, onlyNull = true;
  final bool integer;
  final Object? absent;
  final bool onlyNull;
}

/// The `legacy` member of [row]: each column of [columns] whose value is
/// not the one a body without it stands for, exactly as stored. Empty when
/// there is none.
Map<String, Object?> legacyOf(
  Map<String, dynamic> row,
  Map<String, LegacyColumn> columns,
  String what,
) {
  final legacy = <String, Object?>{};
  for (final MapEntry(key: column, value: kind) in columns.entries) {
    final value = row[column];
    if (value == kind.absent) continue;
    if (value != null &&
        (kind.onlyNull || (kind.integer ? value is! int : value is! String))) {
      throw UnsendableRecord('$what $column');
    }
    legacy[column] = value;
  }
  return legacy;
}

/// The stored columns a body's `legacy` member stands for.
Map<String, Object?> legacyColumns(
  Object? value,
  Map<String, LegacyColumn> columns,
) {
  final legacy = value == null
      ? const <String, Object?>{}
      : bodyObject(value, columns.keys.toSet());
  return {
    for (final MapEntry(key: column, value: kind) in columns.entries)
      column: legacy.containsKey(column)
          ? (kind.onlyNull && legacy[column] != null
                ? malformedBody()
                : kind.integer
                ? bodyInt(legacy[column])
                : bodyText(legacy[column]))
          : kind.absent,
  };
}

/// When the user made the last edit of a record: the latest creation time
/// of the current revisions of its rows, given as `(kind, id, revision)`.
Future<DateTime> latestEdit(
  LocalRead tx,
  Iterable<(String, String, int)> rows,
) async {
  DateTime? latest;
  for (final (kind, id, revision) in rows) {
    final row = await tx.getOptional(
      'SELECT created_at FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
      [tx.profileId, kind, id, revision],
    );
    final at = DateTime.tryParse(row?['created_at'] as String? ?? '');
    if (at != null && (latest == null || at.isAfter(latest))) latest = at;
  }
  return (latest ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
      .toUtc();
}

/// Whether the active workout draft names [id]: a workout in progress that
/// resumes it or uses it (plan E8).
Future<bool> activeDraftNames(LocalRead tx, String id) async =>
    await tx.getOptional(
      "SELECT 1 FROM local_state WHERE profile_id=? AND state_kind='draft' AND status='active' AND instr(CAST(payload_bytes AS TEXT),?)>0 LIMIT 1",
      [tx.profileId, id],
    ) !=
    null;

// ---------------------------------------------------------- local writes

bool _sameValue(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  return a == b;
}

/// Whether writing [fields] (the whole resulting row) with [deleted] over
/// [existing] would change it.
bool rowChanges(
  Map<String, dynamic>? existing,
  Map<String, Object?> fields,
  bool deleted,
) {
  if (existing == null) return true;
  if ((existing['deleted'] == 1) != deleted) return true;
  final old = projectionFields(existing);
  final keys = {...old.keys, ...fields.keys};
  return keys.any((key) => !_sameValue(old[key], fields[key]));
}

/// Writes one new revision of [ref] with [fields] (the whole resulting
/// row) unless nothing would change; returns its revision, or null.
///
/// A row's local provenance (`source_revision_id`, `ancestry_bytes` other
/// than a copy's, `evidence_bytes`) travels in no body: a format starts an
/// existing row's [fields] from its stored ones, so it keeps them, and a
/// new row gets none.
Future<int?> writeRowIfChanged(
  LocalTransaction tx,
  LocalRef ref,
  Map<String, dynamic>? existing,
  Map<String, Object?> fields, {
  bool deleted = false,
  bool force = false,
  int? label,
}) async {
  if (!force && !rowChanges(existing, fields, deleted)) return null;
  final source = existing?['source_revision_id'] as String?;
  return ref.kind == RecordKind.workoutSet
      ? putWorkoutSet(
          tx,
          ref,
          fields,
          deleted: deleted,
          sourceRevisionId: source,
        )
      : putDomain(
          tx,
          ref,
          fields,
          deleted: deleted,
          sourceRevisionId: source,
          label: label,
        );
}

/// Gives the record formats the bundled catalog, when the app has loaded
/// it; null when it has not (or could not).
typedef SyncCatalog = CatalogBundle? Function();

/// The catalog pin rows that downloaded [selections] need and this store
/// lacks, rebuilt from the bundled catalog [catalog] gives
/// ([catalogMusclePinRows]): build them before a format's first write and
/// write them with [writePinRows] after it. Empty without a catalog.
Future<List<List<Object?>>> rebuiltPins(
  LocalRead tx,
  Iterable<CatalogSelectionEvidence> selections,
  SyncCatalog? catalog,
) async {
  CatalogBundle? bundle;
  try {
    bundle = catalog?.call();
  } on Object {
    bundle = null;
  }
  if (bundle == null) return const [];
  final createdAt = OperationInstant.now().text;
  final seen = <String>{};
  return [
    for (final selection in selections)
      if (selection.musclePinDigest != null &&
          seen.add(selection.musclePinDigest!))
        ...await catalogMusclePinRows(
          tx,
          selection,
          bundle,
          createdAt: createdAt,
        ),
  ];
}

Future<void> writePinRows(LocalTransaction tx, List<List<Object?>> rows) =>
    insertCatalogPinRows(tx, rows);

/// [existing] written deleted, unless it is already.
Future<void> tombstone(
  LocalTransaction tx,
  RecordKind kind,
  Map<String, dynamic> existing,
) async {
  if (existing['deleted'] == 1) return;
  await writeRowIfChanged(
    tx,
    LocalRef(tx.profileId, kind, existing['id'] as String),
    existing,
    projectionFields(existing),
    deleted: true,
  );
}

/// A stored revision payload's fields as a projection row: stored bytes
/// columns come back as bytes; set evidence, which the payload holds as its
/// object, as its canonical bytes.
Map<String, Object?> _payloadFields(Object? payload) {
  final fields = Map<String, Object?>.from(
    decodeStoredJson(payload)! as Map<String, Object?>,
  );
  for (final key in fields.keys.toList()) {
    final value = fields[key];
    if (!key.endsWith('_bytes') || value == null) continue;
    fields[key] = value is List
        ? Uint8List.fromList(value.cast<int>())
        : localBytes(value);
  }
  return fields;
}

/// The local actions a restore of my version is recorded as: [edit] for a
/// live owner, [restore] for an owner the store holds deleted (the store
/// takes no other action on a deleted target).
typedef RestoreActions = ({LocalActionKind edit, LocalActionKind restore});

/// Thrown inside a restore that would write nothing, so no action is kept.
final class _NothingToRestore implements Exception {
  const _NothingToRestore();
}

/// Restore my version for a record of several rows (protocol 15): in one
/// local action on the owner [owner], each row in [rows] goes back to its
/// own revision; a row with none did not exist in that state and is written
/// deleted. False, with nothing written, when a row changed meanwhile or
/// nothing would change. [after] runs in the same transaction with the
/// owner's revision. With [bumpOwner] the owner takes a new revision with
/// any change of its rows, as a workout does with every edit of its sets.
Future<bool> restoreOwnRows(
  LocalDatabase store,
  LocalRef owner,
  RestoreActions actions,
  List<SyncOwnRevision> rows, {
  Future<void> Function(LocalTransaction tx, int ownerRevision)? after,
  bool bumpOwner = false,
}) async {
  final (base, ownerDeleted) = await store.readTransaction((tx) async {
    final row = await tx.record(owner);
    return (await tx.latestRevision(owner), row?['deleted'] == 1);
  });
  if (base == 0) return false;
  try {
    await store.apply(
      LocalAction(
        operationId: domainUuid.v4(),
        target: owner,
        action: ownerDeleted ? actions.restore : actions.edit,
        baseLocalRevision: base,
        createdAt: OperationInstant.now(),
        input: {
          'restore_own': [
            for (final row in rows)
              {
                'kind': row.row.kind,
                'id': row.row.id,
                'revision': row.row.revision,
                'own': row.own,
              },
          ],
        },
      ),
      (tx) async {
        final current = <LocalRevision, Map<String, dynamic>>{};
        for (final row in rows) {
          final kind = RecordKind.values.asNameMap()[row.row.kind];
          if (kind == null) throw const StoreException('revision_conflict');
          final stored = await tx.record(
            LocalRef(tx.profileId, kind, row.row.id),
          );
          if (stored == null || stored['revision'] != row.row.revision) {
            throw const StoreException('revision_conflict');
          }
          current[row.row] = stored;
        }
        var ownerRevision = await tx.latestRevision(owner);
        var wrote = false;
        var ownerWritten = false;
        for (final row in rows) {
          if (row.own == row.row.revision) continue;
          final kind = RecordKind.values.byName(row.row.kind);
          final ref = LocalRef(tx.profileId, kind, row.row.id);
          final stored = current[row.row]!;
          int? revision;
          if (row.own == null) {
            revision = await writeRowIfChanged(
              tx,
              ref,
              stored,
              projectionFields(stored),
              deleted: true,
            );
          } else {
            final history = await tx.getOptional(
              'SELECT payload_bytes,deleted FROM record_revisions WHERE profile_id=? AND kind=? AND record_id=? AND revision=?',
              [tx.profileId, kind.name, ref.id, row.own],
            );
            if (history == null) {
              throw const StoreException('revision_conflict');
            }
            revision = await writeRowIfChanged(tx, ref, stored, {
              // A revision that names none of them had none: a value the row
              // holds now is cleared.
              for (final column in supersetsColumns)
                if (stored[column] != null) column: null,
              ..._payloadFields(history['payload_bytes']),
            }, deleted: history['deleted'] == 1);
          }
          if (revision == null) continue;
          wrote = true;
          if (kind == owner.kind && ref.id == owner.id) {
            ownerRevision = revision;
            ownerWritten = true;
          }
        }
        if (!wrote) throw const _NothingToRestore();
        if (bumpOwner && !ownerWritten) {
          final stored = (await tx.record(owner))!;
          ownerRevision = (await writeRowIfChanged(
            tx,
            owner,
            stored,
            projectionFields(stored),
            deleted: stored['deleted'] == 1,
            force: true,
          ))!;
        }
        if (after != null) await after(tx, ownerRevision);
        return {'revision': ownerRevision};
      },
    );
  } on _NothingToRestore {
    return false;
  } on StoreException catch (error) {
    if (error.category == 'revision_conflict' ||
        error.category == 'deleted_target') {
      return false;
    }
    rethrow;
  }
  return true;
}
