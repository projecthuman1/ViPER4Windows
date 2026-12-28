// How a kick is measured where it is not enough that it plays: how loud its
// low, its body and its metal are in every step of a beat, and what of a change
// is there to hear. For kick_fit.dart and the tests of the kick designer.

import 'dart:math' as math;
import 'dart:typed_data';

/// The steps of a beat that are looked at.
const kLooks = 24;

double dbOf(double power) => 10 * math.log(power + 1e-12) / math.ln10;

/// The middle of [s] (stereo interleaved).
Float64List middleOf(Float32List s) => Float64List.fromList([
  for (var i = 0; i < s.length ~/ 2; i++) (s[2 * i] + s[2 * i + 1]) / 2,
]);

/// [x] over ([high]) or under [hz], steep and not late.
Float64List passed(
  List<double> x,
  double hz, {
  bool high = false,
  int sr = 44100,
}) {
  var o = Float64List.fromList(x);
  for (var way = 0; way < 2; way++) {
    for (final q in const [0.541, 1.307]) {
      final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q);
      final c = math.cos(w), a0 = 1 + al;
      final b1 = (high ? -1 - c : 1 - c) / a0;
      final b0 = (high ? 1 + c : 1 - c) / 2 / a0;
      final a1 = -2 * c / a0, a2 = (1 - al) / a0;
      var z1 = 0.0, z2 = 0.0;
      for (var i = 0; i < o.length; i++) {
        final v = o[i], y = b0 * v + z1;
        z1 = b1 * v - a1 * y + z2;
        z2 = b0 * v - a2 * y;
        o[i] = y;
      }
    }
    o = Float64List.fromList(o.reversed.toList());
  }
  return o;
}

Float64List bandOf(List<double> x, double from, double to, {int sr = 44100}) =>
    passed(passed(x, from, high: true, sr: sr), to, sr: sr);

/// The level of [x] from [from] seconds on, for [len] seconds, dB.
double levelOf(Float64List x, double from, double len, {int sr = 44100}) {
  final a = math.max(0, (from * sr).round());
  final b = math.min(x.length, ((from + len) * sr).round());
  var s = 0.0;
  for (var i = a; i < b; i++) {
    s += x[i] * x[i];
  }
  return dbOf(s / math.max(1, b - a));
}

double peakOf(Float32List s) => s.fold(0.0, (a, x) => math.max(a, x.abs()));

/// How far apart the loudest and the quietest of [l] are.
double swingOf(List<double> l) => l.reduce(math.max) - l.reduce(math.min);

/// The mean over [beats] beats from beat [from] on, step by step.
List<double> foldedBeat(
  double Function(double at) level,
  double beat, {
  int from = 1,
  int beats = 4,
}) => [
  for (var i = 0; i < kLooks; i++)
    dbOf(
      [
            for (var q = from; q < from + beats; q++)
              math.pow(10, level((q + i / kLooks) * beat) / 10).toDouble(),
          ].reduce((a, b) => a + b) /
          beats,
    ),
];

/// The level of [x] in every step of a beat.
List<double> stepsOf(
  Float64List x,
  double beat, {
  int from = 1,
  int beats = 4,
  int sr = 44100,
}) => foldedBeat(
  (t) => levelOf(x, t - 0.005, beat / kLooks + 0.010, sr: sr),
  beat,
  from: from,
  beats: beats,
);

/// How loud the note [hz] itself is around [at] seconds, over three waves.
double noteAt(Float64List x, double hz, double at, {int sr = 44100}) {
  final n = (3 * sr / hz).round(), c = (at * sr).round() - n ~/ 2;
  var re = 0.0, im = 0.0, all = 0.0;
  for (var k = 0; k < n; k++) {
    if (c + k < 0 || c + k >= x.length) continue;
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * k / n);
    all += w;
    re += w * x[c + k] * math.cos(2 * math.pi * hz * k / sr);
    im += w * x[c + k] * math.sin(2 * math.pi * hz * k / sr);
  }
  return all == 0 ? -120 : dbOf(2 * (re * re + im * im) / all / all);
}

/// The low note in every step of a beat.
List<double> lowSteps(
  Float32List s,
  double beat,
  double hz, {
  int from = 1,
  int beats = 4,
  int sr = 44100,
}) {
  final x = middleOf(s);
  return foldedBeat(
    (t) => noteAt(x, hz, t + beat / 48, sr: sr),
    beat,
    from: from,
    beats: beats,
  );
}

/// [s] as the ear weighs it at an ordinary level (its middle).
Float64List heardOf(Float32List s, {int sr = 44100}) {
  var x = middleOf(s);
  Float64List one(Float64List x, double hz, bool high) {
    final k = math.tan(math.pi * hz / sr), a = (k - 1) / (k + 1);
    final g = high ? 1 / (1 + k) : k / (1 + k);
    var px = 0.0, py = 0.0;
    final o = Float64List(x.length);
    for (var i = 0; i < x.length; i++) {
      py = g * (high ? x[i] - px : x[i] + px) - a * py;
      px = x[i];
      o[i] = py;
    }
    return o;
  }

  for (final f in const [20.6, 20.6, 107.7, 737.9]) {
    x = one(x, f, true);
  }
  return one(one(x, 12194, false), 12194, false);
}

/// How alike two beats go, -1 to 1; what is far down counts as gone.
double alike(List<double> a, List<double> b) {
  List<double> cut(List<double> x) {
    final top = x.reduce(math.max);
    return [for (final v in x) math.max(v - top, -26.0)];
  }

  final p = cut(a), q = cut(b), n = p.length;
  final mp = p.reduce((a, b) => a + b) / n, mq = q.reduce((a, b) => a + b) / n;
  var c = 0.0, u = 0.0, v = 0.0;
  for (var i = 0; i < n; i++) {
    c += (p[i] - mp) * (q[i] - mq);
    u += (p[i] - mp) * (p[i] - mp);
    v += (q[i] - mq) * (q[i] - mq);
  }
  return c / math.sqrt(u * v + 1e-9);
}

/// The loudest millisecond over 4 kHz between [from] and [to] seconds, dB.
double sharpest(Float32List s, double from, double to, {int sr = 44100}) {
  final x = passed(middleOf(s), 4000, high: true, sr: sr);
  var top = -120.0;
  for (var t = from; t < to; t += 0.0005) {
    top = math.max(top, levelOf(x, t, 0.001, sr: sr));
  }
  return top;
}

/// The levels of [s] in bands half an octave wide from [low] Hz on, between
/// [from] and [to] seconds, dB.
List<double> bandsOf(
  Float32List s,
  double from,
  double to, {
  double low = 180,
  int sr = 44100,
}) {
  final x = middleOf(s);
  return [
    for (var f = low; f < 14000; f *= math.sqrt2)
      levelOf(
        bandOf(x, f, math.min(0.45 * sr, f * math.sqrt2), sr: sr),
        from,
        to - from,
        sr: sr,
      ),
  ];
}

/// How another colour [b] is than [a], dB: the mean distance of their bands with
/// the difference in level taken out. Bands far under the loudest one do not
/// count.
double otherColour(List<double> a, List<double> b) {
  final top = a.reduce(math.max), ds = <double>[];
  for (var i = 0; i < a.length; i++) {
    if (a[i] > top - 45 || b[i] > top - 45) ds.add(b[i] - a[i]);
  }
  final m = ds.reduce((a, b) => a + b) / ds.length;
  return ds.fold(0.0, (s, x) => s + (x - m).abs()) / ds.length;
}

/// How another sound [b] is than [a] moment by moment, dB: the mean distance of
/// their bands (over [low] Hz) in every 6 ms between [from] and [to] seconds,
/// where either is less than 30 dB under the loudest.
double otherSound(
  Float32List a,
  Float32List b,
  double from,
  double to, {
  double low = 180,
  int sr = 44100,
}) {
  List<List<double>> look(Float32List s) {
    final x = Float64List.sublistView(
      middleOf(s),
      0,
      math.min(s.length ~/ 2, ((to + 0.05) * sr).round()),
    );
    return [
      for (var f = low; f < 14000; f *= math.sqrt2)
        () {
          final y = bandOf(x, f, math.min(0.45 * sr, f * math.sqrt2), sr: sr);
          return [
            for (var t = from; t < to; t += 0.006) levelOf(y, t, 0.006, sr: sr),
          ];
        }(),
    ];
  }

  final p = look(a), q = look(b);
  final top = p.expand((x) => x).reduce(math.max);
  var sum = 0.0, n = 0;
  for (var i = 0; i < p.length; i++) {
    for (var j = 0; j < p[i].length; j++) {
      final u = math.max(p[i][j], top - 40), v = math.max(q[i][j], top - 40);
      if (math.max(u, v) < top - 30) continue;
      sum += (u - v).abs();
      n++;
    }
  }
  return sum / math.max(1, n);
}
