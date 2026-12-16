// Cleanify's pipeline on audio in memory (steps 2-6 of clean_render.dart):
// no files, no ffmpeg, so tests and tools can run it directly.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_analysis.dart';
import 'clean_attack.dart';
import 'clean_degrain.dart';
import 'clean_kick.dart';
import 'clean_kickshape.dart';
import 'clean_kicksynth.dart';
import 'clean_studio.dart';
import 'clean_dsp.dart';
import 'clean_dynamics.dart';
import 'clean_pitch.dart';
import 'clean_rebuild.dart';
import 'clean_rebuild_notes.dart' show wrapCents;
import 'clean_spectral.dart';
import 'clean_stemtune.dart';
import 'clean_tone.dart';
import 'clean_vocal.dart';
import 'clean_voxfix.dart';
import '../zaag/zaag_analysis.dart' show analyze;
import '../zaag/zaag_kick_tune.dart' show heardTailHz;

export 'clean_analysis.dart'
    show CleanOptions, CleanStrength, KickPunchMode, KickStyle, CleanReport;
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
/// the per-stem tuning. [onStems] is given the repaired stems (drums,
/// bass, other, vocals) before the remix (for measuring tools).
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
  void Function(List<Float32List> stems)? onStems,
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
  // How much the song sounds like an AI render (its synths' codec grain
  // here, its snares' softness once the kicks are found; clean_voxfix.dart):
  // the vocal and attack repairs act only that far.
  final rawDrums = drums;
  final otherPv = peakToValley(other, sr);
  var ai = 0.0;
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
  // (the bass's partials only: its sub is Rebuild's, note by note).
  double? tuneRef;
  double Function(double sec)? bassTarget;
  var wholeBass = false;
  if (o.fixTuning) {
    await step('Tuning the stems', 0.715);
    final bassSub0 = bassSub(bass, sr);
    final bassHigh = Float32List(len);
    for (var i = 0; i < len; i++) {
      bassHigh[i] = bass[i] - bassSub0[i];
    }
    final tunings = [
      vocalTuning(heldNotes(trackPitch(vocals, sr)), seconds),
      peakTuning(bassHigh, sr),
      peakTuning(other, sr),
    ];
    final ref = tuneRef = referenceTuning(tunings);
    if (ref != null) {
      const names = ['Vocals', 'Bass', 'Synths'];
      final local = [
        for (var s = 0; s < 3; s++) localReference(tunings, s, ref),
      ];
      final corr = <List<double>>[
        for (var s = 0; s < 3; s++)
          s == 1 && !tuneBassStem
              ? List.filled(tunings[s].cents.length, 0.0)
              : stemCorrection(
                  tunings[s],
                  ref,
                  minCents: s == 0
                      ? StemTuneRef.vocalMinCents
                      : StemTuneRef.minCents,
                  local: local[s],
                ),
      ];
      corr.setAll(0, oneMovesPerWindow(corr));
      final src = [vocals, bassHigh, other];
      List<Float32List> shiftAll() => [
        for (var s = 0; s < 3; s++)
          applyStemTuning(src[s], sr, tunings[s], corr[s]),
      ];
      var shifted = shiftAll();
      var settled = tunings;
      // Checked: a stem is read again after its shift, against the others
      // after theirs; a window the shift took further from them is given
      // back (two readers can disagree; the parts must not).
      if (corr.any((c) => c.any((v) => v != 0))) {
        await checkpoint?.call();
        final after = [
          for (var s = 0; s < 3; s++)
            identical(shifted[s], src[s])
                ? tunings[s]
                : s == 0
                ? vocalTuning(heldNotes(trackPitch(shifted[0], sr)), seconds)
                : peakTuning(shifted[s], sr),
        ];
        var undone = 0;
        for (var s = 0; s < 3; s++) {
          if (identical(shifted[s], src[s])) continue;
          final k = keepConsistent(
            corr[s],
            tunings[s],
            after[s],
            local[s],
            localReference(after, s, ref),
          );
          corr[s] = k.corr;
          undone += k.undone;
        }
        if (undone > 0) {
          log?.call('stem tune: $undone windows given back (further off)');
          shifted = shiftAll();
        }
        settled = [
          for (var s = 0; s < 3; s++)
            StemTuning(
              tunings[s].times,
              [
                for (var i = 0; i < tunings[s].cents.length; i++)
                  corr[s][i] != 0 && i < after[s].cents.length
                      ? after[s].cents[i]
                      : tunings[s].cents[i],
              ],
              [
                for (var i = 0; i < tunings[s].cents.length; i++)
                  corr[s][i] != 0 && i < after[s].cents.length
                      ? after[s].strength[i]
                      : tunings[s].strength[i],
              ],
            ),
        ];
      }
      for (var s = 0; s < 3; s++) {
        final spans = correctedSpans(tunings[s], corr[s]);
        if (spans.isEmpty) continue;
        switch (s) {
          case 0:
            vocals = shifted[0];
          case 1:
            for (var i = 0; i < len; i++) {
              bass[i] = bassSub0[i] + shifted[1][i];
            }
          default:
            other = shifted[2];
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
      // The bass's partials still off the other parts all song (too far
      // for the stem tuning to tell sharp from flat): the whole bass is
      // off, and Rebuild moves it whole with its sub.
      {
        final others = localReference(settled, 1, ref);
        final b = settled[1];
        final c = <double>[], w = <double>[];
        for (var i = 0; i < b.cents.length && i < others.length; i++) {
          if (b.strength[i] <= 0) continue;
          c.add(wrapCents(b.cents[i] - others[i]));
          w.add(b.strength[i]);
        }
        if (c.length >= 6) {
          final g = circularMean(c, w);
          wholeBass = g.strength >= 0.5 && g.cents.abs() > StemTuneRef.maxCents;
          if (wholeBass) {
            log?.call(
              'bass partials ${g.cents.toStringAsFixed(1)} cents off the '
              'others all song: Rebuild moves the whole bass',
            );
          }
        }
      }
      // The bass's sub (Rebuild) goes where the other parts play, as they
      // are now (its own partials one of them: the sub is moved to them).
      final all = localReference(settled, -1, ref);
      final times = settled
          .reduce((a, b) => a.times.length >= b.times.length ? a : b)
          .times;
      bassTarget = (sec) {
        if (times.isEmpty) return ref;
        var i = 0;
        while (i + 1 < times.length && (times[i] + times[i + 1]) / 2 <= sec) {
          i++;
        }
        return all[i];
      };
    }
  }

  // ---- drums and bass: kicks first
  await step('Repairing the drums', 0.72);
  final db = Float32List(len);
  for (var i = 0; i < len; i++) {
    db[i] = drums[i] + bass[i];
  }
  // The kicks; how regular they are read on every hit too (the onset
  // finder misses many of an AI kick's hits, swelling in, and with them
  // the grid it is on).
  final kicks0 = findKicks(monoOf(db), sr);
  final hitReg = hitRegularity(
    allKickHits(kickLowMono(db, sr), sr, kicks0.onsets, kicks0.bpm),
    sr,
    kicks0.bpm,
  );
  final kicks = KickStats(
    kicks0.onsets,
    kicks0.rises,
    kicks0.bpm,
    math.max(kicks0.regularity, hitReg),
    kicks0.attackMs,
    kicks0.crestDb,
  );
  r
    ..kickAttackMs = kicks.attackMs
    ..kickCrestDb = kicks.crestDb
    ..bpm = kicks.bpm
    ..hardDance = kicks.hardDance;
  log?.call(
    'kicks ${kicks.onsets.length} at ${kicks.bpm.toStringAsFixed(1)} BPM, '
    'regular ${kicks0.regularity.toStringAsFixed(2)} (every hit '
    '${hitReg.toStringAsFixed(2)}), rise '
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
      vocals: vocals,
      vocalTrack: vocalTrack(vocals, sr, stftHop),
      checkpoint: checkpoint,
      log: log,
      refCents: tuneRef,
      bassTarget: bassTarget,
      wholeBass: wholeBass,
    );
    drums = rb.drums;
    bass = rb.bass;
    other = rb.other;
    vocals = rb.vocals ?? vocals;
    r.notes.addAll(rb.report.lines);
  }
  var replaced = false, swapped = false;
  var hitAt = const <int>[];

  // ---- the kick style (clean_kicksynth.dart): on hard dance, the kick
  // swapped for a synthesized one; other music keeps its own.
  final voice = KickVoice.of(o.kickStyle);
  if (voice != null) {
    await step('Building the new kick', 0.735);
    final dbNow = Float32List(len);
    for (var i = 0; i < len; i++) {
      dbNow[i] = drums[i] + bass[i];
    }
    final starts = kickStarts(
      monoOf(dbNow),
      sr,
      allKickHits(kickLowMono(dbNow, sr), sr, kicks.onsets, kicks.bpm),
    );
    final kind = kickRefFor(
      bpm: kicks.bpm,
      regularity: kicks.regularity,
      hits: starts.length,
    );
    if (identical(kind, KickRef.hardDance)) {
      final key = analyze(monoOf(x), sr).key;
      final res = swapKicks(
        drums,
        bass,
        sr,
        starts,
        kicks.bpm,
        voice,
        keyRoot: key.root,
        minor: key.minor,
        readTail: (seg, beat) => heardTailHz(seg, sr, beat),
        tuneCents: tuneRef ?? 0,
        depth: kickSwapDepth(o.strength),
        levelDb: switch (o.strength) {
          CleanStrength.gentle => 0.0,
          CleanStrength.auto => 0.5,
          CleanStrength.strong => 1.0,
        },
        log: log,
      );
      if (res.swapped > 0) {
        replaced = swapped = true;
        hitAt = res.onsets;
        s2.kickReplaced = res.swapped / math.max(1, res.hits);
        const names = [
          'C', 'C#', 'D', 'D#', 'E', 'F', //
          'F#', 'G', 'G#', 'A', 'A#', 'B',
        ];
        r.notes.add(
          'Kick: swapped for a synthesized ${voice.name} kick on '
          '${res.swapped} of ${res.hits} hits (its tail on the song\'s '
          'notes: ${res.notes.map((p) => names[p]).join(', ')}; '
          '${key.toString()})',
        );
      }
    } else {
      r.notes.add(
        'Kick: the song\'s own kept (the ${voice.name} kick is for hard '
        'dance: four on the floor at 135-210 BPM)',
      );
    }
  }

  if (!swapped && kickLibrary != null && wantKickReplace(kicks, o.kickPunch)) {
    final lib = await kickLibrary();
    await checkpoint?.call();
    final a = kickReplaceAmount(o.strength);
    // The punch the new attack should add: what the kick lacks against
    // mixes of its kind (clean_kickshape.dart), read on every hit.
    var raise = 0.0;
    KickShape? shape0;
    final kRef0 = kickRefFor(
      bpm: kicks.bpm,
      regularity: kicks.regularity,
      hits: 32,
    );
    if (kRef0 != null) {
      final dbNow = Float32List(len);
      for (var i = 0; i < len; i++) {
        dbNow[i] = drums[i] + bass[i];
      }
      final st = kickStarts(
        monoOf(dbNow),
        sr,
        allKickHits(kickLowMono(dbNow, sr), sr, kicks.onsets, kicks.bpm),
      );
      final sh = measureKickShape(dbNow, sr, st);
      if (sh.valid) {
        raise = math.max(0.0, kRef0.tok - KickRef.tolerance - sh.tok);
        shape0 = sh;
      }
    }
    final drums0 = Float32List.fromList(drums),
        bass0 = Float32List.fromList(bass);
    var res = replaceKicks(
      drums,
      bass,
      sr,
      kicks.onsets,
      kicks.bpm,
      lib,
      depth: a.depth,
      boostDb: a.boostDb,
      raiseTokDb: raise,
      songRoot: () => analyze(monoOf(x), sr).key.root,
      log: log,
    );
    // A new kick whose attack overshoots (its punch over 6 dB past both
    // the reference and what was wanted) is a click the master would
    // have to limit: the original kick is kept.
    if (res.replaced > 0 && kRef0 != null && shape0 != null) {
      final dbNow = Float32List(len);
      for (var i = 0; i < len; i++) {
        dbNow[i] = drums[i] + bass[i];
      }
      final after = measureKickShape(
        dbNow,
        sr,
        kickStarts(monoOf(dbNow), sr, res.onsets),
      );
      final most = math.max(kRef0.tok, shape0.tok + raise) + 6;
      if (after.valid && after.tok > most) {
        log?.call(
          'kick replacement undone: its attack overshoots (punch '
          '${after.tok.toStringAsFixed(1)} dB, at most '
          '${most.toStringAsFixed(1)})',
        );
        drums.setAll(0, drums0);
        bass.setAll(0, bass0);
        res = KickReplaceResult.none;
      }
    }
    if (res.replaced > 0) {
      replaced = true;
      hitAt = res.onsets;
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
  // Every hit of the kick, where it starts (for the bass harmonics and
  // the kick shape below).
  {
    final dbNow = Float32List(len);
    for (var i = 0; i < len; i++) {
      dbNow[i] = drums[i] + bass[i];
    }
    if (hitAt.isEmpty) {
      hitAt = allKickHits(kickLowMono(dbNow, sr), sr, kicks.onsets, kicks.bpm);
    }
    hitAt = kickStarts(monoOf(dbNow), sr, hitAt);
  }
  {
    final snaps = otherPv < 15
        ? measureSnaps(rawDrums, sr, kicks: [...hitAt]..sort())
        : AttackMeasure.none;
    ai = aiRender(otherPv, snaps.crestDb);
    log?.call(
      "AI render: the synths' peak-to-valley ${otherPv.toStringAsFixed(1)} dB, "
      "the snares' crest ${snaps.crestDb.toStringAsFixed(1)} dB, "
      'score ${ai.toStringAsFixed(2)}',
    );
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
  // The snares' and claps' attacks, where an AI render smeared them
  // (clean_attack.dart); the kicks are left to the kick stages.
  final strengthShare = switch (o.strength) {
    CleanStrength.gentle => 0.5,
    CleanStrength.auto => 0.8,
    CleanStrength.strong => 1.0,
  };
  if (ai > 0) {
    final at = restoreAttacks(
      drums,
      sr,
      lo: 1500,
      hi: 6000,
      refCrest: AttackRef.snapCrest,
      refRise: AttackRef.snapRise,
      amount: ai * strengthShare,
      kicks: [...hitAt]..sort(),
    );
    log?.call(
      'snaps: ${at.before} -> ${at.after}'
      '${at.undone ? ' (undone by the self-check)' : ''}',
    );
    if (at.changed) {
      drums = at.audio;
      r.notes.add(
        'Drums: the snares\' and claps\' smeared attacks sharpened (their '
        'rise ${at.before.riseMs.toStringAsFixed(1)} -> '
        '${at.after.riseMs.toStringAsFixed(1)} ms; a pro master\'s is 3-6), '
        'only the smear before each hit taken down; the kick left as it is',
      );
    } else if (at.undone) {
      r.notes.add(
        'Self-check: sharpening the snares\' attacks did not measure '
        'sharper, so they were left as they were',
      );
    }
  }
  await step('Repairing the bass', 0.76);
  bass = repairBass(bass, sr, o, s2, r);
  await step('Repairing the vocals', 0.79);
  final track = vocalTrack(vocals, sr, stftHop);
  r.vocalShare = track.share(0, track.frames);
  final hp0 = ai > 0 ? harshPeak(vocals, sr, track) : double.nan;
  // The AI vocal's own artifacts (clean_voxfix.dart): synth bleed moved
  // back to the synths, warble steadied, grain between the harmonics.
  {
    final vx = refineVocals(vocals, other, sr, track, ai * strengthShare);
    vx.report.log.forEach(log ?? (_) {});
    final back = vx.toOther;
    if (back != null) {
      final o2 = Float32List(len);
      for (var i = 0; i < len; i++) {
        o2[i] = other[i] + back[i];
      }
      other = o2;
    }
    vocals = vx.vocal;
    r.notes.addAll(vx.report.notes);
  }
  vocals = repairVocals(vocals, sr, o, track, s2, r, ai: ai);
  // Self-check: the vocal's harshest moments measured again.
  if (hp0.isFinite) {
    final hp1 = harshPeak(vocals, sr, track);
    log?.call(
      'vocal harshest moments: ${hp0.toStringAsFixed(1)} -> '
      '${hp1.toStringAsFixed(1)} dB',
    );
    if (hp1.isFinite && hp0 - hp1 >= 0.5) {
      r.notes.add(
        'Self-check: the vocal\'s harshest moments measured again: 2-6 kHz '
        '${hp0.toStringAsFixed(1)} -> ${hp1.toStringAsFixed(1)} dB against '
        'its body (a human vocal\'s: '
        '${StudioRef.vocalHarshCeiling.toStringAsFixed(0)})',
      );
    }
  }
  final grain = switch (o.strength) {
    CleanStrength.gentle => 0.45,
    CleanStrength.auto => 0.75,
    CleanStrength.strong => 1.0,
  };
  await step('Repairing the synths', 0.83);
  final carve = CarveBands.of(vocals, sr);
  other = repairOther(
    other,
    sr,
    o,
    track,
    carve,
    s2,
    r,
    hardDance: kicks.hardDance,
  );
  final pvIn = peakToValley(other, sr);
  other = degrain(other, sr, amount: grain * grainNeed(pvIn));
  s2.otherGrain = peakToValley(other, sr) - pvIn;
  if (s2.otherGrain >= 0.3) {
    r.notes.add(
      'Synths: AI grain between the notes cleaned '
      '(valleys ${s2.otherGrain.toStringAsFixed(1)} dB deeper)',
    );
  }

  // ---- the top end's stereo smear (side over mid, out of phase)
  {
    final said = <String>[];
    final most = 6.0 * math.min(1.0, m);
    final v = focusSmear(vocals, sr, maxDb: most);
    final o2 = focusSmear(other, sr, maxDb: most);
    final d2 = focusSmear(drums, sr, maxDb: most);
    vocals = v.audio;
    other = o2.audio;
    drums = d2.audio;
    if (v.db >= 0.5) said.add('vocals -${v.db.toStringAsFixed(1)}');
    if (o2.db >= 0.5) said.add('synths -${o2.db.toStringAsFixed(1)}');
    if (d2.db >= 0.5) said.add('drums -${d2.db.toStringAsFixed(1)}');
    if (said.isNotEmpty) {
      r.notes.add(
        'Stereo: the phasey smear on the top end focused (side over '
        '2 kHz: ${said.join(', ')} dB); it holds up in mono now',
      );
    }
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
  // 70-200 Hz punch first (an EQ cannot lift what is not there). Not in
  // hard dance: there the sub is the kick's own tail, and its harmonics,
  // held through every tail (or flamming under the hit), are the boom
  // that muddies the kick.
  if (dance && !kicks.hardDance) {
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
      final h = subHarmonics(bass, sr, kicks: hitAt);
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
  TonePlan toneFor(Set<int> skip) => planTone(
    [drums, bass, other, vocals],
    sr,
    dance: dance,
    hardDance: kicks.hardDance,
    amount: toneAmount,
    vocalOk: s2.vocalHarsh <= StudioRef.vocalHarsh + 1,
    maxPunchDb: swapped ? 1.5 : double.infinity,
    skipSections: skip,
  );
  var tone = toneFor(const {});
  s2.tone = tone.correction;
  log?.call(
    'tone ${tone.target.name}: measured '
    '${tone.measured.map((v) => v.toStringAsFixed(1)).join(' ')}; '
    'correction ${tone.correction.map((v) => v.toStringAsFixed(1)).join(' ')}',
  );
  if (tone.any) {
    await step('Checking the tone', 0.855);
    final pre = [drums, bass, other, vocals];
    List<Float32List> applied(TonePlan t) => [
      for (var s = 0; s < 4; s++) applyTone(pre[s], sr, t, s),
    ];
    var done = applied(tone);
    // Self-check: the stems measured again; a section whose own fix came
    // out further off its target than it was keeps the song's.
    var chk = checkTone(tone, done, sr);
    if (chk.worse.isNotEmpty) {
      final undone = [
        for (final sc in tone.sections)
          if (chk.worse.contains(sc.start))
            '${clockOf(sc.start * tone.hopSec)}-'
                '${clockOf(sc.end * tone.hopSec)}',
      ];
      tone = toneFor(chk.worse);
      done = applied(tone);
      chk = checkTone(tone, done, sr);
      r.notes.add(
        'Self-check: the tone fix for ${undone.join(', ')} came out '
        'further off target than it went in, so there the song keeps its '
        'overall balance',
      );
      log?.call('tone self-check: undone ${undone.join(', ')}');
    }
    drums = done[0];
    bass = done[1];
    other = done[2];
    vocals = done[3];
    log?.call(
      'tone self-check: off target ${chk.before.toStringAsFixed(2)} -> '
      '${chk.after.toStringAsFixed(2)} dB',
    );
    if (chk.before - chk.after >= 0.2) {
      r.notes.add(
        'Self-check: tone measured again after the fix: '
        '${chk.before.toStringAsFixed(1)} dB off the ${tone.target.name} '
        'balance before, ${chk.after.toStringAsFixed(1)} dB after',
      );
    }
    final parts = toneWords(tone.correction);
    if (parts.isNotEmpty) {
      r.notes.add('Tone (${tone.target.name} balance): ${parts.join(', ')}');
    }
    for (final sc in tone.sections) {
      final t0 = sc.start * tone.hopSec, t1 = sc.end * tone.hopSec;
      log?.call(
        'tone section ${clockOf(t0)}-${clockOf(t1)}: measured '
        '${sc.measured.map((v) => v.toStringAsFixed(1)).join(' ')}; '
        'correction ${sc.correction.map((v) => v.toStringAsFixed(1)).join(' ')}',
      );
      final w = toneWords(sc.correction);
      if (w.isEmpty) continue;
      r.notes.add(
        'Tone: ${clockOf(t0)}-${clockOf(t1)} balanced on its own, as its '
        'balance differs from the rest (${w.join(', ')})'
        '${sc.levelDb.abs() >= 0.3 ? '; its loudness kept' : ''}',
      );
    }
  }

  // ---- the kick's shape against its kind's reference (after the tone:
  // what is measured is what goes out)
  final kRef = kickRefFor(
    bpm: kicks.bpm,
    regularity: kicks.regularity,
    hits: hitAt.length,
  );
  if (kRef != null && !swapped) {
    await step('Shaping the kick', 0.86);
    final dbNow = Float32List(len);
    for (var i = 0; i < len; i++) {
      dbNow[i] = drums[i] + bass[i];
    }
    final before = measureKickShape(dbNow, sr, hitAt);
    final plan = planKickShape(before, kRef, switch (o.strength) {
      CleanStrength.gentle => 0.5,
      CleanStrength.auto => 0.8,
      CleanStrength.strong => 1.0,
    });
    log?.call(
      'kick shape: $before; ${kRef.name} reference tok '
      '${kRef.tok.toStringAsFixed(1)}, boom ${kRef.boom.toStringAsFixed(1)}, '
      'ring ${kRef.ring.toStringAsFixed(1)}; punch +'
      '${plan.tokDb.toStringAsFixed(1)}, boom -${plan.boomDb.toStringAsFixed(1)}, '
      'ring -${plan.ringDb.toStringAsFixed(1)} dB',
    );
    if (plan.any) {
      // Hard dance: the kick's tail is in the bass stem too (it is the
      // bass); elsewhere the bass between the kicks is a part of its own.
      final hard = identical(kRef, KickRef.hardDance);
      shapeKicks(drums, sr, hitAt, plan);
      if (hard) shapeKicks(bass, sr, hitAt, plan);
      if (log != null) {
        for (var i = 0; i < len; i++) {
          dbNow[i] = drums[i] + bass[i];
        }
        log('kick shape after: ${measureKickShape(dbNow, sr, hitAt)}');
      }
      s2.kickTok = plan.tokDb;
      s2.kickBoom = plan.boomDb;
      s2.kickRing = plan.ringDb;
      final parts = [
        if (plan.tokDb >= 0.5)
          'attack punch +${plan.tokDb.toStringAsFixed(1)} dB',
        if (plan.boomDb >= 0.5)
          'tail boom -${plan.boomDb.toStringAsFixed(1)} dB',
        if (plan.ringDb >= 0.5)
          'tail ring -${plan.ringDb.toStringAsFixed(1)} dB',
      ];
      r.notes.add(
        'Kick: shaped like a ${kRef.name} kick (${parts.join(', ')})',
      );
    }
  }

  onStems?.call([drums, bass, other, vocals]);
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
  // The kick's part of the mix (the drums and bass), glued alike.
  final kickPart = Float32List(len);
  for (var i = 0; i < len; i++) {
    kickPart[i] = drums[i] + bass[i];
  }
  s2.glueDb = glue(out, sr, maxDb: 1 + 0.5 * m, also: kickPart);
  // Self-check: the mix's top end in mono, before (the song as it came)
  // and after.
  {
    final was = sideOverMid(x, sr, 2000, 20000);
    final now = sideOverMid(out, sr, 2000, 20000);
    log?.call(
      'mono check: side over 2 kHz ${was.toStringAsFixed(1)} -> '
      '${now.toStringAsFixed(1)} dB under the mid',
    );
    if (was - now >= 0.5) {
      r.notes.add(
        'Self-check: the top end folds to mono better (its out-of-phase '
        'side ${(-was).toStringAsFixed(1)} -> ${(-now).toStringAsFixed(1)} dB '
        'under the mid)',
      );
    }
  }
  r.studioLog = s2.toLog();
  log?.call(
    'studio ${s2.toLog().map((k, v) => MapEntry(k, v.toStringAsFixed(2)))}',
  );
  if (!levelIt) return (audio: out, report: r);
  await step('Mastering', 0.9);
  final limitScale = kicks.onsets.length >= 20 && !replaced
      ? 0.25 + 0.75 * kicks.crestWeakness
      : 1.0;
  final dp = holdDrumPeaks(
    out,
    kickPart,
    sr,
    targetLufs: o.studioTargetLufs,
    ceilingDb: cleanCeilingDb - 0.5,
    limitRoomDb: math.min(o.maxLimitDb, 2.0) * limitScale,
    maxDb:
        (kicks.hardDance
            ? 3.0
            : dance
            ? 2.0
            : 1.0) *
        limitScale *
        math.min(1.0, m),
  );
  if (dp.mostDb >= 0.3) {
    r.notes.add(
      'Drums: their peaks held on the drum bus (up to '
      '${dp.mostDb.toStringAsFixed(1)} dB, '
      '${(dp.share * 100).toStringAsFixed(0)}% of the time), so the song '
      'gets loud without the limiter ducking the vocal and synths on '
      'every hit',
    );
  }
  final mr = master(
    out,
    sr,
    targetLufs: o.studioTargetLufs,
    ceilingDb: cleanCeilingDb - 0.5,
    maxLimitDb: math.min(o.maxLimitDb, 2.0),
    raiseLimitScale: limitScale,
    lookMs: 5,
    releaseMs: 150,
  );
  r.lufsIn = mr.lufsIn;
  r.gainDb = mr.gainDb;
  r.limitDb = mr.limitDb;
  log?.call(
    'master: drum peaks -${dp.mostDb.toStringAsFixed(1)} dB '
    '(${(dp.share * 100).toStringAsFixed(1)}%), gain '
    '${mr.gainDb.toStringAsFixed(1)}, limiter mean '
    '${mr.meanLimitDb.toStringAsFixed(2)} most ${mr.limitDb.toStringAsFixed(1)} dB',
  );
  r.notes.add(
    mr.gainDb.abs() >= 0.5
        ? 'Level: ${mr.gainDb > 0 ? 'up' : 'down'} '
              '${mr.gainDb.abs().toStringAsFixed(1)} dB '
              '(it was ${mr.lufsIn.toStringAsFixed(1)} LUFS), peaks held '
              'under -1 dBTP (the limiter working '
              '${(-mr.meanLimitDb).toStringAsFixed(1)} dB on average)'
        : 'Level: kept, peaks held under -1 dBTP',
  );
  return (audio: out, report: r);
}

/// How much of the old kick a kick style's swap takes out, per strength.
double kickSwapDepth(CleanStrength s) => switch (s) {
  CleanStrength.gentle => 0.85,
  CleanStrength.auto => 0.92,
  CleanStrength.strong => 0.97,
};

/// A tone correction (dB per band of toneBands) in words: the largest
/// move per region.
List<String> toneWords(List<double> corr) {
  final parts = <String>[];
  void say(String what, int a, int b) {
    var c = 0.0;
    for (var i = a; i <= b; i++) {
      if (corr[i].abs() > c.abs()) c = corr[i];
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
  return parts;
}
