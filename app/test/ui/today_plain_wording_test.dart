import 'dart:async';

import 'package:alkion/data/session_repository.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/shell/session_launcher.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/today_screen.dart';
import 'package:alkion/util/error_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../alkion/domains/best_load_consumers_test.dart' show ConsumerHarness;
import '../alkion/domains/local_screen_harness.dart'
    show scrollIntoView, setPhone, settleReal;
import '../alkion/workflows/weekly_volume_evidence_test.dart'
    show WeeklyFaultDatabase, today, weeklyBytes;
import '../support/l10n_harness.dart';
import '../support/screen_harness.dart' as real;
import '../support/stored_rows.dart';

const _locales = ['en', 'it'];

void main() {
  for (final locale in _locales) {
    testWidgets(
      'Today shows No date for an undated bodyweight and one Couldn\'t load '
      'line for a failed tile, never raw text ($locale)',
      (tester) async {
        final l = lookupAppLocalizations(Locale(locale));
        final h = ConsumerHarness();
        await h.open(
          tester,
          seed: (db) async {
            // Weekly sets without catalog bytes, on purpose: Today's weekly
            // tiles over such sets, beside the bodyweight lines under test.
            await seedStoredRows(db, dataOf(weeklyBytes()));
            await seedStoredRows(db, {
              'bodyweight_logs': [
                {'id': 'known', 'date': '2026-10-02', 'weight_kg': '81.5000'},
                {'id': 'undated', 'date': '2026-02-31', 'weight_kg': '90.7500'},
              ],
            });
          },
        );
        final faults = WeeklyFaultDatabase(h.database, h.owner);
        try {
          setPhone(tester, width: 412, height: 1700);
          await tester.pumpWidget(today(h, faults, locale));
          await settleReal(tester, ticks: 8);
          // The band's detail line: "No date", then the last known day.
          expect(find.textContaining(l.plainTodayNoDate), findsOneWidget);
          expect(find.textContaining('2026-02-31'), findsNothing);
          expect(find.textContaining('2026-10-02'), findsNothing);
          expect(
            find.textContaining(l.alkionDateUnavailable('').trim()),
            findsNothing,
          );
          faults.faults.add(null);
          await settleReal(tester, ticks: 2);
          await scrollIntoView(
            tester,
            find.byType(TodayScreen),
            find.text(l.todayWeeklyVolume.toUpperCase()),
          );
          expect(find.text(l.plainTodayCouldntLoad), findsOneWidget);
          expect(find.textContaining('synthetic weekly'), findsNothing);
          expect(find.textContaining('StateError'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await h.unmount(tester);
          await faults.faults.close();
          await h.close(tester);
        }
      },
    );

    testWidgets('a failed workout start shows a plain sentence and OK, never '
        'exception text ($locale)', (tester) async {
      final h = real.ScreenHarness();
      addTearDown(h.close);
      await h.open(tester);
      final l = lookupAppLocalizations(Locale(locale));
      // No draft store: the launch fails before anything is written.
      final manager = SessionManager();
      addTearDown(manager.dispose);
      await tester.pumpWidget(
        h.wrap(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => unawaited(startSession(context)),
                child: const Text('Start'),
              ),
            ),
          ),
          locale: Locale(locale),
          extra: [ChangeNotifierProvider<SessionManager>.value(value: manager)],
        ),
      );
      await tester.tap(find.text('Start'));
      await real.settleReal(tester, ticks: 4);
      final mapped = userMessage(
        l,
        const StoreException('local_store_required'),
      );
      expect(find.text(mapped.message), findsOneWidget);
      expect(find.text(l.commonOk), findsOneWidget);
      expect(find.textContaining('StoreException'), findsNothing);
      expect(find.textContaining('Instance of'), findsNothing);
      expect(manager.hasActive, isFalse);
      await tester.tap(find.text(l.commonOk));
      await real.settleReal(tester, ticks: 2);
      await h.unmount(tester);
    });

    testWidgets('the order choice names each workout and its date, never the '
        'stored date or id ($locale)', (tester) async {
      final l = lookupAppLocalizations(Locale(locale));
      final review = HistoryOrderReview('rotation', 'synthetic', [
        {'session_id': 'id-a', 'split_label': 'Push', 'date': '2026-11-03'},
        {'session_id': 'id-b', 'split_label': 'Push', 'date': '2026-11-03'},
        {'session_id': 'id-c', 'split_label': '', 'date': 'not-a-day'},
      ]);
      String? chosen;
      await tester.pumpWidget(
        wrapL10n(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  chosen = await chooseHistoryOrder(context, review),
              child: const Text('Choose'),
            ),
          ),
          locale: Locale(locale),
        ),
      );
      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();
      expect(find.text(l.alkionOrderChoiceTitle), findsOneWidget);
      expect(find.textContaining('id-'), findsNothing);
      expect(find.textContaining('2026-11-03'), findsNothing);
      expect(find.textContaining('not-a-day'), findsNothing);
      expect(find.textContaining('Push · '), findsNWidgets(2));
      expect(find.textContaining(' (1)'), findsOneWidget);
      expect(find.textContaining(' (2)'), findsOneWidget);
      expect(
        find.text('${l.todayCustomSession} · ${l.plainTodayNoDate}'),
        findsOneWidget,
      );
      await tester.tap(find.textContaining(' (2)'));
      await tester.pumpAndSettle();
      expect(chosen, 'id-b');
    });
  }
}
