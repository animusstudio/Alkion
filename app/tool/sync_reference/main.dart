import 'dart:async';
import 'dart:io';

import 'reference_server.dart';

const _usage = '''
Alkion sync reference server (a test and example tool, not a product).

  --host H        address to listen on (default 127.0.0.1)
  --port N        port (default 8080)
  --policy P      last-arrival (default) or merge
  --sign-in S     none (default) or credentials
  --user U        user name for credentials (default alkion)
  --password P    password for credentials (default alkion)
  --epoch E       epoch to start with (default: random)
  --data FILE     keep the data in this JSON file (default: memory only)
''';

Future<void> main(List<String> args) async {
  final flags = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--help' || arg == '-h') {
      stdout.write(_usage);
      return;
    }
    final eq = arg.indexOf('=');
    if (!arg.startsWith('--')) {
      stderr.write('Unexpected argument $arg.\n$_usage');
      exit(2);
    } else if (eq > 0) {
      flags[arg.substring(2, eq)] = arg.substring(eq + 1);
    } else if (i + 1 < args.length) {
      flags[arg.substring(2)] = args[++i];
    } else {
      stderr.write('Missing value for $arg.\n$_usage');
      exit(2);
    }
  }
  final policy = switch (flags['policy'] ?? 'last-arrival') {
    'last-arrival' => SyncPolicy.lastArrival,
    'merge' => SyncPolicy.merge,
    _ => null,
  };
  final signIn = flags['sign-in'] ?? 'none';
  if (policy == null || (signIn != 'none' && signIn != 'credentials')) {
    stderr.write(_usage);
    exit(2);
  }
  final server = await ReferenceServer.start(
    host: flags['host'] ?? '127.0.0.1',
    port: int.tryParse(flags['port'] ?? '8080') ?? 8080,
    policy: policy,
    epoch: flags['epoch'],
    credentials: signIn == 'credentials',
    user: flags['user'] ?? 'alkion',
    password: flags['password'] ?? 'alkion',
    dataFile: flags['data'],
  );
  stdout.writeln('Alkion reference sync server at ${server.address}');
  stdout.writeln(
    'Epoch ${server.epoch}, policy ${policy.name}, sign-in $signIn.',
  );
  await ProcessSignal.sigint.watch().first;
  await server.close();
}
