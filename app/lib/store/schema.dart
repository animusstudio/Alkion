import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Forward IDs are reserved: 1 foundation, 2 domain adapters, 3 workout,
/// 4 flexible prescriptions, 5 catalog execution, 6 remote recovery,
/// 7 remote attachment release, 8 compatibility view removal, 9 storage
/// footprint, 10 sync engine, 11 supersets and drop sets. Migration
/// statements and resulting shapes for IDs 1–10 remain frozen.
const currentSchemaVersion = 11;
const alkionApplicationId = 0x414C4B31;
const reservedMigrationIds = {
  2: 'domains',
  3: 'workout',
  4: 'flexible-prescriptions',
  5: 'catalog-execution',
  6: 'animus-recovery',
  7: 'animus-attachment-release',
  8: 'compat-view-removal',
  9: 'storage-footprint',
  10: 'sync-engine',
  11: 'supersets-drop-sets',
};

const foundationDomainTables = [
  'exercises',
  'day_templates',
  'day_template_items',
  'sessions',
  'sets',
  'bodyweight_logs',
  'muscle_targets',
];
const foundationDomainKinds = [
  'exercise',
  'trainingDay',
  'trainingSlot',
  'workout',
  'workoutSet',
  'bodyweight',
  'muscleTarget',
];
const domainTables = [
  ...foundationDomainTables,
  'exercise_catalog_bindings',
  'exercise_tracking_contexts',
];
const domainKinds = [
  ...foundationDomainKinds,
  'catalogBinding',
  'trackingContext',
];
const foundationPreservedTables = [
  'profile_state',
  'schema_migrations',
  'operations',
  'operation_dependencies',
  'reviews',
  'review_decisions',
  'operation_attempts',
  'attempt_outcomes',
  'record_revisions',
  'source_artifacts',
  'origin_mappings',
  'source_revisions',
  'source_projections',
  'corrections',
  'derived_results',
  'local_state',
  'catalog_pins',
  'import_generations',
  'import_journal',
  'correspondence',
  'replica_rows',
  'replica_checkpoints',
  'restore_journal',
  ...foundationDomainTables,
];
const catalogPreservedTables = [
  ...foundationPreservedTables,
  'exercise_catalog_bindings',
  'exercise_tracking_contexts',
];
const remoteRecoveryTables = [
  'animus_remote_attachments',
  'animus_operation_origins',
  'animus_exchange_intents',
  'animus_recovery_archives',
  'animus_response_evidence',
  'animus_recovery_stages',
  'animus_recovery_stage_rows',
];
const attachmentReleaseTables = [
  'animus_released_attachments',
  'animus_attachment_release_leases',
];
const remoteRecoveryPreservedTables = [
  ...catalogPreservedTables,
  ...remoteRecoveryTables,
];
const attachmentReleasePreservedTables = [
  ...remoteRecoveryPreservedTables,
  ...attachmentReleaseTables,
];

/// The sync engine's sync state (migration 10): per server and account,
/// never user work. A backup does not carry its rows and a restore drops
/// them ([syncStateTables] in `sync_tables.dart`).
const syncStateTables = [
  'sync_accounts',
  'sync_records',
  'sync_changes',
  'sync_change_answers',
  'sync_change_states',
  'sync_kept_aside',
];

/// The user's own data that migration 10 adds: where a local revision came
/// from, the synced settings' history and the finish-time evidence. Backups
/// carry them.
const syncHistoryTables = [
  'sync_revision_origins',
  'sync_setting_revisions',
  'sync_finish_times',
];

/// Every table at the latest schema.
const preservedTables = [
  ...attachmentReleasePreservedTables,
  ...syncStateTables,
  ...syncHistoryTables,
];
List<String> preservedTablesAt(int version) => version < 5
    ? foundationPreservedTables
    : version == 5
    ? catalogPreservedTables
    : version == 6
    ? remoteRecoveryPreservedTables
    : version < syncEngineVersion
    ? attachmentReleasePreservedTables
    : preservedTables;

final schemaStatements = <String>[
  '''CREATE TABLE profile_state (
    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
    profile_id TEXT NOT NULL UNIQUE, installation_id TEXT NOT NULL,
    generation INTEGER NOT NULL CHECK(generation>=1),
    write_state TEXT NOT NULL CHECK(write_state IN ('writable','fenced','recovery')),
    created_at TEXT NOT NULL)''',
  '''CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY,
    digest TEXT NOT NULL, applied_at TEXT NOT NULL)''',
  '''CREATE TABLE operations (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id),
    family TEXT NOT NULL CHECK(family IN ('workouts','bodyweight','targets')),
    operation_id TEXT NOT NULL, target_kind TEXT NOT NULL, target_id TEXT NOT NULL,
    action TEXT NOT NULL, semantic_version INTEGER NOT NULL CHECK(semantic_version=1),
    base_local_revision INTEGER NOT NULL CHECK(base_local_revision>=0),
    eligibility TEXT NOT NULL CHECK(eligibility IN ('localOnly','awaitingAttachment','unsupportedMapping')),
    input_bytes BLOB NOT NULL, input_hash TEXT NOT NULL, result_bytes BLOB NOT NULL,
    PRIMARY KEY(profile_id,family,operation_id))''',
  '''CREATE TABLE operation_dependencies (
    profile_id TEXT NOT NULL, family TEXT NOT NULL, operation_id TEXT NOT NULL,
    dependency_id TEXT NOT NULL CHECK(operation_id<>dependency_id),
    PRIMARY KEY(profile_id,family,operation_id,dependency_id),
    FOREIGN KEY(profile_id,family,operation_id) REFERENCES operations(profile_id,family,operation_id) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(profile_id,family,dependency_id) REFERENCES operations(profile_id,family,operation_id) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE reviews (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), review_id TEXT NOT NULL,
    family TEXT, operation_id TEXT, category TEXT NOT NULL, evidence_bytes BLOB NOT NULL,
    created_at TEXT NOT NULL, PRIMARY KEY(profile_id,review_id),
    FOREIGN KEY(profile_id,family,operation_id) REFERENCES operations(profile_id,family,operation_id) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE review_decisions (
    profile_id TEXT NOT NULL, review_id TEXT NOT NULL, decision_id TEXT NOT NULL,
    decision_bytes BLOB NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,review_id,decision_id),
    FOREIGN KEY(profile_id,review_id) REFERENCES reviews(profile_id,review_id))''',
  '''CREATE TABLE operation_attempts (
    profile_id TEXT NOT NULL, family TEXT NOT NULL, operation_id TEXT NOT NULL,
    attempt_id TEXT NOT NULL, translation_version TEXT NOT NULL,
    request_bytes BLOB NOT NULL, request_hash TEXT NOT NULL, binding_bytes BLOB NOT NULL,
    server_base_revision TEXT, attempted_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,family,operation_id,attempt_id),
    FOREIGN KEY(profile_id,family,operation_id) REFERENCES operations(profile_id,family,operation_id))''',
  '''CREATE TABLE attempt_outcomes (
    profile_id TEXT NOT NULL, family TEXT NOT NULL, operation_id TEXT NOT NULL,
    attempt_id TEXT NOT NULL, outcome_id TEXT NOT NULL, outcome_bytes BLOB NOT NULL,
    review_id TEXT, received_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,family,operation_id,attempt_id,outcome_id),
    FOREIGN KEY(profile_id,family,operation_id,attempt_id) REFERENCES operation_attempts(profile_id,family,operation_id,attempt_id),
    FOREIGN KEY(profile_id,review_id) REFERENCES reviews(profile_id,review_id) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE record_revisions (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), kind TEXT NOT NULL,
    record_id TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>=1),
    deleted INTEGER NOT NULL CHECK(deleted IN (0,1)),
    layer TEXT NOT NULL CHECK(layer IN ('authored','sourceSelection','correction')),
    payload_bytes BLOB NOT NULL, family TEXT, operation_id TEXT,
    source_revision_id TEXT, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,kind,record_id,revision),
    FOREIGN KEY(profile_id,family,operation_id) REFERENCES operations(profile_id,family,operation_id) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE source_artifacts (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), artifact_id TEXT NOT NULL,
    digest TEXT NOT NULL, raw_bytes BLOB NOT NULL, parser_version TEXT NOT NULL,
    format TEXT NOT NULL, disposition TEXT NOT NULL, observation_time_bytes BLOB,
    ingested_at TEXT NOT NULL, PRIMARY KEY(profile_id,artifact_id))''',
  '''CREATE TABLE origin_mappings (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), namespace TEXT NOT NULL,
    source_kind TEXT NOT NULL, external_id TEXT NOT NULL,
    local_kind TEXT NOT NULL, local_id TEXT NOT NULL,
    PRIMARY KEY(profile_id,namespace,source_kind,external_id),
    UNIQUE(profile_id,local_kind,local_id))''',
  '''CREATE TABLE source_revisions (
    profile_id TEXT NOT NULL, source_revision_id TEXT NOT NULL, namespace TEXT NOT NULL,
    source_kind TEXT NOT NULL, external_id TEXT NOT NULL, artifact_id TEXT NOT NULL,
    content_digest TEXT NOT NULL, original_fields BLOB NOT NULL, parser_version TEXT NOT NULL,
    observation_time_bytes BLOB, ingested_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,source_revision_id),
    UNIQUE(profile_id,namespace,source_kind,external_id,content_digest),
    FOREIGN KEY(profile_id,namespace,source_kind,external_id) REFERENCES origin_mappings(profile_id,namespace,source_kind,external_id),
    FOREIGN KEY(profile_id,artifact_id) REFERENCES source_artifacts(profile_id,artifact_id))''',
  '''CREATE TABLE source_projections (
    profile_id TEXT NOT NULL, source_revision_id TEXT NOT NULL, projection_version TEXT NOT NULL,
    projection_bytes BLOB NOT NULL, digest TEXT NOT NULL,
    PRIMARY KEY(profile_id,source_revision_id,projection_version),
    FOREIGN KEY(profile_id,source_revision_id) REFERENCES source_revisions(profile_id,source_revision_id))''',
  '''CREATE TABLE corrections (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), correction_id TEXT NOT NULL,
    kind TEXT NOT NULL, record_id TEXT NOT NULL, base_local_revision INTEGER NOT NULL,
    source_revision_id TEXT, attribution TEXT NOT NULL, correction_bytes BLOB NOT NULL,
    availability TEXT NOT NULL CHECK(availability IN ('available','unavailable')),
    created_at TEXT NOT NULL, PRIMARY KEY(profile_id,correction_id),
    FOREIGN KEY(profile_id,source_revision_id) REFERENCES source_revisions(profile_id,source_revision_id))''',
  '''CREATE TABLE derived_results (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), result_id TEXT NOT NULL,
    profile_version TEXT NOT NULL, view TEXT NOT NULL, input_revisions BLOB NOT NULL,
    result_bytes BLOB NOT NULL, coverage_bytes BLOB NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,result_id))''',
  '''CREATE TABLE local_state (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id),
    state_kind TEXT NOT NULL CHECK(state_kind IN ('draft','finishedRecovery','timer','semanticSetting','goalInitialization','orderResolution','catalogSelection','onboarding')),
    state_key TEXT NOT NULL, generation INTEGER NOT NULL CHECK(generation>=1),
    revision INTEGER NOT NULL CHECK(revision>=1), payload_bytes BLOB NOT NULL,
    status TEXT NOT NULL, updated_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,state_kind,state_key))''',
  '''CREATE TABLE catalog_pins (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), namespace TEXT NOT NULL,
    pin_id TEXT NOT NULL, digest TEXT NOT NULL, schema_version TEXT NOT NULL,
    raw_bytes BLOB NOT NULL, ancestry_bytes BLOB NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,namespace,pin_id))''',
  '''CREATE TABLE import_generations (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), namespace TEXT NOT NULL,
    import_id TEXT NOT NULL, artifact_id TEXT NOT NULL, status TEXT NOT NULL,
    selected INTEGER NOT NULL CHECK(selected IN (0,1)), manifest_bytes BLOB NOT NULL,
    PRIMARY KEY(profile_id,namespace,import_id),
    FOREIGN KEY(profile_id,artifact_id) REFERENCES source_artifacts(profile_id,artifact_id))''',
  'CREATE UNIQUE INDEX one_selected_import ON import_generations(profile_id,namespace) WHERE selected=1',
  '''CREATE TABLE import_journal (
    profile_id TEXT NOT NULL, namespace TEXT NOT NULL, import_id TEXT NOT NULL,
    entry_id TEXT NOT NULL, entry_bytes BLOB NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,namespace,import_id,entry_id),
    FOREIGN KEY(profile_id,namespace,import_id) REFERENCES import_generations(profile_id,namespace,import_id))''',
  '''CREATE TABLE correspondence (
    profile_id TEXT NOT NULL, namespace TEXT NOT NULL, source_kind TEXT NOT NULL,
    external_id TEXT NOT NULL, correspondence_id TEXT NOT NULL, account_id TEXT NOT NULL,
    space_id TEXT NOT NULL, source_id TEXT NOT NULL, animus_kind TEXT NOT NULL,
    logical_id TEXT NOT NULL, server_revision TEXT,
    verification TEXT NOT NULL CHECK(verification IN ('unresolved','verified')),
    evidence_bytes BLOB NOT NULL, PRIMARY KEY(profile_id,namespace,source_kind,external_id),
    FOREIGN KEY(profile_id,namespace,source_kind,external_id) REFERENCES origin_mappings(profile_id,namespace,source_kind,external_id))''',
  '''CREATE TABLE replica_rows (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), dataset TEXT NOT NULL,
    remote_id TEXT NOT NULL, server_revision TEXT NOT NULL, body_bytes BLOB NOT NULL,
    PRIMARY KEY(profile_id,dataset,remote_id))''',
  '''CREATE TABLE replica_checkpoints (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), dataset TEXT NOT NULL,
    checkpoint_bytes BLOB NOT NULL, coverage_bytes BLOB NOT NULL,
    PRIMARY KEY(profile_id,dataset))''',
  '''CREATE TABLE restore_journal (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), restore_id TEXT NOT NULL,
    entry_id TEXT NOT NULL, from_generation INTEGER NOT NULL, to_generation INTEGER NOT NULL,
    entry_bytes BLOB NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,restore_id,entry_id))''',
  _domain(
    'exercises',
    'exercise',
    '''name TEXT, slug TEXT, muscle_group TEXT,
    equip TEXT, compound INTEGER, base_weight_kg TEXT, plate_step_kg TEXT,
    default_rep_low INTEGER, default_rep_high INTEGER, default_warmup_sets INTEGER,
    default_working_sets INTEGER, default_rir_low INTEGER, default_rir_high INTEGER,
    default_rest_seconds INTEGER, is_template INTEGER, created_by TEXT, created_at TEXT''',
  ),
  _domain(
    'day_templates',
    'trainingDay',
    '''slug TEXT, name TEXT, notes TEXT, position INTEGER,
    is_template INTEGER, created_by TEXT, created_at TEXT, focus TEXT, scheduled_weekday INTEGER''',
  ),
  _domain(
    'day_template_items',
    'trainingSlot',
    '''day_template_id TEXT, exercise_id TEXT,
    position INTEGER, target_warmup_sets INTEGER, target_working_sets INTEGER,
    target_rep_low INTEGER, target_rep_high INTEGER, target_rir_low INTEGER,
    target_rir_high INTEGER, is_template INTEGER, created_by TEXT, created_at TEXT,
    FOREIGN KEY(profile_id,day_template_id) REFERENCES day_templates(profile_id,id) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(profile_id,exercise_id) REFERENCES exercises(profile_id,id) DEFERRABLE INITIALLY DEFERRED''',
  ),
  _domain(
    'sessions',
    'workout',
    '''user_id TEXT, date TEXT, split_label TEXT, notes TEXT,
    day_template_id TEXT, created_at TEXT, finished_at TEXT, duration_min INTEGER,
    original_day_id TEXT,
    FOREIGN KEY(profile_id,day_template_id) REFERENCES day_templates(profile_id,id) DEFERRABLE INITIALLY DEFERRED''',
  ),
  _domain(
    'sets',
    'workoutSet',
    '''session_id TEXT, exercise_id TEXT, user_id TEXT,
    set_number INTEGER, weight_kg TEXT, reps INTEGER, rir INTEGER,
    is_warmup INTEGER, is_top_set INTEGER, is_pr INTEGER,
    created_at TEXT, updated_at TEXT,
    FOREIGN KEY(profile_id,session_id) REFERENCES sessions(profile_id,id) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(profile_id,exercise_id) REFERENCES exercises(profile_id,id) DEFERRABLE INITIALLY DEFERRED''',
  ),
  _domain(
    'bodyweight_logs',
    'bodyweight',
    'user_id TEXT, date TEXT, weight_kg TEXT, created_at TEXT',
  ),
  _domain(
    'muscle_targets',
    'muscleTarget',
    'user_id TEXT, muscle TEXT, target_sets INTEGER, created_at TEXT',
  ),
  'CREATE INDEX sets_session ON sets(profile_id,session_id,set_number)',
  'CREATE INDEX slots_day ON day_template_items(profile_id,day_template_id,position)',
  for (final table in [
    'schema_migrations',
    'operations',
    'operation_dependencies',
    'reviews',
    'review_decisions',
    'operation_attempts',
    'attempt_outcomes',
    'record_revisions',
    'source_artifacts',
    'origin_mappings',
    'source_revisions',
    'source_projections',
    'corrections',
    'derived_results',
    'catalog_pins',
    'import_journal',
    'correspondence',
    'restore_journal',
  ])
    ..._immutable(table),
  for (final table in foundationDomainTables)
    "CREATE TRIGGER ${table}_retain BEFORE DELETE ON $table BEGIN SELECT RAISE(ABORT,'recoverable_tombstone_required'); END",
  "CREATE TRIGGER profile_retain BEFORE DELETE ON profile_state BEGIN SELECT RAISE(ABORT,'profile_preserved'); END",
];

String _domain(String table, String kind, String fields) =>
    '''CREATE TABLE $table (
  profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), id TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT '$kind' CHECK(kind='$kind'),
  revision INTEGER NOT NULL CHECK(revision>=1), deleted INTEGER NOT NULL DEFAULT 0 CHECK(deleted IN (0,1)),
  source_revision_id TEXT, ancestry_bytes BLOB, evidence_bytes BLOB, $fields,
  PRIMARY KEY(profile_id,id),
  FOREIGN KEY(profile_id,kind,id,revision) REFERENCES record_revisions(profile_id,kind,record_id,revision) DEFERRABLE INITIALLY DEFERRED,
  FOREIGN KEY(profile_id,source_revision_id) REFERENCES source_revisions(profile_id,source_revision_id))''';

List<String> _immutable(String table) => [
  for (final verb in ['UPDATE', 'DELETE'])
    "CREATE TRIGGER ${table}_${verb.toLowerCase()}_immutable BEFORE $verb ON $table BEGIN SELECT RAISE(ABORT,'immutable_evidence'); END",
];
String get foundationMigrationDigest =>
    sha256.convert(utf8.encode(schemaStatements.join('\n'))).toString();

String schemaSqlDigest(Iterable<String> statements) {
  final normalized =
      statements
          .map((sql) => sql.replaceAll(RegExp(r'\s+'), ' ').trim())
          .toList()
        ..sort();
  return sha256.convert(utf8.encode(normalized.join('\n'))).toString();
}

/// Later tasks supply their reserved contiguous ID, immutable SQL and reviewed
/// resulting sqlite_master digest. The foundation SQL/digest remains frozen.
final class ForwardMigration {
  ForwardMigration({
    required this.version,
    required List<String> statements,
    required this.expectedSchemaDigest,
  }) : statements = List.unmodifiable(statements);
  final int version;
  final List<String> statements;
  final String expectedSchemaDigest;
  String get digest =>
      sha256.convert(utf8.encode(statements.join('\n'))).toString();
}

final class SchemaRegistry {
  SchemaRegistry({List<ForwardMigration> forward = const []})
    : migrations = List.unmodifiable([
        ForwardMigration(
          version: 1,
          statements: schemaStatements,
          expectedSchemaDigest: schemaSqlDigest(schemaStatements),
        ),
        ...forward,
      ]) {
    for (var i = 0; i < migrations.length; i++) {
      if (migrations[i].version != i + 1 ||
          migrations[i].version > currentSchemaVersion ||
          !RegExp(
            r'^[0-9a-f]{64}$',
          ).hasMatch(migrations[i].expectedSchemaDigest)) {
        throw const FormatException(
          'Contiguous qualified migration IDs 1–11 required',
        );
      }
    }
  }
  final List<ForwardMigration> migrations;
  int get latestVersion => migrations.last.version;
  ForwardMigration at(int version) => migrations[version - 1];
}

/// Registered domain indexes; date duplicates remain deliberately allowed.
const domainMigrationStatements = [
  'CREATE INDEX domain_bodyweight_date ON bodyweight_logs(profile_id,date,deleted)',
  'CREATE INDEX domain_target_label ON muscle_targets(profile_id,muscle,deleted)',
];
SchemaRegistry domainSchemaRegistry() => SchemaRegistry(
  forward: [
    ForwardMigration(
      version: 2,
      statements: domainMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest([
        ...schemaStatements,
        ...domainMigrationStatements,
      ]),
    ),
  ],
);

const workflowMigrationStatements = [
  'CREATE VIEW reps_compat1_captured AS SELECT s.*, is_top_set AS captured_top, is_pr AS captured_pr FROM sets s',
  'CREATE VIEW reps_compat1_legacy_server AS SELECT s.*, NULL AS server_top, NULL AS server_pr, 0 AS server_derivation_available FROM sets s',
  r"CREATE VIEW reps_compat1_legacy_local AS SELECT s.*, COALESCE((SELECT json_extract(CAST(d.result_bytes AS TEXT),'$.is_top_set') FROM derived_results d WHERE d.profile_id=s.profile_id AND d.result_id='workout-set:'||s.id||':'||s.revision AND d.profile_version='reps-compat/1' AND d.view='legacy-local'),s.is_top_set) AS legacy_local_top, COALESCE((SELECT json_extract(CAST(d.result_bytes AS TEXT),'$.is_pr') FROM derived_results d WHERE d.profile_id=s.profile_id AND d.result_id='workout-set:'||s.id||':'||s.revision AND d.profile_version='reps-compat/1' AND d.view='legacy-local'),s.is_pr) AS legacy_local_pr FROM sets s",
  'CREATE INDEX workflow_sessions_date ON sessions(profile_id,deleted,date,created_at,id)',
];
SchemaRegistry workflowSchemaRegistry() => SchemaRegistry(
  forward: [
    ...domainSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: 3,
      statements: workflowMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest([
        ...schemaStatements,
        ...domainMigrationStatements,
        ...workflowMigrationStatements,
      ]),
    ),
  ],
);

/// Nullable policy preserves legacy slot targets/inheritance; unknown literals
/// are retained as unavailable. A missing legacy active flag becomes 1, while
/// explicit null/unknown flags remain available for recovery rather than active.
const prescriptionMigrationStatements = [
  'ALTER TABLE day_templates ADD COLUMN is_active INTEGER DEFAULT 1',
  'ALTER TABLE day_template_items ADD COLUMN rir_policy TEXT',
];

/// sqlite_master's ALTER TABLE shape, without modifying foundation SQL/history.
final _prescriptionSchemaStatements = [
  for (final sql in schemaStatements)
    if (sql.startsWith('CREATE TABLE day_templates '))
      sql.replaceFirst(
        'PRIMARY KEY(profile_id,id),',
        'is_active INTEGER DEFAULT 1, PRIMARY KEY(profile_id,id),',
      )
    else if (sql.startsWith('CREATE TABLE day_template_items '))
      sql.replaceFirst(
        'FOREIGN KEY(profile_id,day_template_id)',
        'rir_policy TEXT, FOREIGN KEY(profile_id,day_template_id)',
      )
    else
      sql,
  ...domainMigrationStatements,
  ...workflowMigrationStatements,
];

SchemaRegistry prescriptionSchemaRegistry() => SchemaRegistry(
  forward: [
    ...workflowSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: 4,
      statements: prescriptionMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_prescriptionSchemaStatements),
    ),
  ],
);

final catalogExecutionMigrationStatements = <String>[
  'ALTER TABLE exercises ADD COLUMN execution_definition_bytes BLOB',
  'ALTER TABLE day_template_items ADD COLUMN tracking_context_id TEXT',
  'ALTER TABLE day_template_items ADD COLUMN catalog_selection_bytes BLOB',
  'ALTER TABLE day_template_items ADD COLUMN catalog_targets_bytes BLOB',
  'ALTER TABLE sets ADD COLUMN tracking_context_id TEXT',
  'ALTER TABLE sets ADD COLUMN catalog_set_bytes BLOB',
  'ALTER TABLE sets ADD COLUMN block_id TEXT',
  'ALTER TABLE sets ADD COLUMN origin_slot_id TEXT',
  'ALTER TABLE sets ADD COLUMN origin_slot_revision INTEGER',
  _domain(
    'exercise_catalog_bindings',
    'catalogBinding',
    '''exercise_id TEXT NOT NULL, catalog_namespace TEXT NOT NULL,
    family_id TEXT NOT NULL, variant_id TEXT NOT NULL,
    variant_revision INTEGER NOT NULL CHECK(variant_revision>=1),
    bundle_digest TEXT NOT NULL, label_policy TEXT NOT NULL,
    stable_label TEXT NOT NULL, measurement_profile_bytes BLOB NOT NULL,
    UNIQUE(profile_id,catalog_namespace,variant_id), UNIQUE(profile_id,exercise_id),
    FOREIGN KEY(profile_id,exercise_id) REFERENCES exercises(profile_id,id) DEFERRABLE INITIALLY DEFERRED''',
  ),
  _domain(
    'exercise_tracking_contexts',
    'trackingContext',
    '''exercise_id TEXT NOT NULL, binding_id TEXT, binding_revision INTEGER,
    label TEXT NOT NULL, resistance_source TEXT NOT NULL,
    load_convention TEXT NOT NULL, execution_bytes BLOB NOT NULL,
    CHECK((binding_id IS NULL)=(binding_revision IS NULL)),
    FOREIGN KEY(profile_id,exercise_id) REFERENCES exercises(profile_id,id) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY(profile_id,binding_id) REFERENCES exercise_catalog_bindings(profile_id,id) DEFERRABLE INITIALLY DEFERRED''',
  ),
  'CREATE INDEX catalog_context_exercise ON exercise_tracking_contexts(profile_id,exercise_id,deleted)',
  'CREATE INDEX catalog_sets_context ON sets(profile_id,tracking_context_id,session_id,set_number)',
  for (final table in [
    'exercise_catalog_bindings',
    'exercise_tracking_contexts',
  ])
    "CREATE TRIGGER ${table}_retain BEFORE DELETE ON $table BEGIN SELECT RAISE(ABORT,'recoverable_tombstone_required'); END",
];

// ALTER TABLE appends columns immediately before table constraints in
// sqlite_master, even though the executed statements are kept immutable above.
final _catalogExecutionSchemaStatements = [
  for (final sql in _prescriptionSchemaStatements)
    if (sql.startsWith('CREATE TABLE exercises '))
      sql.replaceFirst(
        'PRIMARY KEY(profile_id,id),',
        'execution_definition_bytes BLOB, PRIMARY KEY(profile_id,id),',
      )
    else if (sql.startsWith('CREATE TABLE day_template_items '))
      sql.replaceFirst(
        'FOREIGN KEY(profile_id,day_template_id)',
        'tracking_context_id TEXT, catalog_selection_bytes BLOB, catalog_targets_bytes BLOB, FOREIGN KEY(profile_id,day_template_id)',
      )
    else if (sql.startsWith('CREATE TABLE sets '))
      sql.replaceFirst(
        'FOREIGN KEY(profile_id,session_id)',
        'tracking_context_id TEXT, catalog_set_bytes BLOB, block_id TEXT, origin_slot_id TEXT, origin_slot_revision INTEGER, FOREIGN KEY(profile_id,session_id)',
      )
    else
      sql,
  ...catalogExecutionMigrationStatements.where(
    (sql) => !sql.startsWith('ALTER TABLE '),
  ),
];

/// The version whose migration adds the catalog bytes columns: an exercise's
/// execution definition, a plan slot's selection and a set's evidence. Below
/// it no row can carry catalog bytes.
const catalogExecutionVersion = 5;

SchemaRegistry catalogExecutionSchemaRegistry() => SchemaRegistry(
  forward: [
    ...prescriptionSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: catalogExecutionVersion,
      statements: catalogExecutionMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_catalogExecutionSchemaStatements),
    ),
  ],
);

final remoteRecoveryMigrationStatements = <String>[
  '''CREATE TABLE animus_remote_attachments (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), attachment_id TEXT NOT NULL,
    binding_bytes BLOB NOT NULL, binding_hash TEXT NOT NULL,
    recovery_generation TEXT, state TEXT NOT NULL CHECK(state IN ('ready','capture_pending','recovery_required')),
    revision INTEGER NOT NULL CHECK(revision>=1), archive_id TEXT, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,attachment_id), UNIQUE(profile_id,binding_hash),
    FOREIGN KEY(profile_id,archive_id) REFERENCES animus_recovery_archives(profile_id,archive_id) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE animus_operation_origins (
    profile_id TEXT NOT NULL, family TEXT NOT NULL, operation_id TEXT NOT NULL,
    attachment_id TEXT, operation_generation TEXT NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,family,operation_id),
    FOREIGN KEY(profile_id,family,operation_id) REFERENCES operations(profile_id,family,operation_id),
    FOREIGN KEY(profile_id,attachment_id) REFERENCES animus_remote_attachments(profile_id,attachment_id))''',
  '''CREATE TABLE animus_exchange_intents (
    profile_id TEXT NOT NULL, exchange_id TEXT NOT NULL, attachment_id TEXT NOT NULL,
    owner_id TEXT NOT NULL, path_kind TEXT NOT NULL CHECK(path_kind IN ('discovery','directRead','action','operationStatus')),
    method TEXT NOT NULL CHECK(method IN ('GET','POST')), request_generation TEXT,
    operation_generation TEXT, family TEXT, operation_id TEXT, attempt_id TEXT,
    dataset TEXT, target_id TEXT, request_hash TEXT, attachment_revision INTEGER NOT NULL,
    state TEXT NOT NULL CHECK(state IN ('pending','settled','archived')), archive_id TEXT,
    created_at TEXT NOT NULL, PRIMARY KEY(profile_id,exchange_id),
    FOREIGN KEY(profile_id,attachment_id) REFERENCES animus_remote_attachments(profile_id,attachment_id),
    FOREIGN KEY(profile_id,archive_id) REFERENCES animus_recovery_archives(profile_id,archive_id) DEFERRABLE INITIALLY DEFERRED)''',
  "CREATE UNIQUE INDEX animus_one_pending_exchange ON animus_exchange_intents(profile_id,attachment_id) WHERE state='pending'",
  '''CREATE TABLE animus_recovery_archives (
    profile_id TEXT NOT NULL, archive_id TEXT NOT NULL, attachment_id TEXT NOT NULL,
    recovery_generation TEXT, covered_bytes BLOB NOT NULL, manifest_bytes BLOB NOT NULL,
    covered_hash TEXT NOT NULL, manifest_hash TEXT NOT NULL, created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,archive_id),
    FOREIGN KEY(profile_id,attachment_id) REFERENCES animus_remote_attachments(profile_id,attachment_id))''',
  '''CREATE TABLE animus_response_evidence (
    profile_id TEXT NOT NULL, evidence_id TEXT NOT NULL, exchange_id TEXT NOT NULL,
    response_generation TEXT, http_status INTEGER NOT NULL CHECK(http_status BETWEEN 100 AND 599),
    body_bytes BLOB NOT NULL, received_at TEXT NOT NULL, PRIMARY KEY(profile_id,evidence_id),
    FOREIGN KEY(profile_id,exchange_id) REFERENCES animus_exchange_intents(profile_id,exchange_id))''',
  '''CREATE TABLE animus_recovery_stages (
    profile_id TEXT NOT NULL, stage_id TEXT NOT NULL, attachment_id TEXT NOT NULL,
    recovery_generation TEXT NOT NULL, inventory_bytes BLOB NOT NULL,
    state TEXT NOT NULL CHECK(state IN ('staging','verified','invalid')), created_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,stage_id),
    FOREIGN KEY(profile_id,attachment_id) REFERENCES animus_remote_attachments(profile_id,attachment_id))''',
  '''CREATE TABLE animus_recovery_stage_rows (
    profile_id TEXT NOT NULL, stage_id TEXT NOT NULL, dataset TEXT NOT NULL, target_id TEXT NOT NULL,
    availability TEXT NOT NULL CHECK(availability IN ('available','missing','denied')),
    record_bytes BLOB, PRIMARY KEY(profile_id,stage_id,dataset,target_id),
    FOREIGN KEY(profile_id,stage_id) REFERENCES animus_recovery_stages(profile_id,stage_id))''',
  for (final table in remoteRecoveryTables)
    "CREATE TRIGGER ${table}_retain BEFORE DELETE ON $table BEGIN SELECT RAISE(ABORT,'remote_recovery_evidence_retained'); END",
  for (final table in [
    'animus_operation_origins',
    'animus_recovery_archives',
    'animus_response_evidence',
  ])
    "CREATE TRIGGER ${table}_immutable BEFORE UPDATE ON $table BEGIN SELECT RAISE(ABORT,'immutable_remote_recovery_evidence'); END",
  '''CREATE TRIGGER animus_attachment_binding_immutable BEFORE UPDATE ON animus_remote_attachments
    WHEN NEW.profile_id IS NOT OLD.profile_id OR NEW.attachment_id IS NOT OLD.attachment_id
      OR NEW.binding_bytes IS NOT OLD.binding_bytes OR NEW.binding_hash IS NOT OLD.binding_hash
      OR NEW.created_at IS NOT OLD.created_at OR NEW.revision<=OLD.revision
    BEGIN SELECT RAISE(ABORT,'immutable_remote_attachment'); END''',
  '''CREATE TRIGGER animus_exchange_immutable BEFORE UPDATE ON animus_exchange_intents
    WHEN OLD.state<>'pending' OR NEW.state NOT IN ('settled','archived')
      OR NEW.profile_id IS NOT OLD.profile_id OR NEW.exchange_id IS NOT OLD.exchange_id
      OR NEW.attachment_id IS NOT OLD.attachment_id OR NEW.owner_id IS NOT OLD.owner_id
      OR NEW.path_kind IS NOT OLD.path_kind OR NEW.method IS NOT OLD.method
      OR NEW.request_generation IS NOT OLD.request_generation OR NEW.operation_generation IS NOT OLD.operation_generation
      OR NEW.family IS NOT OLD.family OR NEW.operation_id IS NOT OLD.operation_id OR NEW.attempt_id IS NOT OLD.attempt_id
      OR NEW.dataset IS NOT OLD.dataset OR NEW.target_id IS NOT OLD.target_id OR NEW.request_hash IS NOT OLD.request_hash
      OR NEW.attachment_revision IS NOT OLD.attachment_revision OR NEW.created_at IS NOT OLD.created_at
      OR (NEW.state='archived')<>(NEW.archive_id IS NOT NULL)
    BEGIN SELECT RAISE(ABORT,'immutable_remote_exchange'); END''',
  "INSERT INTO animus_operation_origins SELECT DISTINCT profile_id,family,operation_id,NULL,'00000000-0000-0000-0000-000000000000',attempted_at FROM operation_attempts WHERE 1 ON CONFLICT DO NOTHING",
  '''WITH selections AS (
    SELECT profile_id,CASE WHEN json_valid(CAST(payload_bytes AS TEXT)) THEN CAST(payload_bytes AS TEXT) ELSE '{}' END AS payload,updated_at
    FROM local_state WHERE state_kind='semanticSetting' AND state_key LIKE 'animus.native-workout.selection/1/%'
  ), prepared AS (
    SELECT profile_id,json_extract(payload,'\$.finish.operation_id') AS operation_id,updated_at FROM selections
    UNION ALL
    SELECT s.profile_id,json_extract(CASE WHEN json_valid(c.value) THEN c.value ELSE '{}' END,'\$.action.operation_id'),s.updated_at
    FROM selections s,json_each(s.payload,'\$.definitions') d,
      json_each(CASE WHEN json_valid(d.value) THEN d.value ELSE '{}' END,'\$.chain') c
  ) INSERT INTO animus_operation_origins
    SELECT o.profile_id,o.family,o.operation_id,NULL,'00000000-0000-0000-0000-000000000000',p.updated_at
    FROM prepared p JOIN operations o ON o.profile_id=p.profile_id AND o.family='workouts' AND o.operation_id=p.operation_id
    WHERE 1 ON CONFLICT DO NOTHING''',
];

final _remoteRecoverySchemaStatements = [
  ..._catalogExecutionSchemaStatements,
  ...remoteRecoveryMigrationStatements.where((s) => s.startsWith('CREATE ')),
];

/// Only an unverified wrong-account attachment may leave the live tables, and
/// only under the release lease taken after its evidence was archived. The
/// release deletes its lease before COMMIT; a lease kept after its attachment
/// is gone fails the deferred FK at COMMIT. Verified evidence (a 2xx on any
/// non-discovery path) is never deletable, so through the immediate evidence
/// and intent FKs a verified attachment cannot leave even under a lease.
final attachmentReleaseMigrationStatements = <String>[
  '''CREATE TABLE animus_released_attachments (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), release_id TEXT NOT NULL,
    binding_hash TEXT, evidence_bytes BLOB NOT NULL, evidence_hash TEXT NOT NULL,
    release_count INTEGER NOT NULL CHECK(release_count>=1),
    exchange_count INTEGER NOT NULL CHECK(exchange_count>=0),
    first_released_at TEXT NOT NULL, last_released_at TEXT NOT NULL,
    PRIMARY KEY(profile_id,release_id))''',
  '''CREATE TABLE animus_attachment_release_leases (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id), attachment_id TEXT NOT NULL,
    attachment_revision INTEGER NOT NULL, PRIMARY KEY(profile_id,attachment_id),
    FOREIGN KEY(profile_id,attachment_id) REFERENCES animus_remote_attachments(profile_id,attachment_id) DEFERRABLE INITIALLY DEFERRED)''',
  "CREATE TRIGGER animus_released_attachments_retain BEFORE DELETE ON animus_released_attachments BEGIN SELECT RAISE(ABORT,'remote_recovery_evidence_retained'); END",
  '''CREATE TRIGGER animus_released_attachments_immutable BEFORE UPDATE ON animus_released_attachments
    WHEN NEW.profile_id IS NOT OLD.profile_id OR NEW.release_id IS NOT OLD.release_id
      OR NEW.binding_hash IS NOT OLD.binding_hash OR NEW.evidence_bytes IS NOT OLD.evidence_bytes
      OR NEW.evidence_hash IS NOT OLD.evidence_hash OR NEW.first_released_at IS NOT OLD.first_released_at
      OR NEW.release_count<=OLD.release_count OR NEW.exchange_count<OLD.exchange_count
    BEGIN SELECT RAISE(ABORT,'immutable_remote_recovery_evidence'); END''',
  for (final table in _releasableTables) 'DROP TRIGGER ${table}_retain',
  '''CREATE TRIGGER animus_remote_attachments_retain BEFORE DELETE ON animus_remote_attachments
    WHEN OLD.state<>'ready' OR OLD.archive_id IS NOT NULL OR NOT EXISTS (
      SELECT 1 FROM animus_attachment_release_leases l WHERE l.profile_id=OLD.profile_id
        AND l.attachment_id=OLD.attachment_id AND l.attachment_revision=OLD.revision)
    BEGIN SELECT RAISE(ABORT,'remote_recovery_evidence_retained'); END''',
  '''CREATE TRIGGER animus_exchange_intents_retain BEFORE DELETE ON animus_exchange_intents
    WHEN OLD.state<>'settled' OR NOT EXISTS (
      SELECT 1 FROM animus_attachment_release_leases l WHERE l.profile_id=OLD.profile_id
        AND l.attachment_id=OLD.attachment_id)
    BEGIN SELECT RAISE(ABORT,'remote_recovery_evidence_retained'); END''',
  '''CREATE TRIGGER animus_response_evidence_retain BEFORE DELETE ON animus_response_evidence
    WHEN NOT EXISTS (
      SELECT 1 FROM animus_exchange_intents i JOIN animus_attachment_release_leases l
        ON l.profile_id=i.profile_id AND l.attachment_id=i.attachment_id
      WHERE i.profile_id=OLD.profile_id AND i.exchange_id=OLD.exchange_id AND i.state='settled'
        AND (i.path_kind='discovery' OR OLD.http_status NOT BETWEEN 200 AND 299))
    BEGIN SELECT RAISE(ABORT,'remote_recovery_evidence_retained'); END''',
];
const _releasableTables = [
  'animus_remote_attachments',
  'animus_exchange_intents',
  'animus_response_evidence',
];

final _attachmentReleaseSchemaStatements = [
  for (final sql in _remoteRecoverySchemaStatements)
    if (!_releasableTables.any(
      (table) => sql.startsWith('CREATE TRIGGER ${table}_retain '),
    ))
      sql,
  ...attachmentReleaseMigrationStatements.where((s) => s.startsWith('CREATE ')),
];

/// Version 7: every migration through the remote attachment release.
SchemaRegistry attachmentReleaseSchemaRegistry() => SchemaRegistry(
  forward: [
    ...catalogExecutionSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: 6,
      statements: remoteRecoveryMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_remoteRecoverySchemaStatements),
    ),
    ForwardMigration(
      version: 7,
      statements: attachmentReleaseMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_attachmentReleaseSchemaStatements),
    ),
  ],
);

/// The version the pre-catalog compatibility views leave the schema. Its
/// migration alone runs under the legacy-profile recheck and the per-table
/// row digest comparison (spec D6): it changes no table row.
const compatViewRemovalVersion = 8;

/// Migration 8 drops migration 3's three compatibility views and nothing
/// else. Legacy columns stay, inert.
const compatViewRemovalMigrationStatements = [
  'DROP VIEW reps_compat1_captured',
  'DROP VIEW reps_compat1_legacy_server',
  'DROP VIEW reps_compat1_legacy_local',
];

final _compatViewRemovalSchemaStatements = [
  for (final sql in _attachmentReleaseSchemaStatements)
    if (!workflowMigrationStatements
        .where((view) => view.startsWith('CREATE VIEW '))
        .contains(sql))
      sql,
];

/// Version 8: every migration, ending with the compatibility view removal.
SchemaRegistry compatViewRemovalSchemaRegistry() => SchemaRegistry(
  forward: [
    ...attachmentReleaseSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: compatViewRemovalVersion,
      statements: compatViewRemovalMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_compatViewRemovalSchemaStatements),
    ),
  ],
);

/// The version that marks a profile which may hold compact catalog set
/// evidence (storage footprint D8): `alkion-catalog-set` version 2, selection
/// pins and hashed exact-context keys. Its migration has no statement and
/// leaves the schema shape of version 8: it only raises `user_version`, so a
/// schema-8 build refuses such a store or a backup of it as newer.
const storageFootprintVersion = 9;

/// Version 9: every migration, ending with the storage footprint marker.
SchemaRegistry storageFootprintSchemaRegistry() => SchemaRegistry(
  forward: [
    ...compatViewRemovalSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: storageFootprintVersion,
      statements: const [],
      expectedSchemaDigest: schemaSqlDigest(_compatViewRemovalSchemaStatements),
    ),
  ],
);

/// The version that adds the sync engine's storage (sync engine plan E2):
/// tables, indexes and triggers only. No existing table changes shape and no
/// existing row is rewritten or deleted; the open compares every existing
/// table's row digests before and after inside the migration transaction.
const syncEngineVersion = 10;

const _syncCollections =
    "CHECK(collection IN ('exercises','splits','workouts','bodyweight','goals','settings'))";

/// Migration 10. Sync state lives per server and account in
/// `sync_accounts`; the other sync-state tables name an account by its
/// `account_ref` through a deferred key. A frozen change's bytes and its
/// answer are immutable evidence: an update always fails, and a delete only
/// succeeds once its account row is gone in the same transaction (the purge
/// of the whole account's sync state, which backup and restore use). The
/// setting revisions are seeded from the stored settings and the finish
/// times from the journal's finish actions; a trigger keeps the finish
/// times for new finishes. A finish time with no operation belongs to a
/// workout that a server record brought: it was finished elsewhere. An
/// account row also keeps the collections its last session named, so the
/// engine sees one appear.
final syncEngineMigrationStatements = <String>[
  '''CREATE TABLE sync_accounts (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id),
    account_ref INTEGER NOT NULL CHECK(account_ref>=1),
    server_address TEXT NOT NULL, server_id TEXT NOT NULL, account_id TEXT NOT NULL,
    epoch TEXT, feed_cursor TEXT, last_success_at TEXT, last_full_check_at TEXT,
    first_connection_done INTEGER NOT NULL CHECK(first_connection_done IN (0,1)),
    record_position INTEGER NOT NULL CHECK(record_position>=0),
    setting_position INTEGER NOT NULL CHECK(setting_position>=0),
    merge_answer TEXT CHECK(merge_answer IN ('merge','decline')), merge_answered_at TEXT,
    collections TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    CHECK((merge_answer IS NULL)=(merge_answered_at IS NULL)),
    PRIMARY KEY(profile_id,account_ref),
    UNIQUE(profile_id,server_address,server_id,account_id))''',
  '''CREATE TABLE sync_records (
    profile_id TEXT NOT NULL, account_ref INTEGER NOT NULL,
    collection TEXT NOT NULL $_syncCollections, wire_id TEXT NOT NULL,
    local_kind TEXT CHECK(local_kind IN ('exercise','trainingDay','workout','bodyweight','muscleTarget','setting')),
    local_id TEXT, server_version TEXT, server_deleted INTEGER CHECK(server_deleted IN (0,1)),
    settled_revisions BLOB, settled_at TEXT, matched_revisions BLOB,
    rejected_change_id TEXT, rejected_reason TEXT, rejected_detail BLOB, rejected_at TEXT,
    missing_since TEXT, updated_at TEXT NOT NULL,
    CHECK((local_kind IS NULL)=(local_id IS NULL)),
    CHECK((server_version IS NULL)=(server_deleted IS NULL)),
    CHECK((settled_revisions IS NULL)=(settled_at IS NULL)),
    CHECK((rejected_reason IS NULL)=(rejected_at IS NULL)),
    PRIMARY KEY(profile_id,account_ref,collection,wire_id),
    FOREIGN KEY(profile_id,account_ref) REFERENCES sync_accounts(profile_id,account_ref) DEFERRABLE INITIALLY DEFERRED)''',
  'CREATE INDEX sync_records_local ON sync_records(profile_id,account_ref,local_kind,local_id)',
  '''CREATE TABLE sync_changes (
    profile_id TEXT NOT NULL, change_id TEXT NOT NULL, account_ref INTEGER NOT NULL,
    collection TEXT NOT NULL $_syncCollections, wire_id TEXT NOT NULL,
    base_version TEXT, change_bytes BLOB NOT NULL, local_revisions BLOB NOT NULL,
    frozen_at TEXT NOT NULL, base_deleted INTEGER CHECK(base_deleted IN (0,1)),
    CHECK(base_version IS NOT NULL OR base_deleted IS NULL),
    PRIMARY KEY(profile_id,change_id),
    FOREIGN KEY(profile_id,account_ref) REFERENCES sync_accounts(profile_id,account_ref) DEFERRABLE INITIALLY DEFERRED)''',
  'CREATE INDEX sync_changes_record ON sync_changes(profile_id,account_ref,collection,wire_id)',
  '''CREATE TABLE sync_change_answers (
    profile_id TEXT NOT NULL, change_id TEXT NOT NULL, answer_bytes BLOB NOT NULL,
    answered_at TEXT NOT NULL, PRIMARY KEY(profile_id,change_id),
    FOREIGN KEY(profile_id,change_id) REFERENCES sync_changes(profile_id,change_id))''',
  '''CREATE TABLE sync_change_states (
    profile_id TEXT NOT NULL, change_id TEXT NOT NULL,
    state TEXT NOT NULL CHECK(state IN ('waiting','sent','answered','retired')),
    sent_at TEXT, updated_at TEXT NOT NULL, PRIMARY KEY(profile_id,change_id),
    FOREIGN KEY(profile_id,change_id) REFERENCES sync_changes(profile_id,change_id))''',
  'CREATE INDEX sync_change_states_state ON sync_change_states(profile_id,state)',
  '''CREATE TABLE sync_kept_aside (
    profile_id TEXT NOT NULL, account_ref INTEGER NOT NULL,
    collection TEXT NOT NULL $_syncCollections, wire_id TEXT NOT NULL,
    server_version TEXT NOT NULL, record_bytes BLOB NOT NULL,
    reason TEXT NOT NULL CHECK(reason IN ('local_work','missing_dependency','unknown_body','malformed_body')),
    kept_at TEXT NOT NULL, PRIMARY KEY(profile_id,account_ref,collection,wire_id),
    FOREIGN KEY(profile_id,account_ref) REFERENCES sync_accounts(profile_id,account_ref) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE sync_revision_origins (
    profile_id TEXT NOT NULL, kind TEXT NOT NULL, record_id TEXT NOT NULL,
    revision INTEGER NOT NULL, server_address TEXT NOT NULL, server_id TEXT NOT NULL,
    account_id TEXT NOT NULL, collection TEXT NOT NULL $_syncCollections,
    wire_id TEXT NOT NULL, server_version TEXT NOT NULL, applied_at TEXT NOT NULL,
    edited_at TEXT, label INTEGER CHECK(label IS NULL OR label>=1), epoch TEXT,
    PRIMARY KEY(profile_id,kind,record_id,revision),
    FOREIGN KEY(profile_id,kind,record_id,revision) REFERENCES record_revisions(profile_id,kind,record_id,revision) DEFERRABLE INITIALLY DEFERRED)''',
  '''CREATE TABLE sync_setting_revisions (
    profile_id TEXT NOT NULL REFERENCES profile_state(profile_id),
    position INTEGER NOT NULL CHECK(position>=1), setting_key TEXT NOT NULL,
    value_json TEXT NOT NULL, edited_at TEXT NOT NULL,
    origin TEXT NOT NULL CHECK(origin IN ('migration','local','server')),
    server_version TEXT, CHECK((origin='server')=(server_version IS NOT NULL)),
    PRIMARY KEY(profile_id,position))''',
  'CREATE INDEX sync_setting_revisions_key ON sync_setting_revisions(profile_id,setting_key,position)',
  '''CREATE TABLE sync_finish_times (
    profile_id TEXT NOT NULL, workout_id TEXT NOT NULL, family TEXT,
    operation_id TEXT, evidence_json TEXT NOT NULL,
    CHECK((family IS NULL)=(operation_id IS NULL)),
    PRIMARY KEY(profile_id,workout_id),
    FOREIGN KEY(profile_id,family,operation_id) REFERENCES operations(profile_id,family,operation_id))''',
  for (final table in const [
    'sync_revision_origins',
    'sync_setting_revisions',
    'sync_finish_times',
  ])
    ..._immutable(table),
  "CREATE TRIGGER sync_changes_update_immutable BEFORE UPDATE ON sync_changes BEGIN SELECT RAISE(ABORT,'immutable_sync_change'); END",
  "CREATE TRIGGER sync_change_answers_update_immutable BEFORE UPDATE ON sync_change_answers BEGIN SELECT RAISE(ABORT,'immutable_sync_change'); END",
  '''CREATE TRIGGER sync_changes_retain BEFORE DELETE ON sync_changes
    WHEN EXISTS (SELECT 1 FROM sync_accounts a WHERE a.profile_id=OLD.profile_id AND a.account_ref=OLD.account_ref)
    BEGIN SELECT RAISE(ABORT,'immutable_sync_change'); END''',
  for (final table in const ['sync_change_answers', 'sync_change_states'])
    '''CREATE TRIGGER ${table}_retain BEFORE DELETE ON $table
    WHEN EXISTS (SELECT 1 FROM sync_changes c JOIN sync_accounts a ON a.profile_id=c.profile_id AND a.account_ref=c.account_ref
      WHERE c.profile_id=OLD.profile_id AND c.change_id=OLD.change_id)
    BEGIN SELECT RAISE(ABORT,'immutable_sync_change'); END''',
  '''CREATE TRIGGER sync_change_states_insert BEFORE INSERT ON sync_change_states
    WHEN NEW.state<>'waiting' BEGIN SELECT RAISE(ABORT,'sync_change_state'); END''',
  '''CREATE TRIGGER sync_change_states_update BEFORE UPDATE ON sync_change_states
    WHEN OLD.state IN ('answered','retired') OR NEW.state='waiting'
      OR NEW.profile_id IS NOT OLD.profile_id OR NEW.change_id IS NOT OLD.change_id
      OR (NEW.state='answered')<>EXISTS (SELECT 1 FROM sync_change_answers s
        WHERE s.profile_id=NEW.profile_id AND s.change_id=NEW.change_id)
    BEGIN SELECT RAISE(ABORT,'sync_change_state'); END''',
  r'''CREATE TRIGGER sync_finish_times_record AFTER INSERT ON operations
    WHEN NEW.target_kind='workout' AND NEW.base_local_revision=0
      AND NEW.action IN ('catalogWorkoutFinish','workoutFinish')
    BEGIN INSERT OR IGNORE INTO sync_finish_times
      SELECT NEW.profile_id,NEW.target_id,NEW.family,NEW.operation_id,input->'$.input.finish_time_evidence'
      FROM (SELECT CASE WHEN json_valid(CAST(NEW.input_bytes AS TEXT)) THEN CAST(NEW.input_bytes AS TEXT) ELSE '{}' END AS input)
      WHERE json_type(input,'$.input.finish_time_evidence')='object'; END''',
  r'''INSERT OR IGNORE INTO sync_finish_times
    SELECT profile_id,target_id,family,operation_id,input->'$.input.finish_time_evidence'
    FROM (SELECT profile_id,target_id,family,operation_id,
        CASE WHEN json_valid(CAST(input_bytes AS TEXT)) THEN CAST(input_bytes AS TEXT) ELSE '{}' END AS input
      FROM operations WHERE target_kind='workout' AND base_local_revision=0
        AND action IN ('catalogWorkoutFinish','workoutFinish'))
    WHERE 'object'=json_type(input,'$.input.finish_time_evidence')''',
  r'''WITH synced(state_key,setting_key,ord) AS (VALUES
      ('settings','profile_name',1),('units','unit',2),('settings','mode',3),
      ('settings','accent',4),('settings','locale',5),('settings','body_style',6),
      ('settings','rest_compound_seconds',7),('settings','rest_isolation_seconds',8),
      ('settings','training_rep_entry',9),('settings','training_rir_controls',10),
      ('settings','training_muscle_targets',11),('settings','bodyweight_goal',12)),
    stored AS (SELECT profile_id,state_key,updated_at,
        CASE WHEN json_valid(CAST(payload_bytes AS TEXT)) THEN CAST(payload_bytes AS TEXT) ELSE '{}' END AS payload
      FROM local_state WHERE state_kind='semanticSetting' AND state_key IN ('settings','units'))
    INSERT INTO sync_setting_revisions
    SELECT s.profile_id,ROW_NUMBER() OVER (ORDER BY s.profile_id,k.ord),k.setting_key,
      s.payload->('$.'||k.setting_key),
      CASE WHEN s.updated_at GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9].[0-9][0-9][0-9]*Z'
        THEN substr(s.updated_at,1,23)||'Z'
        ELSE COALESCE(strftime('%Y-%m-%dT%H:%M:%fZ',s.updated_at),strftime('%Y-%m-%dT%H:%M:%fZ','now')) END,
      'migration',NULL
    FROM stored s JOIN synced k ON k.state_key=s.state_key
    WHERE json_type(s.payload,'$.'||k.setting_key) IS NOT NULL''',
];

final _syncEngineSchemaStatements = [
  ..._compatViewRemovalSchemaStatements,
  ...syncEngineMigrationStatements.where((s) => s.startsWith('CREATE ')),
];

/// Version 10: every migration, ending with the sync engine's storage.
SchemaRegistry syncEngineSchemaRegistry() => SchemaRegistry(
  forward: [
    ...storageFootprintSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: syncEngineVersion,
      statements: syncEngineMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_syncEngineSchemaStatements),
    ),
  ],
);

/// The version that adds supersets and planned drops (supersets and drop sets
/// S5): three nullable columns. It changes no row. The drops a set has lie in
/// its evidence and need no column.
const supersetsVersion = 11;

const supersetsMigrationStatements = [
  'ALTER TABLE day_template_items ADD COLUMN superset_id TEXT',
  'ALTER TABLE day_template_items ADD COLUMN target_drops INTEGER',
  'ALTER TABLE sets ADD COLUMN superset_id TEXT',
];

/// The columns migration 11 adds. A row that uses none is written without
/// them, so a revision payload may leave them out: absent is null.
const supersetsColumns = {'superset_id', 'target_drops'};

final _supersetsSchemaStatements = [
  for (final sql in _syncEngineSchemaStatements)
    if (sql.startsWith('CREATE TABLE day_template_items '))
      sql.replaceFirst(
        'FOREIGN KEY(profile_id,day_template_id)',
        'superset_id TEXT, target_drops INTEGER, FOREIGN KEY(profile_id,day_template_id)',
      )
    else if (sql.startsWith('CREATE TABLE sets '))
      sql.replaceFirst(
        'FOREIGN KEY(profile_id,session_id)',
        'superset_id TEXT, FOREIGN KEY(profile_id,session_id)',
      )
    else
      sql,
];

/// Version 11: every migration, ending with supersets and planned drops.
SchemaRegistry supersetsSchemaRegistry() => SchemaRegistry(
  forward: [
    ...syncEngineSchemaRegistry().migrations.skip(1),
    ForwardMigration(
      version: supersetsVersion,
      statements: supersetsMigrationStatements,
      expectedSchemaDigest: schemaSqlDigest(_supersetsSchemaStatements),
    ),
  ],
);

/// The production registry, kept under its historical name for its callers:
/// the full chain at [currentSchemaVersion].
SchemaRegistry remoteRecoverySchemaRegistry() => supersetsSchemaRegistry();
