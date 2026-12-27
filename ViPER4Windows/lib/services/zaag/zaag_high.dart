// High zaag: a held kick with a synth fused into it. Everything in it comes
// from the kick's own wave. A sine on the kick's note is clipped into hard
// edges, two a cycle, and every edge strikes a ring in the middle: the note
// the synth sings, always one of the kick's own overtones. That rides on a
// little of the sub into a second hard clip, with a little noise that moves
// each of its edges a hair, and what comes out goes into the last clip
// together with a sub more than twice as loud as fits. So the
// synth is heard only where the sub lets it through, around its zeros, and
// the two are one sound. The synth comes first, high and wide, and the sub
// swells in under it; from then on the note stands still.
//
// Rules it keeps: a note that sings never moves, the top is never gated, the
// low end is the same in both sides, every note in it is a multiple of the
// kick's own. Nothing is read from a file, and the same note in gives the
// same samples out (the noise too).

import 'dart:math';
import 'dart:typed_data';

/// How often long kicks sing high (see [HighTone]) in the styles that are
/// not made of it.
enum HighZaag {
  /// Resolved per style: see [ZaagOptions.highNotesFor].
  auto(
    'By the style (recommended)',
    'A lot in most styles. In Terror, Uptempo, Hardstyle, Mix up, '
        'Industrial, KRACH, Hardtekk and Tekk bounce one at the end of '
        'every 16 bars, so their own kick leads. Industrial kicks whose metal '
        'rings have none.',
  ),
  off('Off', 'Long kicks hold their own sound.'),
  some(
    'Sometimes',
    'At least one drop of every take with long kicks holds them high: a '
        'plain kick, then a long one with a bright synth fused into it.',
  ),
  ends(
    'At phrase ends',
    'Every drop has long kicks (unless they are Off). The last ones of '
        'every sixteen bars and of the drop are held high, the others hold '
        'the kick\'s own sound.',
  ),
  lots(
    'A lot',
    'Every drop has long kicks (unless they are Off), and they hold them '
        'high: a plain kick, then a long one with a bright synth fused '
        'into it.',
  );

  final String label, help;
  const HighZaag(this.label, this.help);

  /// Whether it asks for long kicks in every drop.
  bool get everyDrop => this == ends || this == lots;

  static HighZaag named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

/// The synth that sings in a held kick.
enum HighTone {
  /// None: the kick's own sound.
  none('Off'),

  /// Around 1.1 kHz, clear and wide.
  ring('High'),

  /// Rounder, a little lower.
  cry('Whistle'),

  /// Around 900 Hz, with another ring under it in the right side.
  open('Open');

  final String label;
  const HighTone(this.label);
}

/// A [HighTone]'s synth and the clippers it shares with the sub. The filters
/// are for a kick on [_measuredHz] and move with its note.
class _Coupled {
  /// Where the edges ring in the left side and the right, times the note the
  /// synth sings (Hz for the plain kick, which sings none); how narrow; and
  /// how far that stands out, dB.
  final double ringL, ringR, narrow, gainL, gainR;

  /// How far off the middle the sine is cut into its edges; for a kick that
  /// sings, times what puts them in step with the note (see [_edges]).
  final double edges;

  /// How loud the edges strike once more, a quarter of a cycle later: it
  /// lifts every other partial, and with them the note that is sung.
  final double again;

  /// Before the second clip: nothing under this, Hz; the sub in it, where in
  /// its cycle (radians); and how lopsided it makes the clip.
  final double low, under, underAt, lean;

  /// How much noise goes into it too. Every edge comes out a hair early or
  /// late, never the same twice: the breath in the sound.
  final double air;

  /// How much later the right side's edges come, cycles.
  final double late;

  /// After the second clip: nothing under this, Hz; less around [dip] Hz,
  /// dB; more over [shelf] Hz, dB.
  final double low2, dip, dipDb, shelf, shelfDb;

  /// Into the last clip: the synth, the sub, and where in its cycle.
  final double level, sub, subAt;

  /// The hit. The cycle it starts at; the sub's swell (how long, along what
  /// curve); how much louder the synth goes into the last clip than in the
  /// hold, and how much louder all of it does (dB), each with the time it
  /// takes to settle. Seconds.
  final double from, rise, curve, inDb, inSec, outDb, outSec;

  /// The plain kick's hit alone: how lopsided its first cycles are, and how
  /// much longer (in cycles), each with its time.
  final double tilt, tiltSec, bend, bendSec;

  /// The plain kick's knock, a short ring at a fixed place: how loud it goes
  /// into the last clip, where (Hz), where in its cycle, and how long
  /// (seconds).
  final double knock, knockHz, knockAt, knockSec;

  /// The synth opens and closes this much over a beat (of its level), widest
  /// this far into the beat.
  final double sway, swayAt;

  const _Coupled({
    required this.ringL,
    required this.ringR,
    required this.narrow,
    required this.gainL,
    required this.gainR,
    this.edges = 1,
    this.again = 0,
    required this.low,
    required this.under,
    required this.underAt,
    required this.lean,
    required this.air,
    required this.late,
    required this.low2,
    this.dip = 1000,
    this.dipDb = 0,
    required this.shelf,
    required this.shelfDb,
    required this.level,
    required this.sub,
    required this.subAt,
    required this.from,
    required this.rise,
    required this.curve,
    required this.inDb,
    required this.inSec,
    required this.outDb,
    required this.outSec,
    this.tilt = 0,
    this.tiltSec = 1,
    this.bend = 0,
    this.bendSec = 1,
    this.knock = 0,
    this.knockHz = 0,
    this.knockAt = 0,
    this.knockSec = 1,
    required this.sway,
    required this.swayAt,
  });
}

const _coupled = {
  // The kick alone: a dark ring low in the middle.
  HighTone.none: _Coupled(
    ringL: 417,
    ringR: 433,
    narrow: 5.7,
    gainL: 17,
    gainR: 24.7,
    edges: -0.3,
    low: 170,
    under: 0.826,
    underAt: 0.533,
    lean: -0.146,
    air: 0.3,
    late: 0.0101,
    low2: 263,
    shelf: 1800,
    shelfDb: 3.7,
    level: 0.71,
    sub: 2.3,
    subAt: -0.275,
    from: 0.177,
    rise: 0.0217,
    curve: 1.14,
    inDb: 6.75,
    inSec: 0.004,
    outDb: -0.5,
    outSec: 0.29,
    tilt: 0.174,
    tiltSec: 0.2,
    bend: -0.866,
    bendSec: 0.0047,
    knock: 0.8,
    knockHz: 886,
    knockAt: 0.775,
    knockSec: 0.0109,
    sway: 0.2,
    swayAt: 0.76,
  ),
  HighTone.ring: _Coupled(
    ringL: 1.155,
    ringR: 0.986,
    narrow: 9.62,
    gainL: 17,
    gainR: 17.8,
    again: 0.619,
    low: 83.7,
    under: 0.326,
    underAt: -1.6,
    lean: 0.199,
    air: 0.14,
    late: -0.0047,
    low2: 557,
    shelf: 8340,
    shelfDb: 6.3,
    level: 1.067,
    sub: 2.4,
    subAt: -0.416,
    from: 0.966,
    rise: 0.0645,
    curve: 1.04,
    inDb: 8.3,
    inSec: 0.088,
    outDb: -4,
    outSec: 0.01,
    sway: 0.1,
    swayAt: 0.83,
  ),
  HighTone.cry: _Coupled(
    ringL: 1.026,
    ringR: 1.05,
    narrow: 3.8,
    gainL: 15.1,
    gainR: 10.8,
    again: 0.307,
    low: 157,
    under: 0.168,
    underAt: 0.711,
    lean: -0.113,
    air: 0.05,
    late: 0.0065,
    low2: 389,
    shelf: 7070,
    shelfDb: 5.25,
    level: 1.034,
    sub: 2.51,
    subAt: -0.309,
    from: 0.208,
    rise: 0.1355,
    curve: 0.94,
    inDb: 9,
    inSec: 0.0635,
    outDb: -3.9,
    outSec: 0.01,
    sway: 0.1,
    swayAt: 0.33,
  ),
  HighTone.open: _Coupled(
    ringL: 0.971,
    ringR: 0.8543,
    narrow: 5.13,
    gainL: 13.4,
    gainR: 12.6,
    edges: 0.8835,
    again: 0.1395,
    low: 138,
    under: 0.183,
    underAt: 0.039,
    lean: -0.0825,
    air: 0.04,
    late: 0.001,
    low2: 458,
    dip: 931,
    dipDb: -3.7,
    shelf: 7170,
    shelfDb: 4.77,
    level: 1.767,
    sub: 2.65,
    subAt: -0.129,
    from: 0.184,
    rise: 0.207,
    curve: 1.1,
    inDb: 6.3,
    inSec: 0.033,
    outDb: 0.7,
    outSec: 0.195,
    sway: 0.1,
    swayAt: 0.32,
  ),
};

/// The kick's note the synths were measured on, Hz (F1), and the overtone
/// each of them sang there.
const _measuredHz = 43.6535;
const _measuredOn = {
  HighTone.none: 1,
  HighTone.ring: 24,
  HighTone.cry: 18,
  HighTone.open: 20,
};

/// Under this the two sides are one, Hz.
const _monoHz = 110.0;

/// The peak of every kick made here. It is flat on top: there it is as loud
/// to the ear as the other styles' kicks, which peak at 0.89.
const kHighPeak = 0.65;

/// The lowest and the highest note a held kick's synth sings, Hz.
const kHighLow = 690.0, kHighTop = 1480.0;

/// Where each synth is at home, Hz.
double highHome(HighTone tone) => switch (tone) {
  HighTone.none => 0,
  HighTone.ring => 1080,
  HighTone.cry => 800,
  HighTone.open => 920,
};

/// [m] without its octaves: which of the kick's overtones it is.
int _odd(int m) => m ~/ (m & -m);

/// The overtones the synth of [tone] can sing on a kick of [hz], as
/// multiples of the kick's note, low to high: the even ones (it is struck
/// twice a cycle) that are notes (the kick's root, fifth, major third and
/// ninth; the others fall between the keys), from [kHighLow] to [kHighTop].
/// ([HighTone.open]'s two rings part further up: it stays lower.)
List<int> highNotes(HighTone tone, double hz) {
  if (tone == HighTone.none) return const [];
  final top = tone == HighTone.open ? 1120.0 : kHighTop;
  return [
    for (var m = 2; m * hz <= top; m += 2)
      if (m * hz >= kHighLow && const [1, 3, 5, 9].contains(_odd(m))) m,
  ];
}

/// Semitones from the kick's note (0..11) to its overtone [m].
int overtoneStep(int m) => (12 * log(m) / ln2).round() % 12;

/// The overtone the synth of [tone] sings on a kick of [hz]: [at], or the
/// root or the fifth nearest to its home (0). A kick moved to another note
/// since keeps its synth in the range it has.
int _sung(HighTone tone, double hz, double at) {
  var m = at.round();
  if (at <= 0) {
    double off(int m) => log(m * hz / highHome(tone)).abs();
    final own = [
      for (final m in highNotes(tone, hz))
        if (_odd(m) <= 3) m,
    ];
    m = own.isEmpty
        ? (highHome(tone) / hz).round()
        : own.reduce((a, b) => off(a) <= off(b) ? a : b);
  }
  m = max(1, m);
  while (m * hz > 1.06 * kHighTop && m.isEven) {
    m ~/= 2;
  }
  while (m * hz < 0.94 * kHighLow) {
    m *= 2;
  }
  return m;
}

/// Where the sine is cut so that both its edges strike overtone [m] in step:
/// half a turn of it off the middle for an even one (the one edge goes up,
/// the other down), in the middle for an odd one.
double _edges(int m) => m.isEven ? -sin(pi / (2 * m)) : 0;

double _gain(double db) => pow(10, db / 20).toDouble();

/// One second-order filter, as the audio EQ cookbook makes them.
class _Filter {
  final double b0, b1, b2, a1, a2;
  double _z1 = 0, _z2 = 0;
  _Filter._(double a0, double b0, double b1, double b2, double a1, double a2)
    : b0 = b0 / a0,
      b1 = b1 / a0,
      b2 = b2 / a0,
      a1 = a1 / a0,
      a2 = a2 / a0;

  factory _Filter.low(double hz, double sr, [double q = sqrt1_2]) {
    final w = 2 * pi * hz / sr, c = cos(w), al = sin(w) / (2 * q);
    return _Filter._(1 + al, (1 - c) / 2, 1 - c, (1 - c) / 2, -2 * c, 1 - al);
  }

  factory _Filter.high(double hz, double sr) {
    final w = 2 * pi * hz / sr, c = cos(w), al = sin(w) * sqrt1_2;
    return _Filter._(
      1 + al,
      (1 + c) / 2,
      -(1 + c),
      (1 + c) / 2,
      -2 * c,
      1 - al,
    );
  }

  factory _Filter.ring(double hz, double sr, double q, double db) {
    final w = 2 * pi * hz / sr, c = cos(w), al = sin(w) / (2 * q);
    final a = _gain(db / 2);
    return _Filter._(
      1 + al / a,
      1 + al * a,
      -2 * c,
      1 - al * a,
      -2 * c,
      1 - al / a,
    );
  }

  factory _Filter.shelf(double hz, double sr, double db) {
    final w = 2 * pi * hz / sr, c = cos(w), a = _gain(db / 2);
    final s = 2 * sqrt(a) * sin(w) * sqrt1_2;
    return _Filter._(
      (a + 1) - (a - 1) * c + s,
      a * ((a + 1) + (a - 1) * c + s),
      -2 * a * ((a - 1) + (a + 1) * c),
      a * ((a + 1) + (a - 1) * c - s),
      2 * ((a - 1) - (a + 1) * c),
      (a + 1) - (a - 1) * c - s,
    );
  }

  double run(double x) {
    final y = b0 * x + _z1;
    _z1 = b1 * x - a1 * y + _z2;
    _z2 = b2 * x - a2 * y;
    return y;
  }
}

/// A hard clip at 1. It gives the mean of the clipped line from one sample
/// to the next, so its corners make no tones of their own.
class _Clip {
  double _x = 0, _sum = 0;

  double run(double x) {
    final a = x.abs(), d = x - _x;
    final sum = a <= 1 ? x * x / 2 : a - 0.5;
    final y = d.abs() < 1e-5
        ? max(-1.0, min(1.0, (x + _x) / 2))
        : (sum - _sum) / d;
    _x = x;
    _sum = sum;
    return y;
  }
}

/// [x] with the tips the last filters leave over the clip rounded off, at
/// 1.22 at most: few and short, they would cost 2 to 3 dB of its level.
double _flat(double x) {
  const knee = 1.1, most = 0.12;
  final over = x.abs() - knee;
  if (over <= 0) return x;
  final e = exp(-2 * over / most);
  return x.sign * (knee + most * (1 - e) / (1 + e));
}

/// A kick of the coupled engine on [hz] for [sec] seconds, stereo
/// interleaved at [sr], peak [kHighPeak]: struck once and held as one note, with
/// the synth of [tone] in it ([HighTone.none]: the kick alone). [beat]:
/// seconds per kick beat (the synth opens and closes a little over it).
/// [at]: the overtone the synth sings (see [highNotes]; 0: near its home).
/// [synthDb]: the synth's level against the tone's own (a darker or brighter
/// kick).
Float32List strikeHigh(
  HighTone tone, {
  required double hz,
  required double beat,
  required double sec,
  int sr = 44100,
  double at = 0,
  double synthDb = 0,
}) {
  if (!hz.isFinite ||
      hz <= 0 ||
      !beat.isFinite ||
      beat <= 0 ||
      !at.isFinite ||
      sr < 8000) {
    throw ArgumentError('Invalid kick settings');
  }
  final v = _coupled[tone]!;
  final n = max(64, (sec * sr).round());
  const over = 4;
  final os = over * sr.toDouble(), m = over * n;
  // (Nothing over 17 kHz, or what a lower [sr] can hold.)
  final open = min(17000.0, 0.42 * sr);
  // The filters move with the kick's note, so it is the same sound on every
  // one; the rings go where the synth sings.
  final up = hz / _measuredHz;
  var ring = up, edges = v.edges, late = v.late, again = v.again;
  if (tone != HighTone.none) {
    final note = _sung(tone, hz, at);
    ring = hz * note;
    edges *= _edges(note);
    late *= _measuredOn[tone]! / note;
    // (A quarter of a cycle later, every fourth partial is in step again;
    // the even ones between them are against it, the odd ones neither.)
    again *= switch (note % 4) {
      0 => 1,
      2 => -1,
      _ => 0,
    };
  }
  final level = v.level * _gain(synthDb), dp = hz / os;
  final still = exp(-2 * pi * 5 / sr);
  final out = Float32List(2 * n);
  for (var c = 0; c < 2; c++) {
    final cut = _Clip(), cut2 = _Clip(), mix = _Clip(), last = _Clip();
    final pre = [
      _Filter.high(v.low * up, os),
      _Filter.low(16000, os),
      c == 0
          ? _Filter.ring(v.ringL * ring, os, v.narrow, v.gainL)
          : _Filter.ring(v.ringR * ring, os, v.narrow, v.gainR),
    ];
    final post = [
      _Filter.high(v.low2 * up, os),
      _Filter.low(16000, os),
      if (v.dipDb != 0) _Filter.ring(v.dip * up, os, 1.39, v.dipDb),
      _Filter.shelf(v.shelf, os, v.shelfDb),
    ];
    final down = [
      for (final q in const [0.5098, 0.6013, 0.9, 2.5629])
        _Filter.low(open, os, q),
    ];
    final soft = _Filter.low(min(8000.0, 0.2 * sr), sr.toDouble());
    var seed = c == 0 ? 0x2F6E2B1 : 0x5D588B6, was = 0.0, next = 0.0;
    final behind = c == 0 ? 0.0 : 2 * pi * late;
    var ph = v.from, x1 = 0.0, y1 = 0.0;
    var sub = 0.0, synth = 0.0, all = 0.0, tilt = 0.0, bend = 0.0;
    final knocks = v.knock == 0 ? 0 : (0.12 * os).round();
    for (var i = 0; i < m; i++) {
      if (i % 8 == 0) {
        // The slow parts.
        final t = i / os;
        sub = 1 - exp(-pow(t / v.rise, v.curve).toDouble());
        synth =
            level *
            _gain(v.inDb * exp(-t / v.inSec)) *
            (1 + v.sway * cos(2 * pi * (t / beat - v.swayAt)));
        all = _gain(v.outDb * exp(-t / v.outSec));
        tilt = v.tilt * exp(-t / v.tiltSec);
        bend = v.bend * exp(-t / v.bendSec);
      }
      final th = 2 * pi * (ph - bend), e = th - behind;
      var y = cut.run(60 * (sin(e) + edges));
      if (again != 0) y += again * cut2.run(60 * (edges - cos(e)));
      for (final f in pre) {
        y = f.run(y);
      }
      if (i % over == 0) {
        seed ^= (seed << 13) & 0xFFFFFFFF;
        seed ^= seed >> 17;
        seed ^= (seed << 5) & 0xFFFFFFFF;
        was = next;
        next = soft.run(v.air * (seed / 0x80000000 - 1));
      }
      // (In a plain kick it comes in with the sub, or it would be the hit.)
      final hiss = was + (next - was) * (i % over) / over;
      y += tone == HighTone.none ? sub * hiss : hiss;
      y = mix.run(150 * (y + sub * (v.under * sin(th + v.underAt) + v.lean)));
      for (final f in post) {
        y = f.run(y);
      }
      final knock = i < knocks
          ? v.knock *
                exp(-i / (os * v.knockSec)) *
                sin(2 * pi * v.knockHz * i / os + v.knockAt)
          : 0.0;
      y = last.run(
        all * (synth * y + sub * v.sub * sin(th + v.subAt) + tilt) + knock,
      );
      for (final f in down) {
        y = f.run(y);
      }
      if (i % over == 0) {
        y1 = still * (y1 + y - x1);
        x1 = y;
        out[2 * (i ~/ over) + c] = y1;
      }
      ph += dp;
      if (ph >= 1) ph -= 1;
    }
  }
  // The low end the same in both sides (under [_monoHz]), on every note.
  final hp = exp(-2 * pi * _monoHz / sr);
  var x1 = 0.0, y1 = 0.0, y2 = 0.0, peak = 1e-9;
  for (var i = 0; i < n; i++) {
    final mid = (out[2 * i] + out[2 * i + 1]) / 2;
    final side = (out[2 * i] - out[2 * i + 1]) / 2;
    final once = hp * (y1 + side - x1);
    y2 = hp * (y2 + once - y1);
    x1 = side;
    y1 = once;
    final l = out[2 * i] = _flat(mid + y2);
    final r = out[2 * i + 1] = _flat(mid - y2);
    peak = max(peak, max(l.abs(), r.abs()));
  }
  final fade = min(n, (0.008 * sr).round());
  for (var i = 0; i < n; i++) {
    final g = kHighPeak / peak * (i >= n - fade ? (n - 1 - i) / fade : 1.0);
    out[2 * i] *= g;
    out[2 * i + 1] *= g;
  }
  return out;
}
