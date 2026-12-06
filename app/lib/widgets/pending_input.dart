import 'package:flutter/widgets.dart';

import 'ruler_picker.dart';

/// Commits every in-flight edit synchronously, before a control acts on the
/// values being edited: a focused text field (its commit-on-focus-loss runs
/// now, not in a later microtask) and any ruler still gliding after a fling
/// (stopped on the value it shows).
///
/// On Android a tap on a non-text widget neither drops focus nor stops a
/// scroll, so without this the action reads — or the glide later
/// overwrites — a value other than the one on screen.
void commitPendingInput() {
  FocusManager.instance.primaryFocus?.unfocus();
  FocusManager.instance.applyFocusChangesIfNeeded();
  RulerPicker.settleAll();
}

/// [commitPendingInput] for an app lifecycle change, except that a field
/// inside a [KeepFocusAcrossLifecycle] keeps its focus.
///
/// Unfocusing closes the field's text input connection. On Android a password
/// manager's picker, or a trip to another app for a code, changes the
/// lifecycle state, and a fill that arrives after the connection closed is
/// dropped.
void commitPendingInputOnLifecycleChange() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus != null && !_keepsFocusAcrossLifecycle(focus)) focus.unfocus();
  FocusManager.instance.applyFocusChangesIfNeeded();
  RulerPicker.settleAll();
}

bool _keepsFocusAcrossLifecycle(FocusNode node) =>
    node is _KeepFocusNode || node.ancestors.any((n) => n is _KeepFocusNode);

/// Marks a subtree whose focused field keeps its focus, and so its text input
/// connection, when the app goes inactive, hidden or paused. Only for fields
/// that commit nothing on focus loss.
class KeepFocusAcrossLifecycle extends StatefulWidget {
  const KeepFocusAcrossLifecycle({super.key, required this.child});

  final Widget child;

  @override
  State<KeepFocusAcrossLifecycle> createState() =>
      _KeepFocusAcrossLifecycleState();
}

class _KeepFocusAcrossLifecycleState extends State<KeepFocusAcrossLifecycle> {
  final _node = _KeepFocusNode();

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    canRequestFocus: false,
    skipTraversal: true,
    child: widget.child,
  );
}

final class _KeepFocusNode extends FocusNode {
  _KeepFocusNode() : super(debugLabel: 'keep-focus-across-lifecycle');
}
