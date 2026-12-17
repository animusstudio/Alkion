import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/models.dart';

/// Float rounding of a rect measured from global offsets, far below a pixel.
const _rounding = 1e-6;

/// Expects every RIR chip on screen (`rir-<rirMin>`…`rir-<rirMax>`) to be a
/// slot of at least 48×48dp, and returns how many rows the chips sit in.
int expectRirChipsAtLeast48(
  WidgetTester tester, {
  String where = '',
  Finder? within,
}) {
  final tops = <double>{};
  for (var n = rirMin; n <= rirMax; n++) {
    final chip = find.byKey(Key('rir-$n'));
    final slot = tester.getRect(
      within == null ? chip : find.descendant(of: within, matching: chip),
    );
    // A slot's global edges are summed offsets; at a fractional position
    // their difference can land a rounding error under 48.
    expect(
      slot.width,
      greaterThanOrEqualTo(48 - _rounding),
      reason: '$where rir-$n width',
    );
    expect(
      slot.height,
      greaterThanOrEqualTo(48 - _rounding),
      reason: '$where rir-$n height',
    );
    tops.add(slot.top);
  }
  return tops.length;
}

/// Expects the host's [caption] to sit level with the first chip row, as it
/// must when the chips wrap to two rows.
void expectCaptionOnFirstRirRow(WidgetTester tester, Finder caption) {
  expect(
    tester.getCenter(caption).dy,
    moreOrLessEquals(
      tester.getCenter(find.byKey(Key('rir-$rirMin'))).dy,
      epsilon: 0.01,
    ),
  );
}
