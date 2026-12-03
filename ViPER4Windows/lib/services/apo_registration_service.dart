import 'dart:io';

import 'package:flutter/services.dart';
import 'package:viper4windows/services/file_logger.dart';

class ApoEndpointInfo {
  final String id;
  final String name;
  final bool registered;

  /// Windows "Audio enhancements" is off for this output (blocks ViPER).
  final bool enhancementsOff;

  ApoEndpointInfo({
    required this.id,
    required this.name,
    required this.registered,
    this.enhancementsOff = false,
  });
}

final _log = AppLogger('ApoReg');

class ApoRegistrationService {
  // Native channel that writes FxProperties values directly, taking ownership
  // of TrustedInstaller-owned keys when necessary. PowerShell cannot do this
  // reliably because Win11 24H2 restricts the privileges available to PS
  // children spawned from a Flutter process.
  static const _nativeChannel = MethodChannel('v4w/apo_registry');

  Future<void> ensureProtectedAudioDGDisabled() async {
    // Native registry access (no PowerShell): runs on every app start.
    try {
      final result = await _nativeChannel.invokeMethod<String>(
        'ensureProtectedAudioDGDisabled',
      );
      if (result == 'FIXED') {
        _log.info('DisableProtectedAudioDG was reset, re-applied');
      }
    } on PlatformException catch (e) {
      _log.error('ensureProtectedAudioDGDisabled: ${e.code} ${e.message}');
    }
  }

  /// Active output devices and whether ViPER is registered on each
  /// (native registry read, no PowerShell).
  Future<List<ApoEndpointInfo>> listRenderEndpoints() async {
    try {
      final list =
          await _nativeChannel.invokeMethod<List<Object?>>(
            'listRenderEndpoints',
          ) ??
          const [];
      return list.map((e) {
        final m = (e as Map).cast<Object?, Object?>();
        return ApoEndpointInfo(
          id: m['id'] as String,
          name: m['name'] as String,
          registered: m['registered'] as bool,
          enhancementsOff: m['enhancementsOff'] as bool? ?? false,
        );
      }).toList();
    } on PlatformException catch (e) {
      _log.error('listRenderEndpoints: ${e.code} ${e.message}');
      return [];
    }
  }

  Future<bool> registerOnAllEndpoints() async {
    _log.info('Registering on all endpoints');
    try {
      await _nativeChannel.invokeMethod<bool>('registerApoMetadata');
    } on PlatformException catch (e) {
      _log.error('registerApoMetadata: ${e.code} ${e.message}');
    }

    final endpoints = await listRenderEndpoints();
    var count = 0;
    for (final ep in endpoints) {
      if (await registerOnEndpoint(ep.id)) {
        count++;
      }
    }
    await _restartAudioService();
    return count > 0;
  }

  Future<bool> registerOnEndpoint(String endpointId) async {
    _log.info('Registering endpoint: $endpointId');
    try {
      final ok = await _nativeChannel.invokeMethod<bool>('registerEndpoint', {
        'endpoint_id': endpointId,
      });
      if (ok == true) {
        await _restartAudioService();
        return true;
      }
      return false;
    } on PlatformException catch (e) {
      _log.error('registerEndpoint native failed: ${e.code} ${e.message}');
      return false;
    }
  }

  /// Windows 11 repair: removes broken effect slots, rewrites processing
  /// modes and APO metadata, re-registers ViPER, then restarts audio.
  /// [endpointId] may be a bare GUID, `{guid}` or a full MMDevice id.
  Future<bool> repairEndpoint(String endpointId, {bool restart = true}) async {
    final m = RegExp(
      r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
    ).allMatches(endpointId);
    if (m.isEmpty) return false;
    final id = '{${m.last.group(0)!.toLowerCase()}}';
    _log.info('Repairing endpoint: $id');
    try {
      await ensureProtectedAudioDGDisabled();
      final ok = await _nativeChannel.invokeMethod<bool>('repairEndpoint', {
        'endpoint_id': id,
      });
      if (ok == true && restart) await _restartAudioService();
      return ok == true;
    } on PlatformException catch (e) {
      _log.error('repairEndpoint native failed: ${e.code} ${e.message}');
      return false;
    }
  }

  /// Repairs every active output device.
  Future<int> repairAllEndpoints() async {
    final endpoints = await listRenderEndpoints();
    var count = 0;
    for (final ep in endpoints) {
      if (await repairEndpoint(ep.id, restart: false)) count++;
    }
    if (count > 0) await _restartAudioService();
    return count;
  }

  Future<bool> unregisterEndpoint(String endpointId) async {
    _log.info('Unregistering endpoint: $endpointId');
    try {
      final ok = await _nativeChannel.invokeMethod<bool>('unregisterEndpoint', {
        'endpoint_id': endpointId,
      });
      if (ok == true) {
        await _restartAudioService();
        return true;
      }
      return false;
    } on PlatformException catch (e) {
      _log.error('unregisterEndpoint native failed: ${e.code} ${e.message}');
      return false;
    }
  }

  Future<void> _restartAudioService() async {
    // sc.exe is non-interactive; net.exe blocks on the dependent-service
    // confirmation prompt when no console is attached.
    await Process.run('sc.exe', ['stop', 'Audiosrv']);
    await Future.delayed(const Duration(seconds: 2));
    await Process.run('sc.exe', ['start', 'Audiosrv']);
  }
}
