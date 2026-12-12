// Plays a Zaagify sound FX on the speakers as it will sound in the edit:
// trimmed, with its effect (the echo on the beat), at a steady level. Its
// clips carry their own tag, so the Zaagify player, text to speech and the
// soundboard keep playing.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/soundboard/safe_volume.dart';
import 'package:viper4windows/services/soundboard/voice_fx_dsp.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';

class ZaagSfxPreview {
  static final instance = ZaagSfxPreview();

  String ffmpegPath = bundledFfmpeg;
  MethodChannel channel = const MethodChannel('v4w/stream'); // tests inject
  Future<Float32List> Function(
    String path, {
    required int sr,
    required int channels,
    String? filter,
  })?
  decode; // tests

  static const tag = 'zaag:sfx';
  static const rate = 48000;

  /// Level the preview plays at (integrated), and its peak ceiling.
  static const targetLufs = -16.0;
  static const ceilingDb = -1.0;

  /// Id of the sound playing (null = none).
  final ValueNotifier<String?> playingId = ValueNotifier(null);

  int _gen = 0;
  Timer? _poll;

  /// Plays [s] (trimmed, tuned off, with its effect and tempo-synced echo
  /// at [bpm]) on the speakers at about -16 LUFS (own K meter at 48 kHz;
  /// peak <= -1 dBFS). A newer play or [stop] cancels it. Throws an
  /// [SfxException] when the sound can't be played.
  Future<void> play(
    SfxSound s, {
    required String sfxDir,
    double bpm = 150,
  }) async {
    final gen = ++_gen;
    _poll?.cancel();
    _poll = null;
    if (s.missingIn(sfxDir)) {
      playingId.value = null;
      throw const SfxException('The sound file is missing.');
    }
    playingId.value = s.id;
    final Float32List pcm;
    try {
      final dec =
          decode ??
          (
            String p, {
            required int sr,
            required int channels,
            String? filter,
          }) => decodeFile(
            ffmpegPath,
            p,
            sr: sr,
            channels: channels,
            filter: filter,
          );
      final raw = await dec(
        s.fileIn(sfxDir).path,
        sr: rate,
        channels: 2,
        filter: sfxDecodeFilter(s.trimStart, s.trimEnd),
      );
      if (gen != _gen) return;
      pcm = previewPcm(raw, s.fx, bpm: s.syncEcho ? bpm : null);
    } catch (_) {
      if (gen == _gen) playingId.value = null;
      throw const SfxException("The sound can't be played.");
    }
    if (gen != _gen) return;
    final sent = await _call('playClip', {
      'pcm': pcm,
      'sinks': ['default:'],
      'gains': [1.0],
      'tag': tag,
      'mode': 'replace',
      'limit': true,
    });
    if (gen != _gen) return;
    if (!sent) {
      // No audio engine (tests without a fake channel).
      playingId.value = null;
      return;
    }
    _poll = Timer.periodic(const Duration(milliseconds: 200), (t) async {
      final left = await _send<double>('clipRemaining', {'tag': tag});
      if (gen != _gen || !t.isActive) return;
      if ((left ?? 0) <= 0) {
        t.cancel();
        if (identical(_poll, t)) _poll = null;
        playingId.value = null;
      }
    });
  }

  Future<void> stop() async {
    _gen++;
    _poll?.cancel();
    _poll = null;
    playingId.value = null;
    await _send('stopClips', {'tag': tag});
  }

  /// What the preview plays for decoded [raw] (48 kHz stereo): [fx] (its
  /// echo snapped to the beat at [bpm] when given), then brought to
  /// [targetLufs] with the peaks under [ceilingDb]. Throws when silent.
  static Float32List previewPcm(
    Float32List raw,
    VoiceFxSettings fx, {
    double? bpm,
  }) {
    if (raw.length < 2) throw const FormatException('no audio');
    var f = fx;
    if (fx.on && bpm != null && bpm > 0) f = _syncEcho(fx, 60 / bpm);
    final wet = f.on ? renderVoiceFx(raw, f) : raw;
    final a = measureLoudness(wet);
    if (a.lufs <= kSilenceLufs + 1) throw const FormatException('silent');
    final gainDb = (targetLufs - a.lufs).clamp(-40.0, 12.0);
    final g = math.pow(10, gainDb / 20).toDouble();
    final scaled = Float32List(wet.length);
    for (var i = 0; i < wet.length; i++) {
      scaled[i] = wet[i] * g;
    }
    return limitPeaks(scaled, ceilingDb: ceilingDb);
  }

  /// [fx] with its echo delay on the nearest musical division of a beat of
  /// [beatSec] (at most 1 s); [fx] itself when the echo is off.
  static VoiceFxSettings _syncEcho(VoiceFxSettings fx, double beatSec) {
    if (fx.echoMs <= 0) return fx;
    const divisions = [0.25, 0.375, 0.5, 0.75, 1.0, 1.5, 2.0];
    double? best;
    for (final d in divisions) {
      final ms = d * beatSec * 1000;
      if (ms > 1000) continue;
      if (best == null || (ms - fx.echoMs).abs() < (best - fx.echoMs).abs()) {
        best = ms;
      }
    }
    if (best == null) return fx;
    return VoiceFxSettings()
      ..load(fx.toJson())
      ..echoMs = best;
  }

  /// Whether the engine took [method] (false without one, as in tests).
  Future<bool> _call(String method, Object? args) async {
    try {
      await channel.invokeMethod<Object?>(method, args);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<T?> _send<T>(String method, Object? args) async {
    try {
      return await channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
