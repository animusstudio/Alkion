import 'dart:io';

import 'package:alkion/sync/core/server_address.dart';

/// Disposable in-test loopback servers; each records what it received.
final class Loopback {
  final _servers = <HttpServer>[];

  Future<StubServer> serve(Future<void> Function(HttpRequest) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _servers.add(server);
    final stub = StubServer(server.port);
    server.listen((request) async {
      stub.requests.add(request);
      stub.authorizations.add(
        request.headers.value(HttpHeaders.authorizationHeader),
      );
      try {
        await handler(request);
      } on IOException {
        // A timeout or close interrupts the disposable peer socket.
      }
    });
    return stub;
  }

  Future<void> close() async {
    for (final server in _servers) {
      await server.close(force: true);
    }
    _servers.clear();
  }
}

final class StubServer {
  StubServer(this.port);
  final int port;
  final requests = <HttpRequest>[];
  final authorizations = <String?>[];

  ServerAddress get address => ServerAddress.parse('http://127.0.0.1:$port');
  Uri uri(String path) => Uri.parse('http://127.0.0.1:$port$path');
}

/// Answers [status] with [body] and an optional content type.
Future<void> Function(HttpRequest) answer(
  int status,
  List<int> body, {
  Map<String, String> headers = const {},
}) => (request) async {
  request.response.statusCode = status;
  headers.forEach(request.response.headers.set);
  request.response.add(body);
  await request.response.close();
};

/// A protocol example document, used as a fixture.
List<int> example(String name) =>
    File('../docs/alkion/sync-protocol/examples/$name').readAsBytesSync();
