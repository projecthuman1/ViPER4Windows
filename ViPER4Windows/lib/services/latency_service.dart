import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/shared_memory_service.dart';

final _log = AppLogger('Latency');

/// Output delay ("latency offset") applied by the APO after all effects.
/// Useful to line up game/combat audio with video, or with another device.
class LatencyService extends ChangeNotifier {
  LatencyService._();
  static final LatencyService instance = LatencyService._();

  static const maxMs = 1000;
  static const presets = [0, 20, 50, 100, 150, 250];

  SharedMemoryService? _shm;
  int _delayMs = 0;
  int get delayMs => _delayMs;

  File get _file {
    final appData = Platform.environment['APPDATA'] ?? '.';
    return File('$appData\\ViPER4Windows\\latency.json');
  }

  void attach(SharedMemoryService shm) {
    _shm = shm;
    try {
      if (_file.existsSync()) {
        final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
        _delayMs = ((j['delayMs'] as num?) ?? 0).toInt().clamp(0, maxMs);
      }
    } catch (e) {
      _log.error('load latency.json failed: $e');
    }
    _shm?.writeDelayMs(_delayMs);
  }

  void setDelayMs(int ms, {bool persist = true}) {
    final v = ms.clamp(0, maxMs);
    if (v == _delayMs) return;
    _delayMs = v;
    _shm?.writeDelayMs(v);
    if (persist) _save();
    notifyListeners();
  }

  void _save() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(jsonEncode({'delayMs': _delayMs}));
    } catch (e) {
      _log.error('save latency.json failed: $e');
    }
  }
}
