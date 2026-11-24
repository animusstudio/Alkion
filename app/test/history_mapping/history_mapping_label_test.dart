import 'package:alkion/history_mapping/history_mapping.dart';
import 'package:alkion/history_mapping/history_mapping_label.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_fonts.dart';
import '../support/l10n_harness.dart';
import '../support/screen_harness.dart' show setPhone;

void main() {
  setUpAll(preloadAppFonts);
  for (final locale in ['en', 'it', 'de', 'es']) {
    testWidgets(
      'History attribution retains source and approximation in details at 320dp in $locale',
      (tester) async {
        setPhone(tester, width: 320, textScale: 2);
        final mapping = HistoryMapping(
          sourceName: 'Synthetic Original Row',
          status: 'approximate',
          rationale: 'Reviewed substitute, original evidence preserved.',
          variantId: 'synthetic',
          variantRevision: 1,
          displayName: 'Synthetic mapped variant',
          measurementProfile: 'load_reps',
        );
        await tester.pumpWidget(
          wrapL10n(
            HistoryMappingScope(
              mappings: {'exercise': mapping},
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Synthetic Original Row'),
                  HistoryMappingLabel(exerciseId: 'exercise'),
                ],
              ),
            ),
            locale: Locale(locale),
          ),
        );
        expect(find.text('Synthetic Original Row'), findsOneWidget);
        expect(find.textContaining('Synthetic mapped variant'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
