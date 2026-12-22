// Flutter-free: dart: libraries only.

import 'dart:convert';

import '../../animus/strict_json.dart';

/// Strict UTF-8 and duplicate-free JSON; any fault is a [FormatException].
/// Members the protocol does not name are ignored (sync protocol section 1).
Map<String, Object?> decodeSyncObject(List<int> bytes) =>
    jsonObject(decodeStrictAnimusJson(utf8.decode(bytes)));

Map<String, Object?> jsonObject(Object? value) {
  if (value is Map<String, Object?>) return value;
  throw const FormatException('Expected a JSON object');
}

String jsonString(
  Map<String, Object?> object,
  String name, {
  int minLength = 1,
  required int maxLength,
}) {
  final value = object[name];
  if (value is String &&
      value.length >= minLength &&
      value.length <= maxLength) {
    return value;
  }
  throw FormatException('Invalid member $name');
}

int jsonInt(Map<String, Object?> object, String name, {required int min}) {
  final value = object[name];
  if (value is int && value >= min) return value;
  throw FormatException('Invalid member $name');
}

bool jsonBool(Map<String, Object?> object, String name) {
  final value = object[name];
  if (value is bool) return value;
  throw FormatException('Invalid member $name');
}

List<Object?> jsonList(
  Map<String, Object?> object,
  String name, {
  int minLength = 0,
}) {
  final value = object[name];
  if (value is List<Object?> && value.length >= minLength) return value;
  throw FormatException('Invalid member $name');
}
