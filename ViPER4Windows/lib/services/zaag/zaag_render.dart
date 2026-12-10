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
      'The song changes speed to the kick tempo (one kick beat per song beat).',
    TempoFeel.half =>
      'The song plays at half the kick tempo (two kicks per beat), so vocals stay closer to normal speed.',
    TempoFeel.keep =>
      'The song keeps its speed; kicks go on every beat or half beat.',
  };
}

enum KickVariety {
  one('Same kick all song'),
  perDrop('New kick each drop'),
  perPhrase('Switch kicks every 8 bars');

  final String label;
  const KickVariety(this.label);
}

enum Fills {
  off('Off (straight kicks)'),
  some('Some (end of every 8 bars)'),
  lots('Lots (every 4 bars)');

  final String label;
  const Fills(this.label);
}

/// Where the kicks fall inside one bar of kick beats, in 16ths (0-15).
enum KickPattern {
  straight('Straight (every beat)', [0, 4, 8, 12]),
  halfTime('Half-time (beats 1 and 3, slower kicks)', [0, 8]),
  dembow('Dembow (3-3-2 reggaeton bounce, zaagahton)', [0, 3, 6, 8, 11, 14]),
  bounce('Hip-hop bounce (1, and-of-2, and-of-3)', [0, 6, 10]),
  gallop('Double kick at the end of each bar (uptempo / frenchcore)', [
    0,
    4,
    8,
    12,
    14,
  ]);

  final String label;
  final List<int> sixteenths;
  const KickPattern(this.label, this.sixteenths);
}

/// How the edit ends.
enum Ending {
  natural('Let the song play out'),
  fade('Fade out over the last 8 bars'),
  lastKick('Music cuts out, one last kick rings'),
  tapeStop('Tape stop (everything slows to a halt)');

  final String label;
  const Ending(this.label);
}

/// How much the kick line changes as the song goes on.
enum Variation {
  subtle('Subtle (a riff now and then)'),
  lively('Lively (riffs, groove switches, breaths)'),
  wild('Wild (something new every bar)');

  final String label;
  const Variation(this.label);
}

/// Which kicks a style plays (built-in ones are named "Hardstyle Kick 07 G#").
enum KickKind {
  auto('Auto (by tempo: slow under 140 BPM, zaag above)'),
  zaag('Zaag / uptempo'),
  slow('Slow (long ringing tails)'),
  hardstyle('Hardstyle'),
  tekk('Hardtekk (short, punchy)'),
  oldschool('Oldschool hardcore / gabber');

  final String label;
  const KickKind(this.label);
}

class ZaagOptions {
  double targetBpm;

  TempoFeel feel;

  /// true = speed up like a "sped up" edit (pitch rises with the tempo);
  /// false = keep the vocals at their original pitch.
  bool pitchWithSpeed;
  KickAmount amount;

  /// Kick loudness against the song in dB (0 = balanced, + = kick louder).
  double kickDb;
  double sidechain; // 0..1, how far the song ducks under each kick
  bool builds; // kick roll before each drop
  bool dropStops; // short silence right before each drop

  /// The kick plays the bassline: re-pitched to each bar's chord root.
  bool followChords;
  KickVariety variety;
  Fills fills;
  KickPattern pattern;
  Ending ending;
  Variation variation;

  /// Lift of the song's voice range under the kicks, dB (0 = off).
  double vocalDb;

  /// Which kicks play; [KickKind.auto] picks by [targetBpm].
  KickKind kicks;

  /// [kicks] with auto resolved: slow kicks under [slowKickBpm], else zaag.
  KickKind get kickKind => kicks != KickKind.auto
      ? kicks
      : (targetBpm < slowKickBpm ? KickKind.slow : KickKind.zaag);

  ZaagOptions({
    this.targetBpm = 200,
    this.feel = TempoFeel.auto,
    this.pitchWithSpeed = false,
    this.amount = KickAmount.auto,
    this.kickDb = 0,
    this.sidechain = 0.55,
    this.builds = true,
    this.dropStops = true,
    this.followChords = true,
    this.variety = KickVariety.perDrop,
    this.fills = Fills.some,
    this.pattern = KickPattern.straight,
    this.ending = Ending.natural,
    this.variation = Variation.lively,
    this.vocalDb = 4,
    this.kicks = KickKind.auto,
  });

  Map<String, dynamic> toJson() => {
    'targetBpm': targetBpm,
    'feel': feel.name,
    'pitchWithSpeed': pitchWithSpeed,
    'amount': amount.name,
    'kickDb': kickDb,
    'sidechain': sidechain,
    'builds': builds,
    'dropStops': dropStops,
    'followChords': followChords,
    'variety': variety.name,
    'fills': fills.name,
    'pattern': pattern.name,
    'ending': ending.name,
    'variation': variation.name,
    'vocalDb': vocalDb,
    'kicks': kicks.name,
  };

  factory ZaagOptions.fromJson(Map j) => ZaagOptions(
    targetBpm: ((j['targetBpm'] as num?)?.toDouble() ?? 200).clamp(90, 240),
    feel: TempoFeel.values.firstWhere(
      (f) => f.name == j['feel'],
      orElse: () => TempoFeel.auto,
    ),
    pitchWithSpeed: j['pitchWithSpeed'] as bool? ?? false,
    amount: KickAmount.values.firstWhere(
      (a) => a.name == j['amount'],
      orElse: () => KickAmount.auto,
    ),
    kickDb: ((j['kickDb'] as num?)?.toDouble() ?? 0).clamp(-12, 9),
    sidechain: ((j['sidechain'] as num?)?.toDouble() ?? 0.55).clamp(0, 1),
    builds: j['builds'] as bool? ?? true,
    dropStops: j['dropStops'] as bool? ?? true,
    followChords: j['followChords'] as bool? ?? true,
    variety: KickVariety.values.firstWhere(
      (v) => v.name == j['variety'],
      orElse: () => KickVariety.perDrop,
    ),
    fills: Fills.values.firstWhere(
      (v) => v.name == j['fills'],
      orElse: () => Fills.some,
    ),
    pattern: KickPattern.values.firstWhere(
      (v) => v.name == j['pattern'],
      orElse: () => KickPattern.straight,
    ),
    ending: Ending.values.firstWhere(
      (v) => v.name == j['ending'],
      orElse: () => Ending.natural,
    ),
    variation: Variation.values.firstWhere(
      (v) => v.name == j['variation'],
      orElse: () => Variation.lively,
    ),
    vocalDb: ((j['vocalDb'] as num?)?.toDouble() ?? 4).clamp(0, 9),
    kicks: KickKind.values.firstWhere(
      (v) => v.name == j['kicks'],
      orElse: () => KickKind.auto,
    ),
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
      if (best != null) return best;
      // Slow targets (slowtempo, downtempo) under a fast song: slow it down
      // as far as still sounds natural; the kicks land a bit above target.
      if (songBpm * 0.75 > target) {
        return TempoPlan(math.max(0.75, target / songBpm), 1);
      }
      return TempoPlan(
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

/// Semitones that take a kick of note [kickPc] to [notePc] (plus [extra],
/// the "sped up" fraction), keeping the tail between D1 and C#2 (37-69 Hz).
/// Zaag kick tails sit in octave 1 (39-58 Hz); tuned lower than D1 they
/// stop sounding like a note and only rattle ("brrr"), higher they thin out.
double kickTuning(int kickPc, int notePc, [double extra = 0]) {
  var s = tuneSemitones(kickPc, notePc) + extra;
  while (kickPc + s < 1.5) {
    s += 12;
  }
  while (kickPc + s > 13.5) {
    s -= 12;
  }
  return s;
}

/// [base] (from [kickTuning]) plus a riff / dive [rise], kept playable: never
/// below D1 (dives flatten out there), riffs above G2 drop an octave.
double kickTuningWithRise(int kickPc, double base, int rise) {
  var s = base + rise;
  if (kickPc + s > 19.5) s -= 12;
  return math.max(s, 2.0 - kickPc);
}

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

  /// Which kick of the pool plays (see [ZaagPlan.banks]).
  final int bank;

  /// Semitones from the song's root to the note this hit plays (the bar's
  /// chord root), -6..+5.
  final int step;

  /// Extra semitones on top (a roll climbing up to the drop's note).
  final int rise;
  const KickHit(
    this.t,
    this.gain,
    this.maxLen,
    this.duck, {
    this.bank = 0,
    this.step = 0,
    this.rise = 0,
  });

  KickHit withLen(double len) =>
      KickHit(t, gain, len, duck, bank: bank, step: step, rise: rise);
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
  final int banks; // how many different kicks the plan uses

  /// Where the edit stops (last-kick and tape-stop endings), else null.
  final double? endTime;
  final double barSec;

  /// Music drops out here (breath fills).
  final List<Section> muteSpans;

  /// Rising high-pass on the music (the roll into a drop).
  final List<Section> sweeps;
  const ZaagPlan(
    this.hits,
    this.kickSections,
    this.dropTimes,
    this.kickBeat, {
    this.banks = 1,
    this.endTime,
    this.barSec = 2,
    this.muteSpans = const [],
    this.sweeps = const [],
  });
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

ZaagPlan planKicks(
  Analysis a,
  int kicksPerBeat,
  ZaagOptions o, {
  int banks = 1,
  List<ZaagOptions> mix = const [],
  Map<KickKind, int> otherBanks = const {},
}) {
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

  // Last-kick and tape-stop endings stop the edit on a downbeat: where the
  // last kick part ends (or the last bar of the song), with nothing after.
  final barSec = a.beatSec * 4;
  double? endTime;
  if (o.ending == Ending.lastKick || o.ending == Ending.tapeStop) {
    final e = sections.isEmpty ? a.duration : sections.last.end;
    for (var b = 0; b < a.bars && a.downbeatIndex(b) < a.beats.length; b++) {
      final t = a.barStart(b);
      if (t <= math.min(e, a.duration - 0.5) + 0.05 && t > 1) endTime = t;
    }
    if (endTime != null) {
      final cut = endTime;
      for (var s = sections.length - 1; s >= 0; s--) {
        if (sections[s].start >= cut - 0.05) {
          sections.removeAt(s);
        } else if (sections[s].end > cut) {
          sections[s] = Section(sections[s].start, cut);
        }
      }
      drops.removeWhere((d) => d >= cut - 0.05);
    }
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

  // Semitones from the song root to bar [bar]'s chord root, in -6..+5.
  int chordStep(int bar) {
    if (!o.followChords || a.barRoots.isEmpty) return 0;
    final r = a.barRoots[bar.clamp(0, a.barRoots.length - 1)];
    return ((r - a.key.root + 6) % 12 + 12) % 12 - 6;
  }

  int barOfBeat(double pos) => ((pos - a.downbeat) / 4).floor();

  // Small deterministic dice, different per song, same on every run.
  var seed =
      (a.key.root * 7919 + a.bars * 104729 + a.beats.length) & 0x7fffffff;
  int roll(int n) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return (seed >> 8) % n;
  }

  // Style mix: kick part si uses the main style, then each mixed-in style
  // in turn. A mixed-in style keeps the song's speed but sets its own kick
  // tempo (one or two kicks per song beat), pattern, fills, rolls, ducking
  // and level.
  ZaagOptions styleOf(int si) {
    final n = si % (mix.length + 1);
    return n == 0 ? o : mix[n - 1];
  }

  int kOf(int si) => styleOf(si) == o
      ? kicksPerBeat
      : (styleOf(si).targetBpm / a.bpm >= 1.5 ? 2 : 1);
  double levelOf(int si) =>
      math.pow(10, (styleOf(si).kickDb - o.kickDb) / 20).toDouble();

  // Banks: the main style's kicks first, then one pool per other kick kind
  // the mix uses, in [otherBanks] order.
  final mainKind = o.kickKind;
  final poolStart = <KickKind, int>{};
  var nextBank = banks;
  for (final e in otherBanks.entries) {
    if (e.key == mainKind || e.value <= 0) continue;
    poolStart[e.key] = nextBank;
    nextBank += e.value;
  }
  final hits = <KickHit>[];
  final mutes = <Section>[]; // breath fills
  final sweeps = <Section>[]; // filter builds into drops
  for (var si = 0; si < sections.length; si++) {
    final level = levelOf(si);
    final k = kOf(si);
    final kb = a.beatSec / k;
    final o = styleOf(si); // this part's style (shadows the main one)
    // A part whose style plays another kind of kick plays from that pool.
    final pool = poolStart[o.kickKind];
    int mapBank(int b) => pool == null
        ? b % math.max(1, banks)
        : pool + b % otherBanks[o.kickKind]!;
    final sec = sections[si];
    final b0 = beatIndex(sec.start);
    final dropBank = o.variety == KickVariety.one ? 0 : si % banks;
    if (drops.contains(sec.start) && o.builds) {
      // Roll over the 8 kicks before the drop: 4 straight, then 8ths,
      // 16ths, and a short stop (the drop stop) right before the drop.
      // The roll climbs up to the drop's note.
      const pattern = <double>[
        0, 1, 2, 3, //
        4, 4.5, 5, 5.5, //
        6, 6.25, 6.5, 6.75, //
        7, 7.25,
      ];
      // Filter build under the roll (not in "Subtle").
      if (o.variation != Variation.subtle) {
        sweeps.add(
          Section(math.max(0, beatTime(b0 - 8 / k)), beatTime(b0 - 0.5 / k)),
        );
      }
      final target = chordStep(barOfBeat(b0.toDouble()));
      for (var p = 0; p < pattern.length; p++) {
        final t = beatTime(b0 + (pattern[p] - 8) / k);
        if (t < 0) continue;
        final gain = (0.35 + 0.5 * pattern[p] / 7.25) * level;
        final rise = ((pattern[p] / 7.25 - 1) * 5).round();
        hits.add(
          KickHit(
            t,
            gain,
            0,
            o.sidechain * 0.5,
            bank: mapBank(dropBank),
            step: target,
            rise: rise,
          ),
        );
      }
    }

    // Kicks bar by bar, with variation: riffs (the kick jumps to the fifth
    // or the octave on some beats, as repeating 4-bar riffs), groove
    // switches every 8 bars and fills at the end of phrases.
    final step = 1 / (4 * k); // one kick beat, as a fraction of a bar
    List<double> groove(KickPattern p) => [
      for (var j = 0; j < k; j++)
        for (final s in p.sixteenths) (j + s / 16) / k,
    ];
    final mainGroove = groove(o.pattern);
    final altGroove = switch (o.pattern) {
      KickPattern.straight => groove(KickPattern.gallop),
      KickPattern.gallop => groove(KickPattern.straight),
      _ => mainGroove,
    };
    // Off-beat push: the 2nd and 4th kick beats land half a beat late.
    final pushGroove = [
      for (final p in mainGroove)
        ((p * 4 * k).floor() % 2 == 1 && (p * 4 * k) % 1 == 0)
            ? p + step / 2
            : p,
    ];
    // Semitones per kick beat of a 4-beat kick bar. Fifths, fourths and
    // octaves only: they fit any chord the kick is following.
    const riffs = [
      [0, 0, 0, 7],
      [0, 0, 12, 0],
      [0, 7, 0, 12],
      [0, 0, 7, 5],
      [0, 12, 0, 7],
      [0, 0, -5, 0],
      [0, 0, 0, 12],
      [0, 5, 7, 12],
    ];
    final riffA = riffs[roll(riffs.length)];
    final riffB = riffs[roll(riffs.length)];
    List<int>? riffFor(int bar) => switch (o.variation) {
      Variation.subtle => bar % 8 == 3 ? riffA : null,
      // A 4-bar cell: plain, riff A, plain, riff B (the answer).
      Variation.lively => switch (bar % 4) {
        1 => riffA,
        3 => riffB,
        _ => null,
      },
      Variation.wild => roll(4) == 0 ? null : riffs[roll(riffs.length)],
    };
    List<double> grooveFor(int bar) => switch (o.variation) {
      Variation.subtle => mainGroove,
      Variation.lively => (bar ~/ 8).isOdd ? altGroove : mainGroove,
      Variation.wild => switch ((bar ~/ 4 + si) % 3) {
        0 => mainGroove,
        1 => altGroove,
        _ => pushGroove,
      },
    };
    final phraseLen = o.fills == Fills.lots || o.variation == Variation.wild
        ? 4
        : 8;
    final fillKinds = o.variation == Variation.subtle ? 4 : 8;

    for (var bar = 0; ; bar++) {
      final barBeat = b0 + bar * 4;
      if (beatTime(barBeat.toDouble()) >= sec.end - kb * 0.5) break;
      final lastBar = beatTime(barBeat + 4.0) >= sec.end - kb * 0.5;
      final base = grooveFor(bar);
      var pos = base;
      var extraGain = <double, double>{};
      var extraRise = <double, int>{};
      if (o.fills != Fills.off &&
          !lastBar &&
          bar % phraseLen == phraseLen - 1) {
        switch (roll(fillKinds)) {
          case 0: // cut: the last beat is empty, the song breathes
            pos = [
              for (final p in base)
                if (p < 0.75) p,
            ];
          case 1: // gap with a pickup kick into the next bar
            pos = [
              for (final p in base)
                if (p < 0.5) p,
              0.875,
            ];
            extraGain = {0.875: 0.85};
          case 2: // double-time roll over the second half
            pos = [
              for (final p in base)
                if (p < 0.5) p,
              for (var p = 0.5; p < 1 - 1e-9; p += step / 2) p,
            ];
            extraGain = {for (var p = 0.5; p < 1 - 1e-9; p += step / 2) p: 0.8};
          case 3: // push: the last beat's kicks land on the off-beat
            pos = [
              for (final p in base)
                if (p < 0.75) p else p + step / 2,
            ];
          case 4: // stutter: 16ths over the last beat, fading
            final st = [for (var n = 0; n < 4; n++) 0.75 + n * 0.0625];
            pos = [
              for (final p in base)
                if (p < 0.75) p,
              ...st,
            ];
            extraGain = {for (var n = 0; n < 4; n++) st[n]: 1 - n * 0.15};
          case 5: // triplets over the second half
            final tr = [for (var n = 0; n < 6; n++) 0.5 + n / 12];
            pos = [
              for (final p in base)
                if (p < 0.5) p,
              ...tr,
            ];
            extraGain = {for (final p in tr) p: 0.85};
          case 6: // dive: the last kicks slide down an octave
            final last = [
              for (final p in base)
                if (p >= 0.5) p,
            ];
            pos = base;
            extraRise = {
              for (var n = 0; n < last.length; n++)
                last[n]: -((n + 1) * 12 / last.length).round(),
            };
          default: // breath: kicks AND music drop out for the last beat
            pos = [
              for (final p in base)
                if (p < 0.75) p,
            ];
            mutes.add(
              Section(beatTime(barBeat + 3.0), beatTime(barBeat + 4.0)),
            );
        }
      }
      final int bank = switch (o.variety) {
        KickVariety.one => 0,
        KickVariety.perDrop => dropBank,
        KickVariety.perPhrase => (si + bar ~/ 8) % math.min<int>(banks, 3),
      };
      final chord = chordStep(barOfBeat(barBeat.toDouble()));
      final riff = riffFor(bar);
      for (final p in pos) {
        final t = beatTime(barBeat + p * 4);
        if (t >= sec.end - kb * 0.5 || t >= a.duration) continue;
        final riffStep = riff == null
            ? 0
            : riff[(p * 4 * k + 1e-6).floor() % 4];
        hits.add(
          KickHit(
            t,
            (extraGain[p] ?? 1.0) * level,
            0,
            o.sidechain,
            bank: mapBank(bank),
            step: chord,
            rise: extraRise[p] ?? riffStep,
          ),
        );
      }
    }
  }
  if (endTime != null) {
    final cut = endTime;
    hits.removeWhere((h) => h.t >= cut - 0.005);
    if (o.ending == Ending.lastKick) {
      // One last kick on the song's home note, ringing out.
      final bank = hits.isEmpty ? 0 : hits.last.bank;
      hits.add(KickHit(cut, 1.0, 0, o.sidechain, bank: bank));
    }
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
  // Each kick rings until the next one (its tail fills a cut or gap).
  for (var h = 0; h < hits.length; h++) {
    final next = h + 1 < hits.length ? hits[h + 1].t : a.duration;
    final cap = h == hits.length - 1 && o.ending == Ending.lastKick ? 4.0 : 2.0;
    hits[h] = hits[h].withLen(math.min(next - hits[h].t, cap));
  }
  return ZaagPlan(
    hits,
    sections,
    o.dropStops ? drops : const [],
    kb,
    banks: o.variety == KickVariety.one ? 1 : banks,
    endTime: endTime,
    muteSpans: [
      for (final m in mutes)
        if (endTime == null || m.end <= endTime) m,
    ],
    sweeps: sweeps,
    barSec: barSec,
  );
}

// ---------------------------------------------------------------- render

class _Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  final _x1 = [0.0, 0.0], _x2 = [0.0, 0.0], _y1 = [0.0, 0.0], _y2 = [0.0, 0.0];

  _Biquad.highpass(double f, double q, int sr) {
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha;
    b0 = (1 + c) / 2 / a0;
    b1 = -(1 + c) / a0;
    b2 = (1 + c) / 2 / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  _Biquad.lowpass(double f, double q, int sr) {
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha;
    b0 = (1 - c) / 2 / a0;
    b1 = (1 - c) / a0;
    b2 = (1 - c) / 2 / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  /// Peaking EQ (RBJ cookbook), [db] boost (+) or cut (-).
  _Biquad.peaking(double f, double q, double db, int sr) {
    final amp = math.pow(10, db / 40).toDouble();
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha / amp;
    b0 = (1 + alpha * amp) / a0;
    b1 = -2 * c / a0;
    b2 = (1 - alpha * amp) / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha / amp) / a0;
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

/// RMS (dB) of the centre channel between 300 Hz and 5 kHz (the voice
/// range) inside [where].
double _bandDb(Float32List x, Iterable<Section> where, int sr) {
  final hp = _Biquad.highpass(300, 0.707, sr);
  final lp = _Biquad.lowpass(5000, 0.707, sr);
  var ss = 0.0;
  var n = 0;
  for (final s in where) {
    final a = math.max(0, (s.start * sr).round());
    final b = math.min(x.length ~/ 2, (s.end * sr).round());
    for (var i = a; i < b; i++) {
      final m = (x[2 * i] + x[2 * i + 1]) * 0.5;
      final v = lp.run(0, hp.run(0, m));
      ss += v * v;
      n++;
    }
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

  /// Where the old fixed kick level (90% peak) would have put the kick
  /// against the song, in dB (for comparing balance settings).
  final double oldKickVsSongDb;

  /// Voice range (300 Hz-5 kHz, centre) of the song over the kicks', dB.
  final double vocalVsKickDb;

  /// Stereo frames to keep (shorter than the input when the ending trims).
  final int frames;
  const RenderStats(
    this.musicGainDb,
    this.masterGainDb,
    this.maxReductionDb,
    this.outRmsDb,
    this.outPeak, {
    this.oldKickVsSongDb = 0,
    this.vocalVsKickDb = 0,
    this.frames = 0,
  });
}

/// Kick track RMS over the song's, in dB, at "Kick level" 0. Kicks carry
/// most of their energy in the low end, so this sounds balanced; the first
/// version sat about 12 dB over the song, which buried it.
const _kickRef = 7.0;

/// Styles slower than this use the slow kicks (long tails), faster ones
/// the regular uptempo / zaag kicks.
const slowKickBpm = 140.0;

/// Mixes the kicks into [music] (interleaved stereo at [sr]), in place.
RenderStats renderZaag(
  Float32List music,
  int sr,
  ZaagPlan plan,
  Float32List Function(KickHit h) kickFor,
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

  // Last-kick ending: the music stops dead (10 ms) on the final kick, with
  // the usual short stop just before it.
  final cutT = o.ending == Ending.lastKick ? plan.endTime : null;
  double cutAt(double t) {
    if (cutT == null || t < cutT) return 1;
    return t < cutT + 0.01 ? 1 - (t - cutT) / 0.01 : 0;
  }

  final stops = [...plan.dropTimes, if (cutT != null && o.dropStops) cutT];

  double stop(double t) {
    for (final d in stops) {
      final a = d - plan.kickBeat * 0.5;
      if (t >= a - 0.01 && t < d) {
        // 10 ms fade down, music back at the drop.
        return t < a ? 1 - 0.9 * (t - (a - 0.01)) / 0.01 : 0.1;
      }
    }
    return 1;
  }

  // Music breaths: the whole song drops out for a beat at some phrase ends
  // (8 ms edges), so the next bar slams back in.
  double mute(double t) {
    for (final s in plan.muteSpans) {
      if (t < s.start - 0.008 || t >= s.end + 0.008) continue;
      if (t < s.start) return 1 - 0.9 * (t - (s.start - 0.008)) / 0.008;
      if (t >= s.end) return 0.1 + 0.9 * (t - s.end) / 0.008;
      return 0.1;
    }
    return 1;
  }

  // Build sweep: during the roll into a drop the music rises through a
  // high-pass (150 Hz -> 1.8 kHz), like a DJ filter build.
  double sweepHz(double t) {
    for (final s in plan.sweeps) {
      if (t >= s.start && t < s.end) {
        final u = (t - s.start) / (s.end - s.start);
        return 150 * math.pow(12, u * u).toDouble();
      }
    }
    return 0;
  }

  final swX = [0.0, 0.0, 0.0, 0.0], swY = [0.0, 0.0, 0.0, 0.0];
  double sweep(int c, double x, double fc) {
    final rc = 1 / (2 * math.pi * fc);
    final a = rc / (rc + 1 / sr);
    // Two one-pole high-passes in a row (12 dB/octave).
    var v = x;
    for (var st = 0; st < 2; st++) {
      final j = st * 2 + c;
      final y = a * (swY[j] + v - swX[j]);
      swX[j] = v;
      swY[j] = y;
      v = y;
    }
    return v;
  }

  // Vocals: the song's centre between 300 Hz and 5 kHz (where voices sit)
  // is lifted under the kicks by [ZaagOptions.vocalDb], and the ducking
  // pumps mostly the low end, so the voice doesn't dip with every kick.
  final vocalLift = math.pow(10, o.vocalDb / 20).toDouble() - 1;
  final highDuck = o.vocalDb > 0 ? math.max(0.3, 1 - o.vocalDb / 9) : 1.0;
  final split = _Biquad.lowpass(250, 0.707, sr);
  final vHp = _Biquad.highpass(300, 0.707, sr);
  final vLp = _Biquad.lowpass(5000, 0.707, sr);
  // The kicks are set against the song as it is before the vocal lift, so
  // lifting the vocals doesn't lift the kicks with them.
  var refSum = 0.0;
  var refN = 0;
  final out = [0.0, 0.0];
  for (var i = 0; i < frames; i++) {
    final t = i / sr;
    final w = weight(t);
    final dk = duck(t);
    // Parts without kicks get +3 dB so breakdowns don't fall away after
    // mastering (the kicks add a lot of level to the drops).
    final base = musicGain * (1.41 - 0.41 * w) * stop(t) * cutAt(t) * mute(t);
    final gLow = base * dk;
    final gHigh = base * (1 - (1 - dk) * highDuck);
    final fc = sweepHz(t);
    for (var c = 0; c < 2; c++) {
      final x = music[2 * i + c].toDouble();
      final y = hp.run(c, x);
      final s = x * (1 - w) + y * w;
      final lo = split.run(c, s);
      var v = lo * gLow + (s - lo) * gHigh;
      if (fc > 0) v = sweep(c, v, fc);
      out[c] = v;
    }
    if (w >= 1) {
      refSum += out[0] * out[0] + out[1] * out[1];
      refN += 2;
    }
    final band = vLp.run(0, vHp.run(0, (out[0] + out[1]) * 0.5));
    final lift = band * vocalLift * w;
    music[2 * i] = out[0] + lift;
    music[2 * i + 1] = out[1] + lift;
  }

  // 3. Kicks on their own track first (each choked at the next hit with a
  //    4 ms fade), then mixed in at [ZaagOptions.kickDb] against the song:
  //    0 dB = balanced (see [_kickRef]).
  final kickTrack = Float32List(music.length);
  final fade = (0.004 * sr).round();
  for (final h in hits) {
    final kick = kickFor(h);
    final kFrames = kick.length ~/ 2;
    final s0 = (h.t * sr).round();
    final len = math.min(kFrames, (h.maxLen * sr).round());
    for (var n = 0; n < len; n++) {
      final i = s0 + n;
      if (i < 0) continue;
      if (i >= frames) break;
      var g = h.gain;
      if (n > len - fade) g *= (len - n) / fade;
      kickTrack[2 * i] += (kick[2 * n] * g).toDouble();
      kickTrack[2 * i + 1] += (kick[2 * n + 1] * g).toDouble();
    }
  }
  // Make room for the voice: dip the kick's 2.5 kHz range (distorted kicks
  // are loud there) by up to 5 dB as the vocals go up.
  if (o.vocalDb > 0) {
    final carve = _Biquad.peaking(
      2500,
      0.9,
      -math.min(5.0, o.vocalDb * 0.8),
      sr,
    );
    for (var i = 0; i < frames; i++) {
      for (var c = 0; c < 2; c++) {
        kickTrack[2 * i + c] = carve.run(c, kickTrack[2 * i + c].toDouble());
      }
    }
  }
  final songDb = refN == 0
      ? _rmsDb(music, sections, sr)
      : 10 * math.log(refSum / refN + 1e-12) / math.ln10;
  final kickDb = _rmsDb(kickTrack, sections, sr);
  final kickGain = kickDb < -90
      ? 0.0
      : math.pow(10, (songDb + _kickRef + o.kickDb - kickDb) / 20).toDouble();
  // Voice range of the song against the kicks' (dB), for the stats.
  final vocalVsKick =
      _bandDb(music, sections, sr) -
      (_bandDb(kickTrack, sections, sr) +
          20 * math.log(kickGain + 1e-12) / math.ln10);
  for (var i = 0; i < music.length; i++) {
    music[i] += kickTrack[i] * kickGain;
  }

  // 4. Master: bring the loud parts to about -9 dBFS RMS, then a lookahead
  //    limiter.
  final mixDb = _rmsDb(music, sections, sr);
  final master = math.pow(10, (-9 - mixDb) / 20).toDouble().clamp(0.1, 4.0);
  // -1.5 dBFS ceiling: MP3 encoding overshoots peaks by up to about a dB on
  // dense, limited material.
  final maxRed = _limit(music, sr, master, 0.841);

  // 5. Ending, after mastering so it doesn't change the loudness.
  var keep = frames;
  final endT = plan.endTime;
  if (o.ending == Ending.fade) {
    final len = math.min(plan.barSec * 8, frames / sr * 0.3);
    final a = ((frames / sr - len) * sr).round();
    for (var i = math.max(0, a); i < frames; i++) {
      final x = 1 - (i - a) / (frames - a);
      final g = x * x; // fades like a fader, not a ramp
      music[2 * i] *= g;
      music[2 * i + 1] *= g;
    }
  } else if (o.ending == Ending.tapeStop && endT != null) {
    // The last kick bar (at most 2 s) slows from full speed to a halt:
    // speed 1 -> 0, so pitch drops with it; level follows the speed.
    final tape = math.min(2.0, plan.kickBeat * 4);
    final ts = endT - tape;
    final src = Float32List.fromList(music);
    final i0 = (ts * sr).round();
    final n = (tape * sr).round();
    for (var j = 0; j < n && i0 + j < frames; j++) {
      final u = j / n;
      final pos = i0 + (j - j * u / 2); // integral of speed (1 - u)
      final p0 = pos.floor();
      final fr = pos - p0;
      final g = math.sqrt(1 - u);
      for (var c = 0; c < 2; c++) {
        final x0 = src[2 * p0 + c];
        final x1 = src[2 * math.min<int>(frames - 1, p0 + 1) + c];
        music[2 * (i0 + j) + c] = ((x0 + (x1 - x0) * fr) * g).toDouble();
      }
    }
    keep = math.min(frames, i0 + n);
  } else if (o.ending == Ending.lastKick && endT != null) {
    // Music is already cut; keep the last kick's ring (as long as the kick
    // sample, at most 4 s) plus a moment, then a short fade.
    final ring = math.min(kickFor(hits.last).length ~/ 2, 4 * sr);
    keep = math.min(frames, (endT * sr).round() + ring + (0.25 * sr).round());
    final f = (0.3 * sr).round();
    for (var i = math.max(0, keep - f); i < keep; i++) {
      final g = (keep - i) / f;
      music[2 * i] *= g;
      music[2 * i + 1] *= g;
    }
  }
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
    oldKickVsSongDb: kickDb - 0.92 - songDb,
    frames: keep,
    vocalVsKickDb: vocalVsKick,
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
