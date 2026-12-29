// Sums Zaagify's sound FX hits into the edit (see renderZaag): each hit at a
// level set against the drops (so it sits in the mix whatever the song's
// own level), its peaks under the kicks', ducked with the music under the
// kicks, and the song dipped a little under it (the kicks and percussion
// keep their level). Pure Dart: zaag_render.dart imports it.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_tape.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart' show GainCurve;

/// One placed, fitted sound FX hit: stereo PCM at the edit rate, unit gain,
/// starting at [startFrame] of the edit.
class SfxLayerHit {
  final int startFrame;
  final Float32List pcm;

  /// Its momentary-max K level (see [sfxLoudDb]), dB.
  final double loudDb;

  /// Level trim of its slot plus the user's level, dB.
  final double trimDb;

  /// How much of the music's duck under the kicks it follows (0..1).
  final double duckDepth;

  /// How far the song dips under it at its loudest, dB (0 = none).
  final double dipDb;

  const SfxLayerHit({
    required this.startFrame,
    required this.pcm,
    required this.loudDb,
    this.trimDb = 0,
    this.duckDepth = 0.3,
    this.dipDb = 0,
  });
}

/// What [mixSfxLayer] did: the drops' K level it set the hits against and
/// the gain (dB) each hit got.
class SfxMixReport {
  final double musicKDb;
  final List<double> gainDb;
  const SfxMixReport(this.musicKDb, this.gainDb);
}

/// The sound FX hits of one edit (pure data for renderZaag).
class SfxLayer {
  SfxLayer(this.hits);
  final List<SfxLayerHit> hits;
  bool get isEmpty => hits.isEmpty;

  /// Set by renderZaag.
  SfxMixReport? report;
}

/// The momentary-max level of a sound FX at its level 0 sits this far
/// under the drops' K level.
const kSfxUnderMusicDb = -3.0;

/// A hit's peak stays this far under the loudest kick peak (dB).
const kSfxPeakUnderKickDb = 1.0;

/// The most a hit is turned up where the music around it is louder than
/// the drops' average.
const kSfxMaxLiftDb = 3.0;

/// The most a hit is turned up to make up for its duck under the kicks.
const kSfxMaxDuckMakeUpDb = 4.0;

/// The BS.1770 K-weighting at [sr]: the head shelf, then the RLB high-pass
/// (as biquad coefficients b0, b1, b2, a1, a2), for any rate.
List<List<double>> sfxKWeightCoeffs(int sr) {
  final fs = sr.toDouble();
  // Stage 1: high shelf.
  var f0 = 1681.974450955533;
  const g = 3.999843853973347;
  var q = 0.7071752369554196;
  var k = math.tan(math.pi * f0 / fs);
  final vh = math.pow(10, g / 20).toDouble();
  final vb = math.pow(vh, 0.4996667741545416).toDouble();
  var a0 = 1 + k / q + k * k;
  final shelf = [
    (vh + vb * k / q + k * k) / a0,
    2 * (k * k - vh) / a0,
    (vh - vb * k / q + k * k) / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  ];
  // Stage 2: high-pass.
  f0 = 38.13547087602444;
  q = 0.5003270373238773;
  k = math.tan(math.pi * f0 / fs);
  a0 = 1 + k / q + k * k;
  final hp = [1.0, -2.0, 1.0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0];
  return [shelf, hp];
}

/// K-weighted power per frame of interleaved stereo [x] ((L² + R²) / 2).
Float64List sfxKPower(Float32List x, int sr) {
  final c = sfxKWeightCoeffs(sr);
  final n = x.length ~/ 2;
  final out = Float64List(n);
  for (var ch = 0; ch < 2; ch++) {
    // Two biquads in series (transposed direct form II).
    var z1a = 0.0, z2a = 0.0, z1b = 0.0, z2b = 0.0;
    final s = c[0], h = c[1];
    for (var i = 0; i < n; i++) {
      final v = x[2 * i + ch].toDouble();
      final y = s[0] * v + z1a;
      z1a = s[1] * v - s[3] * y + z2a;
      z2a = s[2] * v - s[4] * y;
      final w = h[0] * y + z1b;
      z1b = h[1] * y - h[3] * w + z2b;
      z2b = h[2] * y - h[4] * w;
      out[i] += 0.5 * w * w;
    }
  }
  return out;
}

double _db(double p) => 10 * math.log(math.max(p, 1e-20)) / math.ln10;

/// The momentary-max (400 ms windows, 100 ms hop) K-weighted level of
/// interleaved stereo [x], dB (a sound shorter than 400 ms: over its whole
/// length).
double sfxLoudDb(Float32List x, int sr) {
  final p = sfxKPower(x, sr);
  final n = p.length;
  if (n == 0) return -200;
  final win = math.min(n, (0.4 * sr).round());
  final hop = math.max(1, (0.1 * sr).round());
  var sum = 0.0;
  for (var i = 0; i < win; i++) {
    sum += p[i];
  }
  var best = sum;
  for (var a = hop; a + win <= n; a += hop) {
    sum = 0;
    for (var i = a; i < a + win; i++) {
      sum += p[i];
    }
    if (sum > best) best = sum;
  }
  return _db(best / win);
}

/// Adds [layer] to [music] (interleaved stereo at [sr], the mix before the
/// master gain): each hit [kSfxUnderMusicDb] (plus its trim) under the K
/// level of the [sections] where the kicks play (the cut-music [pauses]
/// left out), its peak [kSfxPeakUnderKickDb] under the loudest kick
/// ([kickTrack] times [kickGain]), following [duck] (the music's duck per
/// frame) by its depth (the level that takes made up), up to
/// [kSfxMaxLiftDb] louder where the music around it is louder than the
/// drops, with the song dipped under it by its dip (the kicks and
/// [percTrack] keep their level). Measured before any hit is added. [level]:
/// how loud the mixer plays them on top.
SfxMixReport mixSfxLayer(
  Float32List music,
  int sr,
  SfxLayer layer, {
  required Float32List duck,
  required List<Section> sections,
  required List<Pause> pauses,
  required Float32List kickTrack,
  required double kickGain,
  Float32List? percTrack,
  GainCurve? level,
}) {
  final frames = music.length ~/ 2;
  // 1. The drops' K level.
  final p = taped(() => sfxKPower(music, sr));
  final cut = Uint8List(frames);
  for (final q in pauses) {
    if (!q.cutMusic) continue;
    final a = (q.start * sr).round().clamp(0, frames);
    final b = (q.end * sr).round().clamp(0, frames);
    cut.fillRange(a, b, 1);
  }
  var sum = 0.0;
  var count = 0;
  for (final s in sections) {
    final a = (s.start * sr).round().clamp(0, frames);
    final b = (s.end * sr).round().clamp(0, frames);
    for (var i = a; i < b; i++) {
      if (cut[i] != 0) continue;
      sum += p[i];
      count++;
    }
  }
  if (count == 0) {
    for (var i = 0; i < frames; i++) {
      sum += p[i];
    }
    count = frames;
  }
  final musicKDb = _db(sum / math.max(1, count));

  var kickPeak = 0.0;
  for (var i = 0; i < kickTrack.length; i++) {
    final v = kickTrack[i].abs();
    if (v > kickPeak) kickPeak = v;
  }
  kickPeak *= kickGain.abs();

  final gains = <double>[];
  for (final h in layer.hits) {
    final n = h.pcm.length ~/ 2;
    var gDb = musicKDb + kSfxUnderMusicDb + h.trimDb - h.loudDb;
    // Not buried where the music is louder than the drops (a loud break,
    // a voice over a full drop): up to [kSfxMaxLiftDb] more, so it sits
    // as far under the music around it.
    {
      final a = h.startFrame.clamp(0, frames);
      final b = (h.startFrame + math.max(n, (0.4 * sr).round())).clamp(
        0,
        frames,
      );
      if (b > a) {
        var s = 0.0;
        for (var i = a; i < b; i++) {
          s += p[i];
        }
        final local = _db(s / (b - a));
        gDb += (local - musicKDb).clamp(0.0, kSfxMaxLiftDb);
      }
    }
    // The duck under the kicks takes level off a sustained sound (a voice
    // on a drop): made up, up to [kSfxMaxDuckMakeUpDb], so it still sits
    // at its level.
    if (h.duckDepth > 0) {
      var e = 0.0, ed = 0.0;
      for (var j = 0; j < n; j++) {
        final i = h.startFrame + j;
        if (i < 0 || i >= frames) continue;
        final x =
            h.pcm[2 * j] * h.pcm[2 * j] + h.pcm[2 * j + 1] * h.pcm[2 * j + 1];
        final d = 1 - (1 - duck[i]) * h.duckDepth;
        e += x;
        ed += x * d * d;
      }
      if (e > 0 && ed > 0) {
        gDb += math.min(
          kSfxMaxDuckMakeUpDb,
          -10 * math.log(ed / e) / math.ln10,
        );
      }
    }
    var peak = 0.0;
    for (var i = 0; i < h.pcm.length; i++) {
      final v = h.pcm[i].abs();
      if (v > peak) peak = v;
    }
    if (kickPeak > 0 && peak > 0) {
      final cap =
          20 * math.log(kickPeak / peak) / math.ln10 - kSfxPeakUnderKickDb;
      if (gDb > cap) gDb = cap;
    }
    gains.add(gDb);
    if (n == 0 || peak == 0) continue;
    final g = math.pow(10, gDb / 20).toDouble();
    // 2. The song dips under the hit, following the hit's own level (5 ms
    //    attack, 120 ms release), the kicks and percussion kept.
    if (h.dipDb > 0) {
      final env = Float32List(n);
      final up = 1 - math.exp(-1 / (0.005 * sr));
      final down = 1 - math.exp(-1 / (0.12 * sr));
      var e = 0.0, top = 0.0;
      for (var j = 0; j < n; j++) {
        final x = math.max(h.pcm[2 * j].abs(), h.pcm[2 * j + 1].abs());
        e += (x > e ? up : down) * (x - e);
        env[j] = e;
        if (e > top) top = e;
      }
      if (top > 0) {
        for (var j = 0; j < n; j++) {
          final i = h.startFrame + j;
          if (i < 0 || i >= frames) continue;
          final m = math.pow(10, -h.dipDb * env[j] / top / 20).toDouble();
          if (m == 1) continue;
          for (var ch = 0; ch < 2; ch++) {
            final k = 2 * i + ch;
            final keep =
                kickTrack[k] * kickGain +
                (percTrack == null ? 0 : percTrack[k]);
            music[k] = music[k] * m - keep * (m - 1);
          }
        }
      }
    }
    // 3. The hit, ducked with the music under the kicks.
    for (var j = 0; j < n; j++) {
      final i = h.startFrame + j;
      if (i < 0 || i >= frames) continue;
      final d = g * (1 - (1 - duck[i]) * h.duckDepth) * (level?.at(i) ?? 1);
      music[2 * i] += h.pcm[2 * j] * d;
      music[2 * i + 1] += h.pcm[2 * j + 1] * d;
    }
  }
  return SfxMixReport(musicKDb, gains);
}
