import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/tts/tts_engines.dart';

class TtsSettings {
  String voice = ''; // TtsVoice.key
  double micVolume = 1.0; // 0..2
  bool hearIt = true; // also play it on the default playback device
  double hearVolume = 0.6;
  int speed = 0; // -50..+50 %
  double pitch = 0; // semitones, -12..+12 (applied to every engine)
  List<String> recent = [];

  Map<String, dynamic> toJson() => {
    'voice': voice,
    'micVolume': micVolume,
    'hearIt': hearIt,
    'hearVolume': hearVolume,
    'speed': speed,
    'pitch': pitch,
    'recent': recent,
  };

  void load(Map j) {
    voice = j['voice'] as String? ?? voice;
    micVolume = ((j['micVolume'] as num?)?.toDouble() ?? micVolume).clamp(0, 2);
    hearIt = j['hearIt'] as bool? ?? hearIt;
    hearVolume = ((j['hearVolume'] as num?)?.toDouble() ?? hearVolume).clamp(
      0,
      1,
    );
    speed = ((j['speed'] as num?)?.toInt() ?? speed).clamp(-50, 50);
    pitch = ((j['pitch'] as num?)?.toDouble() ?? pitch).clamp(-12, 12);
    final r = j['recent'];
    if (r is List) {
      recent = r.whereType<String>().take(TtsService.maxRecent).toList();
    }
  }
}

/// Text to speech into the microphone (2.10): the spoken audio goes into
/// the Mic Mix ring, so every app recording the mic hears it (needs the mic
/// set up on the Voice page, no virtual cable).
class TtsService extends ChangeNotifier {
  TtsService._();
  static final TtsService instance = TtsService._();

  static const _log = AppLogger('TTS');
  static const _stream = MethodChannel('v4w/stream');
  static const maxRecent = 20;
  static const maxChars = 1000;

  /// Speech clips carry this tag, so stopping speech leaves the soundboard
  /// and Zaagify playing.
  static const clipTag = 'tts';

  final settings = TtsSettings();
  List<TtsVoice> windowsVoices = const [];
  List<TtsVoice> piperVoices = const [];
  List<TtsVoice> get tiktokVoices => TikTokTts.voiceList;

  bool busy = false; // synthesizing
  bool speaking = false; // playing
  String? error;
  Timer? _poll;
  Timer? _saveTimer;
  int _generation = 0;

  File get _file =>
      File('${Platform.environment['APPDATA']}\\ViPER4Windows\\tts.json');

  Future<void> init() async {
    try {
      if (_file.existsSync()) {
        // Hand-edited files may start with a byte-order mark.
        final raw = _file.readAsStringSync().replaceFirst('﻿', '');
        settings.load(jsonDecode(raw) as Map);
      }
    } catch (e) {
      _log.error('load tts.json failed: $e');
    }
    await refreshVoices();
  }

  Future<void> refreshVoices() async {
    try {
      windowsVoices = await WindowsTts.voices();
    } catch (e) {
      _log.error('windows voices: $e');
    }
    piperVoices = PiperTts.installed();
    if (voice == null) {
      final first = windowsVoices.isNotEmpty
          ? windowsVoices.first
          : tiktokVoices.first;
      settings.voice = first.key;
    }
    notifyListeners();
  }

  List<TtsVoice> voicesOf(TtsEngine e) => switch (e) {
    TtsEngine.windows => windowsVoices,
    TtsEngine.tiktok => tiktokVoices,
    TtsEngine.piper => piperVoices,
  };

  TtsVoice? get voice {
    for (final e in TtsEngine.values) {
      for (final v in voicesOf(e)) {
        if (v.key == settings.voice) return v;
      }
    }
    return null;
  }

  void update(void Function(TtsSettings s) fn) {
    fn(settings);
    _save();
    notifyListeners();
  }

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      try {
        _file.parent.createSync(recursive: true);
        _file.writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(settings.toJson()),
        );
      } catch (e) {
        _log.error('save tts.json failed: $e');
      }
    });
  }

  Future<Float32List> _synthesize(String text, TtsVoice v) =>
      switch (v.engine) {
        TtsEngine.windows => WindowsTts.synthesize(
          text,
          v.id,
          (settings.speed / 5).round(),
        ),
        TtsEngine.tiktok => TikTokTts.synthesize(text, v.id),
        TtsEngine.piper => PiperTts.synthesize(
          text,
          v.id,
          1 + settings.speed / 100,
        ),
      };

  /// Speaks [text] into the microphone (queued after anything playing).
  Future<void> speak(String text) async {
    text = text.trim();
    if (text.isEmpty) return;
    if (text.length > maxChars) text = text.substring(0, maxChars);
    final v = voice;
    if (v == null) {
      error = 'Pick a voice first.';
      notifyListeners();
      return;
    }
    final gen = _generation;
    busy = true;
    error = null;
    notifyListeners();
    try {
      // Pitch for every engine; speed too for TikTok, which has none.
      final pcm = await pitchTempo(
        await _synthesize(text, v),
        settings.pitch,
        v.engine == TtsEngine.tiktok ? 1 + settings.speed / 100 : 1,
      );
      if (gen != _generation) return; // stopped meanwhile
      await _stream.invokeMethod('playClip', {
        'pcm': pcm,
        'sinks': ['mic:', if (settings.hearIt) 'default:'],
        'gains': [settings.micVolume, settings.hearVolume],
        'tag': clipTag,
      });
      speaking = true;
      _remember(text);
      _startPoll();
      _log.info(
        'spoke ${text.length} chars with ${v.key} '
        '(${(pcm.length / 96000).toStringAsFixed(1)} s)',
      );
    } catch (e) {
      error = e is StateError ? e.message : '$e';
      _log.error('speak failed: $e');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void _remember(String text) {
    settings.recent.remove(text);
    settings.recent.insert(0, text);
    if (settings.recent.length > maxRecent) {
      settings.recent.removeRange(maxRecent, settings.recent.length);
    }
    _save();
  }

  void clearRecent() => update((s) => s.recent = []);

  Future<void> repeatLast() async {
    if (settings.recent.isNotEmpty) await speak(settings.recent.first);
  }

  Future<void> stop() async {
    _generation++;
    try {
      await _stream.invokeMethod('stopClips', {'tag': clipTag});
    } on MissingPluginException {
      // tests
    }
    speaking = false;
    notifyListeners();
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      try {
        final left =
            await _stream.invokeMethod<double>('clipRemaining', {
              'tag': clipTag,
            }) ??
            0;
        if (left <= 0) {
          _poll?.cancel();
          speaking = false;
          notifyListeners();
        }
      } catch (_) {
        _poll?.cancel();
      }
    });
  }
}
