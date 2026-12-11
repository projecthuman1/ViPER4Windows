// The mix per part of the edit (renderZaag): the level of each break
// between two drops follows how loud it already is, a loud break is never
// lifted, filter hand-offs don't blip, the fade takes the plan's length,
// kick banks with a different sub balance are trimmed, and drop openings
// and breakdowns stay out of the kick level measurements. Synthetic noise
// songs at 160 BPM with hand-made plans (no planner needed).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

import 'zaag_plan_checks.dart';

const _sr = 16000;
const _beat = 60 / 160;
const _bar = 4 * _beat;

/// Song regions in bars: intro 0-8, drop 8-24, break 24-32, drop 32-48,
/// breakdown 48-56, drop 56-72, outro 72-80.
const _bars = 80;
const _drops = [(8, 24), (32, 48), (56, 72)];

double _t(num bar) => bar * _bar;

/// Noise music (low-heavy, with a 50 Hz bass line) whose RMS in each bar
/// is [barDb] of that bar.
Float32List _music(double Function(int bar) barDb, {int bars = _bars}) {
  final n = (bars * _bar * _sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(4);
  var lp = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final w = rnd.nextDouble() * 2 - 1;
    lp += 0.2 * (w - lp);
    x[2 * i] = x[2 * i + 1] =
        0.15 * w + 0.4 * lp + 0.3 * math.sin(2 * math.pi * 50 * t);
  }
  // The base signal's RMS, then each bar to its level.
  var ss = 0.0;
  for (final v in x) {
    ss += v * v;
  }
  final baseDb = 10 * math.log(ss / x.length) / math.ln10;
  for (var i = 0; i < n; i++) {
    final b = (i / _sr / _bar).floor().clamp(0, bars - 1);
    final g = math.pow(10, (barDb(b) - baseDb) / 20).toDouble();
    x[2 * i] *= g;
    x[2 * i + 1] *= g;
  }
  return x;
}

/// Drops at -12 dB; the break at [breakDb]; the intro, breakdown and
/// outro at [restDb] (6 dB under the drops: quiet parts that keep the
/// +3 dB lift, with a rest correction that is not at its limit).
Float32List _song({double breakDb = -18, double restDb = -18}) => _music((b) {
  if (_drops.any((d) => b >= d.$1 && b < d.$2)) return -12;
  if (b >= 24 && b < 32) return breakDb;
  return restDb;
});

/// A kick: a 55 Hz body ([body] of it) plus a 1-3 kHz edge.
Float32List _kick({double body = 1, double click = 0.1}) {
  final k = Float32List((0.3 * _sr).round() * 2);
  final rnd = math.Random(9);
  for (var i = 0; i < k.length ~/ 2; i++) {
    final t = i / _sr;
    final b = math.exp(-t * 9) * math.sin(2 * math.pi * 55 * t);
    final edge =
        math.exp(-t * 30) *
        (math.sin(2 * math.pi * 1500 * t) + 0.5 * (rnd.nextDouble() * 2 - 1));
    k[2 * i] = k[2 * i + 1] = body * b + click * edge;
  }
  return k;
}

/// A kick on every beat of the three drops; [bank] picks each hit's bank,
/// [skip] leaves hits out, [gain] sets each hit's gain.
ZaagPlan _plan({
  List<Section> loudBreaks = const [],
  List<({double start, double end, DropOpen kind})> openers = const [],
  List<Section> breakdowns = const [],
  List<FilterRamp> filters = const [],
  List<GainRamp> levels = const [],
  int Function(double t)? bank,
  bool Function(double t)? skip,
  double Function(double t)? gain,
}) {
  final hits = <KickHit>[
    for (final (a, b) in _drops)
      for (var i = a * 4; i < b * 4; i++)
        if (!(skip?.call(i * _beat) ?? false))
          KickHit(
            i * _beat,
            gain?.call(i * _beat) ?? 1,
            _beat,
            0.55,
            bank: bank?.call(i * _beat) ?? 0,
          ),
  ];
  return ZaagPlan(
    hits,
    [for (final (a, b) in _drops) Section(_t(a), _t(b))],
    const [],
    _beat,
    banks: 2,
    barSec: _bar,
    filters: filters,
    levels: levels,
    loudBreaks: loudBreaks,
    openers: openers,
    breakdowns: breakdowns,
  );
}

/// Output RMS (dB) between [a] and [b] seconds.
double _rms(Float32List x, double a, double b) {
  var ss = 0.0;
  var n = 0;
  for (var i = (a * _sr).round(); i < (b * _sr).round(); i++) {
    for (var c = 0; c < 2; c++) {
      ss += x[2 * i + c] * x[2 * i + c];
      n++;
    }
  }
  return 10 * math.log(ss / n + 1e-20) / math.ln10;
}

ZaagOptions _uptempo() => preset('Uptempo')..ending = Ending.natural;

// Measured on the Step 0 commit (3c218e4, the 2.14 mix), Uptempo, [_plan]:
/// The loud break's output RMS (bars 25-31) in `_song(breakDb: -12.5)`.
const _loudBreakDb214 = -10.085;
// ... and in [_song] (the break as quiet as the rest):
/// The breakdown's output RMS (bars 49-55).
const _breakdownDb214 = -13.479;

/// The intro's output RMS (bars 1-7).
const _introDb214 = -13.450;

/// The global rest correction.
const _restCorr214 = 2.459;

/// Renders [song] (in place, returned) with [plan] and plain kicks
/// (bank 1: [kick1] when given).
(RenderStats, Float32List) _render(
  Float32List song,
  ZaagPlan plan, {
  ZaagOptions? o,
  Float32List? kick1,
  bool adapt = true,
}) {
  final k0 = _kick();
  final s = renderZaag(
    song,
    _sr,
    plan,
    (h) => h.bank == 1 && kick1 != null ? kick1 : k0,
    o ?? _uptempo(),
    adaptiveMix: adapt,
  );
  return (s, song);
}

void main() {
  final loudSpan = Section(_t(24), _t(32));

  group('rest lift and correction per break', () {
    test('a loud break gets no lift and is only cut; a quiet breakdown and '
        "the intro keep today's level", () {
      final (s, out) = _render(
        _song(breakDb: -12.5),
        _plan(loudBreaks: [loudSpan]),
      );
      expect(_rms(out, _t(25), _t(31)), lessThan(_loudBreakDb214 - 2));
      expect(s.restSpanCorrDb, hasLength(2));
      expect(s.restSpanCorrDb[0], lessThanOrEqualTo(0));
      expect(_rms(out, _t(49), _t(55)), closeTo(_breakdownDb214, 0.3));
      expect(_rms(out, _t(1), _t(7)), closeTo(_introDb214, 0.2));
    });

    test('the global correction leaves a loud break out', () {
      final (loud, _) = _render(
        _song(breakDb: -12.5),
        _plan(loudBreaks: [loudSpan]),
      );
      final (quiet, out) = _render(_song(), _plan());
      expect(loud.restCorrDb, closeTo(quiet.restCorrDb, 0.1));
      // The song without a loud break comes out as it did.
      expect(quiet.restCorrDb, closeTo(_restCorr214, 0.1));
      expect(_rms(out, _t(25), _t(31)), closeTo(_breakdownDb214, 0.3));
      expect(_rms(out, _t(49), _t(55)), closeTo(_breakdownDb214, 0.3));
      expect(quiet.restSpanCorrDb, hasLength(2));
      for (final c in quiet.restSpanCorrDb) {
        expect(c, lessThanOrEqualTo(quiet.restCorrDb + 1e-9));
        expect(c, closeTo(quiet.restCorrDb, 0.5));
      }
    });

    test('a break about as loud as the drops gets no lift, listed or not', () {
      final (s, out) = _render(_song(breakDb: -12.5), _plan());
      // 0.5 dB under the drops: no lift (today +3 dB).
      expect(_rms(out, _t(25), _t(31)), lessThan(_loudBreakDb214 - 1.5));
      expect(s.restSpanCorrDb, hasLength(2));
    });
  });

  test('a high-pass handed on to the next one does not let the bass back '
      'in', () {
    // A 50 Hz sine; high-pass 200 Hz from 4 s, then 200 -> 1500 Hz from 5 s.
    const secs = 10;
    final x = Float32List(secs * _sr * 2);
    for (var i = 0; i < secs * _sr; i++) {
      x[2 * i] = x[2 * i + 1] = 0.3 * math.sin(2 * math.pi * 50 * i / _sr);
    }
    const plan = ZaagPlan(
      [],
      [],
      [],
      _beat,
      barSec: _bar,
      filters: [
        FilterRamp(4, 5, lowPass: false, fromHz: 200, toHz: 200),
        FilterRamp(5, 6, lowPass: false, fromHz: 200, toHz: 1500),
      ],
    );
    renderZaag(x, _sr, plan, (_) => _kick(), _uptempo());
    // Only the sine goes in, so the output's RMS is its 40-120 Hz.
    final open = _rms(x, 1, 3);
    final junction = _rms(x, 4.97, 5.03);
    expect(junction, lessThan(open - 20), reason: 'open $open');
  });

  test("the fade takes the plan's bars", () {
    const bars = 70;
    for (final fade in [8, 16]) {
      final song = _music((_) => -12, bars: bars);
      final plan = ZaagPlan(
        const [],
        const [],
        const [],
        _beat,
        barSec: _bar,
        fadeBars: fade,
      );
      final s = renderZaag(
        song,
        _sr,
        plan,
        (_) => _kick(),
        _uptempo()..ending = Ending.fade,
      );
      expect(s.frames, song.length ~/ 2);
      final full = _rms(song, _t(bars - 21), _t(bars - 17));
      final at12 = _rms(song, _t(bars - 12.5), _t(bars - 11.5));
      if (fade == 16) {
        // 4 bars into a 16-bar fade: (3/4)^2, -5 dB.
        expect(at12, closeTo(full - 5, 1));
      } else {
        expect(at12, closeTo(full, 0.5));
      }
    }
  });

  group('kick bank sub balance', () {
    int drop2(double t) => t >= _t(32) && t < _t(48) ? 1 : 0;
    for (final adapt in [true, false]) {
      test('a bank with 10 dB less sub is trimmed up (adaptive mix '
          '$adapt)', () {
        final (s, _) = _render(
          _song(),
          _plan(bank: drop2),
          kick1: _kick(body: math.pow(10, -10 / 20).toDouble()),
          adapt: adapt,
        );
        expect(s.bankTrimDb, hasLength(2));
        expect(s.bankTrimDb[0], 0);
        expect(s.bankTrimDb[1], inInclusiveRange(1, 2));
      });
    }

    test('banks that match are left alone', () {
      final (s, _) = _render(
        _song(),
        _plan(bank: drop2),
        kick1: _kick(click: 0.12),
      );
      expect(s.bankTrimDb, [0, 0]);
    });
  });

  test('a drop opening and a breakdown stay out of the kick level', () {
    final (plain, _) = _render(_song(), _plan());
    // Drop 2 opens with a bar of kicks alone (the song at -15 dB) and has a
    // 4-bar half-time breakdown (kicks at 0.9) under a 1200 Hz low-pass.
    bool inBreakdown(double t) => t >= _t(40) - 1e-9 && t < _t(44) - 1e-9;
    final (parts, _) = _render(
      _song(),
      _plan(
        openers: [(start: _t(32), end: _t(33), kind: DropOpen.kickSolo)],
        levels: [
          GainRamp(_t(32), _t(33) - 0.01, -15, -15),
          GainRamp(_t(33) - 0.01, _t(33), -15, 0),
        ],
        breakdowns: [Section(_t(40), _t(44))],
        filters: [
          FilterRamp(_t(40), _t(44), lowPass: true, fromHz: 1200, toHz: 1200),
        ],
        skip: (t) => inBreakdown(t) && (t / _beat).round().isOdd,
        gain: (t) => inBreakdown(t) ? 0.9 : 1,
      ),
    );
    expect(
      parts.kickHitVsMusicK,
      closeTo(plain.kickHitVsMusicK, 0.2),
      reason: 'plain ${plain.kickHitVsMusicK}',
    );
    expect(parts.oldKickVsSongDb, closeTo(plain.oldKickVsSongDb, 0.2));
  });
}
