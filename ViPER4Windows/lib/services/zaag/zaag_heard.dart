// The notes a song plays, beat by beat, measured in its own sound. The
// analysis names a chord per bar; a song often moves within one, plays a
// note its key doesn't have, or sings beside the chord. An added melody
// that only knows the chord then holds a note a semitone from what is heard,
// and that is what sounds off key.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';

/// How clearly a note has to be beside a stronger one of the song to rub on
/// it (see [HeardNotes.rub]), and how clearly the song has to play a note
/// itself for an added one to move onto it.
const kHeardRub = 0.35, kHeardOwn = 0.45;

/// What the song plays between [_lo] and [_hi], per beat.
class HeardNotes {
  static const _lo = 220.0, _hi = 2100.0, _n = 8192;

  /// Per beat asked for so far: how strong each pitch class is, the
  /// strongest 1 (null: next to silent).
  final Map<int, List<double>?> _beats = {};
  final Float32List _music;
  final int _sr;
  final double _cents, _quiet;
  final double Function(int bar, double beat) _at;
  static final _fft = Fft(_n);

  /// [music]: interleaved stereo at [sr], tuned [cents] off A440; [at]: the
  /// time of a beat of a bar.
  HeardNotes(
    Float32List music,
    int sr,
    double Function(int bar, double beat) at, {
    double cents = 0,
  }) : _music = music,
       _sr = sr,
       _at = at,
       _cents = cents,
       _quiet = _level(music);

  /// (A fiftieth of the song's own level: nothing is heard under it.)
  static double _level(Float32List music) {
    var s = 0.0, n = 0;
    for (var i = 0; i < music.length; i += 64) {
      s += music[i].abs();
      n++;
    }
    return n == 0 ? 0 : 0.02 * s / n;
  }

  List<double>? _beat(
    int bar,
    int beat,
  ) => _beats.putIfAbsent(4 * bar + beat, () {
    final t0 = _at(bar, beat * 1.0), t1 = _at(bar, beat + 1.0);
    final from = (t0 * _sr).round(), len = ((t1 - t0) * _sr).round();
    final frames = _music.length ~/ 2;
    if (from < 0 || len < 64 || from + 64 >= frames) return null;
    // (Every other frame: nothing over [_hi] is asked for. The two
    // channels are the two halves of one transform.)
    final re = Float64List(_n), im = Float64List(_n);
    final m = math.min(_n, math.min(len, frames - from) ~/ 2);
    var level = 0.0;
    for (var i = 0; i < m; i++) {
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / m);
      final j = 2 * (from + 2 * i);
      final k = math.min(j + 2, _music.length - 2);
      final x = 0.25 * (_music[j] + _music[j + 1] + _music[k] + _music[k + 1]);
      re[i] = w * x;
      level += x.abs();
    }
    if (level / m <= _quiet) return null;
    _fft.run(re, im);
    final out = List<double>.filled(12, 0);
    final bin = _sr / 2 / _n;
    double power(int k) => re[k] * re[k] + im[k] * im[k];
    for (var k = (_lo / bin).ceil(); k * bin < _hi; k++) {
      // Only the tops: the foot of a loud note reaches its neighbours.
      final p = power(k);
      final l = power(k - 1), r = power(k + 1);
      if (p < l || p < r) continue;
      final midi = 69 + 12 * math.log(k * bin / 440) / math.ln2 - _cents / 100;
      if ((midi - midi.round()).abs() > 0.4) continue;
      out[midi.round() % 12] += math.sqrt(p);
    }
    final top = out.reduce(math.max);
    if (top <= 0) return null;
    return [for (final v in out) v / top];
  });

  /// How strong each pitch class is while a note from [beat] of [bar] on
  /// for [beats] sounds (the strongest about 1), or null where the song is
  /// next to silent.
  List<double>? over(int bar, double beat, double beats) {
    final out = List<double>.filled(12, 0);
    var sum = 0.0;
    final end = beat + math.max(0.1, beats);
    for (var q = beat.floor(); q < end - 1e-6; q++) {
      final share = math.min(end, q + 1.0) - math.max(beat, q.toDouble());
      if (share < 0.05) continue;
      final c = _beat(bar + (q / 4).floor(), q % 4);
      if (c == null) continue;
      sum += share;
      for (var i = 0; i < 12; i++) {
        out[i] += share * c[i];
      }
    }
    if (sum <= 0) return null;
    return [for (final v in out) v / sum];
  }

  /// How much a note [pc] there rubs on the song: how far a note a semitone
  /// beside it is stronger than it is in the song itself (0..1).
  double rub(int pc, int bar, double beat, double beats) {
    final c = over(bar, beat, beats);
    return c == null ? 0 : rubIn(c, pc);
  }

  /// [rub] in [c], the notes of a stretch (see [over]).
  static double rubIn(List<double> c, int pc) {
    final p = (pc % 12 + 12) % 12;
    return (math.max(c[(p + 1) % 12], c[(p + 11) % 12]) - c[p]).clamp(0, 1);
  }
}
