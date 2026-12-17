import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/today_stat_tiles.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../support/l10n_harness.dart';

final _l = lookupAppLocalizations(const Locale('en'));

const _waiting = AsyncSnapshot<int>.waiting();
final _failed = AsyncSnapshot<int>.withError(
  ConnectionState.active,
  StateError('read failed'),
);
AsyncSnapshot<int> _count(int n) =>
    AsyncSnapshot.withData(ConnectionState.active, n);

const _recentWaiting = AsyncSnapshot<List<TodayRecentPr>>.waiting();
final _recentFailed = AsyncSnapshot<List<TodayRecentPr>>.withError(
  ConnectionState.active,
  StateError('read failed'),
);
AsyncSnapshot<List<TodayRecentPr>> _recent(List<TodayRecentPr> prs) =>
    AsyncSnapshot.withData(ConnectionState.active, prs);

/// The one cell of the band on screen.
StatCell _tile(WidgetTester tester) =>
    tester.widget<StatBand>(find.byType(StatBand)).cells.single;

/// [cell] in the shared band, as Today shows it.
Widget _band(StatCell Function(AppLocalizations l) cell) => Builder(
  builder: (context) => StatBand(cells: [cell(AppLocalizations.of(context))]),
);

/// What a screen reader reads for the cell keyed [key]: its label and
/// value merged into one node.
Future<String> _spoken(WidgetTester tester, Key key) async {
  final semantics = tester.ensureSemantics();
  await tester.pump();
  final label = tester.getSemantics(find.byKey(key)).label;
  semantics.dispose();
  return label;
}

void main() {
  setUpAll(() => initializeDateFormatting());

  test('todayStatState: error wins, no data is loading', () {
    expect(todayStatState(_waiting), TodayStatState.loading);
    expect(todayStatState(_failed), TodayStatState.unavailable);
    expect(todayStatState(_count(0)), TodayStatState.ready);
    expect(
      todayStatState(const AsyncSnapshot<int>.nothing()),
      TodayStatState.loading,
    );
  });

  group('sets tile', () {
    testWidgets('loading shows — with a loading label, never 0', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todaySetsCell(l, thisWeek: _waiting, lastWeek: _waiting),
          ),
        ),
      );
      expect(_tile(tester).value, '—');
      expect(_tile(tester).detail, isNull);
      expect(find.text('0'), findsNothing);
      expect(
        await _spoken(tester, const Key('today-stat-sets')),
        '${_l.todaySetsThisWeek.toUpperCase()}\n${_l.todayStatLoading}',
      );
    });

    testWidgets('an error shows — and a Couldn\'t load line', (tester) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todaySetsCell(l, thisWeek: _failed, lastWeek: _count(3)),
          ),
        ),
      );
      expect(_tile(tester).value, '—');
      expect(_tile(tester).detail, _l.plainTodayCouldntLoad);
      // Spoken once: the line says it, the dash says nothing.
      expect(
        await _spoken(tester, const Key('today-stat-sets')),
        '${_l.todaySetsThisWeek.toUpperCase()}\n${_l.plainTodayCouldntLoad}',
      );
    });

    testWidgets('data shows the count and the change from last week', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todaySetsCell(l, thisWeek: _count(0), lastWeek: _count(4)),
          ),
        ),
      );
      expect(_tile(tester).value, '0');
      expect(_tile(tester).detail, _l.todayVsLastWeek('−4'));
    });

    testWidgets('a missing last week is not compared with zero', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todaySetsCell(l, thisWeek: _count(5), lastWeek: _waiting),
          ),
        ),
      );
      expect(_tile(tester).value, '5');
      expect(_tile(tester).detail, isNull);
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todaySetsCell(l, thisWeek: _count(5), lastWeek: _failed),
          ),
        ),
      );
      expect(_tile(tester).detail, _l.plainTodayCouldntLoad);
    });
  });

  group('PRs tile', () {
    testWidgets('loading shows the dash, never 0 or "none yet"', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todayPrsCell(
              l,
              localeName: 'en',
              prs: _waiting,
              recent: _recentWaiting,
            ),
          ),
        ),
      );
      expect(_tile(tester).value, '—');
      expect(find.text(_l.todayNoPrsShort), findsNothing);
      expect(
        await _spoken(tester, const Key('today-stat-prs')),
        '${_l.todayPrsThisWeek.toUpperCase()}\n${_l.todayStatLoading}',
      );
    });

    testWidgets('an error shows — and a Couldn\'t load line', (tester) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todayPrsCell(
              l,
              localeName: 'en',
              prs: _failed,
              recent: _recent(const []),
            ),
          ),
        ),
      );
      expect(_tile(tester).value, '—');
      expect(_tile(tester).detail, _l.plainTodayCouldntLoad);
    });

    testWidgets('data shows the count and the latest PR date', (tester) async {
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todayPrsCell(
              l,
              localeName: 'en',
              prs: _count(0),
              recent: _recent(const []),
            ),
          ),
        ),
      );
      expect(_tile(tester).value, '0');
      expect(_tile(tester).detail, _l.todayNoPrsShort);
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todayPrsCell(
              l,
              localeName: 'en',
              prs: _count(2),
              recent: _recent(const [
                (exerciseId: 'bench', weight: 100, reps: 5, date: '2026-11-03'),
              ]),
            ),
          ),
        ),
      );
      expect(_tile(tester).value, '2');
      expect(_tile(tester).detail, startsWith('last '));
      await tester.pumpWidget(
        wrapL10n(
          _band(
            (l) => todayPrsCell(
              l,
              localeName: 'en',
              prs: _count(2),
              recent: _recentFailed,
            ),
          ),
        ),
      );
      expect(_tile(tester).detail, _l.plainTodayCouldntLoad);
    });
  });

  group('Recent PRs placeholder', () {
    Future<Widget?> placeholder(
      WidgetTester tester,
      AsyncSnapshot<List<TodayRecentPr>> snap,
    ) async {
      Widget? result;
      await tester.pumpWidget(
        wrapL10n(
          Builder(
            builder: (context) {
              result = todayRecentPrsPlaceholder(context, snap);
              return result ?? const SizedBox.shrink();
            },
          ),
        ),
      );
      return result;
    }

    testWidgets('loading shows the dash, not "No PRs yet"', (tester) async {
      expect(await placeholder(tester, _recentWaiting), isNotNull);
      expect(find.byKey(const Key('today-recent-prs-loading')), findsOneWidget);
      expect(find.bySemanticsLabel(_l.todayRecentPrsLoading), findsOneWidget);
      expect(find.text(_l.todayNoPrsYet), findsNothing);
    });

    testWidgets('an error shows the Couldn\'t load line', (tester) async {
      expect(await placeholder(tester, _recentFailed), isNotNull);
      expect(find.text(_l.plainTodayCouldntLoad), findsOneWidget);
      expect(find.text(_l.todayNoPrsYet), findsNothing);
    });

    testWidgets('only a read that found none says "No PRs yet"', (
      tester,
    ) async {
      expect(await placeholder(tester, _recent(const [])), isNotNull);
      expect(find.text(_l.todayNoPrsYet), findsOneWidget);
      expect(
        await placeholder(
          tester,
          _recent(const [
            (exerciseId: 'bench', weight: null, reps: 5, date: '2026-11-03'),
          ]),
        ),
        isNull,
      );
    });
  });

  group('undated values', () {
    for (final locale in const [Locale('en'), Locale('it')]) {
      testWidgets('the latest PR with no calendar day reads No date '
          '(${locale.languageCode})', (tester) async {
        final l = lookupAppLocalizations(locale);
        for (final raw in ['', '2026-02-31', 'not-a-day']) {
          await tester.pumpWidget(
            wrapL10n(
              _band(
                (l) => todayPrsCell(
                  l,
                  localeName: locale.toLanguageTag(),
                  prs: _count(1),
                  recent: _recent([
                    (exerciseId: 'bench', weight: 100, reps: 5, date: raw),
                  ]),
                ),
              ),
              locale: locale,
            ),
          );
          expect(_tile(tester).detail, l.plainTodayNoDate);
          if (raw.isNotEmpty) {
            expect(find.textContaining(raw), findsNothing);
          }
        }
      });

      testWidgets('a failed tile is one Couldn\'t load line '
          '(${locale.languageCode})', (tester) async {
        final l = lookupAppLocalizations(locale);
        await tester.pumpWidget(
          wrapL10n(
            _band(
              (l) => todaySetsCell(l, thisWeek: _failed, lastWeek: _count(3)),
            ),
            locale: locale,
          ),
        );
        expect(_tile(tester).value, l.plainTodayNoValue);
        expect(_tile(tester).detail, l.plainTodayCouldntLoad);
        expect(find.textContaining('read failed'), findsNothing);
        expect(find.textContaining('StateError'), findsNothing);
      });
    }
  });
}
