// Cleanify's pipeline on audio in memory (steps 2-6 of clean_render.dart):
// no files, no ffmpeg, so tests and tools can run it directly.

import 'dart:typed_data';

import 'clean_analysis.dart';
import 'clean_dsp.dart';
import 'clean_dynamics.dart';
import 'clean_pitch.dart';
import 'clean_spectral.dart';
import 'clean_vocal.dart';

export 'clean_analysis.dart'
    show CleanOptions, CleanStrength, KickPunchMode, CleanReport;

/// Cleanify works at this rate (most AI songs come at 48 kHz).
const cleanSampleRate = 48000;

/// The true peak a saved file may have (dBTP).
const cleanCeilingDb = -1.0;

/// A cancelled job.
class CleanCancelled implements Exception {
  const CleanCancelled();
  @override
  String toString() => 'Cancelled';
}

/// Progress: a step's name and the fraction done (0..1).
typedef CleanProgress = void Function(String step, double fraction);

/// [stereo] (interleaved, at [sr]) cleaned per [o] (see the top of this
/// file, steps 2-6; [levelIt] false: without the last, the level). [checkpoint]
/// is awaited between the steps (it throws to stop). Returns the audio and
/// what was done.
Future<({Float32List audio, CleanReport report})> cleanAudio(
  Float32List stereo,
  int sr,
  CleanOptions o, {
  CleanProgress? progress,
  Future<void> Function()? checkpoint,
  bool levelIt = true,
}) async {
  final r = CleanReport();
  Future<void> step(String s, double f) async {
    progress?.call(s, f);
    await checkpoint?.call();
  }

  var x = stereo;
  final seconds = x.length / 2 / sr;
  await step('Reading the tuning', 0.08);
  final curve = readTuning(monoOf(x), sr);
  final shift = planTuning(curve, o, r, seconds);
  if (shift != null) {
    await step('Fixing the tuning', 0.15);
    x = shiftPitch(x, sr, shift);
  }
  await step('Listening for vocals', 0.4);
  final vocal = vocalTrack(x, sr, stftHop);
  await step('Measuring the mix', 0.48);
  final stats = measureSpectrum(x, sr);
  // The kicks (the spectral pass keeps every hit at its time).
  final kicks = findKicks(monoOf(x), sr);
  final plan = planSpectrum(
    stats,
    vocal,
    o,
    r,
    kicks: kicks.onsets,
    hardDance: kicks.hardDance,
  );
  await step('Cleaning', 0.56);
  x = cleanSpectrum(x, sr, plan, stats, vocal);
  await step('Sharpening', 0.74);
  final sp = planSharpen(kicks, o, r);
  x = sharpen(x, sr, sp, vocal);
  if (!levelIt) return (audio: x, report: r);
  await step('Mastering', 0.84);
  final m = master(
    x,
    sr,
    targetLufs: o.targetLufs,
    ceilingDb: cleanCeilingDb - 0.5,
    // Kicks that already stand out keep their crest: the limiter gets a
    // quarter of the room (the song stays a little quieter instead).
    maxLimitDb: o.maxLimitDb,
    raiseLimitScale: kicks.onsets.length >= 20
        ? 0.25 + 0.75 * kicks.crestWeakness
        : 1,
  );
  r.lufsIn = m.lufsIn;
  r.gainDb = m.gainDb;
  r.limitDb = m.limitDb;
  if (m.gainDb.abs() >= 0.5) {
    r.notes.add(
      'Level: ${m.gainDb > 0 ? 'up' : 'down'} '
      '${m.gainDb.abs().toStringAsFixed(1)} dB '
      '(it was ${m.lufsIn.toStringAsFixed(1)} LUFS), peaks held under -1 dBTP',
    );
  } else {
    r.notes.add('Level: kept, peaks held under -1 dBTP');
  }
  return (audio: x, report: r);
}
