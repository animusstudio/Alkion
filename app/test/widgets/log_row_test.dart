import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/log_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/layout_expect.dart';

Widget _host(List<Widget> rows, {double width = 412, double textScale = 1}) =>
    MediaQuery(
      data: MediaQueryData(
        size: Size(width, 800),
        textScaler: TextScaler.linear(textScale),
      ),
      child: MaterialApp(
        theme: buildTheme(Brightness.dark, accents[0]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Column(mainAxisSize: MainAxisSize.min, children: rows),
            ),
          ),
        ),
      ),
    );

LogRow _row(
  String date, {
  String value = '80.5kg',
  String? change = '−0.4',
  double dateWidth = 0,
  VoidCallback? onTap,
  Key? key,
}) => LogRow(
  key: key,
  date: date,
  dateWidth: dateWidth,
  value: Text(value),
  change: change == null ? null : Text(change),
  onTap: onTap,
  onTapHint: onTap == null ? null : 'Edit entry',
);

double _centerY(WidgetTester tester, String text) =>
    tester.getCenter(find.text(text)).dy;

void main() {
  setUpAll(preloadAppFonts);

  testWidgets('date, value and change share one line when they fit', (
    tester,
  ) async {
    await tester.pumpWidget(_host([_row('Thu 24 Sep')]));
    expect(
      _centerY(tester, '80.5kg'),
      closeTo(_centerY(tester, 'Thu 24 Sep'), .5),
    );
    expect(
      _centerY(tester, '−0.4'),
      closeTo(_centerY(tester, 'Thu 24 Sep'), .5),
    );
    // Inset 16 dp at both ends; the change ends the row.
    expect(tester.getTopLeft(find.text('Thu 24 Sep')).dx, 16);
    expect(tester.getTopRight(find.text('−0.4')).dx, 412 - 16);
    expect(
      tester.getSize(find.byType(LogRow)).height,
      greaterThanOrEqualTo(48),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('one date column: every value starts at the same place', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host([
        Builder(
          builder: (context) {
            final width = logDateColumnWidth(context, ['9 Jan', '25 Nov 2025']);
            return Column(
              children: [
                _row('9 Jan', value: 'A', dateWidth: width),
                _row('25 Nov 2025', value: 'B', dateWidth: width),
              ],
            );
          },
        ),
      ]),
    );
    expect(
      tester.getTopLeft(find.text('A')).dx,
      tester.getTopLeft(find.text('B')).dx,
    );
    expect(
      tester.getTopLeft(find.text('A')).dx,
      greaterThan(tester.getTopRight(find.text('25 Nov 2025')).dx),
    );
  });

  testWidgets('when they do not fit, value and change move under the date', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        [_row('Donnerstag 24 Sept. 2025', value: '1489.9lb', change: '+101.1')],
        width: 320,
        textScale: 2,
      ),
    );
    final date = tester.getRect(find.text('Donnerstag 24 Sept. 2025'));
    final value = tester.getRect(find.text('1489.9lb'));
    final change = tester.getRect(find.text('+101.1'));
    expect(value.top, greaterThanOrEqualTo(date.bottom));
    expect(change.top, greaterThanOrEqualTo(date.bottom));
    expect(value.left, 16);
    expect(change.right, closeTo(320 - 16, .5));
    expect(change.left, greaterThan(value.right));
    expectNoSplitWords(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long change wraps on its own line beside the value', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        [_row('Thu 24 Sep', value: '—', change: 'Measurement unavailable')],
        width: 320,
        textScale: 2,
      ),
    );
    expect(find.text('Measurement unavailable'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final change in ['+12,500', '+125,000', '+1,250.5']) {
    testWidgets('a wrapped row shows the change whole: $change at 320 dp, '
        'text scale 2', (tester) async {
      await tester.pumpWidget(
        _host(
          [
            LogRow(
              date: 'Donnerstag 24 Sept. 2025',
              value: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('12,500kg × 8', maxLines: 1, softWrap: false),
              ),
              change: Text(change, maxLines: 1, softWrap: false),
            ),
          ],
          width: 320,
          textScale: 2,
        ),
      );
      final text = find.text(change);
      final box = tester.renderObject<RenderBox>(text);
      expect(
        box.size.width,
        greaterThanOrEqualTo(box.getMaxIntrinsicWidth(double.infinity) - .01),
        reason: 'the change is laid out at its natural width',
      );
      expect(
        tester.getRect(text).top,
        greaterThanOrEqualTo(
          tester.getRect(find.text('Donnerstag 24 Sept. 2025')).bottom,
        ),
        reason: 'the row wrapped',
      );
      expect(tester.getRect(text).right, closeTo(320 - 16, .5));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a change too wide for its line scales down instead of being '
      'cut', (tester) async {
    await tester.pumpWidget(
      _host(
        [
          LogRow(
            date: 'Thu 24 Sep',
            value: const Text('12,500kg × 8'),
            change: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: const Text(
                '+1,250,000.5 and then some',
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        ],
        width: 320,
        textScale: 2,
      ),
    );
    expect(
      tester.getRect(find.byType(FittedBox)).right,
      lessThanOrEqualTo(304),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row without a change keeps the one line until the value '
      'alone fills it', (tester) async {
    // Date + gap + value = 80 + 12 + 200 = 292 <= 300: one line. The gap
    // for a change that is not there must not push it under the date.
    await tester.pumpWidget(
      _host([
        const LogRow(
          date: 'Thu 24',
          dateWidth: 80,
          value: SizedBox(key: Key('value'), width: 200, height: 20),
        ),
      ], width: 332),
    );
    final value = tester.getRect(find.byKey(const Key('value')));
    expect(value.left, 16 + 80 + 12);
    expect(value.width, 200);
    final date = tester.getRect(find.text('Thu 24'));
    expect(value.center.dy, closeTo(date.center.dy, 1));
  });

  group('LogDateColumn', () {
    /// Builds a row per date with [column]'s width, at [scale].
    Widget hostFor(LogDateColumn column, List<String> dates, double scale) =>
        _host([
          Builder(
            builder: (context) {
              final width = column.width(context, dates);
              return Column(
                children: [
                  for (final date in dates) _row(date, dateWidth: width),
                ],
              );
            },
          ),
        ], textScale: scale);

    testWidgets('measures once for the same dates, again for new dates or a '
        'new text scale, and keeps the width', (tester) async {
      final column = LogDateColumn();
      final dates = ['9 Jan', '25 Nov 2025'];
      await tester.pumpWidget(hostFor(column, dates, 1));
      expect(column.measurements, 1);
      final width = tester.getTopLeft(find.text('80.5kg').first).dx - 16 - 12;
      // A rebuild (a stream emit, a tab switch) with the same dates.
      await tester.pumpWidget(hostFor(column, [...dates], 1));
      await tester.pumpWidget(hostFor(column, [...dates], 1));
      expect(column.measurements, 1);
      expect(tester.getTopLeft(find.text('80.5kg').first).dx - 16 - 12, width);
      await tester.pumpWidget(hostFor(column, [...dates, '1 Jan'], 1));
      expect(column.measurements, 2);
      await tester.pumpWidget(hostFor(column, [...dates, '1 Jan'], 2));
      expect(column.measurements, 3);
    });

    testWidgets('gives the width logDateColumnWidth gives', (tester) async {
      final column = LogDateColumn();
      late double fromHolder, direct;
      await tester.pumpWidget(
        _host([
          Builder(
            builder: (context) {
              final dates = ['9 Jan', '25 Nov 2025'];
              fromHolder = column.width(context, dates);
              direct = logDateColumnWidth(context, dates);
              return const SizedBox.shrink();
            },
          ),
        ]),
      );
      expect(fromHolder, direct);
      expect(fromHolder, greaterThan(0));
    });
  });

  testWidgets('reads as one node; with a tap it is one 48 dp button that '
      'reaches the edges, its hairline inset', (tester) async {
    final handle = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(
      _host([
        _row('Thu 24 Sep', key: const Key('plain')),
        _row('Wed 23 Sep', key: const Key('button'), onTap: () => taps++),
      ]),
    );
    expect(
      tester.getSemantics(find.byKey(const Key('plain'))),
      isSemantics(label: 'Thu 24 Sep\n80.5kg\n−0.4'),
    );
    final ink = find.descendant(
      of: find.byKey(const Key('button')),
      matching: find.byType(InkWell),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('plain')),
        matching: find.byType(InkWell),
      ),
      findsNothing,
    );
    expect(tester.getRect(ink).left, 0);
    expect(tester.getRect(ink).width, 412);
    expect(tester.getRect(ink).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(ink),
      isSemantics(
        isButton: true,
        hasTapAction: true,
        onTapHint: 'Edit entry',
        label: 'Wed 23 Sep\n80.5kg\n−0.4',
      ),
    );
    await tester.tap(ink);
    expect(taps, 1);
    final line = find.descendant(
      of: find.byKey(const Key('button')),
      matching: find.byWidgetPredicate(
        (w) => w is SizedBox && w.height == 1 && w.child is ColoredBox,
      ),
    );
    expect(tester.getRect(line).left, 16);
    expect(tester.getRect(line).right, 412 - 16);
    handle.dispose();
  });
}
