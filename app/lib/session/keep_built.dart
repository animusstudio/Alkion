import 'package:flutter/widgets.dart';

/// Whether two lists hold the same values, position by position: identical
/// objects or equal ones. A null [a] (nothing shown yet) never matches.
bool sameValues(List<Object?>? a, List<Object?> b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i]) && a[i] != b[i]) return false;
  }
  return true;
}

/// Builds [builder] and returns that same widget while [inputs] hold the
/// same values ([sameValues]) and no inherited widget it read changed, so the
/// framework skips the subtree when the parent rebuilds.
///
/// [inputs] must name everything [builder] reads that is not inherited.
class KeepBuilt extends StatefulWidget {
  const KeepBuilt({super.key, required this.inputs, required this.builder});

  final List<Object?> inputs;
  final WidgetBuilder builder;

  @override
  State<KeepBuilt> createState() => _KeepBuiltState();
}

class _KeepBuiltState extends State<KeepBuilt> {
  Widget? _built;
  List<Object?>? _inputs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _built = null;
  }

  @override
  Widget build(BuildContext context) {
    final built = _built;
    if (built != null && sameValues(_inputs, widget.inputs)) return built;
    _inputs = widget.inputs;
    return _built = widget.builder(context);
  }
}
