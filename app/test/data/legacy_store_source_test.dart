import 'dart:convert';
import 'dart:io';

import 'package:alkion/store/schema.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Dart value of a one-line string literal element (`'…',` or `r"…",`),
/// or null when [line] is anything else.
String? _literal(String line) {
  var text = line.trim();
  if (text.endsWith(',')) text = text.substring(0, text.length - 1);
  final raw = text.startsWith('r');
  if (raw) text = text.substring(1);
  if (text.length < 2 ||
      !const ["'", '"'].contains(text[0]) ||
      text[text.length - 1] != text[0]) {
    return null;
  }
  final body = text.substring(1, text.length - 1);
  // Only escape-free literals compare exactly with their source text.
  return raw || !body.contains(r'\') ? body : null;
}

void main() {
  // The app no longer reads the pre-catalog `reps-compat/1` model: no
  // `reps_compat1_*` view and no `legacy_local_*` column may appear in lib/.
  //
  // In lib/store/schema.dart exactly two sets of lines may name them: the
  // digest-pinned migration 3 statements that create the views (recorded in
  // every existing store, so kept byte for byte) and migration 8's
  // statements that drop them. Each allowed line is one of those statements,
  // literally; any other mention, there or anywhere else in lib/, fails.
  const schemaPath = 'lib/store/schema.dart';
  final pattern = RegExp(r'reps_compat1_|legacy_local_');
  final registry = remoteRecoverySchemaRegistry();
  final allowed = {
    ...registry.at(3).statements.where((s) => s.startsWith('CREATE VIEW ')),
    ...registry.at(8).statements,
  };

  test('no lib file names a reps-compat/1 view or legacy_local_ column, '
      'outside the migration 3 and 8 view statements', () {
    final hits = <String>[];
    final files = Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>().toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final path = file.path.replaceAll(r'\', '/');
      final lines = const LineSplitter().convert(
        utf8.decode(file.readAsBytesSync(), allowMalformed: true),
      );
      for (var i = 0; i < lines.length; i++) {
        if (!pattern.hasMatch(lines[i])) continue;
        if (path == schemaPath && allowed.contains(_literal(lines[i]))) {
          continue;
        }
        hits.add('$path:${i + 1}');
      }
    }
    expect(hits, isEmpty);
  });

  // The inert exercise fields, their decimal evidence, the pure upsert
  // builder, the always-empty PR stream and the editor's PR row and Stats
  // header keys are deleted (store follow-ups D4). The `muscle_group`, `base_weight_kg` and
  // `plate_step_kg` columns stay in the schema; only these Dart names go.
  // Draft JSON keys such as `exerciseMuscleGroup` remain accepted and do not
  // match, because the names below are matched as whole identifiers.
  test('no lib file names a deleted inert exercise field or its readers', () {
    final deleted = RegExp(
      r'\b(muscleGroup|baseWeightKg|plateStepKg|baseWeightEvidence|'
      r'plateStepEvidence|originalBaseWeightEvidence|'
      r'originalPlateStepEvidence|exerciseUpsertOp|watchPrTopSets|'
      r'exerciseEditorPr|exerciseEditorPrHint|exerciseEditorStats|'
      r'exerciseEditorStatsHint)\b',
    );
    final hits = <String>[];
    final files = Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>().toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final lines = const LineSplitter().convert(
        utf8.decode(file.readAsBytesSync(), allowMalformed: true),
      );
      for (var i = 0; i < lines.length; i++) {
        if (deleted.hasMatch(lines[i])) {
          hits.add('${file.path.replaceAll(r'\', '/')}:${i + 1}');
        }
      }
    }
    expect(hits, isEmpty);
  });

  test('the allowed schema lines are the three views created by migration 3 '
      'and dropped by migration 8, each named once per migration', () {
    expect(allowed, hasLength(6));
    expect(
      registry.at(8).statements.every((s) => s.startsWith('DROP VIEW ')),
      isTrue,
    );
    final lines = const LineSplitter()
        .convert(File(schemaPath).readAsStringSync())
        .where(pattern.hasMatch)
        .map(_literal)
        .toList();
    expect(lines, unorderedEquals(allowed));
  });
}
