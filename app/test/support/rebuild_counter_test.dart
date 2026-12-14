import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'rebuild_counter.dart';

class _Parent extends StatefulWidget {
  const _Parent({super.key, required this.leafKey});
  final GlobalKey<_LeafState> leafKey;
  @override
  State<_Parent> createState() => _ParentState();
}

class _ParentState extends State<_Parent> {
  int value = 0;
  void bump() => setState(() => value++);
  @override
  Widget build(BuildContext context) => Column(
    children: [
      _Leaf(key: widget.leafKey, parentValue: value),
      const _Sibling(),
    ],
  );
}

class _Leaf extends StatefulWidget {
  const _Leaf({super.key, required this.parentValue});
  final int parentValue;
  @override
  State<_Leaf> createState() => _LeafState();
}

class _LeafState extends State<_Leaf> {
  int value = 0;
  void bump() => setState(() => value++);
  @override
  Widget build(BuildContext context) =>
      SizedBox(width: (value + widget.parentValue).toDouble());
}

class _Sibling extends StatelessWidget {
  const _Sibling();
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  late RebuildCounter counter;
  setUp(() => counter = RebuildCounter()..install());
  tearDown(() => counter.uninstall());

  testWidgets('counts first builds, then only the rebuilt elements', (
    tester,
  ) async {
    final parentKey = GlobalKey<_ParentState>(),
        leafKey = GlobalKey<_LeafState>();
    // The test binding builds its own root before the body runs.
    counter.reset();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: _Parent(key: parentKey, leafKey: leafKey),
      ),
    );
    // Parent, leaf and sibling at least; the binding's root rebuilds too.
    expect(counter.firstBuilds, greaterThanOrEqualTo(3));
    expect(counter.rebuildsByType.keys, isNot(contains('_Parent')));

    counter.reset();
    leafKey.currentState!.bump();
    await tester.pump();
    expect(counter.firstBuilds, 0);
    expect(counter.rebuilds, 1);
    expect(counter.rebuildsByType, {'_Leaf': 1});

    counter.reset();
    parentKey.currentState!.bump();
    await tester.pump();
    expect(counter.rebuildsByType, {'_Parent': 1, '_Leaf': 1});
    expect(counter.total, 2);
    expect(counter.top(), '_Parent: 1, _Leaf: 1');

    counter.reset();
    await tester.pump();
    expect(counter.total, 0);
  });

  testWidgets('uninstall restores the previous callback, which still sees '
      'every build', (tester) async {
    counter.uninstall();
    var outer = 0;
    debugOnRebuildDirtyWidget = (_, _) => outer++;
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    counter
      ..install()
      ..reset();
    await tester.pumpWidget(const _Sibling());
    expect(counter.firstBuilds, greaterThan(0));
    expect(outer, counter.total);
    counter.uninstall();
    expect(debugOnRebuildDirtyWidget, isNotNull);
    final seen = counter.total;
    await tester.pumpWidget(const SizedBox());
    expect(counter.total, seen);
  });
}
