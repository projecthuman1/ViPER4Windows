// The edit and its live sound (the edit without its kicks) made beside each
// other: every sample of both is the one it is when they are made one by one.
// And the press in a buffer it is given.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_song_room.dart';
import 'package:viper4windows/services/zaag/zaag_voice.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;

const _sr = 44100;

Analysis _song() {
  const bpm = 170.0, beat = 60 / bpm;
  final barDb = [
    ...List.filled(8, -28.0),
    ...List.filled(16, -12.0),
    ...List.filled(8, -26.0),
    ...List.filled(16, -12.0),
    ...List.filled(4, -28.0),
  ];
  return Analysis(
    bpm: bpm,
    beats: [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat],
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: barDb.length * 4 * beat,
  );
}

Float32List _noise(int n, double amp) {
  final r = math.Random(3);
  final x = Float32List(n);
  for (var i = 0; i < n; i++) {
    x[i] = amp * (2 * r.nextDouble() - 1);
  }
  return x;
}

/// A voice that sings for two seconds, and not for two.
SongVoice _voice(double sec) {
  const rate = _sr / SongVoice.down;
  final line = Float32List((sec * rate).round());
  final sung = Float32List(line.length ~/ VoiceFrames.hop);
  bool on(double t) => t % 4 < 2;
  for (var i = 0; i < line.length; i++) {
    if (on(i / rate)) line[i] = 0.1 * math.sin(2 * math.pi * 600 * i / rate);
  }
  for (var k = 0; k < sung.length; k++) {
    if (on((k + 1) * VoiceFrames.hop / rate)) sung[k] = 1;
  }
  return SongVoice(line, sung);
}

/// How many samples of the two are not the same.
int _differ(Float32List a, Float32List b) {
  expect(a.length, b.length);
  var n = 0;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) n++;
  }
  return n;
}

void main() {
  final a = _song();
  final song = _noise(2 * (a.duration * _sr).round(), 0.15);
  final kick = Float32List(2 * (0.4 * _sr).round());
  for (var i = 0; i < kick.length ~/ 2; i++) {
    kick[2 * i] = kick[2 * i + 1] =
        0.9 * math.sin(2 * math.pi * 52 * i / _sr) * math.exp(-3 * i / _sr);
  }
  final voice = _voice(a.duration);
  final perc = percKit(sr: _sr);

  for (final (style, set) in <(String, void Function(ZaagOptions))>[
    (kKrachStyle, (_) {}),
    (kKrachStyle, (o) => o.ending = Ending.lastKick),
    (kKrachStyle, (o) => o.perc = Percussion.industrial),
    (kIndustrialStyle, (_) {}),
    (kIndustrialStyle, (o) => o.ending = Ending.tapeStop),
    ('Hardstyle', (o) => o.ending = Ending.fade),
    ('Latin zaag', (_) {}),
  ]) {
    final o = fresh(style);
    set(o);
    test(
      '$style, ${o.ending.name}, ${o.perc.name}: the live sound made beside the edit is '
      'the one made for itself',
      () {
        final plan = planOf(o, take: 1, on: a);
        final pressed =
            o.phrasesIn(o) ||
            plan.hits.any((h) => plan.flavorOf(h)?.mix.pressK != null);
        expect(bedBeside(plan), isTrue);
        Float32List render({bool bed = false, void Function(Float32List)? on}) {
          final x = Float32List.fromList(song);
          final s = renderZaag(
            x,
            _sr,
            plan,
            (_) => kick,
            o,
            bed: bed,
            onBed: on,
            voice: voice,
            percFor: perc,
          );
          expect(s.pressDb > 0, pressed);
          return x;
        }

        Float32List? beside;
        final both = render(on: (x) => beside = x);
        expect(_differ(both, render()), 0);
        expect(_differ(beside!, render(bed: true)), 0);
        expect(_differ(both, beside!), greaterThan(0));
      },
    );
  }

  test(
    'a snare that may dip the kicks: the live sound is made for itself where '
    'a later step hears them',
    () {
      for (final (style, kit, beside) in const [
        (kKrachStyle, Percussion.dembow, false),
        (kIndustrialStyle, Percussion.dembow, false),
        (kIndustrialStyle, Percussion.off, true),
        ('Hardstyle', Percussion.dembow, true),
      ]) {
        final plan = planOf(fresh(style)..perc = kit, take: 1, on: a);
        expect(plan.perc.isEmpty, kit == Percussion.off);
        expect(bedBeside(plan), beside, reason: '$style ${kit.name}');
      }
    },
  );

  test('the press gives the same in a buffer of its own, in one at hand and in '
      'place', () {
    const sec = 6;
    final rest = Float32List.sublistView(song, 0, 2 * sec * _sr);
    final whole = Float32List.fromList(rest);
    for (var i = 0; i < whole.length; i++) {
      final t = (i ~/ 2) / _sr;
      if (t % 0.5 < 0.4) whole[i] += 0.8 * math.sin(2 * math.pi * 52 * t);
    }
    final sung = Float32List(sec * _sr);
    for (var i = 0; i < sung.length; i++) {
      sung[i] = 0.2 * math.sin(2 * math.pi * 600 * i / _sr);
    }
    DropPress press() => DropPress(
      sec * _sr,
      _sr,
      const [DropSpan(0.7, 2), DropSpan(2, 3, 3.6), DropSpan(4.013, 6)],
      master: 1.1,
      ceiling: 0.85,
      sung: sung,
      kicks: [for (var t = 0.0; t < sec; t += 0.5) (t, t + 0.4)],
      phrase: 1,
      partDb: const [(start: 4, end: 6, db: -3)],
    );
    // (One press for all of them: it must not take one song for another.)
    final p = press();
    final used = Float32List(whole.length)..fillRange(0, whole.length, 7);
    final trial = press().of(whole, 6, song: rest, fine: false, parts: false);
    p.of(whole, 6, song: rest, fine: false, parts: false, into: used);
    expect(_differ(used, trial), 0);
    final alone = Float32List.fromList(rest);
    expect(identical(p.partOf(alone, whole, 6, into: alone), alone), isTrue);
    expect(_differ(alone, press().partOf(rest, whole, 6)), 0);
    expect(
      _differ(p.partOf(alone, whole, 6), press().partOf(alone, whole, 6)),
      0,
    );
    final here = Float32List.fromList(whole);
    p.of(here, 6, song: rest, into: here);
    expect(_differ(here, press().of(whole, 6, song: rest)), 0);
  });

  test('the so-and-so-smallest of many values', () {
    final r = math.Random(4);
    for (final n in const [1, 2, 3, 50, 1001]) {
      final v = Float32List.fromList([
        for (var i = 0; i < n; i++) r.nextInt(3) == 0 ? 1.0 : r.nextDouble(),
      ]);
      final order = [...v]..sort();
      for (final at in {0, n ~/ 20, n ~/ 2, n - 1}) {
        expect(nthSmallest(Float32List.fromList(v), at), order[at]);
      }
    }
  });
}
