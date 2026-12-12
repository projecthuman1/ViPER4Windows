// The sound FX in the mix: without them the edit is exactly as before;
// with them nothing the mix measures moves, a hit sits at its level under
// the drops, the song dips under it but the kicks don't, and the input's
// level doesn't matter.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_mix.dart';

import 'zaag_plan_checks.dart';

const _sr = 22050;

/// 128 BPM: a quiet 16-bar intro, two 24-bar drops with a 16-bar break.
Analysis _song() => steadySong(128, [
  for (var b = 0; b < 16; b++) -34.0,
  for (var b = 0; b < 24; b++) -10.0,
  for (var b = 0; b < 16; b++) -28.0,
  for (var b = 0; b < 24; b++) -10.0,
  for (var b = 0; b < 8; b++) -34.0,
]);

/// Noise music with a 55 Hz bass, as loud per bar as [a] says.
Float32List _music(Analysis a, {double gain = 1}) {
  final n = (a.duration * _sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(7);
  var lp = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final bar = ((t - a.beats.first) / a.beatSec / 4 + 1e-6).floor().clamp(
      0,
      a.bars - 1,
    );
    final g = gain * math.pow(10, (a.barDb[bar] + 12) / 20).toDouble();
    final w = rnd.nextDouble() * 2 - 1;
    lp += 0.05 * (w - lp);
    x[2 * i] = x[2 * i + 1] =
        g * (0.05 * w + 0.8 * lp + 0.3 * math.sin(2 * math.pi * 55 * t));
  }
  return x;
}

Float32List _kick() {
  final k = Float32List((0.4 * _sr).round() * 2);
  for (var i = 0; i < k.length ~/ 2; i++) {
    final t = i / _sr;
    k[2 * i] = k[2 * i + 1] =
        math.exp(-t * 6) * math.sin(2 * math.pi * 50 * t) +
        0.1 * math.exp(-t * 40) * math.sin(2 * math.pi * 1200 * t);
  }
  return k;
}

/// A horn-like hit: [sec] of a 700 Hz saw-ish tone, quick attack, a
/// release at the end.
Float32List _horn({double sec = 0.6}) {
  final n = (sec * _sr).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final env = math.min(1.0, t / 0.01) * math.min(1.0, (sec - t) / 0.08);
    var v = 0.0;
    for (var h = 1; h <= 6; h++) {
      v += math.sin(2 * math.pi * 700 * h * t) / h;
    }
    x[2 * i] = x[2 * i + 1] = 0.4 * env * v;
  }
  return x;
}

SfxLayer _layer(double at, {double dip = 0, double trim = 0}) {
  final h = _horn();
  return SfxLayer([
    SfxLayerHit(
      startFrame: (at * _sr).round(),
      pcm: h,
      loudDb: sfxLoudDb(h, _sr),
      trimDb: trim,
      dipDb: dip,
    ),
  ]);
}

void main() {
  final a = _song();
  final o = preset('Hardstyle');
  final plan = planFor(a, o);
  final kick = _kick();
  final dry = _music(a);
  final drop = plan.kickSections.first;

  test('no sound FX, null or an empty layer: exactly the edit as before', () {
    final x = Float32List.fromList(dry);
    final s0 = renderZaag(x, _sr, plan, (_) => kick, o);
    final y = Float32List.fromList(dry);
    final s1 = renderZaag(y, _sr, plan, (_) => kick, o, sfx: null);
    final z = Float32List.fromList(dry);
    final empty = SfxLayer([]);
    final s2 = renderZaag(z, _sr, plan, (_) => kick, o, sfx: empty);
    expect(y, x);
    expect(z, x);
    expect(empty.report, isNull);
    for (final s in [s1, s2]) {
      expect(s.limOnHitDb, s0.limOnHitDb);
      expect(s.restGapLu, s0.restGapLu);
      expect(s.punchDb, s0.punchDb);
      expect(s.frames, s0.frames);
    }
  });

  test('with a hit, nothing the mix measures moves; it sits 3 dB under '
      'the drops', () {
    final x = Float32List.fromList(dry);
    final s0 = renderZaag(x, _sr, plan, (_) => kick, o);
    // In the break (no kicks: no duck, no limiting to speak of).
    final at = drop.end + 4 * plan.barSec;
    final layer = _layer(at);
    final y = Float32List.fromList(dry);
    final s1 = renderZaag(y, _sr, plan, (_) => kick, o, sfx: layer);
    expect(s1.rawHitK, s0.rawHitK);
    expect(s1.rawVoiceDb, s0.rawVoiceDb);
    expect(s1.rawResidueDb, s0.rawResidueDb);
    expect(s1.kickCorrDb, s0.kickCorrDb);
    expect(s1.carveDb, s0.carveDb);
    expect(s1.hpHz, s0.hpHz);
    expect(s1.masterTrimDb, s0.masterTrimDb);
    expect(s1.restCorrDb, s0.restCorrDb);
    expect(s1.kickTrackDb, s0.kickTrackDb);
    final r = layer.report!;
    // At its level under the drops, up to 3 dB more where the music around
    // it is louder than them.
    final base = r.musicKDb + kSfxUnderMusicDb - layer.hits.single.loudDb;
    expect(r.gainDb.single, inInclusiveRange(base, base + kSfxMaxLiftDb));
    // As it came out: the difference is the hit (and nothing else moved
    // outside it).
    final a0 = (at * _sr).round(), n = layer.hits.single.pcm.length ~/ 2;
    final diff = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      diff[2 * i] = y[2 * (a0 + i)] - x[2 * (a0 + i)];
      diff[2 * i + 1] = y[2 * (a0 + i) + 1] - x[2 * (a0 + i) + 1];
    }
    var outside = 0.0;
    for (var i = 0; i < (drop.end * _sr).round() * 2; i++) {
      outside = math.max(outside, (y[i] - x[i]).abs());
    }
    expect(outside, lessThan(1e-6));
    // The drops' K level in the edit.
    final p = sfxKPower(x, _sr);
    var sum = 0.0;
    var c = 0;
    for (final s in plan.kickSections) {
      for (var i = (s.start * _sr).round(); i < (s.end * _sr).round(); i++) {
        sum += p[i];
        c++;
      }
    }
    final dropsDb = 10 * math.log(sum / c) / math.ln10;
    var ls = 0.0;
    for (var i = a0; i < a0 + n; i++) {
      ls += p[i];
    }
    final localDb = 10 * math.log(ls / n) / math.ln10;
    final refDb = math.min(math.max(dropsDb, localDb), dropsDb + 3);
    expect(sfxLoudDb(diff, _sr) - refDb, closeTo(kSfxUnderMusicDb, 1.5));
  });

  test('in a drop: ducked with the music, its peak under the kicks', () {
    final x = Float32List.fromList(dry);
    renderZaag(x, _sr, plan, (_) => kick, o);
    final layer = _layer(drop.start + 2 * plan.barSec, trim: 30);
    final y = Float32List.fromList(dry);
    renderZaag(y, _sr, plan, (_) => kick, o, sfx: layer);
    // +30 dB asked: the kick's peak (less 1 dB) holds it.
    final r = layer.report!;
    final asked = r.musicKDb + kSfxUnderMusicDb + 30 - layer.hits.single.loudDb;
    expect(r.gainDb.single, lessThan(asked - 10));
    expect(y.every((v) => v.isFinite && v.abs() <= 1), isTrue);
  });

  test('the song dips under a hit, the kicks and percussion keep their '
      'level', () {
    final n = _sr * 2;
    final kickTrack = Float32List(2 * n);
    final perc = Float32List(2 * n);
    final song = Float32List(2 * n);
    final rnd = math.Random(2);
    for (var i = 0; i < n; i++) {
      final t = i / _sr;
      kickTrack[2 * i] = kickTrack[2 * i + 1] = math.sin(2 * math.pi * 50 * t);
      perc[2 * i] = perc[2 * i + 1] = 0.05 * (rnd.nextDouble() * 2 - 1);
      song[2 * i] = song[2 * i + 1] = 0.2 * math.sin(2 * math.pi * 300 * t);
    }
    Float32List mix(double dip, {bool withSong = true}) {
      final m = Float32List(2 * n);
      for (var i = 0; i < 2 * n; i++) {
        m[i] = (withSong ? song[i] : 0) + kickTrack[i] * 0.5 + perc[i];
      }
      mixSfxLayer(
        m,
        _sr,
        SfxLayer([
          SfxLayerHit(
            startFrame: _sr ~/ 2,
            pcm: _horn(),
            loudDb: sfxLoudDb(_horn(), _sr),
            dipDb: dip,
          ),
        ]),
        duck: Float32List(n)..fillRange(0, n, 1),
        sections: [const Section(0, 2)],
        pauses: const [],
        kickTrack: kickTrack,
        kickGain: 0.5,
        percTrack: perc,
      );
      return m;
    }

    // Without the song, the dip changes nothing: kicks and percussion
    // stay (up to float rounding).
    final plain = mix(0, withSong: false), dipped = mix(6, withSong: false);
    for (var i = 0; i < 2 * n; i++) {
      expect(dipped[i], closeTo(plain[i], 1e-5));
    }
    // With it, the song goes down under the hit (and not before it).
    final s0 = mix(0), s6 = mix(6);
    double rms(Float32List x, double from, double to) {
      var s = 0.0;
      final a = (from * _sr).round(), b = (to * _sr).round();
      for (var i = a; i < b; i++) {
        s += x[2 * i] * x[2 * i];
      }
      return math.sqrt(s / (b - a));
    }

    final d = Float32List(2 * n);
    for (var i = 0; i < 2 * n; i++) {
      d[i] = s0[i] - s6[i];
    }
    expect(rms(d, 0, 0.45), lessThan(1e-6));
    // At its loudest the song is about 6 dB down: half of it is gone.
    expect(rms(d, 0.7, 0.9) / (0.2 / math.sqrt2), closeTo(0.5, 0.08));
  });

  test('the input level does not matter', () {
    final at = drop.start + 2 * plan.barSec;
    final x = _music(a);
    renderZaag(x, _sr, plan, (_) => kick, o, sfx: _layer(at, dip: 3));
    final y = _music(a, gain: 0.5);
    renderZaag(y, _sr, plan, (_) => kick, o, sfx: _layer(at, dip: 3));
    var worst = 0.0;
    for (var i = 0; i < x.length; i++) {
      worst = math.max(worst, (x[i] - y[i]).abs());
    }
    expect(worst, lessThan(1e-3));
  });
}
