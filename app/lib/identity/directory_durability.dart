import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:meta/meta.dart';

import '../files/native_libc.dart';

/// Apple systems use F_FULLFSYNC, because fsync there leaves the bytes in the
/// drive's own cache; it also drains what was fsynced on that drive before. A
/// file system without it gets the plain fsync, unless [fallback] is false.
bool _flushDescriptor(
  DynamicLibrary libc,
  int descriptor, {
  required bool fallback,
}) {
  if (isApple) {
    final fcntl = libc
        .lookupFunction<
          Int32 Function(Int32, Int32, VarArgs<(Int64,)>),
          int Function(int, int, int)
        >('fcntl');
    if (fcntl(descriptor, 51, 0) != -1) return true; // F_FULLFSYNC.
    if (!fallback) return false;
  }
  final fsync = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'fsync',
  );
  return fsync(descriptor) == 0;
}

/// open(2). Its mode is a variable argument, see [isApple].
int Function(Pointer<Uint8>, int, int) _lookupOpen(DynamicLibrary libc) =>
    isApple
    ? libc.lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32, VarArgs<(Int32,)>),
        int Function(Pointer<Uint8>, int, int)
      >('open')
    : libc.lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32, Int32),
        int Function(Pointer<Uint8>, int, int)
      >('open');

/// Fully flushes a freshly written, closed file, just before it is renamed or
/// published to its real name. Dart's own flush is a plain fsync, which is
/// not enough on Apple systems only: this does nothing anywhere else.
void flushFile(String path, {@visibleForTesting bool fallback = true}) {
  if (!isApple) return;
  final libc = openLibc();
  final malloc = libc
      .lookupFunction<
        Pointer<Void> Function(IntPtr),
        Pointer<Void> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final open = _lookupOpen(libc);
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  final bytes = utf8.encode(path);
  final pointer = malloc(bytes.length + 1).cast<Uint8>();
  if (pointer.address == 0) {
    throw const FileSystemException('File allocation failed');
  }
  var descriptor = -1;
  try {
    pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
    descriptor = open(pointer, 0, 0); // O_RDONLY.
    if (descriptor < 0 ||
        !_flushDescriptor(libc, descriptor, fallback: fallback)) {
      throw FileSystemException('File fsync failed; state preserved', path);
    }
  } finally {
    if (descriptor >= 0) close(descriptor);
    free(pointer.cast<Void>());
  }
}

/// Bounded Linux/Android libc directory fsync. Linux is qualified in this phase;
/// availability on Android is not installed-device or power-loss qualification.
void flushDirectory(String path, {@visibleForTesting bool fallback = true}) {
  if (!hasNativeFileCalls) {
    throw UnsupportedError(
      'Directory durability is unsupported on this platform',
    );
  }
  final libc = openLibc();
  final malloc = libc
      .lookupFunction<
        Pointer<Void> Function(IntPtr),
        Pointer<Void> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final opendir = libc
      .lookupFunction<
        Pointer<Void> Function(Pointer<Uint8>),
        Pointer<Void> Function(Pointer<Uint8>)
      >('opendir');
  final dirfd = libc
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('dirfd');
  final closedir = libc
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('closedir');
  final bytes = utf8.encode(path);
  final pointer = malloc(bytes.length + 1).cast<Uint8>();
  if (pointer.address == 0) {
    throw const FileSystemException('Directory allocation failed');
  }
  Pointer<Void> directory = nullptr;
  try {
    pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
    // libc chooses its ABI's directory-only, noncreating open flags.
    directory = opendir(pointer);
    final descriptor = directory.address == 0 ? -1 : dirfd(directory);
    if (descriptor < 0 ||
        !_flushDescriptor(libc, descriptor, fallback: fallback)) {
      throw FileSystemException(
        'Directory fsync failed; state preserved',
        path,
      );
    }
  } finally {
    if (directory.address != 0) {
      closedir(directory);
    }
    free(pointer.cast<Void>());
  }
}

/// flock uses an open-file description, unlike process-scoped POSIX record
/// locks. Independent handles in another isolate of this process are refused.
final class ProfileOwnership {
  ProfileOwnership._(this._descriptor, this._close);
  final int _descriptor;
  final int Function(int) _close;
  bool _closed = false;
  static ProfileOwnership acquire(String path) {
    if (!hasNativeFileCalls) {
      throw UnsupportedError('Profile ownership is unsupported');
    }
    final libc = openLibc();
    final malloc = libc
        .lookupFunction<
          Pointer<Void> Function(IntPtr),
          Pointer<Void> Function(int)
        >('malloc');
    final free = libc
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    final open = _lookupOpen(libc);
    final flock = libc
        .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
          'flock',
        );
    final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
      'close',
    );
    final bytes = utf8.encode(path);
    final pointer = malloc(bytes.length + 1).cast<Uint8>();
    if (pointer.address == 0) {
      throw const FileSystemException('Ownership allocation failed');
    }
    var descriptor = -1;
    try {
      pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
      descriptor = open(
        pointer,
        isApple ? 0x202 : 66,
        384,
      ); // O_RDWR|O_CREAT; owner-only mode 0600.
      if (descriptor < 0 || flock(descriptor, 6) != 0) {
        // LOCK_EX|LOCK_NB.
        if (descriptor >= 0) {
          close(descriptor);
        }
        throw FileSystemException(
          'Profile is already owned or unavailable',
          path,
        );
      }
      return ProfileOwnership._(descriptor, close);
    } finally {
      free(pointer.cast<Void>());
    }
  }

  void close() {
    if (!_closed) {
      _closed = true;
      _close(_descriptor);
    }
  }
}
