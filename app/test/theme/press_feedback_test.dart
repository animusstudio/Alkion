import 'dart:io';

import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/press_feedback.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final themes = <String, ThemeData>{
    'dark': buildTheme(Brightness.dark, accents[0]),
    'light': buildTheme(Brightness.light, accents[0]),
  };

  for (final entry in themes.entries) {
    final theme = entry.value;
    final tokens = theme.extension<WorkoutTokens>()!;
    final press = tokens.text.withValues(alpha: .075);
    final focus = tokens.focus.withValues(alpha: .16);

    group('${entry.key} theme', () {
      test('draws no ripple and sets the neutral and focus colours', () {
        expect(theme.splashFactory, same(NoSplash.splashFactory));
        expect(theme.splashColor, Colors.transparent);
        expect(theme.highlightColor, press);
        expect(theme.hoverColor, press);
        expect(theme.focusColor, focus);
        expect(theme.highlightColor, isNot(tokens.focus));
      });

      testWidgets('a pressed InkWell paints the neutral highlight only', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: InkWell(
                  key: const Key('row'),
                  onTap: () {},
                  child: const SizedBox(width: 200, height: 56),
                ),
              ),
            ),
          ),
        );
        final material = Material.of(
          tester.element(find.byKey(const Key('row'))),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('row'))),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(material, paints..rect(color: press));
        expect(material, isNot(paints..circle()));
        await gesture.up();
        await tester.pumpAndSettle();
      });

      testWidgets('a default TextButton never tints a press with the accent', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: TextButton(
                  key: const Key('button'),
                  onPressed: () {},
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        final context = tester.element(find.byKey(const Key('button')));
        final overlay = Theme.of(context).textButtonTheme.style!.overlayColor!;
        expect(overlay.resolve({WidgetState.pressed}), press);
        expect(overlay.resolve({WidgetState.hovered}), press);
        expect(overlay.resolve({WidgetState.focused}), focus);
        expect(overlay.resolve({}), isNull);
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('button'))),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final material = Material.of(context);
        expect(material, paints..rect(color: press));
        expect(material, isNot(paints..circle()));
        await gesture.up();
        await tester.pumpAndSettle();
      });

      test('outlined and icon button themes use the shared overlay', () {
        for (final overlay in [
          theme.outlinedButtonTheme.style!.overlayColor!,
          theme.iconButtonTheme.style!.overlayColor!,
        ]) {
          expect(overlay.resolve({WidgetState.pressed}), press);
          expect(overlay.resolve({WidgetState.hovered}), press);
          expect(overlay.resolve({WidgetState.focused}), focus);
        }
      });

      test('the helper beats a derived accent or danger overlay', () {
        for (final tint in [tokens.accentText, tokens.danger]) {
          final stock = TextButton.styleFrom(foregroundColor: tint);
          expect(
            stock.overlayColor!.resolve({WidgetState.pressed}),
            isNot(press),
          );
          final style = stock.copyWith(overlayColor: pressOverlay(tokens));
          expect(style.overlayColor!.resolve({WidgetState.pressed}), press);
          expect(style.overlayColor!.resolve({WidgetState.hovered}), press);
          expect(style.overlayColor!.resolve({WidgetState.focused}), focus);
          expect(style.foregroundColor!.resolve({}), tint);
        }
      });
    });
  }

  // An accent or danger press override must not come back: a site that needs
  // a custom foreground adds `.copyWith(overlayColor: pressOverlay(tokens))`.
  test('no lib file tints a press outside the shared helper', () {
    final tinted = RegExp(
      r'\b(overlayColor|splashColor|highlightColor|hoverColor)\s*:'
      r'[^,;]*\.(focus|accent\w*|danger|info)\b',
    );
    final loose = RegExp(r'\boverlayColor\s*:');
    final hits = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.endsWith('theme/press_feedback.dart'));
    for (final file in files) {
      final source = file.readAsStringSync();
      String where(RegExpMatch m) =>
          '${file.path}:${'\n'.allMatches(source.substring(0, m.start)).length + 1}';
      for (final m in tinted.allMatches(source)) {
        hits.add('${where(m)} accent press override');
      }
      for (final m in loose.allMatches(source)) {
        final rest = source.substring(m.end, m.end + 40);
        if (!rest.contains('pressOverlay(') &&
            !rest.trimLeft().startsWith('WidgetStatePropertyAll')) {
          hits.add('${where(m)} overlayColor not from pressOverlay');
        }
      }
    }
    expect(hits, isEmpty);
  });
}
