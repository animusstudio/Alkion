import '../../sync/connection.dart';
import '../../sync/connection_record.dart';

/// What the first page needs to offer Sign in before any profile exists. The
/// connection is made with a controller whose record is held in memory;
/// [start] then creates the profile and attaches that record to it. Nothing
/// is stored in a profile until the sign-in succeeded.
final class SyncEntry {
  const SyncEntry({required this.controller, required this.start});

  /// Owned by the first page, which disposes it when it leaves.
  final SyncConnectionController controller;

  /// Starts the local profile with the connection just made.
  final Future<void> Function() start;
}

/// The record of a connection made on the first page, held in memory until
/// the profile it belongs to exists. Never written anywhere by itself.
final class PendingSyncRecords implements SyncConnectionRecords {
  SyncConnectionRecord? record;

  @override
  Future<SyncConnectionRecord?> load() async => record;

  @override
  Future<void> save(SyncConnectionRecord record) async => this.record = record;
}
