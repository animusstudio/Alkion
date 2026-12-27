import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The page of the body figure runs in a native view on Android and on iOS.
/// Both must serve the same files under the same rules and take the same
/// messages, so what each source states is read and compared here.
void main() {
  const android = 'android/app/src/main';
  final kotlin = File(
    '$android/kotlin/dev/animusstudio/alkion/CharacterBodyView.kt',
  ).readAsStringSync();
  final guard = File(
    '$android/java/dev/animusstudio/alkion/BodyPickGuard.java',
  ).readAsStringSync();
  final swift = File('ios/Runner/IosCharacterBody.swift').readAsStringSync();
  final delegate = File('ios/Runner/AppDelegate.swift').readAsStringSync();
  final project = File(
    'ios/Runner.xcodeproj/project.pbxproj',
  ).readAsStringSync();

  /// The part of [source] that [pattern] captures; it must be there once.
  String part(String source, String pattern) {
    final matches = RegExp(pattern, dotAll: true).allMatches(source).toList();
    expect(matches, hasLength(1), reason: pattern);
    return matches.single[1]!;
  }

  List<String> strings(String source) => [
    for (final match in RegExp('"([^"]*)"').allMatches(source)) match[1]!,
  ];

  /// The strings of a list, a set or a table, in order.
  void same(String kotlinOrJava, String swiftPattern) => expect(
    strings(part(swift, swiftPattern)),
    unorderedEquals(strings(kotlinOrJava)),
  );

  test('both serve the same files with the same types', () {
    final page = strings(
      part(kotlin, r'for \(name in listOf\(("index\.html".*?)\)\) \{'),
    );
    expect(strings(part(swift, r'for name in \[(.*?)\] \{')), page);
    // Every file of the page, and no other.
    expect(page.toSet(), {
      for (final file in Directory('assets/character_body').listSync())
        file.uri.pathSegments.last,
    });
    expect(
      strings(part(swift, r'pathExtension \{(.*?)\n      \}')),
      strings(part(kotlin, r"substringAfterLast\('\.'\)\) \{(.*?)\n\s+\}")),
    );
    same(
      part(kotlin, r'(origin \+ "SpaceMono.*?"font/ttf")'),
      r'(bodyOrigin \+ "SpaceMono.*?"font/ttf")',
    );
    same(
      part(kotlin, r'(for \(style in .*?"image/png")'),
      r'(for style in .*?"image/png")',
    );
    for (final source in [kotlin, swift]) {
      expect(source, contains('"body_models/figure/'));
    }
    expect(kotlin, contains(r'"models/$style/$name"'));
    expect(swift, contains(r'"models/\(style)/\(name)"'));
  });

  test('both answer with the same headers and content rules', () {
    final rules = strings(
      part(kotlin, r'200, "OK", mapOf\((.*?)\n\s+\), application'),
    );
    expect(rules, hasLength(6));
    expect(rules.last, startsWith("default-src 'none'; script-src 'self';"));
    expect(strings(part(swift, r'let headers = \[(.*?)\n  \]')), rules);
    expect(kotlin, contains('if (disposed || request.method != "GET")'));
    expect(swift, contains('request.httpMethod == "GET"'));
  });

  test('both hold messages to the same names and limits', () {
    same(
      part(guard, r'REGIONS = Set\.of\((.*?)\)'),
      r'bodyRegions: Set<String> = \[(.*?)\]',
    );
    same(
      part(guard, r'TOKEN = Set\.of\((.*?)\)'),
      r'static let keys = \[(.*?)\]',
    );
    same(
      part(guard, r' KEYS = Set\.of\((.*?)\)'),
      r'BodyPick \{\s+static let keys: Set<String> = \[(.*?)\]',
    );
    same(
      part(guard, r'VIEW = Set\.of\((.*?)\)'),
      r'viewKeys: Set<String> = \[(.*?)\]',
    );
    same(
      part(kotlin, r'val keys = setOf\((.*?)\)'),
      r'BodyDisplay \{\s+static let keys: Set<String> = \[(.*?)\]',
    );
    same(
      part(kotlin, r'interaction\.keys != setOf\((.*?)\)'),
      r'interactionKeys: Set<String> = \[(.*?)\]',
    );
    expect(
      part(swift, r'bodyProtocol: Int64 = (\d+)'),
      part(guard, r'VERSION = (\d+);'),
    );
    expect(
      part(swift, r'maxMessage = (\d+)'),
      part(kotlin, r'text\.length > (\d+)'),
    );
    expect(
      double.parse(part(swift, r'pickLimit = ([\d.]+)')) * 1000,
      int.parse(part(kotlin, r'postDelayed\(pickTimeout!!, (\d+)\)')),
    );
    expect(guard, contains('MAX_PITCH = Math.PI / 4'));
    expect(swift, contains('maxPitch = Double.pi / 4'));
  });

  test('both allow the same values', () {
    /// The numbers and the strings that each side states for one value.
    void equal(String what, String kotlinOrJava, String inSwift) {
      List<Object> values(String text) => [
        ...strings(text),
        for (final match in RegExp(r'\d+(\.\d+)?').allMatches(
          text.replaceAll('_', '').replaceAll(RegExp(r'"[^"]*"|\.{2,3}'), ' '),
        ))
          double.parse(match[0]!),
      ];
      expect(values(kotlinOrJava), isNotEmpty, reason: what);
      expect(values(inSwift), values(kotlinOrJava), reason: what);
    }

    equal(
      'styles',
      part(kotlin, r'map\["style"\] !in listOf\((.*?)\)'),
      part(swift, r'\[([^\]]*)\]\.contains\(style\)'),
    );
    equal(
      'themes',
      part(kotlin, r'map\["theme"\] !in listOf\((.*?)\)'),
      part(swift, r'\[([^\]]*)\]\.contains\(theme\)'),
    );
    equal(
      'states',
      part(kotlin, r'status !in listOf\((.*?)\)'),
      part(swift, r'\[([^\]]*)\]\.contains\(status\)'),
    );
    equal(
      'colours',
      part(kotlin, r'it !in (\d+\.\.\d+) \}'),
      '0 ${part(swift, r'bodyInteger\(\$0\)\.map \{ \$0 <= (\d+) \}')}',
    );
    equal(
      'scores',
      part(kotlin, r'it\.toDouble\(\) !in (\S+) \}'),
      part(swift, r'bodyNumber\(\$0\)\.map \{ \((\S+)\)\.contains'),
    );
    equal(
      'whole numbers',
      part(guard, r'longValue\(\) <= (\d+)L'),
      part(swift, r'\(0\.\.\.([\d_]+)\)\.contains\(number'),
    );
    equal(
      'zoom',
      part(guard, r'if \((zoom < \d+ \|\| zoom > \d+)\)'),
      part(swift, r'\((\d+\.\.\.\d+)\)\.contains\(zoom\)'),
    );
    final reach = part(guard, r'doubleValue\(\)\) > (\(zoom - 1\) / 2)\)');
    for (final axis in ['x', 'y']) {
      expect(swift, contains('abs($axis) <= $reach'));
    }
    expect(swift, contains('abs(pitch) <= maxPitch'));
    for (final angle in ['yaw', 'turn']) {
      expect(kotlin, contains('$angle < 0 || $angle >= Math.PI * 2'));
      expect(swift, contains('bodyAngle(map["$angle"]) != nil'));
    }
    expect(swift, contains('angle >= 0, angle < Double.pi * 2'));
    expect(guard, contains('n < 0 || n >= 1'));
    expect(swift, contains(r'$0 >= 0 && $0 < 1'));
  });

  test('iOS registers the view and takes the figure from Android', () {
    const name = 'dev.animusstudio.alkion/character-body';
    expect(kotlin, contains('"$name/\$id"'));
    expect(swift, contains('viewType = "$name"'));
    expect(delegate, contains('withId: IosCharacterBodyFactory.viewType'));
    // A folder, not single files: Xcode would rewrite a picture on its own.
    expect(
      project,
      contains(
        'lastKnownFileType = folder; name = body_models; '
        'path = ../android/app/src/main/assets/body_models; '
        'sourceTree = SOURCE_ROOT;',
      ),
    );
  });
}
