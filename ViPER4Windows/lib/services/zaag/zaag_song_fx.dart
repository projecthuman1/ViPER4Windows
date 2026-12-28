// What a producer does to the song itself around the drops of an edit the
// thinker put together (see zaag_thinker.dart): the sound of the drop swells up
// before it comes in, and a break the finished mix left far under its drops
// comes up again.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_dj.dart';
import 'zaag_edits.dart';
import 'zaag_render.dart';

/// One swell: the sound of the song from [drop] on rises over the [sec] seconds
/// before it.
typedef Swell = ({double drop, double sec});

/// How loud a swell gets against the song it is made of, dB.
const kSwellDb = -9.0;

/// Mixes the [swells] into [music] (interleaved stereo at [sr]). Each is what
/// the song plays in the first two beats of its drop ([beat] seconds each),
/// frozen into a cloud: its notes and nothing of its rhythm, so it is always in
/// key, and never the same in two songs. Nothing in it slides.
void addSwells(
  Float32List music,
  int sr,
  List<Swell> swells, {
  required double beat,
  int seed = 0,
}) {
  final frames = music.length ~/ 2;
  const size = 8192, hop = size ~/ 4;
  final fft = Fft(size);
  final win = Float64List.fromList([
    for (var i = 0; i < size; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / size),
  ]);
  final rnd = math.Random(seed);
  for (final s in swells) {
    final from = (s.drop * sr).round(), src = (2 * beat * sr).round();
    final len = (s.sec * sr).round();
    if (from - len < 0 || from + src > frames || src < size) continue;
    final cloud = [Float32List(len + size), Float32List(len + size)];
    final re = Float64List(size), im = Float64List(size);
    // The spectrum of the drop, a few looks at it.
    final looks = <List<Float64List>>[];
    for (var k = 0; k < 6; k++) {
      final at = from + (k * (src - size) / 5).round();
      looks.add([
        for (var c = 0; c < 2; c++)
          () {
            for (var i = 0; i < size; i++) {
              re[i] = win[i] * music[2 * (at + i) + c];
              im[i] = 0;
            }
            fft.run(re, im);
            return Float64List.fromList([
              for (var b = 0; b <= size ~/ 2; b++)
                math.sqrt(re[b] * re[b] + im[b] * im[b]),
            ]);
          }(),
      ]);
    }
    final lo = (350 * size / sr).round(), hi = (9000 * size / sr).round();
    for (var at = 0; at < len; at += hop) {
      final look = looks[rnd.nextInt(looks.length)];
      final turn = Float64List.fromList([
        for (var b = 0; b <= size ~/ 2; b++) 2 * math.pi * rnd.nextDouble(),
      ]);
      for (var c = 0; c < 2; c++) {
        re.fillRange(0, size, 0);
        im.fillRange(0, size, 0);
        for (var b = lo; b < math.min(hi, size ~/ 2); b++) {
          // (The sides a little apart: wide, and whole in mono.)
          final p = turn[b] + (c == 0 ? 0.5 : -0.5);
          final m = look[c][b];
          re[b] = m * math.cos(p);
          im[b] = m * math.sin(p);
          re[size - b] = re[b];
          im[size - b] = -im[b];
        }
        fft.run(re, im);
        for (var i = 0; i < size; i++) {
          cloud[c][at + i] += win[i] * re[i] / size;
        }
      }
    }
    for (var c = 0; c < 2; c++) {
      songBand(cloud[c], sr, 350, 9000);
    }
    double rms(double Function(int i) x, int n) {
      var p = 0.0;
      for (var i = 0; i < n; i += 3) {
        p += x(i) * x(i);
      }
      return math.sqrt(3 * p / n) + 1e-9;
    }

    // (Against the drop as it is above its bass.)
    final ref = Float32List(src);
    for (var i = 0; i < src; i++) {
      ref[i] = 0.5 * (music[2 * (from + i)] + music[2 * (from + i) + 1]);
    }
    songBand(ref, sr, 350, 9000);
    final g =
        math.pow(10, kSwellDb / 20) *
        rms((i) => ref[i], src) /
        rms((i) => 0.5 * (cloud[0][size + i] + cloud[1][size + i]), len - size);
    final off = (0.02 * sr).round();
    for (var i = 0; i < len; i++) {
      final u = i / len;
      // 36 dB up, most of it at the end; gone right on the drop.
      final e =
          g *
          math.pow(10, -36 * (1 - u) * (1 - 0.35 * u) / 20) *
          math.min(1.0, (len - i) / off);
      music[2 * (from - len + i)] += e * cloud[0][i];
      music[2 * (from - len + i) + 1] += e * cloud[1][i];
    }
  }
}

/// [v], bent over from 0.8 of [peak] on: it never gets there.
double _under(double v, double peak) {
  final a = v.abs(), knee = 0.8 * peak;
  if (a <= knee) return v;
  final room = peak - knee;
  return v.sign * (knee + room * (1 - math.exp(-(a - knee) / room)));
}

/// How far under its drops a break may be in the finished edit, dB.
const kBreakUnderDb = 7.5;

/// Brings the breaks of the finished edit [music] ([frames] of it, interleaved
/// stereo at [sr]) between its [drops] up to [kBreakUnderDb] under those, by
/// [most] dB at the most and never over [peak], in every one of [also] too (the
/// edit without its kicks). Returns what each break came up by.
List<double> liftBreaks(
  Float32List music,
  int sr,
  int frames,
  List<Section> drops, {
  List<Float32List> also = const [],
  double most = 8,
  double peak = 0.89,
}) {
  const step = 0.05;
  final db = loudnessDb(music, sr, frames, step: step);
  double loud(double a, double b) {
    var p = 0.0, n = 0;
    for (
      var i = (a / step).ceil();
      i < math.min(db.length, (b / step).floor());
      i++
    ) {
      p += math.pow(10, db[i] / 10);
      n++;
    }
    return n == 0 ? -99 : 10 * math.log(p / n + 1e-10) / math.ln10;
  }

  final out = <double>[];
  // An intro far away at its start comes a little nearer there.
  if (drops.isNotEmpty && drops.first.start > 8) {
    final f1 = (0.6 * drops.first.start * sr).round();
    final up = (-30 - loud(1, 0.3 * drops.first.start)).clamp(0.0, most);
    for (final x in [music, ...also]) {
      for (var i = 0; up > 0.3 && i < f1 && 2 * i + 1 < x.length; i++) {
        final g = math.pow(10, up * (1 - i / f1) / 20).toDouble();
        x[2 * i] = _under(g * x[2 * i], peak);
        x[2 * i + 1] = _under(g * x[2 * i + 1], peak);
      }
    }
  }
  for (var k = 0; k + 1 < drops.length; k++) {
    final a = drops[k].end, b = drops[k + 1].start;
    if (b - a < 2) continue;
    final around = math.max(loud(drops[k].start, a), loud(b, drops[k + 1].end));
    // How loud it is by the second, over two seconds on both sides (not the tail
    // of the drop), and how far that is to come up.
    final secs = math.max(1, (b - a).floor());
    final ups = [
      for (var s = 0; s < secs; s++)
        (around -
                kBreakUnderDb -
                loud(math.max(a + 0.7, a + s - 1.5), math.min(b, a + s + 2.5)))
            .clamp(0.0, most),
    ];
    final up = ups.reduce(math.max);
    final f0 = (a * sr).round(), f1 = math.min(frames, (b * sr).round());
    if (up < 0.3) {
      out.add(0);
      continue;
    }
    out.add(up);
    // (In over half a second, out over the last quarter: the build has its own
    // way up, and the drop has to hit.)
    final into = 0.5 * sr, back = 0.25 * (f1 - f0);
    for (final x in [music, ...also]) {
      for (var i = f0; i < f1 && 2 * i + 1 < x.length; i++) {
        final u = math.min(
          1.0,
          math.min((i - f0) / into, 0.4 + 0.6 * (f1 - i) / back),
        );
        final at = ((i - f0) / sr - 0.5).clamp(0.0, secs - 1.0);
        final k = math.min(at.floor(), secs - 1),
            k1 = math.min(k + 1, secs - 1);
        final now = ups[k] + (at - k) * (ups[k1] - ups[k]);
        final g = math.pow(10, now * u / 20).toDouble();
        x[2 * i] = _under(g * x[2 * i], peak);
        x[2 * i + 1] = _under(g * x[2 * i + 1], peak);
      }
    }
  }
  return out;
}
