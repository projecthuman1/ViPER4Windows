// The tekk beat (P4.3): one kick beat of Hardtekk and Tekk bounce in one
// sound, the kick on the beat and its bass on the half beat, and the groove
// of four bars they play it in: no air inside a drop, one note a bar, the
// high zaag only an accent; every other style as it was.

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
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
  group('the beat', () {
    test('the same every time, whole and at its level', () {
      for (final style in const [kTekkStyle, kTekkBounceStyle]) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _tekk(49, style: style, bank: bank);
          final why = '$style, bank $bank';
          expect(
            x,
            _tekk(49, style: style, bank: bank),
            reason: why,
          );
          expect(x.every((v) => v.isFinite), isTrue, reason: why);
          expect(x.fold(0.0, (m, v) => max(m, v.abs())), closeTo(0.89, 1e-3));
          // (No step at either end.)
          expect(x[0].abs() + x[1].abs(), lessThan(0.05), reason: why);
          expect(x[x.length - 2].abs(), lessThan(0.05), reason: why);
        }
      }
      // Three characters, and each style leads with another one.
      expect(_tekk(49), isNot(_tekk(49, bank: 1)));
      expect(_tekk(49), isNot(_tekk(49, bank: 2)));
      expect(tekkTone(kTekkStyle, 0), isNot(tekkTone(kTekkBounceStyle, 0)));
      // Hits that are not quite alike, and harder ones.
      expect(_tekk(49, take: 1), isNot(_tekk(49)));
      expect(_tekk(49, stepUp: 1), isNot(_tekk(49)));
      expect(
        () => strikeTekkBeat(hz: double.nan, beat: 0.4, sec: 0.4),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('full level through both halves of the beat, at every tempo', () {
      for (final bpm in [140.0, 155.0, 170.0, 200.0]) {
        final beat = 60 / bpm;
        for (final hz in _notes) {
          final x = _part(_tekk(hz, bpm: bpm));
          final whole = _level(x, 0, beat);
          for (var i = 0; i < 6; i++) {
            expect(
              _level(x, i * beat / 6, (i + 1) * beat / 6),
              greaterThan(whole - 6),
              reason: '$bpm BPM, $hz Hz, sixth $i',
            );
          }
        }
      }
    });

    test('a loud knock first, then a dark square bass', () {
      for (final hz in _notes) {
        final x = _part(_tekk(hz, bpm: 155));
        const half = 60 / 155 / 2;
        double at(double lo, double hi, double a, double b) =>
            _level(_band(x, lo, hi), a, b);
        final why = '$hz Hz';
        // The knock stands over its low tone at first, and then under it.
        expect(
          at(900, 1500, 0.01, 0.04),
          greaterThan(at(30, 120, 0.01, 0.04) - 1),
          reason: why,
        );
        expect(
          at(900, 1500, 0.12, 0.18),
          lessThan(at(30, 120, 0.12, 0.18) - 8),
          reason: why,
        );
        // Hardly anything between the two.
        expect(
          at(300, 600, 0.01, 0.15),
          lessThan(at(900, 1500, 0.01, 0.15) - 8),
          reason: why,
        );
        // The bass: its edges ring at first, soon there is only the note.
        final bass = at(30, 200, half + 0.1, 2 * half);
        expect(
          at(350, 700, half + 0.01, half + 0.05),
          greaterThan(at(350, 700, half + 0.1, 2 * half) + 6),
          reason: why,
        );
        expect(
          at(700, 8000, half + 0.1, 2 * half),
          lessThan(bass - 25),
          reason: why,
        );
      }
    });

    test('with the bass early it starts there, at full level', () {
      const beat = 0.387;
      for (final hz in const [36.7, 43.65, 55.0]) {
        final x = _part(
          strikeTekkBeat(
            hz: hz,
            beat: beat,
            sec: beat / 2,
            bassAt: kTekkEarly * beat,
          ),
        );
        const at = kTekkEarly * beat;
        final knock = _band(x, 900, 5000), low = _pass(x, 200);
        expect(_level(knock, 0, at), greaterThan(-14), reason: '$hz');
        expect(
          _level(knock, at + 0.03, beat / 2),
          lessThan(_level(knock, 0, at) - 12),
          reason: '$hz',
        );
        expect(_level(low, at + 0.03, beat / 2), greaterThan(-6.5));
      }
      expect(
        () => strikeTekkBeat(hz: 49, beat: 0.4, sec: 0.4, bassAt: 0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('its low end is mono', () {
      for (final hz in [36.7, 49.0, 65.4]) {
        for (var bank = 0; bank < 3; bank++) {
          final x = _tekk(hz, bank: bank);
          expect(
            _level(_band(_part(x, side: true), 30, 120), 0, 0.3),
            lessThan(_level(_band(_part(x), 30, 120), 0, 0.3) - 20),
            reason: '$hz $bank',
          );
        }
      }
    });

    test('any octave is played on the same low note', () {
      for (final hz in _notes) {
        final low = tekkLowHz(hz);
        expect(low, inInclusiveRange(34, 68));
        for (final k in [0.25, 0.5, 2.0, 4.0]) {
          expect(tekkLowHz(hz * k), closeTo(low, 1e-9));
        }
      }
      expect(_tekk(98), _tekk(49));
    });

    test('held: struck once, then one steady note', () {
      for (final hz in [36.7, 49.0, 65.4]) {
        final x = _part(
          holdV3(
            kTekkStyle,
            hz: hz,
            beat: 0.375,
            frames: 2 * _sr,
            rev: kP43Rev,
          )!,
        );
        expect(x.length, 2 * _sr);
        final levels = [
          for (var t = 0.3; t < 1.8; t += 0.1) _level(x, t, t + 0.1),
        ];
        expect(
          levels.reduce(max) - levels.reduce(min),
          lessThan(2.5),
          reason: '$hz Hz',
        );
        expect(_repeats(x, tekkLowHz(hz), from: 0.3), greaterThan(0.9));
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

    test('one every sixteen bars, a few percent of the kicks\' time', () {
      for (final style in const [kTekkStyle, kTekkBounceStyle]) {
        var zaag = 0.0, all = 0.0;
        for (final song in goldenSongs.keys) {
          for (var take = 1; take <= 4; take++) {
            final p = plan(song, style, take, HighZaag.auto);
            for (final h in p.hits) {
              all += min(h.maxLen, 4);
              // (The last kick of the song may ring on, on its own.)
              if (h.hold == null || identical(h, p.hits.last)) continue;
              expect(sings(h), isTrue, reason: '$song ${h.t}');
              zaag += h.maxLen;
              final s = p.kickSections.lastWhere((s) => s.start < h.t + 0.01);
              final bar = ((h.t - s.start) / p.kickBeat / 4 + 1e-3).floor();
              expect(bar % 4, 3, reason: '$song ${h.t}, bar $bar');
            }
            // (With none, the kicks play on there.)
            final off = plan(song, style, take, HighZaag.off);
            expect(off.hits.where((h) => h.hold != null).length, lessThan(2));
            expect(off.hits.any(sings), isFalse);
          }
        }
        expect(zaag / all, inInclusiveRange(0.01, 0.08), reason: style);
      }
    });

    test('long kicks and high notes the user asks for are played', () {
      for (final song in goldenSongs.keys) {
        final a = goldenSongs[song]!;
        double held(void Function(ZaagOptions o) set) {
          final o = options(kTekkStyle, HighZaag.auto);
          set(o);
          final p = planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: 1);
          // (Not the last kick of the song, which may ring on.)
          return p.hits
              .where((h) => h.hold != null && !identical(h, p.hits.last))
              .fold(0.0, (m, h) => m + h.maxLen);
        }

        final auto = held((o) {});
        expect(held((o) => o.longKicks = LongKicks.always), greaterThan(auto));
        expect(held((o) => o.highZaag = HighZaag.lots), greaterThan(auto));
        expect(held((o) => o.longKicks = LongKicks.off), 0);
      }
    });

    test('by the style: a lot in every other one, and a choice wins', () {
      for (final p in zaagPresets) {
        expect(
          options(p.name, HighZaag.auto).highNotes,
          isTekkStyle(p.name) || ownKicks.containsKey(p.name)
              ? HighZaag.ends
              : HighZaag.lots,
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
      expect(AutoLong.of(options(kTekkStyle, HighZaag.auto)), AutoLong.accents);
      expect(AutoLong.of(options(kTekkStyle, HighZaag.off)), AutoLong.beat);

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

  group('the groove', () {
    const styles = {
      kTekkStyle: KickPattern.tekk,
      kTekkBounceStyle: KickPattern.tekkBounce,
    };

    ZaagPlan plan(
      Analysis a,
      String style, {
      int take = 1,
      TempoRatio? ratio,
      void Function(ZaagOptions o)? set,
    }) {
      final o = ZaagOptions();
      presetNamed(style)!.apply(o);
      o.randomize = Randomize.some;
      if (ratio != null) o.ratio = ratio;
      set?.call(o);
      return planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: take);
    }

    test('every bar of it has all four beats', () {
      for (final p in KickPattern.values.where((p) => p.fourBars)) {
        expect(p.cells, hasLength(4));
        for (var bar = 0; bar < 8; bar++) {
          expect(
            p.inBar(bar),
            containsAll(
              p == KickPattern.tekk ? const [0, 4, 8, 12] : const [0, 4, 8],
            ),
            reason: '${p.name} $bar',
          );
          expect(p.inBar(bar), p.inBar(bar % 4));
        }
      }
      expect(KickPattern.tekk.cells, const [
        [0, 4, 8, 10, 12],
        [0, 4, 6, 8, 9, 10, 12],
        [0, 4, 8, 10, 12],
        [0, 4, 6, 8, 10, 11, 12],
      ]);
      for (var n = 0; n < 6; n++) {
        for (final big in [false, true]) {
          final f = tekkFill(n, big: big);
          expect(f, containsAll(const [0, 4, 8, 12]));
          expect(f.length, greaterThan(6));
        }
      }
    });

    test('is what a drop plays, with a fill at the end of eight bars', () {
      for (final MapEntry(key: style, value: pattern) in styles.entries) {
        final p = plan(
          goldenSongs['E']!,
          style,
          set: (o) {
            o
              ..highZaag = HighZaag.off
              ..pauses = Pauses.off
              ..structure = Structure.off;
          },
        );
        final s = p.kickSections.first;
        final bar = 4 * p.kickBeat;
        for (var b = 0; s.start + (b + 1) * bar < s.end - 0.01; b++) {
          final from = s.start + b * bar;
          final got = [
            for (final h in p.hits)
              if (h.t > from - 0.01 && h.t < from + bar - 0.01)
                ((h.t - from) / bar * 16).round(),
          ];
          if (b % 8 == 7) {
            expect(got.length, greaterThan(6), reason: '$style, bar $b');
          } else {
            expect(got, pattern.inBar(b), reason: '$style, bar $b');
          }
        }
      }
    });

    test('no air inside a drop: each kick rings up to the next one', () {
      for (final style in styles.keys) {
        for (final song in goldenSongs.keys) {
          for (var take = 0; take < 4; take++) {
            final p = plan(
              goldenSongs[song]!,
              style,
              take: take,
              set: (o) => o.shortKicks = ShortKicks.tight,
            );
            var checked = 0;
            for (var i = 0; i + 1 < p.hits.length; i++) {
              final h = p.hits[i], next = p.hits[i + 1];
              if (h.hold != null || next.t - h.t > 1.01 * p.kickBeat) continue;
              // (Up to a silence, below.)
              if (p.pauses.any(
                (x) => x.cutMusic && x.start < next.t && x.end > h.t,
              )) {
                continue;
              }
              checked++;
              final why = '$style, $song, take $take, ${h.t}';
              expect(h.t + h.maxLen, closeTo(next.t, 0.004), reason: why);
              expect(h.gateFade, lessThanOrEqualTo(kTekkFade), reason: why);
            }
            expect(checked, greaterThan(50));
            // Before a silence: not into it, but for the first half of a
            // kick right before it.
            for (final x in p.pauses.where((x) => x.cutMusic)) {
              for (final h in p.hits.where((h) => h.t < x.start - 1e-3)) {
                expect(
                  h.t + h.maxLen,
                  lessThan(max(x.start, h.t + p.kickBeat / 2) + 0.02),
                );
              }
            }
          }
        }
      }
    });

    test('straight kicks have no holes between them either', () {
      // (The phrasing of the other grooves ends its softer kicks early.)
      for (final style in styles.keys) {
        final p = plan(
          goldenSongs['E']!,
          style,
          set: (o) => o
            ..pattern = KickPattern.straight
            ..highZaag = HighZaag.off
            ..shortKicks = ShortKicks.tight,
        );
        var checked = 0;
        for (var i = 0; i + 1 < p.hits.length; i++) {
          final h = p.hits[i], room = p.hits[i + 1].t - h.t;
          if (h.hold != null || room > 1.01 * p.kickBeat) continue;
          if (h.maxLen < 0.65 * room) continue;
          expect(h.maxLen, closeTo(room, 0.004), reason: '$style ${h.t}');
          checked++;
        }
        expect(checked, greaterThan(50));
      }
    });

    test('where nothing follows it ends over a wave of its bass', () {
      for (final style in styles.keys) {
        final p = plan(goldenSongs['E']!, style, take: 2);
        var stops = 0;
        for (var i = 0; i + 1 < p.hits.length; i++) {
          final h = p.hits[i];
          if (h.hold != null || h.maxLen < 0.1) continue;
          final cut = p.hits[i + 1].t - h.t - h.maxLen < 0.004;
          expect(h.gateFade, cut ? kTekkFade : kTekkStopFade, reason: style);
          if (!cut) stops++;
        }
        expect(stops, greaterThan(0));
      }
      // The last kick of an edit rings out.
      final p = plan(
        goldenSongs['E']!,
        kTekkStyle,
        set: (o) => o
          ..ending = Ending.lastKick
          ..landing = Landing.off,
      );
      final last = p.hits.last;
      expect(last.maxLen, closeTo(kTekkMostBeats * p.kickBeat, 0.01));
      expect(last.gateFade, greaterThan(0.5 * p.kickBeat));
    });

    test('a kick on a half beat with room gets its bass early', () {
      for (final MapEntry(key: style, value: pattern) in styles.entries) {
        for (final song in goldenSongs.keys) {
          final p = plan(
            goldenSongs[song]!,
            style,
            set: (o) {
              o
                ..highZaag = HighZaag.off
                ..pauses = Pauses.off
                ..structure = Structure.off;
            },
          );
          final s = p.kickSections.first;
          final sixteenth = p.kickBeat / 4;
          var checked = 0;
          for (final h in p.hits) {
            final at = ((h.t - s.start) / sixteenth).round();
            if (at < 0 || at >= 7 * 16) continue;
            final bar = pattern.inBar(at ~/ 16), i = bar.indexOf(at % 16);
            if (i < 0) continue;
            final next = i + 1 < bar.length ? bar[i + 1] : 16;
            expect(
              h.early,
              at % 4 == 2 && next - at % 16 >= 2,
              reason: '$style, $song, 16th $at',
            );
            checked++;
          }
          expect(checked, greaterThan(30));
        }
      }
      // (No other style has any.)
      final o = plan(goldenSongs['E']!, 'Uptempo');
      expect(o.hits.any((h) => h.early), isFalse);
    });

    test('one note a bar at most, and doubles stay on it', () {
      for (final style in styles.keys) {
        for (final song in goldenSongs.keys) {
          final p = plan(goldenSongs[song]!, style, take: 2);
          for (final s in p.kickSections) {
            for (
              var from = s.start;
              from < s.end - 0.01;
              from += 4 * p.kickBeat
            ) {
              final notes = {
                for (final h in p.hits)
                  if (h.hold == null &&
                      h.t > from - 0.01 &&
                      h.t < from + 4 * p.kickBeat - 0.01)
                    (h.step + h.rise + h.shift) % 12,
              };
              expect(notes.length, lessThan(2), reason: '$style $song $from');
            }
          }
        }
      }
    });

    test('at three kicks to two beats too', () {
      final p = plan(goldenSongs['G']!, kTekkStyle, ratio: TempoRatio.triplet);
      final sec = 60 / 128 * 2 / 3;
      expect(p.kickBeat, closeTo(sec, 0.02 * sec));
      expect(p.hits.length, greaterThan(100));
      for (final s in p.kickSections) {
        expect(p.hits.any((h) => (h.t - s.start).abs() < 0.01), isTrue);
      }
    });

    test('the parts of another style stay near its level', () {
      // The song: noise with a low note, the same all the time.
      const sr = 22050;
      final a = goldenSongs['E']!;
      final o = ZaagOptions(), other = ZaagOptions();
      presetNamed(kTekkStyle)!.apply(o);
      presetNamed('Uptempo')!.apply(other);
      o.highZaag = HighZaag.off;
      final p = planKicks(
        a,
        tempoPlanFor(a.bpm, o).kickRatio,
        o,
        mix: [other],
        otherBanks: {other.kickKind: 1},
        take: 1,
      );
      bool tekkAt(double t) => isTekkStyle(
        p.scriptParts
            .lastWhere(
              (s) => s.startSec <= t + 0.01,
              orElse: () => p.scriptParts.first,
            )
            .o
            .style,
      );
      expect(p.kickSections.map((s) => tekkAt(s.start)).toSet(), hasLength(2));
      final rnd = Random(3);
      final song = Float32List(2 * (a.duration * sr).round());
      var soft = 0.0;
      for (var i = 0; i < song.length; i += 2) {
        final v = rnd.nextDouble() * 2 - 1;
        soft += 0.2 * (v - soft);
        song[i] = song[i + 1] =
            0.05 * v + 0.2 * soft + 0.1 * sin(2 * pi * 55 * i / 2 / sr);
      }
      final kicks = <String, Float32List>{};
      renderZaag(
        song,
        sr,
        p,
        (h) => kicks.putIfAbsent(
          '${tekkAt(h.t)} ${h.early}',
          () => strikeV3(
            tekkAt(h.t) ? kTekkStyle : 'Uptempo',
            hz: 49,
            beat: p.kickBeat,
            sr: sr,
            rev: kP43Rev,
            early: h.early,
          ),
        ),
        o,
      );
      double level(bool tekk) {
        var s = 0.0;
        var n = 0;
        for (final part in p.kickSections) {
          if (tekkAt(part.start) != tekk) continue;
          final to = min(song.length, 2 * (part.end * sr).round());
          for (var i = 2 * (part.start * sr).round(); i < to; i++) {
            s += song[i] * song[i];
            n++;
          }
        }
        return _db(sqrt(s / n));
      }

      printOnFailure('${level(false)} ${level(true)}');
      // (By plain level the fuller low end of the tekk beat counts for more
      // than it does to the ear.)
      expect(level(false), greaterThan(level(true) - 5));
      expect(level(false), lessThan(level(true) + 1));
    });

    test('straight kicks, as in older edits, keep their mix', () {
      for (final style in styles.keys) {
        final o = ZaagOptions();
        presetNamed(style)!.apply(o);
        final now = mixRefFor(o);
        o.pattern = KickPattern.straight;
        expect(mixRefFor(o), same(now), reason: style);
        expect(mixRefFor(o), same(mixRefs[style]), reason: style);
      }
    });

    test('saved settings from before it get it, a choice stays', () {
      final o = ZaagOptions();
      presetNamed(kTekkBounceStyle)!.apply(o);
      final old = {
        ...o.toJson(),
        'pattern': 'straight',
        'pauses': 'lots',
        'fills': 'lots',
        'groove': 'syncopated',
      };
      final now = ZaagOptions.fromJson(withTekkGroove(old, current: false));
      expect(now.pattern, KickPattern.tekkBounce);
      expect(now.pauses, o.pauses);
      expect(now.fills, o.fills);
      expect(now.groove, Groove.onBeat);
      expect(withTekkGroove(old, current: true), old);
      final own = {...old, 'pattern': KickPattern.dembow.name};
      expect(withTekkGroove(own, current: false), own);
      final other = {...old, 'style': 'Uptempo'};
      expect(withTekkGroove(other, current: false), other);
    });
  });
}
