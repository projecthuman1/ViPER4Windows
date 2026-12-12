// The song's time-stretch with the sub bass kept in tune (zaag_stretch.dart
// and decodeSong): low sines keep their note through the stretch, the
// split between the two stretches is flat on noise, and the join's own
// arithmetic (alignment, the crossover, the phase undo) is exact.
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

/// Stereo [x] to mono.
Float32List _mono(Float32List x) => Float32List.fromList([
  for (var i = 0; i + 1 < x.length; i += 2) (x[i] + x[i + 1]) / 2,
]);

/// The peak frequency near [hz] (+-15 %): a Hann FFT of 2^17 frames of
/// [x] from 1 s on, the peak refined on the log spectrum.
double _peakHz(Float32List x, double hz) {
  const n = 1 << 17;
  final s = math.min(_sr, x.length - n);
  final re = Float64List(n), im = Float64List(n);
  for (var i = 0; i < n; i++) {
    re[i] = x[s + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / n));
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

double _cents(double a, double b) => 1200 * math.log(a / b) / math.ln2;

/// The averaged power spectrum of [x] (Hann, 8192, half overlap, from
/// 1 s on).
Float64List _psd(Float32List x) {
  const n = 8192;
  final out = Float64List(n ~/ 2);
  for (var s = _sr; s + n <= x.length; s += n ~/ 2) {
    final re = Float64List(n), im = Float64List(n);
    for (var i = 0; i < n; i++) {
      re[i] = x[s + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / n));
    }
    _fft(re, im);
    for (var i = 0; i < n ~/ 2; i++) {
      out[i] += re[i] * re[i] + im[i] * im[i];
    }
  }
  return out;
}

/// [p]'s power in the 1/12 octave around [f].
double _band(Float64List p, double f) {
  const n = 8192;
  final a = (f * math.pow(2, -1 / 24) * n / _sr).round();
  final b = (f * math.pow(2, 1 / 24) * n / _sr).round();
  var s = 0.0;
  for (var i = a; i <= b; i++) {
    s += p[i];
  }
  return s;
}

void main() {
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

  group('the filters', () {
    test('the low stretch: the same resampling, then a long window', () {
      expect(lowSpeedFilter(1), isNull);
      expect(lowSpeedFilter(1.5, 12 * math.log(1.5) / math.ln2), isNull);
      final f = lowSpeedFilter(0.9375)!;
      expect(f, contains('aresample=$kLowStretchRate'));
      expect(
        f,
        contains(
          'asetrate=${kLowStretchRate * kLowStretchRelabel},'
          'atempo=0.93750,asetrate=$kLowStretchRate',
        ),
      );
      // Resampling for the semitones first, as in speedFilter.
      final g = lowSpeedFilter(1.391, 2)!;
      expect(g, startsWith('aresample=44100,asetrate=49501'));
      expect(g, contains('atempo=1.239'));
      // The plain stretch is what it was.
      expect(speedFilter(0.9375), 'atempo=0.93750');
    });
  });

  group('joinStretch', () {
    test('the same signal both ways: the crossover sums to it (an '
        'allpass, undone)', () {
      final rnd = math.Random(5);
      const n = _sr * 3;
      final a = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        final v =
            0.3 * math.sin(2 * math.pi * 49.1 * t) +
            0.2 * math.sin(2 * math.pi * 120 * t) +
            0.1 * math.sin(2 * math.pi * 392 * t) +
            0.05 * (rnd.nextDouble() * 2 - 1);
        a[2 * i] = v;
        a[2 * i + 1] = 0.7 * v;
      }
      final b = Float32List(2 * n ~/ 4);
      for (var i = 0; i < n ~/ 4; i++) {
        b[2 * i] = a[8 * i];
        b[2 * i + 1] = a[8 * i + 1];
      }
      // B at a quarter of the rate (no low-pass needed for the test: its
      // content above 5 kHz aliases, but the join only takes B under the
      // split; here, B's 392 Hz and noise reach it as they are).
      final orig = Float32List.fromList(a);
      final out = joinStretch(a, _sr, b, _sr ~/ 4);
      expect(stretchAlign(orig, _sr, b, _sr ~/ 4).lag.abs(), lessThan(5e-4));
      // Away from the ends, the output is the input, within the noise's
      // share above B's band (B is sampled at a quarter rate, so its noise
      // differs; the sines are exact).
      var e = 0.0, eIn = 0.0;
      for (var i = _sr ~/ 2; i < n - _sr ~/ 2; i++) {
        final d = out[2 * i] - orig[2 * i];
        e += d * d;
        eIn += orig[2 * i] * orig[2 * i];
      }
      expect(10 * math.log(e / eIn) / math.ln10, lessThan(-30));
    });
  });

  group('through ffmpeg', () {
    // Sub notes that plain atempo transposes by the tempo ratio (about 112
    // cents at 0.9375), with a 392 Hz G4 over them: within 5 cents now.
    for (final r in [0.9375, 1.07]) {
      for (final f in [41.0, 49.1, 53.1]) {
        test('$f Hz and 392 Hz at $r: on their notes', () async {
          final src = await source(
            'sine_${f}_$r',
            'aevalsrc=0.4*sin(2*PI*$f*t)+0.2*sin(2*PI*392*t):s=$_sr:d=12',
            12,
          );
          final y = _mono(await decodeSong(_ffmpeg, src, speed: r));
          expect(y.length, closeTo(12 / r * _sr, 0.05 * _sr));
          final c1 = _cents(_peakHz(y, f), f),
              c2 = _cents(_peakHz(y, 392), 392);
          expect(c1.abs(), lessThan(5), reason: '$f Hz: $c1 c');
          expect(c2.abs(), lessThan(5), reason: '392 Hz: $c2 c');
        }, skip: haveFfmpeg ? false : 'no ffmpeg');
      }
    }

    // Pink noise: the joined stretch's spectrum against the plain one's,
    // 1/12 octave bands from 35 Hz to 1 kHz: within 0.5 dB, no comb.
    for (final r in [0.9375, 1.07]) {
      test('pink noise at $r: flat across the split', () async {
        final src = await source(
          'pink',
          'anoisesrc=color=pink:seed=7:sample_rate=$_sr:amplitude=0.3',
          60,
        );
        final joined = _psd(_mono(await decodeSong(_ffmpeg, src, speed: r)));
        final plain = _psd(
          _mono(
            await decodeFile(
              _ffmpeg,
              src,
              sr: _sr,
              channels: 2,
              filter: speedFilter(r),
            ),
          ),
        );
        final off = <String>[];
        for (var f = 35.0; f < 1000; f *= math.pow(2, 1 / 12)) {
          final d =
              10 * math.log(_band(joined, f) / _band(plain, f)) / math.ln10;
          if (d.abs() > 0.5) {
            off.add('${f.round()} Hz: ${d.toStringAsFixed(2)}');
          }
        }
        expect(off, isEmpty, reason: off.join(', '));
      }, skip: haveFfmpeg ? false : 'no ffmpeg');
    }
  });
}
