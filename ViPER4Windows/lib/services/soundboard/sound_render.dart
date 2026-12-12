// Turns a sound's decoded audio into what plays: cut to the longest a
// sound may be, the voice effect, the loudness measured, and (with "Always
// play at safe volume") the safe stage. 48 kHz interleaved stereo float.
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:viper4windows/services/soundboard/safe_volume.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/soundboard/voice_fx_dsp.dart';
import 'package:viper4windows/services/voice_service.dart';

const soundRate = 48000;

/// Longest a sound plays, in frames.
const maxSoundFrames = 120 * soundRate;

/// Fade at a trim edge, frames (3 ms).
const _fadeFrames = soundRate * 3 ~/ 1000;

/// The ffmpeg filter that decodes a sound trimmed to [trimStart]..[trimEnd]
/// seconds (0 = the end). Untrimmed sounds decode a second past the limit,
/// so a longer file can be told apart and shortened.
String decodeFilter(double trimStart, double trimEnd) {
  String s(double v) => v.toStringAsFixed(3);
  if (trimStart <= 0 && trimEnd <= 0) {
    return 'atrim=end=${s(Sound.maxSeconds + 1)},asetpts=N/SR/TB';
  }
  final end = trimEnd > 0 ? trimEnd : trimStart + Sound.maxSeconds + 1;
  return 'atrim=start=${s(trimStart)}:end=${s(end)},asetpts=N/SR/TB';
}

/// What a sound's render is cached under: its file (name, size, time),
/// trim and effect. Changing any of them makes a new render.
String renderKey({
  required String fileName,
  required int length,
  required DateTime modified,
  required double trimStart,
  required double trimEnd,
  VoiceFxSettings? fx,
}) => sha1
    .convert(
      utf8.encode(
        jsonEncode([
          fileName,
          length,
          modified.millisecondsSinceEpoch,
          trimStart,
          trimEnd,
          fx?.toJson(),
        ]),
      ),
    )
    .toString();

class SoundRender {
  /// What plays.
  final Float32List pcm;

  /// Loudness after the effect, before the safe stage.
  final SoundAnalysis analysis;

  /// The audio was longer than [Sound.maxSeconds] and was cut.
  final bool shortened;

  const SoundRender(this.pcm, this.analysis, {this.shortened = false});
}

/// Renders [decoded] (see the top of this file). [fadeStart] / [fadeEnd]
/// fade the trim edges in and out so they don't click.
SoundRender renderDecoded(
  Float32List decoded, {
  VoiceFxSettings? fx,
  required bool safe,
  bool fadeStart = false,
  bool fadeEnd = false,
}) {
  var pcm = decoded;
  final frames = pcm.length ~/ 2;
  // A hundredth of a second of slack: ffmpeg's trims are not exact.
  final shortened = frames > maxSoundFrames + soundRate ~/ 100;
  if (frames > maxSoundFrames) {
    pcm = Float32List.fromList(
      Float32List.sublistView(pcm, 0, maxSoundFrames * 2),
    );
  } else if (fadeStart || fadeEnd) {
    pcm = Float32List.fromList(pcm);
  }
  _fade(pcm, start: fadeStart, end: fadeEnd || frames > maxSoundFrames);
  if (fx != null && fx.on) pcm = renderVoiceFx(pcm, fx);
  final analysis = measureLoudness(pcm);
  if (safe) pcm = applySafeVolume(pcm, analysis);
  return SoundRender(pcm, analysis, shortened: shortened);
}

/// [renderDecoded] on a background isolate (unless [inIsolate] is false).
Future<SoundRender> renderSound(
  Float32List decoded, {
  VoiceFxSettings? fx,
  required bool safe,
  bool fadeStart = false,
  bool fadeEnd = false,
  bool inIsolate = true,
}) {
  SoundRender run() => renderDecoded(
    decoded,
    fx: fx,
    safe: safe,
    fadeStart: fadeStart,
    fadeEnd: fadeEnd,
  );
  return inIsolate ? Isolate.run(run) : Future.sync(run);
}

void _fade(Float32List pcm, {required bool start, required bool end}) {
  final frames = pcm.length ~/ 2;
  final n = math.min(_fadeFrames, frames ~/ 2);
  for (var i = 0; i < n; i++) {
    final g = i / n;
    if (start) {
      pcm[2 * i] *= g;
      pcm[2 * i + 1] *= g;
    }
    if (end) {
      final j = frames - 1 - i;
      pcm[2 * j] *= g;
      pcm[2 * j + 1] *= g;
    }
  }
}
