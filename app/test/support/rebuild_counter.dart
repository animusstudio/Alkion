import 'package:flutter/widgets.dart';

/// Counts element builds through [debugOnRebuildDirtyWidget] (debug builds,
/// so every widget test). A first build is an element mounting; a rebuild is
/// an element that had already built building again. Install once, [reset]
/// before the interaction, read after pumping it, and [uninstall] in
/// `tearDown` (or at the end of the test).
final class RebuildCounter {
  /// Elements built for the first time since [reset].
  int firstBuilds = 0;

  /// Elements built again since [reset].
  int rebuilds = 0;

  /// Rebuilds since [reset] by widget type name.
  final rebuildsByType = <String, int>{};

  // The framework's own built-once flag is only kept while
  // debugPrintRebuildDirtyWidgets is on, so first builds are tracked here.
  // An element counted before a reset still counts as built.
  final _built = Expando<bool>('rebuild-counter-built');
  RebuildDirtyWidgetCallback? _previous;
  bool _installed = false;

  /// All builds since [reset].
  int get total => firstBuilds + rebuilds;

  void install() {
    if (_installed) return;
    _previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = _onBuild;
    _installed = true;
  }

  void uninstall() {
    if (!_installed) return;
    debugOnRebuildDirtyWidget = _previous;
    _previous = null;
    _installed = false;
  }

  void reset() {
    firstBuilds = rebuilds = 0;
    rebuildsByType.clear();
  }

  void _onBuild(Element element, bool builtOnce) {
    _previous?.call(element, builtOnce);
    if (_built[element] == true) {
      rebuilds++;
      final type = element.widget.runtimeType.toString();
      rebuildsByType[type] = (rebuildsByType[type] ?? 0) + 1;
    } else {
      _built[element] = true;
      firstBuilds++;
    }
  }

  /// The [count] most rebuilt widget types, for a failure message.
  String top([int count = 12]) {
    final entries = rebuildsByType.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(count).map((e) => '${e.key}: ${e.value}').join(', ');
  }

  /// Rebuilds and first builds, with the top types, for a failure message.
  String get summary =>
      'rebuilt $rebuilds, first built $firstBuilds; top rebuilt: ${top()}';
}
