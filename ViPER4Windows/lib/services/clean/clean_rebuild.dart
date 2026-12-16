// Repetition Rebuild: an AI song's own sounds, rebuilt from their
// repetitions.
//
// A song repeats itself: the same kick hundreds of times, the same bass
// bar, the same riff. An AI song generates every repetition anew, each
// with its own random damage, while the sound itself is shared. Rebuild
// sets every repetition against the others and keeps what they agree on:
//
// - Drums (clean_rebuild_drums.dart): every hit, band by band (kick,
//   snare/clap, hats), against the hits of the same sound. When a sound's
//   hits are true copies (their waveforms correlate: a sampled kick), the
//   copies' average is the clean sound and is put back on every hit
//   (clean_rebuild_events.dart: the residual is gated by the damage the
//   average took out); otherwise their spectra are compared
//   (clean_rebuild_consensus.dart).
// - Bass (clean_rebuild_notes.dart, clean_rebuild_bars.dart): every note's
//   pitch read; notes off the song's grid moved onto it, note by note;
//   then every bar against the bars that repeat it.
// - Synths ("other"): every bar against the bars that repeat it, the
//   same notes (their pitch classes, sixteenth by sixteenth) checked.
// - Vocals: only bars sung again the same, at high confidence: the same
//   spectrum, the same notes, the same words (the band levels' cepstrum,
//   sixteenth by sixteenth), the same pitch line where the voice's pitch
//   is read in both, and, frame by frame, band levels within 3.5 dB of
//   each other (else the words differ); then a gentler consensus (each copy
//   keeps its colour, its phase and its timing; only its random holes,
//   the dropouts the other takes do not have, are filled; two takes are
//   enough for that). Checked afterwards: a
//   vocal the consensus did not make more consistent is kept as it was.
//
// Safety: how far the consensus goes is scaled by how damaged the song
// sounds: the precision of its tuning (estimateTuning's strength on the
// synths and bass: the partials of real instruments sit on one grid, an AI
// song's smear around it). A song played and mixed by people (strength
// 0.85 and up) is left nearly as it is. Repetitions that do not match an
// occurrence (its typical band 6 dB off) leave it as it was; notes are
// only moved when the song's bass as a whole sits off the grid.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show analyze, estimateTuning;
import 'clean_dsp.dart';
import 'clean_dynamics.dart' show findKicks;
import 'clean_rebuild_bars.dart';
import 'clean_rebuild_consensus.dart';
import 'clean_rebuild_drums.dart';
import 'clean_rebuild_events.dart';
import 'clean_rebuild_notes.dart';
import 'clean_stemtune.dart' show bassSub;
import 'clean_vocal.dart';

/// What Rebuild did.
class RebuildReport {
  /// How damaged the song sounds (0: a clean, human-made song; 1: clearly
  /// AI), and the consensus amount used (the asked amount times this).
  double damage = 0, consensus = 0;

  /// Bass notes read, moved, and their median deviation (cents) before.
  int notes = 0, moved = 0;
  double bassCents = 0;

  /// Kick sounds rebuilt from their copies' average (sampled kicks).
  int coherentSounds = 0;

  /// Per stem: occurrences rebuilt and the band-level random difference
  /// between repetitions (dB) before and after.
  final Map<String, RbConsensusStats> stems = {};
  double seconds = 0;
  final lines = <String>[];
}

/// The tuning precision that counts as a clean song.
const rbCleanPrecision = 0.85;

/// How damaged a song sounds (0..1) from its tuning precision (the
/// strength of estimateTuning: 1 = every partial on one grid).
double damageFromPrecision(double precision) =>
    ((rbCleanPrecision - precision) / 0.25).clamp(0.0, 1.0);

/// [drums], [bass], [other] (interleaved stereo at [sr], the song's
/// stems) rebuilt at [amount] (0..1; see the top of this file). [checkpoint]
/// is awaited between the steps (it throws to stop).
Future<
  ({
    Float32List drums,
    Float32List bass,
    Float32List other,
    Float32List? vocals,
    RebuildReport report,
  })
>
rebuildStems(
  Float32List drums,
  Float32List bass,
  Float32List other,
  int sr,
  double amount, {
  Float32List? vocals,
  VocalTrack? vocalTrack,
  Future<void> Function()? checkpoint,
  void Function(String line)? log,
  double? refCents,
  double Function(double sec)? bassTarget,
  bool wholeBass = false,
}) async {
  final rep = RebuildReport();
  final clock = Stopwatch()..start();
  if (amount <= 0) {
    return (
      drums: drums,
      bass: bass,
      other: other,
      vocals: vocals,
      report: rep,
    );
  }
  final a = amount.clamp(0.0, 1.0);
  // Safety: the song's tuning precision.
  final tOther = estimateTuning(monoOf(other), sr);
  final tBass = estimateTuning(monoOf(bass), sr);
  final precision = 0.5 * (tOther.strength + tBass.strength);
  rep.damage = damageFromPrecision(precision);
  rep.consensus = a * rep.damage;
  log?.call(
    'rebuild: precision ${precision.toStringAsFixed(2)} (synths '
    '${tOther.strength.toStringAsFixed(2)}, bass '
    '${tBass.strength.toStringAsFixed(2)}), damage '
    '${rep.damage.toStringAsFixed(2)}, consensus '
    '${rep.consensus.toStringAsFixed(2)}',
  );
  await checkpoint?.call();

  // ---- the bass's sub notes onto the grid: where the other parts play
  // ([bassTarget]), else the song's tuning ([refCents]), else the synths'
  // when it is clear. Only the sub moves (under [bassSplitHz]: what the
  // notes are read on); the partials over it are the stem tuning's,
  // unless they are as far off as the stem tuning leaves alone
  // ([wholeBass]: the whole bass moves, its notes as the sub reads them).
  final ref = refCents ?? (tOther.strength >= 0.3 ? tOther.cents : 0.0);
  var b = bass;
  {
    // Read on the sub itself (the upper partials, in tune or not, would
    // pull the reading of the fundamental).
    final sub = bassSub(bass, sr);
    final notes = bassNotes(monoOf(sub), sr);
    rep.notes = notes.length;
    final plan = planBassShifts(notes, ref: ref, targetAt: bassTarget);
    rep
      ..bassCents = plan.median
      ..moved = plan.moved;
    if (plan.moved > 0 && wholeBass) {
      b = shiftNotes(bass, sr, notes, amount: a);
    } else if (plan.moved > 0) {
      final moved = shiftNotes(sub, sr, notes, amount: a);
      b = Float32List(bass.length);
      for (var i = 0; i < b.length; i++) {
        b[i] = bass[i] - sub[i] + moved[i];
      }
    }
    log?.call(
      'rebuild bass notes: ${rep.notes}, median ${rep.bassCents.toStringAsFixed(1)} '
      'cents off the grid (ref ${ref.toStringAsFixed(1)}), moved ${rep.moved}',
    );
    if (rep.moved > 0) {
      rep.lines.add(
        'Rebuild: ${rep.moved} of ${rep.notes} bass notes moved onto the '
        'key (the bass sat ${rep.bassCents.abs().toStringAsFixed(0)} cents '
        '${rep.bassCents > 0 ? 'sharp' : 'flat'})',
      );
    }
  }
  await checkpoint?.call();

  var d = drums, o = other;
  var vo = vocals;
  if (rep.consensus > 0.02) {
    // ---- drums
    final dStats = RbConsensusStats();
    d = _rebuildDrums(drums, sr, rep, dStats, log);
    finishStats(dStats);
    rep.stems['drums'] = dStats;
    log?.call('rebuild drums: $dStats');
    await checkpoint?.call();
    // ---- bars (the beat grid: the kicks' tempo when they keep one)
    final mix = Float32List(drums.length);
    for (var i = 0; i < mix.length; i++) {
      mix[i] = drums[i] + bass[i] + other[i];
    }
    final kicks = findKicks(monoOf(drums), sr);
    // (A kick under 100 BPM, one on every beat of a slow song, is no
    // hint: the bars are read at the beat tracker's own tempo there.)
    final hint = kicks.regularity >= 0.5 && kicks.bpm >= 100 ? kicks.bpm : null;
    final an = analyze(monoOf(mix), sr, bpmHint: hint);
    final starts = <int>[
      for (var i = an.downbeat; i < an.beats.length; i += 4)
        (an.beats[i] * sr).round(),
    ];
    await checkpoint?.call();
    for (final stem in ['bass', 'other']) {
      final x = stem == 'bass' ? b : other;
      // The synths' bars: the same notes too.
      final bars = barOccurrences(
        monoOf(x),
        sr,
        starts,
        minSimilarity: stem == 'other' ? rbSynthSimilarity : 0.8,
        minChroma: stem == 'other' ? rbSynthChroma : null,
      );
      final st = RbConsensusStats();
      final y = bars.linked >= 4
          ? consensusRebuild(
              x,
              bars.occ,
              n: rbBarN,
              sampleRate: sr,
              amount: rep.consensus,
              stats: st,
            )
          : x;
      finishStats(st);
      rep.stems[stem] = st;
      log?.call(
        'rebuild $stem: ${bars.linked}/${bars.occ.length} bars repeat '
        '(similarity ${bars.similarity.toStringAsFixed(2)}), $st',
      );
      if (stem == 'bass') {
        b = y;
      } else {
        o = y;
      }
      await checkpoint?.call();
    }
    // ---- vocals: only bars sung again the same (see the top of this
    // file), and gently.
    if (vocals != null && vocalTrack != null) {
      final v = rebuildVocalBars(
        vocals,
        sr,
        starts,
        vocalTrack,
        rep.consensus * rbVocalAmount,
        log: log,
      );
      rep.stems['vocals'] = v.stats;
      if (v.undone) {
        rep.lines.add(
          'Self-check: the vocal\'s repeats came out no more consistent '
          'than they went in, so the vocal is kept as it was',
        );
      }
      vo = v.audio;
      await checkpoint?.call();
    }
    final parts = [
      for (final e in rep.stems.entries)
        if (e.value.changed > 0)
          '${e.key} ${e.value.randomBefore.toStringAsFixed(1)}->'
              '${e.value.randomAfter.toStringAsFixed(1)} dB',
    ];
    if (parts.isNotEmpty) {
      rep.lines.add(
        'Rebuild: repeats made consistent (random difference between '
        'repetitions: ${parts.join(', ')})',
      );
    }
    final vs = rep.stems['vocals'];
    if (vs != null && vs.changed > 0) {
      rep.lines.add(
        'Rebuild: the vocal\'s repeated lines (sung again the same: same '
        'words, notes and pitch) made consistent with their other takes '
        '(each keeps its own timing and expression)',
      );
    }
    if (rep.coherentSounds > 0) {
      rep.lines.add(
        'Rebuild: ${rep.coherentSounds} kick sound'
        '${rep.coherentSounds == 1 ? '' : 's'} rebuilt from the average of '
        'their copies',
      );
    }
  } else {
    rep.lines.add(
      'Rebuild: the song sounds clean (its tuning is precise), its repeats '
      'are left as they are',
    );
  }
  rep.seconds = clock.elapsedMilliseconds / 1000;
  log?.call('rebuild done in ${rep.seconds.toStringAsFixed(1)} s');
  return (drums: d, bass: b, other: o, vocals: vo, report: rep);
}

/// The drums: per band, the copies' average where a sound's hits are true
/// copies (the low band only: kicks), else the consensus.
Float32List _rebuildDrums(
  Float32List x,
  int sr,
  RebuildReport rep,
  RbConsensusStats st,
  void Function(String)? log,
) {
  final bands = splitBands(x, sr, rbDrumEdges);
  final specs = [rbLow, rbMid, rbHigh];
  final out = Float32List(x.length);
  for (var bi = 0; bi < bands.length; bi++) {
    final band = bands[bi];
    Float32List? y;
    if (bi == 0) {
      // Sampled kicks: their copies' average, placed on every hit.
      final r = rebuildBand(band, sr, rbLow);
      final good = [
        for (final s in r.sounds)
          if (s.residualShare <= 0.1 && s.effective >= 12) s,
      ];
      final placedFit = [
        for (final h in r.hits)
          if (h.sound >= 0) h.fit,
      ];
      if (good.length == r.sounds.length &&
          good.isNotEmpty &&
          r.placed >= 0.5 * r.hits.length &&
          percentile(placedFit, 0.5) >= 0.9) {
        final g = gateResidual(r, sr, amount: rep.consensus);
        y = Float32List(band.length);
        for (var i = 0; i < y.length; i++) {
          y[i] = r.rebuilt[i] + g[i];
        }
        rep.coherentSounds = r.sounds.length;
        log?.call(
          'rebuild kicks: ${r.sounds.length} sampled sounds, ${r.placed} of '
          '${r.hits.length} hits from their copies\' average '
          '(${[for (final s in r.sounds) s.effective.round()].join('/')} '
          'copies)',
        );
      }
    }
    if (y == null) {
      // The kick's band needs 23 ms frames (its low notes); the snare's and
      // hats' get 12 ms ones (their attacks).
      final n = bi == 0 ? rbDrumN : rbDrumN ~/ 2;
      final occ = drumOccurrences(monoOf(band), sr, specs[bi], n: n);
      y = occ.isEmpty
          ? band
          : consensusRebuild(
              band,
              occ,
              n: n,
              sampleRate: sr,
              amount: rep.consensus,
              cutPeaks: 0.3,
              bounded: true,
              cutOnlyFrames: 1,
              stats: st,
            );
    }
    for (var i = 0; i < out.length; i++) {
      out[i] += y[i];
    }
  }
  return out;
}

/// The mean absolute difference (dB) of [a] and [b]'s 1/3-octave band
/// powers (40 Hz - 16 kHz) per 46 ms frame, over frames with sound: how
/// far a rebuild moved a stem.
double bandDistance(Float32List a, Float32List b, int sr) {
  const n = 2048;
  final fft = RbFft.of(n);
  final ma = monoOf(a), mb = monoOf(b);
  final win = Float64List(n);
  for (var i = 0; i < n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final edges = <int>[];
  for (var f = 40.0; f < 16000; f *= math.pow(2, 1 / 3)) {
    edges.add((f * n / sr).round());
  }
  final ra = Float64List(n), ia = Float64List(n);
  final rb = Float64List(n), ib = Float64List(n);
  var sum = 0.0, cnt = 0;
  for (var s = 0; s + n < ma.length; s += n) {
    for (var i = 0; i < n; i++) {
      ra[i] = ma[s + i] * win[i];
      ia[i] = 0;
      rb[i] = mb[s + i] * win[i];
      ib[i] = 0;
    }
    fft.run(ra, ia);
    fft.run(rb, ib);
    for (var q = 0; q + 1 < edges.length; q++) {
      var ea = 0.0, eb = 0.0;
      for (var k = edges[q]; k < math.max(edges[q] + 1, edges[q + 1]); k++) {
        ea += ra[k] * ra[k] + ia[k] * ia[k];
        eb += rb[k] * rb[k] + ib[k] * ib[k];
      }
      if (ea < 1e-6 && eb < 1e-6) continue;
      sum += (dbOf(ea) - dbOf(eb)).abs();
      cnt++;
    }
  }
  return cnt > 0 ? sum / cnt : 0;
}

/// The synths' bars: their notes (pitch classes per sixteenth) must
/// match this well (cosine) to count as a repetition.
const rbSynthChroma = 0.85;

/// The synths' bars: their spectra must match this well (cosine; the
/// notes are checked on their own).
const rbSynthSimilarity = 0.75;

/// The vocal's bars: spectrum, notes and words (cosines) must match
/// this well to count as the same take sung again.
const rbVocalSimilarity = 0.8, rbVocalChroma = 0.8, rbVocalTimbre = 0.8;

/// The vocal's consensus: a take whose typical band is this far (dB)
/// off its other takes, frame by frame, is not the same words (it is
/// left as it is).
const rbVocalTypicalDb = 3.5;

/// The vocal's consensus, as a share of the drums' and synths'.
const rbVocalAmount = 0.7;

/// Whether bars [p] and [q] (from [starts], sample frames; [len] the
/// song's) can carry the same pitch line in [t]: false where the voice's
/// pitch is read in both, at a dozen frames or more, and differs by over
/// 40 cents (median); the vocal guard misses much of a stem's singing, so
/// where it reads too little, the notes ([rbVocalChroma]) decide.
bool samePitchLine(VocalTrack t, List<int> starts, int p, int q, int len) {
  final hop = t.hop;
  final end = p + 1 < starts.length ? starts[p + 1] : len;
  final frames = (end - starts[p]) ~/ hop;
  if (frames < 8) return false;
  final a0 = (starts[p] / hop).round(), b0 = (starts[q] / hop).round();
  final d = <double>[];
  for (var i = 0; i < frames; i++) {
    final ka = a0 + i, kb = b0 + i;
    if (ka < 0 || kb < 0 || ka >= t.frames || kb >= t.frames) break;
    if (t.presence[ka] > 0.5 &&
        t.f0[ka] > 0 &&
        t.presence[kb] > 0.5 &&
        t.f0[kb] > 0) {
      d.add((1200 * math.log(t.f0[ka] / t.f0[kb]) / math.ln2).abs());
    }
  }
  return d.length < 12 || percentile(d, 0.5) <= 40;
}

/// The vocal stem [v] (at [sr], bars at [starts], its guard [t]) with the
/// bars it sings again the same pulled together at [amount] (see the top
/// of this file): only the holes a take has and its other takes do not
/// are filled; checked afterwards (a vocal the consensus did not make
/// more consistent, measured again, is given back: [undone]).
({Float32List audio, RbConsensusStats stats, int linked, bool undone})
rebuildVocalBars(
  Float32List v,
  int sr,
  List<int> starts,
  VocalTrack t,
  double amount, {
  void Function(String line)? log,
}) {
  final len = v.length ~/ 2;
  final st = RbConsensusStats();
  final bars = barOccurrences(
    monoOf(v),
    sr,
    starts,
    minSimilarity: rbVocalSimilarity,
    minChroma: rbVocalChroma,
    minTimbre: rbVocalTimbre,
    same: (p, q) => samePitchLine(t, starts, p, q, len),
    minRefs: 1,
  );
  Float32List run(Float32List x, double a, RbConsensusStats s) =>
      consensusRebuild(
        x,
        bars.occ,
        n: rbBarN,
        sampleRate: sr,
        amount: a,
        spread: 3,
        keepColour: 1,
        cutPeaks: 0,
        minRefs: 1,
        maxCutDb: 6,
        maxFillDb: 4,
        maxTypicalDb: rbVocalTypicalDb,
        binLo: (150 * rbBarN / sr).round(),
        binHi: (12000 * rbBarN / sr).round(),
        stats: s,
      );
  var y = v;
  var undone = false;
  if (bars.linked >= 2 && amount > 0.02) {
    y = run(v, amount, st);
    finishStats(st);
    // Self-check: the takes measured again against each other.
    if (st.changed > 0) {
      final chk = RbConsensusStats();
      run(y, 0, chk);
      finishStats(chk);
      log?.call(
        'rebuild vocals self-check: random difference '
        '${st.randomBefore.toStringAsFixed(2)} -> '
        '${chk.randomBefore.toStringAsFixed(2)} dB measured',
      );
      if (chk.randomBefore >= st.randomBefore - 0.01) {
        y = v;
        undone = true;
        st.changed = 0;
      } else {
        st.randomAfter = chk.randomBefore;
      }
    } else {
      y = v;
    }
  }
  log?.call(
    'rebuild vocals: ${bars.linked}/${bars.occ.length} bars sung again '
    'the same (similarity ${bars.similarity.toStringAsFixed(2)}), $st',
  );
  return (audio: y, stats: st, linked: bars.linked, undone: undone);
}
