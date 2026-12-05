import 'dart:convert';
import 'dart:io';

import 'package:viper4windows/services/file_logger.dart';

final _log = AppLogger('UiPrefs');

/// Small window/UI choices (%APPDATA%\ViPER4Windows\ui.json).
abstract final class UiPrefs {
  static File get _file =>
      File('${Platform.environment['APPDATA'] ?? ''}\\ViPER4Windows\\ui.json');

  static Map<String, dynamic> _read() {
    try {
      return jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  static bool getBool(String key) => _read()[key] == true;

  static void setBool(String key, bool value) {
    try {
      final j = _read()..[key] = value;
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(jsonEncode(j));
    } catch (e) {
      _log.error('Could not save ui.json: $e');
    }
  }
}
