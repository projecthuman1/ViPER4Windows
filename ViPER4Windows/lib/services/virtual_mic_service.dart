// Virtual mic for the Soundboard: VB-CABLE (a free virtual audio cable by
// VB-Audio). Sounds play into "CABLE Input", your voice is passed through
// too, and apps pick "CABLE Output" as their microphone, so the real mic is
// left alone. VB-CABLE is never shipped with the app (its licence): "Set up
// virtual mic" fetches the official package from vb-audio.com, checks the
// installer's signature and installs it silently. No restart is needed.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/zip_extract.dart';

/// True when [name] is VB-CABLE's playback side ("CABLE Input (VB-Audio
/// Virtual Cable)"), the one sounds are played into.
bool isVbCableInput(String name) =>
    RegExp(r'^cable[^()]*input', caseSensitive: false).hasMatch(name) &&
    name.toLowerCase().contains('vb-audio');

/// The name apps show for the mic side of a cable's playback side:
/// "CABLE Input (VB-Audio Virtual Cable)" -> "CABLE Output (VB-Audio
/// Virtual Cable)". Other virtual devices keep their name.
String virtualMicName(String playbackName) => playbackName.replaceFirst(
  RegExp(r'\bInput\b', caseSensitive: false),
  'Output',
);

/// A VB-CABLE package link on vb-audio.com's page, highest pack number.
Uri? pickCablePackage(String html) {
  final re = RegExp(
    r'https://download\.vb-audio\.com/Download_CABLE/VBCABLE_Driver_Pack(\d+)\.zip',
  );
  Uri? best;
  var bestN = -1;
  for (final m in re.allMatches(html)) {
    final n = int.parse(m.group(1)!);
    if (n > bestN) {
      bestN = n;
      best = Uri.parse(m.group(0)!);
    }
  }
  return best;
}

/// Only VB-Audio's own https download host.
bool isSafeCableUrl(Uri u) =>
    u.scheme == 'https' &&
    u.host == 'download.vb-audio.com' &&
    !u.hasPort &&
    u.userInfo.isEmpty &&
    RegExp(r'^/Download_CABLE/VBCABLE_Driver_Pack\d+\.zip$').hasMatch(u.path);

class VirtualMicService extends ChangeNotifier {
  VirtualMicService._();
  static final VirtualMicService instance = VirtualMicService._();

  static const _log = AppLogger('VirtualMic');
  static const pageUrl = 'https://vb-audio.com/Cable/';
  static final fallbackPackage = Uri.parse(
    'https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack45.zip',
  );
  static const maxPackageBytes = 20 << 20;

  bool busy = false;
  String? status;
  String? error;

  /// Where the package is unpacked (tests point it elsewhere).
  String workDir = '${Directory.systemTemp.path}\\ViPER4Windows-vbcable';

  MixerService get _mixer => MixerService.instance;

  /// VB-CABLE's playback side, when installed.
  MixerDevice? get cable =>
      _mixer.devices.where((d) => isVbCableInput(d.name)).firstOrNull;

  bool get installed => cable != null;

  void _set({String? status, String? error}) {
    this.status = status;
    this.error = error;
    notifyListeners();
  }

  /// Downloads, checks and installs VB-CABLE, then waits for its devices
  /// to appear. Returns the cable's playback side, or null (see [error]).
  Future<MixerDevice?> install() async {
    if (busy) return null;
    if (installed) return cable;
    busy = true;
    _set(status: 'Finding the latest VB-CABLE…');
    final dir = Directory(workDir);
    try {
      var url = fallbackPackage;
      try {
        final page = await _get(Uri.parse(pageUrl), 2 << 20);
        final found = pickCablePackage(String.fromCharCodes(page));
        if (found != null && isSafeCableUrl(found)) url = found;
      } catch (e) {
        _log.warning('package page: ${e.runtimeType}');
      }
      _set(status: 'Downloading VB-CABLE from vb-audio.com…');
      final zip = await _get(url, maxPackageBytes);
      _set(status: 'Checking the installer…');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      String? setup;
      for (final e in readZip(zip)) {
        final rel = safeZipPath(e.name);
        if (rel == null) continue;
        final f = File('${dir.path}\\$rel');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(e.data);
        if (rel.toLowerCase() == 'vbcable_setup_x64.exe') setup = f.path;
      }
      if (setup == null) {
        throw const _VmError("The VB-CABLE package didn't have its installer.");
      }
      if (!verifySignature(setup)) {
        throw const _VmError(
          "The VB-CABLE installer isn't properly signed, so it wasn't run.",
        );
      }
      _set(status: 'Installing VB-CABLE… If Windows asks, click Install.');
      // -i install, -h no window. The app already runs as administrator.
      // Windows may still ask to confirm the VB-Audio driver (user clicks).
      final r = await Process.run(setup, [
        '-i',
        '-h',
      ], workingDirectory: dir.path).timeout(const Duration(minutes: 10));
      _log.info('setup exit ${r.exitCode}');
      _set(status: 'Waiting for the virtual mic to appear…');
      for (var i = 0; i < 30 && !installed; i++) {
        await Future.delayed(const Duration(seconds: 1));
        await _mixer.refresh();
      }
      if (!installed) {
        throw const _VmError(
          "VB-CABLE was installed but its devices didn't show up yet. Wait a "
          'moment: it then shows under "Send sounds to".',
        );
      }
      _set();
      return cable;
    } on _VmError catch (e) {
      _set(error: e.message);
    } on TimeoutException {
      _set(error: 'The VB-CABLE installer took too long.');
    } on SocketException {
      _set(error: "Couldn't reach vb-audio.com. Check your connection.");
    } on HttpException {
      _set(error: "Couldn't download VB-CABLE from vb-audio.com.");
    } on FormatException {
      _set(error: 'The VB-CABLE download was damaged. Try again.');
    } catch (e) {
      _log.error('install failed: ${e.runtimeType}');
      _set(error: 'Setting up the virtual mic failed.');
    } finally {
      busy = false;
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
      notifyListeners();
    }
    return null;
  }

  static Future<Uint8List> _get(Uri url, int maxBytes) async {
    final client = HttpClient()
      ..userAgent = 'ViPER4Windows/$kAppVersion'
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(url);
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final b = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        b.add(chunk);
        if (b.length > maxBytes) throw const HttpException('too big');
      }
      return b.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  /// Uses VB-CABLE as the Soundboard's virtual mic: sounds go to [cableId],
  /// and your voice from the real mic goes with them.
  Future<void> route(String cableId) => _mixer.setVirtualMic(cableId);
}

class _VmError implements Exception {
  final String message;
  const _VmError(this.message);
}

// ------------------------------------------------- Authenticode check (FFI)

typedef _WinVerifyTrustC =
    Int32 Function(IntPtr hwnd, Pointer<Uint8> action, Pointer<Uint8> data);
typedef _WinVerifyTrustDart =
    int Function(int hwnd, Pointer<Uint8> action, Pointer<Uint8> data);

/// True when [path] has a valid Authenticode signature that Windows trusts
/// (WinVerifyTrust, no UI).
bool verifySignature(String path) {
  if (!Platform.isWindows) return false;
  final verify = DynamicLibrary.open(
    'wintrust.dll',
  ).lookupFunction<_WinVerifyTrustC, _WinVerifyTrustDart>('WinVerifyTrust');
  final action = calloc<Uint8>(16);
  final fileInfo = calloc<Uint8>(32);
  final data = calloc<Uint8>(88);
  final wpath = path.toNativeUtf16();
  try {
    // WINTRUST_ACTION_GENERIC_VERIFY_V2 {00AAC56B-CD44-11d0-8CC2-00C04FC295EE}
    final a = action.asTypedList(16);
    final ad = ByteData.sublistView(a);
    ad.setUint32(0, 0x00AAC56B, Endian.little);
    ad.setUint16(4, 0xCD44, Endian.little);
    ad.setUint16(6, 0x11d0, Endian.little);
    a.setAll(8, [0x8C, 0xC2, 0x00, 0xC0, 0x4F, 0xC2, 0x95, 0xEE]);
    // WINTRUST_FILE_INFO (x64): cbStruct, path, hFile, pgKnownSubject.
    final fi = ByteData.sublistView(fileInfo.asTypedList(32));
    fi.setUint32(0, 32, Endian.little);
    fi.setUint64(8, wpath.address, Endian.little);
    // WINTRUST_DATA (x64, 88 bytes).
    final wd = ByteData.sublistView(data.asTypedList(88));
    wd.setUint32(0, 88, Endian.little); // cbStruct
    wd.setUint32(24, 2, Endian.little); // dwUIChoice = WTD_UI_NONE
    wd.setUint32(28, 0, Endian.little); // fdwRevocationChecks = none
    wd.setUint32(32, 1, Endian.little); // dwUnionChoice = WTD_CHOICE_FILE
    wd.setUint64(40, fileInfo.address, Endian.little);
    wd.setUint32(48, 0, Endian.little); // dwStateAction = ignore
    return verify(-1, action, data) == 0; // INVALID_HANDLE_VALUE: no UI
  } catch (_) {
    return false;
  } finally {
    calloc.free(action);
    calloc.free(fileInfo);
    calloc.free(data);
    calloc.free(wpath);
  }
}
