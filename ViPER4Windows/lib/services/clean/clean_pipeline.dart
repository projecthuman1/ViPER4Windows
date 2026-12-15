// Cleanify's pipeline on audio in memory (steps 2-6 of clean_render.dart):
// no files, no ffmpeg, so tests and tools can run it directly.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_analysis.dart';
import 'clean_kick.dart';
import 'clean_studio.dart';
import 'clean_dsp.dart';
import 'clean_dynamics.dart';
import 'clean_pitch.dart';
import 'clean_rebuild.dart';
import 'clean_spectral.dart';
import 'clean_vocal.dart';
import '../zaag/zaag_analysis.dart' show analyze;

export 'clean_analysis.dart'
    show CleanOptions, CleanStrength, KickPunchMode, CleanReport;
export 'clean_kick.dart' show LibraryKick;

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

/// Splits the song (interleaved stereo at [stemSampleRate]) into the
/// model's stems (drums, bass, other, vocals), reporting the share done.
typedef StemSplitter =
    Future<List<Float32List>> Function(
      Float32List stereo,
      void Function(double done) progress,
    );

/// How far the kick replacement goes per strength: the share of the
/// original attack taken out, and the new attack's level over it (dB).
({double depth, double boostDb}) kickReplaceAmount(CleanStrength s) =>
    switch (s) {
      CleanStrength.gentle => (depth: 0.5, boostDb: 0.5),
      CleanStrength.auto => (depth: 0.75, boostDb: 1.5),
      CleanStrength.strong => (depth: 0.9, boostDb: 2.5),
    };

/// Whether Studio replaces the kicks: Off never, On whenever there are
/// enough kicks, Auto only on confident hard dance (four on the floor at
/// 135-210 BPM, most gaps on the grid) whose kicks are soft.
bool wantKickReplace(KickStats k, KickPunchMode mode) => switch (mode) {
  KickPunchMode.off => false,
  KickPunchMode.on => k.onsets.length >= 16,
  KickPunchMode.auto =>
    k.hardDance && k.onsets.length >= 32 && k.weakness > 0.2,
};

/// Cleanify Studio (see clean_studio.dart) on [stereo] at [sr] (the
/// model's rate): tuning, stems ([split]), per-stem repair, remix,
/// master. [kickLibrary] gives the kicks for the replacement (only asked
/// for when it is wanted).
Future<({Float32List audio, CleanReport report})> studioAudio(
  Float32List stereo,
  int sr,
  CleanOptions o,
  StemSplitter split, {
  Future<List<LibraryKick>> Function()? kickLibrary,
  CleanProgress? progress,
  Future<void> Function()? checkpoint,
  bool levelIt = true,
  void Function(String line)? log,
}) async {
  final r = CleanReport()..studio = true;
  final s2 = StudioReport();
  final m = o.amount;
  Future<void> step(String s, double f) async {
    progress?.call(s, f);
    await checkpoint?.call();
  }

  var x = stereo;
  final n = x.length ~/ 2;
  final seconds = n / sr;
  await step('Reading the tuning', 0.04);
  final curve = readTuning(monoOf(x), sr);
  final shift = planTuning(curve, o, r, seconds);
  if (shift != null) {
    await step('Fixing the tuning', 0.07);
    x = shiftPitch(x, sr, shift);
  }
  await step('Separating stems 0%', 0.1);
  final clock = Stopwatch()..start();
  final stems = await split(x, (d) {
    progress?.call('Separating stems ${(d * 100).floor()}%', 0.1 + 0.6 * d);
  });
  r.separateSec = clock.elapsedMilliseconds / 1000;
  var drums = stems[0], bass = stems[1], other = stems[2], vocals = stems[3];
  final len = x.length;
  final residual = Float32List(len);
  var eMix = 0.0, eRes = 0.0;
  for (var i = 0; i < len; i++) {
    final v = x[i] - drums[i] - bass[i] - other[i] - vocals[i];
    residual[i] = v;
    eMix += x[i] * x[i];
    eRes += v * v;
  }
  s2.residualDb = dbOf(eRes) - dbOf(eMix);
  r.notes.add(
    'Stems: separated in ${r.separateSec.toStringAsFixed(0)} s '
    '(what the model missed, ${(-s2.residualDb).toStringAsFixed(0)} dB down, '
    'is kept)',
  );

  // ---- drums and bass: kicks first
  await step('Repairing the drums', 0.72);
  final db = Float32List(len);
  for (var i = 0; i < len; i++) {
    db[i] = drums[i] + bass[i];
  }
  final kicks = findKicks(monoOf(db), sr);
  r
    ..kickAttackMs = kicks.attackMs
    ..kickCrestDb = kicks.crestDb
    ..bpm = kicks.bpm
    ..hardDance = kicks.hardDance;
  log?.call(
    'kicks ${kicks.onsets.length} at ${kicks.bpm.toStringAsFixed(1)} BPM, '
    'regular ${kicks.regularity.toStringAsFixed(2)}, rise '
    '${kicks.attackMs.toStringAsFixed(0)} ms, crest '
    '${kicks.crestDb.toStringAsFixed(1)} dB',
  );
  // ---- Repetition Rebuild (clean_rebuild.dart): the repeated sounds
  // rebuilt from their repetitions, before the per-stem repair (the kicks
  // are read first: whether the kick is replaced is the song's own call).
  if (o.rebuild > 0) {
    await step('Rebuilding the repeats', 0.73);
    final rb = await rebuildStems(
      drums,
      bass,
      other,
      sr,
      o.rebuild,
      checkpoint: checkpoint,
      log: log,
    );
    drums = rb.drums;
    bass = rb.bass;
    other = rb.other;
    r.notes.addAll(rb.report.lines);
  }
  var replaced = false;
  if (kickLibrary != null && wantKickReplace(kicks, o.kickPunch)) {
    final lib = await kickLibrary();
    await checkpoint?.call();
    final a = kickReplaceAmount(o.strength);
    final res = replaceKicks(
      drums,
      bass,
      sr,
      kicks.onsets,
      kicks.bpm,
      lib,
      depth: a.depth,
      boostDb: a.boostDb,
      songRoot: () => analyze(monoOf(x), sr).key.root,
      log: log,
    );
    if (res.replaced > 0) {
      replaced = true;
      s2.kickReplaced = res.replaced / math.max(1, res.hits);
      r.kickPunch = res.depth;
      r.notes.add(
        'Kick: ${res.depth >= 0.75 ? 'replaced' : 'reinforced'} on '
        '${res.replaced} of ${res.hits} hits with "${res.kickName}" '
        '(tuned ${res.semis >= 0 ? '+' : ''}${res.semis.toStringAsFixed(2)} '
        'semitones to the original\'s tail)',
      );
      log?.call('kick replaced ${res.replaced}/${res.hits}');
    }
  }
  // The drums' own transients (the kick's low lift only when it was not
  // replaced: a library kick is punchy already).
  drums = repairDrums(
    drums,
    sr,
    o,
    replaced ? KickStats(const [], const [], kicks.bpm, 0, 20, 9) : kicks,
    s2,
    r,
  );
  await step('Repairing the bass', 0.76);
  bass = repairBass(bass, sr, o, s2, r);
  await step('Repairing the vocals', 0.79);
  final track = vocalTrack(vocals, sr, stftHop);
  r.vocalShare = track.share(0, track.frames);
  vocals = repairVocals(vocals, sr, o, track, s2, r);
  await step('Repairing the synths', 0.83);
  final carve = CarveBands.of(vocals, sr);
  other = repairOther(other, sr, o, track, carve, s2, r);

  // ---- remix
  await step('Remixing', 0.87);
  final backing = Float32List(len);
  for (var i = 0; i < len; i++) {
    backing[i] = drums[i] + bass[i] + other[i];
  }
  final clarity = vocalClarity(vocals, backing, track, sr);
  s2.clarity = clarity.isFinite ? clarity : 0;
  var vGain = 0.0;
  if (clarity.isFinite && r.vocalShare > 0.05) {
    vGain =
        ((StudioRef.vocalClarity - clarity) * 0.5).clamp(0.0, 2.0) *
        math.min(1.0, m);
  }
  s2.vocalGainDb = vGain;
  if (vGain >= 0.3) {
    r.notes.add('Vocal: ${vGain.toStringAsFixed(1)} dB up (it was masked)');
  }
  final gv = fromDb(vGain);
  final out = Float32List(len);
  for (var i = 0; i < len; i++) {
    out[i] = backing[i] + gv * vocals[i] + residual[i];
  }
  s2.glueDb = glue(out, sr, maxDb: 1 + 0.5 * m);
  r.studioLog = s2.toLog();
  log?.call(
    'studio ${s2.toLog().map((k, v) => MapEntry(k, v.toStringAsFixed(2)))}',
  );
  if (!levelIt) return (audio: out, report: r);
  await step('Mastering', 0.9);
  final mr = master(
    out,
    sr,
    targetLufs: o.targetLufs,
    ceilingDb: cleanCeilingDb - 0.5,
    maxLimitDb: o.maxLimitDb,
    raiseLimitScale: kicks.onsets.length >= 20 && !replaced
        ? 0.25 + 0.75 * kicks.crestWeakness
        : 1,
  );
  r.lufsIn = mr.lufsIn;
  r.gainDb = mr.gainDb;
  r.limitDb = mr.limitDb;
  r.notes.add(
    mr.gainDb.abs() >= 0.5
        ? 'Level: ${mr.gainDb > 0 ? 'up' : 'down'} '
              '${mr.gainDb.abs().toStringAsFixed(1)} dB '
              '(it was ${mr.lufsIn.toStringAsFixed(1)} LUFS), peaks held '
              'under -1 dBTP'
        : 'Level: kept, peaks held under -1 dBTP',
  );
  return (audio: out, report: r);
}
