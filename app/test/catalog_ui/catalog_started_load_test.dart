// The bundled catalog load started at process start (spec
// 2026-12-14-startup-draft-saving S4, A9 to A11): it is held as its outcome,
// only the first runtime open takes it, and nothing it ends with is reported
// before that open awaits it or when nothing ever does. Every later open, a
// restore's relaunch and Try again load afresh.
import 'dart:async';
import 'dart:io';

import 'package:alkion/catalog/catalog.dart';
import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/catalog/catalog_public_bundle.dart';
import 'package:alkion/catalog_ui/catalog_loading.dart';
import 'package:alkion/identity/alkion_identity.dart';
import 'package:alkion/main.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/ui/alkion_recovery/first_start_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../catalog/catalog_fingerprint.dart';
import '../support/backup_proof.dart' as proof;

/// The committed bundle as read from disk, keyed like the asset read.
Map<String, List<int>> _committedFiles() {
  final root = Directory('assets/catalog');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

final _failure = StateError('synthetic catalog load failure');

/// Runs [body] in a zone that records every error nothing handled, so a
/// failure the started load let escape lands in [unhandled]. Futures the
/// load awaits are created inside [body], in the same zone.
R _guarded<R>(R Function() body, List<Object> unhandled) =>
    runZonedGuarded(body, (error, _) => unhandled.add(error)) as R;

/// Lets real-time work still pending (timers, completions) run.
Future<void> _drain() => Future<void>.delayed(const Duration(milliseconds: 50));

/// Waits in real time until [done] holds, for at most three seconds.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Whether this process can read a mode-000 file in [temp] (it runs as
/// root, say), so taking a mode away fails nothing.
bool _ignoresFileModes(Directory temp) {
  final probe = File('${temp.path}/mode-zero-probe')..writeAsBytesSync([1]);
  Process.runSync('chmod', ['000', probe.path]);
  try {
    probe.openSync().closeSync();
    return true;
  } on FileSystemException {
    return false;
  } finally {
    probe.deleteSync();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Two equal bundles that are different objects, so a test can tell the
  // started load's input from a fresh load's.
  late CatalogBundle startedBundle, freshBundle;
  setUpAll(() {
    final files = _committedFiles();
    startedBundle = readPublicCatalogBundle(
      files,
      expectedApproval: approvedPublicCatalog,
    ).bundle;
    freshBundle = readPublicCatalogBundle(
      files,
      expectedApproval: approvedPublicCatalog,
    ).bundle;
  });

  group('StartedCatalogLoad', () {
    test(
      'starts its loader at once and hands the input to one taker',
      () async {
        final unhandled = <Object>[];
        final input = CatalogInput(bundle: startedBundle);
        var calls = 0;
        final loading = _guarded(
          () => StartedCatalogLoad(() async {
            calls++;
            return input;
          }),
          unhandled,
        );
        expect(calls, 1, reason: 'the load starts at construction');
        final taken = loading.take();
        expect(
          loading.take(),
          isNull,
          reason: 'only the first caller takes it',
        );
        expect(taken, isNotNull);
        expect(identical(await taken!(), input), isTrue);
        expect(calls, 1);
        expect(unhandled, isEmpty);
      },
    );

    final stack = StackTrace.current;
    final failingLoaders = <String, Future<CatalogInput> Function()>{
      'after an await': () async {
        await Future<void>.delayed(Duration.zero);
        Error.throwWithStackTrace(_failure, stack);
      },
      'synchronously': () => Error.throwWithStackTrace(_failure, stack),
    };
    for (final MapEntry(key: how, value: loader) in failingLoaders.entries) {
      test('a load that fails $how raises nothing until it is taken, then '
          'fails its taker with the same error and stack trace', () async {
        final unhandled = <Object>[];
        final loading = _guarded(() => StartedCatalogLoad(loader), unhandled);
        await _drain();
        expect(unhandled, isEmpty, reason: 'nothing reported before the take');
        final taken = loading.take()!;
        await _drain();
        expect(unhandled, isEmpty, reason: 'taking alone awaits nothing');
        Object? caught;
        StackTrace? caughtStack;
        try {
          await taken();
        } on Object catch (error, trace) {
          (caught, caughtStack) = (error, trace);
        }
        expect(caught, same(_failure));
        expect(caughtStack.toString(), stack.toString());
        await _drain();
        expect(unhandled, isEmpty);
      });

      test('a load that fails $how and is never taken raises nothing at '
          'all', () async {
        final unhandled = <Object>[];
        _guarded(() => StartedCatalogLoad(loader), unhandled);
        await _drain();
        expect(unhandled, isEmpty);
      });
    }

    test('a load still running fails later, untaken or taken, and nothing '
        'is reported', () async {
      final unhandled = <Object>[];
      final (untaken, untakenPending) = _guarded(() {
        final pending = Completer<CatalogInput>();
        return (StartedCatalogLoad(() => pending.future), pending);
      }, unhandled);
      final (taken, takenPending) = _guarded(() {
        final pending = Completer<CatalogInput>();
        return (StartedCatalogLoad(() => pending.future), pending);
      }, unhandled);
      final claimed = taken.take()!;
      untakenPending.completeError(_failure);
      takenPending.completeError(_failure);
      await _drain();
      expect(unhandled, isEmpty);
      await expectLater(claimed(), throwsA(same(_failure)));
      expect(untaken.take(), isNotNull);
      expect(unhandled, isEmpty);
    });
  });

  group('runtime open', () {
    var fresh = 0;
    Future<CatalogInput> freshLoad() async {
      fresh++;
      return CatalogInput(bundle: freshBundle);
    }

    setUp(() => fresh = 0);

    /// A disposable case root holding an existing synthetic profile.
    Future<Directory> existingProfile() async {
      final temp = await Directory.systemTemp.createTemp(
        'alkion-started-catalog-',
      );
      final store = await proof.openStore(temp);
      await store.close();
      return temp;
    }

    /// Closes every presented runtime and deletes [temp]. Each path in
    /// [locked] gets its modes back first, so a test that failed while a
    /// directory was locked reports only its own failure.
    Future<void> closeAll(
      WidgetTester tester,
      Directory? temp,
      List<Widget> presented, {
      List<String> locked = const [],
    }) {
      for (final path in locked) {
        Process.runSync('chmod', ['700', path]);
      }
      return tester.runAsync(() async {
        for (final app in presented.whereType<AlkionApp>()) {
          await app.runtime.close();
        }
        await temp?.delete(recursive: true);
      });
    }

    testWidgets('the first open waits for the load started before it, shows '
        'the loading mark meanwhile, and a restore relaunch loads afresh', (
      tester,
    ) async {
      final presented = <Widget>[];
      Directory? temp;
      try {
        await tester.runAsync(() async {
          temp = await existingProfile();
          final unhandled = <Object>[];
          var startedCalls = 0;
          final (loading, pending) = _guarded(() {
            final pending = Completer<CatalogInput>();
            return (
              StartedCatalogLoad(() {
                startedCalls++;
                return pending.future;
              }),
              pending,
            );
          }, unhandled);
          expect(startedCalls, 1, reason: 'started before the store opens');
          final launched = launchAlkion(
            proof.supportRootOf(temp!),
            present: presented.add,
            catalogLoader: freshLoad,
            startedCatalog: loading,
          );
          await _until(() => presented.isNotEmpty);
          // The store, settings and the mark are done while the load runs.
          expect(presented, [isA<CatalogLoadingApp>()]);
          pending.complete(CatalogInput(bundle: startedBundle));
          await launched;
          expect(presented, [isA<CatalogLoadingApp>(), isA<AlkionApp>()]);
          final first = presented.last as AlkionApp;
          expect(
            identical(first.runtime.catalog!.bundle, startedBundle),
            isTrue,
          );
          expect(first.revealCatalog, isTrue);
          expect(fresh, 0);
          expect(startedCalls, 1);
          expect(loading.take(), isNull);

          // Restore closes the runtime, then relaunches through its host.
          await first.runtime.close();
          await (first.recovery! as RuntimeRecoveryHost).relaunch();
          expect(fresh, 1, reason: 'the relaunch loads afresh');
          final second = presented.last as AlkionApp;
          expect(
            identical(second.runtime.catalog!.bundle, freshBundle),
            isTrue,
          );
          expect(unhandled, isEmpty);
        });
      } finally {
        await closeAll(tester, temp, presented);
      }
    });

    for (final outcome in ['succeeded', 'failed', 'is still running']) {
      testWidgets('a store open that fails while the started load $outcome '
          'shows the store failure, reports nothing else, and Try again '
          'loads afresh', (tester) async {
        final presented = <Widget>[];
        Directory? temp;
        try {
          await tester.runAsync(() async {
            temp = await Directory.systemTemp.createTemp(
              'alkion-started-catalog-store-',
            );
            // Holding the profile's store makes the runtime's own open fail.
            final held = await proof.openStore(temp!);
            final unhandled = <Object>[];
            final (loading, pending) = _guarded(() {
              final pending = Completer<CatalogInput>();
              return (StartedCatalogLoad(() => pending.future), pending);
            }, unhandled);
            if (outcome == 'succeeded') {
              pending.complete(CatalogInput(bundle: startedBundle));
            } else if (outcome == 'failed') {
              pending.completeError(_failure);
            }
            await _drain();
            await launchAlkion(
              proof.supportRootOf(temp!),
              present: presented.add,
              catalogLoader: freshLoad,
              startedCatalog: loading,
            );
            expect(presented, [isA<AlkionPreflightApp>()]);
            final failed = presented.single as AlkionPreflightApp;
            expect(
              failed.error,
              isA<StoreException>().having(
                (e) => e.category,
                'category',
                'profile_in_use',
              ),
            );
            if (outcome == 'is still running') pending.completeError(_failure);
            await _drain();
            expect(unhandled, isEmpty);
            expect(fresh, 0);

            await held.close();
            await failed.relaunch!();
            expect(presented, [
              isA<AlkionPreflightApp>(),
              isA<CatalogLoadingApp>(),
              isA<AlkionApp>(),
            ]);
            expect(fresh, 1, reason: 'the second open loads afresh');
            final runtime = (presented.last as AlkionApp).runtime;
            expect(identical(runtime.catalog!.bundle, freshBundle), isTrue);
            expect(unhandled, isEmpty);
          });
        } finally {
          await closeAll(tester, temp, presented);
        }
      });
    }

    testWidgets('a started load that throws fails the first open where an '
        'injected loader that throws does, and Try again loads afresh', (
      tester,
    ) async {
      final presented = <Widget>[], injected = <Widget>[];
      Directory? temp;
      try {
        await tester.runAsync(() async {
          temp = await existingProfile();
          final root = proof.supportRootOf(temp!);
          await launchAlkion(
            root,
            present: injected.add,
            catalogLoader: () async => throw _failure,
          );
          final unhandled = <Object>[];
          final loading = _guarded(
            () => StartedCatalogLoad(() async {
              await Future<void>.delayed(Duration.zero);
              throw _failure;
            }),
            unhandled,
          );
          await _drain();
          expect(unhandled, isEmpty);
          await launchAlkion(
            root,
            present: presented.add,
            catalogLoader: freshLoad,
            startedCatalog: loading,
          );
          for (final screens in [injected, presented]) {
            expect(screens, [
              isA<CatalogLoadingApp>(),
              isA<AlkionPreflightApp>(),
            ]);
            expect((screens.last as AlkionPreflightApp).error, same(_failure));
          }
          expect(fresh, 0);

          await (presented.last as AlkionPreflightApp).relaunch!();
          expect(fresh, 1);
          expect(presented.last, isA<AlkionApp>());
          expect(unhandled, isEmpty);
        });
      } finally {
        await closeAll(tester, temp, presented);
      }
    });

    testWidgets('the first open gets the catalog the reader accepts and none '
        'for a bundle it refuses', (tester) async {
      final presented = <Widget>[];
      Directory? temp;
      try {
        await tester.runAsync(() async {
          temp = await existingProfile();
          final root = proof.supportRootOf(temp!);
          final committed = _committedFiles();
          final changed = {
            ...committed,
            'muscles.json': [...committed['muscles.json']!]..[10] ^= 1,
          };
          for (final files in [committed, changed]) {
            final loading = StartedCatalogLoad(
              () => loadBundledCatalog(
                approval: approvedPublicCatalog,
                readFiles: () async => files,
              ),
            );
            await launchAlkion(
              root,
              present: presented.add,
              catalogLoader: freshLoad,
              startedCatalog: loading,
            );
            final app = presented.last as AlkionApp;
            await app.runtime.close();
          }
        });
        expect(presented, [
          isA<CatalogLoadingApp>(),
          isA<AlkionApp>(),
          isA<CatalogLoadingApp>(),
          isA<AlkionApp>(),
        ]);
        final accepted = presented[1] as AlkionApp,
            refused = presented[3] as AlkionApp;
        expect(
          catalogFingerprint(accepted.runtime.catalog!.bundle),
          catalogFingerprint(startedBundle),
        );
        expect(refused.runtime.catalog, isNull);
        expect(refused.revealCatalog, isFalse);
        expect(fresh, 0);
      } finally {
        await closeAll(tester, temp, presented);
      }
    });

    testWidgets('a launch that fails before any runtime open leaves the '
        'started load untaken, and Try again loads afresh without it', (
      tester,
    ) async {
      final presented = <Widget>[];
      final locked = <String>[];
      Directory? temp;
      try {
        await tester.runAsync(() async {
          temp = await existingProfile();
          if (_ignoresFileModes(temp!)) {
            markTestSkipped('the test process can read a mode-000 file');
            return;
          }
          final root = proof.supportRootOf(temp!);
          // An unreadable support root fails the launch before it reaches
          // a runtime open.
          locked.add(root.path);
          Process.runSync('chmod', ['000', root.path]);
          final loading = StartedCatalogLoad(
            () async => CatalogInput(bundle: startedBundle),
          );
          await launchAlkion(
            root,
            present: presented.add,
            catalogLoader: freshLoad,
            startedCatalog: loading,
          );
          expect(presented, [isA<AlkionPreflightApp>()]);
          final failed = presented.single as AlkionPreflightApp;
          expect(failed.error, isA<FileSystemException>());

          Process.runSync('chmod', ['700', root.path]);
          await failed.relaunch!();
          expect(presented, [
            isA<AlkionPreflightApp>(),
            isA<CatalogLoadingApp>(),
            isA<AlkionApp>(),
          ]);
          expect(fresh, 1, reason: 'Try again loads afresh');
          final runtime = (presented.last as AlkionApp).runtime;
          expect(identical(runtime.catalog!.bundle, freshBundle), isTrue);
          expect(
            loading.take(),
            isNotNull,
            reason: 'Try again never received the started load',
          );
        });
      } finally {
        await closeAll(tester, temp, presented, locked: locked);
      }
    });

    testWidgets('a first-start local choice whose open fails before the '
        'catalog claims the started load; the retried choice loads afresh', (
      tester,
    ) async {
      final presented = <Widget>[];
      final locked = <String>[];
      Directory? temp;
      try {
        await tester.runAsync(() async {
          temp = await Directory.systemTemp.createTemp(
            'alkion-started-catalog-retry-',
          );
          if (_ignoresFileModes(temp!)) {
            markTestSkipped('the test process can write a mode-555 directory');
            return;
          }
          final loading = StartedCatalogLoad(
            () async => CatalogInput(bundle: startedBundle),
          );
          await launchAlkion(
            Directory('${temp!.path}/${AlkionIdentity.applicationId}'),
            present: presented.add,
            catalogLoader: freshLoad,
            startedCatalog: loading,
          );
          expect(presented, [isA<AlkionFirstStartApp>()]);
          final firstStart = presented.single as AlkionFirstStartApp;
          // The runtime open cannot create the profile, so it fails before
          // the catalog and first start keeps its inline error.
          locked.add(temp!.path);
          Process.runSync('chmod', ['555', temp!.path]);
          await expectLater(
            firstStart.startLocal(),
            throwsA(isA<FileSystemException>()),
          );
          expect(presented, hasLength(1));
          expect(fresh, 0);

          Process.runSync('chmod', ['700', temp!.path]);
          await firstStart.startLocal();
          expect(presented, [
            isA<AlkionFirstStartApp>(),
            isA<CatalogLoadingApp>(),
            isA<AlkionApp>(),
          ]);
          expect(fresh, 1, reason: 'the second open loads afresh');
          final runtime = (presented.last as AlkionApp).runtime;
          expect(identical(runtime.catalog!.bundle, freshBundle), isTrue);
          expect(loading.take(), isNull, reason: 'the failed open claimed it');
        });
      } finally {
        await closeAll(tester, temp, presented, locked: locked);
      }
    });

    testWidgets('a first start that never reaches the catalog reports nothing '
        'from a failed started load; its local choice takes a started load', (
      tester,
    ) async {
      final presented = <Widget>[], unused = <Widget>[];
      Directory? temp;
      try {
        await tester.runAsync(() async {
          temp = await Directory.systemTemp.createTemp(
            'alkion-started-catalog-first-',
          );
          final unhandled = <Object>[];
          final failing = _guarded(
            () => StartedCatalogLoad(() async {
              await Future<void>.delayed(Duration.zero);
              throw _failure;
            }),
            unhandled,
          );
          await launchAlkion(
            Directory('${temp!.path}/unused/${AlkionIdentity.applicationId}'),
            present: unused.add,
            catalogLoader: freshLoad,
            startedCatalog: failing,
          );
          await _drain();
          expect(unused, [isA<AlkionFirstStartApp>()]);
          expect(unhandled, isEmpty);

          final loading = StartedCatalogLoad(
            () async => CatalogInput(bundle: startedBundle),
          );
          await launchAlkion(
            Directory('${temp!.path}/${AlkionIdentity.applicationId}'),
            present: presented.add,
            catalogLoader: freshLoad,
            startedCatalog: loading,
          );
          expect(presented, [isA<AlkionFirstStartApp>()]);
          await (presented.single as AlkionFirstStartApp).startLocal();
          expect(presented, [
            isA<AlkionFirstStartApp>(),
            isA<CatalogLoadingApp>(),
            isA<AlkionApp>(),
          ]);
          final runtime = (presented.last as AlkionApp).runtime;
          expect(identical(runtime.catalog!.bundle, startedBundle), isTrue);
          expect(fresh, 0);
          expect(unhandled, isEmpty);
        });
      } finally {
        await closeAll(tester, temp, presented);
      }
    });
  });

  test('startAlkion hands the started load to its first launch only; Try '
      'again launches without it', () async {
    final presented = <Widget>[];
    final seen = <StartedCatalogLoad?>[];
    final loading = StartedCatalogLoad(
      () async => CatalogInput(bundle: startedBundle),
    );
    await startAlkion(
      supportRoot: () async => Directory('/nonexistent-synthetic-root'),
      launch: (root, catalog) async {
        seen.add(catalog);
        if (seen.length == 1) throw const StoreException('identity_mismatch');
      },
      present: presented.add,
      startedCatalog: loading,
    );
    expect(presented.single, isA<AlkionPreflightApp>());
    await (presented.single as AlkionPreflightApp).relaunch!();
    expect(seen, [same(loading), isNull]);
    expect(presented, hasLength(1), reason: 'the retried launch succeeded');
  });

  testWidgets('startAlkion\'s own launch passes the started load to the '
      'first runtime open', (tester) async {
    Directory? temp;
    try {
      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp(
          'alkion-started-catalog-start-',
        );
        // Holding the store fails the runtime open right after it claims
        // the load, so the launch ends on its failure screen.
        final held = await proof.openStore(temp!);
        final loading = StartedCatalogLoad(
          () async => CatalogInput(bundle: startedBundle),
        );
        try {
          await startAlkion(
            supportRoot: () async => proof.supportRootOf(temp!),
            startedCatalog: loading,
          );
        } finally {
          await held.close();
        }
        expect(loading.take(), isNull, reason: 'the first open claimed it');
      });
      await tester.pump();
      expect(find.byType(AlkionPreflightApp), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async => temp?.delete(recursive: true));
    }
  });

  // main() and the first-start choices that follow a confirmed sign-in
  // (Continue offline, confirm the connection) cannot be driven from a host
  // test: main() presents through runApp after the platform identity check,
  // and those choices need a profile created by a real sign-in. Their
  // wiring is pinned in the source instead.
  test('main() starts the load and every runtime open of a launch is handed '
      'it; the relaunch is not', () {
    final source = File('lib/main.dart').readAsStringSync();
    String region(String start, String end) {
      final from = source.indexOf(start);
      final to = source.indexOf(end, from);
      expect(from, greaterThanOrEqualTo(0), reason: start);
      expect(to, greaterThan(from), reason: end);
      return source.substring(from, to).replaceAll(RegExp(r'\s'), '');
    }

    final mainBody = region('Future<void> main() async {', '\n}\n');
    expect(
      mainBody,
      contains(
        '=StartedCatalogLoad(timeStartedCatalogLoadIfEnabled('
        '_loadApprovedCatalog),);',
      ),
    );
    expect(mainBody, contains('startAlkion(startedCatalog:'));

    final launch = region(
      'Future<void> launchAlkion(',
      'Future<void> _presentLaunchFailure(',
    );
    final relaunch = launch.substring(
      launch.indexOf('Future<void>relaunch()=>'),
      launch.indexOf(';', launch.indexOf('Future<void>relaunch()=>')),
    );
    expect(relaunch, isNot(contains('startedCatalog')));
    final opens = RegExp(
      r'_launchAlkionRuntime\(([^;]*)\);',
    ).allMatches(launch);
    expect(
      [
        for (final open in opens)
          open.group(1)!.contains('startedCatalog:startedCatalog,'),
      ],
      [true, true, true, true],
      reason:
          'Continue offline, confirm the connection, Start local and '
          'the direct open',
    );
  });
}
