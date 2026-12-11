import 'dart:io';
import 'dart:ui' as ui;

import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/theme/typography.dart';
import 'package:alkion/widgets/dot_chart.dart';
import 'package:alkion/widgets/stat_band.dart';
import 'package:alkion/widgets/text_tabs.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';

// Optional retained visual evidence of the shared band, dot charts and text
// tabs. Skipped unless an explicit absolute directory is named:
// SHARED_PIECES_CAPTURE_DIR=/tmp/alkion-shared-pieces make -C app test
//   TEST='test/widgets/shared_pieces_capture_test.dart'
const _captureKey = ValueKey('shared-pieces-capture');
final _destination = Platform.environment['SHARED_PIECES_CAPTURE_DIR'];

Future<void> _loadCaptureFonts() async {
  await preloadAppFonts();
  // Explicit registration keeps the test-only Ahem face out of the capture.
  for (final face in [
    (WorkoutType.body().fontFamily!, 'SpaceGrotesk-Regular.ttf'),
    (
      WorkoutType.body(weight: FontWeight.w500).fontFamily!,
      'SpaceGrotesk-Medium.ttf',
    ),
    (WorkoutType.mono().fontFamily!, 'SpaceMono-Regular.ttf'),
  ]) {
    await (FontLoader(
      face.$1,
    )..addFont(rootBundle.load('assets/google_fonts/${face.$2}'))).load();
  }
}

Widget _label(String text, WorkoutTokens t) => Text(
  text.toUpperCase(),
  style: WorkoutType.body(
    size: 12,
    weight: FontWeight.w500,
    color: t.dim,
    letterSpacing: .72,
  ),
);

class _Specimen extends StatefulWidget {
  const _Specimen();

  @override
  State<_Specimen> createState() => _SpecimenState();
}

class _SpecimenState extends State<_Specimen> {
  static const _weeks12 = <num?>[
    52, 55, 41, 6, 48, 30, 47, 38, 52, 47, 40, 34, //
  ];
  static final _weeks52 = <num?>[
    for (var i = 0; i < 52; i++)
      i % 9 == 4 ? null : 20 + (i * 37 % 50) + (i.isEven ? 6 : 0),
  ];
  int _period = 12;
  int _metric = 0;
  int _sel12 = 11;
  int _sel52 = 51;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    const regions = [
      ('Chest', 142),
      ('Back', 131),
      ('Quads', 118),
      ('Shoulders', 96),
      ('Calves', 48),
      ('Abductors', 0),
    ];
    return ColoredBox(
      color: t.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextTabs<int>(
              caption: 'Weeks',
              options: [
                for (final w in const [4, 12, 26, 52])
                  TextTab(value: w, label: '$w'),
              ],
              selected: _period,
              onSelected: (w) => setState(() => _period = w),
            ),
            TextTabs<int>(
              style: TextTabStyle.word,
              trailing: '23 workouts',
              options: [
                for (final (i, m) in const [
                  'Top set',
                  'Est. 1RM',
                  'Volume',
                  'Reps',
                ].indexed)
                  TextTab(value: i, label: m),
              ],
              selected: _metric,
              onSelected: (i) => setState(() => _metric = i),
            ),
            const SizedBox(height: 18),
            _label('Working sets per week', t),
            const SizedBox(height: 10),
            DotColumns(
              values: _weeks12,
              selected: _sel12,
              onSelected: (i) => setState(() => _sel12 = i),
              semanticsLabel: 'Working sets per week',
            ),
            const SizedBox(height: 24),
            DotColumns(
              values: _weeks52,
              selected: _sel52,
              onSelected: (i) => setState(() => _sel52 = i),
              semanticsLabel: 'Working sets per week',
            ),
            const SizedBox(height: 24),
            const StatBand(
              cells: [
                StatCell(label: 'Workouts', value: '14'),
                StatCell(label: 'PRs', value: '6'),
                StatCell(
                  label: 'Volume',
                  value: '90.4',
                  unit: 't',
                  detail: '172 of 192 sets',
                ),
              ],
            ),
            const SizedBox(height: 24),
            const StatBand(
              columns: 2,
              cells: [
                StatCell(
                  label: 'Workouts',
                  value: '36',
                  detail: '3.0 per week',
                ),
                StatCell(
                  label: 'Working sets',
                  value: '582',
                  detail: '16 per workout',
                ),
                StatCell(label: 'Active weeks', value: '11', unit: '/ 12'),
                StatCell(label: 'PRs', value: '12'),
                StatCell(label: 'Exercises', value: '20'),
                StatCell(
                  label: 'Busiest week',
                  value: '59',
                  unit: 'sets',
                  detail: '16 Nov',
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final (i, (name, sets)) in regions.indexed)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: t.line)),
                ),
                child: SizedBox(
                  height: 48,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 104,
                        child: Text(
                          name,
                          style: WorkoutType.body(
                            size: 14.5,
                            color: i == 2 ? t.text : t.dim,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DotBar(
                          value: sets,
                          max: regions.first.$2,
                          emphasis: i == 2,
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '$sets',
                          textAlign: TextAlign.right,
                          style: WorkoutType.mono(
                            size: 14,
                            color: i == 2 ? t.text : t.dim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

void main() {
  setUpAll(_loadCaptureFonts);

  testWidgets('shared pieces specimen on the dark theme', (tester) async {
    final directory = Directory(_destination!);
    if (!directory.isAbsolute) {
      throw StateError('SHARED_PIECES_CAPTURE_DIR must be absolute');
    }
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(412 * 2, 1240 * 2);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.dark, accents[0]),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: RepaintBoundary(key: _captureKey, child: _Specimen()),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = (await tester.runAsync(
      () => boundary.toImage(pixelRatio: 2),
    ))!;
    try {
      await tester.runAsync(() async {
        await directory.create(recursive: true);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('${directory.path}/shared-pieces-dark.png').writeAsBytes(
          png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          flush: true,
        );
      });
    } finally {
      image.dispose();
    }
    await tester.pumpWidget(const SizedBox());
  }, skip: _destination == null);
}
