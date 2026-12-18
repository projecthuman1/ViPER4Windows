// The Latin Growl style: Latin zaag's arrangement with the growling synth
// kicks (zaag_latin_growl.dart), in three variations.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_growl_bass.dart';
import 'package:viper4windows/services/zaag/zaag_latin_v2.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

/// The kick as 16-bit samples summed: what a change in its sound moves.
int _sum(List<double> x) {
  var s = 0;
  for (final v in x) {
    s += (v * 32767).round().abs();
  }
  return s;
}

ZaagOptions _preset(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

void main() {
  test('the three growls sound as they were handed over', () {
    // (Motor on E1 at 100 BPM, Swing on F1 at 110, Snarl on D1 at 105: the
    // kicks the preview files were made of, which these matched sample
    // for sample.)
    final hz = [41.2034, 43.6535, 36.7081], bpm = [100, 110, 105];
    final sums = [
      for (var k = 0; k < 3; k++)
        _sum(
          synthStyleStrike(latinGrowl, hz: hz[k], beat: 60 / bpm[k], bank: k),
        ),
    ];
    expect(sums, [959740181, 838361402, 851821909]);
    expect(growlBanks.map((b) => b.name), ['Motor', 'Swing', 'Snarl']);
  });

  test('a growl of any note and tempo: whole, bounded, silent at its ends', () {
    for (final semis in [-3.0, 0.0, 6.0, 8.0]) {
      for (final bpm in [100.0, 110.0, 116.25, 120.0]) {
        for (var i = 0; i < 3; i++) {
          final b = SynthBank.named(SynthBank(latinGrowl, i).name)!;
          expect(b.growl, growlBanks[i].name);
          final x = b.strike(semis, 60 / bpm, 44100);
          expect(x.length, 2 * (60 / bpm * 1.12 * 44100).round());
          expect(x.first, 0);
          expect(x.last, 0);
          expect(x.every((v) => v.isFinite && v.abs() <= 0.89001), isTrue);
        }
      }
    }
  });

  test('the other voices are as they were', () {
    final latin = styleVoice('Latin zaag');
    expect(latin.name, 'Latin zaag');
    expect(SynthBank(latin, 0).growl, isNull);
    expect(
      _sum(synthStyleStrike(latin, hz: 43.6535, beat: 60 / 110)),
      isNot(_sum(synthStyleStrike(latinGrowl, hz: 43.6535, beat: 60 / 110))),
    );
    // A style's voice by its name: only Latin Growl is new.
    expect(styleVoices.any((v) => v.name == latinGrowl.name), isFalse);
    expect(styleVoice('Latin Growl').name, 'Latin Growl');
  });

  test('which bank a part plays', () {
    String bank(String style, LatinVoice v, int i) =>
        synthBankFor(style, v, i, family: 'slow', bpm: 110).name;
    for (final style in ['Latin zaag', 'Latin Growl']) {
      for (var i = 0; i < 3; i++) {
        expect(
          bank(style, LatinVoice.original, i),
          'Style synth · Latin zaag · ${i + 1}',
        );
        expect(
          bank(style, LatinVoice.motor, i),
          'Style synth · Latin Growl · 1',
        );
        expect(
          bank(style, LatinVoice.swing, i),
          'Style synth · Latin Growl · 2',
        );
        expect(
          bank(style, LatinVoice.snarl, i),
          'Style synth · Latin Growl · 3',
        );
        expect(
          bank(style, LatinVoice.rotate, i),
          'Style synth · Latin Growl · ${i + 1}',
        );
      }
    }
    // Another style never growls, whatever is saved with it.
    expect(
      bank('Hardstyle', LatinVoice.motor, 1),
      'Style synth · Hardstyle · 2',
    );
  });

  test('the style: Latin zaag in everything but its kick', () {
    final zaag = _preset('Latin zaag'), growl = _preset('Latin Growl');
    // Both play the kick of Long zaag; the growls stay a choice.
    expect(zaag.latinVoice, LatinVoice.long);
    expect(growl.latinVoice, LatinVoice.longHard);
    expect(zaag.longVoiced && growl.longVoiced, isTrue);
    expect(zaag.growls || growl.growls, isFalse);
    expect(zaag.kickSub || growl.kickSub, isFalse);
    expect(zaag.power, _preset('Long zaag').power);
    expect(growl.style, 'Latin Growl');
    final a = zaag.toJson(), b = growl.toJson();
    for (final k in a.keys) {
      if (k == 'style' || k == 'latinVoice') continue;
      expect(b[k], a[k], reason: k);
    }
    expect(arrangeStyle('Latin Growl'), 'Latin zaag');
    expect(arrangeStyle('Terror'), 'Terror');
    expect(mixRefFor(growl), same(mixRefFor(zaag)));
    expect(growl.percKit, zaag.percKit);
    // Latin zaag stays the last reference of the mix.
    expect(mixRefs.keys.last, 'Latin zaag');
    expect(mixRefs.containsKey('Latin Growl'), isFalse);
    // In the menu right after Latin zaag.
    final names = [for (final p in zaagPresets) p.name];
    expect(names.indexOf('Latin Growl'), names.indexOf('Latin zaag') + 1);
  });

  test('saved: kept, and the original for anything from before', () {
    for (final v in LatinVoice.values) {
      final o = _preset('Latin zaag')..latinVoice = v;
      expect(ZaagOptions.fromJson(o.toJson()).latinVoice, v);
    }
    final old = _preset('Latin zaag').toJson()..remove('latinVoice');
    expect(ZaagOptions.fromJson(old).latinVoice, LatinVoice.original);
    expect(
      ZaagOptions.fromJson({...old, 'latinVoice': 'nope'}).latinVoice,
      LatinVoice.original,
    );
    expect(LatinVoice.named(null), LatinVoice.original);
  });
  group('the second engine', () {
    test('its eighteen kicks sound as they were handed over', () {
      // (Three voices in six shapes on F1 at 110 BPM. The handed-over
      // comparison file, rebuilt from these, matched to one step of 16
      // bits.)
      expect(
        [
          for (var k = 0; k < 3; k++)
            for (var v = 0; v < 6; v++)
              _sum(latinV2(hz: 43.6535, beat: 60 / 110, bank: k, shape: v)),
        ],
        [
          810603045, 818596504, 815766836, 800347290, 806629493, 769807198, //
          744190311, 734704881, 750583881, 707223648, 640216251, 592439150, //
          784542986, 804482475, 769877849, 802472149, 795807846, 802036136,
        ],
      );
    });

    test('a kick of any note, tempo and shape: whole, bounded, the same '
        'every time', () {
      for (var bank = 0; bank < 3; bank++) {
        for (final hz in [36.7081, 61.7354]) {
          for (var v = 0; v < 6; v++) {
            final beat = 60 / [100, 110, 116.25, 120, 105, 115][v];
            final y = latinV2(hz: hz, beat: beat, bank: bank, shape: v);
            expect(y.length, 2 * (beat * 44100 * 1.12).round());
            expect(y.first, 0);
            expect(y.last, 0);
            expect(y.every((a) => a.isFinite && a.abs() <= 0.89001), isTrue);
            expect(latinV2(hz: hz, beat: beat, bank: bank, shape: v), y);
          }
        }
      }
    });

    test('the shape of a hit: by its place and how long it rings', () {
      const beat = 0.5;
      final beats = [for (var i = 0; i < 64; i++) 1.0 + i * beat];
      int shape(double t, {double maxLen = 0.5, double gate = 0}) => growlShape(
        t: t,
        maxLen: maxLen,
        gate: gate,
        beat: beat,
        beats: beats,
        downbeat: 0,
        beatSec: beat,
      );
      // Full hits on the beats of two bars: four shapes, in an order that
      // does not repeat from one bar to the next.
      expect(
        [for (var i = 0; i < 16; i++) shape(1.0 + i * beat)],
        [0, 1, 2, 3, 0, 2, 1, 3, 0, 1, 2, 3, 0, 2, 1, 3],
      );
      // Its place, not what plays before it: the same with hits left out.
      expect(shape(1.0 + 5 * beat), 2);
      // A short chop opens early: under 0.69 of a beat, and under 0.39.
      expect(shape(2.0, maxLen: 0.3), 4);
      expect(shape(2.0, maxLen: 0.5, gate: 0.3), 4);
      expect(shape(2.0, maxLen: 0.15), 5);
      expect(shape(2.0, maxLen: 0.5, gate: 0.125), 5);
      // (No length known: a full hit.)
      expect(shape(1.0, maxLen: 0), 0);
      // A hit before the first downbeat, or with no beat grid, has one too.
      expect(shape(0.5), inInclusiveRange(0, 3));
      expect(
        growlShape(
          t: 3,
          maxLen: 0.5,
          gate: 0,
          beat: beat,
          beats: const [],
          downbeat: 0,
          beatSec: beat,
        ),
        inInclusiveRange(0, 3),
      );
      // Kicks at one and a half times the song's beat: still on their grid.
      expect(
        {
          for (var i = 0; i < 24; i++)
            growlShape(
              t: 1.0 + i * beat / 1.5,
              maxLen: beat / 1.5,
              gate: 0,
              beat: beat / 1.5,
              beats: beats,
              downbeat: 0,
              beatSec: beat,
            ),
        },
        {0, 1, 2, 3},
      );
    });

    test(
      'full hits of one note differ; a short chop growls before its gate',
      () {
        double band(List<double> x, double hz, double from, double to) {
          var re = 0.0, im = 0.0;
          final a = (from * 44100).round(), n = ((to - from) * 44100).round();
          for (var i = 0; i < n; i++) {
            final v = (x[2 * (a + i)] + x[2 * (a + i) + 1]) / 2;
            re += v * math.cos(2 * math.pi * hz * i / 44100);
            im += v * math.sin(2 * math.pi * hz * i / 44100);
          }
          return math.sqrt(re * re + im * im) / n;
        }

        const hz = 43.6535, beat = 60 / 110;
        for (var k = 0; k < 3; k++) {
          final b = SynthBank(latinGrowl, k);
          final full = [
            for (var v = 0; v < 4; v++) growlStrike(b, 0, beat, 44100, v),
          ];
          for (var i = 0; i < 4; i++) {
            for (var j = i + 1; j < 4; j++) {
              var d = 0.0;
              for (var n = 0; n < full[i].length; n++) {
                d = math.max(d, (full[i][n] - full[j][n]).abs());
              }
              expect(d, greaterThan(0.1), reason: '$k: shapes $i and $j');
            }
          }
          // The growl (the strongest partial from the 4th to the 14th) in
          // the first 0.3 beat: a short chop's shape has more of it there
          // than a full hit's, which opens later.
          double growl(List<double> x) => [
            for (var h = 4; h <= 14; h++) band(x, h * hz, 0.03, 0.3 * beat),
          ].reduce(math.max);
          final short = growlStrike(b, 0, beat, 44100, 5);
          expect(growl(short), greaterThan(1.2 * growl(full[0])), reason: '$k');
        }
      },
    );

    test('saved: the first engine for anything from before', () {
      final o = _preset('Latin Growl');
      expect(o.growlEngine, GrowlEngine.v2);
      expect(ZaagOptions().growlEngine, GrowlEngine.v2);
      for (final e in GrowlEngine.values) {
        o.growlEngine = e;
        expect(ZaagOptions.fromJson(o.toJson()).growlEngine, e);
      }
      final old = o.toJson()..remove('growlEngine');
      expect(ZaagOptions.fromJson(old).growlEngine, GrowlEngine.v1);
      // Settings and saved styles from before get the second.
      expect(withLongKicks(old)['growlEngine'], 'v2');
      expect(withLongKicks({...old, 'growlEngine': 'v1'})['growlEngine'], 'v1');
    });
  });
  group('the growl bass', () {
    double at(List<double> x, double hz, int from, int n, {bool mono = false}) {
      var re = 0.0, im = 0.0;
      for (var i = 0; i < n; i++) {
        final v = mono
            ? x[from + i]
            : (x[2 * (from + i)] + x[2 * (from + i) + 1]) / 2;
        re += v * math.cos(2 * math.pi * hz * i / 44100);
        im += v * math.sin(2 * math.pi * hz * i / 44100);
      }
      return math.sqrt(re * re + im * im) / n;
    }

    const beat = 60 / 116.25;
    test('a sine on the kick\'s own note, as long as the hit is heard', () {
      for (final hz in [46.2493, 55.0, 61.7354]) {
        final dry = latinV2(hz: hz, beat: beat, bank: 0, shape: 0);
        final frames = (0.99 * beat * 44100).round();
        final wet = focusSend(dry, 44100, hz: hz, beat: beat, frames: frames);
        expect(wet.length, frames);
        expect(wet.first, 0);
        expect(wet.last, 0);
        // On the note: far more there than an octave under or a fifth over.
        final on = at(wet, hz, 4000, frames - 8000, mono: true);
        expect(on, greaterThan(0.02));
        expect(
          at(wet, hz / 2, 4000, frames - 8000, mono: true),
          lessThan(on / 8),
        );
        expect(
          at(wet, hz * 1.5, 4000, frames - 8000, mono: true),
          lessThan(on / 8),
        );
        // Added once to both channels of a copy; the strike is left alone.
        final before = Float32List.fromList(dry);
        final both = withGrowlBass(
          dry,
          44100,
          hz: hz,
          beat: beat,
          frames: frames,
        );
        expect(dry, before);
        expect(both.length, dry.length);
        for (final i in [5000, 9000, frames - 3000]) {
          expect(both[2 * i] - dry[2 * i], closeTo(wet[i], 1e-6));
          expect(both[2 * i + 1] - dry[2 * i + 1], closeTo(wet[i], 1e-6));
        }
        // After the hit's end nothing is added.
        expect(both.sublist(2 * frames), dry.sublist(2 * frames));
        // The note is louder with it.
        expect(
          at(both, hz, 4000, frames - 8000),
          greaterThan(1.1 * at(dry, hz, 4000, frames - 8000)),
        );
      }
    });

    test('a short chop gets none; a high note gets it an octave down', () {
      final dry = latinV2(hz: 55, beat: beat, bank: 1, shape: 5);
      final short = (0.2 * 44100).round();
      expect(withGrowlBass(dry, 44100, hz: 55, beat: beat, frames: short), dry);
      final high = latinV2(hz: 82.41, beat: beat, bank: 2, shape: 1);
      final n = (0.99 * beat * 44100).round();
      final wet = focusSend(high, 44100, hz: 82.41, beat: beat, frames: n);
      expect(
        at(wet, 41.205, 4000, n - 8000, mono: true),
        greaterThan(4 * at(wet, 82.41, 4000, n - 8000, mono: true)),
      );
    });

    test('saved: off for anything from before, on for new settings', () {
      final o = _preset('Latin Growl');
      expect(o.growlBass, GrowlBass.higher);
      for (final b in GrowlBass.values) {
        o.growlBass = b;
        expect(ZaagOptions.fromJson(o.toJson()).growlBass, b);
      }
      final old = o.toJson()..remove('growlBass');
      expect(ZaagOptions.fromJson(old).growlBass, GrowlBass.off);
      expect(withLongKicks(old)['growlBass'], 'higher');
      expect(withLongKicks({...old, 'growlBass': 'off'})['growlBass'], 'off');
    });
  });

  test('a picked growl is always synthesized', () {
    final o = _preset('Latin Growl')
      ..latinVoice = LatinVoice.motor
      ..kickSource = KickSource.recorded;
    expect(o.growls, isTrue);
    expect(o.kickSourceUsed, KickSource.synth);
    o.latinVoice = LatinVoice.original;
    expect(o.growls, isFalse);
    expect(o.kickSourceUsed, KickSource.recorded);
    // Another style with a growl left in its settings plays as it says.
    final h = _preset('Hardstyle')
      ..latinVoice = LatinVoice.snarl
      ..kickSource = KickSource.recorded;
    expect(h.growls, isFalse);
    expect(h.kickSourceUsed, KickSource.recorded);
    final z = _preset('Latin zaag')..kickSource = KickSource.recorded;
    expect(z.kickSourceUsed, KickSource.recorded);
    // The Long zaag kick in a Latin style is no growl: by Kicks from.
    expect(z.longVoiced, isTrue);
    expect(z.growls, isFalse);
    // On the synth it is Long zaag's voice.
    expect(
      synthBankFor('Latin zaag', LatinVoice.long, 0, bpm: 110).name,
      contains('Long zaag'),
    );
  });
}
