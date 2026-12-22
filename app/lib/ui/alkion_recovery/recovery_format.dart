import 'package:flutter/material.dart' show DateUtils;
import 'package:intl/intl.dart';

/// A backup or restore instant in the user's local time with its year, for
/// example "9 Nov 2026, 14:03" in en. An unparseable stamp is shown as stored:
/// it is a manifest value, never exception text.
String fmtRecoveryInstant(String iso, String localeName) {
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  return fmtRecoveryDateTime(parsed, localeName);
}

/// [fmtRecoveryInstant] for an already parsed instant.
String fmtRecoveryDateTime(DateTime instant, String localeName) =>
    DateFormat.yMMMd(localeName).add_Hm().format(instant.toLocal());

/// Whether [instant] falls on the user's current calendar day.
bool _isToday(DateTime instant, DateTime? now) =>
    DateUtils.isSameDay(instant.toLocal(), (now ?? DateTime.now()).toLocal());

/// [instant] in as few characters as say when it was: the local clock time
/// today ("14:05"), else the date ("Dec 21"), with its year when that is not
/// this one. It never breaks across lines.
String fmtShortInstant(DateTime instant, String localeName, {DateTime? now}) {
  final at = instant.toLocal();
  final format = _isToday(instant, now)
      ? DateFormat.Hm(localeName)
      : at.year == (now ?? DateTime.now()).toLocal().year
      ? DateFormat.MMMd(localeName)
      : DateFormat.yMMMd(localeName);
  return format.format(at).replaceAll(' ', '\u00a0');
}

/// When something happens next: the local clock time today, else the date
/// and the time.
String fmtNextInstant(DateTime instant, String localeName, {DateTime? now}) =>
    _isToday(instant, now)
    ? DateFormat.Hm(localeName).format(instant.toLocal())
    : fmtRecoveryDateTime(instant, localeName);

/// A file size in decimal units, as Android's storage settings show them:
/// "0 B", "980 B", "12.3 kB", "1.2 MB", with the locale's decimal mark.
String fmtFileSize(int bytes, String localeName) {
  const units = ['kB', 'MB', 'GB', 'TB'];
  if (bytes < 1000) return '$bytes B';
  var value = bytes / 1000;
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${NumberFormat('0.0', localeName).format(value)} ${units[unit]}';
}
