import '../store/local_store.dart';
import 'adapters/http_sync_api.dart';
import 'adapters/store_sync_storage.dart';
import 'connection_record.dart';
import 'core/server_address.dart';
import 'core/transport.dart';
import 'engine/body_format.dart';
import 'engine/sync_engine.dart';
import 'engine/sync_storage.dart';
import 'flag.dart';

/// A profile's engine with the transport it sends through.
final class SyncEngineBinding {
  SyncEngineBinding._(this.engine, this._transport);
  final SyncEngine<LocalTransaction> engine;
  final SyncTransport _transport;

  /// Fails the request in flight, if any, and every later one: a running
  /// cycle ends soon after. The engine stays open until [close].
  Future<void> abort() => _transport.close();

  /// Fails the request in flight, if any; the engine sends nothing more.
  Future<void> close() async {
    await _transport.close();
    await engine.close();
  }
}

/// The engine of a connected profile, or null when the build has no sync
/// (`ALKION_SYNC` off) or the profile has no signed-in connection: then no
/// engine exists and no request can be made (sync engine plan E-A1).
/// Building it performs no I/O, and it runs nothing by itself: the
/// scheduler calls [SyncEngine.runCycle].
SyncEngineBinding? syncEngineFor({
  required LocalDatabase database,
  required SyncConnectionRecord? connection,
  required SyncAuthorization authorization,
  required Iterable<SyncBodyFormat<LocalTransaction>> formats,
  bool enabled = alkionSyncEnabled,
  SyncTransport Function(ServerAddress address) transportFor =
      SyncTransport.new,
  bool Function(SyncLocalRecord local)? isBusy,
  DateTime Function()? now,
}) {
  if (!enabled || connection == null || !connection.signedIn) return null;
  final transport = transportFor(connection.address);
  return SyncEngineBinding._(
    SyncEngine(
      account: SyncAccountKey(
        serverAddress: connection.address.toString(),
        serverId: connection.identity.serverId,
        accountId: connection.accountId,
      ),
      storage: StoreSyncStorage(database),
      api: HttpSyncApi(
        transport: transport,
        identity: connection.identity,
        authorization: authorization,
      ),
      formats: formats,
      isBusy: isBusy,
      now: now,
    ),
    transport,
  );
}
