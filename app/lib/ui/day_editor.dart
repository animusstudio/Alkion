import 'dart:async';
import 'dart:math' as math;

import '../catalog_ui/catalog_not_included.dart';
import '../catalog_ui/catalog_picker.dart';
import '../catalog_ui/catalog_scope.dart';
import '../catalog_ui/catalog_runtime_state.dart';
import '../domain/catalog_execution.dart';
import '../domain/local_action.dart';
import '../domain/superset_list.dart';
import 'package:provider/provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' hide TextInput;

import '../data/day_template_repository.dart';
import '../data/exercise_repository.dart';
import '../data/catalog_execution_repository.dart';
import '../data/session_repository.dart';
import '../data/models.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../util/dates.dart';
import '../widgets/delete_button.dart';
import '../widgets/fit_label.dart';
import '../widgets/plan_form.dart';
import '../widgets/superset_sheet.dart';
import '../settings/settings_service.dart';
import '../widgets/w_dialog.dart';
import '../widgets/w_toast.dart';
import '../units/unit_service.dart';
import 'day_slot_row.dart';
import 'slot_modes.dart' show hasLoadRow, newSlotDefaults;
import 'slot_summary.dart' show slotFromDraft, slotSummary;
import '../widgets/glyph_loading.dart';
import 'editor_guard.dart';
import 'record_hold.dart';
import 'sync/sync_record_mark.dart';
import 'plan_save_failed.dart';

// ── DaySlotState ────────────────────────────────────────────────────────────────

/// Mutable UI state for a single slot row (wraps [SlotDraft]).
class DaySlotState {
  DaySlotState({required this.draft})
    : instanceKey = draft.itemId ?? domainUuid.v4();
  final String instanceKey;

  /// Keeps the row, and the entrance it has had, when the exercise moves into
  /// or out of a superset.
  final rowKey = GlobalKey();

  SlotDraft draft;

  String get exerciseId => draft.exerciseId;
}

/// A stored [slot] as the editor opens it: every field as stored, nothing
/// changed yet. A null field shows the value the workout resolves and stays
/// null until touched, so an untouched Save writes the same values.
DaySlotState daySlotStateFromSlot(Slot slot) => DaySlotState(
  draft: SlotDraft(
    itemId: slot.id,
    exerciseId: slot.exerciseId,
    workSets: slot.workSets,
    warmupSets: slot.warmupSets,
    repLow: slot.repLow,
    repHigh: slot.repHigh,
    rirLow: slot.rirLow,
    rirHigh: slot.rirHigh,
    rirPolicy: slot.rirPolicy,
    localRevision: slot.localRevision,
    rawFields: slot.rawFields,
    changedFields: {},
    catalog: slot.catalog,
    catalogTargets: slot.catalogTargets,
    supersetId: slot.supersetId,
    targetDrops: slot.targetDrops,
  ),
);

// ── DayEditor ─────────────────────────────────────────────────────────────────

/// Editor for a single training day (create or edit).
///
/// [id] null → new day; non-null → edit existing.
/// [onBack] is called after save or delete so the parent can return to the list.
/// [guard], when given, is bound to report whether leaving would lose edits.
class DayEditor extends StatefulWidget {
  const DayEditor({
    super.key,
    required this.id,
    required this.onBack,
    this.guard,
  });

  final String? id;
  final VoidCallback onBack;
  final EditorGuard? guard;

  @override
  State<DayEditor> createState() => _DayEditorState();
}

class _DayEditorState extends State<DayEditor> with HoldsRecord {
  // ── lifecycle ─────────────────────────────────────────────────────────────

  bool _loaded = false;
  late final RepEntry _repEntry;
  late final RirControls _rirControls;
  String? _editId; // null = new day; non-null = existing day

  late final TextEditingController _nameCtrl;
  late final TextEditingController _focusCtrl;
  int? _weekday; // 0=Mon … 6=Sun

  final List<DaySlotState> _slots = [];

  // The open row, keyed by [DaySlotState.instanceKey] (NOT index): one at a
  // time; the last exercise added opens, reordering collapses, and a loaded
  // day starts collapsed.
  String? _expandedExId;

  // The least height of a row, and the layout it was worked out for.
  ({double height, Object layout})? _rowHeight;

  // Each catalog context's last logged load, read once per context (never in
  // build); it seeds a Load switch from Last to Fixed.
  final Map<String, CatalogLoadReference> _loadReferences = {};

  List<Exercise> _catalog = [];
  DayTemplate? _original;
  PreparedDomainAction? _pendingSave;
  PreparedDomainAction? _pendingDelete;
  bool _saving = false;

  // From the delete confirm until the delete lands: leaving then loses
  // nothing, because the day is going away.
  bool _deleting = false;
  bool _confirmingDelete = false;

  // What Save would have written right after loading; null until loaded.
  DaySnapshot? _baseline;

  DayTemplateRepository get _dayRepo =>
      DayTemplateRepository.local(context.read<LocalDatabase>());
  ExerciseRepository get _exRepo =>
      ExerciseRepository.local(context.read<LocalDatabase>());

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsService>();
    _repEntry = settings.repEntry;
    _rirControls = settings.rirControls;
    _nameCtrl = TextEditingController();
    _focusCtrl = TextEditingController();
    widget.guard?.isDirty = _isDirty;
    // A download keeps the server's copy aside while the day is open.
    holdRecord(RecordKind.trainingDay, widget.id);
    _loadData();
  }

  @override
  void didUpdateWidget(DayEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.guard != oldWidget.guard) widget.guard?.isDirty = _isDirty;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _focusCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    // Load exercise catalog (needed for resolveSlot + exercise sheet).
    final catalog = await _exRepo.all();

    if (widget.id == null) {
      // New day — start blank.
      if (mounted) {
        setState(() {
          _catalog = catalog;
          _editId = null;
          _baseline = daySnapshot(_currentDraft());
          _loaded = true;
        });
      }
      return;
    }

    // Load existing day.
    final day = await _dayRepo.byId(widget.id!);
    if (!mounted) return;

    if (day == null) {
      throw const StoreException('deleted_or_unavailable_day');
      /* Day not found: preserve observed target.
      setState(() {
        _catalog = catalog;
        _editId = null;
        _baseline = daySnapshot(_currentDraft());
        _loaded = true;
      });
      return; */
    }

    // Build exercise lookup.
    final exById = {for (final e in catalog) e.id: e};

    // Resolve slots.
    final slots = <DaySlotState>[];
    for (final slot in day.slots) {
      if (exById[slot.exerciseId] == null) {
        throw const StoreException('unavailable_definition');
      }
      slots.add(daySlotStateFromSlot(slot));
    }
    for (final slot in slots) {
      await _readLoadReference(slot.draft);
    }
    if (!mounted) return;

    setState(() {
      _catalog = catalog;
      _original = day;
      _editId = day.id;
      _nameCtrl.text = day.name;
      _focusCtrl.text = day.focus ?? '';
      _weekday = day.scheduledWeekday;
      _slots.addAll(slots);
      _baseline = daySnapshot(_currentDraft());
      _loaded = true;
    });
  }

  /// A weekday chip: the selected one clears, any other selects. An
  /// out-of-range stored weekday selects no chip and is kept until touched.
  void _selectWeekday(int day) {
    if (_controlsLocked) return;
    setState(() => _weekday = _weekday == day ? null : day);
  }

  /// Reads the last logged load of [draft]'s catalog context once, for the
  /// Load row's Fixed seed. A failed read leaves the default seed.
  Future<void> _readLoadReference(SlotDraft draft) async {
    final selection = draft.catalog;
    if (selection == null || !hasLoadRow(draft) || !mounted) return;
    final key = selection.compatibilityKey;
    if (_loadReferences.containsKey(key)) return;
    try {
      final reference = await SessionRepository.local(
        context.read<LocalDatabase>(),
      ).catalogLoadReference(selection);
      _loadReferences[key] = reference;
    } catch (e) {
      debugPrint('day editor load reference unavailable: $e');
    }
  }

  // ── unsaved edits ─────────────────────────────────────────────────────────

  /// What Save would write now.
  DayDraft _currentDraft() => DayDraft(
    name: _nameCtrl.text.trim(),
    focus: _focusCtrl.text.trim().isEmpty ? null : _focusCtrl.text.trim(),
    weekday: _weekday,
    slots: _slots.map((s) => s.draft).toList(),
    localRevision: _original?.localRevision,
    notes: _original?.notes,
    rawFields: _original?.rawFields ?? const {},
    changedFields: _original == null
        ? null
        : {
            if (_nameCtrl.text.trim() != _original!.name) 'name',
            if ((_focusCtrl.text.trim().isEmpty
                    ? null
                    : _focusCtrl.text.trim()) !=
                _original!.focus)
              'focus',
            if (_weekday != _original!.scheduledWeekday) 'scheduled_weekday',
          },
  );

  /// Whether leaving now would lose edits. Never while loading, saving or
  /// deleting: back then closes as before and the write still lands.
  bool _isDirty() {
    final baseline = _baseline;
    if (baseline == null || _saving || _deleting) return false;
    return _pendingSave != null ||
        _pendingDelete != null ||
        daySnapshot(_currentDraft()) != baseline;
  }

  /// The catalog choice of a slot's persisted selection. Every slot has
  /// one: a stored slot without it is refused at open and an added slot
  /// takes the picked choice's (catalog send follow-ups D3).
  CatalogChoice? _choiceFor(DaySlotState slot, CatalogRuntimeState? scope) {
    final selection = slot.draft.catalog;
    if (scope == null || selection == null) return null;
    return scope.choiceForSelection(selection);
  }

  // ── slot actions ──────────────────────────────────────────────────────────

  void _toggleSlot(String exId) {
    if (_controlsLocked) return;
    setState(() {
      _expandedExId = _expandedExId == exId ? null : exId;
      _settleRowHeight();
    });
  }

  void _removeSlot(DaySlotState slot) {
    if (_controlsLocked) return;
    setState(() {
      _place(_order.remove(slot));
      if (_expandedExId == slot.instanceKey) _expandedExId = null;
      _settleRowHeight();
    });
  }

  /// The day's exercises and supersets, in order.
  SupersetList<DaySlotState> get _order =>
      SupersetList(_slots, supersetId: (slot) => slot.draft.supersetId);

  /// Takes the order and the supersets of [order] over into the slots.
  void _place(SupersetList<DaySlotState> order) {
    _slots.clear();
    for (final (item: slot, :supersetId) in order.placed(domainUuid.v4)) {
      _slots.add(slot);
      if (slot.draft.supersetId == supersetId) continue;
      slot.draft.supersetId = supersetId;
      slot.draft.changedFields?.add('superset_id');
    }
  }

  Exercise _exerciseOf(DaySlotState slot) => _catalog.firstWhere(
    (e) => e.id == slot.exerciseId,
    orElse: () => Exercise(
      id: slot.exerciseId,
      name: slot.exerciseId,
      slug: '',
      compound: false,
      isTemplate: true,
    ),
  );

  String _nameOf(DaySlotState slot) =>
      slot.draft.catalog?.displayLabel ?? _exerciseOf(slot).name;

  /// The superset sheet of [slot] (supersets and drop sets S11, S13).
  Future<void> _openSupersetSheet(DaySlotState slot) async {
    if (_controlsLocked) return;
    final l = AppLocalizations.of(context);
    final units = context.read<UnitService?>() ?? UnitService();
    final order = _order;
    final partners = order.partnersOf(slot);
    VoidCallback change(
      SupersetList<DaySlotState> Function(SupersetList<DaySlotState>) to,
    ) => () {
      if (mounted && !_controlsLocked) setState(() => _place(to(_order)));
    };
    await showSupersetSheet(
      context,
      exercise: _nameOf(slot),
      others: [
        for (final other in _slots)
          if (other != slot)
            SupersetSheetExercise(
              name: _nameOf(other),
              detail: slotSummary(
                slotFromDraft(other.draft),
                _exerciseOf(other),
              ).labels(l, units).first,
              selection: other.draft.catalog,
              member: partners.contains(other),
              inAnother:
                  !partners.contains(other) && order.entryOf(other).isSuperset,
              onTap: change(
                (order) => partners.contains(other)
                    ? order.takeOut(other)
                    : order.add(other, to: slot),
              ),
            ),
      ],
      onAnotherExercise: () {
        if (mounted) unawaited(_addExercise(partnerOf: slot));
      },
      onSplit: change((order) => order.split(slot)),
      onTakeOut: change((order) => order.takeOut(slot)),
    );
  }

  /// Adds exercises chosen in the catalog picker. Without the exercise
  /// catalog it shows the not-included state and adds nothing. With
  /// [partnerOf] it adds one, to the superset of that slot.
  Future<void> _addExercise({DaySlotState? partnerOf}) async {
    if (_controlsLocked) return;
    final scope = CatalogScope.maybeOf(context);
    if (scope == null) {
      await showCatalogNotIncluded(context);
      return;
    }
    final locale = Localizations.localeOf(context).languageCode;
    final choices = await showCatalogPicker(
      context,
      state: scope,
      multiple: partnerOf == null,
      immediateSelection: partnerOf != null,
      inDayChoiceKeys: {
        for (final slot in _slots)
          if (_choiceFor(slot, scope) case final choice?) choice.key,
      },
    );
    if (!mounted || _controlsLocked || choices == null) return;
    try {
      for (final choice in choices) {
        final ex = await scope.materialize(choice, _exRepo, locale: locale);
        if (!mounted || _controlsLocked) return;
        setState(() {
          if (!_catalog.any((e) => e.id == ex.id)) _catalog.add(ex);
        });
        _appendExercise(ex, scope.selectionFor(choice), partnerOf: partnerOf);
      }
    } catch (_) {
      if (mounted) {
        showWToast(
          context,
          AppLocalizations.of(context).catalogSaveFailed,
          error: true,
        );
      }
    }
  }

  /// Adds [ex] as a new slot with explicit values that follow the Training
  /// preferences (catalog slots included) and opens its row.
  void _appendExercise(
    Exercise ex,
    CatalogSelectionEvidence? selection, {
    DaySlotState? partnerOf,
  }) {
    final added = DaySlotState(
      draft: newSlotDefaults(
        exercise: ex,
        repEntry: _repEntry,
        rirControls: _rirControls,
        selection: selection,
      ),
    );
    setState(() {
      _slots.add(added);
      if (partnerOf != null) _place(_order.add(added, to: partnerOf));
      _expandedExId = added.instanceKey;
    });
    unawaited(
      _readLoadReference(added.draft).then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  // ── save / delete ─────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (_saving ||
        _deleting ||
        _confirmingDelete ||
        _pendingDelete != null ||
        _nameCtrl.text.trim().isEmpty) {
      return;
    }
    // This screen does not own any of its steppers, so nothing else unfocuses
    // an open one on Android (tap-outside only unfocuses for touch on web,
    // and this button's own tap handler never requests focus). Flush focus
    // BEFORE slot.draft is read below — the stepper's focus-loss listener
    // commits synchronously.
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    setState(() => _saving = true);

    final draft = _currentDraft();

    final repository = _dayRepo;
    final recovery = context.read<DomainRecovery?>();
    try {
      if (_pendingSave == null) {
        final dependencies = <String, OperationDependency>{};
        final executions = CatalogExecutionRepository.local(
          context.read<LocalDatabase>(),
        );
        for (final slot in draft.slots) {
          if (slot.catalog case final selection?) {
            for (final dependency in await executions.dependenciesForSelection(
              selection,
            )) {
              dependencies[dependency.operationId] = dependency;
            }
          }
        }
        _pendingSave = repository.prepareDay(
          draft,
          id: _editId,
          dependencies: dependencies.values.toList(),
        );
      }
      await recovery?.recover();
      await repository.commitPrepared(_pendingSave!);
      _saved = true;
      if (mounted) widget.onBack();
    } catch (e, st) {
      // Surface the failure instead of silently leaving the button disabled.
      debugPrint('day save failed: $e\n$st');
      if (mounted) await showWriteFailed(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// A Save failed and its prepared write is still owed: the fields stay
  /// locked so Try again commits exactly that write, once.
  bool get _saveFailed => _pendingSave != null && !_saving && !_saved;

  /// The Save landed; the editor is closing (it may still fade out).
  bool _saved = false;

  /// Leaves after a failed Save without writing. The prepared write was
  /// never registered as owed, so it is dropped; if its COMMIT did land, a
  /// later edit of this day conflicts instead of overwriting it.
  Future<void> _discardFailedSave() async {
    if (!_saveFailed) return;
    if (await confirmPlanDiscard(context, day: true) && mounted) {
      widget.onBack();
    }
  }

  Future<void> _delete() async {
    if (_editId == null ||
        _saving ||
        _deleting ||
        _confirmingDelete ||
        _pendingSave != null) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    setState(() => _confirmingDelete = true);
    final repository = _dayRepo;
    final recovery = context.read<DomainRecovery?>();
    try {
      if (_pendingDelete == null) {
        final l = AppLocalizations.of(context);
        final confirmed = await showWConfirm(
          context,
          title: l.dayEditorDeleteTitle,
          message: l.dayEditorDeleteMessage,
          confirmLabel: l.commonDelete,
          destructive: true,
        );
        if (confirmed != true || !mounted) return;
        setState(() {
          _confirmingDelete = false;
          _deleting = true;
        });
        _pendingDelete = repository.prepareDelete(
          _editId!,
          _original!.localRevision!,
        );
      }
      setState(() {
        _confirmingDelete = false;
        _deleting = true;
      });
      await recovery?.recover();
      await repository.commitPrepared(_pendingDelete!);
      if (mounted) widget.onBack();
    } catch (e) {
      if (mounted) await showWriteFailed(context, e);
    } finally {
      if (mounted) {
        setState(() {
          _deleting = false;
          _confirmingDelete = false;
        });
      }
    }
  }

  bool get _controlsLocked =>
      _saving ||
      _deleting ||
      _confirmingDelete ||
      _pendingSave != null ||
      _pendingDelete != null;

  // ── build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => GlyphReveal.builder(
    loading: !_loaded,
    // The first load of the editor screen.
    shape: GlyphRevealShape.wave,
    // Name field, the day's options, then its exercise rows.
    skeleton: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: GlyphSkeleton.blocks(const [
        GlyphBlock(48),
        GlyphBlock(14, widthFactor: .4, gap: 24),
        GlyphBlock(48, gap: 12),
        GlyphBlock(64, gap: 24),
        GlyphBlock(64, gap: 12),
        GlyphBlock(64, gap: 12),
      ]),
    ),
    builder: _buildLoaded,
  );

  Widget _buildLoaded(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tokens = context.tokens;
    final localeName = Localizations.localeOf(context).toLanguageTag();

    // The unit the Load row shows, as [UnitService] holds it.
    final unit = (Provider.of<UnitService?>(context) ?? UnitService()).unit;

    final canSave = _nameCtrl.text.trim().isNotEmpty;
    final isOwned = _editId != null;

    return ListView(
      // The exercise rows reach the edges; the rest keeps the page margin.
      padding: EdgeInsets.only(top: 8, bottom: bottomNavInset(context)),
      children: [
        if (_editId case final id?)
          SyncRecordMark(
            kind: RecordKind.trainingDay,
            id: id,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            editing: true,
          ),
        ExcludeFocus(
          excluding: _controlsLocked,
          child: AbsorbPointer(
            absorbing: _controlsLocked,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // ── Day name ──────────────────────────────────────────────────────
                      Field(
                        label: l.dayEditorName,
                        child: AbsorbPointer(
                          absorbing: _controlsLocked,
                          child: TextInput(
                            controller: _nameCtrl,
                            placeholder: l.dayEditorNamePlaceholder,
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ),

                      // ── Focus ─────────────────────────────────────────────────────────
                      Field(
                        label: l.dayEditorFocus,
                        child: AbsorbPointer(
                          absorbing: _controlsLocked,
                          child: TextInput(
                            controller: _focusCtrl,
                            placeholder: l.dayEditorFocusPlaceholder,
                          ),
                        ),
                      ),

                      // ── Weekday ───────────────────────────────────────────────────────
                      Field(
                        label: l.dayEditorScheduledDay,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_weekday case final day?
                                when day < 0 || day > 6)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: FitLabel(
                                  l.trainingWeekdayUnavailable,
                                  key: const Key(
                                    'day-editor-weekday-unavailable',
                                  ),
                                  maxLines: 2,
                                  style: WorkoutType.body(color: tokens.dim),
                                ),
                              ),
                            ChipSelect<int>(
                              key: const Key('day-editor-weekday'),
                              enabled: !_controlsLocked,
                              items: const [0, 1, 2, 3, 4, 5, 6],
                              selected: _weekday,
                              labelOf: (day) => weekdayShort(day, localeName),
                              onSelect: _selectWeekday,
                            ),
                          ],
                        ),
                      ),

                      // ── Slots section ─────────────────────────────────────────────────
                      PlanSection(l.dayEditorExercisesCount(_slots.length)),
                    ],
                  ),
                ),

                // Slot rows (reorderable by drag handle)
                LayoutBuilder(
                  builder: (context, box) => _exerciseList(unit, box.maxWidth),
                ),

                // ── Add exercise button ───────────────────────────────────────────
                _AddExerciseButton(tokens: tokens, onTap: _addExercise),

                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Save button ───────────────────────────────────────────────────
              if (_saveFailed) const PlanSaveFailedNote(),
              PrimaryBtn(
                _saveFailed
                    ? l.plainWorkoutTryAgain
                    : isOwned
                    ? l.dayEditorSaveChanges
                    : l.dayEditorCreateDay,
                enabled:
                    canSave && !_saving && !_deleting && _pendingDelete == null,
                onTap: _save,
                glitch: true,
              ),
              if (_saveFailed) ...[
                const SizedBox(height: 10),
                PrimaryBtn(
                  l.planEditorDiscardChanges,
                  enabled: true,
                  secondary: true,
                  onTap: _discardFailedSave,
                ),
              ],

              // ── Delete button (owned days only) ───────────────────────────────
              if (isOwned) ...[
                const SizedBox(height: 10),
                WDeleteButton(
                  tokens: tokens,
                  label: AppLocalizations.of(context).dayEditorDeleteButton,
                  onTap: _delete,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// The least height of a row: two thirds of the tallest closed one (see
  /// [DaySlotRow.closedHeight]). It is worked out while every exercise is
  /// closed and then kept: an edit of the open one must not resize the rows
  /// above it, nor a drag the rows it passes.
  double _leastRowHeight(double width) {
    final l = AppLocalizations.of(context);
    final units = Provider.of<UnitService?>(context) ?? UnitService();
    final layout = (
      width,
      MediaQuery.textScalerOf(context),
      MediaQuery.boldTextOf(context),
      l.localeName,
      units.unit,
    );
    if (_rowHeight case (:final height, layout: final known)?
        when known == layout) {
      return height;
    }
    double tallest = 0;
    for (final slot in _slots) {
      final height = DaySlotRow.closedHeight(
        context,
        name: _nameOf(slot),
        labels: slotSummary(
          slotFromDraft(slot.draft),
          _exerciseOf(slot),
        ).labels(l, units),
        width: width,
      );
      tallest = math.max(tallest, height);
    }
    final height = tallest * 2 / 3;
    _rowHeight = (height: height, layout: layout);
    return height;
  }

  /// Lets the next build work the least row height out again, unless an
  /// exercise is open.
  void _settleRowHeight() {
    if (_expandedExId == null) _rowHeight = null;
  }

  /// The day's exercises as one reorderable list, moved by their handles. A
  /// superset is a heading and a row per exercise, because the list cannot
  /// move it up past one exercise when it is one tall item.
  Widget _exerciseList(Unit unit, double width) {
    final order = _order;
    final rows = order.rows;
    final minHeight = _leastRowHeight(width);
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: rows.length,
      onReorderStart: (_) {
        if (_controlsLocked) return;
        HapticFeedback.mediumImpact();
        setState(() => _expandedExId = null);
      },
      onReorderItem: (from, to) {
        if (_controlsLocked) return;
        setState(() {
          _place(order.moveRow(from, to));
          _settleRowHeight();
        });
      },
      proxyDecorator: (child, index, animation) => Material(
        // Opaque, because it moves over the other rows, and edged, because
        // no shadow shows on the dark page.
        color: context.tokens.surface,
        elevation: 6,
        shadowColor: Colors.black,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border.symmetric(
              horizontal: BorderSide(color: context.tokens.lineSection),
            ),
          ),
          child: rows[index].item == null
              ? DaySupersetHeading.floating(names: _namesOf(rows[index].entry))
              : child,
        ),
      ),
      itemBuilder: (context, i) {
        final (:entry, item: slot) = rows[i];
        if (slot == null) {
          // An ID stored for two supersets names only the first.
          final named = order.entries.firstWhere((e) => e.id == entry.id);
          return DecoratedBox(
            key: ValueKey(
              named == entry
                  ? 'day-superset-${entry.id}'
                  : 'day-superset-${entry.items.first.instanceKey}',
            ),
            position: DecorationPosition.foreground,
            decoration: _above(i > 0),
            child: DaySupersetHeading(
              names: _namesOf(entry),
              reorderIndex: i,
              expanded: _isOpen(entry),
              enabled: !_controlsLocked,
            ),
          );
        }
        return DecoratedBox(
          key: ValueKey(slot.instanceKey),
          position: DecorationPosition.foreground,
          decoration: _above(i > 0 && !entry.isSuperset),
          child: _row(
            entry,
            slot,
            reorderIndex: i,
            unit: unit,
            minHeight: minHeight,
          ),
        );
      },
    );
  }

  /// The hairline between a row and its neighbour above, if it has one. None
  /// runs inside a superset, so the lines around it show where it ends.
  BoxDecoration _above(bool divided) => BoxDecoration(
    border: divided
        ? Border(top: BorderSide(color: context.tokens.lineSection))
        : null,
  );

  List<String> _namesOf(SupersetEntry<DaySlotState> entry) => [
    for (final slot in entry.items) _nameOf(slot),
  ];

  bool _isOpen(SupersetEntry<DaySlotState> entry) =>
      entry.items.any((slot) => slot.instanceKey == _expandedExId);

  /// The row of [slot], an exercise of [entry].
  Widget _row(
    SupersetEntry<DaySlotState> entry,
    DaySlotState slot, {
    required int reorderIndex,
    required Unit unit,
    required double minHeight,
  }) {
    final selection = slot.draft.catalog;
    return Reveal(
      key: slot.rowKey,
      child: DaySlotRow(
        instanceKey: slot.instanceKey,
        draft: slot.draft,
        exercise: _exerciseOf(slot),
        displayName: selection?.displayLabel,
        reorderIndex: reorderIndex,
        unit: unit,
        rirControls: _rirControls,
        loadReference: selection == null
            ? null
            : _loadReferences[selection.compatibilityKey],
        expanded: _expandedExId == slot.instanceKey,
        enabled: !_controlsLocked,
        superset: entry.isSuperset,
        first: slot == entry.items.first,
        last: slot == entry.items.last,
        minHeight: minHeight,
        partners: [
          for (final other in entry.items)
            if (other != slot) _nameOf(other),
        ],
        onToggle: () => _toggleSlot(slot.instanceKey),
        onRemove: () => _removeSlot(slot),
        onSuperset: () => unawaited(_openSupersetSheet(slot)),
        onChanged: () {
          if (!_controlsLocked) setState(() {});
        },
      ),
    );
  }
}

// ── Add exercise button ───────────────────────────────────────────────────────

class _AddExerciseButton extends StatelessWidget {
  const _AddExerciseButton({required this.tokens, required this.onTap});

  final WorkoutTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // The last row of the list, square so the highlight reaches the edges.
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: tokens.lineSection),
        ),
      ),
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(double.infinity, 56),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          foregroundColor: tokens.text,
          alignment: AlignmentDirectional.centerStart,
          shape: const RoundedRectangleBorder(),
        ),
        child: Row(
          children: [
            AlkionIcon(AlkionGlyph.add, size: 20, color: tokens.dim),
            const SizedBox(width: 8),
            Flexible(
              child: FitLabel(
                l.dayEditorAddExercise,
                maxLines: 2,
                style: WorkoutType.body(
                  size: 14,
                  weight: FontWeight.w500,
                  color: tokens.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
