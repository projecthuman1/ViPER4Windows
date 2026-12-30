part of 'zaag_kick_krach.dart';

// The driven krach kicks: one falling low note, pushed through a clip, bells, a
// second clip, more bells and a third clip, the way such a kick is made by hand. A
// clean low runs beside it, and both go into the last clip together. All its metal is
// made of the note itself, so it is in tune on every note and nothing hisses; left and
// right ring a little apart, which makes it wide.

/// One bell in front of a clip: its place, Hz, how narrow it is and how strong, dB.
class ChainBell {
  final double hz, q, db;

  /// How far it goes up and down over a beat (a part of its place), and from where in
  /// the beat; how far left and right are apart.
  final double sweep, from, apart;
  const ChainBell(
    this.hz,
    this.q,
    this.db, {
    this.sweep = 0,
    this.from = 0,
    this.apart = 0,
  });

  ChainBell _by(double by) =>
      ChainBell(hz * by, q, db, sweep: sweep, from: from, apart: apart);
}

/// The recipe of a driven krach kick.
class KrachChain {
  /// Two falls onto the note: how many times over it, and how fast, ms.
  final double fall, fallMs, sink, sinkMs;

  /// How lopsided the first clip is, how much of a saw is in the note, how hard the
  /// first clip is (0 to 1).
  final double bias, saw, hard;
  final List<ChainBell> bells, after;

  /// What goes out under the metal, Hz, before the bells and behind them, and over it.
  final double cut, cutAfter, topHz;

  /// How hard the second and the third clip are driven, and the last one, dB.
  final double second, third, last;

  /// dB at each of [_hitAt], and of [_rollAt] but the first: the drive, the metal and
  /// the low. A roll starts where it ends.
  final List<double> drive, driveOn, metal, metalOn, low, lowOn;

  /// A ring and a knock at the hit: Hz, dB, ms.
  final (double, double, double) ring, knock;

  /// A breath of noise at the hit: dB, ms.
  final (double, double) breath;

  /// The beat it was made for, ms; and its level against the others, dB.
  final double beatMs, levelDb;

  const KrachChain({
    required this.fall,
    required this.fallMs,
    required this.sink,
    required this.sinkMs,
    required this.bias,
    required this.saw,
    required this.hard,
    required this.bells,
    required this.after,
    required this.cut,
    required this.cutAfter,
    required this.topHz,
    required this.second,
    required this.third,
    required this.last,
    required this.drive,
    required this.driveOn,
    required this.metal,
    required this.metalOn,
    required this.low,
    required this.lowOn,
    required this.ring,
    required this.knock,
    required this.breath,
    this.beatMs = 375,
    this.levelDb = 0,
  });

  /// The same kick with its metal [by] times as high.
  KrachChain at(double by, {double more = 0}) => KrachChain(
    fall: fall,
    fallMs: fallMs,
    sink: sink,
    sinkMs: sinkMs,
    bias: bias,
    saw: saw,
    hard: hard,
    bells: [for (final b in bells) b._by(by)],
    after: [for (final b in after) b._by(by)],
    cut: cut,
    cutAfter: cutAfter,
    topHz: topHz,
    second: second + more,
    third: third,
    last: last,
    drive: drive,
    driveOn: driveOn,
    metal: metal,
    metalOn: metalOn,
    low: low,
    lowOn: lowOn,
    ring: (ring.$1 * by, ring.$2, ring.$3),
    knock: knock,
    breath: breath,
    beatMs: beatMs,
    levelDb: levelDb,
  );
}

/// Where the points of the curves are, in 428ths of a beat.
const _hitAt = [0.0, 8.0, 20.0, 38.0, 62.0, 95.0, 150.0, 220.0, 310.0, 428.0];
const _rollAt = [0.0, 30.0, 65.0, 110.0, 170.0, 240.0, 320.0, 428.0];
const _chainBeat = 428.0;

/// How much of a hit is always as fast as it was made, ms.
const _chainSame = 55.0;

/// Steps of the chain per sample, and how often its curves are read, in steps.
const _chainOver = 4, _chainStep = 32;

/// A filter of two poles.
class _ChainFilter {
  double _b0 = 1, _b1 = 0, _b2 = 0, _a1 = 0, _a2 = 0;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  @pragma('vm:prefer-inline')
  double run(double x) {
    final y = _b0 * x + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2 + 1e-20;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    return _y1 = y;
  }

  void bell(double hz, double q, double db, double rate) {
    final a = math.pow(10, db / 40).toDouble();
    final w = 2 * math.pi * math.min(hz, rate * 0.45) / rate;
    final s = math.sin(w) / 2 / q, c = math.cos(w), n = 1 + s / a;
    _b0 = (1 + s * a) / n;
    _b1 = _a1 = -2 * c / n;
    _b2 = (1 - s * a) / n;
    _a2 = (1 - s / a) / n;
  }

  void pass(double hz, double rate, {required bool high}) {
    final w = 2 * math.pi * math.min(hz, rate * 0.45) / rate;
    final s = math.sin(w) / math.sqrt2, c = math.cos(w), n = 1 + s;
    _b1 = (high ? -(1 + c) : 1 - c) / n;
    _b0 = _b2 = _b1.abs() / 2;
    _a1 = -2 * c / n;
    _a2 = (1 - s) / n;
  }
}

/// A clip, round (0) to hard (1).
@pragma('vm:prefer-inline')
double _chainClip(double x, double hard) {
  final round = x / math.sqrt(1 + x * x);
  final flat = x > 1 ? 1.0 : (x < -1 ? -1.0 : x);
  return round + (flat - round) * hard;
}

/// How far the low of a kick cut short is in, [ms] after its hit.
double _chainIn(double ms) => ((ms - 14) / 22).clamp(0.0, 1.0);

/// One curve of a chain, hit and roll.
class _ChainCurve {
  final List<double> hit, on;
  _ChainCurve(List<double> hit, this.on, {required bool held})
    // (The hit of a held one goes over into its roll.)
    : hit = held ? ([...hit]..last = on.last) : hit;

  double at(double x, bool rolls) {
    final v = rolls ? [on.last, ...on] : hit, at = rolls ? _rollAt : _hitAt;
    var i = 0;
    while (i < at.length - 2 && x >= at[i + 1]) {
      i++;
    }
    var f = ((x - at[i]) / (at[i + 1] - at[i])).clamp(0.0, 1.0);
    f = f * f * (3 - 2 * f);
    return v[i] + (v[i + 1] - v[i]) * f;
  }
}

/// The driven kick that is variation [variation] of the flavor [id], as [krachRecipe].
({KrachChain kick, double follows})? krachChain(String id, int variation) {
  final kicks = switch (id) {
    'krach_wall' => chainWalls,
    'krach_dark' => chainDarks,
    'krach_tone' => chainTones,
    'krach_twin' => chainTwins,
    'krach_bark' => chainBarks,
    'krach_triplet' => chainTriplets,
    'krach_high' => chainHighs,
    'krach_roll' => chainRolls,
    _ => null,
  };
  return kicks == null
      ? null
      : (
          kick: kicks[variation % kicks.length],
          follows: id == 'krach_high' ? 0.5 : 1,
        );
}

/// The metal of a driven kick that plays a gallop in place of its own roll.
class _ChainWay {
  final KrachChain k;
  final KrachGallop gallop;
  final double beatMs;
  late final double _most = k.metalOn.reduce(math.max);
  _ChainWay(this.k, this.gallop, this.beatMs);

  /// dB of the metal [ms] after the hit, where it is [own] by itself.
  double at(double ms, double own) {
    final beat = ms ~/ beatMs;
    final g = gallop.beats[beat % gallop.beats.length];
    if (g == null) return own;
    var x = ms - beat * beatMs;
    if (g.half && x >= beatMs / 2) x -= beatMs / 2;
    if (g.own) return _most + (own - _most) * g.depth;
    // (The way is written for 375 ms, and its first 40 are always as fast.)
    if (x > 40) x = 40 + (x - 40) * 335 / (beatMs - 40);
    final to = _most + math.max(_along(g.way, x), -60.0) * g.depth;
    // The hit stays as it is.
    final into = ((ms - 40) / 20).clamp(0.0, 1.0);
    return own + (to - own) * into;
  }
}

/// Keeps the low note of a galloping kick level, in place: where the metal gives way
/// the last clip has more room for it, and it would come up in every gap. [turns]: where
/// in its wave the note is.
void _chainLevel(
  Float64List mid,
  Float64List turns,
  double hz,
  double beatMs,
  int sr,
) {
  final n = mid.length, half = (sr / hz).round();
  final a = Float64List(n + 1), b = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    final t = 2 * math.pi * turns[i];
    a[i + 1] = a[i] + mid[i] * math.cos(t);
    b[i + 1] = b[i] + mid[i] * math.sin(t);
  }
  // (Two waves around each place.)
  (double, double) at(int i) {
    final from = math.max(0, i - half), to = math.min(n, i + half);
    final w = 2 / (to - from);
    return ((a[to] - a[from]) * w, (b[to] - b[from]) * w);
  }

  final beat = beatMs * sr / 1000;
  final all = [
    for (var i = (0.5 * beat).round(); i < math.min(n, 2.4 * beat); i += 32)
      () {
        final (x, y) = at(i);
        return math.sqrt(x * x + y * y);
      }(),
  ]..sort();
  if (all.isEmpty) return;
  final level = all[all.length ~/ 25];
  for (var i = (0.04 * sr).round(); i < n; i++) {
    final (x, y) = at(i);
    final v = math.sqrt(x * x + y * y);
    if (v <= level) continue;
    final into = math.min(1.0, (i / sr - 0.04) / 0.03);
    final less = into * math.min(0.5, 1 - level / v);
    final t = 2 * math.pi * turns[i];
    mid[i] -= less * (x * math.cos(t) + y * math.sin(t));
  }
}

/// Strikes [k]. [gallop]: how its metal moves in place of its own roll, for a held
/// one. [follows]: how much of the way its metal goes along when the kick is on
/// another note than the bass of the song.
Float32List strikeChain(
  BeatStrike s,
  KrachChain k, {
  double follows = 1,
  KrachGallop? gallop,
}) {
  s.check();
  final n = s.frames, sr = s.sr, rate = sr * _chainOver.toDouble();
  final hz =
      foldHome(s.homeHz, lowest: _lowest) *
      math.exp(s.interval * math.ln2 / 12);
  // (One that sings: up to a fifth over it, or it only gets sharp.)
  final sings = s.sings == 0 ? 0 : (s.sings - 1) % 12 + 1;
  final by = math.exp(
    (s.interval * follows + (sings > 7 ? sings - 12 : sings)) * math.ln2 / 12,
  );
  final beatMs = s.beat * 1000, room = s.cut.beats * beatMs;
  // One cut short gets to its low sooner.
  final hurry = s.held || s.cut.beats >= 1
      ? 1.0
      : math.pow(1 / math.max(0.25, s.cut.beats), 0.4).toDouble();
  // (And it has more of it: there is no time for the low to grow.)
  final deeper = hurry > 1 ? 8.0 : 0.0;
  final fits = (beatMs - _chainSame) / (k.beatMs - _chainSame);
  double place(double ms) {
    ms *= hurry;
    final made = ms <= _chainSame ? ms : _chainSame + (ms - _chainSame) / fits;
    return math.min(1, made / k.beatMs) * _chainBeat;
  }

  final drive = _ChainCurve(k.drive, k.driveOn, held: s.held);
  final metal = _ChainCurve(k.metal, k.metalOn, held: s.held);
  final low = _ChainCurve(k.low, k.lowOn, held: s.held);
  final way = gallop == null || !s.held ? null : _ChainWay(k, gallop, beatMs);
  // (A gallop that shuts at once must not click.)
  final eased = 1 - math.exp(-_chainStep * 1000 / (2.2 * rate));
  final bent = s.held && s.bend != KickBend.none;
  final harder = 1.2 * s.stepUp;
  final second = 0.2 * _lin(k.second + harder), third = 0.3 * _lin(k.third);
  final last = 0.7 * _lin(k.last);
  final (ringHz, ringDb, ringMs) = k.ring;
  final (knockHz, knockDb, knockMs) = k.knock;
  final (breathDb, breathMs) = k.breath;
  final ring = _lin(ringDb), knock = _lin(knockDb), breath = _lin(breathDb);
  final ringBy = 2 * math.pi * ringHz * by, knockBy = 2 * math.pi * knockHz;
  // (Hits that are not quite alike: their bells stand a hair apart.)
  final take = 1 + 0.004 * (s.take - 1.5) * (s.take > 0 ? 1 : 0);
  final fallOff = math.exp(-1000 / (k.fallMs * rate));
  final sinkOff = math.exp(-1000 / (k.sinkMs * rate));

  final sides = [Float64List(n), Float64List(n)];
  final turns = way == null ? null : Float64List(n);
  for (var c = 0; c < 2; c++) {
    final out = sides[c], hand = c == 0 ? 1.0 : -1.0;
    final noise = KickNoise(7 + c + 31 * s.take);
    final bells = [for (final _ in k.bells) _ChainFilter()];
    final after = [
      for (final b in k.after)
        _ChainFilter()
          ..bell(b.hz * by * take * (1 + hand * b.apart), b.q, b.db, rate),
    ];
    final cut = _ChainFilter()..pass(k.cut, rate, high: true);
    final cut1 = _ChainFilter()..pass(k.cutAfter, rate, high: true);
    final cut2 = _ChainFilter()..pass(k.cutAfter, rate, high: true);
    final top = _ChainFilter()..pass(k.topHz, rate, high: false);
    final down1 = _ChainFilter()..pass(sr * 0.45, rate, high: false);
    final down2 = _ChainFilter()..pass(sr * 0.45, rate, high: false);
    var turn = 0.0, fall = k.fall, sink = k.sink, bend = 1.0;
    var d = 0.0, m = 0.0, l = 0.0, d1 = 0.0, m1 = 0.0, l1 = 0.0;
    for (var i = 0; i < n * _chainOver; i++) {
      final t = i / rate;
      if (i % _chainStep == 0) {
        final ms = t * 1000, rolls = s.held && ms >= beatMs;
        final x = rolls ? (ms / beatMs) % 1 * _chainBeat : place(ms);
        final d2 = _lin(drive.at(x, rolls));
        final own = metal.at(x, rolls);
        final m2 = way == null || ms < 40
            ? _lin(own)
            : m + eased * (_lin(way.at(ms, own)) - m);
        final l2 = _lin(low.at(x, rolls) + deeper * _chainIn(ms));
        if (i == 0) (d, m, l) = (d2, m2, l2);
        d1 = (d2 - d) / _chainStep;
        m1 = (m2 - m) / _chainStep;
        l1 = (l2 - l) / _chainStep;
        if (bent) bend = math.exp(math.ln2 / 12 * s.bend.at(t / s.beat));
        final at = ms / beatMs - (c == 0 ? 0 : 0.12);
        for (var j = 0; j < bells.length; j++) {
          final b = k.bells[j];
          bells[j].bell(
            b.hz *
                by *
                take *
                (1 + hand * b.apart) *
                (1 + b.sweep * math.sin(2 * math.pi * (at - b.from))),
            b.q,
            b.db,
            rate,
          );
        }
      }
      d += d1;
      m += m1;
      l += l1;
      turn += hz * (bend + fall + sink) / rate;
      if (turn >= 1) turn -= turn.floorToDouble();
      fall *= fallOff;
      sink *= sinkOff;
      final note = math.sin(2 * math.pi * turn);
      // (The jump of the saw, smoothed, or its top would fold back.)
      var saw = 2 * turn - 1;
      final step = hz * (bend + fall + sink) / rate;
      if (turn < step) {
        final u = turn / step;
        saw -= u + u - u * u - 1;
      } else if (turn > 1 - step) {
        final u = (turn - 1) / step;
        saw -= u * u + u + u + 1;
      }
      var x = _chainClip(d * (note + k.saw * saw + k.bias), k.hard);
      x = cut.run(x);
      for (final b in bells) {
        x = b.run(x);
      }
      if (t < 0.4) {
        final ms = t * 1000;
        x +=
            ring * math.exp(-ms / ringMs) * math.sin(ringBy * t) +
            knock * math.exp(-ms / knockMs) * math.sin(knockBy * t + 1.2) +
            breath * math.exp(-ms / breathMs) * noise.next();
      }
      x = _chainClip(second * x, 1);
      for (final b in after) {
        x = b.run(x);
      }
      x = _chainClip(third * x, 0.7);
      x = top.run(cut2.run(cut1.run(x)));
      x = down2.run(down1.run(_chainClip(last * (m * x + l * note), 1)));
      if (i % _chainOver == 0) {
        out[i ~/ _chainOver] = x;
        if (c == 0) turns?[i ~/ _chainOver] = turn;
      }
    }
  }

  final mid = Float64List(n), side = Float64List(n);
  final air = !s.held && s.cut.beats < 1 ? _airOf(room) : 0.0;
  final shuts = air > 0 ? (room - air) * sr / 1000 : double.infinity;
  final fade = 0.006 * sr;
  double open(int i) => i >= shuts
      ? 0
      : 0.5 - 0.5 * math.cos(math.pi * math.min(1, (shuts - i) / fade));
  final closes = air > 0 ? math.min(n, math.max(0, (shuts - fade).ceil())) : n;
  for (var i = 0; i < n; i++) {
    final g = i < closes ? 0.5 : 0.5 * open(i);
    mid[i] = g * (sides[0][i] + sides[1][i]);
    side[i] = g * (sides[0][i] - sides[1][i]);
  }
  if (turns != null) _chainLevel(mid, turns, hz, beatMs, sr);
  final out = _finish(
    mid,
    side,
    sr,
    0.89 * _lin((k.levelDb - 0.07 * s.interval).clamp(-3.0, 0.0)),
  );
  for (var i = closes; i < n; i++) {
    out[2 * i] *= open(i);
    out[2 * i + 1] *= open(i);
  }
  return out;
}
