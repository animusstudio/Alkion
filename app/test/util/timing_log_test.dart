import 'dart:async';
import 'dart:io';

import 'package:alkion/catalog/catalog_loader.dart';
import 'package:alkion/util/timing_log.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

/// A frame whose vsync starts at [vsyncMs] and whose build and raster take
/// [buildMs] and [rasterMs].
/// [number] is the engine's frame number.
FrameTiming frame(
  num vsyncMs, {
  num buildMs = 1,
  num rasterMs = 1,
  int number = -1,
}) {
  final vsync = (vsyncMs * 1000).round();
  final buildFinish = vsync + (buildMs * 1000).round();
  final rasterFinish = buildFinish + (rasterMs * 1000).round();
  return FrameTiming(
    vsyncStart: vsync,
    buildStart: vsync,
    buildFinish: buildFinish,
    rasterStart: buildFinish,
    rasterFinish: rasterFinish,
    rasterFinishWallTime: rasterFinish,
    frameNumber: number,
  );
}

void main() {
  group('flag off', () {
    test('the timing flag is off without the define', () {
      expect(timingLogEnabled, isFalse);
      expect(OpenPhases.startIfEnabled(), isNull);
    });

    test('the started catalog load is passed on untimed', () {
      Future<CatalogInput> load() async => const CatalogInput();
      expect(identical(timeStartedCatalogLoadIfEnabled(load), load), isTrue);
    });

    test('no timings callback is registered and nothing is logged', () {
      final registered = <TimingsCallback>[], lines = <String>[];
      expect(
        installFrameTimingLog(register: registered.add, sink: lines.add),
        isFalse,
      );
      expect(registered, isEmpty);
      expect(lines, isEmpty);
    });

    testWidgets('the startup hooks print nothing and schedule no frame', (
      tester,
    ) async {
      final printed = <String>[];
      await runZoned(
        () async {
          markTimingMain();
          logShellFirstFrame();
          markTimingNavigation('tab-history');
          // A control: a post-frame print in this zone is captured.
          tester.binding.addPostFrameCallback(
            // ignore: avoid_print
            (_) => print('control'),
          );
          tester.binding.scheduleFrame();
          await tester.pump();
        },
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => printed.add(line),
        ),
      );
      expect(printed, ['control']);
    });

    test('every navigation mark in lib/ is behind the timing flag', () {
      final sites = <String>[];
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        if (file.path.endsWith('timing_log.dart')) continue;
        final source = file.readAsStringSync();
        for (final call in 'markTimingNavigation('.allMatches(source)) {
          sites.add(file.path);
          final before = source.substring(
            call.start < 120 ? 0 : call.start - 120,
            call.start,
          );
          expect(
            before,
            contains('if (timingLogEnabled'),
            reason: '${file.path} marks a navigation outside the flag',
          );
        }
      }
      // The tab, the section, the backup page and the workout route.
      expect(sites, hasLength(4));
    });
  });

  group('navigation frames', () {
    test('logs each frame after the mark for half a second, with its index, '
        'build, raster and vsync gap', () {
      var current = 10;
      final lines = <String>[];
      final frames = NavigationFrames(lines.add, currentFrame: () => current);
      frames.add([frame(0, number: 9), frame(8.3, number: 10)]);
      frames.mark('tab-history');
      current = 12;
      frames.add([
        frame(100, buildMs: 4.25, rasterMs: 12, number: 11),
        frame(108.3, rasterMs: 9.1, number: 12),
        // A dropped vsync: the next frame starts two intervals later.
        frame(125, rasterMs: 7, number: 13),
      ]);
      frames.add([
        frame(599.9, number: 14),
        frame(600, number: 15),
        frame(700, number: 16),
      ]);
      expect(lines, [
        'alkion-timing frame to=tab-history i=0 build=4.3ms raster=12.0ms '
            'vsync-gap=91.7ms',
        'alkion-timing frame to=tab-history i=1 build=1.0ms raster=9.1ms '
            'vsync-gap=8.3ms',
        'alkion-timing frame to=tab-history i=2 build=1.0ms raster=7.0ms '
            'vsync-gap=16.7ms',
        'alkion-timing frame to=tab-history i=3 build=1.0ms raster=1.0ms '
            'vsync-gap=474.9ms',
      ]);
    });

    test('nothing is logged without a mark, and the first frame seen has no '
        'gap', () {
      final lines = <String>[];
      final frames = NavigationFrames(lines.add, currentFrame: () => 0);
      frames.add([frame(0, number: 1), frame(8, number: 2)]);
      expect(lines, isEmpty);
      final fresh = NavigationFrames(lines.add, currentFrame: () => 4);
      fresh.mark('page-backup');
      fresh.add([frame(50, number: 5)]);
      expect(lines, [
        'alkion-timing frame to=page-backup i=0 build=1.0ms raster=1.0ms '
            'vsync-gap=-',
      ]);
    });

    test('a newer mark takes the frames begun after it, also from a batch '
        'that arrives later; the older mark keeps its own', () {
      var current = 1;
      final lines = <String>[];
      final frames = NavigationFrames(lines.add, currentFrame: () => current);
      frames.mark('tab-progress');
      current = 3;
      frames.mark('section-muscles');
      frames.add([
        frame(0, number: 2),
        frame(8, number: 3),
        frame(16, number: 4),
        frame(24, number: 5),
      ]);
      expect(lines.map((l) => l.split(' build').first), [
        'alkion-timing frame to=tab-progress i=0',
        'alkion-timing frame to=tab-progress i=1',
        'alkion-timing frame to=section-muscles i=0',
        'alkion-timing frame to=section-muscles i=1',
      ]);
    });

    testWidgets('the installed callback logs the frames of a mark beside the '
        'summary', (tester) async {
      final registered = <TimingsCallback>[], lines = <String>[];
      var current = 20;
      installFrameTimingLog(
        enabled: true,
        register: registered.add,
        sink: lines.add,
        currentFrame: () => current,
      );
      markTimingNavigation('workout-open', enabled: true);
      // The default is the timing flag, off here: no mark.
      current = 21;
      markTimingNavigation('tab-plan');
      registered.single([frame(0, number: 21), frame(8, number: 22)]);
      expect(lines, [
        startsWith('alkion-timing frame to=workout-open i=0 '),
        startsWith('alkion-timing frame to=workout-open i=1 '),
      ]);
      await tester.pump(const Duration(seconds: 2));
      expect(lines, hasLength(3));
      expect(lines.last, startsWith('alkion-timing frames n=2 '));
    });
  });

  group('open phases', () {
    test('logs total, each phase and the rest in one stable line', () {
      var now = 0;
      final lines = <String>[];
      final phases = OpenPhases(nowMicros: () => now, sink: lines.add);
      now = 1000;
      phases.begin();
      now = 301400;
      phases.end(OpenPhase.store);
      now = 310000;
      phases.begin();
      now = 712000;
      phases.end(OpenPhase.catalog);
      phases.begin();
      now = 773050;
      phases.end(OpenPhase.catalogState);
      now = 820000;
      final line = phases.finish();
      expect(
        line,
        'alkion-timing open total=820.0ms store=300.4ms catalog=402.0ms '
        'catalog-state=61.0ms rest=56.5ms',
      );
      expect(lines, [line]);
    });

    test('a phase that did not run logs zero and end without begin is '
        'ignored', () {
      var now = 0;
      final phases = OpenPhases(nowMicros: () => now, sink: (_) {});
      phases.end(OpenPhase.catalog);
      phases.begin();
      now = 2000;
      phases.end(OpenPhase.store);
      now = 5000;
      expect(
        phases.finish(),
        'alkion-timing open total=5.0ms store=2.0ms catalog=0.0ms '
        'catalog-state=0.0ms rest=3.0ms',
      );
    });

    test('the shell first-frame line', () {
      expect(
        shellFirstFrameLine(sinceMainMicros: 1834250, afterOpenMicros: 95300),
        'alkion-timing shell-first-frame since-main=1834.3ms '
        'after-open=95.3ms',
      );
      expect(
        shellFirstFrameLine(sinceMainMicros: 1200),
        'alkion-timing shell-first-frame since-main=1.2ms',
      );
    });
  });

  group('started catalog load', () {
    test('logs its own duration under its own name when it ends; the result '
        'passes through', () async {
      var now = 1000;
      final lines = <String>[];
      final pending = Completer<CatalogInput>();
      const input = CatalogInput(unavailable: true);
      final load = timedStartedCatalogLoad(
        () => pending.future,
        nowMicros: () => now,
        sink: lines.add,
      )();
      await Future<void>.delayed(Duration.zero);
      expect(lines, isEmpty, reason: 'nothing before the load ends');
      now = 319250;
      pending.complete(input);
      expect(await load, same(input));
      expect(lines, ['alkion-timing started-catalog-load duration=318.3ms']);
    });

    test('a load that fails logs its duration and nothing of the failure; the '
        'error and stack trace pass through', () async {
      var now = 0;
      final lines = <String>[];
      final failure = StateError('synthetic failure detail');
      final stack = StackTrace.current;
      final load = timedStartedCatalogLoad<CatalogInput>(
        () async {
          now = 2500;
          Error.throwWithStackTrace(failure, stack);
        },
        nowMicros: () => now,
        sink: lines.add,
      );
      Object? caught;
      StackTrace? caughtStack;
      try {
        await load();
      } on Object catch (error, trace) {
        (caught, caughtStack) = (error, trace);
      }
      expect(caught, same(failure));
      expect(caughtStack.toString(), stack.toString());
      expect(lines, ['alkion-timing started-catalog-load duration=2.5ms']);
    });

    for (final fails in [false, true]) {
      test('a started load nobody takes still logs its duration '
          '(fails: $fails)', () async {
        final lines = <String>[], unhandled = <Object>[];
        var now = 0;
        runZonedGuarded(
          () => StartedCatalogLoad(
            timedStartedCatalogLoad(
              () async {
                await Future<void>.delayed(Duration.zero);
                now = 40000;
                if (fails) throw StateError('synthetic failure detail');
                return const CatalogInput(unavailable: true);
              },
              nowMicros: () => now,
              sink: lines.add,
            ),
          ),
          (error, _) => unhandled.add(error),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(lines, ['alkion-timing started-catalog-load duration=40.0ms']);
        expect(unhandled, isEmpty);
      });
    }
  });

  group('frame summary', () {
    test('worst, nearest-rank 90th percentile and missed-frame counts', () {
      // Builds 1..10 ms, raster 10..1 ms; frame 10 rasters in 17 ms.
      final frames = [
        for (var i = 1; i <= 10; i++)
          frame(i * 8, buildMs: i, rasterMs: i == 10 ? 17 : 11 - i),
      ];
      final window = FrameWindow.of(frames);
      expect(window.count, 10);
      expect(window.buildWorst, 10000);
      expect(window.buildP90, 9000);
      expect(window.rasterWorst, 17000);
      expect(window.rasterP90, 10000);
      // Over 8.3 ms in build or raster: builds 9, 10 and rasters 10, 9
      // (frames 1, 2), so frames 1, 2, 9, 10. Over 16.6 ms: frame 10.
      expect(window.over8, 4);
      expect(window.over16, 1);
      expect(
        window.line,
        'alkion-timing frames n=10 build-worst=10.0ms build-p90=9.0ms '
        'raster-worst=17.0ms raster-p90=10.0ms over-8.3ms=4 over-16.6ms=1',
      );
    });

    test('percentile of small and empty sets', () {
      expect(FrameWindow.percentile90(const []), 0);
      expect(FrameWindow.percentile90(const [5]), 5);
      expect(FrameWindow.percentile90(const [3, 1]), 3);
      expect(FrameWindow.percentile90([for (var i = 1; i <= 20; i++) i]), 18);
      expect(FrameWindow.percentile90([for (var i = 1; i <= 11; i++) i]), 10);
    });

    test('a frame at exactly the limit is not counted as over it', () {
      final window = FrameWindow.of([
        frame(0, buildMs: 8.3, rasterMs: 8.3),
        frame(10, buildMs: 8.301, rasterMs: 1),
        frame(20, buildMs: 1, rasterMs: 16.6),
        frame(40, buildMs: 16.601, rasterMs: 1),
      ]);
      expect(window.over8, 3);
      expect(window.over16, 1);
    });

    test('frames are grouped into one-second windows and idle seconds yield '
        'nothing', () {
      final windows = <FrameWindow>[];
      final grouping = FrameWindows(windows.add);
      grouping.add([frame(0), frame(500)]);
      grouping.add([frame(999.999), frame(1000)]);
      // Three idle seconds, then two frames.
      grouping.add([frame(4200), frame(4300)]);
      expect(windows.map((w) => w.count), [3, 1]);
      grouping.flush();
      expect(windows.map((w) => w.count), [3, 1, 2]);
      grouping.flush();
      expect(windows, hasLength(3));
    });

    testWidgets('the installed callback logs each window, the last after the '
        'idle delay', (tester) async {
      final registered = <TimingsCallback>[], lines = <String>[];
      expect(
        installFrameTimingLog(
          enabled: true,
          register: registered.add,
          sink: lines.add,
        ),
        isTrue,
      );
      expect(registered, hasLength(1));
      registered.single([frame(0), frame(8)]);
      await tester.pump(const Duration(seconds: 1));
      registered.single([frame(900), frame(1100, rasterMs: 20)]);
      expect(lines, [startsWith('alkion-timing frames n=3 ')]);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(lines, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(lines, hasLength(2));
      expect(lines.last, endsWith('over-8.3ms=1 over-16.6ms=1'));
      expect(lines.last, startsWith('alkion-timing frames n=1 '));
      await tester.pump(const Duration(seconds: 10));
      expect(lines, hasLength(2));
    });
  });
}
