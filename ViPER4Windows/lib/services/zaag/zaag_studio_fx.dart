// How what the Studio lays over an edit (zaag_studio.dart) sounds: the effects
// of a track, the effect blocks, the sounds and the beat. The same code for the
// live sound, a stretch at a time, and for the saved song, all in one.
//
// Everything is stereo, interleaved.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_perc.dart';
import 'zaag_studio.dart';
import 'zaag_track_mix.dart';

double _gain(double db) => math.pow(10, db / 20).toDouble();

/// A filter whose cutoff may move (a state variable one: no clicks), for two
/// channels.
class _Sweep {
  _Sweep(this.sr);
  final int sr;
  final _a = Float64List(2), _b = Float64List(2);
  var _g = 0.0, _h = 1.0, _hz = -1.0;
  static const _k = 1.3; // (round, not ringing)

  void to(double hz) {
    if (hz == _hz) return;
    _hz = hz;
    _g = math.tan(math.pi * hz.clamp(10, .46 * sr) / sr);
    _h = 1 / (1 + _g * (_g + _k));
  }

  double low = 0, high = 0;
  void run(int c, double x) {
    final v3 = x - _b[c];
    final v1 = _h * (_a[c] + _g * v3);
    final v2 = _b[c] + _g * v1;
    _a[c] = 2 * v1 - _a[c];
    _b[c] = 2 * v2 - _b[c];
    low = v2;
    high = x - _k * v1 - v2;
  }
}

/// A band of an equalizer.
class _Band {
  _Band._(double b0, double b1, double b2, double a0, double a1, double a2)
    : _b0 = b0 / a0,
      _b1 = b1 / a0,
      _b2 = b2 / a0,
      _a1 = a1 / a0,
      _a2 = a2 / a0;
  final double _b0, _b1, _b2, _a1, _a2;
  final _z1 = Float64List(2), _z2 = Float64List(2);

  /// (As in the Audio EQ Cookbook.)
  factory _Band.peak(double hz, double q, double db, int sr) {
    final a = math.pow(10, db / 40).toDouble(), w = 2 * math.pi * hz / sr;
    final al = math.sin(w) / (2 * q), c = -2 * math.cos(w);
    return _Band._(1 + al * a, c, 1 - al * a, 1 + al / a, c, 1 - al / a);
  }
  factory _Band.shelf(double hz, double db, int sr, {required bool low}) {
    final a = math.pow(10, db / 40).toDouble(), w = 2 * math.pi * hz / sr;
    final c = low ? math.cos(w) : -math.cos(w), s = low ? 1.0 : -1.0;
    final r = 2 * math.sqrt(a) * math.sin(w) / 2 * math.sqrt2;
    return _Band._(
      a * (a + 1 - (a - 1) * c + r),
      s * 2 * a * (a - 1 - (a + 1) * c),
      a * (a + 1 - (a - 1) * c - r),
      a + 1 + (a - 1) * c + r,
      s * -2 * (a - 1 + (a + 1) * c),
      a + 1 + (a - 1) * c - r,
    );
  }

  double run(int c, double x) {
    final y = _b0 * x + _z1[c];
    _z1[c] = _b1 * x - _a1 * y + _z2[c];
    _z2[c] = _b2 * x - _a2 * y;
    return y;
  }
}

/// Repeats on the beat, from one side to the other.
class _Echo {
  _Echo(double sec, this.sr, this.back)
    : _l = Float32List(math.max(1, (sec * sr).round())),
      _r = Float32List(math.max(1, (sec * sr).round()));
  final int sr;
  final double back;
  final Float32List _l, _r;
  var _i = 0;
  late final _cut = _Sweep(sr)..to(260), _dull = _Sweep(sr)..to(5200);
  double l = 0, r = 0;

  void run(double x, double y) {
    l = _l[_i];
    r = _r[_i];
    double soft(int c, double v) {
      _cut.run(c, v);
      _dull.run(c, _cut.high);
      return _dull.low;
    }

    _l[_i] = soft(0, .5 * (x + y) + r * back);
    _r[_i] = soft(1, l * back);
    if (++_i == _l.length) _i = 0;
  }
}

/// A hall: eight rings of echoes that run into each other.
class _Hall {
  _Hall(this.sr, double sec) {
    for (final ms in const [29.7, 37.1, 41.1, 43.7, 31.3, 35.9, 40.3, 45.1]) {
      final n = (ms * sr / 1000).round();
      _ring.add(Float32List(n));
      _at.add(0);
      _back.add(math.pow(10, -3 * n / sr / sec).toDouble());
    }
    _wait = Float32List((.018 * sr).round());
  }
  final int sr;
  final _ring = <Float32List>[], _at = <int>[], _back = <double>[];
  final _dull = Float64List(8), _v = Float64List(8);
  late final Float32List _wait;
  var _w = 0;
  late final _cut = _Sweep(sr)..to(180);
  double l = 0, r = 0;

  void run(double x, double y) {
    final soon = _wait[_w];
    _wait[_w] = .5 * (x + y);
    if (++_w == _wait.length) _w = 0;
    _cut.run(0, soon);
    final into = _cut.high * .35;
    var sum = 0.0;
    for (var i = 0; i < 8; i++) {
      _v[i] = _ring[i][_at[i]];
      sum += _v[i];
    }
    sum *= .25;
    for (var i = 0; i < 8; i++) {
      // (Each hears all the others: a Householder mix.)
      final fed = (_v[i] - sum) * _back[i];
      _dull[i] += .55 * (fed - _dull[i]);
      _ring[i][_at[i]] = into + _dull[i];
      if (++_at[i] == _ring[i].length) _at[i] = 0;
    }
    l = _v[0] - _v[2] + _v[4] - _v[6];
    r = _v[1] - _v[3] + _v[5] - _v[7];
  }
}

/// The dirt of [drive] (0 to 1) on [x]: a loud sample stays about as loud.
double _dirt(double x, double drive) {
  final g = 1 + 14 * drive * drive;
  return _tanh(g * x) * (.5 - .12 * drive) / _tanh(.5 * g);
}

double _tanh(double x) {
  if (x > 4) return 1;
  if (x < -4) return -1;
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// Where a filter at [v] (-1 to 1, see [FxKnob.filter]) cuts, Hz.
double filterHz(double v) =>
    v < 0 ? 18000 * math.pow(.01, -v).toDouble() : 25 * math.pow(80, v) + 0.0;

/// How long what [fx] adds rings, seconds.
double ringOf(TrackFx fx) => math.max(
  fx.of(FxKnob.echo) > 0 ? 3.5 : 0,
  fx.of(FxKnob.space) > 0 ? .5 + 2.4 * fx.of(FxKnob.space) : 0,
);

/// [x] through the effects [fx] of its track, in place. [beat]: a beat's
/// length, seconds.
void playFx(Float32List x, int sr, TrackFx fx, {required double beat}) {
  if (fx.isPlain) return;
  double at(FxKnob k) => fx.of(k);
  final frames = x.length ~/ 2;
  final filter = at(FxKnob.filter);
  final sweep = filter == 0 ? null : (_Sweep(sr)..to(filterHz(filter)));
  final again = filter == 0 ? null : (_Sweep(sr)..to(filterHz(filter)));
  final bands = [
    if (at(FxKnob.low) != 0) _Band.shelf(140, at(FxKnob.low), sr, low: true),
    if (at(FxKnob.mid) != 0) _Band.peak(1100, .6, at(FxKnob.mid), sr),
    if (at(FxKnob.high) != 0)
      _Band.shelf(5500, at(FxKnob.high), sr, low: false),
  ];
  final squash = at(FxKnob.squash), drive = at(FxKnob.drive);
  // (4 to 1 over -12 to -30 dB, and up again by half of what that takes.)
  final floor = -12 - 18 * squash, up = _gain(-floor * .75 * .45 * squash);
  final rise = 1 - math.exp(-1 / (.004 * sr));
  final fall = 1 - math.exp(-1 / (.12 * sr));
  var level = 0.0, turned = 1.0;
  final wide = at(FxKnob.width), side = wide < 0 ? 1 + wide : 1 + 1.2 * wide;
  final pan = at(FxKnob.pan);
  final gl = pan > 0 ? math.cos(pan * math.pi / 2) : 1.0;
  final gr = pan < 0 ? math.cos(pan * math.pi / 2) : 1.0;
  final e = at(FxKnob.echo), s = at(FxKnob.space);
  final echo = e == 0 ? null : _Echo(.75 * beat, sr, .25 + .3 * e);
  final hall = s == 0 ? null : _Hall(sr, .5 + 2.4 * s);
  for (var i = 0; i < frames; i++) {
    var l = x[2 * i].toDouble(), r = x[2 * i + 1].toDouble();
    if (sweep != null) {
      double cut(int c, double v) {
        sweep.run(c, v);
        again!.run(c, filter < 0 ? sweep.low : sweep.high);
        return filter < 0 ? again.low : again.high;
      }

      l = cut(0, l);
      r = cut(1, r);
    }
    for (final b in bands) {
      l = b.run(0, l);
      r = b.run(1, r);
    }
    if (squash != 0) {
      final now = math.max(l.abs(), r.abs());
      level += (now - level) * (now > level ? rise : fall);
      if (i % 16 == 0) {
        final over = 20 * math.log(level + 1e-9) / math.ln10 - floor;
        turned = (over > 0 ? _gain(-.75 * over * squash) : 1) * up;
      }
      l *= turned;
      r *= turned;
    }
    if (drive != 0) {
      l = _dirt(l, drive);
      r = _dirt(r, drive);
    }
    if (wide != 0) {
      final m = .5 * (l + r), d = .5 * (l - r) * side;
      l = m + d;
      r = m - d;
    }
    l *= gl;
    r *= gr;
    final dl = l, dr = r;
    if (echo != null) {
      echo.run(dl, dr);
      l += echo.l * 1.3 * e;
      r += echo.r * 1.3 * e;
    }
    if (hall != null) {
      hall.run(dl, dr);
      l += hall.l * 1.2 * s;
      r += hall.r * 1.2 * s;
    }
    x[2 * i] = l;
    x[2 * i + 1] = r;
  }
}

/// How long a block takes to come in and to go, seconds: no clicks.
const _edge = .006;

/// Plays [b] on [x], which starts at [from] seconds of the edit, in place. Of a
/// block that plays what is somewhere else in it ([BlockFx.moves]) all has to be
/// in [x].
void playBlock(
  Float32List x,
  int sr,
  FxBlock b,
  EditBeats beats, {
  double from = 0,
}) {
  final frames = x.length ~/ 2;
  final t0 = beats.secAt(b.from), t1 = beats.secAt(b.to);
  final f0 = ((t0 - from) * sr).round(), f1 = ((t1 - from) * sr).round();
  final n = f1 - f0, beat = (t1 - t0) / (b.to - b.from);
  final a = b.amount.clamp(0.0, 1.0);
  final edge = math.min(_edge * sr, n / 4);
  final lo = math.max(0, f0), hi = math.min(frames, f1);
  if (n <= 0 || f0 >= frames) return;
  double inside(int i) =>
      (math.min(i - f0, f1 - i) / edge).clamp(0.0, 1.0).toDouble();
  void mix(int i, double l, double r) {
    final w = inside(i);
    x[2 * i] += (l - x[2 * i]) * w;
    x[2 * i + 1] += (r - x[2 * i + 1]) * w;
  }

  // How much of it there is at [i]: all, but for the sweeps at its ends.
  final ease = b.ease * beat * sr;
  final easeIn = b.smoothIn && b.fx.canEaseIn;
  final easeOut = b.smoothOut && b.fx.canEaseOut;
  double there(int i) {
    var u = 1.0;
    if (easeIn) u = math.min(u, (i - f0) / ease);
    if (easeOut) u = math.min(u, (f1 - i) / ease);
    u = u.clamp(0.0, 1.0);
    return u * u * (3 - 2 * u);
  }

  // (From one pitch to another as the ear hears it.)
  double glide(double x, double y, double u) =>
      x * math.pow(y / x, u).toDouble();

  // (A filter hears a bit of what comes before, to be settled.)
  final early = math.max(0, lo - (.05 * sr).round());
  void filtered({
    double Function(double u)? low,
    double Function(double u)? high,
    double dirt = 0,
  }) {
    final lp = [_Sweep(sr), _Sweep(sr)], hp = [_Sweep(sr), _Sweep(sr)];
    var rough = 0.0;
    for (var i = early; i < hi; i++) {
      if (i == early || i % 16 == 0) {
        // (It comes from, and goes back to, where it is not heard.)
        final e = there(i);
        rough = e;
        final u = ((i - f0) / n).clamp(0.0, 1.0).toDouble();
        for (final f in lp) {
          if (low != null) f.to(glide(19000, low(u), e));
        }
        for (final f in hp) {
          if (high != null) f.to(glide(25, high(u), e));
        }
      }
      double run(int c) {
        var v = x[2 * i + c].toDouble();
        if (high != null) {
          for (final f in hp) {
            f.run(c, v);
            v = f.high;
          }
        }
        if (low != null) {
          for (final f in lp) {
            f.run(c, v);
            v = f.low;
          }
        }
        return dirt == 0 ? v : v + (_dirt(v, dirt) - v) * rough;
      }

      final l = run(0), r = run(1);
      if (i >= lo) mix(i, l, r);
    }
  }

  switch (b.fx) {
    case BlockFx.underwater:
      filtered(low: (_) => glide(2200, 220, a));
    case BlockFx.radio:
      filtered(
        high: (_) => glide(200, 700, a),
        low: (_) => glide(6000, 2200, a),
        dirt: .35 + .25 * a,
      );
    case BlockFx.noBass:
      filtered(high: (_) => glide(90, 500, a));
    case BlockFx.rise:
      filtered(high: (u) => glide(25, glide(300, 4000, a), u));
    case BlockFx.open:
      filtered(low: (u) => glide(glide(1500, 180, a), 19000, u));
    case BlockFx.close:
      filtered(low: (u) => glide(19000, glide(1500, 180, a), u));
    case BlockFx.echo:
      final e = _Echo(.75 * beat, sr, .35 + .25 * a);
      for (var i = lo; i < frames && i < f1 + 4 * sr; i++) {
        final g = i < f1 ? inside(i) : 0.0;
        e.run(x[2 * i] * g, x[2 * i + 1] * g);
        x[2 * i] += e.l * (.6 + .6 * a);
        x[2 * i + 1] += e.r * (.6 + .6 * a);
      }
    case BlockFx.hall:
      final h = _Hall(sr, 1.2 + 2 * a);
      for (var i = lo; i < frames && i < f1 + 4 * sr; i++) {
        final g = i < f1 ? inside(i) : 0.0;
        h.run(x[2 * i] * g, x[2 * i + 1] * g);
        x[2 * i] += h.l * (.5 + .8 * a);
        x[2 * i + 1] += h.r * (.5 + .8 * a);
      }
    case BlockFx.crunch:
      final hold = (2 + 14 * a).round(), deep = math.pow(2, 8 - 5 * a);
      var l = 0.0, r = 0.0;
      double step(double v) => (v * deep).roundToDouble() / deep;
      for (var i = lo; i < hi; i++) {
        if (i == lo || (i - f0) % hold == 0) {
          l = step(x[2 * i].toDouble());
          r = step(x[2 * i + 1].toDouble());
        }
        final e = there(i), x0 = x[2 * i], x1 = x[2 * i + 1];
        mix(i, x0 + (l - x0) * e, x1 + (r - x1) * e);
      }
    case BlockFx.gate:
      final sixteenth = beat * sr / 4, ramp = .003 * sr;
      for (var i = lo; i < hi; i++) {
        final p = (i - f0) % sixteenth, open = .55 * sixteenth;
        final g = math.min(p, open - p).clamp(0.0, ramp) / ramp;
        final k = 1 - (.5 + .5 * a) * (1 - g) * there(i);
        mix(i, x[2 * i] * k, x[2 * i + 1] * k);
      }
    case BlockFx.spin:
      for (var i = lo; i < hi; i++) {
        final w = a * there(i);
        final p = w * math.sin(2 * math.pi * (i - f0) / sr / (4 * beat));
        final m = .5 * (x[2 * i] + x[2 * i + 1]);
        final l = x[2 * i] + (m - x[2 * i]) * w;
        final r = x[2 * i + 1] + (m - x[2 * i + 1]) * w;
        mix(i, l * (1 - math.max(0, p)), r * (1 + math.min(0, p)));
      }
    case BlockFx.fadeIn || BlockFx.fadeOut:
      for (var i = lo; i < hi; i++) {
        final u = (i - f0) / n, g = b.fx == BlockFx.fadeIn ? u : 1 - u;
        final k = 1 - (1 - g * g) * there(i);
        x[2 * i] *= k;
        x[2 * i + 1] *= k;
      }
    case BlockFx.silence:
      for (var i = lo; i < hi; i++) {
        final k = 1 - there(i);
        mix(i, x[2 * i] * k, x[2 * i + 1] * k);
      }
    case BlockFx.stutter || BlockFx.tapeStop || BlockFx.reverse:
      final was = Float32List.fromList(
        Float32List.sublistView(x, 2 * lo, 2 * hi),
      );
      double read(double p, int c) {
        final k = (p - lo).floor(), w = p - lo - k;
        double of(int k) => k < 0 || k >= hi - lo ? 0 : was[2 * k + c];
        return of(k) + (of(k + 1) - of(k)) * w;
      }

      final slice =
              beat *
              sr /
              (a < .34
                  ? 2
                  : a < .67
                  ? 4
                  : 8),
          join = .003 * sr;
      for (var i = lo; i < hi; i++) {
        final k = i - f0;
        switch (b.fx) {
          case BlockFx.stutter:
            final whole = (k / (beat * sr)).floor() * beat * sr;
            final p = (k - whole) % slice;
            final g = (math.min(p, slice - p) / join).clamp(0.0, 1.0);
            final from = f0 + whole + p;
            mix(i, read(from, 0) * g, read(from, 1) * g);
          case BlockFx.tapeStop:
            final u = k / n, p = f0 + n * (u - u * u / 2);
            final g = math.sqrt(1 - u);
            mix(i, read(p, 0) * g, read(p, 1) * g);
          default:
            final p = (f1 - 1 - k).toDouble();
            mix(i, read(p, 0), read(p, 1));
        }
      }
  }
}

// --------------------------------------------------------------------- sounds

/// A sound of the app, [sec] long where it is made for its length
/// ([StudioSound.fills]). [beat]: a beat's length; [root]: the key's note
/// (0 = C), [cents] off.
Float32List makeSound(
  StudioSound s, {
  required double sec,
  required double beat,
  int root = 0,
  double cents = 0,
  int sr = 48000,
}) {
  final x = Float32List.fromList(_made(s, sec, beat, root, cents, sr));
  // (One that stops at its loudest does it without a click.)
  final n = x.length ~/ 2, out = math.min(n, sr ~/ 250);
  for (var i = 0; i < out; i++) {
    x[2 * (n - 1 - i)] *= i / out;
    x[2 * (n - 1 - i) + 1] *= i / out;
  }
  return x;
}

Float32List _made(
  StudioSound s,
  double sec,
  double beat,
  int root,
  double cents,
  int sr,
) {
  final kit = _kit(sr);
  Float32List of(PercVoice v) => kit(PercHit(0, 1, v, pitchHz: 195));
  Float32List back(Float32List x) => _backwards(x);

  // Noise through a band that moves, as loud as [level] says.
  Float32List wind(
    double sec,
    double Function(double u) hz,
    double Function(double u) level,
  ) {
    final n = (sec * sr).round(), out = Float32List(2 * n);
    final r = math.Random(7), a = _Sweep(sr), b = _Sweep(sr);
    for (var i = 0; i < n; i++) {
      final u = i / n;
      if (i % 32 == 0) {
        a.to(.6 * hz(u));
        b.to(1.5 * hz(u));
      }
      for (var c = 0; c < 2; c++) {
        a.run(c, 2 * r.nextDouble() - 1);
        b.run(c, a.high);
        out[2 * i + c] = b.low * level(u);
      }
    }
    return out;
  }

  // Hits of [v], twice as fast in every half of what is left.
  Float32List faster(PercVoice v) {
    final n = (sec * sr).round(), out = Float32List(2 * n), one = of(v);
    final beats = sec / beat;
    for (var p = 0.0; p < beats - 1e-6;) {
      final u = p / beats, g = .35 + .65 * u;
      _add(out, one, (p * beat * sr).round(), g);
      p += u < .5
          ? 1
          : u < .75
          ? .5
          : .25;
    }
    return out;
  }

  final x = switch (s) {
    StudioSound.riser => wind(
      sec,
      (u) => 300 * math.pow(30, u) + 0.0,
      (u) => .05 + .95 * u * u,
    ),
    StudioSound.fall => wind(
      sec,
      (u) => 9000 * math.pow(.03, u) + 0.0,
      (u) => (1 - u) * (1 - u),
    ),
    StudioSound.whoosh => wind(
      sec,
      (u) => 500 + 5000 * math.sin(math.pi * u),
      (u) => math.pow(math.sin(math.pi * u), 2) + 0.0,
    ),
    StudioSound.impact => () {
      final n = (3.2 * sr).round(), out = Float32List(2 * n);
      var p = 0.0;
      final r = math.Random(3), dull = _Sweep(sr), hall = _Hall(sr, 2.6);
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        p += (42 + 60 * math.exp(-t / .05)) / sr;
        if (i % 32 == 0) dull.to(300 + 6000 * math.exp(-t / .12));
        dull.run(0, (2 * r.nextDouble() - 1) * math.exp(-t / .25));
        final boom = math.sin(2 * math.pi * p) * math.exp(-t / .55);
        final d = boom + .5 * dull.low;
        hall.run(d, d);
        final end = math.min(1.0, (n - i) / (.3 * sr));
        out[2 * i] = (d + .9 * hall.l) * end;
        out[2 * i + 1] = (d + .9 * hall.r) * end;
      }
      return out;
    }(),
    StudioSound.sub => () {
      final n = (1.8 * sr).round(), out = Float32List(2 * n);
      var p = 0.0;
      for (var i = 0; i < n; i++) {
        final u = i / n;
        p += (32 + 58 * math.pow(1 - u, 2)) / sr;
        final v =
            _tanh(1.6 * math.sin(2 * math.pi * p)) *
            math.min(1, i / (.005 * sr)) *
            math.pow(1 - u, .7);
        out[2 * i] = out[2 * i + 1] = v;
      }
      return out;
    }(),
    StudioSound.crash => Float32List.fromList(of(PercVoice.crash)),
    StudioSound.crashBack => back(of(PercVoice.crash)),
    StudioSound.roll => faster(PercVoice.snare909),
    StudioSound.claps => faster(PercVoice.clap),
    StudioSound.horn => () {
      final n = (.55 * sr).round(), out = Float32List(2 * n);
      final f = pcHz(root, 196, cents), dull = _Sweep(sr);
      final at = Float64List(6);
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        var l = 0.0, r = 0.0;
        for (var v = 0; v < 6; v++) {
          // (Root, fifth and octave, two of each a hair apart.)
          final hz =
              f * const [1.0, 1.5, 2.0][v ~/ 2] * (v.isEven ? 1.003 : .997);
          at[v] = (at[v] + hz / sr) % 1;
          final y = 2 * at[v] - 1;
          v.isEven ? l += y : r += y;
        }
        if (i % 32 == 0) dull.to(700 + 4500 * math.exp(-t / .18));
        final g = math.min(1.0, t / .012) * math.min(1.0, (n - i) / (.06 * sr));
        for (final (c, v) in [(0, l + .4 * r), (1, r + .4 * l)]) {
          dull.run(c, v);
          out[2 * i + c] = _tanh(dull.low * .8) * g;
        }
      }
      return out;
    }(),
  };
  // (Each as loud as it should be over a loud song.)
  const level = {
    StudioSound.riser: .4,
    StudioSound.fall: .38,
    StudioSound.whoosh: .42,
    StudioSound.impact: .75,
    StudioSound.sub: .7,
    StudioSound.crash: .4,
    StudioSound.crashBack: .4,
    StudioSound.roll: .45,
    StudioSound.claps: .45,
    StudioSound.horn: .4,
  };
  return _peakAt(x, level[s]!);
}

Float32List _peakAt(Float32List x, double level) {
  var p = 0.0;
  for (final v in x) {
    p = math.max(p, v.abs());
  }
  if (p > 0) {
    final g = level / p;
    for (var i = 0; i < x.length; i++) {
      x[i] *= g;
    }
  }
  return x;
}

Float32List _backwards(Float32List x) {
  final n = x.length ~/ 2, out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    out[2 * i] = x[2 * (n - 1 - i)];
    out[2 * i + 1] = x[2 * (n - 1 - i) + 1];
  }
  return out;
}

/// [x] on top of [to] from frame [at] on, to [until] (with a short fade there).
void _add(Float32List to, Float32List x, int at, double gain, [int? until]) {
  final n = math.min(x.length ~/ 2, (until ?? 1 << 40) - at);
  final end = math.min(n, to.length ~/ 2 - at), cut = n < x.length ~/ 2;
  for (var i = math.max(0, -at); i < end; i++) {
    final g = cut && n - i < 400 ? gain * (n - i) / 400 : gain;
    to[2 * (at + i)] += x[2 * i] * g;
    to[2 * (at + i) + 1] += x[2 * i + 1] * g;
  }
}

final _kits = <int, Float32List Function(PercHit)>{};
Float32List Function(PercHit) _kit(int sr) => _kits[sr] ??= percKit(sr: sr);

/// The beat and the sounds of an edit, as they play.
class StudioBand {
  StudioBand({
    required this.beats,
    required this.beat,
    this.root = 0,
    this.cents = 0,
    this.sr = 48000,
    this.files = const {},
  });
  final EditBeats beats;
  final double beat, cents;
  final int root, sr;

  /// The user's own sounds by file name, stereo at [sr].
  final Map<String, Float32List> files;

  // (What was made once is kept.)
  final _made = <String, Float32List>{};

  /// How long [c] plays, seconds; 0: its file is not there.
  double lengthOf(SoundClip c) => (soundOf(c)?.length ?? 0) / 2 / sr;

  /// The sound of [c] as it plays; null: its file is not there.
  Float32List? soundOf(SoundClip c) {
    final sec = beats.secAt(c.at + c.beats) - beats.secAt(c.at);
    final s = c.sound;
    final key =
        '${s?.name ?? ':${c.file}'} ${s == null || s.fills ? sec.toStringAsFixed(4) : ''} '
        '${c.semi} ${c.back}';
    if (_made[key] case final x?) return x;
    final Float32List raw;
    if (s != null) {
      raw = makeSound(
        s,
        sec: sec,
        beat: beat,
        root: root,
        cents: cents,
        sr: sr,
      );
    } else {
      final f = files[c.file];
      if (f == null) return null;
      raw = f;
    }
    var x = raw;
    if (c.semi != 0) {
      final by = math.pow(2, c.semi / 12).toDouble();
      final n = (x.length ~/ 2 / by).floor();
      final y = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final p = i * by, k = p.floor(), w = p - k;
        for (var ch = 0; ch < 2; ch++) {
          final a = x[2 * k + ch];
          final b = 2 * k + 2 + ch < x.length ? x[2 * k + 2 + ch] : 0.0;
          y[2 * i + ch] = a + (b - a) * w;
        }
      }
      x = y;
    }
    // (A file plays as long as its clip.)
    if (s == null) {
      final n = math.min(x.length ~/ 2, (sec * sr).round());
      final y = Float32List.fromList(Float32List.sublistView(x, 0, 2 * n));
      final fade = math.min(n, (.008 * sr).round());
      for (var i = 0; i < fade; i++) {
        y[2 * (n - 1 - i)] *= i / fade;
        y[2 * (n - 1 - i) + 1] *= i / fade;
      }
      x = y;
    }
    if (c.back) x = _backwards(x);
    return _made[key] = x;
  }

  /// The beat's drum for one step.
  Float32List drum(BeatVoice v, int turn) =>
      _made['beat ${v.name} ${turn & 1}'] ??= _peakAt(
        Float32List.fromList(
          _kit(sr)(PercHit(0, 1, v.voice, variant: turn, pitchHz: 195)),
        ),
        v.level,
      );

  /// Puts the sounds of [e] on top of [to], which starts at [from] seconds.
  void clips(StudioEdits e, Float32List to, double from) {
    final end = from + to.length / 2 / sr;
    for (final c in e.clips) {
      final t = beats.secAt(c.at);
      if (t >= end) continue;
      final x = soundOf(c);
      if (x == null || t + x.length / 2 / sr <= from) continue;
      _add(to, x, ((t - from) * sr).round(), _gain(c.db));
    }
  }

  /// Puts the beat of [e] on top of [to], which starts at [from] seconds.
  void loops(StudioEdits e, Float32List to, double from) {
    final end = from + to.length / 2 / sr;
    const long = 2.5; // (a cymbal)
    for (final l in e.loops) {
      if (beats.secAt(l.from) >= end || beats.secAt(l.to) + long <= from) {
        continue;
      }
      for (final v in l.rows.keys) {
        // (A drum stops where it is hit again, or its loop is over.)
        (int, int, double)? last;
        void play(int until) {
          final (at, turn, g) = last!;
          _add(to, drum(v, turn), at, g, until);
        }

        // (Steps are counted from the song's first downbeat: 0 is the 1.)
        for (var k = (4 * l.from - 1e-6).ceil(); k < 4 * l.to - 1e-6; k++) {
          final step = k % BeatLoop.steps;
          if (!l.plays(v, step)) continue;
          final at = ((beats.secAt(k / 4) - from) * sr).round();
          if (last != null) play(at);
          last = (at, k, step % 4 == 0 ? 1 : .85);
        }
        if (last != null) {
          play(
            v == BeatVoice.crash || v == BeatVoice.ride
                ? 1 << 40
                : ((beats.secAt(l.to) - from) * sr).round(),
          );
        }
      }
    }
  }
}

// ------------------------------------------------------------------- all of it

/// What has to be known around a stretch to play it with [e]: from where and to
/// where it has to be made, seconds.
(double, double) studioReach(
  StudioEdits e,
  EditBeats beats,
  double from,
  double to,
) {
  var a = from, z = to;
  for (final t in MixTrack.values) {
    final ring = ringOf(e.fxOf(t));
    a = math.min(a, from - math.max(ring, e.fxOf(t).isPlain ? 0 : .15));
  }
  for (final b in e.blocks) {
    final t0 = beats.secAt(b.from), t1 = beats.secAt(b.to);
    if (b.fx.rings && t0 < to && t1 + 4 > from) a = math.min(a, t0);
    if (t0 >= to || t1 <= from) continue;
    a = math.min(a, from - .06);
    if (b.fx.moves) {
      a = math.min(a, t0);
      z = math.max(z, t1);
    }
    if (b.fx == BlockFx.crunch) a = math.min(a, t0);
  }
  return (math.max(0, a), z);
}

/// Plays what belongs to track [t] on [x] (from [from] seconds on), in place.
void playTrack(
  Float32List x,
  int sr,
  StudioEdits e,
  MixTrack? t,
  EditBeats beats,
  double beat, {
  double from = 0,
}) {
  if (t != null) playFx(x, sr, e.fxOf(t), beat: beat);
  for (final b in e.blocks) {
    if (b.on == t) playBlock(x, sr, b, beats, from: from);
  }
}

/// Keeps [x] under [ceiling] where it is not what it [was] before (that is as
/// loud as it was made): turned down a little before a peak and up again
/// after it, so that nothing breaks up.
/// (The ceiling is the edit's own, a bit lower: saved as an MP3 the peaks come
/// out higher.)
void limitTo(Float32List x, int sr, {double ceiling = .83, Float32List? was}) {
  final frames = x.length ~/ 2, ahead = (.004 * sr).round();
  final want = Float32List(frames + ahead)..fillRange(0, frames + ahead, 1);
  var over = false;
  for (var i = 0; i < frames; i++) {
    final p = math.max(x[2 * i].abs(), x[2 * i + 1].abs());
    if (p > ceiling &&
        (was == null ||
            (x[2 * i] - was[2 * i]).abs() > 1e-4 ||
            (x[2 * i + 1] - was[2 * i + 1]).abs() > 1e-4)) {
      want[i] = ceiling / p;
      over = true;
    }
  }
  if (!over) return;
  // (The least of what comes, a sliding minimum, then smoothed: the mean of
  // values that are all low enough is low enough.)
  final q = Int32List(frames + ahead + 1);
  var head = 0, tail = 0;
  final least = Float32List(frames);
  for (var i = 0; i < frames + ahead; i++) {
    while (tail > head && want[q[tail - 1]] >= want[i]) {
      tail--;
    }
    q[tail++] = i;
    final at = i - ahead;
    if (at < 0) continue;
    while (q[head] < at) {
      head++;
    }
    least[at] = want[q[head]];
  }
  final back = math.exp(-1 / (.06 * sr));
  var g = 1.0;
  final held = Float32List(frames);
  for (var i = 0; i < frames; i++) {
    g = math.min(least[i].toDouble(), 1 - (1 - g) * back);
    held[i] = g;
  }
  var sum = 0.0;
  for (var i = 0; i < frames; i++) {
    sum += held[i];
    if (i >= ahead) sum -= held[i - ahead];
    final m = sum / math.min(i + 1, ahead);
    x[2 * i] *= m;
    x[2 * i + 1] *= m;
  }
}

/// What comes on top of the finished edit: the beat, the sounds and the blocks
/// on everything.
class StudioTop {
  const StudioTop._(this.edits);
  final StudioEdits edits;

  /// Null: there is none of it.
  static StudioTop? of(StudioEdits e) =>
      e.loops.isEmpty && e.clips.isEmpty && !e.blocks.any((b) => b.on == null)
      ? null
      : StudioTop._(e);

  /// Plays it on [x], which starts at [from] seconds, in place. [levels]: the
  /// mixer's volumes of the two tracks.
  void play(
    Float32List x,
    StudioBand band,
    TrackLevels levels, {
    double from = 0,
    double? ceiling,
  }) {
    final sr = band.sr, was = Float32List.fromList(x);
    void add(MixTrack t, void Function(Float32List to) play) {
      final y = Float32List(x.length);
      play(y);
      if (!levels.isPlain(t)) {
        GainCurve.of(
          (b) => levels.gainAt(t, b),
          band.beats,
          sr,
          y.length ~/ 2,
          from: from,
        ).play(y);
      }
      playTrack(y, sr, edits, t, band.beats, band.beat, from: from);
      // (Drum hits give way where the song is at the top already, for an
      // instant: a clap must not turn the kicks down.)
      final top = t == MixTrack.beat ? ceiling ?? .83 : double.infinity;
      for (var i = 0; i < x.length; i++) {
        final v = x[i] + y[i], most = math.max(top, x[i].abs());
        x[i] = v.clamp(-most, most).toDouble();
      }
    }

    if (edits.loops.isNotEmpty) {
      add(MixTrack.beat, (y) => band.loops(edits, y, from));
    }
    if (edits.clips.isNotEmpty) {
      add(MixTrack.sounds, (y) => band.clips(edits, y, from));
    }
    playTrack(x, sr, edits, null, band.beats, band.beat, from: from);
    limitTo(x, sr, was: ceiling == null ? was : null, ceiling: ceiling ?? .83);
  }
}
