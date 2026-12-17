import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../widgets/stat_band.dart';
import 'today_labels.dart';

/// One recent PR set, as `StatsRepository.watchRecentPrs` reports it.
typedef TodayRecentPr = ({
  String exerciseId,
  double? weight,
  int? reps,
  String date,
});

/// What a Today stat can show for its stream: its value, that it is still
/// loading, or that it could not be read. Missing data is never a zero.
enum TodayStatState { loading, unavailable, ready }

/// The state of [snap]: an error is [TodayStatState.unavailable], no value
/// yet is [TodayStatState.loading].
TodayStatState todayStatState(AsyncSnapshot<Object?> snap) {
  if (snap.hasError) return TodayStatState.unavailable;
  if (!snap.hasData) return TodayStatState.loading;
  return TodayStatState.ready;
}

/// A [StatCell] whose value is not available: the dash, spoken as loading
/// while it loads, and one "Couldn't load" detail line on error (spoken once,
/// by that line).
StatCell _missingCell(
  AppLocalizations l, {
  required Key key,
  required String label,
  required TodayStatState state,
}) {
  final unavailable = state == TodayStatState.unavailable;
  return StatCell(
    key: key,
    label: label,
    value: l.plainTodayNoValue,
    semanticsLabel: unavailable ? '' : l.todayStatLoading,
    detail: unavailable ? l.plainTodayCouldntLoad : null,
  );
}

/// Today's "Sets this week" cell: this week's working sets and the change
/// from last week.
StatCell todaySetsCell(
  AppLocalizations l, {
  required AsyncSnapshot<int> thisWeek,
  required AsyncSnapshot<int> lastWeek,
}) {
  const key = Key('today-stat-sets');
  final state = todayStatState(thisWeek);
  if (state != TodayStatState.ready) {
    return _missingCell(l, key: key, label: l.todaySetsThisWeek, state: state);
  }
  final sets = thisWeek.requireData;
  // The comparison needs last week's count too; without it, say nothing
  // rather than compare with zero.
  final detail = switch (todayStatState(lastWeek)) {
    TodayStatState.ready => setsVsLastWeek(l, sets, lastWeek.requireData),
    TodayStatState.unavailable => l.plainTodayCouldntLoad,
    TodayStatState.loading => null,
  };
  return StatCell(
    key: key,
    label: l.todaySetsThisWeek,
    value: '$sets',
    detail: detail,
  );
}

/// Today's "PRs this week" cell: this week's PR count and the date of the
/// latest PR.
StatCell todayPrsCell(
  AppLocalizations l, {
  required String localeName,
  required AsyncSnapshot<int> prs,
  required AsyncSnapshot<List<TodayRecentPr>> recent,
}) {
  const key = Key('today-stat-prs');
  final state = todayStatState(prs);
  if (state != TodayStatState.ready) {
    return _missingCell(l, key: key, label: l.todayPrsThisWeek, state: state);
  }
  final detail = switch (todayStatState(recent)) {
    TodayStatState.ready =>
      recent.requireData.isEmpty
          ? l.todayNoPrsShort
          : _lastPrLine(l, recent.requireData.first.date, localeName),
    TodayStatState.unavailable => l.plainTodayCouldntLoad,
    TodayStatState.loading => null,
  };
  return StatCell(
    key: key,
    label: l.todayPrsThisWeek,
    value: '${prs.requireData}',
    detail: detail,
  );
}

/// "last 3 Nov", or just "No date" when the latest PR has no calendar day.
String _lastPrLine(AppLocalizations l, String iso, String localeName) =>
    qualifiedCalendarDate(iso) == null
    ? l.plainTodayNoDate
    : l.todayLastPrDate(fmtDate(iso, localeName));

/// The Recent PRs body when there is no PR row to list: the dash while loading,
/// one "Couldn't load" line on error, and "No PRs yet" only for a read that
/// found none. Null when [snap] has PRs to show.
Widget? todayRecentPrsPlaceholder(
  BuildContext context,
  AsyncSnapshot<List<TodayRecentPr>> snap,
) {
  final l = AppLocalizations.of(context);
  final tokens = context.tokens;
  Widget line(String text, {Key? key, String? semanticsLabel}) => Center(
    key: key,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        text,
        semanticsLabel: semanticsLabel,
        style: WorkoutType.body(size: 12, color: tokens.dim),
      ),
    ),
  );
  return switch (todayStatState(snap)) {
    TodayStatState.loading => line(
      l.plainTodayNoValue,
      key: const Key('today-recent-prs-loading'),
      semanticsLabel: l.todayRecentPrsLoading,
    ),
    TodayStatState.unavailable => line(
      l.plainTodayCouldntLoad,
      key: const Key('today-recent-prs-unavailable'),
    ),
    TodayStatState.ready when snap.requireData.isEmpty => line(l.todayNoPrsYet),
    TodayStatState.ready => null,
  };
}
