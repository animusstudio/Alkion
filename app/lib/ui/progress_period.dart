import 'package:flutter/material.dart';

import '../data/progress_sets.dart';
import '../data/progress_weeks.dart';
import '../l10n/app_localizations.dart';
import '../util/dates.dart';
import '../widgets/text_tabs.dart';

/// The period row of Overview and Muscles: light text tabs captioned
/// "Weeks", one per [progressPeriods] entry, each spoken as "{n} weeks".
///
/// The period belongs to the Progress screen, which shares it between the
/// sections: [weeks] is the chosen period and [onChanged] reports a new one,
/// and the chosen one again when it is tapped again.
/// Place it straight in the section's content column.
class ProgressPeriodTabs extends StatelessWidget {
  const ProgressPeriodTabs({
    super.key = const Key('progress-period'),
    required this.weeks,
    required this.onChanged,
  });

  final int weeks;
  final ValueChanged<int> onChanged;

  /// The option of [weeks] weeks, for tests.
  static Key optionKey(int weeks) => ValueKey('progress-period-$weeks');

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return TextTabs<int>(
      caption: l.progressPeriodCaption,
      options: [
        for (final period in progressPeriods)
          TextTab(
            key: optionKey(period),
            value: period,
            label: '$period',
            semanticsLabel: l.progressPeriodWeeks(period),
          ),
      ],
      selected: weeks,
      onSelected: onChanged,
      // The screen retries a failed read on it; otherwise it changes nothing.
      onReselected: onChanged,
    );
  }
}

/// The Progress header's scope line for the newest [weeks] weeks of
/// [window]: "Last 12 weeks · 21 Sep – 13 Dec", from the first week's
/// Monday to the newest week's Sunday. A range across New Year names both
/// years: "Last 52 weeks · 15 Dec 2025 – 13 Dec 2026".
String progressPeriodScope(
  AppLocalizations l,
  ProgressWindow window,
  int weeks,
) {
  final last = window.lastWeek;
  final first = progressAddWeeks(last, 1 - weeks);
  final parts = last.split('-').map(int.parse).toList();
  final sunday = isoDate(
    DateTime.utc(parts[0], parts[1], parts[2]).add(const Duration(days: 6)),
  );
  // Both dates name their year when the range crosses New Year. A date never
  // breaks across lines.
  final years = first.substring(0, 4) != sunday.substring(0, 4);
  String date(String day) =>
      (years ? fmtDateYear(day, l.localeName) : fmtDate(day, l.localeName))
          .replaceAll(' ', '\u00A0');
  return l.progressScopePeriod(weeks, date(first), date(sunday));
}
