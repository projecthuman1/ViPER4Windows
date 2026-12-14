// The song's time-stretch (zaag_stretch.dart, and decodeSong): the timeline
// is exact (hits at t / ratio), notes keep their pitch (a voice with
// vibrato, a sub held under kicks, a moving bass line), clicks come out
// whole without pre-echo, a stereo pad keeps its image, noise and tones
// moving through the bass keep their level. Through ffmpeg: the resampling
// and the stretch split the speed as before.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_stretch.dart';

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
const _sr = 44100;

void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final a = -2 * math.pi / len;
    final wr = math.cos(a), wi = math.sin(a);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var j = 0; j < len ~/ 2; j++) {
        final k = i + j + len ~/ 2;
        final vr = re[k] * cr - im[k] * ci, vi = re[k] * ci + im[k] * cr;
        re[k] = re[i + j] - vr;
        im[k] = im[i + j] - vi;
        re[i + j] += vr;
        im[i + j] += vi;
        final t = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = t;
      }
    }
  }
}

double _db(double p) => 10 * math.log(p) / math.ln10;
double _cents(double a, double b) => 1200 * math.log(a / b) / math.ln2;

/// Stereo [x] to mono.
Float64List _mono(Float32List x) {
  final o = Float64List(x.length ~/ 2);
  for (var i = 0; i < o.length; i++) {
    o[i] = (x[2 * i] + x[2 * i + 1]) / 2;
  }
  return o;
}

/// The same [v(t)] on both channels, [dur] s.
Float32List _signal(double dur, double Function(double t) v) {
  final n = (dur * _sr).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    x[2 * i] = x[2 * i + 1] = v(i / _sr);
  }
  return x;
}

/// The peak frequency of [x] from sample [s] to [e] near [hz] (+-15 %): a
/// Hann window over them, zero-padded to 2^18, the peak refined on the log
/// spectrum.
double _peakHz(Float64List x, int s, int e, double hz) {
  const n = 1 << 18;
  final re = Float64List(n), im = Float64List(n);
  final len = math.min(e - s, n);
  for (var i = 0; i < len; i++) {
    re[i] = x[s + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / len));
  }
  _fft(re, im);
  double m(int i) => math.log(re[i] * re[i] + im[i] * im[i] + 1e-30);
  final lo = (hz * 0.85 * n / _sr).floor(), hi = (hz * 1.15 * n / _sr).ceil();
  var k = lo;
  for (var i = lo; i <= hi; i++) {
    if (m(i) > m(k)) k = i;
  }
  final a = m(k - 1), b = m(k), c = m(k + 1);
  return (k + 0.5 * (a - c) / (a - 2 * b + c)) * _sr / n;
}

/// YIN pitch track of [x] (at [rate]) every [hop] samples, 60-900 Hz.
List<double> _yin(Float64List x, int rate, int hop) {
  final maxL = (rate / 60).ceil(), minL = (rate / 900).floor();
  final w = maxL + 32;
  final d = Float64List(maxL + 2), c = Float64List(maxL + 2);
  final out = <double>[];
  for (var s = 0; s + w + maxL + 2 < x.length; s += hop) {
    var run = 0.0;
    c[0] = 1;
    for (var l = 1; l <= maxL + 1; l++) {
      var acc = 0.0;
      for (var i = s; i < s + w; i++) {
        final v = x[i] - x[i + l];
        acc += v * v;
      }
      d[l] = acc;
      run += acc;
      c[l] = run > 0 ? acc * l / run : 1;
    }
    var tau = -1;
    for (var l = minL; l <= maxL && tau < 0; l++) {
      if (c[l] < 0.15) {
        while (l + 1 <= maxL && c[l + 1] < c[l]) {
          l++;
        }
        tau = l;
      }
    }
    if (tau < 0) {
      out.add(double.nan);
      continue;
    }
    final a = c[tau - 1], b = c[tau], cc = c[tau + 1];
    final den = a - 2 * b + cc;
    out.add(rate / (den != 0 ? tau + 0.5 * (a - cc) / den : tau.toDouble()));
  }
  return out;
}

/// A kick every 0.5 s from 0 (its body falling from about 150 Hz onto
/// 55 Hz, a 3 kHz click), and with [bass] a held 32.7 Hz bass (C1).
Float32List _kicks({required bool bass, double dur = 12}) => _signal(dur, (t) {
  final u = t % 0.5;
  return 0.5 *
          math.exp(-u / 0.08) *
          math.sin(2 * math.pi * (55 * u + 0.95 * (1 - math.exp(-u / 0.01)))) +
      0.3 * math.exp(-u / 0.004) * math.sin(2 * math.pi * 3000 * u) +
      (bass ? 0.2 * math.sin(2 * math.pi * 32.7 * t) : 0);
});

/// Per hit of [x] (a hit every [per] s from 0): when its low end (45-100
/// Hz) comes in: its envelope's first time halfway from the low before it
/// to its peak, s.
List<double> _kickOnsets(Float32List x, double per) {
  Float64List smooth(Float64List y0, double f, int passes, {bool hp = false}) {
    final y = Float64List.fromList(y0);
    final a = math.exp(-2 * math.pi * f / _sr);
    for (var pass = 0; pass < passes; pass++) {
      var v = 0.0;
      for (var j = 0; j < y.length; j++) {
        final i = pass.isEven ? j : y.length - 1 - j;
        v = (1 - a) * y[i] + a * v;
        y[i] = hp ? y[i] - v : v;
      }
    }
    return y;
  }

  final b = smooth(smooth(_mono(x), 100, 4), 45, 4, hp: true);
  for (var i = 0; i < b.length; i++) {
    b[i] = b[i].abs();
  }
  final e = smooth(b, 40, 2);
  final out = <double>[];
  for (var k = 1; (k + 1) * per * _sr < e.length; k++) {
    final s = ((k - 0.4) * per * _sr).round();
    final en = ((k + 0.4) * per * _sr).round();
    var lo = double.infinity, hi = 0.0, hiAt = s;
    for (var i = s; i < en; i++) {
      if (e[i] > hi) {
        hi = e[i];
        hiAt = i;
      }
    }
    for (var i = s; i < hiAt; i++) {
      if (e[i] < lo) lo = e[i];
    }
    var t = hiAt;
    for (var i = hiAt; i > s; i--) {
      if (e[i] < (lo + hi) / 2) {
        t = i;
        break;
      }
    }
    out.add(t / _sr);
  }
  return out;
}

/// Pink noise (Paul Kellet's filter), its own on each channel, [dur] s.
Float32List _pink(double dur) {
  final n = (dur * _sr).round();
  final x = Float32List(2 * n);
  for (var c = 0; c < 2; c++) {
    final rnd = math.Random(7 + c);
    var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0;
    for (var i = 0; i < n; i++) {
      final w = rnd.nextDouble() * 2 - 1;
      b0 = 0.99886 * b0 + w * 0.0555179;
      b1 = 0.99332 * b1 + w * 0.0750759;
      b2 = 0.96900 * b2 + w * 0.1538520;
      b3 = 0.86650 * b3 + w * 0.3104856;
      b4 = 0.55000 * b4 + w * 0.5329522;
      b5 = -0.7616 * b5 - w * 0.0168980;
      x[2 * i + c] = 0.05 * (b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362);
      b6 = w * 0.115926;
    }
  }
  return x;
}

/// The averaged power spectrum of [x] (Hann, 8192, half overlap, from 1 s
/// to 1 s before the end).
Float64List _psd(Float64List x) {
  const n = 8192;
  final out = Float64List(n ~/ 2);
  var count = 0;
  for (var s = _sr; s + n <= x.length - _sr; s += n ~/ 2) {
    final re = Float64List(n), im = Float64List(n);
    for (var i = 0; i < n; i++) {
      re[i] = x[s + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / n));
    }
    _fft(re, im);
    for (var i = 0; i < n ~/ 2; i++) {
      out[i] += re[i] * re[i] + im[i] * im[i];
    }
    count++;
  }
  for (var i = 0; i < n ~/ 2; i++) {
    out[i] /= count;
  }
  return out;
}

void main() {
  group('timeStretch', () {
    test('input time t plays at t / ratio; at 1 it is the input', () {
      final rnd = math.Random(1);
      final x = _signal(3, (t) => 0.3 * (rnd.nextDouble() * 2 - 1));
      for (final r in [0.8, 0.9375, 1.07, 1.255]) {
        expect(timeStretch(x, _sr, r).length, 2 * (x.length ~/ 2 / r).round());
      }
      final y = timeStretch(x, _sr, 1);
      var e = 0.0, ex = 0.0;
      for (var i = 0; i < x.length; i++) {
        e += (y[i] - x[i]) * (y[i] - x[i]);
        ex += x[i] * x[i];
      }
      expect(_db(e / ex), lessThan(-90));
      expect(timeStretch(Float32List(0), _sr, 0.9), isEmpty);
    });

    // Sub notes keep their pitch (plain atempo played them up to a
    // semitone off; the old join kept them within about 2 cents).
    for (final r in [0.8, 0.9375, 1.07, 1.255]) {
      test('30-80 Hz on their notes at $r', () {
        for (final f in [30.0, 41.0, 49.1, 53.1, 80.0]) {
          final y = _mono(
            timeStretch(
              _signal(
                8,
                (t) =>
                    0.4 * math.sin(2 * math.pi * f * t) +
                    0.2 * math.sin(2 * math.pi * 392 * t),
              ),
              _sr,
              r,
            ),
          );
          final c = _cents(_peakHz(y, _sr, y.length - _sr, f), f);
          expect(c.abs(), lessThan(1), reason: '$f Hz: $c c');
        }
      });
    }

    // A voice with vibrato (220 Hz, +-40 cents at 5.5 Hz, 25 harmonics with
    // two formants): its pitch (YIN, every 5 ms) follows the slowed
    // vibrato, within 1.4 cents RMS (the tracker's own error on the input
    // is 1.1; atempo with the join read 1.7-2.0).
    for (final r in [0.8, 0.9375, 1.07]) {
      test('a voice with vibrato keeps its pitch at $r', () {
        final ph = Float64List(26);
        final x = _signal(6, (t) {
          final f =
              220 * math.pow(2, 40 / 1200 * math.sin(2 * math.pi * 5.5 * t));
          var v = 0.0;
          for (var h = 1; h <= 25; h++) {
            ph[h] += 2 * math.pi * f * h / _sr;
            final fh = f * h;
            final form =
                1 +
                3 * math.exp(-math.pow((fh - 700) / 200, 2)) +
                2 * math.exp(-math.pow((fh - 1200) / 250, 2));
            v += form / h * math.sin(ph[h]);
          }
          return 0.08 * v;
        });
        final m = _mono(timeStretch(x, _sr, r));
        // At 22.05 kHz.
        final d = Float64List(m.length ~/ 2);
        for (var i = 0; i < d.length; i++) {
          d[i] = 0.5 * (m[2 * i] + m[2 * i + 1]);
        }
        const rate = _sr ~/ 2, hop = 110;
        final track = _yin(d, rate, hop);
        // Against the vibrato slowed down, with the best time offset (the
        // tracker's own delay).
        var best = double.infinity;
        for (var off = -20.0; off <= 20; off += 0.5) {
          var s2 = 0.0, cnt = 0;
          for (var k = 0; k < track.length; k++) {
            final tIn = ((k * hop + 220) / rate + off / 1000) * r;
            if (tIn < 0.5 || tIn > 5.5 || track[k].isNaN) continue;
            final want =
                220 *
                math.pow(2, 40 / 1200 * math.sin(2 * math.pi * 5.5 * tIn));
            final c = _cents(track[k], want.toDouble());
            s2 += c * c;
            cnt++;
          }
          expect(cnt, greaterThan(400));
          best = math.min(best, math.sqrt(s2 / cnt));
        }
        expect(best, lessThan(1.4));
      });
    }

    // A held sub under kicks keeps its pitch (taken into the kick's peak,
    // two bins away, it slipped by about 8 cents; the old join, 3-10).
    for (final r in [0.8, 0.9375, 1.07]) {
      test('a sub held under kicks stays in tune at $r', () {
        final y = _mono(timeStretch(_kicks(bass: true), _sr, r));
        final c = _cents(_peakHz(y, _sr, y.length - _sr, 32.7), 32.7);
        expect(c.abs(), lessThan(1), reason: '$c c');
      });
    }

    // A moving bass line, a note every quarter bar (46.2, 49.0, 36.7 and
    // 32.7 Hz, each with its 2nd-4th harmonics), a 70 Hz tone 6 dB under it
    // and pink noise: each note within 4 cents (the mean over its times,
    // each read on the middle 60 % of the note).
    for (final r in [0.8, 0.9375, 1.07]) {
      test('a moving bass line on its notes at $r', () {
        const notes = [46.2, 49.0, 36.7, 32.7], q = 1.875 / 4;
        final noise = _pink(16);
        var ph = 0.0;
        final x = _signal(16, (t) {
          ph += 2 * math.pi * notes[(t / q).floor() % 4] / _sr;
          var v = 0.0;
          for (var h = 1; h <= 4; h++) {
            v += [1, 0.5, 0.33, 0.25][h - 1] * math.sin(h * ph);
          }
          return 0.4 * v + 0.2 * math.sin(2 * math.pi * 70 * t);
        });
        for (var i = 0; i < x.length; i++) {
          x[i] += 0.8 * noise[i];
        }
        final y = _mono(timeStretch(x, _sr, r));
        final cents = [for (final _ in notes) <double>[]];
        for (var i = 2; (i + 1) * q / r < y.length / _sr - 0.5; i++) {
          final s = ((i + 0.2) * q / r * _sr).round();
          final e = ((i + 0.8) * q / r * _sr).round();
          final hz = notes[i % 4];
          cents[i % 4].add(_cents(_peakHz(y, s, e, hz), hz));
        }
        for (var k = 0; k < notes.length; k++) {
          final mean = cents[k].reduce((a, b) => a + b) / cents[k].length;
          expect(mean.abs(), lessThan(4), reason: '${notes[k]} Hz: $mean c');
        }
      });
    }

    // Clicks (a 1 ms noise burst, 3 ms decay, every 0.5 s): each comes in
    // within 0.5 ms of its time / ratio (atempo: 20-30 ms early, 1-13 ms
    // apart from hit to hit), whole: the 50 ms before it hold 25 dB less
    // than its first 20 ms at worst, 30 dB less on the median (a phase
    // vocoder smears it over its frame; atempo at worst 8-22 dB).
    for (final r in [0.8, 0.9375, 0.97, 1.07]) {
      test('clicks at their time / ratio, without pre-echo, at $r', () {
        const dur = 10.0;
        final n = (dur * _sr).round();
        final x = Float32List(2 * n);
        final rnd = math.Random(3);
        final starts = <int>[];
        for (var t0 = 0.25; t0 < dur - 0.1; t0 += 0.5) {
          final s = (t0 * _sr).round();
          starts.add(s);
          for (var i = 0; i < 0.03 * _sr; i++) {
            final v =
                0.8 * math.exp(-i / (0.003 * _sr)) * (rnd.nextDouble() * 2 - 1);
            x[2 * (s + i)] = x[2 * (s + i) + 1] = v;
          }
        }
        final y = _mono(timeStretch(x, _sr, r));
        final pre = <double>[];
        for (final s in starts) {
          final e = s / r;
          final a = (e - 0.03 * _sr).round(), b = (e + 0.03 * _sr).round();
          if (b >= y.length) continue;
          var pk = 0.0;
          for (var i = a; i < b; i++) {
            pk = math.max(pk, y[i].abs());
          }
          var on = a;
          while (y[on].abs() < 0.3 * pk) {
            on++;
          }
          expect((on - e).abs() / _sr * 1000, lessThan(0.5), reason: '$s');
          var ePre = 0.0, eHit = 0.0;
          for (var i = on - 2205; i < on - 44; i++) {
            ePre += y[i] * y[i];
          }
          for (var i = on; i < on + 882; i++) {
            eHit += y[i] * y[i];
          }
          pre.add(_db(ePre / eHit + 1e-12));
        }
        pre.sort();
        expect(pre.last, lessThan(-25), reason: '$pre');
        expect(pre[pre.length ~/ 2], lessThan(-30), reason: '$pre');
      });
    }

    // A kick's low end comes in at its time / ratio, with and without a
    // held bass under it (the old join: up to 23 ms off).
    test('a kick\'s low end lands at its time / ratio', () {
      for (final bass in [false, true]) {
        final x = _kicks(bass: bass);
        final xi = _kickOnsets(x, 0.5);
        for (final r in [0.8, 0.9375, 1.07]) {
          final xo = _kickOnsets(timeStretch(x, _sr, r), 0.5 / r);
          for (var k = 0; k < math.min(xi.length, xo.length); k++) {
            final d = (xo[k] - xi[k] / r) * 1000;
            expect(
              d.abs(),
              lessThan(bass ? 4 : 1),
              reason: '${bass ? 'bass' : 'dry'} $r, hit $k',
            );
          }
        }
      }
    });

    // A wide stereo pad (Am7, 8 harmonics a note, each partial with its own
    // left-right phase and level): every partial keeps its left-right phase
    // (within 2 degrees), its level steady (no wobble; atempo: about 1 dB on
    // the median) and no energy smeared between the partials (atempo: 25 dB
    // more).
    test('a stereo pad keeps its image and its partials', () {
      final rnd = math.Random(11);
      final parts = <(double, double, double, double, double)>[
        for (final f in [110.0, 130.81, 164.81, 196.0])
          for (var h = 1; h <= 8; h++)
            (
              f * h,
              0.06 / h,
              rnd.nextDouble() * 2 * math.pi,
              (rnd.nextDouble() - 0.5) * math.pi,
              0.7 + 0.6 * rnd.nextDouble(),
            ),
      ];
      const dur = 8.0;
      final n = (dur * _sr).round();
      final x = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        var l = 0.0, r = 0.0;
        for (final (hz, a, ph, ipd, bal) in parts) {
          final w = 2 * math.pi * hz * t + ph;
          l += a * bal * math.sin(w);
          r += a * (2 - bal) * math.sin(w + ipd);
        }
        x[2 * i] = l;
        x[2 * i + 1] = r;
      }
      // Partials with no other within 25 Hz.
      final iso = [
        for (final p in parts)
          if (parts.every((q) => q == p || (q.$1 - p.$1).abs() > 25)) p.$1,
      ];
      expect(iso.length, greaterThan(10));
      ({List<double> ipd, List<double> wobble, double off}) read(
        Float32List s,
      ) {
        const fn = 8192;
        final len = s.length ~/ 2;
        final ipd = <double>[], wobble = <double>[];
        final sums = [for (final _ in iso) (0.0, 0.0)];
        final levels = [for (final _ in iso) <double>[]];
        final lt = Float64List(fn ~/ 2);
        for (var s0 = _sr; s0 + fn < len - _sr; s0 += fn ~/ 4) {
          final ar = Float64List(fn), ai = Float64List(fn);
          final br = Float64List(fn), bi = Float64List(fn);
          for (var i = 0; i < fn; i++) {
            final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / fn);
            ar[i] = s[2 * (s0 + i)] * w;
            br[i] = s[2 * (s0 + i) + 1] * w;
          }
          _fft(ar, ai);
          _fft(br, bi);
          for (var k = 0; k < fn ~/ 2; k++) {
            lt[k] +=
                ar[k] * ar[k] + ai[k] * ai[k] + br[k] * br[k] + bi[k] * bi[k];
          }
          for (var j = 0; j < iso.length; j++) {
            final k = (iso[j] * fn / _sr).round();
            final cr = ar[k] * br[k] + ai[k] * bi[k];
            final ci = ai[k] * br[k] - ar[k] * bi[k];
            final m = math.sqrt(cr * cr + ci * ci);
            sums[j] = (sums[j].$1 + cr / m, sums[j].$2 + ci / m);
            levels[j].add(
              _db(
                ar[k] * ar[k] + ai[k] * ai[k] + br[k] * br[k] + bi[k] * bi[k],
              ),
            );
          }
        }
        for (var j = 0; j < iso.length; j++) {
          ipd.add(math.atan2(sums[j].$2, sums[j].$1));
          final v = levels[j];
          final mu = v.reduce((a, b) => a + b) / v.length;
          wobble.add(
            math.sqrt(
              v.map((q) => (q - mu) * (q - mu)).reduce((a, b) => a + b) /
                  v.length,
            ),
          );
        }
        var tot = 0.0, on = 0.0;
        final near = List<bool>.filled(fn ~/ 2, false);
        for (final p in parts) {
          final k0 = (p.$1 * fn / _sr).round();
          for (var q = k0 - 4; q <= k0 + 4; q++) {
            near[q] = true;
          }
        }
        for (var k = 5; k < fn ~/ 2; k++) {
          tot += lt[k];
          if (near[k]) on += lt[k];
        }
        return (ipd: ipd, wobble: wobble, off: _db((tot - on) / tot));
      }

      final a = read(x);
      for (final r in [0.8, 0.9375, 1.07]) {
        final b = read(timeStretch(x, _sr, r));
        for (var j = 0; j < iso.length; j++) {
          var d = b.ipd[j] - a.ipd[j];
          d = (d + math.pi) % (2 * math.pi) - math.pi;
          expect(d.abs() * 180 / math.pi, lessThan(2), reason: '${iso[j]}');
        }
        final w = [...b.wobble]..sort();
        expect(w[w.length ~/ 2], lessThan(0.2), reason: '$r');
        expect(b.off, lessThan(a.off + 3), reason: '$r: ${a.off} ${b.off}');
      }
    });

    // Pink noise: 1/3-octave bands from 31.5 Hz to 16 kHz within 1 dB of
    // the input's.
    for (final r in [0.8, 0.9375, 1.07]) {
      test('pink noise stays flat at $r', () {
        final x = _pink(30);
        final a = _psd(_mono(x)), b = _psd(_mono(timeStretch(x, _sr, r)));
        final off = <String>[];
        for (var f = 31.5; f <= 16000; f *= math.pow(2, 1 / 3)) {
          final lo = (f * math.pow(2, -1 / 6) * 8192 / _sr).round();
          final hi = (f * math.pow(2, 1 / 6) * 8192 / _sr).round();
          var sa = 0.0, sb = 0.0;
          for (var k = lo; k <= hi; k++) {
            sa += a[k];
            sb += b[k];
          }
          final d = _db(sb / sa);
          if (d.abs() > 1) off.add('${f.round()} Hz: ${d.toStringAsFixed(2)}');
        }
        expect(off, isEmpty, reason: off.join(', '));
      });
    }

    // Tones moving through the bass keep their level: a glide 40 -> 300 ->
    // 40 Hz every 3 s, and a 150 Hz tone with +-50 cents of vibrato (the
    // old join dipped them by up to 25 and 20 dB).
    test('tones gliding through the bass keep their level', () {
      for (final glide in [true, false]) {
        double freq(double t) {
          if (!glide) {
            return 150 *
                math
                    .pow(2, 50 / 1200 * math.sin(2 * math.pi * 5 * t))
                    .toDouble();
          }
          final u = (t % 3) / 3;
          return 40 * math.pow(7.5, u < 0.5 ? 2 * u : 2 - 2 * u).toDouble();
        }

        var ph = 0.0;
        final x = _signal(9, (t) {
          ph += 2 * math.pi * freq(t) / _sr;
          return 0.4 * math.sin(ph);
        });
        for (final r in [0.8, 0.9375, 1.07]) {
          final y = _mono(timeStretch(x, _sr, r));
          for (var s = (0.5 * _sr / r).round(); s < y.length - _sr; s += 441) {
            // Over two periods of the tone there.
            final w = (2 * _sr / freq(s * r / _sr)).round();
            var e = 0.0;
            for (var i = s; i < s + w; i++) {
              e += y[i] * y[i];
            }
            final d = _db(e / w / 0.08);
            expect(
              d.abs(),
              lessThan(0.5),
              reason: '${glide ? 'glide' : 'vibrato'} $r at ${s / _sr} s',
            );
          }
        }
      }
    });
  });

  group('the speed stages', () {
    test('resample for the semitones, then stretch the rest here', () {
      expect(speedStages(1), (filter: 'anull', stretch: null));
      expect(speedStages(0.9375), (filter: 'anull', stretch: 0.9375));
      final g = speedStages(1.391, 2);
      expect(g.filter, 'aresample=44100,asetrate=49501,aresample=44100');
      expect(g.stretch, closeTo(1.239, 1e-3));
      expect(speedStages(1.5, 12 * math.log(1.5) / math.ln2).stretch, isNull);
    });
  });

  group('through ffmpeg', () {
    final haveFfmpeg = File(_ffmpeg).existsSync();
    late Directory tmp;
    setUpAll(() {
      tmp = Directory.systemTemp.createTempSync('zaag_stretch_test');
    });
    tearDownAll(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    /// A wav of the ffmpeg source [src] (lavfi), [dur] seconds.
    Future<String> source(String name, String src, double dur) async {
      final path = '${tmp.path}${Platform.pathSeparator}$name.wav';
      final r = await Process.run(_ffmpeg, [
        '-hide_banner',
        '-loglevel',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        src,
        '-t',
        '$dur',
        '-ac',
        '2',
        '-c:a',
        'pcm_f32le',
        path,
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return path;
    }

    // A sub note and a G4 over it: on their notes after decodeSong's
    // stretch (plain atempo played 49.1 Hz 112 cents flat at 0.9375).
    for (final r in [0.9375, 1.07]) {
      test('49.1 Hz and 392 Hz at $r: on their notes', () async {
        final src = await source(
          'sine_$r',
          'aevalsrc=0.4*sin(2*PI*49.1*t)+0.2*sin(2*PI*392*t):s=$_sr:d=10',
          10,
        );
        final y = _mono(await decodeSong(_ffmpeg, src, speed: r));
        expect(y.length, (10 * _sr / r).round());
        for (final f in [49.1, 392.0]) {
          final c = _cents(_peakHz(y, _sr, y.length - _sr, f), f);
          expect(c.abs(), lessThan(1), reason: '$f Hz: $c c');
        }
      }, skip: haveFfmpeg ? false : 'no ffmpeg');
    }

    // A pure resample (the semitones take the whole speed) and an unchanged
    // song are decoded as before: ffmpeg alone, no stretch.
    test('a resample or no change: ffmpeg alone', () async {
      final src = await source(
        'mix',
        'aevalsrc=0.3*sin(2*PI*220*t)+0.1*sin(2*PI*3000*t):s=$_sr:d=4',
        4,
      );
      final st = 12 * math.log(1.06) / math.ln2;
      for (final (speed, semis) in [(1.0, 0.0), (1.06, st)]) {
        final got = await decodeSong(
          _ffmpeg,
          src,
          speed: speed,
          semitones: semis,
        );
        final want = await decodeFile(
          _ffmpeg,
          src,
          sr: _sr,
          channels: 2,
          filter: speedStages(speed, semis).filter,
        );
        expect(speedStages(speed, semis).stretch, isNull);
        expect(got, want);
      }
    }, skip: haveFfmpeg ? false : 'no ffmpeg');
  });
}
