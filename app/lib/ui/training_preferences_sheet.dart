import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../settings/settings_service.dart';
import '../theme/app_theme.dart';
import '../widgets/fit_label.dart';
import '../theme/typography.dart';
import '../widgets/plan_form.dart';
import '../widgets/stepper.dart';
import '../widgets/pending_input.dart';
import '../widgets/prescription_controls.dart';
import '../widgets/text_tabs.dart';
import '../widgets/w_sheet.dart';

Future<void> showTrainingPreferencesSheet(
  BuildContext context,
  SettingsService settings,
) => showWSheet<void>(
  context,
  tall: true,
  useSafeArea: false,
  builder: (_) => ListenableBuilder(
    listenable: settings,
    builder: (_, _) => TrainingPreferencesSheet(settings: settings),
  ),
);

class TrainingPreferencesSheet extends StatefulWidget {
  const TrainingPreferencesSheet({super.key, required this.settings});
  final SettingsService settings;
  @override
  State<TrainingPreferencesSheet> createState() =>
      _TrainingPreferencesSheetState();
}

class _TrainingPreferencesSheetState extends State<TrainingPreferencesSheet> {
  /// The largest text scale the heading follows, as the Progress title.
  static const double headingMaxScale = 1.3;

  /// The longest rest either global default can be set to, in seconds.
  static const maxRestSeconds = 900;

  /// Writes started and not yet settled. [SettingsService] queues every
  /// change in order, so a tap while an earlier write is running is kept,
  /// not dropped.
  int _writes = 0;
  Object? _error;
  bool get _saving => _writes > 0;

  void _write(Future<void> Function() write) {
    setState(() => _writes++);
    Future<void> started;
    try {
      started = write();
    } catch (e) {
      started = Future<void>.error(e);
    }
    started
        .then(
          (_) {
            // A later write landing means every earlier queued one landed too.
            if (mounted) setState(() => _error = null);
          },
          onError: (Object e) {
            if (mounted) setState(() => _error = e);
          },
        )
        .whenComplete(() {
          _writes--;
          if (mounted) setState(() {});
        });
  }

  Widget _restStepper(
    String label,
    int seconds,
    Future<void> Function(int) save,
  ) {
    final l = AppLocalizations.of(context);
    final blocked = _error != null;
    return AbsorbPointer(
      absorbing: blocked,
      child: ExcludeFocus(
        excluding: blocked,
        child: Opacity(
          opacity: blocked ? .5 : 1,
          child: WStepper(
            value: seconds.toDouble(),
            step: 15,
            format: (v) => l.exerciseEditorRestSeconds(v.round()),
            formatForEdit: (v) => v.round().toString(),
            min: 0,
            max: maxRestSeconds.toDouble(),
            allowDecimal: false,
            editable: !blocked,
            semanticLabel: label,
            onChanged: (v) {
              if (_error != null) return;
              _write(() => save(v.round()));
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // As the Progress title: the heading follows the text scale
              // up to a cap, then shrinks, so a long German compound fits.
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: headingMaxScale,
                child: FitLabel(
                  l.trainingPreferences,
                  key: const Key('training-preferences-heading'),
                  maxLines: 2,
                  style: WorkoutType.display(
                    size: 22,
                    color: context.tokens.text,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // Shrinks a little rather than split a long German word.
              FitLabel(
                l.trainingPreferencesHint,
                key: const Key('training-preferences-hint'),
                maxLines: 20,
                style: WorkoutType.body(color: context.tokens.dim),
              ),
              const SizedBox(height: 24),
              // While a write runs or after one failed, a tap on a tab
              // selects nothing and the tabs keep their look.
              _TabsField(
                label: l.trainingRepEntry,
                tabs: TextTabs<RepEntry>(
                  key: const Key('training-rep-entry'),
                  semanticsLabel: l.trainingRepEntry,
                  style: TextTabStyle.word,
                  options: [
                    for (final v in RepEntry.values)
                      TextTab(
                        key: ValueKey('training-rep-entry-${v.name}'),
                        value: v,
                        label: v == RepEntry.fixed
                            ? l.trainingFixedReps
                            : l.trainingRepRange,
                      ),
                  ],
                  selected: widget.settings.repEntry,
                  onSelected: (v) {
                    if (!_saving && _error == null) {
                      commitPendingInput();
                      _write(() => widget.settings.setRepEntry(v));
                    }
                  },
                ),
              ),
              _TabsField(
                label: l.trainingRirControls,
                tabs: TextTabs<RirControls>(
                  key: const Key('training-rir-controls'),
                  semanticsLabel: l.trainingRirControls,
                  style: TextTabStyle.word,
                  options: [
                    for (final v in RirControls.values)
                      TextTab(
                        key: ValueKey('training-rir-controls-${v.name}'),
                        value: v,
                        label: v == RirControls.off
                            ? l.trainingRirOff
                            : l.trainingShow,
                      ),
                  ],
                  selected: widget.settings.rirControls,
                  onSelected: (v) {
                    if (!_saving && _error == null) {
                      commitPendingInput();
                      _write(() => widget.settings.setRirControls(v));
                    }
                  },
                ),
              ),
              Field(
                label: l.trainingMuscleTargets,
                glitch: true,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AbsorbPointer(
                    absorbing: _saving || _error != null,
                    child: Toggle(
                      enabled: !_saving && _error == null,
                      value: widget.settings.muscleTargetsEnabled,
                      semanticLabel: l.trainingMuscleTargets,
                      onChanged: (value) {
                        if (_saving || _error != null) return;
                        commitPendingInput();
                        _write(
                          () => widget.settings.setMuscleTargetsEnabled(value),
                        );
                      },
                    ),
                  ),
                ),
              ),
              Field(
                key: const Key('training-keep-screen-on'),
                label: l.trainingKeepScreenOn,
                glitch: true,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: AbsorbPointer(
                    absorbing: _saving || _error != null,
                    child: Toggle(
                      enabled: !_saving && _error == null,
                      value: widget.settings.keepScreenOn,
                      semanticLabel: l.trainingKeepScreenOn,
                      onChanged: (value) {
                        if (_saving || _error != null) return;
                        commitPendingInput();
                        _write(() => widget.settings.setKeepScreenOn(value));
                      },
                    ),
                  ),
                ),
              ),
              Field(
                label: l.profileCompoundRest,
                child: _restStepper(
                  l.profileCompoundRest,
                  widget.settings.restCompoundSeconds,
                  widget.settings.setRestCompoundSeconds,
                ),
              ),
              Field(
                label: l.profileIsolationRest,
                child: _restStepper(
                  l.profileIsolationRest,
                  widget.settings.restIsolationSeconds,
                  widget.settings.setRestIsolationSeconds,
                ),
              ),
              if (_saving)
                // The framework's repeating bar ignores the system setting, so
                // under reduced motion a still line stands in for it.
                if (MediaQuery.disableAnimationsOf(context))
                  SizedBox(
                    height: 4,
                    child: ColoredBox(color: context.tokens.text),
                  )
                else
                  const LinearProgressIndicator(),
              if (_error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l.editorSaveFailed,
                    style: WorkoutType.body(color: context.tokens.danger),
                  ),
                ),
                TrainingAction(
                  l.trainingRetry,
                  onTap: () => _write(widget.settings.flushPersistence),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A [Field] whose child is a set of [TextTabs]: the visible label is left out
/// of the semantics tree, because the tabs carry it as their group's spoken
/// name, so a screen reader hears it once (as on Profile's tab rows).
class _TabsField<T> extends StatelessWidget {
  const _TabsField({required this.label, required this.tabs});

  final String label;
  final TextTabs<T> tabs;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: FitLabel(
            label.toUpperCase(),
            maxLines: 2,
            // Field's label style.
            style: WorkoutType.body(
              size: 12,
              weight: FontWeight.w500,
              color: context.tokens.faint,
              letterSpacing: 0.06 * 12,
            ),
          ),
        ),
        const SizedBox(height: 8),
        tabs,
      ],
    ),
  );
}
