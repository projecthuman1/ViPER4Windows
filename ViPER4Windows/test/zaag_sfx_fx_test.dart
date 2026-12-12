// The sound FX audio: the echo on the beat, the effect at any rate (the
// width kept), cutting a hit to its place, its tail fitted to the room
// there, what a sound is like (transient, shape) and tuning it.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/voice_fx_dsp.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_fx.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_place.dart';

/// [frames] of stereo from [f] (seconds -> (left, right)).
Float32List _gen(int rate, double sec, (double, double) Function(double t) f) {
  final n = (sec * rate).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final (l, r) = f(i / rate);
    x[2 * i] = l;
    x[2 * i + 1] = r;
  }
  return x;
}

Float32List _mono(int rate, double sec, double Function(double t) f) =>
    _gen(rate, sec, (t) {
      final v = f(t);
      return (v, v);
    });

double _corr(Float32List x) {
  var sl = 0.0, sr = 0.0, sll = 0.0, srr = 0.0, slr = 0.0;
  final n = x.length ~/ 2;
  for (var i = 0; i < n; i++) {
    final l = x[2 * i], r = x[2 * i + 1];
    sl += l;
    sr += r;
    sll += l * l;
    srr += r * r;
    slr += l * r;
  }
  return (slr - sl * sr / n) /
      math.sqrt((sll - sl * sl / n) * (srr - sr * sr / n));
}

void main() {
  test('the echo snaps to a division of the beat', () {
    VoiceFxSettings echo(double ms) => VoiceFxSettings()
      ..on = true
      ..echoMs = ms
      ..echoFb = 0.4;
    // 150 BPM: a beat of 400 ms.
    expect(syncEchoToTempo(echo(260), 0.4).echoMs, closeTo(300, 1e-9));
    expect(syncEchoToTempo(echo(180), 0.4).echoMs, closeTo(200, 1e-9));
    expect(syncEchoToTempo(echo(1000), 0.4).echoMs, closeTo(800, 1e-9));
    expect(syncEchoToTempo(echo(90), 0.4).echoMs, closeTo(100, 1e-9));
    // 200 BPM: 300 ms; nothing over a second.
    expect(syncEchoToTempo(echo(420), 0.3).echoMs, closeTo(450, 1e-9));
    expect(syncEchoToTempo(echo(900), 0.3).echoMs, closeTo(600, 1e-9));
    // The rest stays, the original is untouched; no echo: as it was.
    final e = echo(250)..reverb = 0.3;
    final s = syncEchoToTempo(e, 0.4);
    expect(s.reverb, 0.3);
    expect(s.echoFb, 0.4);
    expect(e.echoMs, 250);
    final off = VoiceFxSettings()..on = true;
    expect(identical(syncEchoToTempo(off, 0.4), off), isTrue);
  });

  test('fitHit ends at keepFrames on silence, the fade going down', () {
    final x = _mono(1000, 1, (t) => 1);
    final y = fitHit(x, keepFrames: 600, fadeFrames: 100);
    expect(y.length, 1200);
    expect(y[2 * 599], closeTo(0, 1e-9));
    expect(y[0], 1);
    for (var i = 500; i < 599; i++) {
      expect(y[2 * (i + 1)], lessThanOrEqualTo(y[2 * i]));
    }
    expect(y[2 * 499], 1);
    // A head cut fades in and shortens it by as much.
    final h = fitHit(
      x,
      headFrames: 200,
      fadeInFrames: 30,
      keepFrames: 600,
      fadeFrames: 50,
    );
    expect(h.length, 800);
    expect(h[0], lessThan(0.1));
    expect(h[2 * 40], 1);
    // Longer than the sound: padded with silence.
    expect(fitHit(x, keepFrames: 1500, fadeFrames: 10).length, 3000);
  });

  test('fitFxToTail: the echo dies away in the room there', () {
    final fx = VoiceFxSettings()
      ..on = true
      ..echoMs = 300
      ..echoFb = 0.7
      ..echoMix = 0.6
      ..reverb = 0.4;
    for (final room in [0.4, 1.0, 2.0]) {
      final f = fitFxToTail(fx, room);
      expect(f.echoFb, lessThanOrEqualTo(fx.echoFb));
      expect(f.reverb, lessThanOrEqualTo(fx.reverb));
      expect(f.reverb, greaterThanOrEqualTo(0.35 * fx.reverb - 1e-9));
      // The last repeat in the room is 60 dB down.
      final repeats = (room / 0.3).floor();
      if (repeats >= 1) {
        expect(
          math.pow(f.echoFb, room / 0.3),
          lessThanOrEqualTo(1e-3 + 1e-9),
          reason: '$room',
        );
      }
      // Rendered: nothing left to speak of after the room.
      final x = _mono(44100, 0.1, (t) => math.sin(2 * math.pi * 440 * t));
      final y = renderSfxFx(x, f..reverb = 0, rate: 44100, maxTail: 4);
      final peak = y.fold<double>(0, (m, v) => math.max(m, v.abs()));
      var late = 0.0;
      final from = ((0.1 + room + 0.05) * 44100).round();
      for (var i = from; i < y.length ~/ 2; i++) {
        late = math.max(late, y[2 * i].abs());
      }
      expect(late, lessThan(peak * 0.01), reason: '$room');
    }
    // Already fits: itself.
    final short = VoiceFxSettings()
      ..on = true
      ..echoMs = 100
      ..echoFb = 0.2;
    expect(identical(fitFxToTail(short, 3), short), isTrue);
    // No room for one repeat: no feedback.
    expect(fitFxToTail(fx, 0.2).echoFb, 0);
  });

  test('renderSfxFx at 44.1 and 48 kHz: the tail added, the input kept '
      'when off, the width kept', () {
    final fx = VoiceFxSettings()
      ..on = true
      ..echoMs = 200
      ..echoFb = 0.3
      ..reverb = 0.3;
    for (final rate in [44100, 48000]) {
      final x = _mono(rate, 0.5, (t) => math.sin(2 * math.pi * 330 * t));
      final y = renderSfxFx(x, fx, rate: rate);
      expect(y.length, greaterThan(x.length));
      expect(
        y.length,
        lessThanOrEqualTo(
          x.length + 2 * ((fxTailSeconds(fx) + 0.1) * rate).round(),
        ),
      );
      // A limit on the tail.
      final z = renderSfxFx(x, fx, rate: rate, maxTail: 0.2);
      expect(z.length, lessThanOrEqualTo(x.length + 2 * (0.2 * rate).round()));
      // Off: the very list.
      final off = VoiceFxSettings()..echoMs = 300;
      expect(identical(renderSfxFx(x, off, rate: rate), x), isTrue);
    }
    // Two different channels stay different; near mono stays mono.
    final rnd = math.Random(3);
    final wide = _gen(
      44100,
      0.5,
      (t) => (rnd.nextDouble() * 2 - 1, rnd.nextDouble() * 2 - 1),
    );
    final echo = VoiceFxSettings()
      ..on = true
      ..echoMs = 150
      ..echoFb = 0.3;
    expect(_corr(renderSfxFx(wide, echo, rate: 44100)).abs(), lessThan(0.5));
    final mono = _mono(44100, 0.5, (t) => math.sin(2 * math.pi * 220 * t));
    expect(_corr(renderSfxFx(mono, echo, rate: 44100)), greaterThan(0.999));
  });

  test('the transient of a click after a soft lead-in', () {
    const rate = 44100;
    final rnd = math.Random(5);
    final x = _mono(rate, 0.8, (t) {
      final lead = t < 0.3 ? 0.01 * (rnd.nextDouble() * 2 - 1) : 0.0;
      final click = t >= 0.3
          ? math.exp(-(t - 0.3) * 30) * math.sin(2 * math.pi * 900 * t)
          : 0.0;
      return lead + click;
    });
    final info = measureSfx(x, x, rate);
    expect(info.onsetSec, closeTo(0.3, 0.005));
    expect(info.peakSec, closeTo(0.32, 0.03));
    expect(info.tailSec, 0);
  });

  test('shapes: a rising sweep is a riser, a decaying click a hit, '
      'syllables a phrase', () {
    const rate = 44100;
    final riser = _mono(rate, 3, (t) {
      final a = math.pow(10, (-30 + 30 * t / 3) / 20).toDouble();
      return a * math.sin(2 * math.pi * (200 + 300 * t) * t);
    });
    expect(measureSfx(riser, riser, rate).shape, SfxShape.riser);
    final click = _mono(
      rate,
      2,
      (t) => math.exp(-t * 6) * math.sin(2 * math.pi * 150 * t),
    );
    expect(measureSfx(click, click, rate).shape, SfxShape.hit);
    final short = _mono(rate, 0.6, (t) => math.sin(2 * math.pi * 500 * t));
    expect(measureSfx(short, short, rate).shape, SfxShape.hit);
    final words = _mono(rate, 2.2, (t) {
      final syl = (t * 4) % 1; // 4 syllables a second
      final env = syl < 0.7 ? math.sin(math.pi * syl / 0.7) : 0.0;
      return 0.5 *
          env *
          math.sin(2 * math.pi * (180 + 20 * math.sin(3 * t)) * t);
    });
    final w = measureSfx(words, words, rate);
    expect(w.shape, SfxShape.phrase);
    expect(w.bodySec, closeTo(2.2, 0.15));
    // With an effect: the tail is measured on the effect.
    final fx = VoiceFxSettings()
      ..on = true
      ..reverb = 0.5;
    final wet = renderSfxFx(words, fx, rate: rate);
    final m = measureSfx(words, wet, rate);
    expect(m.tailSec, greaterThan(0.3));
    expect(m.onsetSec, closeTo(w.onsetSec, 0.01));
    // A reverb or echo is not a delay, even when said to be.
    final echo = VoiceFxSettings()
      ..on = true
      ..echoMs = 120
      ..echoFb = 0.6
      ..echoMix = 0.9;
    final e = measureSfx(
      words,
      renderSfxFx(words, echo, rate: rate),
      rate,
      delayed: true,
    );
    expect(e.onsetSec, closeTo(w.onsetSec, 0.004));
    // A pitch shift reads behind: the times move with it.
    final up = VoiceFxSettings()
      ..on = true
      ..pitch = 5;
    final p = measureSfx(
      words,
      renderSfxFx(words, up, rate: rate),
      rate,
      delayed: true,
    );
    expect(p.onsetSec - w.onsetSec, inInclusiveRange(0.004, 0.08));
    expect(p.peakSec - w.peakSec, closeTo(p.onsetSec - w.onsetSec, 1e-9));
  });

  test('pitch: 440 Hz is an A; tuning lands it in the key', () {
    const rate = 44100;
    final a440 = _mono(rate, 0.5, (t) => 0.5 * math.sin(2 * math.pi * 440 * t));
    final p = sfxPitch(a440, rate)!;
    expect(p.pc, 9);
    expect(p.cents.abs(), lessThan(5));
    // 452 Hz is A + 47 cents.
    final sharp = sfxPitch(
      _mono(rate, 0.5, (t) => 0.5 * math.sin(2 * math.pi * 452 * t)),
      rate,
    )!;
    expect(sharp.pc, 9);
    expect(sharp.cents, closeTo(46.6, 3));
    // Noise has no pitch.
    final rnd = math.Random(1);
    expect(
      sfxPitch(_mono(rate, 0.5, (t) => rnd.nextDouble() * 2 - 1), rate),
      isNull,
    );
    // Into A minor: A stays; into B flat major A is a scale note, but the
    // root is a semitone up, so it goes there.
    expect(
      sfxTuneSemitones(p, const SongKey(9, true, 1), 0),
      closeTo(-p.cents / 100, 1e-9),
    );
    final toBb = sfxTuneSemitones(p, const SongKey(10, false, 1), 0);
    expect(toBb, closeTo(1 - p.cents / 100, 1e-9));
    // Into F major (root F, fifth C, both far): A, a scale note, stays.
    expect(
      sfxTuneSemitones(p, const SongKey(5, false, 1), 0),
      closeTo(-p.cents / 100, 1e-9),
    );
    // Every result is a note of the scale, in the song's tuning.
    for (var pc = 0; pc < 12; pc++) {
      for (final key in [
        const SongKey(0, false, 1),
        const SongKey(2, true, 1),
      ]) {
        final s = sfxTuneSemitones((pc: pc, cents: 20), key, -30);
        expect(s.abs(), lessThanOrEqualTo(6));
        final n = ((pc + 0.2 + s + 0.3 - key.root) % 12 + 12) % 12;
        final scale = key.minor
            ? [0, 2, 3, 5, 7, 8, 10]
            : [0, 2, 4, 5, 7, 9, 11];
        expect(
          scale.any((d) => (n - d).abs() < 1e-6 || (n - d - 12).abs() < 1e-6),
          isTrue,
          reason: '$pc $key: $s',
        );
      }
    }
  });

  test('resampleSemis: an octave up halves the length (and doubles the '
      'pitch)', () {
    const rate = 44100;
    final x = _mono(rate, 1, (t) => 0.5 * math.sin(2 * math.pi * 220 * t));
    final y = resampleSemis(x, 12);
    expect(y.length ~/ 2, closeTo(rate / 2, 2));
    expect(sfxPitch(y, rate)!.pc, 9);
    expect(identical(resampleSemis(x, 0), x), isTrue);
    expect(resampleSemis(x, -12).length ~/ 2, closeTo(rate * 2, 3));
  });

  test('silence trimmed at the edges; a silent sound is none', () {
    const rate = 44100;
    final x = _mono(
      rate,
      1,
      (t) => t > 0.2 && t < 0.6 ? math.sin(2 * math.pi * 300 * t) : 0,
    );
    final y = trimSfxSilence(x, rate)!;
    expect(y.length / 2 / rate, closeTo(0.412, 0.01));
    expect(trimSfxSilence(Float32List(2000), rate), isNull);
  });

  test('the momentary loudness of a sine is the same at any rate and '
      '6 dB up for twice the level', () {
    double at(int rate, double amp) => sfxLoudDb(
      _mono(rate, 1, (t) => amp * math.sin(2 * math.pi * 1000 * t)),
      rate,
    );
    expect(at(44100, 0.5), closeTo(at(48000, 0.5), 0.05));
    expect(at(44100, 1) - at(44100, 0.5), closeTo(6.02, 0.05));
    // A full-scale 1 kHz sine: -3 dB power plus the K curve's ~0.7 dB.
    expect(at(48000, 1), closeTo(-2.3, 0.3));
  });
}
