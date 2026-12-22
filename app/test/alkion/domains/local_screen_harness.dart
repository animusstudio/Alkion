import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:alkion/domain/local_action.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/shell/w_tab_bar.dart';
import 'package:alkion/theme/alkion_icon.dart';
import '../../support/app_fonts.dart';
import '../../support/catalog_rows.dart';
import '../../support/layout_expect.dart';
import '../../support/pump_until.dart';

const longExercise =
    'Single-Arm Cable Lateral Raise with Wrist Strap (Behind Back)';
const longExercise2 =
    'Kurzhantel-Schrägbankdrücken mit neutralem Griff und Pause';
const longDay = 'Oberkörper Schwerpunkt Brust & Schultern';
const longFocus = 'Brust · Schultern · Trizeps · Vorderer Delta';

class ScreenHarness {
  Directory? _dir;
  WidgetTester? _tester;
  late Zone _ownerZone;
  LocalDatabase get localDatabase =>
      RealZoneDatabase(overrideDatabase ?? database, _ownerZone);
  LocalStore? _store;
  LocalStore get database => _store!;
  late UnitService units;
  late SettingsService settings;
  final SessionManager manager = SessionManager();
  LocalDatabase? overrideDatabase;
  Future<void> open(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    Future<void> Function(LocalStore) seed = seedLong,
    bool withWorkoutHistory = false,
  }) async {
    _tester = tester;
    await tester.runAsync(() async {
      _ownerZone = Zone.current;
      final dir = await Directory.systemTemp.createTemp('alkion-domains');
      _dir = dir;
      final profile = await AlkionProfile.open(
        supportRoot: Directory('${dir.path}/dev.animusstudio.alkion.dev'),
      );
      // The app's current schema: an exercise, plan slot or set row
      // without catalog bytes is refused, so the seeds write catalog rows.
      _store = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
      );
      await seed(database);
      units = UnitService.local(localDatabase);
      settings = SettingsService.local(localDatabase);
      await units.load();
      await settings.load();
      if (prefs['unit'] == 'lb') {
        units.setUnit(Unit.lb);
        await units.flushPersistence();
      }
      await initializeDateFormatting();
      await preloadAppFonts();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => dir.path,
          );
    });
  }

  Widget wrap(
    Widget home, {
    Locale locale = const Locale('en'),
    List<SingleChildWidget> extra = const [],
  }) => MultiProvider(
    providers: [
      Provider<LocalDatabase>.value(value: localDatabase),
      Provider<DomainRecovery>.value(
        value: DomainRecovery(() => _ownerZone.run(database.recover)),
      ),
      ChangeNotifierProvider<UnitService>.value(value: units),
      ChangeNotifierProvider<SettingsService>.value(value: settings),
      ChangeNotifierProvider<SessionManager>.value(value: manager),
      ...extra,
    ],
    child: MaterialApp(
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
  );
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settleReal(tester, ticks: 3);
  }

  Future<void> close() async {
    final tester = _tester;
    _tester = null;
    if (tester != null) {
      await tester.runAsync(_closeStore);
    } else {
      await _closeStore();
    }
  }

  Future<void> _closeStore() async {
    final store = _store;
    _store = null;
    await store?.close();
    final dir = _dir;
    _dir = null;
    if (dir != null) {
      final archive = Platform.environment['ALKION_FIXTURE_ARCHIVE'];
      if (archive != null) {
        if (!dir.path.startsWith(
          '${Directory.systemTemp.path}/alkion-domains',
        )) {
          throw StateError('Unowned fixture directory');
        }
        final destination = Directory(
          '$archive/${dir.uri.pathSegments.where((s) => s.isNotEmpty).last}',
        );
        if (await destination.exists()) {
          throw StateError('Fixture archive already exists');
        }
        final hashes = <String, Object?>{};
        Future<void> copy(Directory from, Directory to) async {
          await to.create(recursive: true);
          await for (final item in from.list(followLinks: false)) {
            final name = item.uri.pathSegments.where((s) => s.isNotEmpty).last;
            if (item is Directory) {
              await copy(item, Directory('${to.path}/$name'));
            } else if (item is File) {
              final original = await item.readAsBytes();
              final target = await item.copy('${to.path}/$name');
              final written = await target.readAsBytes();
              final hash = sha256.convert(original).toString();
              final copied = sha256.convert(written).toString();
              if (hash != copied || original.length != written.length) {
                throw StateError('Fixture archive verification failed');
              }
              hashes[item.path.substring(dir.path.length + 1)] = {
                'bytes': original.length,
                'sha256': hash,
                'verified_archive_sha256': copied,
              };
            } else {
              throw StateError('Unexpected fixture artifact');
            }
          }
        }

        await copy(dir, destination);
        await File(
          '${destination.path}/archive-verification.json',
        ).writeAsString(jsonEncode(hashes), flush: true);
      }
      await dir.delete(recursive: true);
    }
  }
}

Future<LocalStore> openDomainStore(Directory root) async {
  final profile = await AlkionProfile.open(
    supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
  );
  return LocalStore.open(
    profile: profile,
    expectedProfileId: profile.profileId,
  );
}

/// The definition carries a synthetic custom execution definition and its
/// pinned tracking context ([syntheticSelection], labelled [label] or
/// `Synthetic <id>`), so the profile stays catalog-only (spec D1) and
/// reopens: the store refuses a definition without catalog bytes.
Future<void> seedExercise(
  LocalDatabase db,
  String id,
  String name, {
  String muscle = 'chest',
  bool compound = true,
  String base = '20.00',
  String? label,
}) async {
  final catalog = await hasCatalogColumns(db);
  final intent = prepareDomain(
    db,
    RecordKind.exercise,
    LocalActionKind.definitionCreate,
    id,
    0,
    {
      'fields': {
        'name': name,
        'muscle_group': muscle,
        'equip': 'barbell',
        'compound': compound ? 1 : 0,
        'base_weight_kg': base,
        'plate_step_kg': '2.50',
        'default_rep_low': 6,
        'default_rep_high': 10,
        'default_warmup_sets': 1,
        'default_working_sets': 3,
        'default_rir_low': 1,
        'default_rir_high': 2,
        if (catalog)
          'execution_definition_bytes': syntheticDefinitionBytes(
            id,
            label: label,
          ),
      },
    },
  );
  await ExerciseRepository.local(db).commitPrepared(intent);
  if (catalog) await seedSyntheticContext(db, id, label: label);
}

/// Every slot pins its definition's [syntheticSelection], with
/// [catalogTargets] (metric → exact text).
Future<void> seedDay(
  LocalDatabase db,
  String id,
  String name, {
  required int position,
  String focus = '',
  List<String> exerciseIds = const [],
  int? weekday,
  Map<String, String> catalogTargets = const {},
}) async {
  final catalog = await hasCatalogColumns(db);
  final labels = [
    if (catalog)
      for (final exerciseId in exerciseIds)
        await syntheticContextLabel(db, exerciseId),
  ];
  final intent = prepareDomain(
    db,
    RecordKind.trainingDay,
    LocalActionKind.planCreate,
    id,
    0,
    {
      'fields': {'name': name, 'focus': focus, 'scheduled_weekday': weekday},
      if (catalog) 'catalog_contract': 1,
      'slots': [
        for (var i = 0; i < exerciseIds.length; i++)
          {
            'id': '$id-i$i',
            'base': 0,
            'position': i + 1,
            'fields': {
              'exercise_id': exerciseIds[i],
              'target_warmup_sets': 1,
              'target_working_sets': 3,
              'target_rep_low': 6,
              'target_rep_high': 10,
              'target_rir_low': 1,
              'target_rir_high': 2,
              if (catalog)
                ...syntheticSlotFields(
                  exerciseIds[i],
                  targets: catalogTargets,
                  label: labels[i],
                ),
            },
          },
      ],
    },
  );
  await DayTemplateRepository.local(db).commitPrepared(intent);
}

/// Whether [db] has the catalog bytes columns (schema 5 or later). Only a
/// pre-catalog schema-4 store has not; its seeds write pre-catalog rows.
Future<bool> hasCatalogColumns(LocalDatabase db) async =>
    (await db.getOptional(
      "SELECT 1 FROM pragma_table_info('exercises') "
      "WHERE name='execution_definition_bytes'",
    )) !=
    null;

Future<void> seedLong(LocalStore db) async {
  await seedExercise(
    db,
    'ex1',
    longExercise,
    muscle: 'shoulders',
    compound: false,
    label: longExercise,
  );
  await seedExercise(db, 'ex2', longExercise2, label: longExercise2);
  await seedExercise(db, 'ex3', 'Bench Press', label: 'Bench Press');
  await seedExercise(
    db,
    'ex4',
    'Brand New Movement',
    muscle: 'back',
    label: 'Brand New Movement',
  );
  await seedDay(
    db,
    'd1',
    longDay,
    position: 1,
    focus: longFocus,
    exerciseIds: ['ex1', 'ex2', 'ex3', 'ex4'],
  );
  await seedDay(
    db,
    'd2',
    'Pull',
    position: 2,
    focus: 'Back',
    exerciseIds: ['ex3'],
  );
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

Finder verticalScrollableIn(Finder within) => find
    .descendant(
      of: within,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Scrollable &&
            axisDirectionToAxis(w.axisDirection) == Axis.vertical,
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
  if (error != null) fail('$where: ${error.toString().split('\n').first}');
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
  if (scrollable.evaluate().isEmpty) return;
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

/// Pumps settle ticks until [finder] is built (at most [timeout], wall
/// clock), then asserts it is.
Future<void> settleUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = waitDeadline,
}) async {
  // At least the 120 ticks this wait had before it got a deadline.
  final clock = Stopwatch()..start();
  var ticks = 0;
  while (finder.evaluate().isEmpty &&
      (ticks < 120 || clock.elapsed < timeout)) {
    await settleTick(tester);
    ticks++;
  }
  expect(
    finder,
    findsWidgets,
    reason: 'not built in ${timeout.inSeconds} s${StoreCalls.describeHeld()}',
  );
}

/// Invokes the enabled button that shows [finder] directly; layout at narrow
/// width and large text is asserted separately through takeException.
Future<void> press(WidgetTester tester, Finder finder) async {
  final button = find.ancestor(
    of: finder,
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  final widget = tester.widget<ButtonStyleButton>(
    button.evaluate().isEmpty ? finder : button.first,
  );
  expect(widget.onPressed, isNotNull);
  widget.onPressed!();
  await tester.pump();
}

Future<void> dismissDialog(WidgetTester tester, Finder content) async {
  await settleUntil(tester, content);
  await settleUntil(tester, find.text('OK'));
  await tester.ensureVisible(find.text('OK').last);
  await tester.pump();
  await tapWhenReady(tester, find.text('OK').last);
  // Wait for the dialog route (and its barrier) to finish leaving.
  await pumpUntil(
    tester,
    () => find.byType(ModalBarrier).evaluate().length <= 1,
    reason: 'the dialog barrier to leave',
  );
  await settleReal(tester, ticks: 3);
}

/// Checks actual rendered labels and touch geometry, including content below
/// the viewport in these intentionally eager scroll views.
void expectCompleteTextAndActions(WidgetTester tester, {String? toolbarTitle}) {
  for (final element in find.byType(RichText).evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: paragraph.text.toPlainText(),
    );
  }
  if (toolbarTitle != null) {
    final title = find.text(toolbarTitle);
    final paragraph = tester.renderObject<RenderParagraph>(title);
    expect(paragraph.textScaler.scale(20), 40);
    final toolbar = tester.getRect(find.byType(AppBar));
    final origin = paragraph.localToGlobal(Offset.zero);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: toolbarTitle.length),
    );
    expect(boxes, isNotEmpty);
    for (final box in boxes) {
      final bounds = box.toRect().shift(origin);
      expect(bounds.left, greaterThanOrEqualTo(toolbar.left));
      expect(bounds.right, lessThanOrEqualTo(toolbar.right));
      expect(bounds.top, greaterThanOrEqualTo(toolbar.top));
      expect(bounds.bottom, lessThanOrEqualTo(toolbar.bottom));
    }
    expect(paragraph.size.height, lessThanOrEqualTo(toolbar.height));
    expect(
      tester.getRect(find.byType(SingleChildScrollView)).top,
      greaterThanOrEqualTo(toolbar.bottom),
    );
  }
  for (final element
      in find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate()) {
    final size = tester.getSize(find.byWidget(element.widget));
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  }
}
