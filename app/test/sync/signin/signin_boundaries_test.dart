import 'dart:io';

import 'package:alkion/sync/signin/sign_in_presenter.dart';
import 'package:flutter_test/flutter_test.dart';

import 'native_sign_in_support.dart';

void main() {
  test('the presenter registry holds one presenter', () {
    final registry = AnimusSignInPresenters();
    final one = ScriptedPresenter([]), two = ScriptedPresenter([]);
    registry.register(one);
    registry.unregister(two);
    expect(registry.current, same(one));
    registry.register(two);
    registry.unregister(one);
    expect(registry.current, same(two));
    registry.unregister(two);
    expect(registry.current, isNull);
  });

  test('import boundaries: lib/ never imports tool/, and the sign-in core '
      'is Flutter-free', () {
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      expect(
        entity.readAsStringSync(),
        isNot(matches(RegExp(r'''import\s+['"][^'"]*tool/'''))),
        reason: entity.path,
      );
    }
    for (final core in [
      'browser_port.dart',
      'sign_in_window.dart',
      'sign_in_presenter.dart',
      'native_sign_in.dart',
      'composite_browser.dart',
    ]) {
      final text = File('lib/sync/signin/$core').readAsStringSync();
      expect(text, isNot(contains('package:flutter')), reason: core);
      expect(text, isNot(contains('dart:ui')), reason: core);
      for (final match in RegExp(
        r'''^import\s+'([^']+)';''',
        multiLine: true,
      ).allMatches(text)) {
        final target = match.group(1)!;
        expect(
          target.startsWith('dart:') ||
              target.startsWith('package:meta/') ||
              const {
                'browser_port.dart',
                'sign_in_window.dart',
                'sign_in_presenter.dart',
                'native_sign_in.dart',
              }.contains(target),
          isTrue,
          reason: '$core imports $target',
        );
      }
    }
  });
}
