import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/session_repository.dart';

void main() {
  test('deleteSessionOp targets the id', () {
    final op = deleteSessionOp('sess-3');
    expect(op.sql, 'DELETE FROM sessions WHERE id = ?');
    expect(op.args, ['sess-3']);
  });
}
