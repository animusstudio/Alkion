import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/ui/today_labels.dart';
import 'package:alkion/util/dates.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  final l = lookupAppLocalizations(const Locale('en'));
  setUpAll(() => initializeDateFormatting());

  for (final locale in const ['en', 'it']) {
    final ll = lookupAppLocalizations(Locale(locale));
    group('todayDateLabel ($locale)', () {
      test('a calendar day reads as the short date', () {
        expect(
          todayDateLabel(ll, '2026-11-03', locale),
          locale == 'en' ? '3 Nov' : '3 nov',
        );
        expect(
          todayDateLabel(ll, '2026-11-03', locale, weekday: true),
          locale == 'en' ? 'Tue 3 Nov' : 'mar 3 nov',
        );
      });
      test('an invalid or empty day reads No date, never the stored text', () {
        for (final raw in ['2026-02-31', 'not-a-day', '']) {
          expect(todayDateLabel(ll, raw, locale), ll.plainTodayNoDate);
          expect(
            todayDateLabel(ll, raw, locale, weekday: true),
            ll.plainTodayNoDate,
          );
        }
      });
    });

    group('todayDaysAgoLabel ($locale)', () {
      test('a calendar day reads how long ago it was', () {
        final now = DateTime.now();
        final today = isoDate(now);
        final yesterday = isoDate(DateTime(now.year, now.month, now.day - 1));
        expect(todayDaysAgoLabel(ll, today), ll.sessionToday);
        expect(todayDaysAgoLabel(ll, yesterday), ll.sessionYesterday);
      });
      test('an invalid or empty day reads No date, never the stored text', () {
        for (final raw in ['2026-02-31', 'not-a-day', '']) {
          expect(todayDaysAgoLabel(ll, raw), ll.plainTodayNoDate);
        }
      });
    });
  }

  group('todayHeaderLine', () {
    test('names the next day in rotation', () {
      expect(
        todayHeaderLine(l, date: 'Thu 24 Sep', nextName: 'Lower B'),
        'Thu 24 Sep · Next: Lower B',
      );
    });
    test('an active workout wins over the rotation', () {
      expect(
        todayHeaderLine(
          l,
          date: 'Thu 24 Sep',
          nextName: 'Lower B',
          activeName: 'Upper B',
        ),
        'Thu 24 Sep · Upper B',
      );
    });
    test('no training days: the date alone', () {
      expect(todayHeaderLine(l, date: 'Thu 24 Sep'), 'Thu 24 Sep');
    });
  });

  group('setsVsLastWeek', () {
    test('more sets than last week', () {
      expect(setsVsLastWeek(l, 28, 23), '+5 vs last week');
    });
    test('fewer sets, with a true minus', () {
      expect(setsVsLastWeek(l, 23, 31), '−8 vs last week');
    });
    test('the same', () {
      expect(setsVsLastWeek(l, 12, 12), 'same as last week');
    });
    test('nothing last week', () {
      expect(setsVsLastWeek(l, 23, 0), '+23 vs last week');
    });
  });

  group('weeklyVolumeRows', () {
    test('a muscle with a target and no sets shows as 0 of its target', () {
      final rows = weeklyVolumeRows(
        [(muscle: 'back', sets: 14), (muscle: 'chest', sets: 11)],
        {'back': 14, 'chest': 12, 'calves': 9, 'hamstrings': 12},
      );
      expect(rows, [
        (muscle: 'back', sets: 14, target: 14),
        (muscle: 'chest', sets: 11, target: 12),
        (muscle: 'hamstrings', sets: 0, target: 12),
        (muscle: 'calves', sets: 0, target: 9),
      ]);
    });

    test('ties order by muscle name, whatever order they arrive in', () {
      final rows = weeklyVolumeRows(
        [
          (muscle: 'quads', sets: 6),
          (muscle: 'back', sets: 6),
          (muscle: 'core', sets: 9),
        ],
        {'triceps': 8, 'calves': 8, 'biceps': 10},
      );
      expect(rows.map((r) => r.muscle).toList(), [
        'core',
        'back',
        'quads',
        'biceps',
        'calves',
        'triceps',
      ]);
    });

    test(
      'a trained muscle without a target counts as on target; zero targets are skipped',
      () {
        final rows = weeklyVolumeRows(
          [(muscle: 'forearms', sets: 4)],
          {'calves': 0},
        );
        expect(rows, [(muscle: 'forearms', sets: 4, target: 4)]);
      },
    );

    test('a target under a key that is no catalog group adds no row', () {
      final rows = weeklyVolumeRows(
        [(muscle: 'chest', sets: 3)],
        {'legs': 12, 'Chest': 4, '': 2, 'glutes': 6},
      );
      expect(rows, [
        (muscle: 'chest', sets: 3, target: 3),
        (muscle: 'glutes', sets: 0, target: 6),
      ]);
    });
  });
}
