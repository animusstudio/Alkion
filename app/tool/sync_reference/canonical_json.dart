import 'dart:convert';

/// The canonical bytes of a JSON value as the sync protocol (section 8.2)
/// describes them: members sorted by name, no whitespace, UTF-8, strings
/// escaped only where JSON requires it. Bodies hold no floating-point numbers,
/// so the RFC 8785 number rules never apply.
String canonicalJson(Object? value) {
  final out = StringBuffer();
  _write(out, value);
  return out.toString();
}

void _write(StringBuffer out, Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    out.write('{');
    for (var i = 0; i < keys.length; i++) {
      if (i > 0) out.write(',');
      out.write(jsonEncode(keys[i]));
      out.write(':');
      _write(out, value[keys[i]]);
    }
    out.write('}');
  } else if (value is List) {
    out.write('[');
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.write(',');
      _write(out, value[i]);
    }
    out.write(']');
  } else {
    // Strings, numbers, booleans and null. Dart does not escape non-ASCII.
    out.write(jsonEncode(value));
  }
}
