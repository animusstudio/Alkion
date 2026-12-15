import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:alkion/util/dates.dart';

void main() {
  setUpAll(() async {
    // DateFormat for non-system locales needs the symbol tables loaded.
    await initializeDateFormatting();
  });

  test('weekStart returns the Monday 00:00 of the given date', () {
    // 2026-05-31 is a Sunday → week started Mon 2026-05-25
    expect(isoDate(weekStart(DateTime(2026, 5, 31))), '2026-05-25');
    // 2026-05-25 is a Monday → itself
    expect(isoDate(weekStart(DateTime(2026, 5, 25, 14))), '2026-05-25');
  });
  test('daysAgo buckets', () {
    final now = DateTime(2026, 5, 31);
    expect(daysAgo('2026-05-31', now: now), (kind: 'today', count: 0));
    expect(daysAgo('2026-05-30', now: now), (kind: 'yesterday', count: 0));
    expect(daysAgo('2026-05-28', now: now), (kind: 'days', count: 3));
    expect(daysAgo('2026-05-10', now: now), (kind: 'weeks', count: 3));
  });
  test('weekdayShort: 0=Mon .. 6=Sun (en)', () {
    expect(weekdayShort(0, 'en'), 'Mon');
    expect(weekdayShort(6, 'en'), 'Sun');
  });
  test('fmtDate (en) keeps day-before-month order', () {
    expect(fmtDate('2026-05-31', 'en', weekday: true), 'Sun 31 May');
    // non-Sunday: catches a wrong weekday offset
    expect(fmtDate('2026-05-25', 'en', weekday: true), 'Mon 25 May');
    expect(fmtDate('2026-05-31', 'en'), '31 May');
  });
  test('fmtDateYear: fmtDate with the year after it, in every locale', () {
    expect(fmtDateYear('2025-12-15', 'en'), '15 Dec 2025');
    expect(fmtDateYear('2025-12-15', 'de'), '15 Dez. 2025');
    expect(fmtDateYear('2025-12-15', 'es'), '15 dic 2025');
    expect(fmtDateYear('2025-12-15', 'it'), '15 dic 2025');
    for (final locale in ['en', 'de', 'es', 'it']) {
      for (final day in ['2025-12-15', '2026-09-07', '2026-01-04']) {
        expect(
          fmtDateYear(day, locale),
          '${fmtDate(day, locale)} ${day.substring(0, 4)}',
          reason: '$locale $day',
        );
      }
    }
    expect(fmtDateYear('garbage', 'en'), fmtDate('garbage', 'en'));
  });
  test('fmtDateInYear: short in today\'s year, with the year before it', () {
    final today = DateTime(2026, 12, 10);
    expect(fmtDateInYear('2026-01-09', 'en', today: today), '9 Jan');
    expect(fmtDateInYear('2025-12-09', 'en', today: today), '9 Dec 2025');
    expect(
      fmtDateInYear('2026-09-24', 'en', today: today, weekday: true),
      'Thu 24 Sep',
    );
    expect(
      fmtDateInYear('2025-09-24', 'en', today: today, weekday: true),
      'Wed 24 Sep 2025',
    );
    for (final locale in ['en', 'de', 'es', 'it']) {
      expect(
        fmtDateInYear('2025-12-15', locale, today: today),
        fmtDateYear('2025-12-15', locale),
        reason: locale,
      );
      expect(
        fmtDateInYear('2026-12-15', locale, today: today),
        fmtDate('2026-12-15', locale),
        reason: locale,
      );
    }
    // A later year carries its year too; an unavailable date reads as such.
    expect(fmtDateInYear('2027-01-02', 'en', today: today), '2 Jan 2027');
    expect(
      fmtDateInYear('garbage', 'en', today: today),
      fmtDate('garbage', 'en'),
    );
  });
  test('fmtMonthYear: the localized short month and the year', () {
    expect(fmtMonthYear('2026-03-14', 'en'), 'Mar 2026');
    expect(fmtMonthYear('2026-03-14', 'it'), 'mar 2026');
    expect(fmtMonthYear('2026-03-14', 'de'), 'März 2026');
    expect(fmtMonthYear('2026-03-14', 'es'), 'mar 2026');
    // The locale data's own abbreviations, kept as they are.
    expect(fmtMonthYear('2026-09-30', 'de'), 'Sept. 2026');
    expect(fmtMonthYear('2026-01-05', 'es'), 'ene 2026');
    expect(fmtMonthYear('2026-09-30', 'it'), 'set 2026');
  });
  test('fmtMonthYear: the first and last day stay in their month', () {
    expect(fmtMonthYear('2026-03-01', 'en'), 'Mar 2026');
    expect(fmtMonthYear('2026-03-31', 'en'), 'Mar 2026');
  });
  test('fmtMonthYear: null, empty or garbage gives null, never a throw', () {
    expect(fmtMonthYear(null, 'en'), isNull);
    expect(fmtMonthYear('', 'en'), isNull);
    expect(fmtMonthYear('garbage', 'en'), isNull);
  });
}
