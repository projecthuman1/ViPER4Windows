// The Kick finish (v3.6): Classic is the kick as it was, sample for
// sample; Studio adds grit, a brighter top, width in the mids and takes
// that differ a little, with the low end still mono.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _sr = 44100;

Float32List _kick(
  String style,
  KickFinish f, {
  int take = 0,
  int bank = 0,
  KickVowel vowel = KickVowel.byStyle,
}) => strikeV3(
  style,
  hz: 43.65,
  beat: 60 / 160,
  rev: 5,
  finish: f,
  take: take,
  bank: bank,
  vowel: vowel,
);

/// The mid of [x]'s harmonics of 43.65 Hz from 80 to 280 ms, as
/// (Hz, dB).
List<(double, double)> _harmonics(Float32List x) {
  final a = (0.08 * _sr).round(), b = (0.28 * _sr).round();
  final out = <(double, double)>[];
  for (var k = 2; k * 43.65 < 2000; k++) {
    final w = 2 * math.pi * k * 43.65 / _sr;
    var re = 0.0, im = 0.0;
    for (var i = a; i < b && 2 * i + 1 < x.length; i++) {
      final win = 0.5 - 0.5 * math.cos(2 * math.pi * (i - a) / (b - a));
      final m = 0.5 * (x[2 * i] + x[2 * i + 1]) * win;
      re += m * math.cos(w * i);
      im -= m * math.sin(w * i);
    }
    out.add((k * 43.65, 10 * math.log(re * re + im * im + 1e-30) / math.ln10));
  }
  return out;
}

/// The loudest harmonic from 300 Hz to 2 kHz, and the energy from 500 Hz
/// to 1 kHz over that from 200 to 500 Hz in dB.
(double, double) _vowel(Float32List x) {
  final h = _harmonics(x);
  final top = h
      .where((p) => p.$1 >= 300)
      .reduce((p, q) => q.$2 > p.$2 ? q : p)
      .$1;
  double sum(double lo, double hi) => h
      .where((p) => p.$1 >= lo && p.$1 < hi)
      .fold(0.0, (e, p) => e + math.pow(10, p.$2 / 10));
  return (top, 10 * math.log(sum(500, 1000) / sum(200, 500)) / math.ln10);
}

/// The mid or the side of [x] through a 4th-order filter at [hz] (low-pass
/// or high-pass), its level in dB.
double _bandDb(
  Float32List x,
  double hz, {
  required bool side,
  bool low = true,
}) {
  final n = x.length ~/ 2;
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    y[i] = 0.5 * (x[2 * i] + (side ? -1 : 1) * x[2 * i + 1]);
  }
  final w = 2 * math.pi * hz / _sr, c = math.cos(w);
  final al = math.sin(w) / (2 * 0.707), a0 = 1 + al;
  final b0 = (low ? (1 - c) / 2 : (1 + c) / 2) / a0;
  final b1 = (low ? 1 - c : -(1 + c)) / a0;
  final a1 = -2 * c / a0, a2 = (1 - al) / a0;
  for (var p = 0; p < 2; p++) {
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < n; i++) {
      final v = b0 * y[i] + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = y[i];
      y2 = y1;
      y1 = v;
      y[i] = v;
    }
  }
  var e = 1e-30;
  for (final v in y) {
    e += v * v;
  }
  return 10 * math.log(e / n) / math.ln10;
}

const _styles = [
  'Rawstyle',
  'Uptempo',
  'Terror',
  'Hardtekk',
  'Long zaag',
  'Zaagahton',
  'Hardstyle',
  'Euphoric hardstyle',
  'Oldschool hardcore',
  'Frenchcore',
];

void main() {
  test('Classic is the kick as it was, whatever the take', () {
    for (final style in _styles) {
      final was = strikeV3(style, hz: 43.65, beat: 60 / 160, rev: 5);
      for (final take in [0, 1, 3]) {
        expect(_kick(style, KickFinish.classic, take: take), was);
      }
    }
    expect(kickFinishEdits(KickFinish.classic, 'Rawstyle', take: 2), isEmpty);
  });

  test('Studio: brighter, wider in the mids, the low end still mono', () {
    for (final style in _styles) {
      final c = _kick(style, KickFinish.classic);
      final s = _kick(style, KickFinish.studio);
      expect(s, isNot(c), reason: style);
      // The top up against the whole kick (+3 dB above 3 kHz, less where
      // the style's own low-pass follows; without the open vowel, which
      // makes the mids louder too).
      double top(Float32List x) =>
          _bandDb(x, 4000, side: false, low: false) -
          _bandDb(x, 20000, side: false);
      final closed = _kick(style, KickFinish.studio, vowel: KickVowel.closed);
      expect(top(closed) - top(c), greaterThan(1), reason: style);
      // Under 120 Hz the sides stay at least 40 dB under the middle.
      expect(
        _bandDb(s, 120, side: true) - _bandDb(s, 120, side: false),
        lessThan(-40),
        reason: style,
      );
      for (final v in s) {
        expect(v.isFinite, isTrue);
      }
    }
    // Width in the mids where the kick is a zaag or a long kick.
    for (final style in ['Rawstyle', 'Uptempo', 'Long zaag', 'Zaagahton']) {
      final s = _kick(style, KickFinish.studio);
      expect(
        _bandDb(s, 300, side: true, low: false) -
            _bandDb(s, 300, side: false, low: false),
        greaterThan(-12),
        reason: style,
      );
    }
    // Oldschool hardcore stays mono.
    final old = _kick('Oldschool hardcore', KickFinish.studio);
    for (var i = 0; i < old.length; i += 2) {
      expect(old[i], old[i + 1]);
    }
  });

  test('Studio takes: each the same on every render, no two alike', () {
    for (final style in ['Rawstyle', 'Uptempo', 'Hardstyle']) {
      final takes = [
        for (var t = 0; t < kKickTakes; t++)
          _kick(style, KickFinish.studio, take: t),
      ];
      for (var t = 0; t < kKickTakes; t++) {
        expect(_kick(style, KickFinish.studio, take: t), takes[t]);
        for (var u = t + 1; u < kKickTakes; u++) {
          expect(takes[t], isNot(takes[u]), reason: '$style $t $u');
        }
      }
    }
    // The take a hit plays: the same for the same time, spread over all.
    final seen = <int>{};
    for (var i = 0; i < 64; i++) {
      final t = i * 0.4;
      expect(kickTake(t), kickTake(t));
      seen.add(kickTake(t));
    }
    expect(seen, {for (var t = 0; t < kKickTakes; t++) t});
  });

  test('the odd-heavy bank: Rawstyle\'s third, only under Studio', () {
    expect(
      kickFinishEdits(KickFinish.studio, 'Rawstyle', bank: 2)['sqBias'],
      0,
    );
    expect(
      kickFinishEdits(KickFinish.studio, 'Rawstyle', bank: 1)['sqBias'],
      isNull,
    );
    expect(
      kickFinishEdits(KickFinish.studio, 'Hardstyle', bank: 2)['sqBias'],
      isNull,
    );
  });

  test('the open vowel: the loudest harmonics up around 700-870 Hz', () {
    for (final style in const ['Rawstyle', 'Uptempo', 'Hardtekk']) {
      final closed = _vowel(
        _kick(style, KickFinish.studio, vowel: KickVowel.closed),
      );
      final open = _vowel(_kick(style, KickFinish.studio));
      // The loudest harmonic up from 520-650 Hz to about 830, and the
      // 500 Hz-1 kHz band up against 200-500 Hz (measured: Rawstyle +2,
      // Uptempo +1, Hardtekk +6.7 dB).
      expect(closed.$1, lessThan(700), reason: style);
      expect(open.$1, inInclusiveRange(700, 900), reason: style);
      expect(open.$2 - closed.$2, greaterThan(0.5), reason: style);
    }
    // Long kicks only when asked; tonal kicks never.
    final long = _kick('Long zaag', KickFinish.studio);
    expect(
      _kick('Long zaag', KickFinish.studio, vowel: KickVowel.closed),
      long,
    );
    expect(
      _kick('Long zaag', KickFinish.studio, vowel: KickVowel.open),
      isNot(long),
    );
    final hs = _kick('Hardstyle', KickFinish.studio, vowel: KickVowel.open);
    expect(_kick('Hardstyle', KickFinish.studio, vowel: KickVowel.closed), hs);
    // Classic never.
    expect(
      _kick('Rawstyle', KickFinish.classic, vowel: KickVowel.open),
      _kick('Rawstyle', KickFinish.classic),
    );
  });

  test('the setting: Classic in old saves and takes, Studio in the app', () {
    expect(ZaagOptions().kickFinish, KickFinish.classic);
    expect(ZaagOptions().kickVowel, KickVowel.byStyle);
    expect(
      ZaagOptions.fromJson(
        (ZaagOptions()..kickVowel = KickVowel.open).toJson(),
      ).kickVowel,
      KickVowel.open,
    );
    expect(ZaagOptions().toJson()['kickFinish'], 'classic');
    // Settings from before v3.6 take Studio; a choice saved since stays.
    expect(
      ZaagOptions.fromJson(withV36(const {})).kickFinish,
      KickFinish.studio,
    );
    expect(
      ZaagOptions.fromJson(withV36(const {'kickFinish': 'classic'})).kickFinish,
      KickFinish.classic,
    );
    expect(ZaagOptions.fromJson(const {}).kickFinish, KickFinish.classic);
    final o = ZaagOptions()..kickFinish = KickFinish.studio;
    expect(ZaagOptions.fromJson(o.toJson()).kickFinish, KickFinish.studio);
  });
}
