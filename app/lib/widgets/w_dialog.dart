import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import '../theme/tokens.dart';
import '../util/error_message.dart';
import 'fit_label.dart';

/// One action button in a [showWDialog]. [destructive] renders in the danger
/// color; otherwise the LAST action renders strong text and earlier ones dim.
class WDialogAction<T> {
  const WDialogAction({
    required this.label,
    required this.value,
    this.destructive = false,
  });

  final String label;
  final T value;
  final bool destructive;
}

/// Flat tokens-styled confirm dialog with a reduced-motion-aware fade.
/// Returns the tapped action's value, or null on barrier dismiss.
/// [details] is an optional short code, for example a stable error category
/// from [userMessage]. It sits behind a collapsed "Details" toggle under
/// [message], never in plain view.
Future<T?> showWDialog<T>(
  BuildContext context, {
  required String title,
  required String message,
  String? details,
  required List<WDialogAction<T>> actions,
}) {
  return Navigator.of(context, rootNavigator: true).push<T>(
    _WDialogRoute<T>(
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: context.tokens.overlay,
      transitionDuration: Motion.of(context, Motion.base),
      reverseTransitionDuration: Motion.of(context, Motion.fast),
      pageBuilder: (ctx, _, __) => _WDialogBody<T>(
        title: title,
        message: message,
        details: details,
        actions: actions,
      ),
    ),
  );
}

/// The dialog's route: fades in over [Motion.base] on [Motion.curve] and out
/// over [Motion.fast] on [Motion.exitCurve], so it leaves at once. A close
/// that interrupts the entrance reverses on the entrance curve.
class _WDialogRoute<T> extends RawDialogRoute<T> {
  _WDialogRoute({
    required super.pageBuilder,
    required super.barrierLabel,
    required super.barrierColor,
    required super.transitionDuration,
    required this.reverseTransitionDuration,
  }) : super(barrierDismissible: true);

  @override
  final Duration reverseTransitionDuration;

  CurvedAnimation? _fade;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final fade = _fade ??= CurvedAnimation(
      parent: animation,
      curve: Motion.curve,
      reverseCurve: Motion.exitCurve,
    );
    return FadeTransition(opacity: fade, child: child);
  }

  @override
  void dispose() {
    _fade?.dispose();
    super.dispose();
  }
}

/// The common two-button confirm: returns true on confirm, false on cancel,
/// null on dismiss.
Future<bool?> showWConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String? cancelLabel,
  required String confirmLabel,
  bool destructive = false,
}) {
  // Default the cancel label to the localized "Cancel"; callers always pass
  // the confirm label explicitly, so only this one needs auto-localizing.
  final cancel = cancelLabel ?? AppLocalizations.of(context).commonCancel;
  return showWDialog<bool>(
    context,
    title: title,
    message: message,
    actions: [
      WDialogAction(label: cancel, value: false),
      WDialogAction(label: confirmLabel, value: true, destructive: destructive),
    ],
  );
}

/// The editors' write-failure feedback: a "Couldn't save" dialog with the
/// [userMessage] for [error] and its category behind a collapsed Details
/// toggle. A write the store refused until it is recovered shows only the
/// generic store-recovery sentence (the change wasn't saved; try again), with
/// no details. This helper has no retry hook, so its one action dismisses;
/// the storage banner owns the retry. Never shows the exception text. Does
/// nothing if [context] is no longer mounted.
Future<void> showWriteFailed(BuildContext context, Object error) async {
  debugPrint('write failed: $error');
  if (!context.mounted) {
    return;
  }
  final l = AppLocalizations.of(context);
  final mapped = userMessage(l, error);
  final recovery = mapped.bucket == ErrorBucket.recovery;
  await showWDialog<void>(
    context,
    title: recovery ? l.alkionStoreRecoveryTitle : l.editorSaveFailed,
    message: mapped.message,
    details: recovery ? null : mapped.details,
    actions: [WDialogAction(label: l.commonOk, value: null)],
  );
}

/// For a write a tap starts without awaiting it (a settings chip, stepper
/// or toggle): its failure, for example a write refused while the store
/// needs recovery, is shown with [showWriteFailed] instead of being lost
/// as an unhandled error.
void showWriteFailures(BuildContext context, Future<void> write) {
  write.then(
    (_) {},
    onError: (Object e) {
      if (context.mounted) {
        showWriteFailed(context, e);
      }
    },
  );
}

class _WDialogBody<T> extends StatelessWidget {
  const _WDialogBody({
    required this.title,
    required this.message,
    required this.details,
    required this.actions,
  });

  final String title;
  final String message;
  final String? details;
  final List<WDialogAction<T>> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SafeArea(
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          margin: const EdgeInsets.symmetric(horizontal: 28),
          padding: const EdgeInsets.fromLTRB(24, 24, 16, 12),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(AppRadius.panel),
            border: Border.all(color: tokens.line),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FitLabel(
                    title,
                    maxLines: 6,
                    minScale: .5,
                    ellipsisLines: 6,
                    style: WorkoutType.display(size: 22, color: tokens.text),
                  ),
                  // An empty message leaves no blank body line.
                  if (message.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        message,
                        style: WorkoutType.body(size: 14, color: tokens.dim),
                      ),
                    ),
                  ],
                  if (details case final code?) ...[
                    const SizedBox(height: 2),
                    WDetailsDisclosure(
                      child: Text(
                        code,
                        key: const Key('w-dialog-details'),
                        style: WorkoutType.mono(size: 11, color: tokens.faint),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (var i = 0; i < actions.length; i++)
                        TextButton(
                          onPressed: () =>
                              Navigator.of(context).pop(actions[i].value),
                          child: Text(
                            actions[i].label,
                            style: WorkoutType.body(
                              size: 13,
                              color: actions[i].destructive
                                  ? tokens.danger
                                  : (i == actions.length - 1
                                        ? tokens.text
                                        : tokens.dim),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A collapsed "Details" toggle that reveals [child] when tapped. Collapsed
/// by default; no animation, so it needs no reduced-motion handling. The
/// toggle is one button for assistive technology and reports its state.
class WDetailsDisclosure extends StatefulWidget {
  const WDetailsDisclosure({
    super.key,
    required this.child,
    this.alignment = CrossAxisAlignment.start,
  });

  final Widget child;

  /// How the toggle and its content align; centered for a centered footer, so
  /// the toggle stays put when it opens.
  final CrossAxisAlignment alignment;

  @override
  State<WDetailsDisclosure> createState() => _WDetailsDisclosureState();
}

class _WDetailsDisclosureState extends State<WDetailsDisclosure> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = AppLocalizations.of(context).plainRecoveryDetails;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.alignment,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          label: label,
          excludeSemantics: true,
          onTap: () => setState(() => _open = !_open),
          child: InkWell(
            key: const Key('w-details-toggle'),
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSpacing.touch),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: WorkoutType.body(size: 12, color: tokens.dim),
                  ),
                  const SizedBox(width: 4),
                  AlkionIcon(
                    _open ? AlkionGlyph.chevronUp : AlkionGlyph.chevronDown,
                    size: 14,
                    color: tokens.dim,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open) widget.child,
      ],
    );
  }
}
