import 'dart:io';
import 'dart:isolate';

import 'package:alkion/export/exclusive_publish.dart';
import 'package:alkion/identity/directory_durability.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher directoryFailure(String path) => isA<FileSystemException>()
    .having(
      (error) => error.message,
      'message',
      'Directory fsync failed; state preserved',
    )
    .having((error) => error.path, 'path', path);

void main() {
  group(
    'native directory durability',
    () {
      late Directory temporary;
      setUp(() async {
        temporary = await Directory.systemTemp.createTemp(
          'alkion-directory-durability-',
        );
      });
      tearDown(() => temporary.delete(recursive: true));

      test(
        'flushes an existing UTF-8 directory without modifying its entries',
        () async {
          final directory = await Directory(
            '${temporary.path}/dati-è',
          ).create();
          final file = await File(
            '${directory.path}/sentinel',
          ).writeAsBytes([0, 255, 3]);
          await Directory('${directory.path}/nested').create();
          flushDirectory(directory.path);
          expect(await file.readAsBytes(), [0, 255, 3]);
          expect((await directory.list().toList()).length, 2);
        },
      );

      test(
        'missing and regular-file paths fail without creating or changing bytes',
        () async {
          final missing = '${temporary.path}/missing/child';
          expect(
            () => flushDirectory(missing),
            throwsA(directoryFailure(missing)),
          );
          expect(
            await Directory('${temporary.path}/missing').exists(),
            isFalse,
          );
          final file = await File(
            '${temporary.path}/sentinel',
          ).writeAsBytes([4, 0, 255]);
          expect(
            () => flushDirectory(file.path),
            throwsA(directoryFailure(file.path)),
          );
          expect(await file.readAsBytes(), [4, 0, 255]);
          expect((await temporary.list().toList()).length, 1);
        },
      );

      test(
        'directory symlinks retain native follow behavior; other links fail intact',
        () async {
          // Profile/root validation rejects untrusted links before this primitive.
          // The primitive preserves open(O_DIRECTORY)'s existing follow behavior.
          final directory = await Directory(
            '${temporary.path}/target',
          ).create();
          final directoryLink = await Link(
            '${temporary.path}/directory-link',
          ).create(directory.path);
          flushDirectory(directoryLink.path);
          expect(await directoryLink.target(), directory.path);
          expect(await directory.list().isEmpty, isTrue);

          final file = await File(
            '${temporary.path}/sentinel',
          ).writeAsBytes([7, 255]);
          final fileLink = await Link(
            '${temporary.path}/file-link',
          ).create(file.path);
          final missingTarget = '${temporary.path}/absent';
          final brokenLink = await Link(
            '${temporary.path}/broken-link',
          ).create(missingTarget);
          for (final link in [fileLink, brokenLink]) {
            expect(
              () => flushDirectory(link.path),
              throwsA(directoryFailure(link.path)),
            );
            expect(
              await FileSystemEntity.type(link.path, followLinks: false),
              FileSystemEntityType.link,
            );
          }
          expect(await file.readAsBytes(), [7, 255]);
          expect(
            await FileSystemEntity.type(missingTarget, followLinks: false),
            FileSystemEntityType.notFound,
          );
        },
      );

      test(
        'an actual unsupported directory fsync preserves its failure',
        () {
          // procfs permits opendir/dirfd but refuses fsync. This exercises the
          // production post-open failure rather than a replacement/mock syscall.
          expect(
            () => flushDirectory('/proc/self'),
            throwsA(directoryFailure('/proc/self')),
          );
        },
        skip: !Platform.isLinux,
      );

      test(
        'repeated success, open failure and fsync failure do not leak descriptors',
        () async {
          int descriptors() => Directory('/proc/self/fd').listSync().length;
          final file = await File(
            '${temporary.path}/sentinel',
          ).writeAsBytes([8, 0]);
          void exercise() {
            flushDirectory(temporary.path);
            expect(
              () => flushDirectory(file.path),
              throwsA(directoryFailure(file.path)),
            );
            expect(
              () => flushDirectory('/proc/self'),
              throwsA(directoryFailure('/proc/self')),
            );
          }

          exercise();
          final before = descriptors();
          for (var i = 0; i < 128; i++) {
            exercise();
          }
          expect(descriptors(), lessThanOrEqualTo(before));
          expect(await file.readAsBytes(), [8, 0]);
        },
        skip: !Platform.isLinux,
      );
      test(
        'a file and a folder accept F_FULLFSYNC itself, without the fallback',
        () async {
          final file = await File(
            '${temporary.path}/dati-è',
          ).writeAsBytes([0, 255, 3], flush: true);
          flushFile(file.path, fallback: false);
          flushDirectory(temporary.path, fallback: false);
          expect(await file.readAsBytes(), [0, 255, 3]);
        },
        skip: !Platform.isMacOS,
      );

      test('only Apple systems flush a file again', () async {
        final missing = '${temporary.path}/missing';
        if (Platform.isMacOS) {
          expect(
            () => flushFile(missing),
            throwsA(
              isA<FileSystemException>().having((e) => e.path, 'path', missing),
            ),
          );
        } else {
          flushFile(missing); // Not even opened.
        }
        expect(await temporary.list().isEmpty, isTrue);
      });

      test('publishing flushes the new file before it gets its name', () async {
        final missing = '${temporary.path}/missing';
        final target = '${temporary.path}/target';
        // The flush meets the missing file first; without it the rename would,
        // and that names the target.
        expect(
          () => publishExclusive(missing, target),
          throwsA(
            isA<FileSystemException>().having(
              (e) => e.path,
              'path',
              Platform.isMacOS ? missing : target,
            ),
          ),
        );
        final source = File(
          'lib/export/exclusive_publish.dart',
        ).readAsStringSync();
        final flush = source.indexOf('  flushFile(from);');
        expect(flush, isNonNegative);
        expect(flush, lessThan(source.indexOf('publish(source, target);')));
      });

      test('every new file is fully flushed before its rename', () {
        final bare = [
          for (final file in Directory('lib').listSync(recursive: true))
            if (file is File && file.path.endsWith('.dart'))
              for (final call in RegExp(
                r'(flushFile\((\w+)\.path\);\s+await \2)?\.rename(Sync)?\(',
              ).allMatches(file.readAsStringSync()))
                if (call[1] == null) file.path,
        ];
        expect(
          bare,
          unorderedEquals([
            // These move whole folders and write nothing.
            'lib/identity/entry_journal.dart',
            'lib/recovery/profile_move_aside.dart',
            'lib/recovery/profile_move_aside.dart',
            // One tap on a workout notification, which only Android has.
            'lib/session/notification_journal.dart',
          ]),
        );
      });

      test(
        'a second owner is refused until the first closes; the lock file is private',
        () async {
          final path = '${temporary.path}/owner.lock';
          final owner = ProfileOwnership.acquire(path);
          addTearDown(owner.close);
          expect(File(path).statSync().mode & 0x1ff, 0x180); // 0600.
          expect(
            () => ProfileOwnership.acquire(path),
            throwsA(isA<FileSystemException>()),
          );
          await Isolate.run(() {
            try {
              ProfileOwnership.acquire(path).close();
            } on FileSystemException {
              return;
            }
            throw StateError('A second isolate became the owner');
          });
          owner.close();
          ProfileOwnership.acquire(path).close();
        },
      );
    },
    skip: !Platform.isLinux && !Platform.isAndroid && !Platform.isMacOS,
  );
}
