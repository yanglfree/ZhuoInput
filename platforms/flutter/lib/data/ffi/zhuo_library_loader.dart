import 'dart:ffi';
import 'dart:io';

/// Loads the compiled `zhuo-ffi` native library on mobile or macOS test host.
DynamicLibrary openZhuoFfiLibrary({String? overridePath}) {
  if (overridePath != null && overridePath.isNotEmpty) {
    return DynamicLibrary.open(overridePath);
  }
  final envPath = Platform.environment['ZHUO_FFI_DYLIB_PATH'];
  if (envPath != null && envPath.isNotEmpty && File(envPath).existsSync()) {
    return DynamicLibrary.open(envPath);
  }
  if (Platform.isIOS) {
    // Static XCFramework symbols are linked into the Runner binary and kept alive
    // via `ZhuoFfiKeepAlive.swift`.
    return DynamicLibrary.process();
  }
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libzhuo_ffi.so');
  }
  if (Platform.isMacOS) {
    final candidates = <String>[
      '${Directory.current.path}/../../target/release/libzhuo_ffi.dylib',
      '${Directory.current.path}/target/release/libzhuo_ffi.dylib',
      'libzhuo_ffi.dylib',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return DynamicLibrary.open(path);
      }
    }
    return DynamicLibrary.open('libzhuo_ffi.dylib');
  }
  if (Platform.isLinux) {
    return DynamicLibrary.open('libzhuo_ffi.so');
  }
  return DynamicLibrary.process();
}
