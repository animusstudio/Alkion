// Flutter-free: dart: libraries only (sync engine plan E1).

import 'dart:convert';
import 'dart:typed_data';

/// The canonical form of a JSON value as the sync protocol (section 8.2)
/// defines it for a change: members sorted by name, no whitespace, UTF-8,
/// strings escaped only where JSON requires it. That is RFC 8785 for values
/// without floating-point numbers.
///
/// With [strict], the value must be interoperable JSON as a change has to be
/// (RFC 7493): text member names, no floating-point number, no integer a
/// double cannot hold exactly and no unpaired surrogate; anything else is a
/// [FormatException]. Without it, a number is written as Dart writes it:
/// enough to keep a received document, never to send one.
String canonicalJson(Object? value, {bool strict = true}) {
  final out = StringBuffer();
  _write(out, value, strict);
  return out.toString();
}

Uint8List canonicalJsonBytes(Object? value, {bool strict = true}) =>
    Uint8List.fromList(utf8.encode(canonicalJson(value, strict: strict)));

/// The largest whole number a double holds exactly (2^53 - 1).
const _maxSafeInteger = 9007199254740991;

void _write(StringBuffer out, Object? value, bool strict) {
  if (value is Map) {
    final keys = <String>[];
    for (final key in value.keys) {
      if (key is! String) {
        throw const FormatException('A member name is not text');
      }
      keys.add(key);
    }
    keys.sort();
    out.write('{');
    for (var i = 0; i < keys.length; i++) {
      if (i > 0) out.write(',');
      _writeString(out, keys[i], strict);
      out.write(':');
      _write(out, value[keys[i]], strict);
    }
    out.write('}');
  } else if (value is List) {
    out.write('[');
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.write(',');
      _write(out, value[i], strict);
    }
    out.write(']');
  } else if (value is String) {
    _writeString(out, value, strict);
  } else if (value is int) {
    if (strict && (value > _maxSafeInteger || value < -_maxSafeInteger)) {
      throw const FormatException('A whole number a double cannot hold');
    }
    out.write(value);
  } else if (value is double) {
    if (strict || !value.isFinite) {
      throw const FormatException('A floating-point number');
    }
    out.write(jsonEncode(value));
  } else if (value == null || value is bool) {
    out.write(value);
  } else {
    throw const FormatException('Not a JSON value');
  }
}

void _writeString(StringBuffer out, String value, bool strict) {
  if (strict) {
    for (var i = 0; i < value.length; i++) {
      final unit = value.codeUnitAt(i);
      if (unit < 0xD800 || unit > 0xDFFF) continue;
      final paired =
          unit < 0xDC00 &&
          i + 1 < value.length &&
          value.codeUnitAt(i + 1) >= 0xDC00 &&
          value.codeUnitAt(i + 1) <= 0xDFFF;
      if (!paired) throw const FormatException('An unpaired surrogate');
      i++;
    }
  }
  // Dart escapes only what JSON requires and leaves other characters as
  // they are, with the short forms and lowercase hex RFC 8785 names.
  out.write(jsonEncode(value));
}
