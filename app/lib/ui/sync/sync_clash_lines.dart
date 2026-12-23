import 'package:intl/intl.dart';

import '../../catalog_ui/catalog_set_format.dart';
import '../../data/models.dart';
import '../../domain/catalog_execution.dart';
import '../../domain/evidence.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/app_languages.dart';
import '../../sync/engine/clashes.dart';
import '../../sync/engine/sync_storage.dart';
import '../../theme/tokens.dart';
import '../../units/unit_service.dart';
import '../../util/dates.dart';
import '../../util/prescription_format.dart';
import '../alkion_recovery/recovery_format.dart';

/// One clash as the sheet shows it: what it is, what the phone shows now and
/// what the user had ([now] and [yours] are null together, when the title
/// says all there is to say).
final class SyncClashLine {
  const SyncClashLine(
    this.title, {
    this.now,
    this.yours,
    this.other = false,
    this.measured = true,
    this.words = const {},
  });
  final String title;
  final String? now;
  final String? yours;

  /// More differs than [now] and [yours] say: "Other details" stands below.
  final bool other;

  /// The values are measurements, not names or notes.
  final bool measured;

  /// What a screen reader says for a piece of [now] or [yours] whose signs
  /// it cannot read: a drop.
  final Map<String, String> words;

  String spoken(String value) {
    if (words.isEmpty) return value;
    // The longest first: one piece may begin another.
    final pieces = words.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    return value.replaceAllMapped(
      RegExp(pieces.map(RegExp.escape).join('|')),
      (piece) => ', ${words[piece[0]]}',
    );
  }

  @override
  String toString() =>
      [title, if (now != null) '$now | $yours', if (other) '+'].join(': ');
}

/// A record's clashes in words (use my values plan, Behavior and D6): only
/// what differs, as the screens show it (a set in the unit it is stored in,
/// a weigh-in and an item's load in the user's), and nothing Use mine would
/// change left out. What has no words of its own is "Other details"; changed places in a
/// list are one "Order" for the record, and changed supersets one line with
/// the exercises of each. A value that cannot be read is said to be
/// unavailable, never shown as zero.
List<SyncClashLine> syncClashLines(
  SyncRecordClashes clashes, {
  required AppLocalizations l,
  required UnitService units,
  required String Function(String key) muscle,
}) {
  final supersets = clashes.supersets;
  final rows = _Rows(l, units, muscle, supersets: supersets != null);
  for (final clash in _inOrder(clashes.rows)) {
    rows.add(clash);
  }
  return [
    ...rows.lines,
    if (supersets != null) _supersetLine(supersets, l),
    if (rows.order) SyncClashLine(l.syncClashOrder),
    if (rows.other) SyncClashLine(l.syncClashOther),
  ];
}

/// Every superset on each side, `A, B` with ` · ` between two of them.
SyncClashLine _supersetLine(SyncSupersets supersets, AppLocalizations l) {
  String side(List<List<String?>> supersets) => supersets.isEmpty
      ? l.supersetNone
      : [
          for (final names in supersets)
            [
              for (final name in names) name ?? l.dayViewExerciseUnavailable,
            ].join(', '),
        ].join(' · ');
  final now = side(supersets.now), yours = side(supersets.yours);
  // Two sections of one exercise have one name.
  if (now == yours) return SyncClashLine(l.superset, other: true);
  return SyncClashLine(l.superset, now: now, yours: yours, measured: false);
}

/// The record's own row first, then its items as the user sees them.
List<SyncClash> _inOrder(List<SyncClash> rows) {
  int rank(SyncClash row) => switch (row.row.kind) {
    'workoutSet' || 'trainingSlot' => 1,
    'trackingContext' || 'catalogBinding' => 2,
    _ => 0,
  };
  int at(SyncClash row) {
    final live = row.now.deleted ? row.yours : row.now;
    return _int(live, 'set_number') ?? _int(live, 'position') ?? 0;
  }

  final indexed = [...rows.indexed];
  indexed.sort((a, b) {
    final byRank = rank(a.$2).compareTo(rank(b.$2));
    if (byRank != 0) return byRank;
    final byPlace = at(a.$2).compareTo(at(b.$2));
    return byPlace != 0 ? byPlace : a.$1.compareTo(b.$1);
  });
  return [for (final (_, row) in indexed) row];
}

int? _int(SyncRowContent side, String key) =>
    side.fields[key] is int ? side.fields[key]! as int : null;

String? _text(SyncRowContent side, String key) {
  final value = side.fields[key];
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

/// One piece of a row's value on both sides: shown when it differs, or
/// always when it is what the row is known by ([anchor]).
/// A side without a value of it says so by [label], if it has one.
typedef _Part = ({
  String? now,
  String? yours,
  bool changed,
  bool anchor,
  String? label,
});

final class _Rows {
  _Rows(this.l, this.units, this.muscle, {required this.supersets});
  final AppLocalizations l;
  final UnitService units;
  final String Function(String key) muscle;

  /// The record has a line for its supersets, which speaks for every row.
  final bool supersets;

  final lines = <SyncClashLine>[];
  bool order = false, other = false;

  /// The exercise's own name is listed, which its setups repeat.
  bool _named = false;

  void add(SyncClash clash) => switch (clash.row.kind) {
    'workoutSet' => _set(clash),
    'trainingSlot' => _slot(clash),
    'workout' => _workout(clash),
    'trainingDay' => _day(clash),
    'exercise' => _exercise(clash),
    'trackingContext' => _setup(clash),
    'bodyweight' => _weighIn(clash),
    'muscleTarget' => _goal(clash),
    'setting' => _setting(clash),
    _ => other = true,
  };

  // ── Rows of several fields: one line per field ────────────────────────────

  /// Lists [fields] as one line when any of them changed, and returns them.
  Set<String> _field(
    SyncClash clash,
    String title,
    Set<String> fields,
    String? Function(SyncRowContent side) text, {
    bool measured = true,
  }) {
    if (!clash.changed.any(fields.contains)) return fields;
    String? value(SyncRowContent side) =>
        text(side) ?? _unreadable(fields.map((key) => side.fields[key]));
    final now = value(clash.now), yours = value(clash.yours);
    if (now == yours) {
      other = true;
    } else {
      lines.add(
        SyncClashLine(
          title,
          now: now ?? l.syncClashNotSet,
          yours: yours ?? l.syncClashNotSet,
          measured: measured,
        ),
      );
    }
    return fields;
  }

  /// Values that are there but say nothing this app knows; null for none.
  String? _unreadable(Iterable<Object?> values) =>
      values.any((v) => v != null && !(v is String && v.trim().isEmpty))
      ? l.alkionValuesUnavailable
      : null;

  /// A record one side removed: its name against "Removed".
  bool _removed(SyncClash clash, String title, String nameKey) {
    if (!clash.now.deleted && !clash.yours.deleted) return false;
    String side(SyncRowContent side) => side.deleted
        ? l.syncClashRemoved
        : _text(side, nameKey) ?? l.alkionValuesUnavailable;
    lines.add(
      SyncClashLine(
        title,
        now: side(clash.now),
        yours: side(clash.yours),
        measured: false,
      ),
    );
    return true;
  }

  void _rest(SyncClash clash, Iterable<Set<String>> said) {
    final left = clash.changed.difference({for (final s in said) ...s});
    if (left.remove('position') | left.remove('set_number')) order = true;
    if (left.isNotEmpty) other = true;
  }

  void _workout(SyncClash clash) {
    if (_removed(clash, l.syncClashWorkoutName, 'split_label')) return;
    _rest(clash, [
      _field(
        clash,
        l.syncClashWorkoutName,
        {'split_label'},
        (side) => _text(side, 'split_label'),
        measured: false,
      ),
      _field(clash, l.syncClashDate, {'date'}, _date),
      _field(clash, l.syncClashFinished, {
        'finished_at',
      }, (side) => _instant(_text(side, 'finished_at'))),
      _field(
        clash,
        l.summaryDuration,
        {'duration_min'},
        (side) => switch (_int(side, 'duration_min')) {
          final minutes? => l.plainHistoryDurationMinutes(minutes),
          null => null,
        },
      ),
      _notes(clash),
    ]);
  }

  Set<String> _notes(SyncClash clash) => _field(
    clash,
    l.syncClashNotes,
    {'notes'},
    (side) => _text(side, 'notes'),
    measured: false,
  );

  void _day(SyncClash clash) {
    if (_removed(clash, l.syncClashDay, 'name')) return;
    _rest(clash, [
      _field(
        clash,
        l.dayEditorName,
        {'name'},
        (side) => _text(side, 'name'),
        measured: false,
      ),
      _field(
        clash,
        l.dayEditorFocus,
        {'focus'},
        (side) => _text(side, 'focus'),
        measured: false,
      ),
      _field(
        clash,
        l.syncClashWeekday,
        {'scheduled_weekday'},
        _weekday,
        measured: false,
      ),
      _field(
        clash,
        l.syncClashDay,
        {'is_active'},
        (side) => _onOff(side.fields['is_active']),
        measured: false,
      ),
      _notes(clash),
    ]);
  }

  void _exercise(SyncClash clash) {
    if (_removed(clash, l.exerciseEditorName, 'name')) return;
    _named = clash.changed.contains('name');
    String? pair(SyncRowContent side, String low, String high) {
      final a = side.fields[low], b = side.fields[high];
      if (a == null && b == null) return null;
      return a is int && b is int && a <= b
          ? rirToString(a, b)
          : l.alkionValuesUnavailable;
    }

    Object? definition(SyncRowContent side) =>
        side.fields['execution_definition_bytes'];
    String? groups(SyncRowContent side) => switch (definition(side)) {
      {'personalGroups': final List keys} =>
        keys.isEmpty ? null : keys.map((key) => muscle('$key')).join(', '),
      _ => null,
    };
    final muscles =
        clash.changed.contains('execution_definition_bytes') &&
        groups(clash.now) != groups(clash.yours);
    if (muscles) {
      lines.add(
        SyncClashLine(
          l.exerciseEditorMuscleGroup,
          now: groups(clash.now) ?? l.syncClashNotSet,
          yours: groups(clash.yours) ?? l.syncClashNotSet,
          measured: false,
        ),
      );
    }

    String? count(SyncRowContent side, String key) =>
        _int(side, key)?.toString();
    _rest(clash, [
      _field(
        clash,
        l.exerciseEditorName,
        {'name'},
        (side) => _text(side, 'name'),
        measured: false,
      ),
      _field(
        clash,
        l.exerciseEditorEquipment,
        {'equip'},
        (side) => _text(side, 'equip'),
        measured: false,
      ),
      _field(
        clash,
        l.exerciseEditorCompound,
        {'compound'},
        (side) => _onOff(side.fields['compound']),
        measured: false,
      ),
      _field(
        clash,
        l.trainingReps,
        {'default_rep_low', 'default_rep_high'},
        (side) => pair(side, 'default_rep_low', 'default_rep_high'),
      ),
      _field(clash, l.dayEditorWorkingSets, {
        'default_working_sets',
      }, (side) => count(side, 'default_working_sets')),
      _field(clash, l.dayEditorWarmups, {
        'default_warmup_sets',
      }, (side) => count(side, 'default_warmup_sets')),
      _field(
        clash,
        l.exerciseEditorRest,
        {'default_rest_seconds'},
        (side) => _seconds(side.fields['default_rest_seconds']),
      ),
      _field(
        clash,
        l.trainingRirTarget,
        {'default_rir_low', 'default_rir_high'},
        (side) => pair(side, 'default_rir_low', 'default_rir_high'),
      ),
      if (muscles || _named)
        if (!_differ(definition(clash.now), definition(clash.yours), {
          if (_named) 'displayLabel',
          if (muscles) 'personalGroups',
        }))
          {'execution_definition_bytes'},
    ]);
  }

  void _setup(SyncClash clash) {
    String? own(SyncRowContent side) => _text(side, 'label');
    if (clash.now.deleted || clash.yours.deleted) {
      String side(SyncRowContent side) => side.deleted
          ? l.syncClashRemoved
          : own(side) ??
                switch (side.fields['execution_bytes']) {
                  {'displayLabel': final String name} when name.isNotEmpty =>
                    name,
                  _ => l.syncClashNotSet,
                };
      lines.add(
        SyncClashLine(
          l.syncClashSetup,
          now: side(clash.now),
          yours: side(clash.yours),
          measured: false,
        ),
      );
      return;
    }
    _rest(clash, [
      _field(clash, l.syncClashSetup, {'label'}, own, measured: false),
      // The selection repeats the label and the exercise's name.
      if (!_differ(
        clash.now.fields['execution_bytes'],
        clash.yours.fields['execution_bytes'],
        {
          if (clash.changed.contains('label')) 'contextLabel',
          if (_named) 'displayLabel',
        },
      ))
        {'execution_bytes'},
    ]);
  }

  void _weighIn(SyncClash clash) {
    final live = clash.now.deleted ? clash.yours : clash.now;
    String? weight(SyncRowContent side) => switch (ExactDecimal.tryParse(
      '${side.fields['weight_kg']}',
    )?.displayDouble) {
      final kg? when kg.isFinite => '${units.fmtBw(kg)} ${units.uLabel}',
      _ => _unreadable([side.fields['weight_kg']]),
    };
    _one(
      clash,
      l.syncClashWeighIn(_date(live) ?? l.alkionValuesUnavailable),
      [
        (
          now: weight(clash.now),
          yours: weight(clash.yours),
          changed: clash.changed.contains('weight_kg'),
          anchor: true,
          label: null,
        ),
        if (clash.changed.contains('date'))
          (
            now: _date(clash.now),
            yours: _date(clash.yours),
            changed: true,
            anchor: false,
            label: null,
          ),
      ],
      {'weight_kg', 'date'},
    );
  }

  void _goal(SyncClash clash) {
    final live = clash.now.deleted ? clash.yours : clash.now;
    String? sets(SyncRowContent side) => switch (_int(side, 'target_sets')) {
      null => _unreadable([side.fields['target_sets']]),
      <= 0 => l.targetsNoGoal,
      final sets => '$sets\u00a0${l.targetsSetsPerWeek}',
    };
    _one(
      clash,
      switch (_text(live, 'muscle')) {
        final key? => muscle(key),
        null => l.profileGoal,
      },
      [
        (
          now: sets(clash.now),
          yours: sets(clash.yours),
          changed: clash.changed.contains('target_sets'),
          anchor: true,
          label: null,
        ),
      ],
      {'target_sets'},
    );
  }

  // ── Rows with one value: a set, an item of a day ──────────────────────────

  /// One line from [parts]. [said] are the fields they speak for; [differs]
  /// is a difference in one of those that no part shows.
  void _one(
    SyncClash clash,
    String title,
    List<_Part> parts,
    Set<String> said, {
    bool differs = false,
    Map<String, String> words = const {},
  }) {
    final gone = clash.now.deleted || clash.yours.deleted;
    var more = differs && !gone;
    for (final part in parts) {
      if (!gone && part.changed && part.now == part.yours) more = true;
    }
    final left = clash.changed.difference(said);
    if (left.remove('position') | left.remove('set_number')) order = true;
    if (supersets) left.remove('superset_id');
    if (left.isNotEmpty) more = true;

    String? side(SyncRowContent side, String? Function(_Part) text) {
      if (side.deleted) return l.syncClashRemoved;
      if (gone) {
        var known = parts.where((p) => p.anchor).map(text).nonNulls;
        if (known.isEmpty) known = parts.map(text).nonNulls;
        return known.isEmpty ? null : known.join(' · ');
      }
      final said = [
        for (final part in parts)
          if (part.anchor || part.now != part.yours)
            if (text(part) case final text?)
              text
            else if (part.now != part.yours && part.label != null)
              '${part.label}: ${l.syncClashNotSet}',
      ];
      // The only part there is needs no name.
      final only = parts.where((p) => p.now != null || p.yours != null);
      if (only.length == 1 && text(only.single) == null) return null;
      return said.isEmpty ? null : said.join(' · ');
    }

    final now = side(clash.now, (p) => p.now);
    final yours = side(clash.yours, (p) => p.yours);
    if (now == yours) {
      // Only a changed place, said once for the record, needs no line here.
      if (more) lines.add(SyncClashLine(title, other: true));
      return;
    }
    final unknown = gone ? l.alkionValuesUnavailable : l.syncClashNotSet;
    lines.add(
      SyncClashLine(
        title,
        now: now ?? unknown,
        yours: yours ?? unknown,
        other: more,
        words: words,
      ),
    );
  }

  /// The exercise a row is about; both names as a part when it changed.
  (String, List<_Part>) _exerciseOf(SyncClash clash, String evidence) {
    String? name(SyncRowContent side) =>
        clash.place.exercises[side.fields['exercise_id']] ??
        switch (side.fields[evidence]) {
          {'selection': {'displayLabel': final String name}} => name,
          {'displayLabel': final String name} => name,
          _ => null,
        };
    final live = clash.now.deleted ? clash.yours : clash.now;
    if (!clash.changed.contains('exercise_id')) {
      return (name(live) ?? l.progressSectionExercise, const []);
    }
    return (
      l.progressSectionExercise,
      [
        (
          now: name(clash.now) ?? l.dayViewExerciseUnavailable,
          yours: name(clash.yours) ?? l.dayViewExerciseUnavailable,
          changed: true,
          anchor: false,
          label: null,
        ),
      ],
    );
  }

  void _set(SyncClash clash) {
    const bytes = 'catalog_set_bytes';
    final (exercise, swapped) = _exerciseOf(clash, bytes);
    final now = _evidence(clash.now), yours = _evidence(clash.yours);
    final aDrops = _drops(now), bDrops = _drops(yours);
    // Drops both sides have alike are not what the line is about; a removed
    // set is shown whole.
    final dropped =
        clash.now.deleted ||
        clash.yours.deleted ||
        '${now?.toJson()['drops']}' != '${yours?.toJson()['drops']}';
    String? values(
      CatalogSetEvidence? evidence,
      List<({String text, String spoken})> drops,
    ) => switch (_values(evidence)) {
      final own when !dropped || drops.isEmpty => own,
      final own => [own ?? '—', for (final drop in drops) drop.text].join(' '),
    };
    final a = values(now, aDrops), b = values(yours, bDrops);
    bool warmup(SyncRowContent side) => side.fields['is_warmup'] == 1;
    String? rir(SyncRowContent side) => switch (side.fields['rir']) {
      final int rir => formatRirTarget(rir, rir),
      null => null,
      _ => l.trainingRirUnavailable,
    };
    final live = clash.now.deleted ? clash.yours : clash.now;
    final changed = clash.changed;
    final number = clash.place.number;
    final value = changed.contains(bytes);
    _one(
      clash,
      number == null
          ? exercise
          : warmup(live) && !changed.contains('is_warmup')
          ? l.syncClashWarmupSet(exercise, number)
          : l.syncClashSet(exercise, number),
      [
        ...swapped,
        (
          now: a ?? (value ? l.alkionValuesUnavailable : null),
          yours: b ?? (value ? l.alkionValuesUnavailable : null),
          changed: value,
          anchor: true,
          label: null,
        ),
        (
          now: rir(clash.now),
          yours: rir(clash.yours),
          changed: changed.contains('rir'),
          anchor: false,
          label: l.sessionColRir,
        ),
        (
          now: warmup(clash.now) ? l.plainWorkoutWarmupTag : null,
          yours: warmup(clash.yours) ? l.plainWorkoutWarmupTag : null,
          changed: changed.contains('is_warmup'),
          anchor: false,
          label: null,
        ),
      ],
      {
        bytes,
        'rir',
        'is_warmup',
        if (swapped.isNotEmpty) ...{'exercise_id', 'tracking_context_id'},
      },
      differs:
          value &&
          now != null &&
          yours != null &&
          (swapped.isEmpty &&
                  _differ(
                    now.selection.toJson(),
                    yours.selection.toJson(),
                    const {},
                  ) ||
              _metricsHide(now.metrics, yours.metrics) ||
              _dropsHide(now, yours, aDrops, bDrops)),
      words: {
        for (final drop in [...aDrops, ...bDrops]) ' ${drop.text}': drop.spoken,
      },
    );
  }

  CatalogSetEvidence? _evidence(SyncRowContent side) {
    final json = side.fields['catalog_set_bytes'];
    if (json is! Map) return null;
    try {
      // The engine hands it over with its selection inside.
      return CatalogSetResolver.preResolved().fromJson(
        catalogEvidenceObject(json),
      );
    } on Object {
      // Of a newer app, or its selection is not on this phone.
      return null;
    }
  }

  /// The set as History writes it: the stored numbers and units. Null when
  /// nothing of it can be shown.
  String? _values(CatalogSetEvidence? evidence) {
    if (evidence == null) return null;
    final text = catalogSetCompact(evidence, l);
    return text.isEmpty ? null : text;
  }

  /// Its drops as History writes them after the set.
  List<({String text, String spoken})> _drops(CatalogSetEvidence? evidence) =>
      evidence == null ? const [] : catalogDropTexts(evidence, l);

  void _slot(SyncClash clash) {
    final (title, swapped) = _exerciseOf(clash, 'catalog_selection_bytes');
    final changed = clash.changed;
    final now = _Item(this, clash.now), yours = _Item(this, clash.yours);
    _Part part(
      String label,
      String? Function(_Item) text,
      Set<String> fields, {
      bool anchor = false,
    }) => (
      now: text(now),
      yours: text(yours),
      changed: changed.any(fields.contains),
      anchor: anchor,
      label: label,
    );
    _one(
      clash,
      title,
      [
        ...swapped,
        part(l.dayEditorWorkingSets, (i) => i.setsReps, const {
          'target_working_sets',
          'target_rep_low',
          'target_rep_high',
        }, anchor: true),
        part(l.dayEditorWarmups, (i) => i.warmups, const {
          'target_warmup_sets',
        }),
        part(l.sessionColRir, (i) => i.rir, const {
          'target_rir_low',
          'target_rir_high',
          'rir_policy',
        }),
        for (final (metric, label) in [
          ('reported_load', l.catalogLoad),
          ('duration', l.catalogDuration),
          ('distance', l.catalogDistance),
        ])
          part(
            // Without the unit in brackets, which the value carries.
            label.split(' (').first,
            (i) => i.target(metric),
            const {},
          ),
        part(l.dayEditorDrops, (i) => i.drops, const {'target_drops'}),
      ],
      {
        'target_working_sets',
        'target_rep_low',
        'target_rep_high',
        'target_warmup_sets',
        'target_rir_low',
        'target_rir_high',
        'rir_policy',
        'target_drops',
        'catalog_targets_bytes',
        if (swapped.isNotEmpty) ...{
          'exercise_id',
          'tracking_context_id',
          'catalog_selection_bytes',
        },
      },
      differs:
          changed.contains('catalog_targets_bytes') &&
          (now.metrics == null ||
              yours.metrics == null ||
              _targetsHide(now, yours)),
    );
  }

  // ── Settings ──────────────────────────────────────────────────────────────

  void _setting(SyncClash clash) {
    final (String title, String? Function(Object? value) text, bool measured)?
    known = switch (clash.row.id) {
      'profile_name' => (
        l.profileNamePlaceholder,
        (v) => v is String && v.trim().isNotEmpty ? v.trim() : null,
        false,
      ),
      'unit' => (
        l.profileWeightUnit,
        (v) => v == 'kg' || v == 'lb' ? '$v' : null,
        true,
      ),
      'mode' => (
        l.profileTheme,
        (v) => switch (v) {
          'dark' => l.profileThemeDark,
          'light' => l.profileThemeLight,
          _ => null,
        },
        false,
      ),
      'accent' => (l.profileAccent, _accent, false),
      'locale' => (
        l.settingsLanguage,
        (v) => v == null
            ? l.languageSystem
            : appLanguages.where((lang) => lang.code == v).firstOrNull?.name,
        false,
      ),
      'body_style' => (
        l.bodyArtworkStyle,
        (v) => switch (v) {
          'female' => l.bodyFemaleArtwork,
          'male' => l.bodyMaleArtwork,
          _ => null,
        },
        false,
      ),
      'rest_compound_seconds' => (l.profileCompoundRest, _seconds, true),
      'rest_isolation_seconds' => (l.profileIsolationRest, _seconds, true),
      'training_rep_entry' => (
        l.trainingRepEntry,
        (v) => switch (v) {
          'fixed' => l.trainingFixedReps,
          'range' => l.trainingRepRange,
          _ => null,
        },
        false,
      ),
      'training_rir_controls' => (
        l.trainingRirControls,
        (v) => switch (v) {
          'off' => l.trainingRirOff,
          'show' => l.trainingShow,
          _ => null,
        },
        false,
      ),
      'training_muscle_targets' => (l.trainingMuscleTargets, _onOff, false),
      'bodyweight_goal' => (
        l.profileGoal,
        (v) => switch (v) {
          'cut' => l.goalCut,
          'bulk' => l.goalBulk,
          'maintain' => l.goalMaintain,
          _ => null,
        },
        false,
      ),
      _ => null,
    };
    if (known == null) {
      other = true;
      return;
    }
    final (title, text, measured) = known;
    String? shown(Object? value) => text(value) ?? _unreadable([value]);
    final now = shown(clash.now.fields['value']);
    final yours = shown(clash.yours.fields['value']);
    lines.add(
      now == yours
          ? SyncClashLine(title, other: true)
          : SyncClashLine(
              title,
              now: now ?? l.syncClashNotSet,
              yours: yours ?? l.syncClashNotSet,
              measured: measured,
            ),
    );
  }

  String? _accent(Object? value) {
    final at = accents.indexWhere((color) => color.toARGB32() == value);
    return at < 0 ? null : l.profileAccentOption(at + 1);
  }

  // ── Values ────────────────────────────────────────────────────────────────

  String? _onOff(Object? value) => switch (value) {
    true || 1 => l.plainWorkoutOn,
    false || 0 => l.plainWorkoutOff,
    _ => null,
  };

  String? _seconds(Object? value) =>
      value is int ? l.exerciseEditorRestSeconds(value) : null;

  String? _date(SyncRowContent side) => switch (_text(side, 'date')) {
    final iso? => fmtDateYear(iso, l.localeName),
    null => null,
  };

  String? _instant(String? iso) =>
      iso == null ? null : fmtRecoveryInstant(iso, l.localeName);

  String? _weekday(SyncRowContent side) =>
      switch (side.fields['scheduled_weekday']) {
        null => null,
        // 0 is Monday, and so was 1 January 2024.
        final int day when day >= 0 && day <= 6 => DateFormat.EEEE(
          l.localeName,
        ).format(DateTime(2024, 1, 1 + day)),
        _ => l.trainingWeekdayUnavailable,
      };
}

/// What an item of a day asks for, as far as the item itself says: what it
/// leaves to its exercise is not guessed here.
final class _Item {
  _Item(this.rows, this.side) {
    final json = side.fields['catalog_targets_bytes'];
    try {
      metrics = json == null
          ? const {}
          : {
              for (final MapEntry(:key, :value) in catalogEvidenceObject(
                catalogEvidenceObject(json)['metrics'],
              ).entries)
                key: CatalogMetricEvidence.fromJson(
                  catalogEvidenceObject(value),
                ),
            };
    } on Object {
      metrics = null;
    }
  }
  final _Rows rows;
  final SyncRowContent side;
  Map<String, CatalogMetricEvidence>? metrics;

  AppLocalizations get l => rows.l;

  String? get setsReps {
    final sets = _int(side, 'target_working_sets');
    final low = side.fields['target_rep_low'];
    final high = side.fields['target_rep_high'];
    final fixed = metrics?['repetitions']?.exact?.displayDouble?.toInt();
    final RepPair? reps = fixed != null
        ? (low: fixed, high: fixed)
        : low is int && high is int
        ? qualifiedRepPair(low, high)
        : null;
    if (sets == null && side.fields['target_working_sets'] != null) {
      return l.trainingUnavailable;
    }
    if (reps == null) {
      if (low != null || high != null) return l.trainingUnavailable;
      return sets == null ? null : l.slotSetCount(sets);
    }
    return sets == null
        ? l.catalogRepsCompact(reps.high, formatRepPair(reps))
        : formatSetsReps(workSets: sets, reps: reps);
  }

  String? get warmups => switch (side.fields['target_warmup_sets']) {
    final int sets => l.plainWorkoutWarmupCount(sets),
    null => null,
    _ => l.alkionValuesUnavailable,
  };

  String? get rir {
    final low = side.fields['target_rir_low'];
    final high = side.fields['target_rir_high'];
    final unset = low == null && high == null;
    switch (side.fields['rir_policy']) {
      case RirPolicy.off:
        return '${l.sessionColRir}: ${l.trainingRirOff}';
      case RirPolicy.inherit:
      case null when unset:
        return null;
      case RirPolicy.target || null when low is int && high is int:
        return low <= high
            ? formatRirTarget(low, high)
            : l.trainingRirUnavailable;
      default:
        return l.trainingRirUnavailable;
    }
  }

  /// The planned drops the day shows; null for none, and for a number or an
  /// exercise it shows none for.
  String? get drops {
    final selection = side.fields['catalog_selection_bytes'];
    if (selection is! Map) return null;
    final CatalogSelectionEvidence catalog;
    try {
      catalog = CatalogSelectionEvidence.fromJson(
        catalogEvidenceObject(selection),
      );
    } on Object {
      return null;
    }
    final drops = Slot(
      exerciseId: '',
      position: 0,
      workSets: 0,
      catalog: catalog,
      targetDrops: _int(side, 'target_drops'),
    ).plannedDrops;
    return drops == null ? null : l.slotDropCount(drops);
  }

  /// The fixed target of [metric] beside the repetitions, a load as the day
  /// shows it.
  String? target(String metric) {
    final value = metrics?[metric];
    if (value == null ||
        value.state == ValueState.missing ||
        value.state == ValueState.empty) {
      return null;
    }
    if (value.exact == null) return l.alkionValuesUnavailable;
    if (metric != 'reported_load') return '${value.raw} ${value.unit}';
    final kg = value.loadKg?.displayDouble;
    return kg == null || !kg.isFinite
        ? l.alkionValuesUnavailable
        : '${rows.units.fmtWt(kg)}${rows.units.uLabel}';
  }
}

/// Whether a target differs although both items read the same.
bool _targetsHide(_Item a, _Item b) =>
    {...a.metrics!.keys, ...b.metrics!.keys}.any(
      (key) =>
          '${a.metrics![key]?.toJson()}' != '${b.metrics![key]?.toJson()}' &&
          (key == 'repetitions'
              ? a.setsReps == b.setsReps
              : a.target(key) == b.target(key)),
    );

/// Whether [a] and [b] differ in a member of theirs outside [said] and the
/// revision labels, which are no value of the user's.
bool _differ(Object? a, Object? b, Set<String> said) {
  if (a is! Map || b is! Map) return '$a' != '$b';
  return {...a.keys, ...b.keys}.any(
    (key) =>
        !said.contains(key) &&
        key != 'contextRevision' &&
        key != 'bindingRevision' &&
        '${a[key]}' != '${b[key]}',
  );
}

/// Whether the drops of a set differ although both sides read the same.
bool _dropsHide(
  CatalogSetEvidence a,
  CatalogSetEvidence b,
  List<({String text, String spoken})> x,
  List<({String text, String spoken})> y,
) {
  if ('${a.toJson()['drops']}' == '${b.toJson()['drops']}') return false;
  if (a.drops.length != b.drops.length) return false;
  for (var i = 0; i < x.length; i++) {
    if (_metricsHide(a.drops[i], b.drops[i])) return true;
  }
  return '${[for (final drop in x) drop.spoken]}' ==
      '${[for (final drop in y) drop.spoken]}';
}

/// Whether a quantity differs although both sides read the same: neither is
/// a valid value, so no text shows it.
bool _metricsHide(
  Map<String, CatalogMetricEvidence> a,
  Map<String, CatalogMetricEvidence> b,
) => {...a.keys, ...b.keys}.any((key) {
  final x = a[key], y = b[key];
  return x?.exact == null &&
      y?.exact == null &&
      '${x?.toJson()}' != '${y?.toJson()}';
});
