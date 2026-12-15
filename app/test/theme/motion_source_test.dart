import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every duration and curve in `lib/` comes from `theme/motion.dart`. A new
/// animation names a token there. The few literals that stay are listed
/// below, each with its reason: most are not motion (a timer, a timeout, a
/// gesture threshold), and the rest are motion values kept on purpose next
/// to the code they belong to.
///
/// What counts as a literal:
/// - `Duration(` with `milliseconds:` or `microseconds:`, however it wraps;
/// - a `Duration(` of any unit given straight to `duration:`,
///   `reverseDuration:` or `showDuration:`;
/// - `Curves.`, `Easing.`, `Cubic(`, `Interval(`, `Threshold(`, `Split(`,
///   `FlippedCurve(`, `SawTooth(`, `ElasticOutCurve(` and the other curve
///   constructors.
///
/// Whole-second timers and timeouts that are not handed to an animation
/// are not motion and are not counted.
final _literal = RegExp(
  r'Duration\(\s*(?:milliseconds|microseconds)\s*:'
  r'|\b(?:duration|reverseDuration|showDuration)\s*:\s*(?:const\s+)?Duration\('
  r'|\bCurves\.\w+'
  r'|\bEasing\.\w+'
  r'|\b(?:Cubic|Interval|Threshold|Split|FlippedCurve|SawTooth|ElasticInCurve'
  r'|ElasticOutCurve|ElasticInOutCurve|Catmull\w*Curve)\(',
);

/// Per file: how many literals stay, and why. The count is exact, so a new
/// literal in a listed file fails too, and an entry that no longer matches
/// anything has to go.
const _allowed = <String, ({int count, String reason})>{
  'lib/session/confirmed_set_feedback.dart': (
    count: 1,
    reason: 'a 120 ms poll interval, not an animation',
  ),
  'lib/ui/set_editor_sheet.dart': (
    count: 1,
    reason: 'the 400 ms save debounce timer',
  ),
  'lib/catalog_ui/catalog_loading.dart': (
    count: 1,
    reason: 'the 300 ms limit on holding the first frame for the splash',
  ),
  'lib/catalog_ui/catalog_picker.dart': (
    count: 1,
    reason: 'the 500 ms typing pause before a search runs',
  ),
  'lib/widgets/ruler_picker.dart': (
    count: 6,
    reason:
        'gesture thresholds (glide cap, zoom dwell, hold dwell, hold tick), '
        'and two motion values kept on purpose: the glide time computed '
        'from release speed, and the easeIn mapping of the zoom amount onto '
        'label opacity inside the painter',
  ),
  'lib/widgets/text_motion.dart': (
    count: 3,
    reason:
        'motion kept on purpose: Curves.linear twice, so revealing text '
        'steps evenly, and the delay built from the stagger gap in '
        'microseconds',
  ),
  'lib/main.dart': (
    count: 1,
    reason: 'how long the notification-limit toast stays up, not motion',
  ),
  'lib/session/active_session_screen.dart': (
    count: 3,
    reason: 'how long a toast stays up, not motion',
  ),
  'lib/widgets/rir_picker.dart': (
    count: 1,
    reason: 'how long a tooltip stays up, not motion',
  ),
};

/// The matches in [source], line comments ignored.
List<String> motionLiterals(String source) {
  final code = source
      .split('\n')
      .map((line) {
        final at = line.indexOf('//');
        return at < 0 ? line : line.substring(0, at);
      })
      .join('\n');
  return [for (final m in _literal.allMatches(code)) m.group(0)!];
}

void main() {
  test('the scan finds each kind of literal and skips comments', () {
    expect(
      motionLiterals('final d = Duration(milliseconds: 5);'),
      hasLength(1),
    );
    expect(
      motionLiterals('final d = Duration(\n  microseconds: 5);'),
      hasLength(1),
    );
    expect(
      motionLiterals('x(duration: const Duration(seconds: 2));'),
      hasLength(1),
    );
    expect(motionLiterals('x(curve: Curves.easeIn);'), hasLength(1));
    expect(motionLiterals('x(curve: const Cubic(0, 1, 0, 1));'), hasLength(1));
    expect(motionLiterals('x(curve: Interval(0, .5));'), hasLength(1));
    expect(
      motionLiterals('// Duration(milliseconds: 5) and Curves.linear'),
      isEmpty,
    );
    expect(motionLiterals('final t = Duration(seconds: 1);'), isEmpty);
    expect(
      motionLiterals('x(duration: Motion.base, curve: Motion.curve);'),
      isEmpty,
    );
  });

  test('lib/ holds no duration or curve literal outside the tokens', () {
    final found = <String, int>{};
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path == 'lib/theme/motion.dart') continue;
      final hits = motionLiterals(entity.readAsStringSync());
      if (hits.isNotEmpty) found[path] = hits.length;
    }
    final problems = <String>[];
    for (final entry in found.entries) {
      final allowed = _allowed[entry.key]?.count ?? 0;
      if (entry.value != allowed) {
        problems.add(
          '${entry.key}: ${entry.value} literal(s), $allowed allowed',
        );
      }
    }
    for (final entry in _allowed.entries) {
      if (!found.containsKey(entry.key)) {
        problems.add('${entry.key}: listed but has no literal left');
      }
    }
    expect(
      problems,
      isEmpty,
      reason:
          'Name a token in lib/theme/motion.dart, or list the value in '
          '_allowed with the reason it is not motion.',
    );
  });
}
