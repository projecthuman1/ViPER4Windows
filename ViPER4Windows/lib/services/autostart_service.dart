import 'dart:io';

import 'package:flutter/services.dart';
import 'package:viper4windows/services/file_logger.dart';

/// "Start with Windows": a Task Scheduler logon task created natively
/// (Task Scheduler API, no scripts). Older versions dropped a VBScript into
/// the Startup folder, which antivirus behaviour engines flag; [migrate]
/// replaces it with the task.
class AutostartService {
  static const _channel = MethodChannel('v4w/autostart');
  static final _log = AppLogger('Autostart');

  static File get _legacyVbs => File(
    '${Platform.environment['APPDATA']}\\Microsoft\\Windows\\Start Menu\\'
    'Programs\\Startup\\ViPER4Windows.vbs',
  );

  static Future<bool> isEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isEnabled') ?? false;
    } on PlatformException catch (e) {
      _log.error('isEnabled: ${e.code} ${e.message}');
      return false;
    }
  }

  static Future<bool> setEnabled(bool enabled) async {
    try {
      final ok =
          await _channel.invokeMethod<bool>('setEnabled', {
            'enabled': enabled,
          }) ??
          false;
      _log.info('setEnabled($enabled) -> $ok');
      return ok;
    } on PlatformException catch (e) {
      _log.error('setEnabled: ${e.code} ${e.message}');
      return false;
    }
  }

  /// Replaces the old Startup-folder script with the scheduled task.
  static Future<void> migrate() async {
    try {
      final vbs = _legacyVbs;
      if (!vbs.existsSync()) return;
      vbs.deleteSync();
      _log.info('removed legacy startup script');
      await setEnabled(true);
    } catch (e) {
      _log.warning('migrate: $e');
    }
  }
}
