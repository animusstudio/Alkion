// Flutter-free: dart: libraries only.

import 'server_address.dart';

/// A server is its normalized address together with the ID its discovery
/// names (plan D3, sync protocol section 3). A different ID at a known
/// address, or a known ID at another address, is a new server: the two are
/// unequal, so nothing kept for one is found for the other.
final class ServerIdentity {
  ServerIdentity(this.address, this.serverId) {
    if (serverId.isEmpty || serverId.length > 128) {
      throw ArgumentError('Invalid server ID');
    }
  }

  final ServerAddress address;
  final String serverId;

  @override
  bool operator ==(Object other) =>
      other is ServerIdentity &&
      other.address == address &&
      other.serverId == serverId;

  @override
  int get hashCode => Object.hash(address, serverId);

  @override
  String toString() => 'ServerIdentity($address, $serverId)';
}
