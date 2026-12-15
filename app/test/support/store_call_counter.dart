import 'package:alkion/domain/local_action.dart';
import 'package:alkion/store/local_store.dart';

/// A [LocalDatabase] that counts the calls made on it and forwards each one
/// to [inner]. Only top-level calls count: the statements a read or write
/// transaction runs on its own context are part of that one call. An
/// [apply] counts as a write transaction, which is what it commits.
final class StoreCallCounter implements LocalDatabase {
  StoreCallCounter(this.inner, {this.log});

  final LocalDatabase inner;

  /// When given, receives every counted call (and each watch) in the order
  /// the calls were made, keyed as in [calls].
  final List<String>? log;

  /// `getAll`, `get` and `getOptional` calls.
  int oneShotReads = 0;
  int readTransactions = 0;

  /// `writeTransaction` and `apply` calls.
  int writeTransactions = 0;

  /// Watch streams created (not their emissions).
  int watches = 0;

  /// The SQL of each counted call, whitespace collapsed, by number of calls.
  /// Transactions record `read transaction`, `write transaction` or
  /// `apply <action>`.
  final calls = <String, int>{};

  /// One-shot reads plus read and write transactions; watches are separate.
  int get total => oneShotReads + readTransactions + writeTransactions;

  void reset() {
    oneShotReads = readTransactions = writeTransactions = watches = 0;
    calls.clear();
  }

  void _note(String call) {
    final key = call.replaceAll(RegExp(r'\s+'), ' ').trim();
    calls[key] = (calls[key] ?? 0) + 1;
    log?.add(key);
  }

  /// The counts and the [count] most frequent calls, for a failure message.
  String summary([int count = 10]) {
    final entries = calls.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return 'one-shot reads $oneShotReads, read transactions '
        '$readTransactions, write transactions $writeTransactions, '
        'watches $watches\n'
        '${entries.take(count).map((e) => '  ${e.value}x ${e.key}').join('\n')}';
  }

  @override
  String get profileId => inner.profileId;

  @override
  StoreToken get token => inner.token;

  @override
  Future<LocalActionResult> apply(
    LocalAction action,
    Future<Object?> Function(LocalTransaction tx) mutate, {
    StoreToken? expected,
  }) {
    writeTransactions++;
    _note('apply ${action.action.name}');
    return inner.apply(action, mutate, expected: expected);
  }

  @override
  Future<List<Map<String, dynamic>>> getAll(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    oneShotReads++;
    _note(sql);
    return inner.getAll(sql, parameters);
  }

  @override
  Future<Map<String, dynamic>> get(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    oneShotReads++;
    _note(sql);
    return inner.get(sql, parameters);
  }

  @override
  Future<Map<String, dynamic>?> getOptional(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    oneShotReads++;
    _note(sql);
    return inner.getOptional(sql, parameters);
  }

  @override
  Stream<List<Map<String, dynamic>>> watch(
    String sql, {
    List<Object?> parameters = const [],
  }) {
    watches++;
    _note('watch $sql');
    return inner.watch(sql, parameters: parameters);
  }

  @override
  Future<T> readTransaction<T>(
    Future<T> Function(LocalRead tx) callback, {
    StoreToken? expected,
  }) {
    readTransactions++;
    _note('read transaction');
    return inner.readTransaction(callback, expected: expected);
  }

  @override
  Future<T> writeTransaction<T>(
    Future<T> Function(LocalTransaction tx) callback, {
    StoreToken? expected,
  }) {
    writeTransactions++;
    _note('write transaction');
    return inner.writeTransaction(callback, expected: expected);
  }
}
