import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog_ui/catalog_runtime_state.dart';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:alkion/data/active_session_draft.dart';
import 'package:alkion/data/finished_session_store.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/domain/catalog_execution.dart';
import 'package:alkion/domain/evidence.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/data/models.dart';
import 'package:alkion/identity/identity_service.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/active_session_controller.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/settings/bodyweight_goal.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/util/dates.dart';
import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/session/session_header.dart';
import 'app_fonts.dart';
import 'catalog_rows.dart';
import 'layout_expect.dart';
import 'pump_until.dart';
import 'synthetic_catalog.dart';

export 'synthetic_catalog.dart';

// ── Long names: the seeds that broke the layout in the critique ─────────────

const longExercise =
    'Single-Arm Cable Lateral Raise with Wrist Strap (Behind Back)';
const longExercise2 =
    'Kurzhantel-Schrägbankdrücken mit neutralem Griff und Pause';
const longDay = 'Oberkörper Schwerpunkt Brust & Schultern';
const longFocus = 'Brust · Schultern · Trizeps · Vorderer Delta';
const unscheduledLongDay = 'Beine und Gesäß mit Schwerpunkt Hinterseite';

// ── Conditions the layout must hold at ──────────────────────────────────────

typedef LayoutCondition = ({double width, double textScale, Locale locale});

final List<LayoutCondition> layoutConditions = [
  for (final width in const [320.0, 412.0])
    for (final textScale in const [1.0, 2.0])
      for (final code in const ['en', 'de', 'it'])
        (width: width, textScale: textScale, locale: Locale(code)),
];

String describeCondition(LayoutCondition c) =>
    '${c.width.round()}dp ${c.textScale}x ${c.locale.languageCode}';

class ScreenHarness {
  Directory? _dir;
  WidgetTester? _tester;
  FixtureDatabase? _db;
  late Zone _zone;
  FixtureDatabase get database => _db!;
  late UnitService units;
  late SettingsService settings;
  late IdentityService _identity;
  SessionManager? _manager;
  SessionManager get manager => _manager!;
  CatalogRuntimeState? _catalog;

  /// The real catalog runtime over this store, when opened with a catalog.
  CatalogRuntimeState get catalog =>
      _catalog ?? (throw StateError('Harness opened without a catalog'));

  /// Opens and seeds a disposable store at the app's current schema
  /// ([FixtureDatabase.open]). With [catalog], [seed] may create
  /// catalog-bound and custom exercises through the production repository
  /// (`seedCatalogExercise`, `seedCustomExercise`, or `seedExercise` with
  /// `catalog:`), and after seeding a real [CatalogRuntimeState] is
  /// initialized over the store, as the app does at startup. [wrap] then
  /// provides it above the MaterialApp, so pushed routes see it too.
  Future<void> open(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    Future<void> Function(FixtureDatabase) seed = seedLong,
    DateTime? lastSyncedAt,
    CatalogBundle? catalog,
  }) async {
    _tester = tester;
    await tester.runAsync(() async {
      _zone = Zone.current;
      final dir = await Directory.systemTemp.createTemp('alkion-screen-');
      _dir = dir;
      final d = await FixtureDatabase.open(dir);
      _db = d;
      await seed(d);
      final local = RealZoneDatabase(d, _zone);
      if (catalog != null) {
        final state = CatalogRuntimeState(catalog, local);
        _catalog = state;
        await state.initialize();
      }
      units = UnitService.local(local);
      settings = SettingsService.local(local);
      await units.load();
      await settings.load();
      if (prefs['unit'] == 'lb' || prefs['units.unit'] == 'lb') {
        units.setUnit(Unit.lb);
        await units.flushPersistence();
      }
      if (prefs['settings.profile_name'] case final String name) {
        await settings.setProfileName(name);
      }
      if (prefs['settings.bodyweight_goal'] case final String name) {
        await settings.setBodyweightGoal(
          BodyweightGoal.values.singleWhere((goal) => goal.name == name),
        );
      }
      _identity = IdentityService.local(local);
      await _identity.load();
      await _identity.completeOnboarding();
      _manager = SessionManager(
        draftStore: DraftStore.local(local),
        finishedStore: FinishedSessionStore.local(local),
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => dir.path,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/package_info'),
        (call) async => <String, dynamic>{
          'appName': 'Alkion Dev',
          'packageName': 'dev.animusstudio.alkion.dev',
          'version': '0.16.0',
          'buildNumber': '34',
          'buildSignature': '',
        },
      );
      await initializeDateFormatting();
      await preloadAppFonts();
    });
  }

  Widget wrap(
    Widget home, {
    Locale locale = const Locale('en'),
    List<SingleChildWidget> extra = const [],
  }) => MultiProvider(
    providers: [
      Provider<LocalDatabase>.value(value: RealZoneDatabase(database, _zone)),
      Provider<DomainRecovery>.value(
        value: DomainRecovery(() => _zone.run(database.store.recover)),
      ),
      ChangeNotifierProvider<UnitService>.value(value: units),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<IdentityService>.value(value: _identity),
      ChangeNotifierProvider<SessionManager>.value(value: _manager!),
      ...extra,
    ],
    child: _catalogScope(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.dark, accents[0]),
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    ),
  );
  Widget _catalogScope(Widget app) => switch (_catalog) {
    final state? => CatalogScope(state: state, child: app),
    null => app,
  };
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settleReal(tester, ticks: 5);
  }

  Future<void> close() async {
    Future<void> closeOwned() async {
      _manager?.dispose();
      _manager = null;
      if (_catalog case final state?) {
        _catalog = null;
        // Recents and favorites persist in the background; let the last
        // write finish before the store closes.
        await state.flushPersistence().catchError((Object _) {});
        state.dispose();
      }
      final archive = Platform.environment['ALKION_FIXTURE_ARCHIVE'];
      if (archive != null && _db != null && _dir != null) {
        await File(
          '${_dir!.path}/final.inventory.json',
        ).writeAsString(jsonEncode(await _db!.store.inventory()), flush: true);
      }
      await _db?.close();
      _db = null;
      if (_dir != null) {
        if (archive != null) {
          final root = _dir!;
          if (!root.path.startsWith(
            '${Directory.systemTemp.path}/alkion-screen-',
          )) {
            throw StateError('Unowned fixture directory');
          }
          final destination = Directory(
            '$archive/${root.uri.pathSegments.where((s) => s.isNotEmpty).last}',
          );
          if (await destination.exists()) {
            throw StateError('Fixture archive already exists');
          }
          final hashes = <String, Object?>{};
          Future<void> copy(Directory from, Directory to) async {
            await to.create(recursive: true);
            await for (final item in from.list(followLinks: false)) {
              final name = item.uri.pathSegments
                  .where((s) => s.isNotEmpty)
                  .last;
              if (item is Directory) {
                await copy(item, Directory('${to.path}/$name'));
              } else if (item is File) {
                final original = await item.readAsBytes();
                final target = await item.copy('${to.path}/$name');
                final written = await target.readAsBytes();
                final hash = sha256.convert(original).toString(),
                    copied = sha256.convert(written).toString();
                if (hash != copied || original.length != written.length) {
                  throw StateError('Fixture archive verification failed');
                }
                hashes[item.path.substring(root.path.length + 1)] = {
                  'bytes': original.length,
                  'sha256': hash,
                  'verified_archive_sha256': copied,
                };
              } else {
                throw StateError('Unexpected fixture artifact');
              }
            }
          }

          await copy(root, destination);
          await File(
            '${destination.path}/archive-verification.json',
          ).writeAsString(jsonEncode(hashes), flush: true);
        }
        await _dir!.delete(recursive: true);
      }
      _dir = null;
    }

    final tester = _tester;
    _tester = null;
    if (tester != null) {
      await tester.runAsync(closeOwned);
    } else {
      await closeOwned();
    }
  }
}

const syncOnPrefs = <String, Object>{};
Future<Object> signedInAuth(WidgetTester tester) async => Object();

/// Synthetic fixture builder over the production store. It executes each legacy
/// seed statement against a temporary table, then publishes revisioned records.
/// Runtime mutations must use the production repositories, never this adapter.
class FixtureDatabase extends RealZoneDatabase {
  FixtureDatabase(this.store) : super(store, Zone.current);
  final LocalStore store;

  /// Opens a disposable store under [root] at the app's current schema, as
  /// a production open does: an exercise, plan slot or set row written
  /// without catalog bytes is refused (`catalog_bytes_required`), so seeds
  /// write catalog or custom rows (`synthetic_catalog.dart`,
  /// `catalog_rows.dart`).
  static Future<FixtureDatabase> open(Directory root) async {
    final profile = await AlkionProfile.open(
      supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
    );
    return FixtureDatabase(
      await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: remoteRecoverySchemaRegistry(),
      ),
    );
  }

  Future<void> initialize() async {}
  Future<T> writeLock<T>(Future<T> Function(LocalTransaction) body) =>
      writeTransaction(body);
  Future<void> close() => store.close();

  /// Runs one synthetic seed statement against a staging copy of its table
  /// and publishes the resulting rows as revisioned records.
  ///
  /// Like the app's own writes ([requireCatalogBytes]), an exercise, plan
  /// slot or set row without catalog bytes is refused
  /// (`catalog_bytes_required`) before anything is published. A test that
  /// plants such a row on purpose uses [plantWithoutCatalogBytes].
  Future<void> execute(String sql, [List<Object?> args = const []]) =>
      _execute(sql, args, checked: true);

  /// The opt-out of [execute]'s catalog bytes refusal, for a test that plants
  /// an exercise, plan slot or set row without catalog bytes on purpose (the
  /// open-time legacy gate, the refusal's own tests, how a screen treats a
  /// row it should never see). [reason] says why, in one line.
  Future<void> plantWithoutCatalogBytes(
    String reason,
    String sql, [
    List<Object?> args = const [],
  ]) {
    if (reason.trim().isEmpty) {
      throw ArgumentError.value(reason, 'reason', 'Say why the row is planted');
    }
    return _execute(sql, args, checked: false);
  }

  Future<void> _execute(
    String sql,
    List<Object?> args, {
    required bool checked,
  }) => writeTransaction((tx) async {
    final match = RegExp(
      r'^(?:INSERT(?: OR REPLACE)? INTO|UPDATE|DELETE FROM)\s+(\w+)',
      caseSensitive: false,
    ).firstMatch(sql.trim());
    if (match == null) {
      throw StateError('Unsupported synthetic fixture statement: $sql');
    }
    final table = match[1]!, index = domainTables.indexOf(table);
    if (index < 0) {
      throw StateError('Only synthetic domain seed statements are supported');
    }
    final name = 'fixture_$table';
    await tx.execute('CREATE TEMP TABLE $name AS SELECT * FROM $table');
    final insert = sql.trimLeft().startsWith('INSERT');
    final suppliedColumns = insert
        ? RegExp(
                r'^\s*INSERT(?: OR REPLACE)? INTO\s+\w+\s*\(([^)]*)\)',
                caseSensitive: false,
              )
              .firstMatch(sql)
              ?.group(1)
              ?.split(',')
              .map(
                (name) => name
                    .trim()
                    .replaceAll('"', '')
                    .replaceAll('`', '')
                    .replaceAll('[', '')
                    .replaceAll(']', '')
                    .toLowerCase(),
              )
              .toSet()
        : null;
    if (insert) {
      await tx.execute('DELETE FROM $name');
    }
    await tx.execute(sql.replaceFirst(RegExp('\\b$table\\b'), name), args);
    final rows = await tx.getAll('SELECT * FROM $name');
    final prior = await tx.getAll('SELECT * FROM $table');
    for (final row in rows) {
      final ref = LocalRef(
        tx.profileId,
        RecordKind.values[index],
        row['id'] as String,
      );
      final fields = projectionFields(row);
      if (insert && table == 'day_templates') {
        // CTAS staging drops SQLite defaults and adds a synthetic NULL for
        // omitted columns. Preserve explicitly supplied NULL/unknown flags.
        if (suppliedColumns != null && !suppliedColumns.contains('is_active')) {
          fields.remove('is_active');
        }
        if (!fields.containsKey('is_active')) fields['is_active'] = 1;
      }
      if (table == 'sets') {
        final ex = LocalRef(
          tx.profileId,
          RecordKind.exercise,
          row['exercise_id'] as String,
        );
        if (await tx.record(ex) == null) {
          // A custom row with a synthetic definition and context, so the
          // store holds no exercise without catalog bytes.
          await _putFixture(tx, ex, {
            'name': ex.id,
            'is_template': 0,
            'plate_step_kg': '2.50',
            'execution_definition_bytes': syntheticDefinitionBytes(ex.id),
          });
          await putSyntheticContext(tx, ex.id, externalLoad: true);
        }
      }
      if (table == 'sessions' && row['day_template_id'] != null) {
        final day = LocalRef(
          tx.profileId,
          RecordKind.trainingDay,
          row['day_template_id'] as String,
        );
        if (await tx.record(day) == null) {
          fields['day_template_id'] = null;
        }
      }
      fields.removeWhere(
        (k, v) => v == null && {'ancestry_bytes', 'evidence_bytes'}.contains(k),
      );
      await _putFixture(
        tx,
        ref,
        fields,
        deleted: row['deleted'] == 1,
        checked: checked,
      );
    }
    if (!insert) {
      final ids = rows.map((r) => r['id']).toSet();
      for (final row in prior.where((r) => !ids.contains(r['id']))) {
        await _putFixture(
          tx,
          LocalRef(tx.profileId, RecordKind.values[index], row['id'] as String),
          projectionFields(row),
          deleted: true,
          checked: checked,
        );
      }
    }
    await tx.execute('DROP TABLE $name');
  });
}

// ── Tester helpers ──────────────────────────────────────────────────────────

/// A phone of [width]×[height] logical px at 2× density with status/nav
/// insets, at the given system text scale.
void setPhone(
  WidgetTester tester, {
  required double width,
  double height = 915,
  double textScale = 1.0,
}) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
  tester.view.padding = const FakeViewPadding(top: 64, bottom: 32);
  tester.view.viewPadding = const FakeViewPadding(top: 64, bottom: 32);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Pumps [ticks] settle ticks ([settleTick]): each lasts in real time until
/// the store calls in flight have landed, then moves fake time 50 ms. Before
/// a positive check or a tap, wait on the condition instead (`pumpUntil`,
/// `tapWhenReady` in `pump_until.dart`).
Future<void> settleReal(WidgetTester tester, {int ticks = 30}) async {
  for (var i = 0; i < ticks; i++) {
    await settleTick(tester);
  }
}

/// Text or rich text under [within] that contains any of [needles].
Finder textWithAnyOf(Finder within, List<String> needles) => find.descendant(
  of: within,
  matching: find.byWidgetPredicate((w) {
    final text = switch (w) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(),
      RichText(:final text) => text.toPlainText(),
      _ => null,
    };
    return text != null && needles.any(text.contains);
  }),
);

/// Pumps settle ticks until [marker] is built (at most [timeout], wall
/// clock), then asserts it is: a layout check on a still-loading screen
/// proves nothing.
Future<void> settleUntilFound(
  WidgetTester tester,
  Finder marker, {
  required String where,
  Duration timeout = waitDeadline,
}) async {
  // At least the 150 ticks this wait had before it got a deadline: on a slow
  // machine the deadline alone would allow fewer ticks, so less fake time.
  final clock = Stopwatch()..start();
  var ticks = 0;
  while (marker.evaluate().isEmpty &&
      (ticks < 150 || clock.elapsed < timeout)) {
    await settleTick(tester);
    ticks++;
  }
  expect(
    marker,
    findsWidgets,
    reason:
        '$where: seeded content never rendered in ${timeout.inSeconds} s'
        '${StoreCalls.describeHeld()}',
  );
}

/// Taps the bottom-nav tab showing [icon] (locale-independent).
Future<void> openTab(WidgetTester tester, AlkionGlyph icon) async {
  final index = {
    AlkionGlyph.home: 0,
    AlkionGlyph.progress: 1,
    AlkionGlyph.history: 2,
    AlkionGlyph.plan: 3,
    AlkionGlyph.profile: 4,
  }[icon];
  if (index == null) throw ArgumentError.value(icon, 'icon');
  await tapWhenReady(
    tester,
    find.descendant(
      of: find.byType(WTabBar),
      matching: find.byKey(ValueKey('destination-$index')),
    ),
  );
  await pumpUntil(
    tester,
    () => tester.widget<WTabBar>(find.byType(WTabBar)).currentIndex == index,
    reason: 'the tab bar to select destination $index',
  );
  // What the tab shows is the caller's to wait for; these ticks let its
  // motion and first loads run.
  await settleReal(tester, ticks: 10);
}

/// The vertical list under [within]. The live header is not it: with large
/// text it scrolls in its own bounds above the exercises.
Finder verticalScrollableIn(Finder within) => find
    .descendant(
      of: within,
      matching: find.byElementPredicate(
        (e) => switch (e.widget) {
          Scrollable(:final axisDirection) =>
            axisDirectionToAxis(axisDirection) == Axis.vertical &&
                e.findAncestorWidgetOfExactType<SessionHeader>() == null,
          _ => false,
        },
      ),
    )
    .first;

/// Scrolls the vertical list under [within] until [target] is built, then
/// brings it on screen. Scans the list again, after a short settle, while the
/// target is not built yet, until [timeout] (wall clock).
Future<void> scrollIntoView(
  WidgetTester tester,
  Finder within,
  Finder target, {
  Duration timeout = waitDeadline,
}) async {
  final position = tester
      .state<ScrollableState>(verticalScrollableIn(within))
      .position;
  // A screen may build the target only after its streams emit, so a scroll
  // that reaches the end first waits and scans the list again from the top.
  final clock = Stopwatch()..start();
  var rounds = 0;
  for (
    ;
    // At least the 25 rounds this scan had before it got a deadline: one
    // round can take seconds on a slow machine.
    target.evaluate().isEmpty && (rounds < 25 || clock.elapsed < timeout);
    rounds++
  ) {
    if (rounds > 0) {
      await settleReal(tester, ticks: 4);
      if (target.evaluate().isNotEmpty) break;
      position.jumpTo(position.minScrollExtent);
      await settleReal(tester, ticks: 2);
    }
    for (
      var i = 0;
      i < 40 &&
          target.evaluate().isEmpty &&
          position.pixels < position.maxScrollExtent;
      i++
    ) {
      position.jumpTo(
        math.min(
          position.pixels + position.viewportDimension / 2,
          position.maxScrollExtent,
        ),
      );
      await settleReal(tester, ticks: 2);
    }
  }
  expect(
    target,
    findsWidgets,
    reason:
        'scrolled $within to its end in $rounds rounds '
        '(${clock.elapsed.inSeconds} s) without finding it'
        '${StoreCalls.describeHeld()}',
  );
  await tester.ensureVisible(target.first);
  await settleReal(tester, ticks: 2);
}

/// No overflow or build exception so far, and no word split on screen.
void expectLayoutHolds(WidgetTester tester, String where) {
  final error = tester.takeException();
  if (error != null) {
    fail('$where: ${error.toString().split('\n').first}');
  }
  expectNoSplitWords(tester, where: where);
}

/// [expectLayoutHolds] at the top of the vertical list under [within] and at
/// every 80%-of-a-screen step to its end; leaves the list back at the top.
Future<void> expectLayoutHoldsWhileScrolling(
  WidgetTester tester,
  Finder within,
  String where,
) async {
  expectLayoutHolds(tester, where);
  final scrollable = verticalScrollableIn(within);
  if (scrollable.evaluate().isEmpty) {
    return;
  }
  final position = tester.state<ScrollableState>(scrollable).position;
  for (
    var step = 1;
    step <= 20 && position.pixels < position.maxScrollExtent;
    step++
  ) {
    position.jumpTo(
      math.min(
        position.pixels + position.viewportDimension * 0.8,
        position.maxScrollExtent,
      ),
    );
    await settleReal(tester, ticks: 3);
    expectLayoutHolds(tester, '$where, scrolled $step');
  }
  position.jumpTo(0);
  await settleReal(tester, ticks: 2);
}

// ── Seeds ───────────────────────────────────────────────────────────────────

/// Seeds one exercise and returns its stored id.
///
/// Without [catalog] it writes a stored custom row with exactly [id], [name]
/// and the legacy [muscle] column, carrying a synthetic execution definition
/// and its pinned tracking context (`catalog_rows.dart`), so the store holds
/// no row without catalog bytes. `muscle_group` stays on the store until the
/// legacy store plan removes it; new fixtures must not rely on it.
///
/// With [catalog] the exercise goes
/// through the production catalog repository instead: with [variant] (a
/// [SyntheticVariant] key) it is catalog-bound and takes the catalog label,
/// so [name] is unused; without it, it is a custom exercise named [name],
/// measured by the catalog's [profile], with [id] as its custom definition
/// id. The repository derives the stored id either way, so use the result.
/// [muscle] and [compound] are not used for catalog seeds.
Future<String> seedExercise(
  FixtureDatabase d,
  String id,
  String name, {
  String muscle = 'chest',
  bool compound = true,
  CatalogBundle? catalog,
  String? variant,
  String profile = 'load_reps',
}) async {
  if (catalog != null) {
    final owned = variant == null
        ? await seedCustomExercise(
            d,
            catalog,
            name,
            profile: profile,
            customId: id,
          )
        : await seedCatalogExercise(d, catalog, variant);
    return owned.exercise.id;
  }
  if (variant != null) throw ArgumentError('A variant needs a catalog');
  await d.execute(
    'INSERT INTO exercises (id, slug, name, muscle_group, equip, compound, '
    'base_weight_kg, plate_step_kg, default_rep_low, default_rep_high, '
    'default_warmup_sets, default_working_sets, default_rir_low, '
    'default_rir_high, created_by, is_template, created_at, '
    'execution_definition_bytes) '
    "VALUES (?, ?, ?, ?, 'barbell', ?, '20.00', '2.50', 6, 10, 1, 3, 1, 2, 'u1', 0, ?, ?)",
    [
      id,
      '$id-slug',
      name,
      muscle,
      compound ? 1 : 0,
      DateTime.now().toUtc().toIso8601String(),
      syntheticDefinitionBytes(id, label: name),
    ],
  );
  // A barbell exercise: its load is an external reported mass.
  await seedSyntheticContext(d, id, label: name, externalLoad: true);
  return id;
}

/// Exact load text for [kg] as a person types it: `17.5`, `20`.
String syntheticLoadText(double kg) =>
    kg == kg.roundToDouble() ? kg.toInt().toString() : '$kg';

Future<void> seedDay(
  FixtureDatabase d,
  String id,
  String name, {
  required int position,
  String focus = '',
  List<String> exerciseIds = const [],
  int? weekday,
}) async {
  await d.execute(
    'INSERT INTO day_templates (id, slug, name, notes, position, is_template, '
    "created_by, created_at, focus, scheduled_weekday) VALUES (?, ?, ?, '', ?, 0, 'u1', ?, ?, ?)",
    [
      id,
      '$id-slug',
      name,
      position,
      DateTime.now().toUtc().toIso8601String(),
      focus,
      weekday,
    ],
  );
  for (var p = 0; p < exerciseIds.length; p++) {
    // Each slot pins its exercise's synthetic selection (`catalog_rows.dart`),
    // as a slot of a seeded custom row; a catalog-bound exercise seeded
    // through the repository has no synthetic context, so a slot of one
    // pins its stored selection instead.
    final slot = await _slotSelectionFields(d, exerciseIds[p]);
    await d.execute(
      'INSERT INTO day_template_items (id, day_template_id, exercise_id, position, '
      'target_warmup_sets, target_working_sets, target_rep_low, target_rep_high, '
      'target_rir_low, target_rir_high, is_template, created_by, created_at, '
      'tracking_context_id, catalog_selection_bytes) '
      "VALUES (?, ?, ?, ?, 1, 3, 6, 10, 1, 2, 0, 'u1', ?, ?, ?)",
      [
        '$id-i$p',
        id,
        exerciseIds[p],
        p,
        DateTime.now().toUtc().toIso8601String(),
        slot.contextId,
        slot.bytes,
      ],
    );
  }
}

/// The selection a slot of [exerciseId] pins: the synthetic one of a seeded
/// custom row, or the stored selection of the context the catalog
/// repository wrote for a catalog-bound or custom exercise.
Future<({String contextId, Uint8List bytes})> _slotSelectionFields(
  FixtureDatabase d,
  String exerciseId,
) async {
  final synthetic = syntheticSelection(exerciseId);
  final stored = await d.getAll(
    'SELECT id, execution_bytes FROM exercise_tracking_contexts '
    'WHERE exercise_id = ? AND deleted = 0 ORDER BY id = ? DESC, id LIMIT 1',
    [exerciseId, synthetic.contextId],
  );
  if (stored.isEmpty) {
    throw StateError('No tracking context for $exerciseId: seed it first');
  }
  return (
    contextId: stored.single['id'] as String,
    bytes: stored.single['execution_bytes'] as Uint8List,
  );
}

/// One finished session; [sets] = (exerciseId, kg, reps, rir, warmup).
Future<void> seedSession(
  FixtureDatabase d,
  String id, {
  required DateTime date,
  required String label,
  String? dayId,
  int durationMin = 62,
  required List<(String, double, int, int?, bool)> sets,
}) async {
  await d.execute(
    'INSERT INTO sessions (id, user_id, date, split_label, notes, day_template_id, '
    "created_at, duration_min) VALUES (?, 'u1', ?, ?, '', ?, ?, ?)",
    [
      id,
      isoDate(date),
      label,
      dayId,
      date.toUtc().toIso8601String(),
      durationMin,
    ],
  );
  final top = <String, int>{};
  for (var i = 0; i < sets.length; i++) {
    final s = sets[i];
    if (s.$5) {
      continue;
    }
    final cur = top[s.$1];
    if (cur == null || sets[cur].$2 < s.$2) {
      top[s.$1] = i;
    }
  }
  for (var i = 0; i < sets.length; i++) {
    final s = sets[i];
    // Catalog set evidence of the exact load and reps, under the exercise's
    // stored selection, one block per exercise (`catalog_rows.dart`).
    final slot = await _slotSelectionFields(d, s.$1);
    final evidence = CatalogSetEvidence(
      selection: CatalogSelectionEvidence.fromJson(
        decodeCatalogBytes(slot.bytes),
      ),
      metrics: syntheticSetEvidence(
        s.$1,
        syntheticLoadText(s.$2),
        '${s.$3}',
      ).metrics,
    );
    await d.execute(
      'INSERT INTO sets (id, session_id, exercise_id, user_id, set_number, weight_kg, '
      'reps, rir, is_warmup, is_top_set, is_pr, created_at, updated_at, '
      'tracking_context_id, block_id, catalog_set_bytes) '
      "VALUES (?, ?, ?, 'u1', ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?)",
      [
        '$id-s$i',
        id,
        s.$1,
        i + 1,
        s.$2.toStringAsFixed(2),
        s.$3,
        s.$4,
        s.$5 ? 1 : 0,
        top[s.$1] == i ? 1 : 0,
        date.toUtc().toIso8601String(),
        date.toUtc().toIso8601String(),
        slot.contextId,
        '$id-${s.$1}',
        localBytes(evidence.toJson()),
      ],
    );
  }
}

Future<void> seedBodyweight(
  FixtureDatabase d,
  DateTime date,
  double kg,
) => d.execute(
  "INSERT INTO bodyweight_logs (id, user_id, date, weight_kg, created_at) VALUES (?, 'u1', ?, ?, ?)",
  [
    'bw-${isoDate(date)}',
    isoDate(date),
    kg.toStringAsFixed(2),
    date.toUtc().toIso8601String(),
  ],
);

/// Long exercise and day names, four sessions (one with a PR) and twelve
/// bodyweight entries over the last weeks.
Future<void> seedLong(FixtureDatabase d) async {
  await seedExercise(
    d,
    'ex1',
    longExercise,
    muscle: 'shoulders',
    compound: false,
  );
  await seedExercise(d, 'ex2', longExercise2, muscle: 'chest');
  await seedExercise(d, 'ex3', 'Bench Press', muscle: 'chest');
  await seedExercise(d, 'ex4', 'Brand New Movement', muscle: 'back');
  await seedDay(
    d,
    'd1',
    longDay,
    position: 0,
    focus: longFocus,
    exerciseIds: ['ex1', 'ex2', 'ex3', 'ex4'],
  );
  await seedDay(
    d,
    'd2',
    'Pull',
    position: 1,
    focus: 'Back',
    exerciseIds: ['ex3'],
  );
  await seedDay(d, 'd3', unscheduledLongDay, position: 2, exerciseIds: ['ex2']);
  final now = DateTime.now();
  for (var w = 0; w < 4; w++) {
    await seedSession(
      d,
      's$w',
      date: now.subtract(Duration(days: 2 + w * 3)),
      label: w.isEven ? longDay : 'Pull',
      dayId: w.isEven ? 'd1' : 'd2',
      durationMin: 71,
      sets: [
        ('ex1', 12.5, 12, null, true),
        ('ex1', 17.5 + w, 10, 1, false),
        ('ex1', 17.5 + w, 9, 1, false),
        ('ex2', 42.5 - w, 8, 2, false),
        ('ex2', 42.5 - w, 7, 1, false),
        ('ex3', 102.5 - w * 2.5, 5, 0, false),
      ],
    );
  }
  await d.execute(
    "UPDATE sets SET is_pr = 1 WHERE session_id = 's0' AND is_top_set = 1",
  );
  for (var i = 0; i < 12; i++) {
    await seedBodyweight(
      d,
      now.subtract(Duration(days: i * 2)),
      82.4 - i * 0.3,
    );
  }
}

/// A live workout with the long names: a started block, a collapsed one and
/// a brand-new exercise. Every block carries its exercise's synthetic
/// selection and every set its typed evidence of the same values, as the
/// app builds them: the live workout has no block without a selection
/// (catalog send follow-ups D3).
SessionDraft longDraft() {
  Exercise ex(String id, String name, {bool compound = true}) => Exercise(
    id: id,
    name: name,
    slug: id,
    compound: compound,
    isTemplate: false,
  );
  SetState setOf(
    String id,
    double kg,
    int reps, {
    bool warm = false,
    bool done = false,
  }) => SetState(
    id: id,
    weightKg: kg,
    reps: reps,
    rir: warm ? null : 1,
    isWarmup: warm,
    done: done,
  );
  BlockState block(
    Exercise e, {
    required List<SetState> warm,
    required List<SetState> work,
    bool expanded = true,
  }) => BlockState(
    exercise: e,
    resolved: ResolvedSlot(
      exercise: e,
      workSets: work.length,
      warmupSets: warm.length,
      repLow: 8,
      repHigh: 12,
      rirLow: 1,
      rirHigh: 2,
    ),
    warmupSets: warm,
    workingSets: work,
    expanded: expanded,
    lastTop: (
      weight: 17.5,
      reps: 10,
      date: isoDate(DateTime.now().subtract(const Duration(days: 2))),
    ),
    bestKg: 17.5,
  );
  final draft = SessionDraft(
    templateId: 'd1',
    name: longDay,
    focus: longFocus,
    startedAt: DateTime.now().subtract(const Duration(minutes: 23)),
    blocks: [
      block(
        ex('ex1', longExercise, compound: false),
        warm: [setOf('w1', 7.5, 12, warm: true, done: true)],
        work: [
          setOf('l1', 17.5, 10, done: true),
          setOf('l2', 17.5, 9),
          setOf('l3', 17.5, 8),
        ],
      ),
      block(
        ex('ex2', longExercise2),
        warm: [],
        work: [setOf('k1', 42.5, 8), setOf('k2', 42.5, 8)],
        expanded: false,
      ),
      block(
        ex('ex4', 'Brand New Movement'),
        warm: [],
        work: [setOf('n1', 20, 10), setOf('n2', 20, 10)],
      ),
    ],
  );
  for (final block in draft.blocks) {
    final selection = syntheticSelection(
      block.exercise.id,
      label: block.exercise.name,
      externalLoad: true,
    );
    block.catalogSelection = selection;
    for (final set in block.allSets) {
      set
        ..catalog = syntheticSetEvidence(
          block.exercise.id,
          syntheticLoadText(set.weightKg),
          '${set.reps}',
          selection: selection,
        )
        ..weightKg = 0
        ..reps = 0
        ..weightUnavailable = true;
    }
  }
  return draft;
}

/// Flutter fake timers must not own production SQLite queue/watch lifetimes.
/// Every operation, callback and subscription still executes the actual store.
class RealZoneDatabase implements LocalDatabase {
  RealZoneDatabase(this.database, this.zone);
  final LocalDatabase database;
  final Zone zone;
  @override
  String get profileId => database.profileId;
  @override
  StoreToken get token => database.token;

  // Every call is counted until it lands ([StoreCalls]), so a settle tick
  // waits for it in real time.
  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction) mutate, {
    StoreToken? expected,
  }) => StoreCalls.track(
    zone,
    'apply ${action.action.name} ${action.target.id}',
    () => database.apply(action, mutate, expected: expected),
  );
  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) => StoreCalls.track(
    zone,
    'getAll ${_brief(sql)}',
    () => database.getAll(sql, parameters),
  );
  @override
  Future<Map<String, dynamic>> get(
    String sql, [
    List<Object?> parameters = const [],
  ]) => StoreCalls.track(
    zone,
    'get ${_brief(sql)}',
    () => database.get(sql, parameters),
  );
  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) => StoreCalls.track(
    zone,
    'getOptional ${_brief(sql)}',
    () => database.getOptional(sql, parameters),
  );
  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead) callback, {
    StoreToken? expected,
  }) => StoreCalls.track(
    zone,
    'readTransaction',
    () => database.readTransaction(callback, expected: expected),
  );
  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => StoreCalls.track(
    zone,
    'writeTransaction',
    () => database.writeTransaction(callback, expected: expected),
  );

  /// A watch counts as a call until its first rows (or error, or end) come.
  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) => Stream.multi((controller) {
    final firstRows = StoreCalls.begin('watch ${_brief(sql)}');
    final subscription = zone.run(
      () => database
          .watch(sql, parameters: parameters)
          .listen(
            (rows) {
              firstRows();
              controller.add(rows);
            },
            onError: (Object error, StackTrace stack) {
              firstRows();
              controller.addError(error, stack);
            },
            onDone: () {
              firstRows();
              controller.close();
            },
          ),
    );
    controller.onCancel = () {
      firstRows();
      return zone.run(subscription.cancel);
    };
  });

  static String _brief(String sql) {
    final line = sql.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.length <= 60 ? line : '${line.substring(0, 60)}…';
  }
}

/// Seed snapshots are synthetic source-selection revisions, never authored
/// user commands. The production authored-action admission remains enforced,
/// and so, unless [checked] is false, is the app's catalog bytes refusal
/// ([requireCatalogBytes]).
Future<void> _putFixture(
  LocalTransaction tx,
  LocalRef ref,
  Map<String, Object?> fields, {
  bool deleted = false,
  bool checked = true,
}) async {
  if (checked) requireCatalogBytes(tx, ref.kind, fields);
  final revision = await tx.writeRevision(
    ref,
    localBytes(fields),
    deleted: deleted,
    layer: 'sourceSelection',
  );
  await tx.putRecord(ref, revision, fields, deleted: deleted);
}
