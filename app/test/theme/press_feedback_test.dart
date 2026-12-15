import 'dart:io';

import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/press_feedback.dart';
import 'package:alkion/theme/tokens.dart';
import 'package:alkion/widgets/plan_form.dart';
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
        await gesture.up();
        await tester.pumpAndSettle();
      });

      Future<MaterialInkController> pressButton(
        WidgetTester tester,
        bool secondary,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: PrimaryBtn(
                  'Save',
                  key: const Key('btn'),
                  enabled: true,
                  onTap: () {},
                  secondary: secondary,
                ),
              ),
            ),
          ),
        );
        final material = Material.of(
          tester.element(
            find.descendant(
              of: find.byKey(const Key('btn')),
              matching: find.byType(InkWell),
            ),
          ),
        );
        await tester.startGesture(
          tester.getCenter(find.byKey(const Key('btn'))),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        return material;
      }

      testWidgets(
        'a pressed secondary PrimaryBtn paints the neutral highlight',
        (tester) async {
          final material = await pressButton(tester, true);
          expect(material, paints..rect(color: press));
        },
      );

      testWidgets(
        'a pressed primary PrimaryBtn keeps a visible stock overlay',
        (tester) async {
          final material = await pressButton(tester, false);
          final stock = tokens.onAction.withValues(alpha: .1);
          expect(material, paints..rect(color: stock));
          expect(stock.a, greaterThan(0));
          expect(stock, isNot(press));
          expect(stock, isNot(tokens.accent));
          expect(stock, isNot(tokens.focus));
          expect(
            tokens.onAction,
            isNot(tokens.action),
            reason: 'the overlay must contrast with the primary fill',
          );
        },
      );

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
    final tintedForeground = RegExp(
      r'\b(foregroundColor|iconColor)\s*:[^,;]*'
      r'\.(accent\w*|danger|info|focus|caution|success)\b',
    );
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
      // A tinted button foreground derives a tinted overlay that beats the
      // theme: the same statement must apply the shared overlay.
      for (final m in RegExp(r'\bstyleFrom\(').allMatches(source)) {
        final open = m.end - 1;
        final close = _matching(source, open);
        if (close < 0) continue;
        var end = close + 1;
        while (true) {
          final rest = source.substring(end);
          final chain = RegExp(r'^\s*\.copyWith\(').firstMatch(rest);
          if (chain == null) break;
          final next = _matching(source, end + chain.end - 1);
          if (next < 0) break;
          end = next + 1;
        }
        final statement = source.substring(open, end);
        if (tintedForeground.hasMatch(source.substring(open, close)) &&
            !statement.contains('pressOverlay(')) {
          hits.add('${where(m)} tinted foreground without pressOverlay');
        }
      }
      if (file.path.endsWith('theme/app_theme.dart')) continue;
      for (final m in RegExp(r'\bsplashFactory\s*:').allMatches(source)) {
        hits.add('${where(m)} splashFactory outside the theme');
      }
    }
    expect(hits, isEmpty);
  });
}

/// Index of the parenthesis closing the one at [open], or -1.
int _matching(String source, int open) {
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final c = source[i];
    if (c == '(') depth++;
    if (c == ')' && --depth == 0) return i;
  }
  return -1;
}
