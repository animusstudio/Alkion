import 'package:alkion/theme/alkion_icon.dart';
import 'package:alkion/widgets/fit_label.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// One row of the open `showWActionSheet`: its label, its leading icon and
/// whether it takes a tap.
typedef SheetRow = ({String label, AlkionGlyph? icon, bool enabled});

/// The rows of the open action sheet, top to bottom.
List<SheetRow> sheetRows(WidgetTester tester) => [
  for (
    var i = 0;
    find
        .byKey(ValueKey('sheet-action-$i'), skipOffstage: false)
        .evaluate()
        .isNotEmpty;
    i++
  )
    () {
      final row = find.byKey(ValueKey('sheet-action-$i'), skipOffstage: false);
      final icons = find.descendant(
        of: row,
        matching: find.byType(AlkionIcon),
        skipOffstage: false,
      );
      return (
        label: tester
            .widget<FitLabel>(
              find.descendant(
                of: row,
                matching: find.byType(FitLabel),
                skipOffstage: false,
              ),
            )
            .text!,
        icon: icons.evaluate().isEmpty
            ? null
            : tester.widget<AlkionIcon>(icons.first).glyph,
        enabled: tester.widget<GestureDetector>(row).onTap != null,
      );
    }(),
];
