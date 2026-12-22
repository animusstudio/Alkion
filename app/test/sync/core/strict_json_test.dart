import 'package:alkion/sync/core/strict_json.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads objects, arrays and scalars', () {
    expect(decodeStrictAnimusJson('{"a":[1,2.5,"x",true,null],"b":{}}'), {
      'a': [1, 2.5, 'x', true, null],
      'b': <String, Object?>{},
    });
  });

  test('rejects a duplicate name, also when one is escaped', () {
    expect(
      () => decodeStrictAnimusJson('{"a":1,"a":2}'),
      throwsFormatException,
    );
    expect(
      () => decodeStrictAnimusJson(r'{"a":1,"\u0061":2}'),
      throwsFormatException,
    );
    expect(
      () => decodeStrictAnimusJson('{"o":{"k":1,"k":2}}'),
      throwsFormatException,
    );
  });

  test('rejects nesting deeper than the bound and trailing text', () {
    final deep = '${'[' * 40}${']' * 40}';
    expect(() => decodeStrictAnimusJson(deep), throwsFormatException);
    expect(decodeStrictAnimusJson(deep, maxDepth: 64), isA<List<Object?>>());
    expect(() => decodeStrictAnimusJson('{} x'), throwsFormatException);
    expect(() => decodeStrictAnimusJson('1e999'), throwsFormatException);
  });
}
