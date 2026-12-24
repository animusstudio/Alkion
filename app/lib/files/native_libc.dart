import 'dart:ffi';
import 'dart:io';

/// iOS and macOS share one C library, its constants and, on Apple silicon, a
/// calling rule of their own: variable arguments go on the stack. A variadic
/// function (`open`, `fcntl`) must therefore be declared with [VarArgs] here.
final bool isApple = Platform.isIOS || Platform.isMacOS;

/// The systems the native file functions are written for.
final bool hasNativeFileCalls =
    Platform.isLinux || Platform.isAndroid || isApple;

/// The C library. Apple systems have it in every process.
DynamicLibrary openLibc() => isApple
    ? DynamicLibrary.process()
    : DynamicLibrary.open(Platform.isAndroid ? 'libc.so' : 'libc.so.6');
