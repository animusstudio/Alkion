import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../data/records_in_use.dart';
import '../domain/local_action.dart';

/// An editor of a synced record holds it in [RecordsInUse] while open (sync
/// engine plan E8, E-A12), so a download keeps the server's copy aside
/// instead of replacing what the editor shows. The hold ends when the
/// editor's state is disposed, whatever closed it: Save, Delete, back, a
/// failure that closed the route. It is kept while the app is in the
/// background: the editor is still open when the app returns, and nothing
/// syncs in the background. With no [RecordsInUse] in the tree nothing is
/// held.
mixin HoldsRecord<T extends StatefulWidget> on State<T> {
  RecordHold? _recordHold;

  /// Holds [id] of [kind], releasing any earlier hold of this editor; a null
  /// [id] (a record not created yet) only releases.
  void holdRecord(RecordKind kind, String? id) {
    final previous = _recordHold;
    _recordHold = id == null
        ? null
        : context.read<RecordsInUse?>()?.hold(kind, id);
    previous?.release();
  }

  void releaseRecord() {
    _recordHold?.release();
    _recordHold = null;
  }

  @override
  void dispose() {
    releaseRecord();
    super.dispose();
  }
}
