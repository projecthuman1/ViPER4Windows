// What a song is like, for choosing the kick that suits it (see
// pickFlavor): read from the song itself, a second's work.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_beat_kick.dart' show SongFacts;
import 'zaag_dj.dart' show barVoiceShare;
import 'zaag_render.dart' show songFacts;

/// What [songFactsOf] goes by, as measured: how full the loud parts are, the
/// share of the voice in them, and of what is over about 4 kHz, dB. Null: too
/// short, or silent.
typedef SongMeasures = ({double full, double voice, double bright});

/// The facts of the song [music] (stereo, [sr]) with the beats of [a], for
/// an edit with [kicksPerBeat] kick beats per song beat.
///
/// Its loud parts are what counts, the louder half of its bars: that is
/// where the kicks play.
SongFacts songFactsOf(Float32List music, int sr, Analysis a, num kicksPerBeat) {
  final m = measureSong(music, sr, a);
  if (m == null) return songFacts(a, kicksPerBeat);
  double at(double x, double from, double to) =>
      ((x - from) / (to - from)).clamp(0.0, 1.0);
  return songFacts(
    a,
    kicksPerBeat,
    energy: at(m.full, kFullFrom, kFullTo),
    vocals: at(m.voice, kVoiceFrom, kVoiceTo),
    brightness: at(m.bright, kBrightFrom, kBrightTo),
  );
}

/// See [SongMeasures].
SongMeasures? measureSong(Float32List music, int sr, Analysis a) {
  final n = music.length ~/ 2, bars = a.bars;
  if (bars < 4 || n < sr) return null;
  // Per bar: all of its sound, what of it is over about 4 kHz, and its
  // average peak per 20 ms.
  final all = List<double>.filled(bars, 0), top = List<double>.filled(bars, 0);
  final peak = List<double>.filled(bars, 0);
  final c = 1 - math.exp(-2 * math.pi * 4000 / sr);
  final block = sr ~/ 50;
  for (var b = 0; b < bars; b++) {
    if (a.downbeatIndex(b + 1) >= a.beats.length) break;
    final f0 = (a.barStart(b) * sr).round().clamp(0, n);
    final f1 = (a.barStart(b + 1) * sr).round().clamp(f0, n);
    if (f1 - f0 < block) continue;
    var low = 0.0, low2 = 0.0, e = 0.0, t = 0.0, p = 0.0, sum = 0.0;
    var blocks = 0;
    for (var f = f0; f < f1; f++) {
      final x = 0.5 * (music[2 * f] + music[2 * f + 1]);
      low += c * (x - low);
      final h = x - low;
      low2 += c * (h - low2);
      final hh = h - low2;
      e += x * x;
      t += hh * hh;
      if (x.abs() > p) p = x.abs();
      if ((f - f0 + 1) % block == 0) {
        sum += p;
        p = 0;
        blocks++;
      }
    }
    all[b] = e / (f1 - f0);
    top[b] = t / (f1 - f0);
    peak[b] = blocks == 0 ? 0 : sum / blocks;
  }
  final order = [for (var b = 0; b < bars; b++) b]
    ..sort((x, y) => all[y] != all[x] ? all[y].compareTo(all[x]) : x - y);
  final loud = order.take(math.max(4, bars ~/ 2)).toList();
  double mean(List<double> v) =>
      loud.fold(0.0, (s, b) => s + v[b]) / loud.length;
  final power = mean(all);
  if (power < 1e-9) return null;
  double db(double x) => 10 * math.log(math.max(x, 1e-12)) / math.ln10;
  return (
    // How close the sound stays to its own peaks says how full it is, however
    // loud the file was saved.
    full: db(power) - 2 * db(mean(peak)),
    voice: mean(barVoiceShare(music, sr, a)),
    bright: db(mean(top) / power),
  );
}

/// Where each of [songFactsOf] is 0 and where 1: about the least and the
/// most of sixteen songs of different kinds (measured: -8.3 to -3.4, 0.18 to
/// 0.80, -30 to -18).
const kFullFrom = -8.5, kFullTo = -4.0;
const kVoiceFrom = 0.2, kVoiceTo = 0.65;
const kBrightFrom = -27.0, kBrightTo = -18.0;
