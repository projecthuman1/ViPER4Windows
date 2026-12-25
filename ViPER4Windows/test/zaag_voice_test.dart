// The singing over the kicks: finding it, how loud it plays, and that the
// kicks stay as they are.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_voice.dart';

const _sr = 48000;

Analysis _song({int bars = 24, double bpm = 150}) {
  final beat = 60 / bpm;
  return Analysis(
    bpm: bpm,
    beats: [for (var i = 0; i < bars * 4 + 1; i++) i * beat],
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: [...List.filled(8, -30.0), ...List.filled(bars - 8, -12.0)],
    duration: bars * 4 * beat,
  );
}

/// A sine at [hz] in the middle, or to the sides.
Float32List _tone(int frames, double hz, {bool wide = false}) {
  final out = Float32List(2 * frames);
  for (var i = 0; i < frames; i++) {
    final v = 0.2 * math.sin(2 * math.pi * hz * i / _sr);
    out[2 * i] = v;
    out[2 * i + 1] = wide ? -v : v;
  }
  return out;
}

double _rms(Float32List x, [int from = 0, int? to]) {
  var s = 0.0;
  final end = to ?? x.length;
  for (var i = from; i < end; i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / math.max(1, end - from));
}

/// A voice that is a sine of [amp] at 1 kHz, sung all the way.
SongVoice _voice(int frames, {double amp = 0.05, double sung = 1}) {
  final n = frames ~/ SongVoice.down;
  return SongVoice(
    Float32List.fromList([
      for (var i = 0; i < n; i++)
        amp * math.sin(2 * math.pi * 1000 * i * SongVoice.down / _sr),
    ]),
    Float32List(n ~/ VoiceFrames.hop)..fillRange(0, n ~/ VoiceFrames.hop, sung),
  );
}

ZaagOptions _plain() => ZaagOptions(
  fills: Fills.off,
  builds: false,
  structure: Structure.off,
  pauses: Pauses.off,
);

void main() {
  group('finding it', () {
    test('silence, a snippet and sound from the sides have none', () {
      expect(findVoice(Float32List(0)).isEmpty, isTrue);
      expect(findVoice(Float32List(300)).isEmpty, isTrue);
      final quiet = findVoice(Float32List(2 * _sr));
      expect(_rms(quiet.line), 0);
      final wide = findVoice(_tone(_sr, 1000, wide: true));
      expect(_rms(wide.line), lessThan(1e-4));
    });

    test('what it takes stays in time and never grows', () {
      final rnd = math.Random(4);
      final x = Float32List(6 * _sr);
      for (var i = 0; i < x.length ~/ 2; i++) {
        x[2 * i] = x[2 * i + 1] = 0.3 * (rnd.nextDouble() * 2 - 1);
      }
      final v = findVoice(x);
      expect(v.line.length, x.length ~/ 2 ~/ SongVoice.down);
      expect(v.line.every((s) => s.isFinite), isTrue);
      expect(v.sung.every((s) => s >= 0 && s <= 1), isTrue);
      final (mid, _) = quarterMidSide(x);
      expect(_rms(v.line), lessThanOrEqualTo(_rms(mid) * 1.01));
      // With every band heard as voice, it is the middle itself.
      final all = VoiceNet(Float32List(VoiceNet.count));
      for (var o = 0; o < VoiceNet.outs; o++) {
        all.weights[VoiceNet.count - 1 - o * (VoiceNet.hidden + 1)] = 20;
      }
      final tone = _tone(2 * _sr, 1000);
      final whole = findVoice(tone, net: all);
      var err = 0.0, sum = 0.0;
      for (var i = _sr ~/ 2; i < _sr; i++) {
        err += math.pow(whole.at(i) - tone[2 * i], 2);
        sum += math.pow(tone[2 * i], 2);
      }
      expect(err / sum, lessThan(0.01));
    });

    test('the weights fit the network', () {
      expect(VoiceNet.own.weights.length, VoiceNet.count);
      expect(VoiceNet.own.weights.any((w) => w != 0), isTrue);
    });
  });

  group('how loud', () {
    final a = _song();

    test('off, or with the vocals off, it stays the song\'s', () {
      final plan = planKicks(a, 1, _plain());
      expect(VoiceLift.of(plan, _plain()..vocalAhead = 0), isNull);
      expect(VoiceLift.of(plan, _plain()..vocalDb = 0), isNull);
      expect(VoiceLift.of(plan, _plain()), isNotNull);
    });

    test('so many dB where someone sings, nothing where nobody does', () {
      final plan = planKicks(a, 1, _plain());
      final lift = VoiceLift.of(plan, _plain()..vocalAhead = 3)!;
      final t = a.barStart(12) + 0.1;
      expect(lift.levelAt(t, 1), closeTo(math.pow(10, 3 / 20), 1e-6));
      expect(lift.levelAt(t, 0), 1);
      expect(lift.levelAt(t, 0.4), inExclusiveRange(1, 1.41));
    });

    test('the pump: down on every kick, up before the next', () {
      final o = _plain()
        ..vocalAhead = 0
        ..vocalPump = VocalPump.strong;
      final plan = planKicks(a, 1, o);
      final lift = VoiceLift.of(plan, o)!;
      double db(double t) => 20 * math.log(lift.levelAt(t, 1)) / math.ln10;
      for (var b = 40; b < 60; b++) {
        final t = b * a.beatSec;
        expect(db(t + 1e-4), closeTo(-VocalPump.strong.down, 0.2));
        expect(
          db(t + 0.95 * a.beatSec),
          closeTo(VocalPump.strong.up, 0.1),
          reason: 'beat $b',
        );
      }
      // No jumps, where the kicks start and end either: from step to step at
      // most what the drop before a kick has.
      var last = db(0);
      for (var t = 0.0; t < a.duration; t += 0.001) {
        final now = db(t);
        expect((now - last).abs(), lessThan(2.5));
        last = now;
      }
      expect(lift.levelAt(0.5, 1), 1, reason: 'no kicks, no pump');
    });

    test('the pump stays on the beat under kicks off it', () {
      for (final pattern in KickPattern.values) {
        final o = _plain()
          ..vocalAhead = 0
          ..pattern = pattern
          ..vocalPump = VocalPump.strong;
        final plan = planKicks(a, 1, o);
        final lift = VoiceLift.of(plan, o)!;
        for (var b = 44; b < 60; b++) {
          final t = b * a.beatSec;
          double db(double t) => 20 * math.log(lift.levelAt(t, 1)) / math.ln10;
          expect(
            [
              for (var d = -0.03; d <= 0.03; d += 0.005) db(t + d),
            ].reduce(math.min),
            lessThan(-10),
            reason: '${pattern.name}, beat $b',
          );
          expect(db(t + 0.5 * a.beatSec), greaterThan(-6));
        }
      }
    });

    test('back to where it was, from any level it was rendered at', () {
      // A mix of which the voice holds 0.6, rendered at [was].
      for (final wasDb in const [-3, 0, 3, 6, 9]) {
        final was = math.pow(10, wasDb / 20).toDouble();
        final held = kVoiceHeld + (was - 1);
        for (final toDb in const [-3, 0, 3, 6]) {
          final to = math.pow(10, toDb / 20).toDouble();
          expect(
            was + voiceGain(to, was) * held,
            closeTo(to, 1e-9),
            reason: '$wasDb to $toDb dB',
          );
        }
      }
      expect(voiceGain(1, 1), 0);
      expect(voiceGain(0), -1);
    });

    test('parts that touch and sing the same are one', () {
      const x = (start: 0.0, end: 8.0, db: -9, pump: null);
      const y = (start: 8.0, end: 12.0, db: -9, pump: null);
      const z = (start: 12.0, end: 14.0, db: 2, pump: null);
      expect(voicePartsOf(const [x, y, z]), const [
        (start: 0.0, end: 12.0, db: -9, pump: null),
        z,
      ]);
    });

    test('a style that is picked comes with its own', () {
      final o = ZaagOptions();
      presetNamed('Terror')!.apply(o);
      o
        ..vocalAhead = 9
        ..vocalPump = VocalPump.strong;
      presetNamed('Uptempo')!.apply(o);
      expect((o.vocalAhead, o.vocalPump), (3, VocalPump.off));
    });

    test('a part of its own', () {
      final blocks = blockStarts(a).length;
      final edits = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var i = 0; i < blocks; i++)
            i: const BlockEdit(vocalDb: 6, vocalPump: VocalPump.light),
        },
      );
      final o = _plain();
      final plain = planKicks(a, 1, o), plan = planKicks(a, 1, o, edits: edits);
      expect(
        [for (final h in plan.hits) (h.t, h.step)],
        [for (final h in plain.hits) (h.t, h.step)],
      );
      expect(plain.voiceParts, isEmpty);
      expect(plan.voiceParts, isNotEmpty);
      // By hand it plays however unsure the singing is.
      final lift = VoiceLift.of(plan, o..vocalDb = 0)!;
      final t = plan.voiceParts.first.start + 1.0;
      expect(lift.levelAt(t, 0), closeTo(math.pow(10, 6 / 20), 1e-6));
    });
  });

  group('in the edit', () {
    final a = _song();
    final n = (a.duration * _sr).round();

    (Float32List, RenderStats) run(
      ZaagOptions o, {
      SongVoice? voice,
      ZaagEdits? edits,
    }) {
      final plan = planKicks(a, 1, o, edits: edits);
      final music = _tone(n, 440);
      final kick = Float32List(_sr);
      for (var i = 0; i < _sr ~/ 2; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            math.exp(-12 * i / _sr) * math.sin(2 * math.pi * 60 * i / _sr);
      }
      final stats = renderZaag(music, _sr, plan, (_) => kick, o, voice: voice);
      return (music, stats);
    }

    double at1k(Float32List x, double from, double to) {
      var c = 0.0, s = 0.0;
      final a = (from * _sr).round(), b = (to * _sr).round();
      for (var i = a; i < b; i++) {
        c += x[2 * i] * math.cos(2 * math.pi * 1000 * i / _sr);
        s += x[2 * i] * math.sin(2 * math.pi * 1000 * i / _sr);
      }
      return 2 * math.sqrt(c * c + s * s) / (b - a);
    }

    test('without a voice, or with it off, nothing changes', () {
      final before = run(_plain()..vocalAhead = 0).$1;
      expect(run(_plain()).$1, before);
      expect(run(_plain()..vocalAhead = 0, voice: _voice(n)).$1, before);
    });

    test('the voice comes in under the kicks only, the kicks stay', () {
      final (plain, s0) = run(_plain());
      final (sung, s1) = run(_plain(), voice: _voice(n));
      expect(s1.kickCorrDb, closeTo(s0.kickCorrDb, 1e-9));
      expect(s1.carveDb, closeTo(s0.carveDb, 1e-9));
      final from = a.barStart(12), to = a.barStart(20);
      expect(at1k(plain, from, to), lessThan(2e-3));
      expect(at1k(sung, from, to), greaterThan(8e-3));
      expect(at1k(sung, 1, 5), lessThan(2e-3));
      // (Loudness is made up for in the master, for both alike.)
      final more = run(_plain()..vocalAhead = 9, voice: _voice(n)).$1;
      expect(at1k(more, from, to), greaterThan(2 * at1k(sung, from, to)));
    });
  });

  group('kept', () {
    test('with the settings; older ones get the new level', () {
      final o = ZaagOptions(vocalAhead: 5.5, vocalPump: VocalPump.strong);
      final r = ZaagOptions.fromJson(jsonDecode(jsonEncode(o.toJson())));
      expect((r.vocalAhead, r.vocalPump), (5.5, VocalPump.strong));
      final old = ZaagOptions.fromJson(
        ZaagOptions().toJson()
          ..remove('vocalAhead')
          ..remove('vocalPump'),
      );
      expect((old.vocalAhead, old.vocalPump), (3, VocalPump.off));
      expect(presetNamed('Uptempo'), isNotNull);
    });

    test('with a part\'s changes', () {
      const b = BlockEdit(vocalDb: -4, vocalPump: VocalPump.off);
      expect(b.isEmpty, isFalse);
      final r = BlockEdit.fromJson(jsonDecode(jsonEncode(b.toJson())));
      expect((r.vocalDb, r.vocalPump), (-4, VocalPump.off));
      expect(const BlockEdit(vocalPump: VocalPump.off).isEmpty, isFalse);
      expect(b.copyWith(vocalDb: 0, vocalPump: null).isEmpty, isTrue);
      expect(BlockEdit.fromJson({'vd': 40, 'vp': 'later'}).vocalDb, 9);
      expect(BlockEdit.fromJson({'vd': 40, 'vp': 'later'}).vocalPump, isNull);
    });
  });
}
