import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/l10n/app_localizations.dart';

void main() {
  for (final (language, singular, plural) in [
    ('en', '1 variation', '2 variations'),
    ('it', '1 variante', '2 varianti'),
    ('de', '1 Variante', '2 Varianten'),
    ('es', '1 variante', '2 variantes'),
  ]) {
    test('$language execution counts use singular and plural', () {
      final l = lookupAppLocalizations(Locale(language));
      expect(l.catalogMatchingExecutions(1), singular);
      expect(l.catalogMatchingExecutions(2), plural);
    });
  }
}
