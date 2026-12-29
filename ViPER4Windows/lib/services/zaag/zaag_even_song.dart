// The song at one level under kicks that open up and shut: no line of the
// singing jumps out over them, and in a break they stay behind the song.
//
// Only for kicks that ask for it ([KickMixRule.songOver],
// [KickMixRule.breakUnder]); every other mix goes past all of this.

import 'dart:math' as math;
import 'dart:typed_data';

import '../clean/clean_dsp.dart' show Biquad;
import 'zaag_tape.dart';

/// What a voice and the metal of a kick share, Hz: what is measured here.
const _from = 300.0, _to = 4000.0;

/// Only what is over this moves, Hz: the low of a kick and of the song stays.
/// (A gentle split: one that is steep would lift or dip what is just over it.)
const _split = 120.0;

/// How much of the voice range is on the side of the split that moves.
const _moves = 0.96;

/// How far the singing may be turned back for standing over the kicks, dB.
const kSingingBackMax = 7.0;

/// How much less than its limit a kick in a break may have in a bar that is sung
/// all through, dB; and how much the bars that lead into a drop may have more,
/// the last one first: a build grows with its kicks.
const kBreakSungDb = 1.5, kRunInDb = [2.5, 4.0, 3.0, 1.0];

/// How far under the middle of its break the song may be before the kicks of
/// those bars go down with it no further, dB: it is filtered out there.
const kRunInFloorDb = 3.0;

double _db(double p) => 10 * math.log(p + 1e-14) / math.ln10;
double _gain(double db) => math.pow(10, db / 20).toDouble();
double _middle(List<double> v) {
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

/// The level of [x] (interleaved) in the voice range between each of [at]
/// (frames, in order) and the next, dB.
List<double> _levels(Float32List x, int sr, List<int> at) {
  final f = [Biquad.highpass(_from, sr), Biquad.lowpass(_to, sr)];
  final frames = x.length ~/ 2;
  final out = <double>[];
  // (The filters settle for a moment first.)
  final lead = (0.02 * sr).round();
  var k = -1;
  var sum = 0.0;
  for (
    var i = math.max(0, at.first - lead);
    i < math.min(frames, at.last);
    i++
  ) {
    while (k + 1 < at.length && i >= at[k + 1]) {
      if (k >= 0) out.add(sum / math.max(1, at[k + 1] - at[k]) / 2);
      sum = 0;
      k++;
    }
    for (var c = 0; c < 2; c++) {
      final v = f[1].run(c, f[0].run(c, x[2 * i + c]));
      sum += v * v;
    }
  }
  if (k >= 0 && k + 1 < at.length) {
    out.add(sum / math.max(1, at[k + 1] - at[k]) / 2);
  }
  while (out.length < at.length - 1) {
    out.add(0);
  }
  return [for (final v in out) _db(v)];
}

/// The level by which [x] goes up (dB) from frame [a] to [b], over
/// the low end only.
void _turn(Float32List x, int sr, int a, int b, double Function(int i) db) {
  final k = 1 - math.exp(-2 * math.pi * _split / sr);
  final low = Float64List(2);
  final from = math.max(0, a - (0.02 * sr).round());
  double turn(int i) =>
      i < a ? 0 : math.max(-1.0, (_gain(db(math.min(b, i))) - 1) / _moves);
  const step = 32;
  for (var i0 = from; i0 < b; i0 += step) {
    final g0 = turn(i0), g1 = turn(i0 + step);
    for (var i = i0; i < math.min(b, i0 + step); i++) {
      final g = i < a ? 0.0 : g0 + (g1 - g0) * (i - i0) / step;
      for (var c = 0; c < 2; c++) {
        final v = x[2 * i + c];
        low[c] += k * (v - low[c]);
        x[2 * i + c] = v + (v - low[c]) * g;
      }
    }
  }
}

/// Turns [music] back in the drops [parts] (seconds) where it stands more than
/// [over] dB over the [kicks] ([kickGain] of them play): a bar that is all voice
/// comes forward with the rest of the singing though nothing covers it. Every
/// half bar as much as it needs, and from one to the next without a step.
/// Returns how much for each of them, dB (0 or less).
List<List<double>> levelSinging(
  Float32List music,
  Float32List kicks,
  int sr,
  List<(double, double)> parts,
  double beat, {
  required double kickGain,
  required double Function(double t) over,
}) {
  final frames = music.length ~/ 2;
  return [
    for (final (a, b) in parts)
      () {
        final n = math.max(1, ((b - a) / (2 * beat)).round());
        final len = (b - a) / n;
        final at = [
          for (var i = 0; i <= n; i++)
            ((a + i * len) * sr).round().clamp(0, frames),
        ];
        final kick = _middle(_levels(kicks, sr, at)) + 2 * _db(kickGain);
        final song = taped(() => _levels(music, sr, at));
        final down = [
          for (var i = 0; i < n; i++)
            (kick + over(a + (i + 0.5) * len) - song[i])
                .clamp(-kSingingBackMax, 0.0)
                .toDouble(),
        ];
        if (down.every((d) => d == 0)) return down;
        // (Flat over the middle of each, a slope of a beat to the next.)
        final slope = beat * sr / 2;
        double curve(int i) {
          final k = (((i / sr - a) / len).floor()).clamp(0, n - 1);
          final before = i - at[k], after = at[k + 1] - i;
          if (k > 0 && before < slope) {
            return down[k] +
                (down[k - 1] - down[k]) * 0.5 * (1 - before / slope);
          }
          if (k + 1 < n && after < slope) {
            return down[k] +
                (down[k + 1] - down[k]) * 0.5 * (1 - after / slope);
          }
          return down[k];
        }

        _turn(music, sr, at.first, at.last, curve);
        return down;
      }(),
  ];
}

/// How far a song may swing with the beat, dB, before its quiet part comes up,
/// and by how much that does at most.
const kBeatSwingDb = 3.0, kBeatLiftMax = 4.0;

/// Into how many pieces a beat is cut to see that.
const _swings = 16;

/// Lifts the quiet part of the beat in the drops [parts] (seconds) of a [music]
/// that swings by more than [kBeatSwingDb] with every beat: a song that pumps by
/// itself, under a kick it was not made for. Every beat of a drop by the same
/// curve. Returns the highest point of it for each of them, dB.
List<double> steadyBeat(
  Float32List music,
  int sr,
  List<(double, double)> parts,
  double beat,
) {
  final frames = music.length ~/ 2;
  return [
    for (final (a, b) in parts)
      () {
        final n = ((b - a) / beat * _swings).floor();
        if (n < 8 * _swings) return 0.0;
        final at = [
          for (var i = 0; i <= n; i++)
            ((a + i * beat / _swings) * sr).round().clamp(0, frames),
        ];
        final sums = Float64List(_swings);
        for (final (i, v) in taped(() => _levels(music, sr, at)).indexed) {
          sums[i % _swings] += math.pow(10, v / 10);
        }
        // (A little round: one short hit is not the level of its beat.)
        final level = [
          for (var i = 0; i < _swings; i++)
            _db(
              (sums[(i + _swings - 1) % _swings] +
                      2 * sums[i] +
                      sums[(i + 1) % _swings]) /
                  4,
            ),
        ];
        final from = level.reduce(math.max) - kBeatSwingDb;
        final up = [
          for (final v in level) (from - v).clamp(0.0, kBeatLiftMax).toDouble(),
        ];
        final most = up.reduce(math.max);
        if (most < 0.3) return 0.0;
        final end = at.last / sr;
        _turn(music, sr, at.first, at.last, (i) {
          final x = ((i / sr - a) / beat * _swings - 0.5) % _swings;
          final k = x.floor() % _swings, f = x - x.floorToDouble();
          final v = up[k] + (up[(k + 1) % _swings] - up[k]) * f;
          // (From nothing, and back to it.)
          return v * math.min(1.0, math.min(i / sr - a, end - i / sr) / 0.02);
        });
        return most;
      }(),
  ];
}

/// A stop of the kicks in a drop from [start] to [end], and where what the song
/// was under them starts that it is heard against, seconds.
typedef KickStop = ({double under, double start, double end});

/// How much further than by itself the song may come up in a stop, dB.
const kStopUpMost = 1.5;

/// How far [music] comes up in each of [stops], dB.
List<double> stopRises(Float32List music, int sr, List<KickStop> stops) {
  final frames = music.length ~/ 2;
  int at(double t) => (t * sr).round().clamp(0, frames);
  return [
    for (final s in stops)
      if (taped(() => _levels(music, sr, [at(s.under), at(s.start), at(s.end)]))
          case [final under, final stop])
        stop - under
      else
        0,
  ];
}

/// Holds [music] back in the [stops] of a drop where it comes up by more than
/// [kStopUpMost] over what it did by itself ([was], see [stopRises]): a line that
/// was turned back under the kicks would jump out of the hole they leave.
/// Returns how much for each of them, dB (0 or less).
List<double> holdStops(
  Float32List music,
  int sr,
  List<KickStop> stops,
  List<double> was,
) {
  final now = stopRises(music, sr, stops);
  return [
    for (final (k, s) in stops.indexed)
      () {
        final down = math.min(0.0, was[k] + kStopUpMost - now[k]);
        if (down > -0.5) return 0.0; // (nobody hears that)
        final a = (s.start * sr).round(), b = (s.end * sr).round();
        final into = 0.03 * sr, back = 0.012 * sr;
        _turn(
          music,
          sr,
          a,
          math.min(b, music.length ~/ 2),
          (i) => down * math.min(1.0, math.min((i - a) / into, (b - i) / back)),
        );
        return down;
      }(),
  ];
}

/// How far kicks were turned down from one second to another, dB.
typedef KickDown = ({double start, double end, double db});

/// [downs] without what lies in the drops [parts] (seconds, in order): what
/// was a break in the file can be one of them by now.
List<KickDown> downsOutside(
  List<KickDown> downs,
  List<(double, double)> parts,
) {
  var out = downs;
  for (final (a, b) in parts) {
    out = [
      for (final d in out)
        if (d.end <= a || d.start >= b)
          d
        else ...[
          if (a - d.start > 1e-3) (start: d.start, end: a, db: d.db),
          if (d.end - b > 1e-3) (start: b, end: d.end, db: d.db),
        ],
    ];
  }
  return out;
}

/// A bar's level holds until just before its first kick, then slides to the next
/// one's, seconds: none changes as it rings but the last one before it.
const _early = 0.012, _slide = 0.03;

/// Turns [kicks] (from second [from] on) as [kicksUnderSong] did in the file
/// ([downs], in order): for kicks that play live.
void turnKicks(
  Float32List kicks,
  int sr,
  List<KickDown> downs, {
  double from = 0,
}) {
  final frames = kicks.length ~/ 2;
  // (The spans that touch are one run.)
  for (var k = 0; k < downs.length;) {
    var e = k + 1;
    while (e < downs.length && downs[e].start - downs[e - 1].end < 1e-3) {
      e++;
    }
    final run = downs.sublist(k, e);
    k = e;
    int at(double t) => ((t - from) * sr).round();
    final a = math.max(0, at(run.first.start));
    final b = math.min(frames, at(run.last.end));
    if (a >= b) continue;
    _turn(kicks, sr, a, b, (i) => _kickDown(run, from + i / sr));
  }
}

/// The level of a [run] of spans that touch at [t], dB.
double _kickDown(List<KickDown> run, double t) {
  var k = 0;
  while (k + 1 < run.length && t >= run[k + 1].start - _early) {
    k++;
  }
  if (k + 1 == run.length) return run[k].db;
  final to = run[k + 1].start - _early - t;
  return to < _slide
      ? run[k + 1].db + (run[k].db - run[k + 1].db) * to / _slide
      : run[k].db;
}

/// How far under the middle of its break the song of a bar may be before the
/// kicks there go down with it no further, dB, and how far they go down at most:
/// in a hole of the song they are all there is.
const kBreakFloorDb = 12.0, kBreakDownMax = 24.0;

/// Turns the kicks outside the drops down to [under] dB under the song of their
/// bar, further where somebody sings ([sung]: how sure that is at a frame), not
/// as far in the last bars before a drop, which they lead into ([kRunInDb]).
/// Their low end stays. [rests]: those parts in seconds, each up to the drop after it;
/// [kicks] ([kickGain] of them) are in [music], and so is [drums]; [alsoIn]:
/// the kicks as they are in it, where that is another track; [asked]: how far
/// the user moved kicks by hand, dB, which they stay moved by. Returns how much
/// for each bar, dB (0 or less), the first one first; nothing for a part where
/// none had to go down.
List<KickDown> kicksUnderSong(
  Float32List music,
  Float32List kicks,
  int sr,
  List<(double, double)> rests,
  double bar, {
  required double kickGain,
  required double under,
  Float32List? drums,
  Float32List? alsoIn,
  List<KickDown> asked = const [],
  double Function(int i)? sung,
}) {
  final frames = music.length ~/ 2;
  final inIt = alsoIn ?? kicks;
  return [
    for (final (a, b) in rests)
      ...() {
        final n = ((b - a) / bar + 0.02).floor();
        if (n < 1) return const <KickDown>[];
        final at = [
          for (var i = n; i >= 0; i--)
            ((b - i * bar) * sr).round().clamp(0, frames),
        ];
        final x0 = 2 * math.max<int>(0, at.first - (0.02 * sr).round());
        final x1 = 2 * at.last;
        final song = Float32List(x1 - x0);
        for (var i = x0; i < x1; i++) {
          song[i - x0] = music[i] - inIt[i] * kickGain - (drums?[i] ?? 0);
        }
        final near = [for (final x in at) x - x0 ~/ 2];
        final s = taped(() => _levels(song, sr, near));
        var plain = Float32List.sublistView(inIt, x0, x1);
        for (final q in asked) {
          final from = math.max(x0, 2 * (q.start * sr).round()) - x0;
          final to = math.min(x1, 2 * (q.end * sr).round()) - x0;
          if (from >= to) continue;
          if (identical(plain.buffer, inIt.buffer)) {
            plain = Float32List.fromList(plain);
          }
          final g = _gain(-q.db);
          for (var i = from; i < to; i++) {
            plain[i] *= g;
          }
        }
        final k = [
          for (final v in _levels(plain, sr, near)) v + 2 * _db(kickGain),
        ];
        final middle = _middle(s), floor = middle - kRunInFloorDb;
        final down = [
          for (var i = 0; i < n; i++)
            () {
              final left = n - 1 - i;
              var most = math.max(s[i], middle - kBreakFloorDb) - under;
              if (left < kRunInDb.length) {
                most = math.max(s[i], floor) - under + kRunInDb[left];
              }
              if (sung != null) {
                var sure = 0.0;
                for (var q = 0; q < 32; q++) {
                  final j = at[i] + (at[i + 1] - at[i]) * q ~/ 32;
                  sure += sung(math.min(j, frames - 1)) / 32;
                }
                most -= kBreakSungDb * sure.clamp(0.0, 1.0);
              }
              return (most - k[i]).clamp(-kBreakDownMax, 0.0).toDouble();
            }(),
        ];
        if (down.every((d) => d == 0)) return const <KickDown>[];
        final run = [
          for (var i = 0; i < n; i++)
            (start: b - (n - i) * bar, end: b - (n - 1 - i) * bar, db: down[i]),
        ];
        double curve(int i) => _kickDown(run, i / sr);
        final was = Float32List.fromList(
          Float32List.sublistView(inIt, 2 * at.first, 2 * at.last),
        );
        _turn(kicks, sr, at.first, at.last, curve);
        if (alsoIn != null) _turn(alsoIn, sr, at.first, at.last, curve);
        for (var i = 2 * at.first; i < 2 * at.last; i++) {
          music[i] += (inIt[i] - was[i - 2 * at.first]) * kickGain;
        }
        return run;
      }(),
  ];
}
