import 'dart:async';

import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/sync/connection.dart';
import 'package:alkion/ui/sync/sync_entry.dart';
import 'package:alkion/ui/profile_screen.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/widgets/plan_form.dart';
import 'package:alkion/widgets/text_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../support/screen_harness.dart';
import '../sync/sign_in_support.dart';

/// Real SQLite underneath; preference writes are refused while [refuse].
class _RefusingPreferences extends RealZoneDatabase {
  _RefusingPreferences(LocalDatabase database) : super(database, Zone.current);
  bool refuse = true;

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction) callback, {
    StoreToken? expected,
  }) => refuse
      ? Future.error(const StoreException('synthetic_write_failure'))
      : super.writeTransaction(callback, expected: expected);
}

/// Boxes Profile no longer draws (D13): a bordered panel or chip, or a
/// filled rounded tile such as the old icon tiles. A hairline band (top and
/// bottom rules only) and a round swatch dot are not boxes.
bool _isBox(Decoration decoration) {
  if (decoration is! BoxDecoration) return false;
  final border = decoration.border;
  final boxed =
      border is Border &&
      border.top.style != BorderStyle.none &&
      border.bottom.style != BorderStyle.none &&
      border.left.style != BorderStyle.none &&
      border.right.style != BorderStyle.none;
  final tile =
      decoration.shape == BoxShape.rectangle &&
      decoration.color != null &&
      decoration.borderRadius != null;
  return boxed || tile;
}

void main() {
  final harness = ScreenHarness();
  tearDown(harness.close);

  final profile = find.byType(ProfileScreen);

  Future<void> pumpProfile(
    WidgetTester tester, {
    double width = 412,
    double textScale = 1,
    List<SingleChildWidget> extra = const [],
  }) async {
    setPhone(tester, width: width, textScale: textScale);
    await tester.pumpWidget(
      harness.wrap(ProfileScreen(onClose: () {}), extra: extra),
    );
    await settleReal(tester);
  }

  /// Every box drawn under [within] on the way down the page.
  Future<List<String>> boxesWhileScrolling(
    WidgetTester tester,
    Finder within,
  ) async {
    final found = <String>{};
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: profile, matching: find.byType(Scrollable)).first,
        )
        .position;
    for (var offset = 0.0; ; offset += 300) {
      position.jumpTo(offset.clamp(0, position.maxScrollExtent));
      await tester.pump();
      for (final box in tester.widgetList<DecoratedBox>(
        find.descendant(of: within, matching: find.byType(DecoratedBox)),
      )) {
        if (_isBox(box.decoration)) found.add('${box.decoration}');
      }
      if (offset >= position.maxScrollExtent) break;
    }
    position.jumpTo(0);
    await tester.pump();
    return found.toList();
  }

  testWidgets('Profile draws no bordered panel, icon tile, chip or boxed '
      'swatch', (tester) async {
    final connection = SyncConnectionController(
      secrets: MemorySecretStore(),
      records: PendingSyncRecords(),
    );
    addTearDown(connection.dispose);
    await harness.open(tester);
    await pumpProfile(
      tester,
      extra: [
        ListenableProvider<SyncConnectionController?>.value(value: connection),
      ],
    );
    expect(find.byKey(const Key('sync-profile-group')), findsOneWidget);
    expect(await boxesWhileScrolling(tester, profile), isEmpty);
    expect(find.byWidgetPredicate((w) => w is ChipSelect), findsNothing);
    for (final swatch in tester.widgetList<IconButton>(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('profile-accent-'),
      ),
    )) {
      expect(swatch.style!.side?.resolve({}), isNull);
      expect(
        swatch.style!.side?.resolve({WidgetState.selected}),
        isNull,
        reason: 'the chosen swatch carries the check, not a frame',
      );
    }
    await harness.unmount(tester);
  });

  testWidgets('every row reaches the screen edges with a target of at least '
      '48 dp at 320dp 2x', (tester) async {
    await harness.open(tester);
    await pumpProfile(tester, width: 320, textScale: 2);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: profile, matching: find.byType(Scrollable)).first,
        )
        .position;
    final rows = <Key>{};
    for (var offset = 0.0; ; offset += 300) {
      position.jumpTo(offset.clamp(0, position.maxScrollExtent));
      await tester.pump();
      for (final key in const [
        Key('profile-goal'),
        Key('profile-body-style'),
        Key('profile-language'),
        Key('profile-training-preferences'),
        Key('profile-backup'),
        Key('profile-export'),
      ]) {
        final button = find.descendant(
          of: find.byKey(key),
          matching: find.byType(TextButton),
        );
        if (button.evaluate().isEmpty) continue;
        final rect = tester.getRect(button);
        expect(rect.height, greaterThanOrEqualTo(48), reason: '$key');
        expect(rect.left, 0, reason: '$key reaches the leading edge');
        expect(rect.right, 320, reason: '$key reaches the trailing edge');
        rows.add(key);
      }
      for (final element
          in find
              .descendant(of: profile, matching: find.byType(InkWell))
              .evaluate()) {
        final box = element.renderObject! as RenderBox;
        if (!box.hasSize) continue;
        expect(
          box.size.height,
          greaterThanOrEqualTo(48),
          reason: '${element.widget} is a full target',
        );
      }
      if (offset >= position.maxScrollExtent) break;
    }
    expect(rows, hasLength(6));
    await harness.unmount(tester);
  });

  testWidgets('a row is one button whose spoken label carries its value', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await harness.open(tester);
    await tester.runAsync(() => harness.settings.setBodyStyle('female'));
    await pumpProfile(tester);
    for (final (key, title, value) in const [
      (Key('profile-goal'), 'Goal', 'Maintain'),
      (Key('profile-body-style'), 'Artwork style', 'Female artwork'),
      (Key('profile-language'), 'Language', 'System default'),
    ]) {
      final row = find.byKey(key);
      await scrollIntoView(tester, profile, row);
      final button = find.descendant(
        of: row,
        matching: find.byType(TextButton),
      );
      final data = tester.getSemantics(button).getSemanticsData();
      expect(data.label, '$title\n$value');
      expect(data.flagsCollection.isButton, isTrue, reason: title);
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: title);
    }
    final preferences = find.byKey(const Key('profile-training-preferences'));
    await scrollIntoView(tester, profile, preferences);
    expect(
      tester
          .getSemantics(
            find.descendant(of: preferences, matching: find.byType(TextButton)),
          )
          .label,
      'Training preferences\n'
      'Applies to your current and future workouts.',
    );
    semantics.dispose();
    await harness.unmount(tester);
  });

  testWidgets('the unit tabs write the unit, and a failed write still says '
      'so', (tester) async {
    await harness.open(tester);
    late _RefusingPreferences database;
    late UnitService units;
    await tester.runAsync(() async {
      database = _RefusingPreferences(harness.database);
      database.refuse = false;
      units = UnitService.local(database);
      await units.load();
    });
    addTearDown(units.dispose);
    await pumpProfile(
      tester,
      extra: [ChangeNotifierProvider<UnitService>.value(value: units)],
    );
    final tabs = find.descendant(
      of: find.byKey(const Key('profile-weight-unit')),
      matching: find.byType(TextTabs<Unit>),
    );
    await scrollIntoView(tester, profile, tabs);
    await tester.tap(find.byKey(const ValueKey('profile-unit-lb')));
    await settleReal(tester, ticks: 10);
    expect(units.unit, Unit.lb);
    expect(tester.widget<TextTabs<Unit>>(tabs).selected, Unit.lb);
    await tester.runAsync(() async {
      await units.flushPersistence();
      final reopened = UnitService.local(harness.database);
      await reopened.load();
      expect(reopened.unit, Unit.lb);
      reopened.dispose();
    });
    database.refuse = true;
    await tester.tap(find.byKey(const ValueKey('profile-unit-kg')));
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 5);
    database.refuse = false;
    await tester.runAsync(units.flushPersistence);
    await harness.unmount(tester);
  });

  testWidgets('the theme tabs write the theme, and a failed write still says '
      'so', (tester) async {
    await harness.open(tester);
    late _RefusingPreferences database;
    late SettingsService settings;
    await tester.runAsync(() async {
      database = _RefusingPreferences(harness.database);
      database.refuse = false;
      settings = SettingsService.local(database);
      await settings.load();
    });
    addTearDown(settings.dispose);
    await pumpProfile(
      tester,
      extra: [ChangeNotifierProvider<SettingsService>.value(value: settings)],
    );
    final light = find.byKey(const ValueKey('profile-theme-light'));
    await scrollIntoView(tester, profile, light);
    await tester.tap(light);
    await settleReal(tester, ticks: 10);
    expect(settings.mode, 'light');
    await tester.runAsync(() async {
      await settings.flushPersistence();
      final reopened = SettingsService.local(harness.database);
      await reopened.load();
      expect(reopened.mode, 'light');
      reopened.dispose();
    });
    database.refuse = true;
    await tester.tap(find.byKey(const ValueKey('profile-theme-dark')));
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 5);
    database.refuse = false;
    await tester.runAsync(settings.flushPersistence);
    await harness.unmount(tester);
  });

  testWidgets('tapping the chosen unit again retries a failed write', (
    tester,
  ) async {
    await harness.open(tester);
    late _RefusingPreferences database;
    late UnitService units;
    await tester.runAsync(() async {
      database = _RefusingPreferences(harness.database);
      units = UnitService.local(database);
      await units.load();
    });
    addTearDown(units.dispose);
    await pumpProfile(
      tester,
      extra: [ChangeNotifierProvider<UnitService>.value(value: units)],
    );
    final lb = find.byKey(const ValueKey('profile-unit-lb'));
    await scrollIntoView(tester, profile, lb);
    await tester.tap(lb);
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 5);
    database.refuse = false;
    await tester.tap(lb);
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsNothing);
    // Read back without a flush: the second tap wrote it.
    await tester.runAsync(() async {
      final reopened = UnitService.local(harness.database);
      await reopened.load();
      expect(reopened.unit, Unit.lb);
      reopened.dispose();
    });
    await harness.unmount(tester);
  });

  testWidgets('tapping the chosen theme again retries a failed write', (
    tester,
  ) async {
    await harness.open(tester);
    late _RefusingPreferences database;
    late SettingsService settings;
    await tester.runAsync(() async {
      database = _RefusingPreferences(harness.database);
      settings = SettingsService.local(database);
      await settings.load();
    });
    addTearDown(settings.dispose);
    await pumpProfile(
      tester,
      extra: [ChangeNotifierProvider<SettingsService>.value(value: settings)],
    );
    final light = find.byKey(const ValueKey('profile-theme-light'));
    await scrollIntoView(tester, profile, light);
    await tester.tap(light);
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsOneWidget);
    await tester.tap(find.text('OK'));
    await settleReal(tester, ticks: 5);
    database.refuse = false;
    await scrollIntoView(tester, profile, light);
    await tester.tap(light);
    await settleReal(tester, ticks: 10);
    expect(find.text("Couldn't save"), findsNothing);
    await tester.runAsync(() async {
      final reopened = SettingsService.local(harness.database);
      await reopened.load();
      expect(reopened.mode, 'light');
      reopened.dispose();
    });
    await harness.unmount(tester);
  });

  testWidgets('the title scrolls away with the page', (tester) async {
    await harness.open(tester);
    await pumpProfile(tester);
    final title = find.byKey(const Key('profile-title'));
    final top = tester.getTopLeft(title).dy;
    expect(
      find.ancestor(of: title, matching: find.byType(Scrollable)),
      findsOneWidget,
      reason: 'the title is part of the scrolling page',
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: profile, matching: find.byType(Scrollable)).first,
        )
        .position;
    position.jumpTo(30);
    await tester.pump();
    expect(tester.getTopLeft(title).dy, moreOrLessEquals(top - 30));
    // Further down the page it is gone, and nothing fixed stands in for it.
    position.jumpTo(600);
    await tester.pump();
    expect(
      title.hitTestable(),
      findsNothing,
      reason: 'no fixed bar keeps the title on screen',
    );
    expect(find.text('Profile'), findsNothing);
    await harness.unmount(tester);
  });
}
