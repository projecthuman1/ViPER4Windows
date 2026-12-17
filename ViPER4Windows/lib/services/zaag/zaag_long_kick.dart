// Long kicks: a kick that keeps ringing on its note for several beats, its
// top growling in time with the kicks. Two halves: the sound
// ([sustainKick]: any kick of the pool, held as long as asked) and where a
// take plays them ([planLongKicks]: two-bar figures in some of the drops).

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_render.dart' show KickHit, Section, kickTailHz;
import 'zaag_script.dart';

/// Whether an edit plays long kicks (see [planLongKicks]).
enum LongKicks {
  auto('Auto'),
  off('Off'),
  always('Always');

  final String label;
  const LongKicks(this.label);
}

/// How the top of a long kick moves. Every movement repeats exactly with
/// the kick beat ([opening] opens over the whole hold, with a ripple per
/// beat).
enum HoldGrowl {
  /// Opens and closes once per kick beat.
  beat('Growl on the beat'),

  /// Twice per kick beat.
  half('Double growl'),

  /// Three times per kick beat.
  triplet('Triplet growl'),

  /// Opens slowly over the hold.
  opening('Slow opening'),

  /// Two formants moving against each other, once per kick beat.
  talk('Talking'),

  /// Bright, moving less.
  bright('Bright');

  final String label;
  const HoldGrowl(this.label);
}

/// How a long kick ends.
enum HoldEnd {
  /// Stops dead.
  cut('Hard cut'),

  /// The low end fades out over the last beats, the growl stays.
  fade('Fade'),

  /// Falls off its note over the last beat and a half.
  dive('Dive');

  final String label;
  const HoldEnd(this.label);
}

/// The fade at the end of a long kick, seconds: long enough that a 40 Hz
/// sub stops without a click.
const kHoldFade = 0.012;

/// The longest hold, song beats (two bars).
const kMaxHoldBeats = 8.0;

/// What makes a kick a long one ([KickHit.hold]).
class KickHold {
  /// Its length in song beats (so it holds at any tempo).
  final double beats;

  /// Kick beats per song beat: the growl moves with the kicks.
  final double k;
  final HoldGrowl growl;
  final HoldEnd end;

  /// Seconds per song beat, set by the planner; not saved.
  final double beatSec;
  const KickHold(
    this.beats, {
    this.k = 1,
    this.growl = HoldGrowl.beat,
    this.end = HoldEnd.cut,
    this.beatSec = 0.5,
  });

  /// Seconds it rings.
  double get len => beats * beatSec;

  /// Seconds per kick beat.
  double get kickBeat => beatSec / k;

  KickHold copyWith({
    double? beats,
    double? beatSec,
    HoldGrowl? growl,
    HoldEnd? end,
  }) => KickHold(
    beats ?? this.beats,
    k: k,
    growl: growl ?? this.growl,
    end: end ?? this.end,
    beatSec: beatSec ?? this.beatSec,
  );

  List<num> toJson() => [beats, k, growl.index, end.index];

  /// null when [j] (four numbers) isn't a hold.
  static KickHold? fromJson(List<Object?> j) {
    if (j.length < 4 || j.any((v) => v is! num || !v.isFinite)) return null;
    final beats = (j[0] as num).toDouble(), k = (j[1] as num).toDouble();
    if (beats <= 0 || k <= 0) return null;
    T named<T>(List<T> v, Object? i) {
      final n = (i as num).toInt();
      return n >= 0 && n < v.length ? v[n] : v.first;
    }

    return KickHold(
      math.min(beats, kMaxHoldBeats),
      k: k.clamp(0.25, 4.0),
      growl: named(HoldGrowl.values, j[2]),
      end: named(HoldEnd.values, j[3]),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KickHold &&
      other.beats == beats &&
      other.k == k &&
      other.growl == growl &&
      other.end == end &&
      other.beatSec == beatSec;

  @override
  int get hashCode => Object.hash(beats, k, growl, end, beatSec);
}

// ------------------------------------------------------------- the sound

/// Where the top of a hold sits against its sub: band edges (Hz) and the
/// level (dB) each aims for, averaged over a movement. A kick whose own
/// tail is within [_bandRoom] of it keeps its own.
const _bandEdges = [70.0, 150.0, 400.0, 1000.0, 2500.0, 5000.0, 9500.0];
const _bandAims = [-15.0, -16.0, -13.0, -14.5, -19.5, -28.0];
const _bandRoom = 3.0;

/// The most a hold's top may peak (full scale: the kick's own peak) before
/// its harmonics are spread.
const kTopPeak = 0.5;

/// Wavetable length, and tables per kick beat.
const _tableLen = 4096, _perBeat = 48;

/// How long (frames) [kick]'s tail holds [hz] at (nearly) its full level:
/// its level there in steps of 20 ms, up to the first one 4 dB under its
/// loudest.
int heldFrames(Float32List kick, int sr, double hz) {
  final frames = kick.length ~/ 2;
  final step = sr ~/ 50, win = (2 * sr / hz).round();
  final w = 2 * math.pi * hz / sr;
  final level = <double>[];
  for (var at = 0; at + win <= frames; at += step) {
    var re = 0.0, im = 0.0;
    for (var i = 0; i < win; i++) {
      final g = 0.5 - 0.5 * math.cos(2 * math.pi * i / win);
      final x = (kick[2 * (at + i)] + kick[2 * (at + i) + 1]) * 0.5 * g;
      re += x * math.cos(w * i);
      im += x * math.sin(w * i);
    }
    level.add(math.sqrt(re * re + im * im) / win);
  }
  if (level.isEmpty) return 0;
  final top = level.reduce(math.max);
  if (top <= 0) return 0;
  final first = level.indexWhere((v) => v >= 0.63 * top);
  var last = first;
  while (last + 1 < level.length && level[last + 1] >= 0.63 * top) {
    last++;
  }
  return math.min(frames, last * step + win);
}

/// The shortest tail (s) that makes a kick a long one of its own: it is
/// held as it is (see [loopKick]), not rebuilt.
const kOwnHold = 0.7;

/// [kick], which holds [hz] for its first [held] frames, for [len] seconds:
/// its own sound throughout. Where it has run out, it goes on from a place
/// earlier in its tail whole cycles back (the one whose sound is nearest,
/// so its growl goes on too), faded over a few cycles.
Float32List loopKick(
  Float32List kick,
  int sr, {
  required double hz,
  required int held,
  required double len,
  required KickHold hold,
}) {
  final n = math.max(0, (len * sr).round());
  final out = Float32List(2 * n);
  final cycle = sr / hz;
  final fade = (4 * cycle).round();
  // Out of the kick's own last 30 ms (it may fade there).
  final end = held - (0.03 * sr).round();
  double at(double pos, int c) {
    final i = pos.floor();
    if (i < 0 || i + 1 >= kick.length ~/ 2) return 0;
    final f = pos - i;
    return kick[2 * i + c] * (1 - f) + kick[2 * (i + 1) + c] * f;
  }

  // How far back: the tail's first 0.25 s (the attack) is never repeated.
  var back = 0.0, best = -2.0;
  final from = end - fade;
  for (var c = (0.2 * sr / cycle).ceil(); ; c++) {
    final lag = c * cycle;
    if (from - lag < 0.25 * sr) break;
    var xy = 0.0, xx = 0.0, yy = 0.0;
    // (The change from frame to frame: the top, not the sub.)
    for (var i = 1; i < 2 * fade && from - i > lag; i += 2) {
      final x =
          at((from + fade - i).toDouble(), 0) -
          at((from + fade - i - 1).toDouble(), 0);
      final y = at(from + fade - i - lag, 0) - at(from + fade - i - 1 - lag, 0);
      xy += x * y;
      xx += x * x;
      yy += y * y;
    }
    final r = xy / math.sqrt(xx * yy + 1e-20);
    if (r > best) {
      best = r;
      back = lag;
    }
  }
  if (back == 0) back = cycle;
  final tail = switch (hold.end) {
    HoldEnd.cut => 0.0,
    HoldEnd.fade => math.min(2 * hold.kickBeat * sr, 0.4 * n),
    HoldEnd.dive => math.min(1.5 * hold.kickBeat * sr, 0.4 * n),
  };
  var pos = 0.0;
  for (var i = 0; i < n; i++) {
    var g = 1.0, speed = 1.0;
    final into = i - (n - tail);
    if (tail > 0 && into > 0) {
      final u = into / tail;
      if (hold.end == HoldEnd.fade) {
        g = math.pow(10, -18 * u / 20).toDouble();
      } else {
        g = math.pow(10, -9 * u * u / 20).toDouble();
        speed = math.max(28 / hz, math.pow(2, -10 * u * u / 12).toDouble());
      }
    }
    if (pos >= from + fade) pos -= back;
    final x = ((pos - from) / fade).clamp(0.0, 1.0);
    for (var c = 0; c < 2; c++) {
      out[2 * i + c] =
          g *
          (x == 0 ? at(pos, c) : at(pos, c) * (1 - x) + at(pos - back, c) * x);
    }
    pos += speed;
  }
  return out;
}

/// [kick] (stereo, prepared: see prepareKick) held for [len] seconds on
/// [hz], its planned note: its own attack up to where its low end has
/// landed on the note, then a steady sine sub at the level it had there,
/// and over it the kick's own tail timbre (the harmonics of its cycles),
/// looped a cycle at a time, so there is no seam and no drift, while
/// formants move over it in time with the kicks ([KickHold.growl]). A tail
/// that is short, weak or almost a pure sine gets the harmonics it lacks.
/// The end is left to the caller to fade ([kHoldFade]).
Float32List sustainKick(
  Float32List kick,
  int sr, {
  required double hz,
  required double len,
  required KickHold hold,
}) {
  final n = math.max(0, (len * sr).round());
  final out = Float32List(2 * n);
  final frames = kick.length ~/ 2;
  final cycle = sr / hz;
  final w = 2 * math.pi * hz / sr;

  // The kick's level and phase at [hz] around frame [at] (two cycles,
  // Hann): x = amp cos(w (i - at) + phase).
  ({double amp, double phase}) tone(double at) {
    var re = 0.0, im = 0.0, sum = 0.0;
    final from = (at - cycle).ceil(), to = (at + cycle).floor();
    for (var i = from; i <= to; i++) {
      final g = 0.5 + 0.5 * math.cos(math.pi * (i - at) / cycle);
      sum += g;
      if (i < 0 || i >= frames) continue;
      final x = (kick[2 * i] + kick[2 * i + 1]) * 0.5 * g;
      re += x * math.cos(w * (i - at));
      im -= x * math.sin(w * (i - at));
    }
    final s = 2 / sum;
    return (amp: s * math.sqrt(re * re + im * im), phase: math.atan2(im, re));
  }

  // Follow it every half cycle over the first 0.6 s; [off] is how far the
  // kick is from the note there, in cents.
  final track = <({double at, double amp, double off, double phase})>[];
  for (
    var at = cycle;
    at < math.min(frames - cycle / 2, 0.6 * sr);
    at += cycle / 2
  ) {
    final a = tone(at), b = tone(at + cycle / 4);
    var d = b.phase - a.phase - math.pi / 2;
    d -= 2 * math.pi * (d / (2 * math.pi)).round();
    final ratio = math.max(0.25, 1 + d / (math.pi / 2));
    track.add((
      at: at,
      amp: a.amp,
      off: 1200 * math.log(ratio) / math.ln2,
      phase: a.phase,
    ));
  }
  final latest = math.min(0.35 * sr, 0.5 * n);
  final full = track.fold(0.0, (m, x) => math.max(m, x.amp));
  // The handover: the first place where the low end is (nearly) full and
  // on its note.
  ({double at, double amp, double off, double phase})? from;
  for (final (level, cents) in const [(0.8, 35), (0.65, 80), (0.5, 200)]) {
    for (final x in track) {
      if (x.at > latest) break;
      if (x.amp >= level * full && x.off.abs() <= cents) {
        from = x;
        break;
      }
    }
    if (from != null) break;
  }
  final weak = full < 0.1;
  final at0 = (weak ? null : from?.at) ?? math.min(0.06 * sr, latest);
  final phase0 = tone(at0).phase;
  final sub = weak ? 0.5 : (0.92 * full).clamp(0.3, 0.9);

  final tables = _growlTables(
    _timbre(kick, sr, hz, at0, track, full),
    hz,
    sub,
    hold,
    n / sr / hold.kickBeat,
  );

  final fadeIn = 2.5 * cycle;
  // Ending: how many frames before the end it starts.
  final tail = switch (hold.end) {
    HoldEnd.cut => 0.0,
    HoldEnd.fade => math.min(2 * hold.kickBeat * sr, 0.4 * n),
    HoldEnd.dive => math.min(1.5 * hold.kickBeat * sr, 0.4 * n),
  };
  var theta = phase0 / (2 * math.pi);
  theta -= theta.floorToDouble();
  final perFrame = _perBeat / (hold.kickBeat * sr);
  // (theta is the phase at at0: start on the next whole frame.)
  final start = at0.ceil();
  theta += (start - at0) / cycle;
  for (var i = 0; i < n; i++) {
    final own = i < frames ? 1.0 : 0.0;
    final l = own == 0 ? 0.0 : kick[2 * i].toDouble();
    final r = own == 0 ? 0.0 : kick[2 * i + 1].toDouble();
    if (i < start) {
      out[2 * i] = l;
      out[2 * i + 1] = r;
      continue;
    }
    final mix = math.min(1.0, (i - start) / fadeIn);
    var gSub = 1.0, gTop = 1.0, bend = 1.0;
    final into = i - (n - tail);
    if (tail > 0 && into > 0) {
      final u = into / tail;
      if (hold.end == HoldEnd.fade) {
        gSub = math.pow(10, -18 * u / 20).toDouble();
        gTop = math.pow(10, -8 * u / 20).toDouble();
      } else {
        gSub = math.pow(10, -9 * u * u / 20).toDouble();
        gTop = gSub;
        bend = math.max(28 / hz, math.pow(2, -10 * u * u / 12).toDouble());
      }
    }
    theta += i == start ? 0 : bend / cycle;
    theta -= theta.floorToDouble();
    final p = theta * _tableLen;
    final j = p.floor() & (_tableLen - 1), f = p - p.floorToDouble();
    final j1 = (j + 1) & (_tableLen - 1);
    final step = i * perFrame;
    final m = step.floor(), mf = step - m;
    final (ta, tb) = (
      tables[tables.loop ? m % tables.count : math.min(m, tables.count - 1)],
      tables[tables.loop
          ? (m + 1) % tables.count
          : math.min(m + 1, tables.count - 1)],
    );
    final s = sub * gSub * math.cos(2 * math.pi * theta);
    for (var c = 0; c < 2; c++) {
      final o = c * _tableLen;
      final a = ta[o + j] * (1 - f) + ta[o + j1] * f;
      final b = tb[o + j] * (1 - f) + tb[o + j1] * f;
      final v = s + gTop * (a * (1 - mf) + b * mf);
      out[2 * i + c] = (c == 0 ? l : r) * (1 - mix) + v * mix;
    }
  }
  return out;
}

/// The harmonics of [kick]'s tail from frame [at] on, against its
/// fundamental: levels per channel (index 0 = the 2nd harmonic's slot 2)
/// averaged over up to six of its cycles, phases of the first.
({List<Float64List> mag, List<Float64List> phase}) _timbre(
  Float32List kick,
  int sr,
  double hz,
  double at,
  List<({double at, double amp, double off, double phase})> track,
  double full,
) {
  final frames = kick.length ~/ 2;
  final count = (math.min(_bandEdges.last, 0.45 * sr) / hz).floor() + 1;
  final mag = [Float64List(count), Float64List(count)];
  final phase = [Float64List(count), Float64List(count)];
  final fft = Fft(_tableLen);
  final re = [Float64List(_tableLen), Float64List(_tableLen)];
  final im = [Float64List(_tableLen), Float64List(_tableLen)];
  var used = 0;
  for (final x in track) {
    if (x.at < at || x.amp < 0.25 * full) continue;
    // Two of the kick's own cycles, wherever it is tuned there.
    final cyc = sr / (hz * math.pow(2, x.off.clamp(-200, 200) / 1200));
    if (x.at + cyc >= frames) break;
    for (var c = 0; c < 2; c++) {
      for (var i = 0; i < _tableLen; i++) {
        final p = x.at - cyc + 2 * cyc * i / _tableLen;
        final j = p.floor(), f = p - j;
        double s(int k) =>
            k < 0 || k >= frames ? 0 : kick[2 * k + c].toDouble();
        re[c][i] =
            (s(j) * (1 - f) + s(j + 1) * f) *
            (0.5 - 0.5 * math.cos(2 * math.pi * i / _tableLen));
        im[c][i] = 0;
      }
      fft.run(re[c], im[c]);
    }
    final mr = re[0][2] + re[1][2], mi = im[0][2] + im[1][2];
    final base = math.sqrt(mr * mr + mi * mi) / 2;
    if (base <= 0) continue;
    final ph1 = math.atan2(mi, mr);
    for (var c = 0; c < 2; c++) {
      for (var h = 2; h < count; h++) {
        final a = re[c][2 * h], b = im[c][2 * h];
        mag[c][h] += math.sqrt(a * a + b * b) / base;
        if (used == 0) phase[c][h] = math.atan2(b, a) - h * ph1;
      }
    }
    if (++used == 6) break;
  }
  for (final m in mag) {
    for (var h = 0; h < count; h++) {
      m[h] /= math.max(1, used);
    }
  }
  return (mag: mag, phase: phase);
}

/// One cycle of a hold's top per step of its movement (left then right),
/// [_perBeat] steps per kick beat.
class _Tables {
  final List<Float32List> _t;
  final bool loop;
  const _Tables(this._t, this.loop);
  int get count => _t.length;
  Float32List operator [](int i) => _t[i];
}

double _up(num hz, double octaves) => hz * math.pow(2, octaves).toDouble();

/// The movement's gain (dB) at [hz], [u] kick beats into a hold of [total].
double growlDb(HoldGrowl g, double hz, double u, double total) {
  // 0 -> 1 -> 0 over a cycle, at its top 0.6 of the way in.
  double swell(double x) => 0.5 - 0.5 * math.cos(2 * math.pi * (x - 0.1));
  double formant(double centre, double height, double width) {
    final d = math.log(hz / centre) / math.ln2 / width;
    return height * math.exp(-d * d);
  }

  final v = switch (g) {
    HoldGrowl.beat => formant(_up(380, 1.7 * swell(u)), 15, 0.75),
    HoldGrowl.half => formant(_up(420, 1.6 * swell(2 * u)), 14, 0.8),
    HoldGrowl.triplet => formant(_up(450, 1.5 * swell(3 * u)), 13, 0.85),
    HoldGrowl.opening => formant(
      _up(
        330,
        2.6 * (u / math.max(1.0, total)).clamp(0.0, 1.0) + 0.5 * swell(u),
      ),
      15,
      0.8,
    ),
    HoldGrowl.talk =>
      formant(_up(450, 0.9 * swell(u)), 12, 0.45) +
          formant(_up(2300, -1.1 * swell(u)), 12, 0.4),
    HoldGrowl.bright => formant(_up(900, 1.2 * swell(u)), 7, 1.0) + 2,
  };
  // Nothing moves under 250 Hz: the low end stays put.
  return v * ((math.log(hz / 250) / math.ln2) / 0.8).clamp(0.0, 1.0);
}

_Tables _growlTables(
  ({List<Float64List> mag, List<Float64List> phase}) t,
  double hz,
  double sub,
  KickHold hold,
  double total,
) {
  final count = t.mag[0].length;
  final g = hold.growl;
  final loop = g != HoldGrowl.opening;
  final steps = loop
      ? switch (g) {
          HoldGrowl.half => _perBeat ~/ 2,
          HoldGrowl.triplet => _perBeat ~/ 3,
          _ => _perBeat,
        }
      : (total * _perBeat).ceil() + 1;

  int bandOf(int h) {
    for (var b = 0; b < _bandAims.length; b++) {
      if (h * hz < _bandEdges[b + 1]) return b;
    }
    return _bandAims.length;
  }

  final bands = [for (var h = 0; h < count; h++) bandOf(h)];
  double aim(int b) =>
      _bandAims[b] +
      (g == HoldGrowl.bright && (b == 2 || b == 3 || b == 4) ? 3.5 : 0);

  // Harmonics the tail does not have (a nearly pure sine, or no tail):
  // a band far under its aim is filled with a distorted kick's.
  final mag = [for (final m in t.mag) Float64List.fromList(m)];
  final phase = [for (final p in t.phase) Float64List.fromList(p)];
  final slots = List.filled(_bandAims.length, 0);
  final own = Float64List(_bandAims.length);
  for (var h = 2; h < count; h++) {
    final b = bands[h];
    if (b >= slots.length) continue;
    slots[b]++;
    own[b] += (mag[0][h] * mag[0][h] + mag[1][h] * mag[1][h]) / 2;
  }
  for (var h = 2; h < count; h++) {
    final b = bands[h];
    if (b >= slots.length) continue;
    final floor = math.pow(10, (aim(b) - 14) / 10) / slots[b];
    if (own[b] >= floor * slots[b]) continue;
    // Uneven, as a real tail's are, and the same every time.
    final r = (h * 2654435761 & 0xffffffff) / 0x100000000;
    final a = math.sqrt(floor) * math.pow(10, (r - 0.5) * 8 / 20);
    for (var c = 0; c < 2; c++) {
      if (mag[c][h] < a) {
        mag[c][h] = a;
        phase[c][h] = 2 * math.pi * ((r * 97) % 1.0);
      }
    }
  }

  // The movement, then each band back to its level on average.
  final db = [
    for (var m = 0; m < steps; m++)
      Float64List.fromList([
        for (var h = 0; h < count; h++)
          h < 2 ? 0 : growlDb(g, h * hz, m / _perBeat, total),
      ]),
  ];
  final moved = Float64List(_bandAims.length);
  for (final d in db) {
    for (var h = 2; h < count; h++) {
      if (bands[h] >= moved.length) continue;
      moved[bands[h]] +=
          (mag[0][h] * mag[0][h] + mag[1][h] * mag[1][h]) /
          2 *
          math.pow(10, d[h] / 10) /
          steps;
    }
  }
  final fix = [
    for (var b = 0; b < moved.length; b++)
      () {
        if (moved[b] <= 0) return 0.0;
        final was = 10 * math.log(own[b] + 1e-12) / math.ln10;
        final want = was.clamp(aim(b) - _bandRoom, aim(b) + _bandRoom);
        return want - 10 * math.log(moved[b]) / math.ln10;
      }(),
  ];
  // Between the bands' middles, so no step shows at their edges.
  double fixAt(double f) {
    double mid(int b) => math.sqrt(_bandEdges[b] * _bandEdges[b + 1]);
    if (f <= mid(0)) return fix.first;
    for (var b = 1; b < fix.length; b++) {
      if (f < mid(b)) {
        final u = math.log(f / mid(b - 1)) / math.log(mid(b) / mid(b - 1));
        return fix[b - 1] * (1 - u) + fix[b] * u;
      }
    }
    return fix.last;
  }

  final fft = Fft(_tableLen);
  final re = Float64List(_tableLen), im = Float64List(_tableLen);
  final fixes = [for (var h = 0; h < count; h++) fixAt(math.max(1, h * hz))];
  Float32List make(Float64List d) {
    final table = Float32List(2 * _tableLen);
    for (var c = 0; c < 2; c++) {
      re.fillRange(0, _tableLen, 0);
      im.fillRange(0, _tableLen, 0);
      for (var h = 2; h < count; h++) {
        final a = sub * mag[c][h] * math.pow(10, (d[h] + fixes[h]) / 20);
        re[h] = a * math.cos(phase[c][h]);
        im[h] = -a * math.sin(phase[c][h]);
      }
      fft.run(re, im);
      for (var i = 0; i < _tableLen; i++) {
        table[c * _tableLen + i] = re[i];
      }
    }
    return table;
  }

  final made = [for (final d in db) make(d)];
  final peak = made.fold(
    0.0,
    (m, t) => t.fold(m, (n, v) => math.max(n, v.abs())),
  );
  if (peak <= kTopPeak) return _Tables(made, loop);
  // A clipped tail's harmonics line up into one spike per cycle, which the
  // limiter would pay for: spread over the cycle (as a chirp) the same
  // harmonics peak far lower.
  for (var h = 2; h < count; h++) {
    for (final p in phase) {
      p[h] -= math.pi * h * h / count;
    }
  }
  return _Tables([for (final d in db) make(d)], loop);
}

/// The note a kick plays its planned hit on, Hz: [kickPc] (semitones above
/// C1, null: unknown) moved by [semis] (see kickSemis, the song's cents
/// included); with no note of its own, [notePc]
/// (from C) between D1 and C#2.
double holdHz({
  required int? kickPc,
  required double semis,
  required double notePc,
  required double cents,
}) {
  var s = kickPc != null ? kickPc + semis : notePc % 12 + cents / 100;
  if (kickPc == null && s < 1.5) s += 12;
  // Long kicks stay where a sub is felt: C1 to F2.
  while (s > 17.5) {
    s -= 12;
  }
  while (s < -0.7) {
    s += 12;
  }
  return 440 * math.pow(2, (s + 24 - 69) / 12).toDouble();
}

/// Held kicks by what they play, so a figure that repeats is made once.
class HoldCache {
  final _made = Map<Float32List, Map<String, Float32List>>.identity();

  /// [kick] held as [h] asks, for as long as it rings, on [hz] (null: the
  /// kick's own tail's note).
  Float32List of(Float32List kick, int sr, KickHit h, double? hz) {
    final hold = h.hold!;
    final frames = (h.maxLen * sr).round();
    final key =
        '${hz?.toStringAsFixed(3)}|$frames|${hold.growl.name}|'
        '${hold.end.name}|${hold.kickBeat.toStringAsFixed(6)}';
    return _made.putIfAbsent(kick, () => {}).putIfAbsent(key, () {
      var f = hz ?? kickTailHz(kick, sr) ?? 49;
      while (f > 74) {
        f /= 2;
      }
      final own = heldFrames(kick, sr, f);
      if (own >= kOwnHold * sr) {
        return loopKick(kick, sr, hz: f, held: own, len: h.maxLen, hold: hold);
      }
      return sustainKick(kick, sr, hz: f, len: h.maxLen, hold: hold);
    });
  }
}

// ----------------------------------------------------------- the figures

/// One kick of a figure, in kick beats from the loop's start: a hold of
/// [len] kick beats, or ([len] 0) a short hit, or a stab (a 16th).
class FigureHit {
  final double at, len;
  final bool stab;
  const FigureHit.hold(this.at, this.len) : stab = false;
  const FigureHit.hit(this.at) : len = 0, stab = false;
  const FigureHit.stab(this.at) : len = 0, stab = true;
  bool get hold => len > 0;
}

/// A long-kick loop: its kicks, and whether it is a busy one (stutters and
/// answers: the variation at the end of a phrase rather than its main
/// figure).
class LongFigure {
  final String name;
  final List<FigureHit> hits;
  final bool busy;
  const LongFigure(this.name, this.hits, {this.busy = false});

  /// Its longest hold, kick beats.
  double get longest => hits.fold(0, (m, h) => math.max(m, h.len));
}

/// The loops of eight kick beats (two bars, or one at two kicks a beat).
const longFigures8 = [
  LongFigure('hold', [FigureHit.hold(0, 7)]),
  LongFigure('hit + hold', [FigureHit.hit(0), FigureHit.hold(1, 6)]),
  LongFigure('hits + hold', [
    FigureHit.hit(0),
    FigureHit.hit(1),
    FigureHit.hold(2, 5),
  ]),
  LongFigure('two holds', [FigureHit.hold(0, 3.25), FigureHit.hold(4, 3.25)]),
  LongFigure('four + hold', [
    FigureHit.hit(0),
    FigureHit.hit(1),
    FigureHit.hit(2),
    FigureHit.hit(3),
    FigureHit.hold(4, 3.5),
  ]),
  LongFigure('hit + hold + stabs', [
    FigureHit.hit(0),
    FigureHit.hold(1, 5.25),
    FigureHit.stab(6.5),
    FigureHit.stab(6.75),
  ], busy: true),
  LongFigure('hold + stutter', [
    FigureHit.hold(0, 4.25),
    FigureHit.stab(4.5),
    FigureHit.stab(4.75),
    FigureHit.hold(5, 1.5),
    FigureHit.stab(7),
    FigureHit.stab(7.25),
    FigureHit.stab(7.5),
    FigureHit.stab(7.75),
  ], busy: true),
  LongFigure('mixed', [
    FigureHit.hit(0),
    FigureHit.hit(1),
    FigureHit.stab(1.75),
    FigureHit.hold(2, 1.75),
    FigureHit.hit(4),
    FigureHit.stab(4.5),
    FigureHit.stab(4.75),
    FigureHit.hold(5, 2.75),
  ], busy: true),
  LongFigure('hold + hits', [
    FigureHit.hold(0, 5),
    FigureHit.hit(5),
    FigureHit.hit(6),
    FigureHit.hit(7),
  ], busy: true),
  LongFigure('gallop + hold', [
    FigureHit.hit(0),
    FigureHit.stab(0.75),
    FigureHit.hit(1),
    FigureHit.stab(1.75),
    FigureHit.hit(2),
    FigureHit.hold(3, 4),
  ], busy: true),
];

/// The loops of six (a bar at three kicks to two beats).
const longFigures6 = [
  LongFigure('hold', [FigureHit.hold(0, 5)]),
  LongFigure('hit + hold', [FigureHit.hit(0), FigureHit.hold(1, 4.25)]),
  LongFigure('hits + hold', [
    FigureHit.hit(0),
    FigureHit.hit(1),
    FigureHit.hold(2, 3.25),
  ]),
  LongFigure('two holds', [FigureHit.hold(0, 2.5), FigureHit.hold(3, 2.5)]),
  LongFigure('hold + stutter', [
    FigureHit.hold(0, 3.25),
    FigureHit.stab(3.5),
    FigureHit.stab(3.75),
    FigureHit.hold(4, 1.25),
    FigureHit.stab(5.5),
    FigureHit.stab(5.75),
  ], busy: true),
  LongFigure('hold + hits', [
    FigureHit.hold(0, 3.5),
    FigureHit.hit(4),
    FigureHit.hit(5),
  ], busy: true),
];

/// Where a part plays its long kicks.
enum LongPlace {
  /// A switch section of four or eight bars in the second half.
  section,

  /// From the middle of the drop to its end.
  secondHalf,

  /// Two bars of the style's kicks, two bars of long ones.
  answer,

  /// Four and four.
  phrases,

  /// The drop starts with them, then the style's own kicks.
  opening,
}

/// What [planLongKicks] knows about one kick part.
class LongPart {
  /// The beat index its first bar starts on, and its bars.
  final int b0, bars;

  /// Kick beats per song beat.
  final double k;

  /// Its level against the main style's kicks.
  final double level;
  final ZaagOptionsView o;

  /// Auto: only where the take's dice say so.
  final LongKicks mode;

  /// Its first block, and the editor's count of new ideas.
  final int first, reroll;

  /// The bars (from its first) that keep their own kicks: fills, stops,
  /// openings, breakdowns, the last one.
  final Set<int> keep;
  const LongPart({
    required this.b0,
    required this.bars,
    required this.k,
    required this.level,
    required this.o,
    required this.mode,
    required this.first,
    required this.reroll,
    required this.keep,
  });
}

/// What of a part's style the long kicks need.
typedef ZaagOptionsView = ({
  StyleGroup group,
  bool dembow,
  double sidechain,
  double lp,

  /// Long kicks through the whole drop (the Long zaag kicks).
  bool whole,
});

/// The chance that a randomized take plays long kicks at all: most often
/// in the fast, hard styles they come from, less in the slow ones and
/// where the kicks play a dembow (their groove is the style). Never in the
/// Latin chops program.
double longKickChance(ZaagOptionsView o, {required bool lots}) =>
    o.group == StyleGroup.latin
    ? 0
    : o.dembow
    ? (lots ? 0.5 : 0.25)
    : switch (o.group) {
        StyleGroup.uptempo || StyleGroup.hard => lots ? 0.8 : 0.5,
        StyleGroup.hardstyle => lots ? 0.75 : 0.4,
        StyleGroup.rolling => lots ? 0.65 : 0.35,
        StyleGroup.slow => lots ? 0.6 : 0.3,
        StyleGroup.latin => 0,
      };

/// The longest hold in seconds: at slow tempos the long figures would
/// drone.
const kMaxHoldSec = 3.3;

/// Puts the take's long kicks into [hits] (in place, in time order) and
/// returns where they play. [parts]: the kick parts; [dice]: the take's
/// (off: only parts set to always, on dice of their own: [fallback]).
/// Whole loops are replaced, on the bars of a part that hold no fill, stop,
/// opening or breakdown; a hold never rings on over a change of chord
/// ([chordAt], per song bar): it is struck again on the new note.
List<Section> planLongKicks(
  List<KickHit> hits,
  List<LongPart> parts, {
  required StructureDice dice,
  required StructureDice fallback,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
}) {
  final spans = <Section>[];
  bool may(LongPart p) =>
      p.mode != LongKicks.off && p.o.group != StyleGroup.latin && p.bars >= 4;
  // One draw per take, then which of its drops.
  final autos = [
    for (final p in parts)
      if (may(p) && p.mode == LongKicks.auto) p,
  ];
  final takeHas =
      dice.on &&
      autos.isNotEmpty &&
      dice.chance(
        DiceTag.longTake,
        0,
        longKickChance(autos.first.o, lots: dice.lots),
      );
  // At least one drop plays them then.
  final sure = takeHas
      ? autos[(dice.unit(DiceTag.longTake, 1) * autos.length).floor()]
      : null;
  for (final p in parts) {
    if (!may(p)) continue;
    final d = dice.on ? dice : fallback;
    final at = p.first * 256;
    double u(int sub) => d.unit(DiceTag.longPart, at + sub, reroll: p.reroll);
    int pick(int sub, List<double> w) =>
        d.pick(DiceTag.longPart, at + sub, w, reroll: p.reroll);
    if (p.mode == LongKicks.auto) {
      if (!dice.on) continue;
      // (The editor's "new idea" draws the part again on its own.)
      final on = p.reroll > 0
          ? u(0) < longKickChance(p.o, lots: dice.lots)
          : takeHas && (identical(p, sure) || u(0) < (dice.lots ? 0.7 : 0.4));
      if (!on) continue;
    }
    final span = _longPart(
      hits,
      p,
      u: u,
      pick: pick,
      beatSec: beatSec,
      beatTime: beatTime,
      barOfBeat: barOfBeat,
      chordAt: chordAt,
    );
    spans.addAll(span);
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
  return spans;
}

List<Section> _longPart(
  List<KickHit> hits,
  LongPart p, {
  required double Function(int sub) u,
  required int Function(int sub, List<double> weights) pick,
  required double beatSec,
  required double Function(double pos) beatTime,
  required int Function(double pos) barOfBeat,
  required int Function(int bar) chordAt,
}) {
  final perBar = (4 * p.k).round();
  // A loop: eight kick beats over two bars or one, six over one.
  final loop = perBar == 6 ? 6 : 8;
  final loopBars = math.max(1, (loop / perBar).round());
  final kb = beatSec / p.k;

  // Which bars play them.
  final n = p.bars;
  final half = (n / 8).ceil() * 4;
  var place =
      LongPlace.values[pick(1, [
        n >= 12 ? 3 : 1,
        2.5,
        n >= 8 ? 2.5 : 0,
        n >= 12 ? 2 : 0,
        n >= 16 ? 1.5 : 0,
      ])];
  final length = n >= 24 && u(2) < 0.5 ? 8 : 4;
  final late = n >= 24 && u(3) < 0.5 ? half + 4 : half;
  bool plays(int bar) =>
      p.o.whole ||
      switch (place) {
        LongPlace.section => bar >= late && bar < late + length,
        LongPlace.secondHalf => bar >= half,
        LongPlace.answer => bar % 4 >= 2,
        LongPlace.phrases => bar % 8 >= 4,
        LongPlace.opening => bar < length || (n >= 32 && bar >= 16 && bar < 20),
      };
  // Where fills and stops take every bar of it, the next place with room.
  bool room(int bar) =>
      plays(bar) &&
      bar + loopBars <= n &&
      !p.keep.contains(bar) &&
      !p.keep.contains(bar + loopBars - 1);
  for (final other in [
    place,
    LongPlace.phrases,
    LongPlace.answer,
    LongPlace.secondHalf,
    LongPlace.opening,
  ]) {
    place = other;
    if ([for (var b = 0; b < n; b += loopBars) b].any(room)) break;
  }

  // The part's figures: a main one, and a busier one that answers it.
  final all = [
    for (final f in loop == 6 ? longFigures6 : longFigures8)
      if (f.longest * kb <= kMaxHoldSec) f,
  ];
  final mains = [
    for (final f in all)
      if (!f.busy) f,
  ];
  final busy = [
    for (final f in all)
      if (f.busy) f,
  ];
  if (mains.isEmpty) return const [];
  final main = mains[(u(4) * mains.length).floor()];
  final answer = busy.isEmpty ? main : busy[(u(5) * busy.length).floor()];
  var second = mains[(u(6) * mains.length).floor()];
  if (identical(second, main)) {
    second = mains[(mains.indexOf(main) + 1) % mains.length];
  }
  // The growl of the part; a second one for the answers of some parts.
  const weights = {
    HoldGrowl.beat: 3.0,
    HoldGrowl.half: 2.0,
    HoldGrowl.triplet: 1.5,
    HoldGrowl.opening: 1.0,
    HoldGrowl.talk: 2.0,
    HoldGrowl.bright: 1.5,
  };
  final growl = HoldGrowl
      .values[pick(7, [for (final g in HoldGrowl.values) weights[g]!])];
  final other = u(8) < 0.5
      ? growl
      : HoldGrowl.values[pick(9, [
          for (final g in HoldGrowl.values) g == growl ? 0 : weights[g]!,
        ])];
  final lastEnd = HoldEnd.values[pick(10, const [1.5, 1, 1])];

  final added = <KickHit>[];
  final spans = <Section>[];
  var turn = 0;
  for (var bar = 0; bar + loopBars <= n; bar += loopBars) {
    if (!plays(bar) || p.keep.contains(bar)) continue;
    // The loop's bars up to the first that keeps its own kicks.
    var take = 1;
    while (take < loopBars && !p.keep.contains(bar + take)) {
      take++;
    }
    final from = p.b0 + 4.0 * bar;
    final room = take * perBar.toDouble(); // kick beats
    final t0 = beatTime(from) - 1e-3, t1 = beatTime(from + 4 * take) - 1e-3;
    final own = [
      for (final h in hits)
        if (h.t >= t0 && h.t < t1) h,
    ];
    if (own.isEmpty) continue;
    // (In half a loop, a figure that gets to its hold in time.)
    final first = main.hits.firstWhere((f) => f.hold).at;
    final figure = take < loopBars
        ? (first <= 1 ? main : mains.first)
        : switch (turn % 4) {
            0 || 2 => main,
            1 => second,
            _ => answer,
          };
    final g = turn.isOdd ? other : growl;
    final sound = own.firstWhere(
      (h) => h.duck > 0 && h.rise == 0,
      orElse: () => own.first,
    );
    final made = <KickHit>[];
    void put(double at, double len, {required bool hold, bool stab = false}) {
      final pos = from + at / p.k;
      made.add(
        KickHit(
          beatTime(pos),
          p.level * (stab ? 0.9 : 1),
          hold ? len / p.k * beatSec : len * kb,
          p.o.sidechain * (stab ? 0.5 : 1),
          bank: sound.bank,
          step: chordAt(barOfBeat(pos + 1e-6)),
          lp: p.o.lp,
          gateFade: hold ? kHoldFade : 0.008,
          // (On D1 to C#2, where a sub is felt and heard, see [KickHit.lift].)
          lift: hold,
          hold: hold
              ? KickHold(len / p.k, k: p.k, growl: g, beatSec: beatSec)
              : null,
        ),
      );
    }

    for (final f in figure.hits) {
      if (f.at >= room) continue;
      if (!f.hold) {
        put(f.at, f.stab ? 0.24 : 0.6, hold: false, stab: f.stab);
        continue;
      }
      // Up to the loop's end (a short rest before the bar that follows).
      final end = math.min(f.at + f.len, take < loopBars ? room - 0.25 : loop);
      // Struck again at each bar that moves to another note.
      var at = f.at;
      for (
        var line = ((at / perBar).floor() + 1) * perBar.toDouble();
        line < end - 1e-6;
        line += perBar
      ) {
        final a = chordAt(barOfBeat(from + at / p.k + 1e-6));
        final b = chordAt(barOfBeat(from + line / p.k + 1e-6));
        if (a == b) continue;
        put(at, line - at, hold: true);
        at = line.toDouble();
      }
      if (end - at >= 0.75) put(at, end - at, hold: true);
    }
    if (!made.any((h) => (h.hold?.beats ?? 0) * p.k >= 1.25)) continue;
    hits.removeWhere((h) => h.t >= t0 && h.t < t1);
    added.addAll(made);
    turn++;
    final a = t0 + 1e-3, b = t1 + 1e-3;
    if (spans.isNotEmpty && (spans.last.end - a).abs() < 1e-3) {
      spans[spans.length - 1] = Section(spans.last.start, b);
    } else {
      spans.add(Section(a, b));
    }
  }
  // The part's last hold rounds it off.
  final last = added.lastIndexWhere(
    (h) => (h.hold?.beats ?? 0) * p.k >= 2.5 && h.hold != null,
  );
  if (last >= 0) {
    added[last] = added[last].withHold(
      added[last].hold!.copyWith(end: lastEnd),
    );
  }
  hits.addAll(added);
  return spans;
}
