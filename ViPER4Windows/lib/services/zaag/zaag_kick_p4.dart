// Kick P4: a kick made the way a zaag kick is made in a synth patch. A
// sine sub and two harmonic oscillators (the second hard-synced) through
// a moving low shelf and a fixed bell, spread by detuned, slowly moving
// copies, then squared: everything that comes after shapes that square.
// Every move follows three envelopes, one beat long.
//
// Rules it keeps: no pitch moves anywhere (the notes hold from the first
// sample); the sub is there from the first sample, so the low end lands
// on the hit; the low end is mono; the top is never gated. Nothing is read
// from a file, and the same note in gives the same samples out.

import 'dart:math';
import 'dart:typed_data';

/// One biquad whose settings can change as it runs (the usual audio EQ
/// cookbook shapes).
class _Biq {
  double _b0 = 1, _b1 = 0, _b2 = 0, _a1 = 0, _a2 = 0, _z1 = 0, _z2 = 0;

  void _set(double b0, double b1, double b2, double a0, double a1, double a2) {
    _b0 = b0 / a0;
    _b1 = b1 / a0;
    _b2 = b2 / a0;
    _a1 = a1 / a0;
    _a2 = a2 / a0;
  }

  void peak(double hz, double q, double db, double fs) {
    final w = 2 * pi * hz / fs, cs = cos(w), al = sin(w) / (2 * q);
    final a = pow(10, db / 40).toDouble();
    _set(1 + al * a, -2 * cs, 1 - al * a, 1 + al / a, -2 * cs, 1 - al / a);
  }

  void lowShelf(double hz, double db, double fs) {
    final w = 2 * pi * hz / fs, cs = cos(w);
    final a = pow(10, db / 40).toDouble();
    final s = 2 * sqrt(a) * sin(w) / 2 * sqrt2;
    _set(
      a * ((a + 1) - (a - 1) * cs + s),
      2 * a * ((a - 1) - (a + 1) * cs),
      a * ((a + 1) - (a - 1) * cs - s),
      (a + 1) + (a - 1) * cs + s,
      -2 * ((a - 1) + (a + 1) * cs),
      (a + 1) + (a - 1) * cs - s,
    );
  }

  void lowPass(double hz, double q, double fs) {
    final w = 2 * pi * hz / fs, cs = cos(w), al = sin(w) / (2 * q);
    _set((1 - cs) / 2, 1 - cs, (1 - cs) / 2, 1 + al, -2 * cs, 1 - al);
  }

  void highPass(double hz, double q, double fs) {
    final w = 2 * pi * hz / fs, cs = cos(w), al = sin(w) / (2 * q);
    _set((1 + cs) / 2, -(1 + cs), (1 + cs) / 2, 1 + al, -2 * cs, 1 - al);
  }

  /// A band pass with 0 dB at [hz].
  void bandPass(double hz, double q, double fs) {
    final w = 2 * pi * hz / fs, cs = cos(w), al = sin(w) / (2 * q);
    _set(al, 0, -al, 1 + al, -2 * cs, 1 - al);
  }

  double run(double x) {
    final y = _b0 * x + _z1;
    _z1 = _b1 * x - _a1 * y + _z2;
    _z2 = _b2 * x - _a2 * y;
    return y;
  }

  void runAll(Float64List x) {
    for (var i = 0; i < x.length; i++) {
      x[i] = run(x[i]);
    }
  }
}

double _tanh(double x) {
  if (x > 20) return 1;
  if (x < -20) return -1;
  final e = exp(2 * x);
  return (e - 1) / (e + 1);
}

/// A setting that moves to where it is asked to over a few milliseconds
/// ([k]: the share of the way it goes per step; 1: at once).
class _Glide {
  final double k;
  double? _v;
  _Glide(this.k);

  double next(double to) {
    if (k >= 1) return to;
    final v = _v == null ? to : _v! + k * (to - _v!);
    _v = v;
    return v;
  }
}

/// The step share that glides over 3 ms at [rate] steps a second (1 when
/// nothing glides).
double _glideK(bool on, double rate) => on ? 1 - exp(-1 / (0.003 * rate)) : 1;

double _sign(double x) => x > 0
    ? 1
    : x < 0
    ? -1
    : 0;

/// The three envelopes, [u] beats after the hit (each one beat long, then
/// holding where it ended).
///
/// 0: from 1 down to 0 at 31 % of the beat, back up to 0.728 at its end
/// (the low shelves, the bell on the note, the bass macro).
double _env0(double u) {
  if (u >= 1) return 0.728;
  if (u < 0.31) return 1 - u / 0.31;
  return 0.728 * (u - 0.31) / 0.69;
}

/// 1: from 0 up to 1 over the beat (the bell after the square).
double _env1(double u) => u >= 1 ? 1 : max(0, u);

/// 3: 1 until a third of the beat, then down to 0 (the top's room).
double _env3(double u) => u < 0.33
    ? 1
    : u >= 1
    ? 0
    : 1 - (u - 0.33) / 0.67;

/// The bass macro, from envelope 0.
double _bassMacro(double e0) => (0.4394 + 0.4115 * e0).clamp(0.0, 1.0);

/// One cycle of a sum of sines ([amp] by harmonic, from 1), peak 1, up to
/// [maxHarm] harmonics.
Float64List _table(double Function(int h) amp, int maxHarm) {
  const size = 8192;
  final t = Float64List(size + 1);
  for (var h = 1; h <= maxHarm; h++) {
    final a = amp(h);
    if (a == 0) continue;
    for (var i = 0; i < size; i++) {
      t[i] += a * sin(2 * pi * h * i / size);
    }
  }
  var top = 1e-9;
  for (var i = 0; i < size; i++) {
    top = max(top, t[i].abs());
  }
  for (var i = 0; i < size; i++) {
    t[i] /= top;
  }
  t[size] = t[0];
  return t;
}

double _read(Float64List t, double ph) {
  final size = t.length - 1;
  final x = ph * size, i = x.floor(), f = x - i;
  final j = i % size;
  return t[j] + (t[j + 1] - t[j]) * f;
}

/// The hard sync ratio of the second oscillator.
const kP4SyncRatio = 1 + 0.542 * 7;

/// The bell of the patch before the square, Hz.
final double kP4BellHz =
    649.7 * pow(2, (0.2596 * 2 - 1) * 0.2196 * 9.97).toDouble();

/// The bell after the square, Hz.
final double kP4PostBellHz =
    649.7 * pow(2, (0.2313 * 2 - 1) * 0.2196 * 9.97).toDouble();

/// How much of the top's side is kept.
const kP4TopWidth = 0.8;

/// How far the top is brought up, dB.
const kP4TopDb = 5.5;

/// Where the low end (mono) and the top are split, Hz.
const kP4SplitHz = 434.0;

/// The patch's sound on [hz] for [n] samples at [os]: the sources, the
/// moving shelf and the bell (all before the square).
Float64List _voiceOf(
  double hz,
  int m,
  double os,
  double Function(double sec) uAt,
  bool glides,
  Float64List tA,
  Float64List tB,
) {
  final x = Float64List(m);
  final dp = hz / os;
  // The sync's jump at each restart (what is left of the second
  // oscillator's cycle), smoothed over two samples.
  final jump = -_read(tB, kP4SyncRatio % 1);
  var ph = 0.0;
  for (var i = 0; i < m; i++) {
    final sub = sin(2 * pi * ph);
    final a = _read(tA, (2 * ph) % 1);
    var b = _read(tB, (ph * kP4SyncRatio) % 1);
    if (ph < dp) {
      final t = ph / dp;
      b += 0.5 * jump * (t + t - t * t - 1);
    } else if (ph > 1 - dp) {
      final t = (ph - 1) / dp;
      b += 0.5 * jump * (t * t + t + t + 1);
    }
    x[i] = 0.729 * sub + 0.179 * a + 0.429 * b;
    ph += dp;
    if (ph >= 1) ph -= 1;
  }
  final shelf = _Biq(), bell = _Biq()..peak(kP4BellHz, 2, 16.84, os);
  final glide = _Glide(_glideK(glides, os / 16));
  for (var i = 0; i < m; i++) {
    if (i % 16 == 0) {
      final e0 = _env0(uAt(i / os));
      final g = glide.next(
        min(24.0, -18.56 + 0.4442 * 48 * e0 + 0.4003 * 48 * _bassMacro(e0)),
      );
      shelf.lowShelf(130, g, os);
    }
    x[i] = bell.run(shelf.run(x[i]));
  }
  return x;
}

/// [x] through a delay of 4 ms, moving 1.5 ms either way at 0.9 Hz from
/// [phase].
Float64List _moving(Float64List x, double os, double phase) {
  final y = Float64List(x.length);
  for (var i = 0; i < x.length; i++) {
    final d = (0.004 + 0.0015 * sin(2 * pi * 0.9 * i / os + phase)) * os;
    final at = i - d;
    if (at < 0) continue;
    final j = at.floor(), f = at - j;
    final b = j + 1 < x.length ? x[j + 1] : x[j];
    y[i] = x[j] + (b - x[j]) * f;
  }
  return y;
}

/// Kick P4 on [hz] for [sec] seconds ([beat]: one beat, seconds), stereo
/// interleaved at [sr], peak 0.89. [take] picks the copies' starting
/// phases; [stepUp] (1, 2) drives the square's bell and, at 2, the top
/// harder.
///
/// [pulse] (seconds) holds the kick: its envelopes start over every
/// [pulse] (gliding there over 3 ms) while the notes go on, so a long
/// kick pumps in time and is never struck again.
Float32List strikeP4({
  required double hz,
  required double beat,
  required double sec,
  int sr = 44100,
  int take = 0,
  int stepUp = 0,
  double? pulse,
}) {
  if (!hz.isFinite || hz <= 0 || !beat.isFinite || beat <= 0 || sr < 22050) {
    throw ArgumentError('Invalid kick settings');
  }
  if (pulse != null && (!pulse.isFinite || pulse <= 0)) {
    throw ArgumentError('Invalid kick settings');
  }
  final glides = pulse != null;
  // Where the envelopes are, in their beats, [t] seconds in.
  double uAt(double t) => pulse == null ? t / beat : (t % pulse) / pulse;
  final n = max(64, (sec * sr).round());
  final os = 4.0 * sr, m = 4 * n;
  final rnd = Random(4049 + 7919 * take);

  // ---- The sources: a second oscillator an octave up (no fundamental,
  // the 2nd 12 dB under the 3rd, then falling as a saw's), and a third on
  // the note, hard-synced (no fundamental, the 2nd 11 dB under, the 3rd
  // to 5th full, then falling). Nothing above 18 kHz.
  final tA = _table(
    (h) => h == 1
        ? 0
        : h == 2
        ? 0.25
        : 3 / h,
    max(2, (18000 / (2 * hz)).floor()),
  );
  final tB = _table(
    (h) => h == 1
        ? 0
        : h == 2
        ? 0.282
        : h <= 5
        ? 1
        : 5 / h,
    max(2, (18000 / (kP4SyncRatio * hz)).floor()),
  );

  // ---- The spread: two copies a side, 8.5 cents up and down, each
  // through its own slowly moving delay, 40 % in, left and right the
  // other way round.
  const cents = 0.342 * 25;
  final dry = _voiceOf(hz, m, os, uAt, glides, tA, tB);
  final up = _voiceOf(hz * pow(2, cents / 1200), m, os, uAt, glides, tA, tB);
  final down = _voiceOf(hz * pow(2, -cents / 1200), m, os, uAt, glides, tA, tB);
  final ph = [for (var i = 0; i < 4; i++) 2 * pi * rnd.nextDouble()];
  final l1 = _moving(up, os, ph[0]), l2 = _moving(down, os, ph[1]);
  final r1 = _moving(down, os, ph[2]), r2 = _moving(up, os, ph[3]);
  const wet = 0.404;
  final sides = [Float64List(m), Float64List(m)];
  for (var i = 0; i < m; i++) {
    sides[0][i] = (1 - wet) * dry[i] + wet * 0.5 * (l1[i] + l2[i]);
    sides[1][i] = (1 - wet) * dry[i] + wet * 0.5 * (r1[i] + r2[i]);
  }

  // ---- The square, and what shapes it.
  final lows = Float64List(m);
  final tops = <Float64List>[];
  for (final x in sides) {
    final note = _Biq(), post = _Biq(), shelf = _Biq();
    final gk = _glideK(glides, os / 16);
    final gNote = _Glide(gk), gPost = _Glide(gk), gShelf = _Glide(gk);
    final band = _Biq()..bandPass(hz, 0.6, os);
    final lp = [
      for (final q in const [0.5098, 0.6013, 0.9, 2.5629])
        _Biq()..lowPass(17000, q, os),
    ];
    final r = 1 - 2 * pi * 10 / os;
    var dcIn = 0.0, dcOut = 0.0;
    final tube = pow(10, (18 + (stepUp > 0 ? 5 : 0)) / 20).toDouble();
    for (var i = 0; i < m; i++) {
      if (i % 16 == 0) {
        final u = uAt(i / os);
        final e0 = _env0(u), mb = _bassMacro(e0);
        note.peak(
          hz,
          1.4,
          gNote.next(min(24.0, -21.44 + 0.4761 * 48 * e0 + 0.3724 * 48 * mb)),
          os,
        );
        post.peak(
          kP4PostBellHz,
          2,
          gPost.next(0.574 + 0.2169 * 48 * _env1(u) + (stepUp > 0 ? 4 : 0)),
          os,
        );
        shelf.lowShelf(
          130,
          gShelf.next(-5.93 + 0.1691 * 48 * e0 + 0.1954 * 48),
          os,
        );
      }
      var v = _sign(x[i]);
      v = post.run(note.run(v));
      v = _tanh(tube * v);
      // (The tube's offset taken out.)
      final dc = v - dcIn + r * dcOut;
      dcIn = v;
      dcOut = dc;
      v = _tanh(shelf.run(dc));
      // A second square beside it, only its note, 32 % on top.
      v += 0.32 * band.run(_sign(v));
      for (final f in lp) {
        v = f.run(v);
      }
      x[i] = v;
    }
    // ---- Split: the low end mono, the top on.
    final lo = Float64List.fromList(x), hi = Float64List.fromList(x);
    for (var k = 0; k < 2; k++) {
      (_Biq()..lowPass(kP4SplitHz, sqrt1_2, os)).runAll(lo);
      (_Biq()..highPass(kP4SplitHz, sqrt1_2, os)).runAll(hi);
    }
    for (var i = 0; i < m; i++) {
      lows[i] += 0.5 * lo[i];
    }
    tops.add(hi);
  }

  // ---- The top: a 21 % chorus above 1.7 kHz, a room (1.2 s) that is
  // 56 % added at the hit and gone by the beat's end (the top itself
  // is never turned down), a cut at 315 Hz.
  final room = Float64List(m);
  for (var i = 0; i < m; i++) {
    room[i] = 0.5 * (tops[0][i] + tops[1][i]);
  }
  final wetRoom = _hall(room, os, 1.2);
  for (final hi in tops) {
    final d = (0.006 * os).round();
    final ch = Float64List(m);
    for (var i = d; i < m; i++) {
      ch[i] = hi[i - d];
    }
    (_Biq()..highPass(1700, sqrt1_2, os)).runAll(ch);
    final cut = _Biq()..peak(315, 1.2, -7.66, os);
    final lift = stepUp > 1 ? 2.0 : 1.0;
    final gRoom = _Glide(_glideK(glides, os));
    for (var i = 0; i < m; i++) {
      final w = gRoom.next(0.56 * _env3(uAt(i / os)));
      final v = hi[i] + 0.21 * ch[i];
      hi[i] = lift * cut.run(v + w * wetRoom[i]);
    }
  }

  // ---- The top's width and level, set so the kick lands where the
  // patch's own render measured (side 5.6 dB under the middle at 0.8 to
  // 2.5 kHz; that band 18 dB under the whole): the side brought in, what it
  // gave up put back in the middle, the top [kP4TopDb] up.
  {
    var em = 0.0, es = 0.0;
    for (var i = 0; i < m; i++) {
      final mid = 0.5 * (tops[0][i] + tops[1][i]);
      final side = 0.5 * (tops[0][i] - tops[1][i]);
      em += mid * mid;
      es += side * side;
    }
    const k = kP4TopWidth;
    final gm = sqrt((em + (1 - k * k) * es) / max(1e-12, em));
    final g = pow(10, kP4TopDb / 20).toDouble();
    for (var i = 0; i < m; i++) {
      final mid = 0.5 * (tops[0][i] + tops[1][i]) * gm;
      final side = 0.5 * (tops[0][i] - tops[1][i]) * k;
      tops[0][i] = g * (mid + side);
      tops[1][i] = g * (mid - side);
    }
  }

  // ---- Together, level, the last soft clip (6 dB in), back to [sr].
  final outs = [Float64List(m), Float64List(m)];
  var top = 1e-9;
  for (var c = 0; c < 2; c++) {
    for (var i = 0; i < m; i++) {
      final v = lows[i] + tops[c][i];
      outs[c][i] = v;
      top = max(top, v.abs());
    }
  }
  final out = Float32List(2 * n);
  var most = 1e-9;
  for (var c = 0; c < 2; c++) {
    final x = outs[c];
    final lp = [
      for (final q in const [0.5098, 0.6013, 0.9, 2.5629])
        _Biq()..lowPass(17000, q, os),
    ];
    for (var i = 0; i < m; i++) {
      var v = _tanh(2 * x[i] / top);
      for (final f in lp) {
        v = f.run(v);
      }
      x[i] = v;
    }
    for (var i = 0; i < n; i++) {
      out[2 * i + c] = x[4 * i];
      most = max(most, x[4 * i].abs());
    }
  }
  // (The last 8 ms fade out, so a kick that is not cut ends cleanly.)
  final fade = min(n, (0.008 * sr).round());
  for (var i = 0; i < n; i++) {
    final g = i >= n - fade ? (n - 1 - i) / fade : 1.0;
    out[2 * i] *= 0.89 / most * g;
    out[2 * i + 1] *= 0.89 / most * g;
  }
  return out;
}

/// A plain mono hall on [x] at [fs]: four combs ringing [rt] seconds to
/// -60 dB, then two all-passes. Only what it adds.
Float64List _hall(Float64List x, double fs, double rt) {
  final y = Float64List(x.length);
  for (final ms in const [29.7, 37.1, 41.1, 43.7]) {
    final d = (ms / 1000 * fs).round();
    final g = pow(10, -3 * (ms / 1000) / rt).toDouble();
    final buf = Float64List(d);
    var k = 0;
    for (var i = 0; i < x.length; i++) {
      final o = buf[k];
      buf[k] = x[i] + g * o;
      y[i] += 0.25 * o;
      k = (k + 1) % d;
    }
  }
  for (final ms in const [5.0, 1.7]) {
    final d = (ms / 1000 * fs).round();
    final buf = Float64List(d);
    var k = 0;
    for (var i = 0; i < y.length; i++) {
      final o = buf[k];
      final v = y[i] + 0.7 * o;
      buf[k] = v;
      y[i] = o - 0.7 * v;
      k = (k + 1) % d;
    }
  }
  return y;
}
