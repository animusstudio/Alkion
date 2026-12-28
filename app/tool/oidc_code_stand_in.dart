import 'dart:convert';
import 'dart:io';

import '../test/sync/oidc_code_support.dart';
import '../test/sync/sign_in_support.dart';
import 'sync_reference/reference_server.dart';

/// The return address of the development builds, the only one it accepts.
const standInRedirect = 'dev.animusstudio.alkion.dev:/oauth2redirect';

/// The tests' stand-ins for a server with the `oidc_code` sign-in, with a
/// sign-in page a person or a test can tap. The page is not the redirect the
/// in-app screens know, so the app opens the browser. It goes back to the app
/// only when its link is tapped. A test tool: nobody has to prove who they are.
final class OidcCodeStandIn {
  OidcCodeStandIn._(this._reference, this._issuer, this._server);

  /// Serves the data of [dataFile], as the reference server wrote it. [log]
  /// gets a line for each page that is asked for, and for each call to the
  /// server when it arrives and when it is answered.
  static Future<OidcCodeStandIn> start({
    required String dataFile,
    void Function(String)? log,
  }) async {
    final reference = await ReferenceServer.start(
      policy: SyncPolicy.merge,
      dataFile: dataFile,
    );
    final issuer = await FakeIssuer.start();
    issuer.page = (request) {
      final known = _known(request);
      log?.call(
        'Sign-in page: ${known ? 'shown' : 'refused'}, '
        'asked by ${request.headers.value(HttpHeaders.userAgentHeader)}',
      );
      final uri = Uri.parse(issuer.issuer).resolveUri(request.uri);
      return _answer(request, known ? issuer.authorize(uri) : null);
    };
    final server = await OidcCodeServer.start(issuer, sync: reference)
      ..log = log;
    return OidcCodeStandIn._(reference, issuer, server);
  }

  final ReferenceServer _reference;
  final FakeIssuer _issuer;
  final OidcCodeServer _server;

  /// The server address a client types.
  String get address => _server.address;

  Future<void> close() async {
    await _server.close();
    await _issuer.close();
    await _reference.close();
  }

  static bool _known(HttpRequest request) {
    final query = request.uri.queryParameters;
    return request.method == 'GET' &&
        query['response_type'] == 'code' &&
        query['client_id'] == 'alkion' &&
        query['redirect_uri'] == standInRedirect &&
        query['code_challenge_method'] == 'S256' &&
        query['code_challenge'] != null &&
        query['state'] != null;
  }

  /// The page whose one link leads to [back]; a refusal without it.
  static Future<void> _answer(HttpRequest request, Uri? back) async {
    final link = const HtmlEscape(HtmlEscapeMode.attribute).convert('$back');
    request.response.statusCode = back == null ? 400 : 200;
    request.response.headers.contentType = ContentType.html;
    request.response.headers.set('cache-control', 'no-store');
    request.response.write(
      '<!doctype html><html lang="en"><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<title>Stand-in sign-in</title><h1>Stand-in sign-in</h1>'
      '${back == null ? '<p>This request is not one of Alkion.</p>' : '<p><a href="$link" style="font-size: 2em">Sign in as Sam</a></p>'}',
    );
    await request.response.close();
  }
}

Future<void> main(List<String> args) async {
  if (args.length != 2 || args.first != '--data') {
    stderr.writeln(
      'Usage: dart tool/oidc_code_stand_in.dart --data FILE\n'
      'FILE is the --data file of tool/sync_reference/main.dart.',
    );
    exit(2);
  }
  final standIn = await OidcCodeStandIn.start(
    dataFile: args.last,
    log: (line) => stdout.writeln('${DateTime.now()} $line'),
  );
  stdout.writeln('Alkion oidc_code stand-in at ${standIn.address}');
  await ProcessSignal.sigint.watch().first;
  await standIn.close();
}
