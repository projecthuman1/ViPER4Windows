// The mix per part of the edit (renderZaag): the level of each break
// between two drops follows how loud it already is, a loud break is never
// lifted, filter hand-offs don't blip, the fade takes the plan's length,
// kick banks with a different sub balance are trimmed, and drop openings
// and breakdowns stay out of the kick level measurements. Synthetic noise
// songs at 160 BPM with hand-made plans (no planner needed).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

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

/// A kick: a [hz] body ([body] of it) plus a 1-3 kHz edge.
Float32List _kick({double body = 1, double click = 0.1, double hz = 55}) {
  final k = Float32List((0.3 * _sr).round() * 2);
  final rnd = math.Random(9);
  for (var i = 0; i < k.length ~/ 2; i++) {
    final t = i / _sr;
    final b = math.exp(-t * 9) * math.sin(2 * math.pi * hz * t);
    final edge =
        math.exp(-t * 30) *
        (math.sin(2 * math.pi * 1500 * t) + 0.5 * (rnd.nextDouble() * 2 - 1));
    k[2 * i] = k[2 * i + 1] = body * b + click * edge;
  }
  return k;
}

/// A kick on every beat of the three drops; [bank] picks each hit's bank,
/// [step] its note, [skip] leaves hits out, [gain] sets each hit's gain.
/// [poolStarts]: see [ZaagPlan.poolStarts].
ZaagPlan _plan({
  List<Section> loudBreaks = const [],
  List<({double start, double end, DropOpen kind})> openers = const [],
  List<Section> breakdowns = const [],
  List<FilterRamp> filters = const [],
  List<GainRamp> levels = const [],
  int Function(double t)? bank,
  int Function(double t)? step,
  bool Function(double t)? skip,
  double Function(double t)? gain,
  List<int> poolStarts = const [],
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
            step: step?.call(i * _beat) ?? 0,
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
    poolStarts: poolStarts,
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
/// (Plus the 2.5 dB the master plays hotter since the kicks are driven.)
const _loudBreakDb214 = -10.085 + 2.5;
// Measured with the kick level by ear moving the kicks by up to 3 dB
// (50370b8), Uptempo, [_plan], in [_song] (the break as quiet as the rest):
/// The breakdown's output RMS (bars 49-55).
const _breakdownDb = -13.077 + 3.28; // (the hotter master)

/// The intro's output RMS (bars 1-7).
const _introDb = -13.048 + 3.28; // (the hotter master)

/// The global rest correction (re-measured with the recalibrated Uptempo
/// reference of the steady-tail pools, and again with the driven kicks).
const _restCorr = 1.649;

/// Renders [song] (in place, returned) with [plan] and plain kicks
/// (bank 1: [kick1] when given; [kickFor] instead when given).
(RenderStats, Float32List) _render(
  Float32List song,
  ZaagPlan plan, {
  ZaagOptions? o,
  Float32List? kick1,
  Float32List Function(KickHit h)? kickFor,
  bool adapt = true,
}) {
  final k0 = _kick();
  final s = renderZaag(
    song,
    _sr,
    plan,
    kickFor ?? ((h) => h.bank == 1 && kick1 != null ? kick1 : k0),
    o ?? _uptempo(),
    adaptiveMix: adapt,
  );
  return (s, song);
}

void main() {
  final loudSpan = Section(_t(24), _t(32));

  group('rest lift and correction per break', () {
    test('a loud break gets no lift and sits 1.5 LU under the other breaks; '
        'a quiet breakdown and the intro keep their level', () {
      final (s, out) = _render(
        _song(breakDb: -12.5),
        _plan(loudBreaks: [loudSpan]),
      );
      final loud = _rms(out, _t(25), _t(31));
      expect(loud, lessThan(_loudBreakDb214 - 2));
      // The same music as the breakdown (noise), so RMS follows loudness:
      // 1.5 LU under it, give or take the 0.75 LU it is left alone in.
      final breakdown = _rms(out, _t(49), _t(55));
      expect(loud, inInclusiveRange(breakdown - 2.5, breakdown - 0.5));
      expect(s.restSpanCorrDb, hasLength(2));
      expect(s.restSpanCorrDb[0], lessThanOrEqualTo(0));
      expect(_rms(out, _t(49), _t(55)), closeTo(_breakdownDb, 0.3));
      expect(_rms(out, _t(1), _t(7)), closeTo(_introDb, 0.2));
    });

    test('the global correction leaves a loud break out', () {
      final (loud, _) = _render(
        _song(breakDb: -12.5),
        _plan(loudBreaks: [loudSpan]),
      );
      final (quiet, out) = _render(_song(), _plan());
      expect(loud.restCorrDb, closeTo(quiet.restCorrDb, 0.1));
      // The song without a loud break comes out as it did.
      expect(quiet.restCorrDb, closeTo(_restCorr, 0.1));
      expect(_rms(out, _t(25), _t(31)), closeTo(_breakdownDb, 0.3));
      expect(_rms(out, _t(49), _t(55)), closeTo(_breakdownDb, 0.3));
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
      // Not raised with the other parts: the drop after it stays 1.5 LU
      // over it.
      expect(s.restSpanCorrDb[0], lessThan(s.restCorrDb - 1));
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
      test('a bank with 10 dB less sub gets its sub raised (adaptive mix '
          '$adapt)', () {
        final (s, out) = _render(
          _song(),
          _plan(bank: drop2),
          kick1: _kick(body: math.pow(10, -10 / 20).toDouble()),
          adapt: adapt,
        );
        expect(s.bankTrimDb, hasLength(2));
        expect(s.bankTrimDb[0], 0);
        expect(s.bankTrimDb[1], closeTo(kBankSubMaxDb, 0.01));
        // Drop 2's low end ends up at most about 6 dB under drop 1's.
        final low = _lowBand(out);
        final gap =
            _rmsMono(low, _t(12), _t(20)) - _rmsMono(low, _t(36), _t(44));
        expect(gap, lessThan(6.5));
      });
    }

    test('a bank 3 dB thinner gets about 3 dB of sub', () {
      final (s, _) = _render(
        _song(),
        _plan(bank: drop2),
        kick1: _kick(body: math.pow(10, -3 / 20).toDouble()),
      );
      expect(s.bankTrimDb[1], inInclusiveRange(2, 4));
    });

    test('subShelf raises the 40-120 Hz band by about the asked dB', () {
      final k = Float32List(_sr);
      for (var i = 0; i < k.length ~/ 2; i++) {
        final v =
            0.5 * math.sin(2 * math.pi * 60 * i / _sr) +
            0.2 * math.sin(2 * math.pi * 2000 * i / _sr);
        k[2 * i] = v;
        k[2 * i + 1] = v;
      }
      final out = subShelf(k, _sr, 4);
      expect(
        _rmsMono(_lowBand(out), 0.02, 0.15) - _rmsMono(_lowBand(k), 0.02, 0.15),
        closeTo(4, 0.6),
      );
    });

    test('banks that match are left alone', () {
      final (s, _) = _render(
        _song(),
        _plan(bank: drop2),
        kick1: _kick(click: 0.12),
      );
      expect(s.bankTrimDb, [0, 0]);
    });

    test('banks are compared only within their pool: a part switched to '
        'another kind of kick gets no trim', () {
      // Bank 0: the main pool, a thin kick alone in it. Banks 1 and 2:
      // another kick kind's pool (drops 2 and 3), bank 2 10 dB thinner.
      final thin = _kick(body: math.pow(10, -10 / 20).toDouble());
      final full = _kick();
      int bank(double t) => t < _t(32) ? 0 : (t < _t(48) ? 1 : 2);
      final (s, _) = _render(
        _song(),
        _plan(bank: bank, poolStarts: const [1]),
        kickFor: (h) => h.bank == 1 ? full : thin,
      );
      expect(s.bankTrimDb, hasLength(3));
      expect(s.bankTrimDb[0], 0);
      expect(s.bankTrimDb[1], 0);
      expect(s.bankTrimDb[2], closeTo(kBankSubMaxDb, 0.01));
      // A thinner kick of another kind is left as it is.
      final (alone, _) = _render(
        _song(),
        _plan(bank: drop2, poolStarts: const [1]),
        kick1: thin,
      );
      expect(alone.bankTrimDb, [0, 0]);
    });

    test('banks with the same kick on different notes are not trimmed', () {
      // The tail follows the bar's note: 37 Hz on step 0 (the band passes
      // it about 6 dB weaker), 55 Hz seven steps up. Drop 2 (bank 1) plays
      // step 7, drops 1 and 3 (bank 0) step 0.
      final byStep = <int, Float32List>{};
      Float32List kickFor(KickHit h) => byStep.putIfAbsent(
        h.step,
        () => _kick(hz: 37 * math.pow(2, h.step / 12).toDouble()),
      );
      final (s, _) = _render(
        _song(),
        _plan(bank: drop2, step: (t) => drop2(t) * 7),
        kickFor: kickFor,
      );
      expect(s.bankTrimDb, [0, 0]);
    });

    test('kicks on either side of the note play it in one octave, so none '
        'reads as thin', () {
      // A C song: bank 0 an F kick, bank 1 a G kick, the same otherwise. On
      // C1 the band would read one about 10 dB weaker than on C2.
      final made = <String, Float32List>{};
      Float32List kickFor(KickHit h) {
        final pc = h.bank == 0 ? 5 : 7;
        final s = kickSemis(
          kickPc: pc,
          notePc: h.step % 12,
          pitchShift: 0,
          h: h,
        );
        return made.putIfAbsent(
          '$pc $s',
          () => _kick(hz: 32.703 * math.pow(2, (pc + s) / 12).toDouble()),
        );
      }

      double note(int pc) =>
          pc +
          kickSemis(
            kickPc: pc,
            notePc: 0,
            pitchShift: 0,
            h: const KickHit(0, 1, 1, 0),
          );
      expect(note(5), 12); // C2
      expect(note(7), 12); // C2
      final (s, _) = _render(_song(), _plan(bank: drop2), kickFor: kickFor);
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

  // Rechnung at 1:39 had a "drop" that hit less than the break before it.
  // A song with one long loud stretch, planned and rendered by every
  // style: after each break, the drop's low end clearly beats the break's
  // and stays with drop 1's.
  test('the 1:39 class: every drop after a break hits harder in the low end '
      'than the break, and about as hard as drop 1', () {
    // Intro 0-8 and outro 48-56 quiet; a 10-block loud plateau from bar
    // 8 with one block 3 score units (1.5 dB) quieter at plateau block 7.
    const n = 56;
    double barDb(int b) =>
        b < 8 || b >= 48 ? -24 : (b >= 36 && b < 40 ? -13.5 : -12);
    final bars = [for (var b = 0; b < n; b++) barDb(b)];
    final beats = [for (var i = 0; i < n * 4 + 1; i++) i * _beat];
    final a = Analysis(
      bpm: 160,
      beats: beats,
      downbeat: 0,
      key: const SongKey(4, true, 0.8),
      barDb: bars,
      barLowDb: bars,
      duration: beats.last,
    );
    final song = _music(barDb, bars: n);
    final kick = _kick();
    final fails = <String>[];
    var drops = 0;
    for (final p in zaagPresets) {
      for (var take = 0; take <= 3; take++) {
        final o = preset(
          p.name,
          randomize: take == 0 ? Randomize.off : Randomize.some,
        );
        final plan = planKicks(
          a,
          tempoPlanFor(a.bpm, o).kickRatio,
          o,
          mix: o.switchUp ? switchUpStyles(o, take) : const [],
          take: take,
          styleLib: presetLibrary(),
        );
        final out = Float32List.fromList(song);
        renderZaag(out, _sr, plan, (_) => kick, o);
        final low = _lowBand(out);
        final secs = [...plan.kickSections]
          ..sort((x, y) => x.start.compareTo(y.start));
        // 8 bars after a drop's opening (or its start).
        double dropLow(Section s) {
          var from = s.start;
          for (final op in plan.openers) {
            if ((op.start - s.start).abs() < 1e-3) from = op.end;
          }
          return _rmsMono(low, from, math.min(s.end, from + 8 * _bar));
        }

        if (secs.isEmpty) continue;
        final first = dropLow(secs.first);
        for (var si = 1; si < secs.length; si++) {
          final gap = secs[si].start - secs[si - 1].end;
          if (gap < _bar) continue; // no break
          drops++;
          final b0 = secs[si - 1].end;
          final brk = _rmsMono(low, b0, b0 + gap / 2);
          final d = dropLow(secs[si]);
          final at =
              '${p.name} take $take drop at '
              '${secs[si].start.toStringAsFixed(1)} s: low ${d.toStringAsFixed(1)}'
              ' dB, break ${brk.toStringAsFixed(1)}, drop 1 '
              '${first.toStringAsFixed(1)}';
          if (d < brk + 2 || (d - first).abs() > 3) fails.add(at);
        }
      }
    }
    expect(drops, greaterThanOrEqualTo(zaagPresets.length * 4));
    expect(fails, isEmpty, reason: fails.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 5)));
}

/// The 40-120 Hz band of [x]'s mid (two 2nd-order Butterworth high-passes
/// at 40 Hz and two low-passes at 120 Hz), mono.
Float64List _lowBand(Float32List x) {
  final n = x.length ~/ 2;
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    y[i] = 0.5 * (x[2 * i] + x[2 * i + 1]);
  }
  void biquad(bool high, double hz) {
    final w = 2 * math.pi * hz / _sr;
    final al = math.sin(w) / (2 * math.sqrt1_2);
    final c = math.cos(w);
    final b0 = high ? (1 + c) / 2 : (1 - c) / 2;
    final b1 = high ? -(1 + c) : 1 - c;
    final a0 = 1 + al, a1 = -2 * c, a2 = 1 - al;
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < n; i++) {
      final v = y[i];
      final o = (b0 * v + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2) / a0;
      x2 = x1;
      x1 = v;
      y2 = y1;
      y1 = o;
      y[i] = o;
    }
  }

  biquad(true, 40);
  biquad(true, 40);
  biquad(false, 120);
  biquad(false, 120);
  return y;
}

/// RMS (dB) of the mono [y] between [a] and [b] seconds.
double _rmsMono(Float64List y, double a, double b) {
  var ss = 0.0;
  final i0 = (a * _sr).round().clamp(0, y.length);
  final i1 = (b * _sr).round().clamp(i0, y.length);
  for (var i = i0; i < i1; i++) {
    ss += y[i] * y[i];
  }
  return 10 * math.log(ss / math.max(1, i1 - i0) + 1e-20) / math.ln10;
}
