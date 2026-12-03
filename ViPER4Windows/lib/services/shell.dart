import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

typedef _ShellExecuteWNative =
    IntPtr Function(
      IntPtr hwnd,
      Pointer<Utf16> operation,
      Pointer<Utf16> file,
      Pointer<Utf16> parameters,
      Pointer<Utf16> directory,
      Int32 showCmd,
    );
typedef _ShellExecuteW =
    int Function(
      int hwnd,
      Pointer<Utf16> operation,
      Pointer<Utf16> file,
      Pointer<Utf16> parameters,
      Pointer<Utf16> directory,
      int showCmd,
    );

const _swShowNormal = 1;

int _shellExecute(String verb, String file, String params) {
  final fn = DynamicLibrary.open(
    'shell32.dll',
  ).lookupFunction<_ShellExecuteWNative, _ShellExecuteW>('ShellExecuteW');
  final v = verb.toNativeUtf16();
  final f = file.toNativeUtf16();
  final p = params.toNativeUtf16();
  try {
    return fn(0, v, f, p, nullptr, _swShowNormal);
  } finally {
    calloc.free(v);
    calloc.free(f);
    calloc.free(p);
  }
}

/// Opens [file] (a URL, document or program) the way Explorer would, using
/// the Windows ShellExecute API. [verb] `runas` starts a program with
/// administrator rights (UAC prompt). Runs on a background isolate because
/// ShellExecute blocks while the UAC prompt is shown.
/// Returns true if Windows started it (false if e.g. UAC was declined).
Future<bool> shellOpen(
  String file, {
  String verb = 'open',
  String params = '',
}) => Isolate.run(() => _shellExecute(verb, file, params) > 32);
