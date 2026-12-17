import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/day_template_repository.dart';
import 'package:alkion/data/exercise_repository.dart';

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  // ── dayTemplateUpsertOp ───────────────────────────────────────────────────

  group('dayTemplateUpsertOp', () {
    const existingId = 'day-existing-uuid';
    const newId = 'day-new-uuid';

    test(
      'INSERT (existingId==null): uses newId, includes name/focus/weekday/position',
      () {
        final op = dayTemplateUpsertOp(null, newId, 'Push Day', 'Chest', 0, 3);

        expect(op.sql, contains('INSERT INTO day_templates'));
        expect(op.args, contains(newId));
        expect(op.args, contains('Push Day'));
        expect(op.args, contains('Chest'));
        expect(op.args, contains(0)); // weekday
        expect(op.args, contains(3)); // position
        expect(
          op.sql,
          contains('is_template'),
        ); // is_template = 0 written locally
        expect(op.sql, isNot(contains('created_by')));
        expect(op.sql, isNot(contains('user_id')));
        expect(op.sql, isNot(contains('created_at')));
      },
    );

    test(
      'UPDATE (existingId!=null): targets existingId, updates name/focus/weekday only',
      () {
        final op = dayTemplateUpsertOp(
          existingId,
          newId,
          'Pull Day',
          'Back',
          1,
          0,
        );

        expect(op.sql, contains('UPDATE day_templates'));
        expect(op.sql, contains('WHERE id = ?'));
        expect(op.args, contains(existingId));
        expect(op.args, isNot(contains(newId)));
        expect(op.args, contains('Pull Day'));
        expect(op.args, contains('Back'));
        expect(op.args, contains(1)); // weekday
        expect(op.sql, isNot(contains('is_template')));
        expect(op.sql, isNot(contains('created_by')));
        expect(op.sql, isNot(contains('created_at')));
      },
    );
  });

  // ── uniqueSlug ────────────────────────────────────────────────────────────

  group('uniqueSlug', () {
    test('slug lowercases and replaces non-alphanum with hyphens', () {
      final slug = uniqueSlug('Bench Press', 'abcdef1234567890');
      expect(slug, startsWith('bench-press-'));
    });

    test('slug ends with first 8 chars of the id', () {
      const id = 'abcdef1234567890';
      final slug = uniqueSlug('Squat', id);
      expect(slug, endsWith('-${id.substring(0, 8)}'));
    });

    test('slug with special chars is cleaned', () {
      final slug = uniqueSlug('Cable Fly (Low)', 'aaaabbbb12345678');
      expect(slug, matches(RegExp(r'^[a-z0-9-]+-aaaabbbb$')));
    });

    test('empty name falls back to "exercise"', () {
      final slug = uniqueSlug('', '12345678abcdefgh');
      expect(slug, startsWith('exercise-'));
      expect(slug, endsWith('-12345678'));
    });

    test('slug contains no uppercase letters', () {
      final slug = uniqueSlug('Romanian Deadlift', '1111111122222222');
      expect(slug, equals(slug.toLowerCase()));
    });
  });
}
