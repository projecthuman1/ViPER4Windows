// Cleanify's pipeline on audio in memory (steps 2-6 of clean_render.dart):
// no files, no ffmpeg, so tests and tools can run it directly.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_analysis.dart';
import 'clean_degrain.dart';
import 'clean_kick.dart';
import 'clean_studio.dart';
import 'clean_dsp.dart';
import 'clean_dynamics.dart';
import 'clean_pitch.dart';
import 'clean_rebuild.dart';
import 'clean_spectral.dart';
import 'clean_stemtune.dart';
import 'clean_tone.dart';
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
/// for when it is wanted). [tuneBassStem] false leaves the bass out of
/// the per-stem tuning.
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
  bool tuneBassStem = true,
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

  // ---- per-stem tuning: a part off the others is brought back to them
  if (o.fixTuning) {
    await step('Tuning the stems', 0.715);
    final tunings = [
      vocalTuning(heldNotes(trackPitch(vocals, sr)), seconds),
      peakTuning(bass, sr),
      peakTuning(other, sr),
    ];
    final ref = referenceTuning(tunings);
    if (ref != null) {
      const names = ['Vocals', 'Bass', 'Synths'];
      for (var s = 0; s < 3; s++) {
        // The bass is a step of its own: Repetition Rebuild tunes it note
        // by note when it is on.
        if (s == 1 && (!tuneBassStem || o.rebuild > 0)) continue;
        final corr = stemCorrection(
          tunings[s],
          ref,
          minCents: s == 0 ? StemTuneRef.vocalMinCents : StemTuneRef.minCents,
        );
        final spans = correctedSpans(tunings[s], corr);
        if (spans.isEmpty) continue;
        await checkpoint?.call();
        final shifted = applyStemTuning(
          [vocals, bass, other][s],
          sr,
          tunings[s],
          corr,
        );
        switch (s) {
          case 0:
            vocals = shifted;
          case 1:
            bass = shifted;
          default:
            other = shifted;
        }
        s2.stemTuned++;
        final where = spans
            .map(
              (p) =>
                  '${clockOf(p.start)}-${clockOf(p.end)} '
                  '${p.cents >= 0 ? '+' : ''}${p.cents.round()}',
            )
            .join(', ');
        r.notes.add('${names[s]}: back in tune with the song ($where cents)');
        log?.call(
          'stem tune ${names[s]} ref ${ref.toStringAsFixed(1)}: $where',
        );
      }
    }
  }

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
  final grain = switch (o.strength) {
    CleanStrength.gentle => 0.45,
    CleanStrength.auto => 0.75,
    CleanStrength.strong => 1.0,
  };
  await step('Repairing the synths', 0.83);
  final carve = CarveBands.of(vocals, sr);
  other = repairOther(other, sr, o, track, carve, s2, r);
  final pvIn = peakToValley(other, sr);
  other = degrain(other, sr, amount: grain * grainNeed(pvIn));
  s2.otherGrain = peakToValley(other, sr) - pvIn;
  if (s2.otherGrain >= 0.3) {
    r.notes.add(
      'Synths: AI grain between the notes cleaned '
      '(valleys ${s2.otherGrain.toStringAsFixed(1)} dB deeper)',
    );
  }

  // ---- tonal balance against the genre's target
  await step('Balancing the tone', 0.85);
  final dance =
      kicks.onsets.length >= 32 &&
      kicks.regularity >= 0.5 &&
      kicks.bpm >= 110 &&
      kicks.bpm <= 210;
  final toneAmount = switch (o.strength) {
    CleanStrength.gentle => 0.6,
    CleanStrength.auto => 1.0,
    CleanStrength.strong => 1.2,
  };
  // Dance with a sub that is all fundamental: its harmonics fill the
  // 70-200 Hz punch first (an EQ cannot lift what is not there).
  if (dance) {
    final pre = planTone([drums, bass, other, vocals], sr, dance: true);
    final t = pre.target;
    // (Only when the 80 Hz band itself is short: the harmonics land there.)
    var short = 0.0;
    for (var b = 1; b <= 2; b++) {
      short += math.max(0.0, t.level[b] - pre.measured[b]) / 2;
    }
    if (pre.measured[1] >= t.level[1]) short = 0;
    final want = math.min(short * 0.8 * toneAmount, 7.0);
    if (want >= 0.5) {
      final h = subHarmonics(bass, sr, kicks: kicks.onsets);
      final g = harmonicsGain([drums, bass, other, vocals], h, sr, pre, want);
      if (g > 0) {
        for (var i = 0; i < len; i++) {
          bass[i] += g * h[i];
        }
        s2.subHarm = want;
        r.notes.add(
          'Bass: its harmonics brought out (punch at 70-200 Hz, '
          '+${want.toStringAsFixed(1)} dB)',
        );
      }
    }
  }
  final tone = planTone(
    [drums, bass, other, vocals],
    sr,
    dance: dance,
    amount: toneAmount,
    vocalOk: s2.vocalHarsh <= StudioRef.vocalHarsh + 1,
  );
  s2.tone = tone.correction;
  log?.call(
    'tone ${tone.target.name}: measured '
    '${tone.measured.map((v) => v.toStringAsFixed(1)).join(' ')}; '
    'correction ${tone.correction.map((v) => v.toStringAsFixed(1)).join(' ')}',
  );
  if (tone.any) {
    drums = applyTone(drums, sr, tone, 0);
    bass = applyTone(bass, sr, tone, 1);
    other = applyTone(other, sr, tone, 2);
    vocals = applyTone(vocals, sr, tone, 3);
    final parts = <String>[];
    void say(String what, int a, int b) {
      var c = 0.0;
      for (var i = a; i <= b; i++) {
        if (tone.correction[i].abs() > c.abs()) c = tone.correction[i];
      }
      if (c.abs() >= 0.5) {
        parts.add('$what ${c > 0 ? '+' : ''}${c.toStringAsFixed(1)} dB');
      }
    }

    say('sub', 0, 0);
    say('punch (70-200 Hz)', 1, 2);
    say('low mids (250-900 Hz)', 3, 4);
    say('mids', 5, 6);
    say('presence and air', 7, 8);
    if (parts.isNotEmpty) {
      r.notes.add('Tone (${tone.target.name} balance): ${parts.join(', ')}');
    }
  }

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
        ((StudioRef.vocalClarity - clarity) * 0.5).clamp(0.0, 3.5) *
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
    targetLufs: o.studioTargetLufs,
    ceilingDb: cleanCeilingDb - 0.5,
    maxLimitDb: math.min(o.maxLimitDb, 2.0),
    raiseLimitScale: kicks.onsets.length >= 20 && !replaced
        ? 0.25 + 0.75 * kicks.crestWeakness
        : 1,
    lookMs: 5,
    releaseMs: 150,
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
