import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../theme/typography.dart';
import '../../widgets/fit_label.dart';
import 'sync_clash_lines.dart';

/// What clashed, one block per clash between hairlines: what it is, the
/// value shown now and the user's. A screen reader reads each block as one,
/// in that order.
class SyncClashList extends StatelessWidget {
  const SyncClashList({super.key, required this.lines});

  final List<SyncClashLine> lines;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, line) in lines.indexed) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 1,
              indent: inset,
              endIndent: inset,
              color: context.tokens.line,
            ),
          Semantics(
            key: ValueKey('sync-clash-$i'),
            container: true,
            excludeSemantics: true,
            label: [
              line.title,
              if ((line.now, line.yours) case (final now?, final yours?)) ...[
                l.syncClashNow,
                line.spoken(now),
                l.syncClashYours,
                line.spoken(yours),
              ],
              if (line.other) l.syncClashOther,
            ].join('\n'),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: inset,
                vertical: 12,
              ),
              child: _Block(line),
            ),
          ),
        ],
      ],
    );
  }

  static const inset = 18.0;
}

class _Block extends StatelessWidget {
  const _Block(this.line);
  final SyncClashLine line;

  /// From this size of the 15 dp values on, a value needs the whole width:
  /// its label goes above it.
  static const _stackedFrom = 22.0;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context), tokens = context.tokens;
    final dim = WorkoutType.body(size: 13, color: tokens.dim);
    final now = line.now, yours = line.yours;
    Widget label(String text) => FitLabel(text, style: dim);
    // A note can be long: it is shown whole and the sheet scrolls.
    Widget value(String text) => FitLabel(
      text,
      maxLines: 200,
      style: line.measured
          ? WorkoutType.mono(size: 15, color: tokens.text)
          : WorkoutType.body(size: 15, color: tokens.text),
    );
    final stacked = MediaQuery.textScalerOf(context).scale(15) >= _stackedFrom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FitLabel(
          line.title,
          maxLines: 4,
          style: WorkoutType.body(
            size: 15,
            weight: FontWeight.w500,
            color: tokens.text,
          ),
        ),
        if (now != null && yours != null)
          if (stacked)
            for (final (name, text) in [
              (l.syncClashNow, now),
              (l.syncClashYours, yours),
            ]) ...[const SizedBox(height: 6), label(name), value(text)]
          else
            Table(
              columnWidths: const {
                0: IntrinsicColumnWidth(),
                1: FlexColumnWidth(),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                for (final (name, text) in [
                  (l.syncClashNow, now),
                  (l.syncClashYours, yours),
                ])
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          top: 4,
                          end: 16,
                        ),
                        child: label(name),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: value(text),
                      ),
                    ],
                  ),
              ],
            ),
        if (line.other) ...[
          const SizedBox(height: 6),
          FitLabel(l.syncClashOther, maxLines: 2, style: dim),
        ],
      ],
    );
  }
}
