// The map of a song: its parts, bar by bar, where each one starts and what it
// is (a quiet part, a verse, a build, a drop), so the thinker (zaag_thinker.dart)
// can put drops, builds and breaks where the song has them.
//
// Read from the sound itself, not from fixed blocks: the level of six bands,
// how hard the low end strikes, the notes and the singing of every bar. A part
// starts where these step, and songs are built in phrases of 8 bars, so the
// parts are found together, over the whole song ([_partsOf]): a step that lies
// a phrase after another one counts for more than one that does not. A song
// that has a bar too many or too few somewhere keeps its phrases after it.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_stretch.dart' show FastFft;

/// What a part of a song is.
enum PartRole { intro, verse, build, drop, quiet, outro }

/// One part of a song: the bars `[from, to)`.
class SongPart {
  final int from, to;

  /// Its level next to the song's loud parts, dB (0: as loud, negative: under
  /// them), and of its low end alone.
  final double level, low;

  /// How much the song steps up where it starts, dB (negative: down).
  final double lift;

  /// How much of it is sung (0..1).
  final double voice;

  /// Parts with the same music have the same number.
  final int kind;

  /// How much of a hook it is (0..1): loud, sung or with a lead, and it comes
  /// back.
  final double hook;
  final PartRole role;
  const SongPart(
    this.from,
    this.to, {
    this.level = 0,
    this.low = 0,
    this.lift = 0,
    this.voice = 0,
    this.kind = 0,
    this.hook = 0,
    this.role = PartRole.verse,
  });

  int get bars => to - from;

  /// Kicks belong on it: the song is up.
  bool get up => role == PartRole.drop || role == PartRole.verse;

  @override
  String toString() =>
      '$from-$to ${role.name}$kind ${level.toStringAsFixed(1)}/'
      '${low.toStringAsFixed(1)} lift ${lift.toStringAsFixed(1)} '
      'voice ${voice.toStringAsFixed(2)} hook ${hook.toStringAsFixed(2)}';
}

/// The bands a bar is read in, Hz: from each to the next.
const kMapBands = [32.0, 110.0, 250.0, 700.0, 2000.0, 5000.0, 10000.0];

/// How much a step in each of them counts for the start of a part.
const _bandWeight = [0.30, 0.10, 0.14, 0.16, 0.16, 0.14];

class SongMap {
  final int bars;

  /// Per beat, from the first downbeat on (4 a bar): the bands' levels in dB.
  final List<Float32List> beatBands;

  /// Per bar: its level as it is felt, dB under the song's loud bars (0 =
  /// loud); the same of its low end.
  final List<double> level, low;

  /// Per bar: how much the song steps where it starts (dB, never negative), and
  /// how much of that is up (dB, negative: down).
  final List<double> step, lift;

  /// Per bar: how much of it is sung (0..1).
  final List<double> voice;

  /// Per bar and quarter of a beat: the singing there (0..1), 16 a bar.
  final List<double> sung;
  final List<SongPart> parts;

  /// The bars that play again right after they played, to make a part even (see
  /// [StraightSong]).
  final Set<int> twice;

  /// How sure the parts are (0..1): how much of the song's steps they start on.
  final double sure;
  const SongMap({
    required this.bars,
    required this.beatBands,
    required this.level,
    required this.low,
    required this.step,
    required this.lift,
    required this.voice,
    required this.sung,
    required this.parts,
    required this.sure,
    this.twice = const {},
  });

  SongPart partAt(int bar) =>
      parts.lastWhere((p) => p.from <= bar, orElse: () => parts.first);

  double meanLevel(int from, int to) => _mean(level, from, to);

  /// The song as [mono] ([sr] Hz) and its analysis [a] have it. [sungAt]: how
  /// sure it is that someone sings at a time (seconds; null: not known).
  static SongMap of(
    Float32List mono,
    int sr,
    Analysis a, {
    double Function(double t)? sungAt,
  }) {
    final n = a.bars;
    final bands = _beatBands(mono, sr, a);
    final nb = kMapBands.length - 1;
    // Levels of a stretch of beats, dB, over the power.
    List<double> mean(int from, int to) {
      final f = math.max(0, from), t = math.min(bands.length, to);
      if (t <= f) return List.filled(nb, -90.0);
      return [
        for (var k = 0; k < nb; k++)
          () {
            var p = 0.0;
            for (var b = f; b < t; b++) {
              p += math.pow(10, bands[b][k] / 10);
            }
            return 10 * math.log(p / (t - f) + 1e-9) / math.ln10;
          }(),
      ];
    }

    // How a level is felt: the low end most, then the rest.
    double felt(List<double> v) {
      var s = 0.0;
      for (var k = 0; k < nb; k++) {
        s += _bandWeight[k] * v[k];
      }
      return s;
    }

    final barBands = [for (var b = 0; b < n; b++) mean(4 * b, 4 * b + 4)];
    final feltDb = [for (final v in barBands) felt(v)];
    final lowDb = [for (final v in barBands) v[0]];
    final topLevel = _quantile(feltDb, 0.85), topLow = _quantile(lowDb, 0.85);
    // (A band 45 dB under its loud bars is silent: how silent does not
    // matter.)
    final floor = [
      for (var k = 0; k < nb; k++)
        _quantile([for (final v in barBands) v[k]], 0.85) - 36,
    ];
    List<double> heard(List<double> v) => [
      for (var k = 0; k < nb; k++) math.max(floor[k], v[k]),
    ];

    final step = List.filled(n, 0.0), lift = List.filled(n, 0.0);
    for (var b = 1; b < n; b++) {
      // Four bars each side, and the two beside it: the first says how much the
      // part differs, the second that it starts here and not a bar beside.
      var size = 0.0, up = 0.0;
      for (final (w, share) in const [(4, 0.4), (2, 0.35), (1, 0.25)]) {
        final p = heard(mean(4 * (b - w), 4 * b));
        final q = heard(mean(4 * b, 4 * (b + w)));
        for (var k = 0; k < nb; k++) {
          final d = (q[k] - p[k]).clamp(-14.0, 14.0);
          size += share * _bandWeight[k] * d.abs();
          up += share * _bandWeight[k] * d;
        }
      }
      step[b] = size;
      lift[b] = up;
    }
    final sung = List.filled(16 * n, 0.0);
    if (sungAt != null) {
      for (var b = 0; b < n; b++) {
        for (var q = 0; q < 16; q++) {
          final i = a.downbeat + 4 * b + q ~/ 4;
          if (i + 1 >= a.beats.length) continue;
          final t0 = a.beats[i], d = a.beats[i + 1] - t0;
          sung[16 * b + q] =
              (sungAt(t0 + d * ((q % 4) + 0.25) / 4) +
                  sungAt(t0 + d * ((q % 4) + 0.75) / 4)) /
              2;
        }
      }
    }
    final voice = [
      for (var b = 0; b < n; b++) _mean(sung, 16 * b, 16 * b + 16),
    ];
    final level = [for (final v in feltDb) math.max(-40.0, v - topLevel)];
    final low = [for (final v in lowDb) math.max(-40.0, v - topLow)];
    final (starts, sure) = _partsOf(step, a);
    final parts = _named(starts, n, level, low, lift, voice, a, barBands);
    return SongMap(
      bars: n,
      beatBands: bands,
      level: level,
      low: low,
      step: step,
      lift: lift,
      voice: voice,
      sung: sung,
      parts: parts,
      sure: sure,
    );
  }
}

double _mean(List<double> v, int from, int to) {
  final a = math.max(0, from), b = math.min(v.length, to);
  if (b <= a) return 0;
  var s = 0.0;
  for (var i = a; i < b; i++) {
    s += v[i];
  }
  return s / (b - a);
}

double _quantile(List<double> v, double q) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  return s[((s.length - 1) * q).round()];
}

/// The level of every band in every beat of [a]'s bars, dB.
List<Float32List> _beatBands(Float32List x, int sr, Analysis a) {
  const size = 2048, hop = 512;
  final nb = kMapBands.length - 1;
  final beats = 4 * a.bars;
  final sum = [for (var b = 0; b < beats; b++) Float64List(nb)];
  final count = Int32List(beats);
  final fft = FastFft(size);
  final re = Float64List(size), im = Float64List(size);
  final win = Float64List(size);
  for (var i = 0; i < size; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / size);
  }
  final band = Int8List(size ~/ 2 + 1)..fillRange(0, size ~/ 2 + 1, -1);
  for (var k = 1; k <= size ~/ 2; k++) {
    final hz = k * sr / size;
    for (var j = 0; j < nb; j++) {
      if (hz >= kMapBands[j] && hz < kMapBands[j + 1]) band[k] = j;
    }
  }
  var beat = 0;
  double at(int b) {
    final i = a.downbeat + b;
    return i < a.beats.length ? a.beats[i] : double.infinity;
  }

  // Two frames in one transform.
  final frames = <(int, int)>[]; // where it starts, its beat
  for (var o = 0; o + size <= x.length; o += hop) {
    final t = (o + size / 2) / sr;
    if (t < at(0)) continue;
    while (beat < beats && t >= at(beat + 1)) {
      beat++;
    }
    if (beat >= beats) break;
    frames.add((o, beat));
  }
  for (var f = 0; f < frames.length; f += 2) {
    final (o, b) = frames[f];
    final (o2, b2) = f + 1 < frames.length ? frames[f + 1] : (o, -1);
    for (var i = 0; i < size; i++) {
      re[i] = x[o + i] * win[i];
      im[i] = x[o2 + i] * win[i];
    }
    fft.run(re, im);
    for (var k = 1; k <= size ~/ 2; k++) {
      final j = band[k];
      if (j < 0) continue;
      final m = size - k;
      final ar = 0.5 * (re[k] + re[m]), ai = 0.5 * (im[k] - im[m]);
      final br = 0.5 * (im[k] + im[m]), bi = 0.5 * (re[m] - re[k]);
      sum[b][j] += ar * ar + ai * ai;
      if (b2 >= 0) sum[b2][j] += br * br + bi * bi;
    }
    count[b]++;
    if (b2 >= 0) count[b2]++;
  }
  return [
    for (var b = 0; b < beats; b++)
      Float32List.fromList([
        for (var j = 0; j < nb; j++)
          10 * math.log(sum[b][j] / math.max(1, count[b]) + 1e-9) / math.ln10,
      ]),
  ];
}

/// What a step has to be for a part to start on it, dB.
const _partCost = 2.2;

/// The bars the parts of a song start on, from the [step] of every bar: the ones
/// that hold most of the song's steps, each a phrase or two after the last.
(List<int>, double) _partsOf(List<double> step, Analysis a) {
  final n = step.length;
  if (n < 12) return ([0], 0);
  // (A step shows on the bars beside it too: only its top counts.)
  double gain(int b) {
    final s = step[b];
    final beside = math.max(
      b > 0 ? step[b - 1] : 0.0,
      b + 1 < n ? step[b + 1] : 0.0,
    );
    return s >= beside ? s : s - 1.5 * (beside - s);
  }

  // The bars between two starts: phrases of 8, half of one now and then.
  double odd(int len) => len % 8 == 0
      ? 0
      : len % 4 == 0
      ? 0.7
      : len % 2 == 0
      ? 3.0
      : 4.5;
  // How well a phrase line of [offset] fits all of the song's steps: what is
  // left to the songs that hardly step anywhere.
  final soft = List.filled(8, 0.0);
  for (var b = 1; b < n; b++) {
    final g = gain(b);
    if (g > 0.6) {
      soft[b % 8] += math.min(g, 6);
      soft[(b + 4) % 8] += 0.3 * math.min(g, 6);
    }
  }
  final all = soft.fold(1e-9, (x, y) => x + y);
  double line(int b) => 1.6 * (soft[b % 8] / all - 0.125);

  final best = List.filled(n + 1, double.negativeInfinity);
  final from = List.filled(n + 1, -1);
  // The first start: anywhere in the first 8 bars (what is before it leads in).
  for (var b = 0; b < math.min(8, n); b++) {
    best[b] = b == 0 ? 0 : math.max(0, gain(b) - _partCost) - 0.15 * b;
  }
  for (var b = 1; b <= n; b++) {
    for (var p = math.max(0, b - 64); p < b; p++) {
      if (best[p].isInfinite) continue;
      final len = b - p;
      double s;
      if (b == n) {
        s = best[p];
      } else {
        if (len < 2) continue;
        s = best[p] + math.min(gain(b), 12) + line(b) - _partCost - odd(len);
        if (len < 4) s -= 1.5;
      }
      if (s > best[b]) {
        best[b] = s;
        from[b] = p;
      }
    }
  }
  final out = <int>[];
  var b = from[n];
  while (b > 0) {
    out.add(b);
    b = from[b];
  }
  out.add(0);
  final starts = out.reversed.toList();
  var on = 0.0, sum = 1e-9;
  for (var i = 1; i < n; i++) {
    final g = math.max(0.0, gain(i) - 1.5);
    sum += g;
    if (starts.contains(i)) on += g;
  }
  return (starts, (on / sum).clamp(0.0, 1.0));
}

double _cos(List<double> a, List<double> b) {
  var ab = 0.0, aa = 0.0, bb = 0.0;
  for (var i = 0; i < a.length; i++) {
    ab += a[i] * b[i];
    aa += a[i] * a[i];
    bb += b[i] * b[i];
  }
  return aa <= 0 || bb <= 0 ? 0 : ab / math.sqrt(aa * bb);
}

/// The parts from [starts] on, each with what it is.
List<SongPart> _named(
  List<int> starts,
  int n,
  List<double> level,
  List<double> low,
  List<double> lift,
  List<double> voice,
  Analysis a,
  List<List<double>> bands,
) {
  final ends = [...starts.skip(1), n];
  final np = starts.length;
  // The sound of a part: how its bands lie, and its notes.
  final sound = [
    for (var i = 0; i < np; i++)
      () {
        final v = <double>[
          for (var k = 0; k < bands.first.length; k++)
            _mean(
              [for (var b = starts[i]; b < ends[i]; b++) bands[b][k]],
              0,
              ends[i] - starts[i],
            ),
        ];
        final m = _mean(v, 0, v.length);
        final notes = List.filled(12, 0.0);
        for (var b = starts[i]; b < ends[i]; b++) {
          if (b < a.barRoots.length) notes[a.barRoots[b] % 12] += 1;
          if (b < a.barTopPcs.length) {
            for (final p in a.barTopPcs[b]) {
              notes[p % 12] += 0.5;
            }
          }
        }
        return (bands: [for (final x in v) x - m], level: m, notes: notes);
      }(),
  ];
  bool same(int i, int j) {
    var d = (sound[i].level - sound[j].level).abs();
    for (var k = 0; k < sound[i].bands.length; k++) {
      d += 0.5 * (sound[i].bands[k] - sound[j].bands[k]).abs();
    }
    return d < 7.5 && _cos(sound[i].notes, sound[j].notes) > 0.85;
  }

  final kind = List.filled(np, -1);
  var kinds = 0;
  for (var i = 0; i < np; i++) {
    for (var j = 0; j < i && kind[i] < 0; j++) {
      if (same(i, j)) kind[i] = kind[j];
    }
    if (kind[i] < 0) kind[i] = kinds++;
  }
  final lv = [for (var i = 0; i < np; i++) _mean(level, starts[i], ends[i])];
  final lo = [for (var i = 0; i < np; i++) _mean(low, starts[i], ends[i])];
  final vo = [for (var i = 0; i < np; i++) _mean(voice, starts[i], ends[i])];
  // How far the song goes down: one that hardly does has no quiet parts, only
  // ones a little under the others.
  final sorted = [...level]..sort();
  final deep = -sorted[(sorted.length * 0.12).floor()];
  final loudFrom = -math.max(2.2, math.min(4.5, 0.38 * deep));
  final quietFrom = -math.max(4.5, math.min(9.0, 0.62 * deep));
  PartRole role(int i) {
    final x = lv[i], l = lo[i];
    if (x >= loudFrom && l > -5.5) return PartRole.drop;
    if (x < quietFrom || l < -11) {
      if (i == 0 || starts[i] < 0.12 * n && lv[i] < quietFrom) {
        return PartRole.intro;
      }
      return i == np - 1 && ends[i] - starts[i] <= 24
          ? PartRole.outro
          : PartRole.quiet;
    }
    return PartRole.verse;
  }

  final roles = [for (var i = 0; i < np; i++) role(i)];
  // Before a part that lifts clearly, one that is under it leads into it.
  for (var i = 0; i + 1 < np; i++) {
    if (roles[i] == PartRole.verse &&
        roles[i + 1] == PartRole.drop &&
        lift[starts[i + 1]] >= 2.5 &&
        ends[i] - starts[i] <= 16) {
      roles[i] = PartRole.build;
    }
  }
  final times = List.filled(kinds, 0);
  for (final k in kind) {
    times[k]++;
  }
  return [
    for (var i = 0; i < np; i++)
      SongPart(
        starts[i],
        ends[i],
        level: lv[i],
        low: lo[i],
        lift: starts[i] == 0 ? 0 : lift[starts[i]],
        voice: vo[i],
        kind: kind[i],
        hook:
            ((0.45 + 0.08 * lv[i]).clamp(0.0, 0.45) +
                    0.25 * vo[i].clamp(0.0, 1.0) +
                    (times[kind[i]] > 1 ? 0.2 : 0.0) +
                    0.1 * (_mean(a.barHook, starts[i], ends[i])))
                .clamp(0.0, 1.0),
        role: roles[i],
      ),
  ];
}

/// Where the cut from the end of bar [to] to the start of bar [from] goes: this
/// many quarters of a beat before both lines, so a word sung ahead of the line
/// stays whole, and how much singing it still cuts (0..1). [calm]: no kicks play
/// after it, so everything about it is heard: a voice that comes in halfway
/// through its line there sounds like a mistake, and so does a bit of a loud
/// part before a quiet one. [soft]: how long the new part takes to come in,
/// quarters of a beat, where there is no place without a voice.
({int early, int soft, double sung}) cutBefore(
  SongMap m,
  int to,
  int from, {
  bool calm = false,
}) {
  if (m.sung.isEmpty) return (early: 0, soft: 0, sung: 0);
  double at(int q) => q < 0 || q >= m.sung.length ? 0 : m.sung[q];
  // (Singing on both sides of it.)
  double over(int q) => math.min(at(q - 1), at(q));
  // What plays before the new part is louder than it: it would jump out.
  final loud = from <= 0 || from >= m.bars
      ? 0.0
      : ((m.level[from - 1] - m.level[from] - 1) / 5).clamp(0.0, 1.0);
  var best = 0, least = double.infinity, cuts = 0.0, runs = 0.0;
  for (var e = 0; e <= (calm ? 12 : 6); e++) {
    if (e > 0 && (16 * from - e < 0 || 16 * to - e < 16)) break;
    final out = over(16 * to - e), into = over(16 * from - e);
    final sung = calm ? 0.4 * out + 0.9 * into : 0.5 * out + 0.35 * into;
    final s = sung + (calm ? 0.02 : 0.03) * e + (calm ? 0.09 * loud * e : 0);
    if (s < least - 1e-9) (least, best, cuts, runs) = (s, e, sung, into);
  }
  return (
    early: best,
    soft: calm && runs > 0.35 ? 8 : 0,
    sung: math.min(1, math.max(cuts, least - 0.1)),
  );
}

/// How an edit starts that starts with bar [from] of the song, and not at its
/// beginning: this many quarters of a beat ahead of the line, so that a line sung
/// into it is whole, or, where someone is in the middle of one, how long the song
/// takes to come in. [sung]: how much of a voice it starts in (0..1).
({int early, int soft, double sung}) startAt(SongMap m, int from) {
  if (m.sung.isEmpty) return (early: 0, soft: 0, sung: 0);
  double at(int q) => q < 0 || q >= m.sung.length ? 0 : m.sung[q];
  var best = 0, least = double.infinity, into = 0.0;
  for (var e = 0; e <= 12 && 16 * from - e >= 0; e++) {
    final q = 16 * from - e;
    // (A voice that is there before it as well is in the middle of a line.)
    final v = math.min(math.max(at(q - 1), at(q - 2)), at(q));
    if (v + 0.02 * e < least - 1e-9) (least, best, into) = (v + 0.02 * e, e, v);
  }
  return into > 0.35
      ? (early: 0, soft: 16, sung: into)
      : (early: best, soft: 0, sung: into);
}

/// A song with every part a multiple of 4 bars long, so that its kicks, fills
/// and builds, which go by fours, fit all of them. Two odd parts beside each
/// other that are even together are one, and what is over before the ending goes
/// with it. Else a loud part with two or three bars over plays its last ones
/// twice, and one with a single bar over leaves it out. A quiet one has its
/// bars taken out, or played twice, where that cuts the least singing.
class StraightSong {
  /// The song's bar behind each of these.
  final List<int> bars;

  /// The map of them.
  final SongMap map;

  /// Bars of the song before the first of these: its lead-in.
  final int lead;
  const StraightSong(this.bars, this.map, this.lead);

  /// The parts of [m] with what is odd about them put right where the song
  /// itself says how.
  static List<SongPart> _evened(SongMap m) {
    final out = <SongPart>[];
    SongPart cut(SongPart p, int from, int to, [SongPart? q]) {
      double of(List<double> v) => _mean(v, from, to);
      return SongPart(
        from,
        to,
        level: of(m.level),
        low: of(m.low),
        lift: from == 0 ? 0 : m.lift[from],
        voice: of(m.voice),
        kind: p.kind,
        hook: q == null
            ? p.hook
            : (p.hook * p.bars + q.hook * q.bars) / (p.bars + q.bars),
        role: p.role,
      );
    }

    for (final p in m.parts) {
      final b = out.isEmpty ? null : out.last;
      if (b != null &&
          b.bars % 4 != 0 &&
          p.bars % 4 != 0 &&
          (b.bars + p.bars) % 4 == 0 &&
          b.bars + p.bars <= 32 &&
          b.up == p.up) {
        // (The longer one says what it is.)
        out[out.length - 1] = b.bars > p.bars
            ? cut(b, b.from, p.to, p)
            : cut(p, b.from, p.to, b);
        continue;
      }
      out.add(p);
    }
    // What is quiet right before the ending belongs to it.
    while (out.length > 2 &&
        !out.last.up &&
        !out[out.length - 2].up &&
        out[out.length - 2].bars % 4 != 0 &&
        out.last.bars + out[out.length - 2].bars <= 24) {
      final l = out.removeLast(), p = out.removeLast();
      out.add(cut(l, p.from, l.to, p));
    }
    // The bars over before the ending are its start.
    if (out.length > 1) {
      final l = out.last, p = out[out.length - 2], over = p.bars % 4;
      if (over > 0 && p.bars > 4 && l.bars + over <= 24 && !l.up) {
        out[out.length - 2] = cut(p, p.from, p.to - over);
        out[out.length - 1] = cut(l, p.to - over, l.to);
      }
    }
    return out;
  }

  static SongPart _from(SongPart p, int from, int to) => SongPart(
    from,
    to,
    level: p.level,
    low: p.low,
    lift: p.lift,
    voice: p.voice,
    kind: p.kind,
    hook: p.hook,
    role: p.role,
  );

  /// The bars of the quiet part [p] ([over] too many for fours), and which of
  /// them play again: bars left out or played twice where nobody is cut off.
  /// [intoDrop]: a loud part comes after it, whose way in stays whole.
  static List<(int, bool)> _madeEven(
    SongMap m,
    SongPart p,
    int over,
    bool intoDrop,
  ) {
    var least = double.infinity, at = p.from, out = true;
    for (var x = p.from; x + over <= p.to; x++) {
      final c =
          cutBefore(m, x, x + over, calm: true).sung +
          0.06 * over +
          (x + over == p.to && intoDrop ? 0.5 : 0) +
          (x == p.from ? 0.05 : 0);
      if (c < least) (least, at, out) = (c, x, true);
    }
    final more = 4 - over;
    for (var x = p.from + more; x <= p.to; x++) {
      final c =
          cutBefore(m, x, x - more, calm: true).sung +
          0.2 +
          0.5 * _mean(m.voice, x - more, x);
      if (c < least) (least, at, out) = (c, x, false);
    }
    return [
      for (var b = p.from; b < at; b++) (b, false),
      if (!out)
        for (var b = at - more; b < at; b++) (b, true),
      for (var b = out ? at + over : at; b < p.to; b++) (b, false),
    ];
  }

  factory StraightSong.of(SongMap m) {
    final bars = <int>[];
    final parts = <SongPart>[];
    final twice = <int>{};
    var lead = 0;
    final own = _evened(m);
    for (final (i, p) in own.indexed) {
      final from = bars.length;
      // (A bar or two before the first part are its lead-in. The end of the
      // song is as long as it is.)
      if (i == 0 && p.bars < 4 && own.length > 1) {
        lead = p.bars;
        continue;
      }
      final last = i == own.length - 1;
      final over = last ? 0 : p.bars % 4;
      if (over > 0 && !p.up && p.bars > 4 && m.sung.isNotEmpty) {
        final next = own[i + 1];
        for (final (b, again) in _madeEven(m, p, over, next.up)) {
          if (again) twice.add(bars.length);
          bars.add(b);
        }
        parts.add(_from(p, from, bars.length));
        continue;
      }
      final keep = over == 1 ? p.to - 1 : p.to;
      for (var b = p.from; b < keep; b++) {
        bars.add(b);
      }
      if (over >= 2) {
        final want = 4 - over;
        for (var b = p.to - want; b < p.to; b++) {
          twice.add(bars.length);
          bars.add(math.max(p.from, b));
        }
      }
      if (bars.length == from) continue;
      parts.add(_from(p, from, bars.length));
    }
    List<double> of(List<double> v, [int per = 1]) => [
      for (final b in bars)
        for (var q = 0; q < per; q++) v[per * b + q],
    ];
    return StraightSong(
      bars,
      SongMap(
        bars: bars.length,
        beatBands: [
          for (final b in bars) ...m.beatBands.sublist(4 * b, 4 * b + 4),
        ],
        level: of(m.level),
        low: of(m.low),
        step: of(m.step),
        lift: [
          for (var i = 0; i < bars.length; i++)
            // (A bar that plays twice steps once.)
            i > 0 && bars[i] < bars[i - 1] ? 0.0 : m.lift[bars[i]],
        ],
        voice: of(m.voice),
        sung: m.sung.isEmpty ? const [] : of(m.sung, 16),
        parts: parts,
        sure: m.sure,
        twice: twice,
      ),
      lead,
    );
  }
}
