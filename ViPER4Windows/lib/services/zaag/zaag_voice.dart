// The singing of a song: where someone sings, and the voice itself, found in
// well under a second, so that Zaagify can bring it forward under the kicks
// without a stem model (that takes minutes).
//
// The middle and the sides of the stereo picture are read at a quarter of
// the rate (a voice sits under 5.5 kHz), both in one transform. Per frame, a
// small network ([VoiceNet]) reads how the sound is spread over 20 bands,
// how much of each band sits in the middle and how clear its tones are, and
// says how much of each band is voice and how sure it is that someone sings.
// The voice is the middle through those bands.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_stretch.dart' show FastFft;
import 'zaag_voice_net.dart';

/// The singing of a song.
class SongVoice {
  /// Its voice, mono, at a [down]th of the song's rate.
  final Float32List line;

  /// How sure it is that someone sings (0..1), per frame ([VoiceFrames.hop]
  /// samples of [line]).
  final Float32List sung;
  const SongVoice(this.line, this.sung);

  static const down = 4;
  static final none = SongVoice(Float32List(0), Float32List(0));

  bool get isEmpty => line.isEmpty;

  /// The voice at frame [i] of the song (a curve through four points).
  double at(int i) {
    final k = i >> 2;
    if (k < 1 || k + 2 >= line.length) return 0;
    final f = (i & 3) * 0.25;
    final a = line[k - 1], b = line[k], c = line[k + 1], d = line[k + 2];
    if (f == 0) return b;
    return b +
        0.5 *
            f *
            (c -
                a +
                f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)));
  }

  /// How sure it is that someone sings at frame [i] of the song.
  double sungAt(int i) {
    if (sung.isEmpty) return 0;
    final p = (i / (down * VoiceFrames.hop) - 1).clamp(0.0, sung.length - 1.0);
    final k = p.floor(), n = math.min(sung.length - 1, k + 1);
    return sung[k] + (sung[n] - sung[k]) * (p - k);
  }
}

/// The middle and side of [stereo] (interleaved) at a quarter of the rate.
(Float32List, Float32List) quarterMidSide(Float32List stereo) {
  const taps = 32;
  // A windowed sinc: flat to about 4.5 kHz, 60 dB down where 48 kHz folds.
  final h = Float64List(taps);
  var sum = 0.0;
  for (var i = 0; i < taps; i++) {
    final x = 2 * math.pi * 0.108 * (i - (taps - 1) / 2);
    final p = 2 * math.pi * i / (taps - 1);
    h[i] =
        math.sin(x) / x * (0.42 - 0.5 * math.cos(p) + 0.08 * math.cos(2 * p));
    sum += h[i];
  }
  // Two frames (four samples) at a time.
  final hv = Float32x4List(taps ~/ 2);
  for (var i = 0; i < taps; i += 2) {
    hv[i ~/ 2] = Float32x4(
      h[i] / sum,
      h[i] / sum,
      h[i + 1] / sum,
      h[i + 1] / sum,
    );
  }
  final frames = stereo.length ~/ 2, n = frames ~/ 4;
  final mid = Float32List(n), side = Float32List(n);
  // (The filter is centred on the frame: half of it lies before.)
  final padded = Float32List(((frames + 2 * taps + 3) ~/ 4) * 8);
  padded.setRange(taps, taps + 2 * frames, stereo);
  final v = Float32x4List.view(padded.buffer);
  for (var i = 0; i < n; i++) {
    var s = Float32x4.zero();
    final o = 2 * i;
    for (var k = 0; k < taps ~/ 2; k++) {
      s += v[o + k] * hv[k];
    }
    final l = s.x + s.z, r = s.y + s.w;
    mid[i] = 0.5 * (l + r);
    side[i] = 0.5 * (l - r);
  }
  return (mid, side);
}

/// The spectra of a song's middle ([re], [im]) and the power of its sides,
/// [bins] per frame from [VoiceFrames.lo] on.
class VoiceFrames {
  static const size = 512, hop = 256;

  /// The first and last bin in use (about 120 Hz to 5.5 kHz), and the first
  /// bin of each band (the last one's end after them).
  static const lo = 5, hi = 234, bins = hi - lo + 1;
  static const edges = [
    5, 8, 12, 16, 20, 25, 30, 36, 43, 51, 60, //
    70, 82, 95, 110, 127, 146, 167, 190, 213, 235,
  ];
  static const bands = 20;

  final int count;
  final Float32List re, im, side;
  VoiceFrames(this.count)
    : re = Float32List(count * bins),
      im = Float32List(count * bins),
      side = Float32List(count * bins);

  static final Float64List window = Float64List.fromList([
    // (Its square is a Hann window: whole again at half steps.)
    for (var i = 0; i < size; i++) math.sin(math.pi * (i + 0.5) / size),
  ]);

  /// Read from the middle and side at a quarter of the rate.
  factory VoiceFrames.of(Float32List mid, Float32List sides) {
    final count = mid.length < size ? 0 : (mid.length - size) ~/ hop + 1;
    final out = VoiceFrames(count);
    final fft = FastFft(size);
    final a = Float64List(size), b = Float64List(size);
    for (var f = 0; f < count; f++) {
      final o = f * hop;
      for (var i = 0; i < size; i++) {
        a[i] = mid[o + i] * window[i];
        b[i] = sides[o + i] * window[i];
      }
      fft.run(a, b);
      final q = f * bins;
      for (var k = 0; k < bins; k++) {
        final i = lo + k, j = size - i;
        out.re[q + k] = 0.5 * (a[i] + a[j]);
        out.im[q + k] = 0.5 * (b[i] - b[j]);
        final sr = 0.5 * (b[i] + b[j]), si = 0.5 * (a[j] - a[i]);
        out.side[q + k] = sr * sr + si * si;
      }
    }
    return out;
  }
}

/// What the network hears of a song, [size] numbers a frame.
class VoiceFeatures {
  static const around = [-6, -3, -1, 1, 3, 6];
  static const size = (3 + 6 + 2) * VoiceFrames.bands;

  /// Frames to each side that the long view takes in (about a second in
  /// all).
  static const long = 23;

  static Float32List of(VoiceFrames x) {
    const bands = VoiceFrames.bands, bins = VoiceFrames.bins;
    final n = x.count;
    final level = Float32List(n * bands);
    final wide = Float32List(n * bands), clear = Float32List(n * bands);
    var total = 0.0;
    for (var f = 0; f < n; f++) {
      final q = f * bins;
      for (var b = 0; b < bands; b++) {
        var m = 0.0, s = 0.0, top = 0.0;
        final k0 = VoiceFrames.edges[b] - VoiceFrames.lo;
        final k1 = VoiceFrames.edges[b + 1] - VoiceFrames.lo;
        for (var k = q + k0; k < q + k1; k++) {
          final p = x.re[k] * x.re[k] + x.im[k] * x.im[k];
          m += p;
          s += x.side[k];
          if (p > top) top = p;
        }
        total += m;
        final i = f * bands + b;
        level[i] = m / (k1 - k0);
        wide[i] = (math.log((s + 1e-9) / (m + 1e-9)) / 3).clamp(-2.0, 1.0);
        clear[i] = m <= 1e-12 ? 0 : top / m;
      }
    }
    // (Against the song's own level: how loud it was saved says nothing.)
    final ref = n == 0 ? 0.0 : math.log(total / (n * bands) + 1e-9);
    for (var i = 0; i < level.length; i++) {
      level[i] = ((math.log(level[i] + 1e-9) - ref) / 3).clamp(-3.0, 2.0);
    }
    // The mean and spread of each band over the long view.
    final mean = Float32List(n * bands), spread = Float32List(n * bands);
    for (var b = 0; b < bands; b++) {
      var s = 0.0, s2 = 0.0, c = 0;
      for (var f = -long; f < n; f++) {
        if (f + long < n) {
          final v = level[(f + long) * bands + b];
          s += v;
          s2 += v * v;
          c++;
        }
        if (f > long) {
          final v = level[(f - long - 1) * bands + b];
          s -= v;
          s2 -= v * v;
          c--;
        }
        if (f < 0 || c == 0) continue;
        final m = s / c;
        mean[f * bands + b] = m;
        spread[f * bands + b] = math.sqrt(math.max(0.0, s2 / c - m * m));
      }
    }
    final out = Float32List(n * size);
    for (var f = 0; f < n; f++) {
      var o = f * size;
      final i = f * bands;
      for (var b = 0; b < bands; b++) {
        out[o++] = level[i + b];
      }
      for (var b = 0; b < bands; b++) {
        out[o++] = wide[i + b];
      }
      for (var b = 0; b < bands; b++) {
        out[o++] = clear[i + b];
      }
      for (final d in around) {
        final j = (f + d).clamp(0, n - 1) * bands;
        for (var b = 0; b < bands; b++) {
          out[o++] = level[j + b];
        }
      }
      for (var b = 0; b < bands; b++) {
        out[o++] = mean[i + b];
      }
      for (var b = 0; b < bands; b++) {
        out[o++] = spread[i + b];
      }
    }
    return out;
  }
}

/// A small network of three layers: [VoiceFeatures.size] numbers in, two
/// layers of [hidden], and out the share of the voice in each band and, last,
/// how sure it is that someone sings (0..1 all).
class VoiceNet {
  static const hidden = 32, outs = VoiceFrames.bands + 1;
  static const inputs = VoiceFeatures.size;
  static const count =
      (inputs + 1) * hidden + (hidden + 1) * hidden + (hidden + 1) * outs;

  /// Row after row (one per output of a layer, its bias last), layer after
  /// layer.
  final Float32List weights;
  VoiceNet(this.weights) : assert(weights.length == count);

  /// The one that comes with the app.
  static final VoiceNet own = VoiceNet.packed(kVoiceNet);

  /// From text: the largest weight, then every weight as a 16-bit share of
  /// it.
  factory VoiceNet.packed(String text) {
    final b = ByteData.sublistView(base64Decode(text));
    final top = b.getFloat32(0, Endian.little) / 32767;
    final w = Float32List((b.lengthInBytes - 4) ~/ 2);
    for (var i = 0; i < w.length; i++) {
      w[i] = b.getInt16(4 + 2 * i, Endian.little) * top;
    }
    return VoiceNet(w);
  }

  Float32List run(Float32List x) {
    final n = x.length ~/ inputs;
    final out = Float32List(n * outs);
    // (Rows on whole vectors.)
    Float32x4List rows(int from, int ins, int outs) {
      final w = ins ~/ 4;
      final r = Float32x4List(w * outs);
      for (var o = 0; o < outs; o++) {
        for (var k = 0; k < w; k++) {
          final i = from + o * (ins + 1) + 4 * k;
          r[o * w + k] = Float32x4(
            weights[i],
            weights[i + 1],
            weights[i + 2],
            weights[i + 3],
          );
        }
      }
      return r;
    }

    const at2 = (inputs + 1) * hidden, at3 = at2 + (hidden + 1) * hidden;
    final w1 = rows(0, inputs, hidden);
    final w2 = rows(at2, hidden, hidden);
    final w3 = rows(at3, hidden, outs);
    final xs = Float32x4List.view(x.buffer, x.offsetInBytes, x.length ~/ 4);
    final a = Float32List(hidden), b = Float32List(hidden);
    final av = Float32x4List.view(a.buffer), bv = Float32x4List.view(b.buffer);
    double dot(Float32x4List w, int row, Float32x4List v, int from, int len) {
      var s = Float32x4.zero();
      final r = row * len;
      for (var k = 0; k < len; k++) {
        s += w[r + k] * v[from + k];
      }
      return s.x + s.y + s.z + s.w;
    }

    double bend(double v) => v > 0 ? v : 0.1 * v;
    for (var f = 0; f < n; f++) {
      for (var o = 0; o < hidden; o++) {
        a[o] = bend(
          dot(w1, o, xs, f * inputs ~/ 4, inputs ~/ 4) +
              weights[o * (inputs + 1) + inputs],
        );
      }
      for (var o = 0; o < hidden; o++) {
        b[o] = bend(
          dot(w2, o, av, 0, hidden ~/ 4) +
              weights[at2 + o * (hidden + 1) + hidden],
        );
      }
      for (var o = 0; o < outs; o++) {
        final v =
            dot(w3, o, bv, 0, hidden ~/ 4) +
            weights[at3 + o * (hidden + 1) + hidden];
        out[f * outs + o] = 1 / (1 + math.exp(-v));
      }
    }
    return out;
  }
}

/// The singing of [stereo] (interleaved).
SongVoice findVoice(Float32List stereo, {VoiceNet? net}) {
  net ??= VoiceNet.own;
  const size = VoiceFrames.size, hop = VoiceFrames.hop;
  const bins = VoiceFrames.bins, bands = VoiceFrames.bands;
  final (mid, side) = quarterMidSide(stereo);
  final x = VoiceFrames.of(mid, side);
  if (x.count < 2) return SongVoice.none;
  final heard = net.run(VoiceFeatures.of(x));
  final sung = Float32List(x.count);
  // How much of a band's gain each bin takes from the band under it: the
  // gains run in straight lines from band to band.
  final low = Int32List(bins);
  final part = Float32List(bins);
  double centre(int b) =>
      (VoiceFrames.edges[b] + VoiceFrames.edges[b + 1] - 1) / 2 -
      VoiceFrames.lo;
  for (var k = 0, b = 0; k < bins; k++) {
    while (b < bands - 2 && k > centre(b + 1)) {
      b++;
    }
    low[k] = b;
    part[k] = ((k - centre(b)) / (centre(b + 1) - centre(b))).clamp(0.0, 1.0);
  }
  final fft = FastFft(size);
  final a = Float64List(size), b = Float64List(size);
  final sum = Float32List(mid.length);
  final window = VoiceFrames.window;
  for (var f = 0; f < x.count; f++) {
    final g = f * VoiceNet.outs, q = f * bins;
    sung[f] = heard[g + bands];
    a.fillRange(0, size, 0);
    b.fillRange(0, size, 0);
    for (var k = 0; k < bins; k++) {
      final re = x.re[q + k], im = x.im[q + k];
      final p = re * re + im * im;
      // What the sides have too is not in the middle. (Square roots of the
      // shares: shares of the power, played as levels.)
      final c = p <= 1e-14
          ? 0.0
          : math.max(0.0, 1 - math.sqrt(x.side[q + k] / p));
      final l = low[k];
      final own = heard[g + l] + (heard[g + l + 1] - heard[g + l]) * part[k];
      final v = math.sqrt(c * own) / size;
      final i = VoiceFrames.lo + k, j = size - i;
      // (Back in time: the transform with the parts swapped.)
      a[i] = im * v;
      b[i] = re * v;
      a[j] = -im * v;
      b[j] = re * v;
    }
    fft.run(a, b);
    final o = f * hop;
    for (var i = 0; i < size; i++) {
      sum[o + i] += b[i] * window[i];
    }
  }
  return SongVoice(sum, sung);
}
