// The song's time-stretch with the sub bass kept in tune (zaag_stretch.dart
// and decodeSong): low sines keep their note through the stretch, a hit's
// low end stays with its click (as plain atempo keeps it), the split
// between the two stretches is flat on noise, and the join's own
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

/// The peak frequency of [x] from sample [s] to [e] near [hz] (+-8 %): a
/// Hann window over them, zero-padded to 2^17, the peak refined on the log
/// spectrum.
double _peakIn(Float32List x, int s, int e, double hz) {
  const n = 1 << 17;
  final re = Float64List(n), im = Float64List(n);
  for (var i = 0; i < e - s; i++) {
    re[i] = x[s + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / (e - s)));
  }
  _fft(re, im);
  double m(int i) => math.log(re[i] * re[i] + im[i] * im[i] + 1e-30);
  final lo = (hz * 0.92 * n / _sr).floor(), hi = (hz * 1.08 * n / _sr).ceil();
  var k = lo;
  for (var i = lo; i <= hi; i++) {
    if (m(i) > m(k)) k = i;
  }
  final a = m(k - 1), b = m(k), c = m(k + 1);
  return (k + 0.5 * (a - c) / (a - 2 * b + c)) * _sr / n;
}

double _cents(double a, double b) => 1200 * math.log(a / b) / math.ln2;

/// [x]'s left channel (interleaved stereo at [sr]) through one-pole
/// filters run forward and back (no delay), [passes] times: a low-pass at
/// [f], or with [high] the high-pass that leaves.
Float64List _smooth(
  Float32List x,
  int sr,
  double f,
  int passes, {
  bool high = false,
}) {
  final n = x.length ~/ 2;
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    y[i] = x[2 * i];
  }
  final a = math.exp(-2 * math.pi * f / sr);
  for (var pass = 0; pass < passes; pass++) {
    var v = 0.0;
    for (var j = 0; j < n; j++) {
      final i = pass.isEven ? j : n - 1 - j;
      v = (1 - a) * y[i] + a * v;
      y[i] = high ? y[i] - v : v;
    }
  }
  return y;
}

/// Per hit of [x] (interleaved stereo at [sr], a hit every [per] s from
/// 0): where the energy of its low end (under about 100 Hz) sits, s.
List<double> _hitTimes(Float32List x, int sr, double per) {
  final y = _smooth(x, sr, 100, 4);
  final n = y.length;
  final out = <double>[];
  for (var k = 1; (k + 1) * per * sr < n; k++) {
    final s = ((k - 0.25) * per * sr).round();
    final e = ((k + 0.75) * per * sr).round();
    var w = 0.0, m = 0.0;
    for (var i = s; i < e; i++) {
      w += y[i] * y[i];
      m += y[i] * y[i] * i;
    }
    out.add(m / w / sr);
  }
  return out;
}

/// Per hit of [x] (as [_hitTimes]): when its kick's low end (45-100 Hz,
/// over a held bass below that) comes in: its envelope's first time
/// halfway from the low before it to its peak, s.
List<double> _kickOnsets(Float32List x, int sr, double per) {
  final y = _smooth(x, sr, 100, 4);
  final h = Float32List(2 * y.length);
  for (var i = 0; i < y.length; i++) {
    h[2 * i] = y[i];
  }
  final b = _smooth(h, sr, 45, 4, high: true);
  for (var i = 0; i < b.length; i++) {
    h[2 * i] = b[i].abs();
  }
  final e = _smooth(h, sr, 40, 2);
  final n = e.length;
  final out = <double>[];
  for (var k = 1; (k + 1) * per * sr < n; k++) {
    final s = ((k - 0.4) * per * sr).round();
    final en = ((k + 0.4) * per * sr).round();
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
    out.add(t / sr);
  }
  return out;
}

/// A kick every 0.5 s (its body falling from about 150 Hz onto 55 Hz, a
/// 3 kHz click), and with [bass] a held 32.7 Hz bass (C1, under the band
/// [_kickOnsets] reads), as an ffmpeg source.
String _kickTrack({required bool bass}) {
  const k =
      '0.5*exp(-mod(t,0.5)/0.08)*sin(2*PI*(55*mod(t,0.5)+0.95*'
      '(1-exp(-mod(t,0.5)/0.01))))+0.3*exp(-mod(t,0.5)/0.004)*'
      'sin(2*PI*3000*mod(t,0.5))';
  return "aevalsrc='$k${bass ? '+0.2*sin(2*PI*32.7*t)' : ''}':s=$_sr:d=20";
}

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
    test('the low stretch: the same resampling, then the stretch here', () {
      expect(lowSpeedFilter(1), isNull);
      expect(lowSpeedFilter(1.5, 12 * math.log(1.5) / math.ln2), isNull);
      final f = lowSpeedFilter(0.9375)!;
      expect(f.filter, 'aresample=$kLowStretchRate');
      expect(f.ratio, 0.9375);
      // Resampling for the semitones first, as in speedFilter.
      final g = lowSpeedFilter(1.391, 2)!;
      expect(g.filter, startsWith('aresample=44100,asetrate=49501'));
      expect(g.filter, isNot(contains('atempo')));
      expect(g.ratio, closeTo(1.239, 1e-3));
      // The plain stretch is what it was.
      expect(speedFilter(0.9375), 'atempo=0.93750');
    });
  });

  group('lowStretch', () {
    const sr = kLowStretchRate;
    // Sub notes from 30 Hz up keep their pitch at any ratio.
    for (final r in [0.75, 0.9375, 1.07, 1.25]) {
      test('30-80 Hz on their notes at $r', () {
        for (final f in [30.0, 41.0, 49.1, 53.1, 80.0]) {
          final x = Float32List(2 * 12 * sr);
          for (var i = 0; i < x.length ~/ 2; i++) {
            x[2 * i] = x[2 * i + 1] = 0.4 * math.sin(2 * math.pi * f * i / sr);
          }
          final y = lowStretch(x, sr, r);
          expect(y.length ~/ 2, closeTo(12 * sr / r, 2));
          // The mean period between upward zero crossings (middle 60 %).
          final n = y.length ~/ 2;
          double? first, last;
          var count = 0;
          for (var i = n ~/ 5 + 1; i < n * 4 ~/ 5; i++) {
            final y0 = y[2 * (i - 1)], y1 = y[2 * i];
            if (y0 < 0 && y1 >= 0) {
              final z = i - y1 / (y1 - y0);
              first ??= z;
              last = z;
              count++;
            }
          }
          final hz = (count - 1) * sr / (last! - first!);
          expect(_cents(hz, f).abs(), lessThan(2), reason: '$f Hz: $hz');
        }
      });
    }

    // A hit's low end lands where an exact time-scaling puts it, every
    // hit within a few ms of the others (ffmpeg's long window let each
    // one wander by up to about 90 ms).
    test('a hit\'s low end stays in place', () {
      for (final r in [0.75, 0.9375, 1.07, 1.25]) {
        final n = 20 * sr;
        final x = Float32List(2 * n);
        for (var i = 0; i < n; i++) {
          final t = (i % (sr ~/ 2)) / sr;
          x[2 * i] = x[2 * i + 1] =
              0.5 * math.exp(-t / 0.08) * math.sin(2 * math.pi * 55 * t);
        }
        final y = lowStretch(x, sr, r);
        // The same hits, scaled exactly.
        final m = y.length ~/ 2;
        final z = Float32List(2 * m);
        for (var i = 0; i < m; i++) {
          final t = ((i * r) % (sr / 2)) / sr;
          z[2 * i] = z[2 * i + 1] =
              0.5 * math.exp(-t / 0.08) * math.sin(2 * math.pi * 55 * t);
        }
        final hy = _hitTimes(y, sr, 0.5 / r), hz = _hitTimes(z, sr, 0.5 / r);
        final d = [
          for (var k = 0; k < math.min(hy.length, hz.length); k++)
            (hy[k] - hz[k]) * 1000,
        ]..sort();
        expect(d.length, greaterThan(20));
        expect(d.last - d.first, lessThan(15), reason: 'at $r: $d');
        expect(d.first, greaterThan(-15), reason: 'at $r: $d');
        expect(d.last, lessThan(15), reason: 'at $r: $d');
      }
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

    test('a held sub stays in tune when A plays it a few cents off', () {
      // B (in tune) and A (1-5 cents sharp) hold the same note for 20 s.
      // B used to follow A's phase, and bent by 20 cents for a second
      // each time the lag's peak moved on a cycle.
      const srB = 11025, n = _sr * 20, nb = srB * 20;
      for (final (hz, cents) in [(55.0, 5.0), (78.0, 2.0), (110.0, 1.0)]) {
        final ha = hz * math.pow(2, cents / 1200);
        final a = Float32List(2 * n), b = Float32List(2 * nb);
        for (var i = 0; i < n; i++) {
          a[2 * i] = a[2 * i + 1] = 0.5 * math.sin(2 * math.pi * ha * i / _sr);
        }
        for (var i = 0; i < nb; i++) {
          b[2 * i] = b[2 * i + 1] = 0.5 * math.sin(2 * math.pi * hz * i / srB);
        }
        final out = joinStretch(a, _sr, b, srB, lag: 0);
        // Its pitch per 0.25 s (zero crossings), after the first second.
        final w = _sr ~/ 4;
        for (var s = _sr; s + w < n - _sr; s += w) {
          final zc = <double>[];
          for (var i = s; i < s + w; i++) {
            final x0 = out[2 * i], x1 = out[2 * i + 2];
            if (x0 <= 0 && x1 > 0) zc.add(i + x0 / (x0 - x1));
          }
          final per = (zc.last - zc.first) / (zc.length - 1) / _sr;
          final c = 1200 * math.log(1 / per / hz) / math.ln2;
          expect(
            c.abs(),
            lessThan(2),
            reason: '$hz Hz, A $cents c, ${s / _sr} s',
          );
        }
      }
    });

    test('a handover between two low ends not in phase keeps the level', () {
      // A and B hold the same 50 Hz note a quarter cycle apart (no
      // correlation); B's tone falls from 1 to 0 over the middle second.
      const n = _sr * 4, nb = n ~/ 4, srB = _sr ~/ 4;
      final a = Float32List(2 * n), b = Float32List(2 * nb);
      for (var i = 0; i < n; i++) {
        a[2 * i] = a[2 * i + 1] = 0.5 * math.sin(2 * math.pi * 50 * i / _sr);
      }
      for (var i = 0; i < nb; i++) {
        b[2 * i] = b[2 * i + 1] = 0.5 * math.cos(2 * math.pi * 50 * i / srB);
      }
      final tone = Float32List(nb);
      for (var i = 0; i < nb; i++) {
        tone[i] = (2.5 - i / srB).clamp(0.0, 1.0);
      }
      final out = joinStretch(a, _sr, b, srB, lag: 0, tone: tone);
      // 20 ms RMS through the handover, against the note's own.
      double rmsDb(int from) {
        var s = 0.0;
        for (var i = from; i < from + _sr ~/ 50; i++) {
          s += out[2 * i] * out[2 * i];
        }
        return 10 * math.log(s / (_sr ~/ 50) / 0.125) / math.ln10;
      }

      for (var t = 1.2; t < 2.8; t += 0.02) {
        expect(rmsDb((t * _sr).round()).abs(), lessThan(1), reason: '$t s');
      }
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

    // A moving bass line, a note every quarter bar (46.2, 49.0, 36.7 and
    // 32.7 Hz, each with its 2nd-4th harmonics), a 70 Hz tone 6 dB under it
    // and pink noise 20 dB under: each note within 5 cents (the mean over
    // its 12 or so times, each read on the middle 60 % of the note). The
    // 70 Hz tone and the note's own partials used to hide the sub's period
    // from the low stretch's tone test, and the line fell back to plain
    // atempo's low end (here 25-110 cents off).
    for (final r in [0.9375, 1.07]) {
      test('a moving bass line at $r: on its notes', () async {
        const notes = [46.2, 49.0, 36.7, 32.7], q = 1.875 / 4;
        const f =
            'if(eq(mod(floor(t/$q),4),0),46.2,if(eq(mod(floor(t/$q),4),1),'
            '49.0,if(eq(mod(floor(t/$q),4),2),36.7,32.7)))';
        final bass = [
          for (var h = 1; h <= 4; h++)
            '${[1, 0.5, 0.33, 0.25][h - 1]}*sin(${2 * h}*PI*$f*t)',
        ].join('+');
        final src = await source(
          'line_$r',
          "aevalsrc='0.4*($bass)+0.2*sin(2*PI*70*t)':s=$_sr:d=24[a];"
              'anoisesrc=color=pink:seed=3:sample_rate=$_sr:amplitude=0.04:'
              'duration=24[n];[a][n]amix=inputs=2:normalize=0',
          24,
        );
        final y = _mono(await decodeSong(_ffmpeg, src, speed: r));
        final cents = [for (final _ in notes) <double>[]];
        for (var i = 2; (i + 1) * q / r < y.length / _sr - 0.5; i++) {
          final s = ((i + 0.2) * q / r * _sr).round();
          final e = ((i + 0.8) * q / r * _sr).round();
          final hz = notes[i % 4];
          cents[i % 4].add(_cents(_peakIn(y, s, e, hz), hz));
        }
        for (var k = 0; k < notes.length; k++) {
          expect(cents[k].length, greaterThan(9));
          final mean = cents[k].reduce((a, b) => a + b) / cents[k].length;
          expect(
            mean.abs(),
            lessThan(5),
            reason:
                '${notes[k]} Hz: ${mean.toStringAsFixed(1)} c '
                '(${cents[k].map((c) => c.toStringAsFixed(0)).join(' ')})',
          );
        }
      }, skip: haveFfmpeg ? false : 'no ffmpeg');
    }

    // A kick track (with and without a held bass): each hit's low end comes
    // in where the plain stretch (its click with it) has it, within 6 ms.
    // (atempo moves each hit by a few ms; the low stretch follows it. The
    // low end stretched on its own, lined up once for the song, landed up
    // to about 55 ms off.)
    for (final bass in [false, true]) {
      for (final r in [0.75, 0.9375, 1.07, 1.25]) {
        test('kicks${bass ? ' over a held bass' : ''} at $r: the low end '
            'stays with its click', () async {
          final src = await source(
            'kicks_${bass}_$r',
            _kickTrack(bass: bass),
            20,
          );
          final joined = await decodeSong(_ffmpeg, src, speed: r);
          final plain = await decodeFile(
            _ffmpeg,
            src,
            sr: _sr,
            channels: 2,
            filter: speedFilter(r),
          );
          final per = 0.5 / r;
          final lowJ = _kickOnsets(joined, _sr, per);
          final lowP = _kickOnsets(plain, _sr, per);
          final n = math.min(lowJ.length, lowP.length);
          expect(n, greaterThan(25));
          final off = <String>[];
          for (var k = 0; k < n; k++) {
            final d = (lowJ[k] - lowP[k]) * 1000;
            if (d.abs() > 6) off.add('hit $k: ${d.toStringAsFixed(1)} ms');
          }
          expect(off, isEmpty, reason: off.join(', '));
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
