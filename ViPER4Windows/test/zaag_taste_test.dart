// The taste of the kicks (zaag_taste.dart): a loop without a song that says
// what every setting of the simple page does.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart' show KickEngine;
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';

Future<R> direct<R>(FutureOr<R> Function() job) async => await job();

ZaagOptions style(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

/// The taste of the style [name] with [set] changed.
Future<Taste> taste(String name, [void Function(ZaagOptions o)? set]) {
  final o = style(name);
  set?.call(o);
  return makeTaste(o, base: style(name), run: direct);
}

/// The level of [t] from [from] to [to] seconds, dB; [top]: of what is over
/// about 3 kHz.
double level(Taste t, {double from = 0, double? to, bool top = false}) {
  final a = (from * 48000).round();
  final b = math.min(t.pcm.length ~/ 2, ((to ?? t.seconds) * 48000).round());
  final k = 1 - math.exp(-2 * math.pi * 3000 / 48000);
  var sum = 0.0, l1 = 0.0, l2 = 0.0;
  for (var i = a; i < b; i++) {
    var v = (t.pcm[2 * i] + t.pcm[2 * i + 1]) / 2;
    if (top) {
      l1 += k * (v - l1);
      final once = v - l1;
      l2 += k * (once - l2);
      v = once - l2;
    }
    sum += v * v;
  }
  return 10 * math.log(sum / (b - a) + 1e-12) / math.ln10;
}

double peak(Taste t) => t.pcm.fold(0.0, (m, v) => math.max(m, v.abs()));

void expectSane(Taste t, String why) {
  expect(t.pcm.every((v) => v.isFinite), isTrue, reason: why);
  expect(peak(t), inInclusiveRange(0.2, 0.9), reason: why);
  expect(t.pcm.length, 2 * (t.seconds * 48000).round(), reason: why);
  expect(t.seconds, inInclusiveRange(1.5, 4.05), reason: why);
  // The end runs into the start: no step there that a hit would not make.
  final n = t.pcm.length;
  for (var c = 0; c < 2; c++) {
    // (Some kicks start hard: the step into the first sample is no more than
    // the kick's next one. KRACH's are at the ceiling two samples after a
    // silence, wherever they are struck, and some jump on from there: no more
    // than the biggest of those in the first millisecond of any beat.)
    double step(int i) => (t.pcm[2 * i + c] - t.pcm[2 * i - 2 + c]).abs();
    expect(
      (t.pcm[c] - t.pcm[n - 2 + c]).abs(),
      lessThan(
        math.max(
          0.03,
          why == 'KRACH'
              ? [
                  for (var at = 0.0; at < t.seconds - 0.01; at += 60 / t.bpm)
                    for (var i = 1; i < 48; i++) step((at * 48000).round() + i),
                ].reduce(math.max)
              : 1.2 * step(1),
        ),
      ),
      reason: '$why: the loop clicks',
    );
    expect(t.pcm[n - 2 + c].abs(), lessThan(0.03), reason: '$why: cut off');
  }
}

void main() {
  test('Hardtekk and the tekk kick type are heard as they are made', () async {
    ZaagOptions make(String style, [void Function(ZaagOptions)? f]) {
      final o = ZaagOptions();
      presetNamed(style)!.apply(o);
      o
        ..kickEngine = KickEngine.auto
        ..highZaag = HighZaag.auto;
      f?.call(o);
      return o;
    }

    Future<Float32List> taste(ZaagOptions o) async => (await makeTaste(
      o,
      base: o,
      run: <R>(FutureOr<R> Function() f) async => await f(),
    )).pcm;

    for (final (style, set) in [
      ('Hardtekk', (ZaagOptions o) => o.kickEngine = KickEngine.p42),
      ('Hardtekk', (ZaagOptions o) => o.highZaag = HighZaag.lots),
      ('Uptempo', (ZaagOptions o) => o.kicks = KickKind.tekk),
    ]) {
      final o = make(style), other = make(style, set);
      expect(tasteKey(o, o), isNot(tasteKey(other, other)), reason: style);
      expect(await taste(o), isNot(equals(await taste(other))), reason: style);
    }
  });

  test('every style has a taste that loops, at its own tempo', () async {
    for (final p in zaagPresets) {
      final t = await taste(p.name);
      expectSane(t, p.name);
      expect(t.bpm, closeTo(style(p.name).targetBpm, 0.2), reason: p.name);
    }
  });

  test('it follows the kick tempo, to the widest', () async {
    for (final bpm in const [60.0, 90.0, 119.0, 121.0, 174.0, 240.0, 300.0]) {
      final t = await taste('Uptempo', (o) => o.setKickTempo(bpm));
      expectSane(t, '$bpm BPM');
      expect(t.bpm, closeTo(bpm, 0.2));
      final beats = t.seconds * t.bpm / 60;
      expect(beats, closeTo(bpm < 120 ? 4 : 8, 1e-6));
    }
    // The song's own speed, when it is known.
    final o = style('Uptempo')..feel = TempoFeel.keep;
    final t = await makeTaste(
      o,
      base: style('Uptempo'),
      songBpm: 85,
      run: direct,
    );
    expect(t.bpm, closeTo(170, 0.2));
  });

  test('more power and more level are louder', () async {
    // (The kick is what counts here: the song stays behind it.)
    void back(ZaagOptions o) => o.songPlace = SongPlace.behind;
    for (final name in const ['Uptempo', 'Hardstyle', 'Long zaag']) {
      var last = -99.0;
      for (final p in KickPower.values) {
        final now = level(await taste(name, (o) => back(o..power = p)));
        expect(now, greaterThan(last + 0.2), reason: '$name ${p.name}');
        last = now;
      }
      last = -99;
      for (final db in const [-20.0, -9.0, -3.0, 0.0, 6.0, 15.0]) {
        final t = await taste(name, (o) => back(o..kickDb += db));
        final now = level(t);
        expect(now, greaterThan(last + 0.2), reason: '$name $db dB');
        expect(peak(t), lessThanOrEqualTo(0.9));
        last = now;
      }
    }
  });

  test('dark has less top than open, muffled the least', () async {
    for (final name in const ['Raw uptempo', 'Frenchcore', 'Hardtekk']) {
      Future<double> top(KickTone tone) async => level(
        await taste(
          name,
          (o) => o
            ..tone = tone
            ..perc = Percussion.off
            ..vocalDb = 0,
        ),
        top: true,
      );
      final open = await top(KickTone.open);
      final dark = await top(KickTone.dark);
      final muffled = await top(KickTone.muffled);
      expect(dark, lessThan(open - 3), reason: name);
      expect(muffled, lessThan(dark - 3), reason: name);
    }
  });

  test('a louder voice is heard, a quieter one steps back', () async {
    var last = -99.0;
    for (final db in const [-12.0, 0.0, 4.0, 9.0, 15.0]) {
      final now = level(
        await taste(
          'Uptempo',
          (o) => o
            ..vocalDb = db
            ..kickDb = -20
            ..perc = Percussion.off,
        ),
      );
      expect(now, greaterThan(last + 0.2), reason: '$db dB');
      last = now;
    }
  });

  test('long kicks are one note without a dip', () async {
    for (final name in const ['Uptempo', 'Hardstyle', 'Long zaag', 'Terror']) {
      for (final high in HighZaag.values) {
        final t = await taste(
          name,
          (o) => o
            ..longKicks = LongKicks.always
            // (Its own level, not the singing's over it.)
            ..songPlace = SongPlace.behind
            ..highZaag = high
            ..fills = Fills.off
            ..perc = Percussion.off,
        );
        final beat = 60 / t.bpm, hold = 4 * beat;
        // From when it has opened up, in steps of 50 ms.
        final steps = [
          for (var s = hold + 0.15; s + 0.05 < t.seconds - 0.03; s += 0.05)
            level(t, from: s, to: s + 0.05),
        ];
        expect(steps.length, greaterThan(15));
        final most = steps.reduce(math.max), least = steps.reduce(math.min);
        expect(most - least, lessThan(3), reason: '$name ${high.name}');
      }
    }
  });

  test('long kicks, high notes, fills and patterns all change it', () async {
    final o = style('Raw uptempo');
    final sets = <String, void Function(ZaagOptions o)>{
      'as it is': (o) {},
      'no long kicks': (o) => o.longKicks = LongKicks.off,
      'always long': (o) => o.longKicks = LongKicks.always,
      'high': (o) => o.highZaag = HighZaag.lots,
      'song behind': (o) => o.songPlace = SongPlace.behind,
      'song up front': (o) => o.songPlace = SongPlace.front,
      'no fills': (o) => o.fills = Fills.off,
      'lots of fills': (o) => o.fills = Fills.lots,
      'no percussion': (o) => o.perc = Percussion.off,
      'louder percussion': (o) => o.percDb = 6,
      'less duck': (o) => o.sidechain = 0.1,
      'more duck': (o) => o.sidechain = 1.5,
      for (final p in KickPattern.values)
        if (p != o.pattern) p.name: (o) => o.pattern = p,
    };
    final heard = <String, Taste>{
      for (final e in sets.entries) e.key: await taste('Raw uptempo', e.value),
    };
    final keys = <String>{};
    for (final e in sets.entries) {
      final x = style('Raw uptempo');
      e.value(x);
      expect(keys.add(tasteKey(x, o)), isTrue, reason: e.key);
      expectSane(heard[e.key]!, e.key);
    }
    final names = heard.keys.toList();
    for (var i = 0; i < names.length; i++) {
      for (var j = 0; j < i; j++) {
        expect(
          _same(heard[names[i]]!, heard[names[j]]!),
          isFalse,
          reason: '${names[i]} sounds like ${names[j]}',
        );
      }
    }
  });

  test('long kicks now and then are not the ones in every drop', () {
    for (final name in const ['Uptempo', 'Hardstyle', 'Latin zaag']) {
      for (final fills in Fills.values) {
        final keys = {
          for (final long in LongKicks.values)
            tasteKey(
              style(name)
                ..highZaag = HighZaag.some
                ..fills = fills
                ..longKicks = long,
              style(name),
            ),
        };
        expect(keys.length, 3, reason: '$name ${fills.name}');
      }
    }
  });

  test('the key stays where nothing is heard of a change', () {
    final base = style('Rawstyle'), key = tasteKey(base, base);
    for (final set in <void Function(ZaagOptions o)>[
      (o) => o.builds = false,
      (o) => o.ending = Ending.tapeStop,
      (o) => o.kickSource = KickSource.recorded,
      (o) => o.amount = KickAmount.whole,
      (o) => o.remixParts = !o.remixParts,
      (o) => o.minBpm -= 1,
    ]) {
      final o = style('Rawstyle');
      set(o);
      expect(tasteKey(o, base), key);
    }
    // Percussion that is off has no level.
    final a = style('Hardstyle')..perc = Percussion.off;
    final b = style('Hardstyle')
      ..perc = Percussion.off
      ..percDb = 6;
    expect(tasteKey(a, base), tasteKey(b, base));
    // A style's own kick level is its sound, not a louder kick.
    expect(style('Hard').kickDb, isNot(0));
    final plain = style('Hard')..kickDb = 0;
    expect(
      tasteKey(style('Hard'), style('Hard')),
      isNot(tasteKey(plain, style('Hard'))),
    );
  });

  test('the same every time; a seed is another kick', () async {
    final o = style('Uptempo'), base = style('Uptempo');
    final a = await makeTaste(o, base: base, run: direct);
    // (Kept: not made again.)
    expect(await makeTaste(o, base: base, run: direct), same(a));
    forgetTastes();
    final b = await makeTaste(o, base: base, run: direct);
    expect(b, isNot(same(a)));
    expect(_same(a, b), isTrue);
    // From sounds kept of another taste: the same too.
    forgetTastes();
    await makeTaste(style('Uptempo')..vocalDb = 9, base: base, run: direct);
    expect(_same(await makeTaste(o, base: base, run: direct), a), isTrue);
    final c = await makeTaste(o, base: base, seed: 1, run: direct);
    expect(_same(c, a), isFalse);
    expectSane(c, 'seed 1');
  });

  test('it is made in an isolate too', () async {
    forgetTastes();
    final base = style('Hardtekk');
    final far = await makeTaste(style('Hardtekk'), base: base);
    forgetTastes();
    expect(_same(await taste('Hardtekk'), far), isTrue);
  });
}

bool _same(Taste a, Taste b) {
  final Float32List x = a.pcm, y = b.pcm;
  if (x.length != y.length) return false;
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return false;
  }
  return true;
}
