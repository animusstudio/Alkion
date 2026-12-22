import 'package:provider/provider.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/day_template_repository.dart';
import '../data/models.dart';
import '../l10n/app_localizations.dart';
import '../store/local_store.dart';
import '../settings/settings_service.dart';
import '../theme/app_theme.dart';
import '../theme/alkion_icon.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../theme/typography.dart';
import '../widgets/pending_input.dart';
import '../widgets/swap_fade.dart';
import '../widgets/text_motion.dart';
import '../widgets/w_dialog.dart';
import 'day_editor.dart';
import 'day_view.dart';
import 'editor_guard.dart';
import 'exercise_editor.dart';
import 'exercise_library_tab.dart';
import '../catalog_ui/catalog_picker.dart';
import 'split_tab.dart';
import 'targets_tab.dart';

// ── Editor-route state ────────────────────────────────────────────────────

/// Describes which in-place page is currently open.
/// [kind] is `'day'` or `'exercise'`; [id] is the row id (null = a new day;
/// an exercise always has one).
/// Built fresh for every open and every mode change, so a page still fading
/// out can never answer for, or close, the one that replaced it.
class _EditorRoute {
  _EditorRoute({
    required this.kind,
    required this.id,
    this.editing = true,
    this.returnToView = false,
  }) : assert(editing || (kind == 'day' && id != null)),
       // Exercises are created only through the catalog picker.
       assert(kind == 'day' || id != null),
       assert(editing || !returnToView);
  final String kind; // 'day' | 'exercise'
  final String? id;

  /// False for a day's read-only view, true for an editor.
  final bool editing;

  /// An editor opened from the day's view: leaving it (Back, Discard,
  /// Save) shows the view again instead of the list.
  final bool returnToView;

  /// Bound by this route's editor to report unsaved edits. A view never
  /// binds it, so it is never dirty.
  final EditorGuard guard = EditorGuard();
}

/// The Plan header's eyebrow: "N training days", or empty while the day
/// count ([dayCount] null) hasn't arrived — never a transient "0".
String planEyebrow(AppLocalizations l, int? dayCount) =>
    dayCount == null ? '' : l.planDaysEyebrow(dayCount);

// ── PlanScreen ────────────────────────────────────────────────────────────

/// The Plan tab: a header + Split|Exercises segmented toggle + in-place
/// editor routing — all within the one IndexedStack slot (no root Navigator
/// push).
///
/// Body routing via [_editor]:
///   - null              → list level: shows SplitTab or LibraryTab
///   - kind=='day', view → DayView (a day card's tap)
///   - kind=='day', edit → DayEditor
///   - kind=='exercise'  → ExerciseEditor
///
/// [_activeTab] tracks 'split' | 'exercises' while at the list level.
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, this.onEditorChanged, this.onStartDay});

  /// Lets the shell pause decorative work behind fully opaque editors and
  /// day views.
  final ValueChanged<bool>? onEditorChanged;

  /// Starts (or resumes) a workout from a day's view; null hides Start.
  final ValueChanged<DayTemplate>? onStartDay;

  @override
  State<PlanScreen> createState() => PlanScreenState();
}

class PlanScreenState extends State<PlanScreen> {
  /// Currently open in-place editor (null = list view).
  _EditorRoute? _editor;

  /// Active sub-tab while at the list level.
  String _activeTab = 'split';
  final _catalogBrowser = CatalogBrowserController();

  // The header's eyebrow needs the day count regardless of which sub-tab is
  // active, so it watches the same repository stream SplitTab does rather
  // than being fed one by SplitTab (which isn't even mounted on Exercises or
  // Targets). Cached once here, not created in build.
  late final DayTemplateRepository _dayRepo = DayTemplateRepository.local(
    context.read<LocalDatabase>(),
  );
  late final Stream<int> _dayCountStream = _dayRepo.watchDays().map(
    (days) => days.length,
  );

  late final DayStatusActions _dayStatusActions;

  @override
  void initState() {
    super.initState();
    _dayStatusActions = DayStatusActions(_dayRepo);
  }

  @override
  void dispose() {
    _dayStatusActions.dispose();
    super.dispose();
  }

  /// True while [requestClose] or [_stepBack] runs: a second call is
  /// refused rather than stacking a second prompt.
  bool _closing = false;

  /// Opens an editor, or a day's read-only view when [editing] is false.
  /// Ignored while one is open: the list can then only be reached by a tap
  /// that fell through to the outgoing list while the new page was still
  /// loading.
  void _openEditor(String kind, String? id, {bool editing = true}) {
    if (_editor != null) return;
    setState(
      () => _editor = _EditorRoute(kind: kind, id: id, editing: editing),
    );
    widget.onEditorChanged?.call(true);
  }

  /// The view's Edit: replaces [view] with an editor for the same day, with
  /// its own new guard, that returns to the view when it is left.
  void _editFromView(_EditorRoute view) {
    if (!identical(_editor, view) || view.editing) return;
    setState(
      () => _editor = _EditorRoute(
        kind: view.kind,
        id: view.id,
        returnToView: true,
      ),
    );
  }

  /// Closes [route] if it is still the open one, so a late Save or Delete
  /// never closes a page opened since.
  void _closeEditor(_EditorRoute route) {
    if (!identical(_editor, route)) return;
    setState(() => _editor = null);
    widget.onEditorChanged?.call(false);
  }

  /// Leaves [route] one level: an editor opened from a view shows that view
  /// again (a fresh route), anything else closes to the list. A deleted
  /// day's view then closes itself through [DayView.onClose].
  void _stepOut(_EditorRoute route) {
    if (!identical(_editor, route)) return;
    if (route.editing && route.returnToView) {
      setState(
        () => _editor = _EditorRoute(
          kind: route.kind,
          id: route.id,
          editing: false,
        ),
      );
    } else {
      _closeEditor(route);
    }
  }

  /// Whether the open editor would lose edits if closed now.
  bool get hasUnsavedEdits => _editor?.guard.isDirty() ?? false;

  /// Closes everything open, back to the list, asking first if an editor
  /// holds unsaved edits. Returns true if it closed.
  Future<bool> requestClose() => _leave(_closeEditor);

  /// Back from the header or the system: a view closes with no prompt; an
  /// editor asks as [requestClose] does, then returns to its view or the
  /// list. Returns true if it left.
  Future<bool> _stepBack() => _leave(_stepOut);

  /// Runs [leave] on the open route once any unsaved edits are discarded.
  Future<bool> _leave(void Function(_EditorRoute) leave) async {
    final route = _editor;
    if (route == null || _closing) return false;
    _closing = true;
    try {
      // A typed value still in a focused stepper counts as an edit.
      commitPendingInput();
      if (route.guard.isDirty()) {
        final l = AppLocalizations.of(context);
        final discard = await showWConfirm(
          context,
          title: l.planDiscardTitle,
          message: route.kind == 'day'
              ? l.planDiscardDayMessage
              : l.planDiscardExerciseMessage,
          cancelLabel: l.commonKeepEditing,
          confirmLabel: l.commonDiscard,
          destructive: true,
        );
        // Keep editing, a dismissed dialog, or an editor that changed or
        // closed meanwhile: leave everything as it is.
        if (discard != true || !mounted || !identical(_editor, route)) {
          return false;
        }
      }
      leave(route);
      return true;
    } finally {
      _closing = false;
    }
  }

  /// Consumes a back press when an in-tab page is open. Returns true if
  /// handled; the page then steps back, or asks first, on its own.
  bool handleBack() {
    if (_editor == null) {
      return _activeTab == 'exercises' && _catalogBrowser.handleBack();
    }
    unawaited(_stepBack());
    return true;
  }

  // ── Derived title ─────────────────────────────────────────────────────────

  String _titleOf(AppLocalizations l) {
    if (_editor == null) return l.planTitle;
    if (_editor!.kind == 'day') {
      // The view names the day itself; its header names where Back goes.
      if (!_editor!.editing) return l.planTabSplit;
      return _editor!.id != null ? l.planEditDay : l.planNewDay;
    }
    return l.planEditExercise;
  }

  // ── Header ────────────────────────────────────────────────────────────────

  /// The tab's own pages show the canvas; the day view and the editors cover
  /// it (`AppShell` then stops painting it).
  Color _pageFill(WorkoutTokens tokens) =>
      _editor == null ? Colors.transparent : tokens.bg;

  Widget _buildHeader(BuildContext context, WorkoutTokens tokens) {
    final l = AppLocalizations.of(context);
    final topPad = MediaQuery.paddingOf(context).top;

    return ColoredBox(
      color: _pageFill(tokens),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        // Stretch, or the min-width title block is centred instead of sitting
        // left like History's and Progress's headers.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top safe-area + title block
          Padding(
            padding: EdgeInsets.fromLTRB(16, 8 + topPad, 16, 12),
            child: _editor != null
                ? Row(
                    children: [
                      _BackButton(
                        tokens: tokens,
                        onBack: () => unawaited(_stepBack()),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _titleOf(l),
                          style: WorkoutType.display(
                            size: 22,
                            weight: FontWeight.w500,
                            color: tokens.text,
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l.planTitle,
                        style: WorkoutType.display(
                          size: 28,
                          color: tokens.text,
                        ),
                      ),
                      const SizedBox(height: 8),
                      StreamBuilder<int>(
                        stream: _dayCountStream,
                        builder: (context, snap) => Text(
                          planEyebrow(l, snap.data),
                          style: WorkoutType.body(size: 14, color: tokens.dim),
                        ),
                      ),
                    ],
                  ),
          ),

          // Segmented toggle — shown only at list level
          if (_editor == null)
            _SegmentedToggle(
              activeTab: _activeTab,
              showTargets: context.read<SettingsService>().muscleTargetsEnabled,
              tokens: tokens,
              onSelect: (tab) => setState(() => _activeTab = tab),
            ),

          // Bottom border
          Divider(height: 1, thickness: 1, color: tokens.line),
        ],
      ),
    );
  }

  // ── Body ──────────────────────────────────────────────────────────────────

  Widget _buildBody() {
    final Widget body;
    final editor = _editor;
    if (editor != null) {
      if (editor.kind == 'day' && !editor.editing) {
        body = DayView(
          id: editor.id!,
          onEdit: () => _editFromView(editor),
          onClose: () => _closeEditor(editor),
          onStart: widget.onStartDay,
        );
      } else if (editor.kind == 'day') {
        body = DayEditor(
          id: editor.id,
          onBack: () => _stepOut(editor),
          guard: editor.guard,
        );
      } else {
        body = ExerciseEditor(
          id: editor.id!,
          onBack: () => _closeEditor(editor),
          guard: editor.guard,
        );
      }
    } else if (_activeTab == 'split') {
      body = SplitTab(
        onOpenDay: (id) => _openEditor('day', id, editing: false),
        onEditDay: (id) => _openEditor('day', id),
        statusActions: _dayStatusActions,
      );
    } else if (_activeTab == 'targets') {
      body = const TargetsTab();
    } else {
      body = LibraryTab(
        browserController: _catalogBrowser,
        onOpenEditor: (id) => _openEditor('exercise', id),
      );
    }

    return SwapFade(
      // The incoming child fades in over base; the outgoing one leaves over
      // fast from where it is, so the two are never both above half opacity.
      duration: Motion.of(context, Motion.base),
      reverseDuration: Motion.of(context, Motion.fast),
      builder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey(
          _editor == null
              ? 'list-$_activeTab'
              : 'editor-${_editor!.kind}-${_editor!.id}-'
                    '${_editor!.editing ? 'edit' : 'view'}',
        ),
        child: body,
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Only the setting this tab shows; any other setting change would
    // otherwise rebuild the whole tab.
    final targetsEnabled = context.select<SettingsService, bool>(
      (s) => s.muscleTargetsEnabled,
    );
    if (!targetsEnabled && _activeTab == 'targets') _activeTab = 'split';
    final tokens = context.tokens;
    return Column(
      children: [
        _buildHeader(context, tokens),
        Expanded(
          child: ColoredBox(color: _pageFill(tokens), child: _buildBody()),
        ),
      ],
    );
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────

class _BackButton extends StatelessWidget {
  const _BackButton({required this.tokens, required this.onBack});
  final WorkoutTokens tokens;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return IconButton(
      key: const Key('plan-editor-back'),
      tooltip: l.commonBack,
      onPressed: onBack,
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        fixedSize: const Size(48, 48),
        backgroundColor: tokens.surface2,
        foregroundColor: tokens.text,
        focusColor: tokens.focus.withValues(alpha: .25),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
      ),
      icon: Semantics(
        label: l.commonBack,
        child: const AlkionIcon(AlkionGlyph.back, size: 20),
      ),
    );
  }
}

class _SegmentedToggle extends StatelessWidget {
  const _SegmentedToggle({
    required this.activeTab,
    required this.showTargets,
    required this.tokens,
    required this.onSelect,
  });

  final String activeTab;
  final bool showTargets;
  final WorkoutTokens tokens;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          _SegBtn(
            label: l.planTabSplit,
            active: activeTab == 'split',
            tokens: tokens,
            onTap: () => onSelect('split'),
          ),
          const SizedBox(width: 8),
          _SegBtn(
            label: l.planTabExercises,
            active: activeTab == 'exercises',
            tokens: tokens,
            onTap: () => onSelect('exercises'),
          ),
          if (showTargets) ...[
            const SizedBox(width: 8),
            _SegBtn(
              label: l.planTabTargets,
              active: activeTab == 'targets',
              tokens: tokens,
              onTap: () => onSelect('targets'),
            ),
          ],
        ],
      ),
    );
  }
}

class _SegBtn extends StatelessWidget {
  const _SegBtn({
    required this.label,
    required this.active,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final bool active;
  final WorkoutTokens tokens;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GlitchTap(
        enabled: !active,
        child: Semantics(
          button: true,
          selected: active,
          child: Material(
            color: active ? tokens.surface2 : tokens.sunken,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.control),
              side: BorderSide(color: active ? tokens.lineStrong : tokens.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              focusColor: tokens.focus.withValues(alpha: .16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: Center(
                    child: GlitchLabel(
                      label,
                      fit: true,
                      textAlign: TextAlign.center,
                      style: WorkoutType.body(
                        size: 14,
                        weight: FontWeight.w500,
                        color: active ? tokens.text : tokens.dim,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
