import 'package:alkion/catalog/catalog.dart';

/// What in [next] breaks the rule that lets saved sets continue across a
/// bundle change: an exercise that keeps its variant revision keeps its
/// execution, family and whole measurement definition. A selection records
/// the execution digest and the profile but not the definition (load policy,
/// conventions), so only this check, run before a bundle is imported, sees a
/// definition changed under an unchanged revision. Empty when [next] may
/// follow [earlier].
List<String> catalogBundleChangeProblems(
  CatalogBundle earlier,
  CatalogBundle next,
) {
  final problems = <String>[];
  for (final old in earlier.variants.values) {
    final now = next.variants[old.id];
    if (now == null || now.revision != old.revision) continue;
    final a = earlier.muscleProfileFor(old.id);
    final b = next.muscleProfileFor(old.id);
    void same(String what, Object? x, Object? y) {
      if (x != y) problems.add('${old.key}: $what changed, revision did not');
    }

    String? definition(CatalogMuscleProfile? profile) =>
        profile?.measurementDefinition == null
        ? null
        : catalogCanonicalJson(profile!.measurementDefinition);
    same('family', old.familyId, now.familyId);
    same('execution', a?.executionSha256, b?.executionSha256);
    same('measurement definition', definition(a), definition(b));
  }
  return problems;
}
