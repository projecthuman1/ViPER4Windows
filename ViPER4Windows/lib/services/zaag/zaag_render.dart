// Zaagify: turns a song into an uptempo edit with zaag kicks.
//
// Plan: choose the tempo, decide where kicks go (loud parts, with a kick
// roll and a short stop before every drop), tune the kick to the song's key.
// Render: high-pass the song under the kicks, duck it after every kick
// (sidechain), lay the kicks on the beat grid and master it.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_analysis.dart';

enum KickAmount {
  drops('Drops only'),
  auto('Auto'),
  whole('Whole song');

  final String label;
  const KickAmount(this.label);
}

enum TempoFeel {
  auto('Auto'),
  full('Full speed'),
  half('Half-time'),
  keep('Keep song speed');

  final String label;
  const TempoFeel(this.label);

  String get help => switch (this) {
    TempoFeel.auto =>
      'Full speed or half-time, whichever changes the song least.',
    TempoFeel.full =>
      'The song speeds up to the kick tempo (one kick per beat).',
    TempoFeel.half =>
      'The song plays at half the kick tempo (two kicks per beat), so vocals stay closer to normal speed.',
    TempoFeel.keep =>
      'The song keeps its speed; kicks go on every beat or half beat.',
  };
}

class ZaagOptions {
  double targetBpm;

  TempoFeel feel;

  /// true = speed up like a "sped up" edit (pitch rises with the tempo);
  /// false = keep the vocals at their original pitch.
  bool pitchWithSpeed;
  KickAmount amount;
  double kickVolume; // 0..1.5
  double sidechain; // 0..1, how far the song ducks under each kick
  bool builds; // kick roll before each drop
  bool dropStops; // short silence right before each drop

  ZaagOptions({
    this.targetBpm = 200,
    this.feel = TempoFeel.auto,
    this.pitchWithSpeed = false,
    this.amount = KickAmount.auto,
    this.kickVolume = 1.0,
    this.sidechain = 0.7,
    this.builds = true,
    this.dropStops = true,
  });

  Map<String, dynamic> toJson() => {
    'targetBpm': targetBpm,
    'feel': feel.name,
    'pitchWithSpeed': pitchWithSpeed,
    'amount': amount.name,
    'kickVolume': kickVolume,
    'sidechain': sidechain,
    'builds': builds,
    'dropStops': dropStops,
  };

  factory ZaagOptions.fromJson(Map j) => ZaagOptions(
    targetBpm: ((j['targetBpm'] as num?)?.toDouble() ?? 200).clamp(160, 240),
    feel: TempoFeel.values.firstWhere(
      (f) => f.name == j['feel'],
      orElse: () => TempoFeel.auto,
    ),
    pitchWithSpeed: j['pitchWithSpeed'] as bool? ?? false,
    amount: KickAmount.values.firstWhere(
      (a) => a.name == j['amount'],
      orElse: () => KickAmount.auto,
    ),
    kickVolume: ((j['kickVolume'] as num?)?.toDouble() ?? 1).clamp(0, 1.5),
    sidechain: ((j['sidechain'] as num?)?.toDouble() ?? 0.7).clamp(0, 1),
    builds: j['builds'] as bool? ?? true,
    dropStops: j['dropStops'] as bool? ?? true,
  );
}

// ---------------------------------------------------------------- tempo

class TempoPlan {
  final double speed; // playback speed factor for the song
  final int kicksPerBeat; // kicks per song beat (1 or 2)
  const TempoPlan(this.speed, this.kicksPerBeat);
  double kickBpm(double songBpm) => songBpm * speed * kicksPerBeat;
}

/// How a song at [songBpm] reaches [target] BPM: one kick per song beat
/// (song sped up to the kick tempo) or two (song at half the kick tempo).
/// Auto keeps the speed change small and leans towards speeding up, since
/// slowing a song down drains its energy.
TempoPlan chooseTempo(
  double songBpm,
  double target, {
  TempoFeel feel = TempoFeel.auto,
}) {
  // Speed factors outside this range sound broken; a song far outside it
  // was probably detected at half or double its tempo.
  double fit(int k) => (target / (songBpm * k)).clamp(0.5, 2.0);
  switch (feel) {
    case TempoFeel.full:
      return TempoPlan(fit(1), 1);
    case TempoFeel.half:
      return TempoPlan(fit(2), 2);
    case TempoFeel.keep:
      final k = (songBpm * 2 - target).abs() < (songBpm - target).abs() ? 2 : 1;
      return TempoPlan(1, k);
    case TempoFeel.auto:
      TempoPlan? best;
      var bestCost = double.infinity;
      for (final k in [1, 2]) {
        final s = target / (songBpm * k);
        if (s < 0.75 || s > 1.7) continue;
        final ls = math.log(s).abs();
        final cost = s < 1 ? ls * 2 : ls;
        if (cost < bestCost) {
          bestCost = cost;
          best = TempoPlan(s, k);
        }
      }
      return best ??
          TempoPlan(
            fit(songBpm * 2 > target ? 1 : 2),
            songBpm * 2 > target ? 1 : 2,
          );
  }
}

// ---------------------------------------------------------------- kicks

/// Pitch class from a kick's file name: "KICK - False G 170", "ZAAG_KICK_1_E_160",
/// "Uptempo Kick 10 D# 200". null when the name has no note.
int? keyFromName(String name) {
  final base = name.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
  final re = RegExp(r'(?:^|[ _\-])([A-G])([#b]?)(?:m|min|maj)?(?=$|[ _\-])');
  final m = re.allMatches(base).toList();
  if (m.isEmpty) return null;
  final g = m.last;
  var pc = const {
    'C': 0,
    'D': 2,
    'E': 4,
    'F': 5,
    'G': 7,
    'A': 9,
    'B': 11,
  }[g.group(1)!]!;
  if (g.group(2) == '#') pc++;
  if (g.group(2) == 'b') pc--;
  return pc % 12;
}

/// Fundamental pitch class of a kick's tail (where the "zaag" note rings).
int? detectKickKey(Float32List stereo, int sr) {
  final a = (0.12 * sr).round();
  final b = math.min(stereo.length ~/ 2, (0.5 * sr).round());
  if (b - a < sr ~/ 10) return null;
  final x = Float64List(b - a);
  for (var i = a; i < b; i++) {
    x[i - a] = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
  }
  var bestLag = 0;
  var best = 0.0;
  for (var lag = (sr / 200).floor(); lag <= (sr / 35).ceil(); lag++) {
    var s = 0.0;
    for (var i = lag; i < x.length; i++) {
      s += x[i] * x[i - lag];
    }
    if (s > best) {
      best = s;
      bestLag = lag;
    }
  }
  if (bestLag == 0) return null;
  final f = sr / bestLag;
  return ((12 * math.log(f / 440) / math.ln2).round() + 69) % 12;
}

/// Semitones to move a kick in [kickPc] to the song root, in -6..+5.
int tuneSemitones(int kickPc, int songRoot) =>
    ((songRoot - kickPc + 6) % 12 + 12) % 12 - 6;

/// Re-pitches by resampling (zaag kicks are meant to be pitched this way;
/// the tail note follows) and trims leading silence. Peak-normalised.
Float32List prepareKick(Float32List stereo, double semitones) {
  final frames = stereo.length ~/ 2;
  var start = 0;
  while (start < frames &&
      stereo[2 * start].abs() < 0.003 &&
      stereo[2 * start + 1].abs() < 0.003) {
    start++;
  }
  final r = math.pow(2, semitones / 12).toDouble();
  final outFrames = ((frames - start) / r).floor();
  final out = Float32List(math.max(0, outFrames) * 2);
  var peak = 0.0;
  for (var n = 0; n < outFrames; n++) {
    final pos = start + n * r;
    final i = pos.floor();
    final f = pos - i;
    for (var c = 0; c < 2; c++) {
      double at(int k) {
        final j = (k.clamp(0, frames - 1)) * 2 + c;
        return stereo[j];
      }

      // Cubic (Catmull-Rom) interpolation.
      final y0 = at(i - 1), y1 = at(i), y2 = at(i + 1), y3 = at(i + 2);
      final v =
          y1 +
          0.5 *
              f *
              (y2 -
                  y0 +
                  f *
                      (2 * y0 -
                          5 * y1 +
                          4 * y2 -
                          y3 +
                          f * (3 * (y1 - y2) + y3 - y0)));
      out[2 * n + c] = v;
      peak = math.max(peak, v.abs());
    }
  }
  if (peak > 0) {
    for (var i = 0; i < out.length; i++) {
      out[i] /= peak;
    }
  }
  return out;
}

// ---------------------------------------------------------------- plan

class KickHit {
  final double t; // seconds
  final double gain;
  final double maxLen; // seconds (choke at next hit)
  final double duck; // sidechain depth for this hit
  const KickHit(this.t, this.gain, this.maxLen, this.duck);
}

class Section {
  final double start;
  final double end;
  const Section(this.start, this.end);
}

class ZaagPlan {
  final List<KickHit> hits;
  final List<Section> kickSections; // song gets its bass removed here
  final List<double> dropTimes; // start of each drop (after a build)
  final double kickBeat; // seconds between kicks
  const ZaagPlan(this.hits, this.kickSections, this.dropTimes, this.kickBeat);
}

/// Which 4-bar blocks get kicks, from their scores (dB, higher = more
/// energy; see planKicks).
List<bool> chooseKickBlocks(List<double> blockDb, KickAmount amount) {
  final n = blockDb.length;
  if (n == 0) return const [];
  final sorted = [...blockDb]..sort();
  final hi = sorted[((n - 1) * 0.9).round()];
  final thr = switch (amount) {
    KickAmount.drops => 2.5,
    KickAmount.auto => 4.5,
    KickAmount.whole => 24.0,
  };
  final on = [for (final d in blockDb) d >= hi - thr];
  if (amount == KickAmount.whole) {
    // From the first to the last block with music, all of it.
    final first = on.indexOf(true);
    final last = on.lastIndexOf(true);
    for (var i = 0; i < n; i++) {
      on[i] = first >= 0 && i >= first && i <= last;
    }
    return on;
  }
  // Fill a single quieter block between two kick blocks (a short dip, not a
  // breakdown), then drop kick runs too short to feel like a section.
  for (var i = 1; i < n - 1; i++) {
    if (!on[i] && on[i - 1] && on[i + 1] && blockDb[i] >= hi - thr - 2) {
      on[i] = true;
    }
  }
  var i = 0;
  while (i < n) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && on[j]) {
      j++;
    }
    if (j - i < 2 && n > 4) {
      for (var k = i; k < j; k++) {
        on[k] = false;
      }
    }
    i = j;
  }
  return on;
}

ZaagPlan planKicks(Analysis a, int kicksPerBeat, ZaagOptions o) {
  final kb = a.beatSec / kicksPerBeat;
  // Blocks of 4 bars from the first downbeat, scored by loudness plus
  // kick/bass-band loudness: drops are loud AND heavy in the low end,
  // breakdowns and intros lose their kick and bass.
  final blockDb = <double>[];
  double avgDb(List<double> v, int b) {
    var p = 0.0;
    for (var k = b; k < b + 4; k++) {
      p += math.pow(10, v[k] / 10);
    }
    return 10 * math.log(p / 4) / math.ln10;
  }

  for (var b = 0; b + 4 <= a.bars; b += 4) {
    final low = a.barLowDb.length >= b + 4
        ? avgDb(a.barLowDb, b)
        : avgDb(a.barDb, b);
    blockDb.add(avgDb(a.barDb, b) + low);
  }
  final on = chooseKickBlocks(blockDb, o.amount);
  double blockStart(int i) => a.barStart(i * 4);
  // End of block i: the next block's first beat, or the song's end.
  double blockEnd(int i) {
    final b = a.downbeat + (i + 1) * 16;
    return b < a.beats.length ? a.beats[b] : a.duration;
  }

  final sections = <Section>[];
  final drops = <double>[];
  var i = 0;
  while (i < on.length) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < on.length && on[j]) {
      j++;
    }
    final s = blockStart(i);
    // The last kick run carries on to the end of the music (bars that don't
    // fill a whole 4-bar block are included).
    final e = j >= on.length ? a.duration : blockEnd(j - 1);
    sections.add(Section(s, math.min(e, a.duration)));
    if (i > 0) drops.add(s);
    i = j;
  }

  // Time of a (fractional) beat index, following the song's own beats.
  double beatTime(double pos) {
    final b = a.beats;
    if (b.length < 2) return pos * a.beatSec;
    final i = pos.floor().clamp(0, b.length - 2);
    return b[i] + (pos - i) * (b[i + 1] - b[i]);
  }

  // Beat index of a time on the beat list (sections start on beats).
  int beatIndex(double t) {
    var best = 0;
    for (var k = 1; k < a.beats.length; k++) {
      if ((a.beats[k] - t).abs() < (a.beats[best] - t).abs()) best = k;
    }
    return best;
  }

  final k = kicksPerBeat;
  final hits = <KickHit>[];
  for (final sec in sections) {
    final b0 = beatIndex(sec.start);
    if (drops.contains(sec.start) && o.builds) {
      // Roll over the 8 kicks before the drop: 4 straight, then 8ths,
      // 16ths, and a short stop (the drop stop) right before the drop.
      const pattern = <double>[
        0, 1, 2, 3, //
        4, 4.5, 5, 5.5, //
        6, 6.25, 6.5, 6.75, //
        7, 7.25,
      ];
      for (var p = 0; p < pattern.length; p++) {
        final t = beatTime(b0 + (pattern[p] - 8) / k);
        if (t < 0) continue;
        final next = beatTime(
          b0 + ((p + 1 < pattern.length ? pattern[p + 1] : 7.5) - 8) / k,
        );
        final gain = 0.35 + 0.5 * pattern[p] / 7.25;
        hits.add(KickHit(t, gain, next - t, o.sidechain * 0.5));
      }
    }
    // Straight kicks on every beat (and half beat in half-time).
    for (var q = 0; ; q++) {
      final t = beatTime(b0 + q / k);
      final next = beatTime(b0 + (q + 1) / k);
      if (t >= sec.end - (next - t) * 0.5 || t >= a.duration) break;
      hits.add(KickHit(t, 1.0, next - t, o.sidechain));
    }
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
  return ZaagPlan(hits, sections, o.dropStops ? drops : const [], kb);
}

// ---------------------------------------------------------------- render

class _Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  final _x1 = [0.0, 0.0], _x2 = [0.0, 0.0], _y1 = [0.0, 0.0], _y2 = [0.0, 0.0];

  _Biquad.highpass(double f, double q, int sr) {
    final w = 2 * math.pi * f / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha;
    b0 = (1 + c) / 2 / a0;
    b1 = -(1 + c) / a0;
    b2 = (1 + c) / 2 / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  double run(int ch, double x) {
    final y =
        b0 * x + b1 * _x1[ch] + b2 * _x2[ch] - a1 * _y1[ch] - a2 * _y2[ch];
    _x2[ch] = _x1[ch];
    _x1[ch] = x;
    _y2[ch] = _y1[ch];
    _y1[ch] = y;
    return y;
  }
}

double _rmsDb(Float32List x, Iterable<Section> where, int sr) {
  var ss = 0.0;
  var n = 0;
  for (final s in where) {
    final a = (s.start * sr).round() * 2;
    final b = math.min(x.length, (s.end * sr).round() * 2);
    for (var i = math.max(0, a); i < b; i++) {
      ss += x[i] * x[i];
    }
    n += math.max(0, b - a);
  }
  if (n == 0) return -100;
  return 10 * math.log(ss / n + 1e-12) / math.ln10;
}

class RenderStats {
  final double musicGainDb;
  final double masterGainDb;
  final double maxReductionDb;
  final double outRmsDb; // in the kick sections
  final double outPeak;
  const RenderStats(
    this.musicGainDb,
    this.masterGainDb,
    this.maxReductionDb,
    this.outRmsDb,
    this.outPeak,
  );
}

/// Mixes the kicks into [music] (interleaved stereo at [sr]), in place.
RenderStats renderZaag(
  Float32List music,
  int sr,
  ZaagPlan plan,
  Float32List kick,
  ZaagOptions o,
) {
  final frames = music.length ~/ 2;
  final sections = plan.kickSections.isEmpty
      ? [Section(0, frames / sr)]
      : plan.kickSections;

  // 1. Music level: about -15 dBFS RMS where the kicks play.
  final musicDb = _rmsDb(music, sections, sr);
  final musicGain = math
      .pow(10, (-15 - musicDb) / 20)
      .toDouble()
      .clamp(0.1, 8.0);

  // 2. High-pass under the kicks (ramped in over a kick beat), sidechain
  //    ducking after every hit, short stop before each drop.
  final hp = _Biquad.highpass(150, 0.707, sr);
  final ramp = plan.kickBeat;
  double weight(double t) {
    for (final s in plan.kickSections) {
      if (t >= s.start - ramp && t < s.end + ramp * 0.5) {
        if (t < s.start) return (t - (s.start - ramp)) / ramp;
        if (t >= s.end) return 1 - (t - s.end) / (ramp * 0.5);
        return 1;
      }
    }
    return 0;
  }

  final release = plan.kickBeat * 0.8;
  const pre = 0.003; // duck starts just before the kick
  var hi = 0;
  final hits = plan.hits;
  double duck(double t) {
    while (hi < hits.length - 1 && hits[hi + 1].t - pre <= t) {
      hi++;
    }
    var g = 1.0;
    for (
      var k = math.max(0, hi - 1);
      k <= math.min(hits.length - 1, hi + 1);
      k++
    ) {
      final h = hits[k];
      final d = t - h.t;
      double env;
      if (d < -pre) {
        continue;
      } else if (d < 0) {
        env = (d + pre) / pre;
      } else if (d < release) {
        final x = 1 - d / release;
        env = x * x;
      } else {
        continue;
      }
      g = math.min(g, 1 - h.duck * env);
    }
    return g;
  }

  double stop(double t) {
    for (final d in plan.dropTimes) {
      final a = d - plan.kickBeat * 0.5;
      if (t >= a - 0.01 && t < d) {
        // 10 ms fade down, music back at the drop.
        return t < a ? 1 - 0.9 * (t - (a - 0.01)) / 0.01 : 0.1;
      }
    }
    return 1;
  }

  for (var i = 0; i < frames; i++) {
    final t = i / sr;
    final w = weight(t);
    // Parts without kicks get +3 dB so breakdowns don't fall away after
    // mastering (the kicks add a lot of level to the drops).
    final g = musicGain * (1.41 - 0.41 * w) * duck(t) * stop(t);
    for (var c = 0; c < 2; c++) {
      final x = music[2 * i + c].toDouble();
      final y = hp.run(c, x);
      music[2 * i + c] = ((x * (1 - w) + y * w) * g).toDouble();
    }
  }

  // 3. Kicks: each one choked at the next hit with a 4 ms fade.
  final kFrames = kick.length ~/ 2;
  final kickGain = 0.9 * o.kickVolume;
  final fade = (0.004 * sr).round();
  for (final h in hits) {
    final s0 = (h.t * sr).round();
    final len = math.min(kFrames, (h.maxLen * sr).round());
    for (var n = 0; n < len; n++) {
      final i = s0 + n;
      if (i < 0) continue;
      if (i >= frames) break;
      var g = kickGain * h.gain;
      if (n > len - fade) g *= (len - n) / fade;
      music[2 * i] += (kick[2 * n] * g).toDouble();
      music[2 * i + 1] += (kick[2 * n + 1] * g).toDouble();
    }
  }

  // 4. Master: bring the loud parts to about -8 dBFS RMS, then a lookahead
  //    limiter.
  final mixDb = _rmsDb(music, sections, sr);
  final master = math.pow(10, (-8 - mixDb) / 20).toDouble().clamp(0.1, 4.0);
  // -1 dBFS ceiling: MP3 encoding overshoots peaks by a few tenths of a dB.
  final maxRed = _limit(music, sr, master, 0.891);
  var peak = 0.0;
  for (final v in music) {
    peak = math.max(peak, v.abs());
  }
  return RenderStats(
    20 * math.log(musicGain) / math.ln10,
    20 * math.log(master) / math.ln10,
    maxRed,
    _rmsDb(music, sections, sr),
    peak,
  );
}

/// Lookahead peak limiter, in place. Returns the largest gain reduction (dB).
double _limit(Float32List x, int sr, double preGain, double ceiling) {
  final frames = x.length ~/ 2;
  final look = (0.003 * sr).round();
  final relCoef = math.exp(-1 / (0.06 * sr));
  final atkCoef = math.exp(-1 / (look / 4.0));
  // Needed gain per frame, with a sliding minimum over the lookahead.
  // Peak of frame i including the peaks between it and the next sample
  // (4x Catmull-Rom interpolation): true-peak limiting, so the file does not
  // clip once it is converted back to analog or encoded.
  double at(int k, int c) => x[2 * k.clamp(0, frames - 1) + c];
  double need(int i) {
    if (i >= frames) return 1;
    var p = 0.0;
    for (var c = 0; c < 2; c++) {
      final y0 = at(i - 1, c),
          y1 = at(i, c),
          y2 = at(i + 1, c),
          y3 = at(i + 2, c);
      p = math.max(p, y1.abs());
      for (final f in const [0.25, 0.5, 0.75]) {
        final v =
            y1 +
            0.5 *
                f *
                (y2 -
                    y0 +
                    f *
                        (2 * y0 -
                            5 * y1 +
                            4 * y2 -
                            y3 +
                            f * (3 * (y1 - y2) + y3 - y0)));
        p = math.max(p, v.abs());
      }
    }
    p *= preGain;
    return p > ceiling ? ceiling / p : 1;
  }

  final dq = <int>[]; // indices with increasing need values
  final needs = Float64List(look + 1);
  var head = 0;
  // Ring of the upcoming needs, so values are read before being changed.
  for (var k = 0; k <= look; k++) {
    needs[k % (look + 1)] = need(k);
  }
  var g = 1.0;
  var maxRed = 1.0;
  for (var k = 0; k <= look; k++) {
    while (dq.length > head &&
        needs[dq.last % (look + 1)] >= needs[k % (look + 1)]) {
      dq.removeLast();
    }
    dq.add(k);
  }
  for (var i = 0; i < frames; i++) {
    while (dq[head] < i) {
      head++;
    }
    final target = needs[dq[head] % (look + 1)];
    if (target < g) {
      g = target + (g - target) * atkCoef;
      if (g > target && dq[head] == i) g = target; // reached the peak itself
    } else {
      g = target + (g - target) * relCoef;
    }
    maxRed = math.min(maxRed, g);
    final gg = preGain * g;
    final l = x[2 * i] * gg;
    final r = x[2 * i + 1] * gg;
    x[2 * i] = l.clamp(-ceiling, ceiling);
    x[2 * i + 1] = r.clamp(-ceiling, ceiling);
    // Slide the window: frame i + look + 1 enters (still unprocessed).
    final nxt = i + look + 1;
    needs[nxt % (look + 1)] = need(nxt);
    while (dq.length > head &&
        needs[dq.last % (look + 1)] >= needs[nxt % (look + 1)]) {
      dq.removeLast();
    }
    dq.add(nxt);
    if (head > 4096) {
      dq.removeRange(0, head);
      head = 0;
    }
  }
  return 20 * math.log(maxRed) / math.ln10;
}
