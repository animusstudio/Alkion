import 'package:flutter/foundation.dart' show listEquals;
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../domain/evidence.dart';
import '../store/local_store.dart';
import '../store/sync_tables.dart';
import '../theme/tokens.dart';
import '../identity/alkion_identity.dart';
import 'bodyweight_goal.dart';

String initialsOf(String name) {
  final letters = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .take(2)
      .map((w) => w[0])
      .join();
  return letters.isEmpty ? 'A' : letters.toUpperCase();
}

/// One revisioned profile-scoped preference snapshot. No platform preference backend.
class LocalPreferences {
  LocalPreferences(this.database, this.key);
  final LocalDatabase database;
  final String key;
  int revision = 0;
  Future<Map<String, dynamic>> load() => database.readTransaction((tx) async {
    final row = await tx.localState(LocalStateKind.semanticSetting, key);
    revision = row?['revision'] as int? ?? 0;
    return row == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(
            jsonDecode(utf8.decode((row['payload_bytes'] as List).cast<int>()))
                as Map,
          );
  });
  final _owed = <_PreferenceSnapshot>[];
  Future<void> _tail = Future.value();

  /// Whether a save waits to be written. Sync keeps a server copy of this
  /// row aside meanwhile (sync engine plan E8).
  bool get owed => _owed.isNotEmpty;

  /// Reads the row again after a sync cycle wrote it, in turn with the
  /// saves, so [revision] is not stale. Null while a save is owed: the
  /// row is then this app's to write.
  Future<Map<String, dynamic>?> reload() {
    final result = _tail.then<Map<String, dynamic>?>(
      (_) => _owed.isEmpty ? load() : null,
    );
    _tail = result.then<void>((_) {}, onError: (Object error) {});
    return result;
  }

  (Object, StackTrace)? _error;

  Future<void> save(Map<String, Object?> value) {
    // Freeze bytes and ownership at the setter, even while an older attempt waits.
    _owed.add(
      _PreferenceSnapshot(
        localBytes(value).asUnmodifiableView(),
        database.token,
      ),
    );
    // Every new change also retries what an earlier failure left owed, in
    // order: each snapshot keeps its own base, and the identical-bytes check
    // below reconciles one whose COMMIT landed without an acknowledgement.
    return _persist(retry: true);
  }

  Future<void> flushPersistence() async {
    await _persist(retry: true);
    // Include saves queued while the barrier was awaiting an earlier attempt.
    while (true) {
      final pending = _tail;
      await pending;
      if (identical(pending, _tail)) break;
    }
    final error = _error;
    if (error != null) Error.throwWithStackTrace(error.$1, error.$2);
  }

  Future<void> _persist({required bool retry}) {
    final result = _tail.then((_) async {
      final error = _error;
      if (!retry && error != null) {
        Error.throwWithStackTrace(error.$1, error.$2);
      }
      try {
        while (_owed.isNotEmpty) {
          final attempt = _owed.first;
          // A newer snapshot acquires its base only after its predecessor is
          // acknowledged. Failed attempts retain this exact base on every retry.
          final base = attempt.base ??= revision;
          final committed = await database.writeTransaction((tx) async {
            final row = await tx.localState(
              LocalStateKind.semanticSetting,
              key,
            );
            if (row != null &&
                row['generation'] == attempt.token.generation &&
                row['status'] == 'active' &&
                row['revision'] == base + 1 &&
                listEquals<int>(
                  (row['payload_bytes'] as List).cast<int>(),
                  attempt.bytes,
                )) {
              return base + 1;
            }
            final committed = await tx.putLocalState(
              LocalStateKind.semanticSetting,
              key,
              attempt.bytes,
              expectedRevision: base,
            );
            // The synced keys' history (sync engine E2), in the same
            // transaction as the value; device-only keys record nothing.
            await recordSettingRevisions(tx, key, attempt.bytes);
            return committed;
          }, expected: attempt.token);
          revision = committed;
          _owed.removeAt(0);
        }
        _error = null;
      } catch (error, stack) {
        _error = (error, stack);
        rethrow;
      }
    });
    // Keep the serialization tail usable without acknowledging failed input.
    _tail = result.then<void>((_) {}, onError: (Object error) {});
    return result;
  }
}

class _PreferenceSnapshot {
  _PreferenceSnapshot(this.bytes, this.token);
  final Uint8List bytes;
  final StoreToken token;
  int? base;
}

enum RepEntry { fixed, range }

enum RirControls { off, show }

class SettingsService extends ChangeNotifier {
  SettingsService() : _preferences = null;
  SettingsService.local(LocalDatabase database)
    : _preferences = LocalPreferences(database, 'settings');
  final LocalPreferences? _preferences;
  String _mode = 'dark', _profileName = 'Athlete';
  Color _accent = accents[0];
  int _restCompoundSeconds = 180, _restIsolationSeconds = 90;
  String? _localeOverride;
  String _bodyStyle = 'male';
  RepEntry _repEntry = RepEntry.fixed;
  RirControls _rirControls = RirControls.off;
  bool _muscleTargetsEnabled = false;
  bool get muscleTargetsEnabled => _muscleTargetsEnabled;
  bool _notificationsExplained = false;

  /// Whether the first-start notification explainer was shown. An absent key
  /// reads as not yet explained.
  bool get notificationsExplained => _notificationsExplained;
  Map<String, dynamic> _loaded = {};
  RepEntry get repEntry => _repEntry;
  RirControls get rirControls => _rirControls;
  String get bodyStyle => _bodyStyle;
  BodyweightGoal _bodyweightGoal = BodyweightGoal.maintain;
  String get mode => _mode;
  Color get accent => _accent;
  Color get accentColor => _accent;
  String get profileName => _profileName;
  String get profileInitials => initialsOf(_profileName);
  String get serverUrl => '';
  bool get syncEnabled => false;
  bool get autoCheckUpdates => false;
  int get lastUpdateCheckMs => 0;
  int get restCompoundSeconds => _restCompoundSeconds;
  int get restIsolationSeconds => _restIsolationSeconds;
  String? get localeOverride => _localeOverride;
  Locale? get locale =>
      _localeOverride == null ? null : Locale(_localeOverride!);
  Brightness get brightness =>
      _mode == 'light' ? Brightness.light : Brightness.dark;
  BodyweightGoal get bodyweightGoal => _bodyweightGoal;
  Future<void> load() async {
    final p = _preferences;
    if (p == null) return;
    _adopt(await p.load());
  }

  /// Whether a change waits to be written (sync engine plan C3).
  bool get saveOwed => _preferences?.owed ?? false;

  /// Takes in what a sync cycle wrote; nothing while a save is owed.
  Future<void> reload() async {
    final data = await _preferences?.reload();
    if (data != null) _adopt(data);
  }

  void _adopt(Map<String, dynamic> data) {
    _loaded = Map.of(data);
    _repEntry = data['training_rep_entry'] == 'range'
        ? RepEntry.range
        : RepEntry.fixed;
    _rirControls = data['training_rir_controls'] == 'show'
        ? RirControls.show
        : RirControls.off;
    _muscleTargetsEnabled = data['training_muscle_targets'] == true;
    _notificationsExplained = data['notifications_explained'] == true;
    _bodyStyle = data['body_style'] == 'female' ? 'female' : 'male';
    _mode = data['mode'] as String? ?? 'dark';
    _profileName = data['profile_name'] as String? ?? 'Athlete';
    final color = data['accent'] as int?;
    _accent = accents.firstWhere(
      (c) => c.toARGB32() == color,
      orElse: () => accents[0],
    );
    _restCompoundSeconds = data['rest_compound_seconds'] as int? ?? 180;
    _restIsolationSeconds = data['rest_isolation_seconds'] as int? ?? 90;
    _localeOverride = data['locale'] as String?;
    _bodyweightGoal = BodyweightGoal.values.firstWhere(
      (g) => g.name == data['bodyweight_goal'],
      orElse: () => BodyweightGoal.maintain,
    );
    notifyListeners();
  }

  Map<String, Object?> _snapshot() => {
    ..._loaded,
    'training_muscle_targets': _muscleTargetsEnabled,
    'training_rep_entry': _repEntry.name,
    'training_rir_controls': _rirControls.name,
    'mode': _mode,
    'body_style': _bodyStyle,
    'profile_name': _profileName,
    'accent': _accent.toARGB32(),
    'rest_compound_seconds': _restCompoundSeconds,
    'rest_isolation_seconds': _restIsolationSeconds,
    'locale': _localeOverride,
    'bodyweight_goal': _bodyweightGoal.name,
    if (_notificationsExplained) 'notifications_explained': true,
  };
  bool _unboundOwed = false;
  Future<void> _save() {
    final p = _preferences;
    final Future<void> future;
    if (p == null) {
      _unboundOwed = true;
      future = Future<void>.error(const StoreException('unbound_preferences'));
      future.ignore();
    } else {
      future = p.save(_snapshot());
    }
    notifyListeners();
    return future;
  }

  Future<void> flushPersistence() async {
    if (_unboundOwed) throw const StoreException('unbound_preferences');
    await _preferences?.flushPersistence();
  }

  Future<void> setMuscleTargetsEnabled(bool value) {
    _muscleTargetsEnabled = value;
    return _save();
  }

  Future<void> setRepEntry(RepEntry value) {
    _repEntry = value;
    return _save();
  }

  Future<void> setRirControls(RirControls value) {
    _rirControls = value;
    return _save();
  }

  Future<void> setBodyStyle(String value) {
    if (value != 'male' && value != 'female') {
      throw const StoreException('malformed_value');
    }
    _bodyStyle = value;
    return _save();
  }

  Future<void> setMode(String v) {
    _mode = v;
    return _save();
  }

  Future<void> setAccent(Color v) {
    _accent = v;
    return _save();
  }

  Future<void> setProfileName(String v) {
    _profileName = v;
    return _save();
  }

  Future<void> setRestCompoundSeconds(int v) {
    if (v < 0) throw const StoreException('malformed_value');
    _restCompoundSeconds = v;
    return _save();
  }

  Future<void> setRestIsolationSeconds(int v) {
    if (v < 0) throw const StoreException('malformed_value');
    _restIsolationSeconds = v;
    return _save();
  }

  Future<void> setLocaleOverride(String? v) {
    _localeOverride = v;
    return _save();
  }

  /// Remembers that the notification explainer was shown (never unset).
  Future<void> setNotificationsExplained() {
    _notificationsExplained = true;
    return _save();
  }

  Future<void> setBodyweightGoal(BodyweightGoal v) {
    _bodyweightGoal = v;
    return _save();
  }

  Future<void> setServerUrl(String v) async =>
      AlkionIdentity.unavailable('account connection');
  Future<void> setSyncEnabled(bool v, {Object? parent}) async =>
      AlkionIdentity.unavailable('synchronization');
  Future<void> setAutoCheckUpdates(bool v) async {
    if (v) AlkionIdentity.unavailable('release updates');
  }

  Future<void> markUpdateChecked(int v) async =>
      AlkionIdentity.unavailable('release updates');
}
