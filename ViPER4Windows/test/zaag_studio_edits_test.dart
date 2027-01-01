// What the Studio lays over an edit (effects, sounds, a beat, the effects of a
// track): kept and read back, moved along with its part, and what it does to
// the sound, which is nothing outside of where it was put.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_studio.dart';
import 'package:viper4windows/services/zaag/zaag_studio_fx.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';

const _sr = 48000, _beat = .35;

Float32List _noise(double sec) {
  final r = math.Random(1);
  return Float32List.fromList([
    for (var i = 0; i < 2 * (sec * _sr).round(); i++) .4 * r.nextDouble() - .2,
  ]);
}

void main() {
  final beats = EditBeats.of([for (var i = 0; i < 41; i++) i * _beat]);
  final all = StudioEdits.none
      .withBlocks(const [
        FxBlock(BlockFx.underwater, 16, 32, amount: .8),
        FxBlock(BlockFx.stutter, 30, 32, on: MixTrack.song),
      ])
      .withClips(const [
        SoundClip(sound: StudioSound.riser, at: 0, beats: 16, db: -3),
        SoundClip(file: 'a.mp3', name: 'Mine', at: 20, beats: 4, semi: 5),
      ])
      .withLoops([BeatLoop(16, 32, BeatPreset.busy.rows)])
      .withFx(MixTrack.kicks, FxPreset.dirty.fx);

  test('kept with the edit and read back; nothing adds nothing', () {
    final e = ZaagEdits.empty('x', 8).withStudio(all);
    expect(e.isEmpty, isFalse);
    expect(ZaagEdits.fromJson(e.toJson()).studio, all);
    expect(ZaagEdits.empty('x', 8).toJson().containsKey('studio'), isFalse);
    expect(all.files, {'a.mp3'});
  });

  test('a file name that leads elsewhere is not read', () {
    final j = all.toJson();
    final text = (j['sounds'] as List).cast<Map<String, Object?>>();
    for (final c in text) {
      if (c.containsKey('file')) c['file'] = r'..\..\secret.mp3';
    }
    expect(StudioEdits.fromJson(j).files, isNot(contains(contains('..'))));
  });

  test('a quick sweep at an end: no jump there, the same in between', () {
    final was = _noise(12);
    // (How much of it there is in a stretch: the level gone, dB, or how
    // rough it is.)
    double changed(FxBlock b, double at, double len) {
      final x = Float32List.fromList(was);
      playBlock(x, _sr, b, beats);
      var sum = 0.0, old = 0.0, now = 0.0;
      final to = (at + len) * _beat * _sr;
      for (var i = (at * _beat * _sr).round(); i < to; i++) {
        sum += (x[2 * i] - was[2 * i]) * (x[2 * i] - was[2 * i]);
        old += was[2 * i] * was[2 * i];
        now += x[2 * i] * x[2 * i];
      }
      return b.fx == BlockFx.crunch
          ? sum
          : (10 * math.log((now + 1e-9) / old) / math.ln10).abs();
    }

    for (final fx in BlockFx.values) {
      final hard = FxBlock(fx, 8, 16);
      final soft = hard.copyWith(smoothIn: true, smoothOut: true);
      expect(FxBlock.fromJson(soft.toJson())?.toJson(), soft.toJson());
      expect(changed(soft, 11.5, 1), changed(hard, 11.5, 1), reason: fx.name);
      if (fx.canEaseIn && fx != BlockFx.spin) {
        expect(
          changed(soft, 8.14, .1),
          lessThan(.5 * changed(hard, 8.14, .1)),
          reason: '${fx.name} start',
        );
      }
      if (fx.canEaseOut && fx != BlockFx.spin) {
        expect(
          changed(soft, 15.89, .1),
          lessThan(.5 * changed(hard, 15.89, .1)),
          reason: '${fx.name} end',
        );
      }
      if (!fx.canEaseIn && !fx.canEaseOut) {
        expect(changed(soft, 8, 8), changed(hard, 8, 8), reason: fx.name);
      }
    }
    expect(const FxBlock(BlockFx.radio, 0, 4).toJson(), isNot(contains('in')));
  });

  test('every effect of a stretch: only there, and never broken', () {
    final was = _noise(12);
    for (final fx in BlockFx.values) {
      final x = Float32List.fromList(was);
      playBlock(x, _sr, FxBlock(fx, 8, 16), beats);
      expect(
        x.every((v) => v.isFinite && v.abs() < 4),
        isTrue,
        reason: fx.name,
      );
      final from = 2 * (8 * _beat * _sr).floor() - 4;
      for (var i = 0; i < from; i++) {
        if (x[i] != was[i]) fail('${fx.name} changes what is before it');
      }
      var same = true;
      for (var i = from; i < x.length && same; i++) {
        same = x[i] == was[i];
      }
      expect(same, isFalse, reason: '${fx.name} does nothing');
      if (!fx.rings) {
        for (var i = 2 * (16 * _beat * _sr).ceil() + 2000; i < x.length; i++) {
          if ((x[i] - was[i]).abs() > 1e-3) {
            fail('${fx.name} changes what is after it');
          }
        }
      }
    }
  });

  test(
    'the effects of a track: plain is the same sound, every knob is heard',
    () {
      final was = _noise(3);
      final plain = Float32List.fromList(was);
      playFx(plain, _sr, TrackFx(const {}), beat: _beat);
      expect(plain, was);
      for (final k in FxKnob.values) {
        for (final v in {k.min, k.max}) {
          if (v == 0) continue;
          final x = Float32List.fromList(was);
          playFx(x, _sr, TrackFx(const {}).put(k, v), beat: _beat);
          expect(x.every((s) => s.isFinite && s.abs() < 6), isTrue);
          expect(x, isNot(was), reason: '${k.name} $v');
        }
      }
    },
  );

  test('every sound there is can be heard and ends', () {
    for (final s in StudioSound.values) {
      final x = makeSound(s, sec: 3, beat: _beat, sr: _sr);
      expect(x.any((v) => v.abs() > .05), isTrue, reason: s.name);
      expect(x.every((v) => v.isFinite && v.abs() <= 1.01), isTrue);
      expect(x.last.abs(), lessThan(.01), reason: s.name);
    }
  });

  test('a step of the beat on and off', () {
    const l = BeatLoop(0, 16, {});
    final on = l.toggle(BeatVoice.clap, 4);
    expect(on.plays(BeatVoice.clap, 4), isTrue);
    expect(on.toggle(BeatVoice.clap, 4).isEmpty, isTrue);
  });
}
