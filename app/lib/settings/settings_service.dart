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

  /// The stored bytes at [revision], as this instance last read or wrote
  /// them; null for no row.
  Uint8List? _stored;

  /// Told the stored value after a save was rebased onto a row another
  /// writer (a sync cycle) changed meanwhile, so the owner shows it.
  void Function(Map<String, dynamic> value)? onRebased;

  Future<Map<String, dynamic>> load() => database.readTransaction((tx) async {
    final row = await tx.localState(LocalStateKind.semanticSetting, key);
    revision = row?['revision'] as int? ?? 0;
    _stored = row == null
        ? null
        : Uint8List.fromList((row['payload_bytes'] as List).cast<int>());
    return _decode(_stored);
  });

  static Map<String, dynamic> _decode(List<int>? bytes) => bytes == null
      ? <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);

  static bool _sameValue(Object? a, Object? b) =>
      listEquals<int>(localBytes({'v': a}), localBytes({'v': b}));

  /// Whether the row moved from [parent] to [stored] only by values a sync
  /// cycle applied: every key that changed is a synced key of this row
  /// whose latest history entry is that value, recorded from the server.
  /// Any other writer's change stays a conflict (`stale_local_state`).
  Future<bool> _onlyServerChanges(
    LocalTransaction tx,
    List<int>? parent,
    List<int> stored,
  ) async {
    final from = _decode(parent);
    final Map<String, dynamic> now;
    try {
      now = _decode(stored);
    } on Object {
      return false;
    }
    for (final name in {...from.keys, ...now.keys}) {
      if (from.containsKey(name) &&
          now.containsKey(name) &&
          _sameValue(from[name], now[name])) {
        continue;
      }
      if (syncedSettingKeys[name] != key || !now.containsKey(name)) {
        return false;
      }
      final latest = await tx.getOptional(
        'SELECT value_json,origin FROM sync_setting_revisions WHERE profile_id=? AND setting_key=? ORDER BY position DESC LIMIT 1',
        [tx.profileId, name],
      );
      if (latest == null ||
          latest['origin'] != SettingOrigin.server.name ||
          latest['value_json'] != jsonEncode(now[name])) {
        return false;
      }
    }
    return true;
  }

  /// [mine] rebuilt on [onto]: the keys [mine] changed against [parent]
  /// take its value (or go, when it removed them); every other key keeps
  /// the value [onto] holds.
  static Uint8List _rebase(List<int>? parent, List<int> mine, List<int>? onto) {
    final from = _decode(parent), want = _decode(mine);
    final result = _decode(onto);
    for (final key in {...from.keys, ...want.keys}) {
      if (!want.containsKey(key)) {
        result.remove(key);
      } else if (!from.containsKey(key) || !_sameValue(from[key], want[key])) {
        result[key] = want[key];
      }
    }
    return localBytes(result).asUnmodifiableView();
  }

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
        // What this change was made over: its predecessor, or the row.
        _owed.isEmpty ? _stored : _owed.last.bytes,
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
      var rebased = false;
      try {
        while (_owed.isNotEmpty) {
          final attempt = _owed.first;
          // A change made over a value that a rebase replaced is rebuilt on
          // what is stored now, so it does not bring the old values back.
          if (!attempt.uncertain &&
              attempt.base == null &&
              !_sameBytes(attempt.parent, _stored)) {
            attempt.bytes = _rebase(attempt.parent, attempt.bytes, _stored);
            attempt.parent = _stored;
          }
          // A newer snapshot acquires its base only after its predecessor is
          // acknowledged. Failed attempts retain this exact base on every retry.
          final base = attempt.base ??= revision;
          final int committed;
          try {
            committed = await database.writeTransaction((tx) async {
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
              var expected = base;
              // Another writer of this generation (a sync cycle applying a
              // server setting) moved the row since this change was made.
              // A change whose earlier COMMIT may have landed is never
              // rebased: its conflict stays visible (stale_local_state).
              final stored = row == null
                  ? null
                  : (row['payload_bytes'] as List).cast<int>();
              if (row != null &&
                  !attempt.uncertain &&
                  row['generation'] == attempt.token.generation &&
                  row['status'] == 'active' &&
                  (row['revision'] as int) > base &&
                  await _onlyServerChanges(tx, attempt.parent, stored!)) {
                attempt.bytes = _rebase(attempt.parent, attempt.bytes, stored);
                attempt.parent = Uint8List.fromList(stored);
                attempt.base = expected = row['revision'] as int;
                rebased = true;
              }
              final committed = await tx.putLocalState(
                LocalStateKind.semanticSetting,
                key,
                attempt.bytes,
                expectedRevision: expected,
              );
              // The synced keys' history (sync engine E2), in the same
              // transaction as the value; device-only keys record nothing.
              await recordSettingRevisions(tx, key, attempt.bytes);
              return committed;
            }, expected: attempt.token);
          } catch (error) {
            // Anything but a refusal before the write may have committed.
            if (!(error is StoreException &&
                error.category == 'stale_local_state')) {
              attempt.uncertain = true;
            }
            rethrow;
          }
          revision = committed;
          _stored = attempt.bytes;
          _owed.removeAt(0);
        }
        _error = null;
        if (rebased) onRebased?.call(_decode(_stored));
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

bool _sameBytes(List<int>? a, List<int>? b) =>
    a == null ? b == null : b != null && listEquals<int>(a, b);

class _PreferenceSnapshot {
  _PreferenceSnapshot(this.bytes, this.token, this.parent);
  Uint8List bytes;
  final StoreToken token;
  int? base;

  /// The stored value this change was made over.
  Uint8List? parent;

  /// An attempt failed in a way that may have committed it.
  bool uncertain = false;
}

enum RepEntry { fixed, range }

enum RirControls { off, show }

class SettingsService extends ChangeNotifier {
  SettingsService() : _preferences = null;
  SettingsService.local(LocalDatabase database)
    : _preferences = LocalPreferences(database, 'settings') {
    // A save rebased onto a row a sync cycle wrote shows the merged value.
    _preferences!.onRebased = (data) {
      if (!_disposed) _adopt(data);
    };
  }
  final LocalPreferences? _preferences;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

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
  bool _exactAlarmsOffered = false;

  /// Whether Android's switch for exact alarms was offered by this
  /// installation. Not synced; an absent key reads as not yet offered. A
  /// restore treats both answers as this installation's own
  /// (`installationSettingKeys`).
  bool get exactAlarmsOffered => _exactAlarmsOffered;
  bool _keepScreenOn = true;

  /// Whether the screen stays on while a workout is open. A value of this
  /// phone, not synced; an absent key reads as on.
  bool get keepScreenOn => _keepScreenOn;
  Map<String, dynamic> _loaded = {};
  RepEntry get repEntry => _repEntry;
  RirControls get rirControls => _rirControls;

  /// Which body the figures show. No screen sets it while there is only one
  /// body; a stored or synced value is kept.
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
    _exactAlarmsOffered = data['exact_alarms_offered'] == true;
    _keepScreenOn = data['keep_screen_on'] != false;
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
    if (_exactAlarmsOffered) 'exact_alarms_offered': true,
    // Written once it was turned off or already stored.
    if (!_keepScreenOn || _loaded.containsKey('keep_screen_on'))
      'keep_screen_on': _keepScreenOn,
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

  /// Puts the user's own value of the synced setting [name] back after a
  /// server value replaced it (sync's Use mine): shown at once
  /// and saved as a local change, like any setter, so what is shown, the
  /// next save's base and the stored row agree.
  Future<void> restoreSynced(String name, Object? value) {
    _adopt({..._snapshot(), name: value});
    return _save();
  }

  Future<void> setMuscleTargetsEnabled(bool value) {
    _muscleTargetsEnabled = value;
    return _save();
  }

  Future<void> setKeepScreenOn(bool value) {
    _keepScreenOn = value;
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

  /// Remembers that the switch for exact alarms was offered (never unset).
  Future<void> setExactAlarmsOffered() {
    _exactAlarmsOffered = true;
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
