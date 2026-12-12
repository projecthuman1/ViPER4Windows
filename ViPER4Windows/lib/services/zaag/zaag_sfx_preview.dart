// Plays a Zaagify sound FX on the speakers as it will sound in the edit:
// trimmed, with its effect (the echo on the beat), at a steady level. Its
// clips carry their own tag, so the Zaagify player, text to speech and the
// soundboard keep playing.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/soundboard/safe_volume.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_fx.dart';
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

  /// The effect runs on a background isolate (widget tests turn it off).
  bool renderInIsolate = true;

  static const tag = 'zaag:sfx';
  static const rate = 48000;

  /// Level the preview plays at (integrated), and its peak ceiling.
  static const targetLufs = -16.0;
  static const ceilingDb = -1.0;

  /// Id of the sound playing (null = none).
  final ValueNotifier<String?> playingId = ValueNotifier(null);

  int _gen = 0;
  Timer? _poll;

  /// The decode in flight (it has the sound's file open), and its ffmpeg.
  Future<void>? _decoding;
  int? _decodePid;

  /// The tempo (BPM) the edit syncs a sound's echo to: the song's beat
  /// after its speed change in [r], the last result (not its kicks: with 3
  /// kicks to 2 beats those run faster); without one, [targetBpm] (the
  /// style's kick tempo, the song's beat at one kick a beat).
  static double echoBpm(ZaagResult? r, double targetBpm) {
    final bpm = r != null ? r.songBpm * r.speed : targetBpm;
    return bpm > 0 ? bpm : 150;
  }

  /// Plays [s] (trimmed, tuned off, with its effect and tempo-synced echo
  /// at [bpm], see [echoBpm]) on the speakers at about -16 LUFS (own K
  /// meter at 48 kHz; peak <= -1 dBFS). A newer play or [stop] cancels it.
  /// Throws an [SfxException] when the sound can't be played.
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
            onPid: (pid, running) {
              if (running) {
                _decodePid = pid;
              } else if (_decodePid == pid) {
                _decodePid = null;
              }
            },
          );
      final job = dec(
        s.fileIn(sfxDir).path,
        sr: rate,
        channels: 2,
        filter: sfxDecodeFilter(s.trimStart, s.trimEnd),
      );
      late final Future<void> decoding;
      decoding = job.then<void>((_) {}, onError: (_) {}).whenComplete(() {
        if (identical(_decoding, decoding)) _decoding = null;
      });
      _decoding = decoding;
      final raw = await job;
      if (gen != _gen) return;
      final fx = s.fx;
      final at = s.syncEcho ? bpm : null;
      pcm = renderInIsolate
          ? await _renderOff(raw, fx.toJson(), at)
          : previewPcm(raw, fx, bpm: at);
    } catch (_) {
      // Stopped (its decode killed) or replaced: nothing to report.
      if (gen != _gen) return;
      playingId.value = null;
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

  /// Stops the preview. A decode still reading the sound's file is ended
  /// and waited for, so the file can be deleted when this completes.
  Future<void> stop() async {
    _gen++;
    _poll?.cancel();
    _poll = null;
    playingId.value = null;
    final pid = _decodePid;
    if (pid != null) {
      try {
        Process.killPid(pid);
      } catch (_) {}
    }
    final decoding = _decoding;
    if (decoding != null) await decoding;
    await _send('stopClips', {'tag': tag});
  }

  /// [previewPcm] on a background isolate (the effect over a 20 s sound
  /// takes about half a second); [fx] as [VoiceFxSettings.toJson].
  static Future<Float32List> _renderOff(
    Float32List raw,
    Map<String, dynamic> fx,
    double? bpm,
  ) =>
      Isolate.run(() => previewPcm(raw, VoiceFxSettings()..load(fx), bpm: bpm));

  /// What the preview plays for decoded [raw] (48 kHz stereo): [fx] as
  /// the edit runs it ([renderSfxFx]: a stereo sound stays stereo; its
  /// echo snapped to the beat at [bpm] when given), then brought to
  /// [targetLufs] with the peaks under [ceilingDb]. Throws when silent.
  static Float32List previewPcm(
    Float32List raw,
    VoiceFxSettings fx, {
    double? bpm,
  }) {
    if (raw.length < 2) throw const FormatException('no audio');
    var f = fx;
    if (fx.on && bpm != null && bpm > 0) f = syncEchoToTempo(fx, 60 / bpm);
    final wet = renderSfxFx(raw, f, rate: rate);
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
