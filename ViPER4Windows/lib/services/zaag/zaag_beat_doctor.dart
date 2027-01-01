// The second look at the beat, as a DJ has it with one ear on the song: does the
// beat that was found hold from the first bar to the last?
//
// Three things go wrong. Following the hits by ear goes over to the off-beat
// where that is the louder one, and comes back later ([BeatFix.slip]). One even
// grid leaves a song that was cut together from parts a little beside each other
// ([BeatFix.parts]). And a beat that is right looks wrong to a check for the
// loudest hits, where the off-beat has them ([BeatFix.offBeat]).
//
// So every way the beat may go through the song is weighed at once: a steady
// beat that may jump, at a price, and at a high one where the jump is half a beat
// (songs hardly do that; being fooled does). It replaces the beat that was found
// only where it is clearly the better one.

import 'dart:math' as math;
import 'dart:typed_data';

/// What the second look did about the beat.
enum BeatFix {
  none('', ''),
  offBeat(
    'the hits between the beats are the louder ones',
    'The hits between the beats are louder than the ones on them. The beat '
        'was checked against the kick and the bass, and it is right.',
  ),
  slip(
    'it had slipped to the off-beat',
    'The beat had slipped over to the hits between the beats in a part of the '
        'song. It is back on the beat from start to end.',
  ),
  parts(
    'the song jumps between its parts',
    'Parts of this song sit a little beside each other. Every part now has '
        'the beat where its own hits are.',
  ),
  speed(
    'it was counted at the wrong speed',
    'The song was first counted at the wrong speed. Another one fits its hits '
        'from start to end.',
  );

  final String short, help;
  const BeatFix(this.short, this.help);
  static BeatFix named(Object? n) =>
      values.firstWhere((v) => v.name == n, orElse: () => none);
}

/// The hits of a song, frame by frame: all of it, and its low end.
class BeatEars {
  BeatEars(this.all, this.low, this.frameSec, this.frameOffset)
    : _all = _even(all),
      _low = _even(low);
  final Float64List all, low;
  final double frameSec, frameOffset;
  final Float64List _all, _low;

  // (A hit twice as loud is not twice as much of a beat.)
  static Float64List _even(Float64List e) {
    final s = [
      for (final v in e)
        if (v > 0) v,
    ]..sort();
    final top = s.isEmpty ? 1.0 : s[(s.length * .97).floor()];
    return Float64List.fromList([
      for (final v in e) math.sqrt(math.min(1.5, v / top)),
    ]);
  }

  double _at(Float64List e, double t) {
    final p = (t - frameOffset) / frameSec;
    // (As loud as it gets within 4 ms, either way.)
    return math.max(
      _between(e, p),
      math.max(_between(e, p - _near), _between(e, p + _near)),
    );
  }

  late final double _near = .004 / frameSec;
  static double _between(Float64List e, double p) {
    final i = p.floor();
    if (i < 0 || i + 1 >= e.length) return 0;
    return e[i] + (e[i + 1] - e[i]) * (p - i);
  }

  /// (The attack of a kick is the beat; its low end can come a while later, so
  /// it only tells the beat from what is between.)
  double hit(double t) => _at(_all, t);
  double kick(double t) => _at(_low, t);

  /// The same with the low end that comes with it, or up to 50 ms after.
  double beat(double t) {
    var deep = 0.0;
    for (var d = 0.0; d <= .05; d += .01) {
      deep = math.max(deep, _between(_low, (t + d - frameOffset) / frameSec));
    }
    return hit(t) + .6 * deep;
  }
}

/// What a jump of [d] beats costs, in beats that are hit in full.
double jumpCost(double d) {
  final x = (d - d.roundToDouble()).abs();
  if (x < .035) return 0;
  // (Half a beat, a quarter: where the other hits of a bar are.)
  if (x > .42) return 36;
  if ((x - .25).abs() < .05) return 22;
  return 12 + 14 * x;
}

/// A beat under this is not sure.
const kBeatSure = .6;

const _ways = 96, _span = 16;

/// The beat of a song as the second look has it: [beats], or others. [beat]: how
/// long one is, seconds; [grid]: the even beat all over the song, which is on
/// the right half of it.
({List<double> beats, BeatFix fix, double was, double now}) secondLook(
  List<double> beats,
  List<double> grid,
  double beat,
  BeatEars ears,
  double duration,
) {
  final none = (beats: beats, fix: BeatFix.none, was: 0.0, now: 0.0);
  final n = (duration / beat).floor();
  if (n < 64 || beats.length < 64) return none;
  // Every beat of an even line, at every place a beat can be.
  final hits = [
    for (var i = 0; i < n; i++)
      Float64List.fromList([
        for (var s = 0; s < _ways; s++) ears.beat((i + s / _ways) * beat),
      ]),
  ];
  // (What is hit anyway, around there, says nothing.)
  for (var i = 0; i < n; i += 8) {
    final to = math.min(n, i + 8);
    var sum = 0.0;
    for (var k = i; k < to; k++) {
      sum += hits[k].fold(0.0, (a, b) => a + b);
    }
    final mean = sum / (to - i) / _ways;
    for (var k = i; k < to; k++) {
      for (var s = 0; s < _ways; s++) {
        hits[k][s] -= mean;
      }
    }
  }
  final cost = [for (var d = 0; d < _ways; d++) jumpCost(d / _ways)];
  var sum = Float64List.fromList(hits.first);
  final from = [Int32List(_ways)];
  for (var i = 1; i < n; i++) {
    final next = Float64List(_ways), came = Int32List(_ways);
    for (var s = 0; s < _ways; s++) {
      var best = sum[s], at = s;
      for (var p = 0; p < _ways; p++) {
        final d = (s - p).abs();
        // (A little beside itself is a jump too: the line is even.)
        final v = sum[p] - (d == 0 ? 0 : math.max(4, cost[d]));
        if (v > best) (best, at) = (v, p);
      }
      next[s] = best + hits[i][s];
      came[s] = at;
    }
    sum = next;
    from.add(came);
  }
  var s = 0;
  for (var p = 1; p < _ways; p++) {
    if (sum[p] > sum[s]) s = p;
  }
  final way = Int32List(n);
  for (var i = n - 1; i >= 0; i--) {
    way[i] = s;
    s = from[i][s];
  }
  // As times: a jump goes the short way round.
  var at = <double>[];
  var turn = 0.0;
  for (var i = 0; i < n; i++) {
    if (i > 0) {
      final d = (way[i] - way[i - 1]) / _ways;
      turn -= d.roundToDouble();
    }
    at.add((i + turn + way[i] / _ways) * beat);
  }
  // On the beat, not between, all of it at once: as the grid is, unless the
  // kick says otherwise.
  var near = 0;
  for (var i = 0; i < at.length; i++) {
    final d = (at[i] - grid.first) / beat;
    if ((d - d.roundToDouble()).abs() < .25) near++;
  }
  double low(double by) => at.fold(0.0, (v, t) => v + ears.kick(t + by));
  final on = low(0), off = low(beat / 2);
  if (near * 2 >= at.length ? off > 1.25 * on : on < 1.25 * off) {
    at = [for (final t in at) t + beat / 2];
  }
  at = _lines(at, beat, ears);
  while (at.first - beat >= 0) {
    at.insert(0, at.first - beat);
  }
  at = [
    for (final t in at)
      if (t >= 0 && t < duration) t,
  ];
  while (at.last + beat < duration) {
    at.add(at.last + beat);
  }
  final was = worth(beats, beat, ears, found: true);
  final now = worth(at, beat, ears);
  if (now < was + math.max(8, .06 * was.abs()) ||
      !_other(beats, at, beat) ||
      // (What makes it less sure is no cure.)
      sureOf(at, beat, ears) < sureOf(beats, beat, ears) - .06) {
    return (beats: beats, fix: BeatFix.none, was: was, now: now);
  }
  // (Where it goes over to the other half of the beat, the kick has to be there:
  // a song may do that.)
  final (:here, :there, :count) = _moved(beats, at, beat, ears);
  if (count >= 16 && there < 1.05 * here) {
    return (beats: beats, fix: BeatFix.none, was: was, now: now);
  }
  final slipped = _steps(beats, beat).any((d) => jumpCost(d) >= 20);
  return (
    beats: at,
    fix: slipped ? BeatFix.slip : BeatFix.parts,
    was: was,
    now: now,
  );
}

/// The low end, as loud as it is, on the beats of [a] and of [b] where those two
/// are a third of a beat apart or more, and how many those are.
({double here, double there, int count}) _moved(
  List<double> a,
  List<double> b,
  double beat,
  BeatEars ears,
) {
  var here = 0.0, there = 0.0, k = 0, count = 0;
  for (final t in b) {
    while (k + 1 < a.length && (a[k + 1] - t).abs() <= (a[k] - t).abs()) {
      k++;
    }
    if ((a[k] - t).abs() < .33 * beat) continue;
    here += ears._at(ears.low, a[k]);
    there += ears._at(ears.low, t);
    count++;
  }
  return (here: here, there: there, count: count);
}

/// Whether [b] is another beat than [a] for 16 beats or more, not the same a hair
/// beside.
bool _other(List<double> a, List<double> b, double beat) {
  var k = 0, row = 0;
  for (final t in b) {
    while (k + 1 < a.length && (a[k + 1] - t).abs() <= (a[k] - t).abs()) {
      k++;
    }
    row = (a[k] - t).abs() > math.max(.02, .05 * beat) ? row + 1 : 0;
    if (row >= 16) return true;
  }
  return false;
}

/// The pieces between the jumps of [t], each on the line its own hits are on.
List<double> _lines(List<double> t, double beat, BeatEars ears) {
  final out = [...t];
  for (var a = 0; a < t.length;) {
    var b = a + 1;
    while (b < t.length && (t[b] - t[b - 1] - beat).abs() < 1e-6) {
      b++;
    }
    final n = b - a, mid = (n - 1) / 2;
    if (n >= 16) {
      final ends = n < 48 ? 0 : 6;
      var most = -1.0, x0 = 0.0, y0 = 0.0;
      for (var y = -ends; y <= ends; y++) {
        for (var x = -5; x <= 5; x++) {
          var v = 0.0;
          for (var i = 0; i < n; i++) {
            v += ears.hit(
              t[a + i] + .002 * x + (mid == 0 ? 0 : .004 * y * (i - mid) / mid),
            );
          }
          // (Of two as good, the one in the middle.)
          v -= 1e-3 * (x.abs() + y.abs());
          if (v > most) (most, x0, y0) = (v, .002 * x, .004 * y);
        }
      }
      for (var i = 0; i < n; i++) {
        out[a + i] = t[a + i] + x0 + (mid == 0 ? 0 : y0 * (i - mid) / mid);
      }
    }
    a = b;
  }
  return out;
}

/// How far the beat moves beside an even one from each [_span] beats to the
/// next, in beats.
List<double> _steps(List<double> t, double beat) {
  final at = <double>[];
  for (var i = 0; i + _span <= t.length; i += _span ~/ 2) {
    final v = [for (var k = i; k < i + _span; k++) t[k] / beat - k]..sort();
    at.add(v[_span ~/ 2]);
  }
  return [for (var i = 2; i < at.length; i++) at[i] - at[i - 2]];
}

/// How good [t] is as the beat of the song: what is hit on it, more than beside
/// it, and no jumps for nothing. ([found]: as it was followed by ear, where a
/// player's own tempo is no jump.)
double worth(List<double> t, double beat, BeatEars ears, {bool found = false}) {
  var sum = 0.0;
  for (final x in t) {
    var all = 0.0;
    for (var k = 0; k < 24; k++) {
      all += ears.beat(x + k * beat / 24);
    }
    sum += ears.beat(x) - all / 24;
  }
  // (A step is seen more than once; the largest counts.)
  var most = 0.0;
  for (final d in _steps(t, beat).followedBy([0])) {
    final c = found && d.abs() < .1 ? 0.0 : jumpCost(d);
    if (c == 0) {
      sum -= most;
      most = 0;
    }
    most = math.max(most, c);
  }
  return sum;
}

/// How sure a beat can be at the most, from how many of [beats] are hit: what was
/// followed by ear always fits the hits it went to, but a rhythm has one on
/// half of its beats or more, and hits at random on one in five.
double sureAtMost(List<double> beats, BeatEars ears) => beats.isEmpty
    ? 0
    : math.min(
        1,
        1.5 * beats.fold(0.0, (s, t) => s + ears.hit(t)) / beats.length,
      );

/// How sure the beat is, 0..1: the share of the song, 8 seconds at a time, where
/// [beats] are on its hits. Where the louder hits are half a beat later they
/// still have to be on hits of their own, and be the ones of the kick in enough
/// of the song. 0 where it has no rhythm at all.
double sureOf(List<double> beats, double beat, BeatEars ears) {
  if (beats.length < 6 || beat <= 0) return 0;
  const step = .002, near = 6;
  final k = (beat / 2 / step).floor();
  var counted = 0, sure = 0, between = 0, kick = 0;
  (double on, double top, double mid, int at) look(
    Float64List e,
    int a,
    int b,
  ) {
    final s = [
      for (var d = -k; d <= k; d++)
        [
          for (var i = a; i < b; i++) ears._at(e, beats[i] + d * step),
        ].fold(0.0, (x, y) => x + y),
    ];
    final order = [...s]..sort();
    var on = 0.0;
    for (var d = -math.min(near, k); d <= math.min(near, k); d++) {
      on = math.max(on, s[k + d]);
    }
    return (
      on,
      order.last,
      order[order.length ~/ 2],
      s.indexOf(order.last) - k,
    );
  }

  var a = 0;
  for (var t = 0.0; t <= beats.last; t += 8) {
    while (a < beats.length && beats[a] < t) {
      a++;
    }
    var b = a;
    while (b < beats.length && beats[b] < t + 8) {
      b++;
    }
    if (b - a < 6) continue;
    final (on, top, mid, at) = look(ears.all, a, b);
    if (top <= 0 || top < 1.5 * mid) continue;
    counted++;
    final (lowOn, lowTop, lowMid, _) = look(ears.low, a, b);
    final onKick = lowTop > 1.5 * lowMid && lowOn >= .85 * lowTop;
    if (onKick) kick++;
    if (on >= .85 * top) {
      sure++;
    } else if ((at.abs() * step / beat - .5).abs() < .06 &&
        on >= .4 * top &&
        on >= 1.5 * mid) {
      between++;
    }
  }
  if (counted == 0) return 0;
  if (kick >= .4 * counted) sure += between;
  return sure / counted;
}
