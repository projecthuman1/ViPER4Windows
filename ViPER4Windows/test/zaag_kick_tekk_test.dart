// The tekk kick (P4.3): a kick of its own for Hardtekk and Tekk bounce. In
// tune, short, no slide after the hit, mono low end, a body where the zaag
// kick has a hole; every other style as it was, and the zaag only an accent.

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_p4.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_golden_test.dart' show goldenSongs;

const _sr = 44100;

/// D1 to C#2: where a kick plays.
final _notes = [for (var i = 0; i < 12; i++) 36.708 * pow(2, i / 12)];

Float32List _tekk(
  double hz, {
  String style = kTekkStyle,
  double bpm = 160,
  int bank = 0,
  int take = 0,
  int stepUp = 0,
  int rev = kP43Rev,
}) => strikeV3(
  style,
  hz: hz,
  beat: 60 / bpm,
  bank: bank,
  rev: rev,
  finish: KickFinish.studio,
  take: take,
  stepUp: stepUp,
);

List<double> _part(Float32List x, {bool side = false}) => [
  for (var i = 0; i < x.length; i += 2)
    (x[i] + (side ? -x[i + 1] : x[i + 1])) / 2,
];

/// [x] through two two-pole sections, a low-pass or a high-pass.
List<double> _pass(List<double> x, double hz, {bool high = false}) {
  final w = 2 * pi * hz / _sr, c = cos(w), al = sin(w) / (2 * sqrt1_2);
  final b1 = high ? -(1 + c) : 1 - c, b0 = b1.abs() / 2, a0 = 1 + al;
  var y = x;
  for (var k = 0; k < 2; k++) {
    var z1 = 0.0, z2 = 0.0;
    y = [
      for (final v in y)
        () {
          final o = b0 / a0 * v + z1;
          z1 = b1 / a0 * v + 2 * c / a0 * o + z2;
          z2 = b0 / a0 * v - (1 - al) / a0 * o;
          return o;
        }(),
    ];
  }
  return y;
}

List<double> _band(List<double> x, double lo, double hi) =>
    _pass(_pass(x, lo, high: true), hi);

double _db(double v) => 20 * log(max(v, 1e-9)) / ln10;

/// The level of [x] from [a] to [b] seconds, dB.
double _level(List<double> x, double a, double b) {
  final i = (a * _sr).round(), j = min(x.length, (b * _sr).round());
  var s = 0.0;
  for (var k = i; k < j; k++) {
    s += x[k] * x[k];
  }
  return _db(sqrt(s / (j - i)));
}

/// How far [x] is off [hz] from [a] to [b] seconds, cents: how its
/// fundamental turns against that note.
double _cents(List<double> x, double hz, double a, double b) {
  final turns = max(2, ((b - a) * hz / 2).floor());
  final n = (turns / hz * _sr).round();
  double phase(int at) {
    var c = 0.0, s = 0.0;
    for (var i = 0; i < n; i++) {
      final p = 2 * pi * hz * (at + i) / _sr;
      c += x[at + i] * cos(p);
      s += x[at + i] * sin(p);
    }
    return atan2(c, s);
  }

  final i = (a * _sr).round(), j = (b * _sr).round() - n;
  var d = phase(j) - phase(i);
  d -= 2 * pi * (d / (2 * pi)).round();
  return 1200 * d / (2 * pi) / ((j - i) / _sr) / hz / ln2;
}

/// How alike each turn of the note is to the next one, from [from] seconds
/// on: the least of them (1: the same). A pitch that slides fails it.
double _repeats(List<double> x, double hz, {double from = 0.025}) {
  final low = _pass(x, 400), p = (_sr / hz).round();
  var least = 1.0;
  for (
    var a = (from * _sr).round();
    a + 2 * p < low.length - 0.01 * _sr;
    a += p ~/ 4
  ) {
    var xy = 0.0, xx = 0.0, yy = 0.0;
    for (var i = a; i < a + p; i++) {
      xy += low[i] * low[i + p];
      xx += low[i] * low[i];
      yy += low[i + p] * low[i + p];
    }
    least = min(least, xy / sqrt(xx * yy + 1e-12));
  }
  return least;
}

void main() {
  group('the kick', () {
    test('the same every time, whole and at its level', () {
      for (final style in const [kTekkStyle, kTekkBounceStyle]) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _tekk(49, style: style, bank: bank);
          expect(x, _tekk(49, style: style, bank: bank));
          expect(x.every((v) => v.isFinite), isTrue);
          expect(x.fold(0.0, (m, v) => max(m, v.abs())), closeTo(0.89, 1e-3));
          expect(x[0].abs() + x[1].abs(), lessThan(0.05));
        }
      }
      // Three characters, and each style leads with another one.
      expect(_tekk(49), isNot(_tekk(49, bank: 1)));
      expect(_tekk(49), isNot(_tekk(49, bank: 2)));
      expect(
        tekkShape(kTekkStyle, 0),
        isNot(same(tekkShape(kTekkBounceStyle, 0))),
      );
      expect(
        () => strikeTekk(hz: double.nan, sec: 0.2),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('takes differ a little, never in their note or their weight', () {
      final was = _part(_tekk(49));
      for (var take = 1; take < kKickTakes; take++) {
        final x = _part(_tekk(49, take: take));
        expect(x, isNot(was));
        expect(_level(x, 0, 0.2), closeTo(_level(was, 0, 0.2), 0.7));
        expect(_cents(_pass(x, 90), 49, 0.14, 0.24).abs(), lessThan(8));
      }
    });

    test('in tune on every note, and nothing slides after the hit', () {
      for (final hz in _notes) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _part(_tekk(hz, bank: bank));
          final why = '${hz.toStringAsFixed(1)} Hz, bank $bank';
          expect(
            _cents(_pass(x, 1.5 * hz), hz, 0.13, 0.24).abs(),
            lessThan(10),
            reason: why,
          );
          expect(_repeats(x, hz), greaterThan(0.65), reason: why);
        }
      }
      // (What the test would say of a drop that takes a tenth of a second.)
      var ph = 0.0;
      final slide = [
        for (var i = 0; i < _sr ~/ 4; i++)
          sin(ph += 2 * pi * 49 * (1 + 3 * exp(-i / _sr / 0.035)) / _sr),
      ];
      expect(_repeats(slide, 49), lessThan(0.3));
    });

    test('short, with air after it from 150 to 180 BPM', () {
      for (final style in const [kTekkStyle, kTekkBounceStyle]) {
        for (final bpm in [150.0, 160.0, 180.0]) {
          final beat = 60 / bpm;
          final sec = _tekk(49, style: style, bpm: bpm).length / 2 / _sr;
          expect(sec, inInclusiveRange(0.2, 0.32));
          expect(beat - sec, greaterThan(0.2 * beat));
        }
      }
    });

    test('its low end is mono, and there from the hit', () {
      for (final hz in [36.7, 49.0, 65.4]) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _tekk(hz, bank: bank), p4 = _tekk(hz, rev: kP42Rev);
          final mid = _band(_part(x), 30, 120);
          final side = _band(_part(x, side: true), 30, 120);
          expect(
            _level(side, 0, 0.2),
            lessThan(_level(mid, 0, 0.2) - 25),
            reason: '$hz $bank',
          );
          final was = _band(_part(p4), 30, 120);
          expect(
            _level(mid, 0, 0.02),
            greaterThan(_level(was, 0, 0.02) - 1.5),
            reason: '$hz $bank',
          );
          expect(_level(mid, 0, 0.2), greaterThan(_level(was, 0, 0.2)));
        }
      }
    });

    test('a tekk kick and not the zaag one: a body, less growl, the top '
        'loudest at the hit', () {
      for (final hz in [41.2, 49.0, 55.0]) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _part(_tekk(hz, bank: bank));
          final z = _part(_tekk(hz, bank: bank, rev: kP42Rev));
          final why = '$hz Hz, bank $bank';
          // Against the whole kick.
          double at(List<double> v, double lo, double hi, double a, double b) =>
              _level(_band(v, lo, hi), a, b) - _level(v, 0, 0.2);
          expect(
            at(x, 65, 250, 0.02, 0.06),
            greaterThan(at(z, 65, 250, 0.02, 0.06) + 4),
            reason: why,
          );
          expect(
            at(x, 1000, 8000, 0.06, 0.12),
            lessThan(at(z, 1000, 8000, 0.06, 0.12) - (bank == 2 ? 2 : 5)),
            reason: why,
          );
          expect(
            at(x, 4000, 16000, 0.12, 0.2),
            lessThan(at(z, 4000, 16000, 0.12, 0.2) - 5),
            reason: why,
          );
          expect(
            at(x, 1000, 8000, 0, 0.012),
            greaterThan(at(x, 1000, 8000, 0.06, 0.12) + 2),
            reason: why,
          );
          // As loud as it at the same peak.
          expect(_level(x, 0, 0.05), greaterThan(_level(z, 0, 0.05)));
        }
      }
    });

    test('stepped up: harder, with all of its sub', () {
      for (final hz in [41.2, 55.0]) {
        final x = [for (var u = 0; u < 3; u++) _part(_tekk(hz, stepUp: u))];
        double top(List<double> v) => _level(_band(v, 1000, 8000), 0.02, 0.2);
        double sub(List<double> v) => _level(_band(v, 30, 120), 0, 0.2);
        expect(top(x[1]), greaterThan(top(x[0]) + 0.7));
        expect(top(x[2]), greaterThan(top(x[1]) + 0.7));
        expect(sub(x[1]), greaterThan(sub(x[0]) - 0.5));
        expect(sub(x[2]), greaterThan(sub(x[0]) - 0.5));
      }
    });

    test('held: struck once, then one steady note', () {
      for (final hz in [36.7, 49.0, 65.4]) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _part(
            holdV3(
              kTekkStyle,
              hz: hz,
              beat: 0.375,
              frames: 2 * _sr,
              rev: kP43Rev,
              bank: bank,
            )!,
          );
          final why = '$hz Hz, bank $bank';
          final levels = [
            for (var t = 0.2; t < 1.9; t += 0.1) _level(x, t, t + 4 / hz),
          ];
          expect(
            levels.reduce(max) - levels.reduce(min),
            lessThan(0.6),
            reason: why,
          );
          expect(_repeats(x, hz), greaterThan(0.65), reason: why);
          expect(_repeats(x, hz, from: 0.3), greaterThan(0.97), reason: why);
          expect(
            _cents(_pass(x, 1.5 * hz), hz, 0.3, 1.9).abs(),
            lessThan(2),
            reason: why,
          );
        }
      }
    });
  });

  group('the engine', () {
    test('P4.3 is the recommended one, P4.2 stays a choice', () {
      expect(KickEngine.p43.rev, kP43Rev);
      expect(KickEngine.p43.third, isTrue);
      expect(KickEngine.named('p43'), KickEngine.p43);
      expect(KickEngine.auto.forStyle(kTekkStyle), KickEngine.p43);
      expect(
        KickEngine.auto.forStyle(kTekkStyle, KickSound3.gated),
        KickEngine.v35,
      );
      // The way back: the kick of before, from the zaag patch.
      expect(KickEngine.p42.forStyle(kTekkStyle), KickEngine.p42);
      expect(
        _tekk(49, rev: KickEngine.p42.rev),
        strikeP4(
          hz: 49,
          beat: 0.375,
          sec: 0.375 * styleVoice(kTekkStyle).ring,
          shape: P4Shape.of(styleVoice(kTekkStyle).settings()),
        ),
      );
      expect(_tekk(49), isNot(_tekk(49, rev: kP42Rev)));
    });

    test('every other style plays exactly P4.2\'s kick, struck and held', () {
      for (final v in styleVoices) {
        final beat = 60 / v.bpm;
        for (var bank = 0; bank < 3; bank++) {
          Float32List hit(int rev) => strikeV3(
            v.name,
            hz: 46.25,
            beat: beat,
            bank: bank,
            rev: rev,
            finish: KickFinish.studio,
            take: bank + 1,
            stepUp: bank,
          );
          Float32List hold(int rev) => holdV3(
            v.name,
            hz: 46.25,
            beat: beat,
            frames: 9000,
            rev: rev,
            bank: bank,
          )!;
          final same = !isTekkStyle(v.name);
          expect(
            hit(kP43Rev),
            same ? hit(kP42Rev) : isNot(hit(kP42Rev)),
            reason: '${v.name}, bank $bank',
          );
          expect(
            hold(kP43Rev),
            same ? hold(kP42Rev) : isNot(hold(kP42Rev)),
            reason: '${v.name} held, bank $bank',
          );
        }
      }
    });

    test('the other kick sounds are as they were, in the tekk styles too', () {
      for (final sound in KickSound3.values.skip(1)) {
        Float32List hit(int rev) =>
            strikeV3(kTekkStyle, hz: 49, beat: 0.375, sound: sound, rev: rev);
        expect(hit(kP43Rev), hit(kP42Rev), reason: sound.name);
        expect(
          holdV3(
            kTekkStyle,
            hz: 49,
            beat: 0.375,
            frames: 9000,
            sound: sound,
            rev: kP43Rev,
          ),
          isNull,
        );
      }
    });

    test('the kick type set to tekk plays it in other styles', () {
      ZaagOptions of(String style, [KickKind? kind]) {
        final o = ZaagOptions();
        presetNamed(style)!.apply(o);
        if (kind != null) o.kicks = kind;
        return o;
      }

      String voice(ZaagOptions o, [KickEngine e = KickEngine.auto]) =>
          kickVoiceOf(o, e, KickSound3.style);
      expect(voice(of('Uptempo', KickKind.tekk)), kTekkStyle);
      // (Not with an older engine or another kick sound.)
      expect(voice(of('Uptempo', KickKind.tekk), KickEngine.p42), 'Uptempo');
      expect(
        kickVoiceOf(
          of('Uptempo', KickKind.tekk),
          KickEngine.p43,
          KickSound3.piep,
        ),
        'Uptempo',
      );
      // Every style as it comes keeps its own.
      for (final p in zaagPresets) {
        expect(voice(of(p.name)), p.name);
      }
    });
  });

  group('the zaag is only an accent', () {
    ZaagOptions options(String style, HighZaag high) {
      final o = ZaagOptions();
      presetNamed(style)!.apply(o);
      return o
        ..randomize = Randomize.some
        ..kickFinish = KickFinish.studio
        ..dropMoves = DropMoves.on
        ..stepUp = StepUp.beforeDrops
        ..landing = Landing.home
        ..shortKicks = ShortKicks.tight
        ..highZaag = high
        ..kickChops = KickChops.some;
    }

    ZaagPlan plan(String song, String style, int take, HighZaag high) {
      final a = goldenSongs[song]!, o = options(style, high);
      return planKicks(
        a,
        tempoPlanFor(a.bpm, o).kickRatio,
        o,
        take: take,
        styleLib: presetLibrary(),
      );
    }

    bool sings(KickHit h) => h.hold != null && h.hold!.high != HighTone.none;

    test('in the last bars of a phrase, a few percent of the kicks\' time; '
        'the rhythm stays as it was', () {
      for (final style in const [kTekkStyle, kTekkBounceStyle]) {
        var zaag = 0.0, all = 0.0, was = 0.0;
        for (final song in goldenSongs.keys) {
          final a = goldenSongs[song]!;
          for (var take = 1; take <= 4; take++) {
            final now = plan(song, style, take, HighZaag.auto);
            final lots = plan(song, style, take, HighZaag.lots);
            // (But for the high note alone over a resting beat.)
            List<(int, int, double)> beat(ZaagPlan p) => [
              for (final h in p.hits)
                if (h.hp != kToneHp)
                  ((h.t * 1e5).round(), (h.maxLen * 1e5).round(), h.gain),
            ];
            expect(beat(now), beat(lots), reason: '$song, $style, take $take');
            for (final h in now.hits) {
              all += min(h.maxLen, 4);
              if (!sings(h)) continue;
              zaag += h.maxLen;
              final s = now.kickSections.lastWhere((s) => s.start < h.t + 0.01);
              final bar = ((h.t - s.start) / a.beatSec / 4 + 1e-3).floor();
              expect(bar % 8, greaterThanOrEqualTo(6), reason: '$song ${h.t}');
              // (Every sixteen bars, or in the drop's last eight.)
              final bars = ((s.end - s.start) / a.beatSec / 4).round();
              expect(
                bar % 16 >= 14 || bar + 8 >= bars,
                isTrue,
                reason: '$song ${h.t}, bar $bar of $bars',
              );
            }
            for (final h in lots.hits.where(sings)) {
              was += h.maxLen;
            }
          }
        }
        printOnFailure('$style: ${zaag / all}');
        expect(zaag / all, inInclusiveRange(0.03, 0.12), reason: style);
        expect(zaag, lessThan(0.65 * was), reason: style);
      }
    });

    test('by the style: a lot in every other one, and a choice wins', () {
      for (final p in zaagPresets) {
        expect(
          options(p.name, HighZaag.auto).highNotes,
          isTekkStyle(p.name) ? HighZaag.ends : HighZaag.lots,
          reason: p.name,
        );
      }
      for (final v in HighZaag.values.skip(1)) {
        expect(options(kTekkStyle, v).highNotes, v);
      }
      // With the kick of before, the long kicks of before.
      expect(
        (options(
          kTekkStyle,
          HighZaag.auto,
        )..kickEngine = KickEngine.p42).highNotes,
        HighZaag.lots,
      );
      expect(
        (options(
          kTekkStyle,
          HighZaag.auto,
        )..kickSource = KickSource.recorded).highNotes,
        HighZaag.lots,
      );
      expect(AutoLong.of(options(kTekkStyle, HighZaag.auto)), AutoLong.drops);
      // (Its long kicks may stand further over the song, whatever sings.)
      for (final p in zaagPresets) {
        final o = options(p.name, HighZaag.off);
        expect(o.playsTekk(o), isTekkStyle(p.name), reason: p.name);
        o.kickEngine = KickEngine.p42;
        expect(o.playsTekk(o), isFalse, reason: p.name);
      }
    });

    test('saved: an A lot from before the choice goes by the style', () {
      const lots = {'highZaag': 'lots'};
      expect(withHighNotes(lots, current: false)['highZaag'], 'auto');
      expect(withHighNotes(lots, current: true)['highZaag'], 'lots');
      expect(withHighNotes(const {}, current: false), isEmpty);
      for (final v in const ['off', 'some']) {
        expect(withHighNotes({'highZaag': v}, current: false)['highZaag'], v);
      }
      final old = {
        'name': 'Mine',
        'percV': kPercVersion,
        'options': (options(kTekkStyle, HighZaag.lots)).toJson(),
      };
      expect(UserStyle.fromJson(old)!.zaagOptions.highZaag, HighZaag.auto);
      final now = UserStyle.fromJson({...old, 'highV': kHighVersion})!;
      expect(now.zaagOptions.highZaag, HighZaag.lots);
      expect(UserStyle.fromJson(now.toJson())!.options, now.options);
      // (An edit keeps what it was made with.)
      expect(ZaagOptions.fromJson(lots).highZaag, HighZaag.lots);
    });
  });
}
