// How a kick really looks, measured from its sound. (No Flutter in here: the
// tool that makes the pictures of the app's own kicks runs it too.)

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_beat_kick.dart'
    show BeatStrike, KickCut;
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart' show KickAt;
import 'package:viper4windows/services/zaag/zaag_design_kick.dart'
    show strikeDesign;

/// How loud low and metal of a kick really are, step by step: measured from
/// its sound. The picture shows it as soon as there is one and until then
/// draws the kick from its numbers.
class KickOutline {
  /// The kick that was measured.
  final KickDesign kick;

  /// 0 to 1 for each of the [kMoveSteps] steps of every beat.
  final List<double> low, metal;
  const KickOutline(this.kick, this.low, this.metal);

  /// Measures [strike] (left and right in turn), whose beats are [beat]
  /// seconds long. (Quick, but not for the thread that draws.)
  factory KickOutline.measure(
    KickDesign kick,
    Float32List strike,
    double beat, {
    int sr = 44100,
  }) {
    final steps = math.max(1, (kick.beats * kMoveSteps).round());
    final low = List.filled(steps, 0.0), metal = List.filled(steps, 0.0);
    final per = beat * sr / kMoveSteps;
    final kl = 1 - math.exp(-2 * math.pi * 150 / sr);
    final km = 1 - math.exp(-2 * math.pi * 700 / sr);
    var l1 = 0.0, l2 = 0.0, m1 = 0.0, m2 = 0.0;
    final many = strike.length ~/ 2;
    for (var i = 0; i < many; i++) {
      final s = i ~/ per;
      if (s >= steps) break;
      final v = (strike[2 * i] + strike[2 * i + 1]) / 2;
      l1 += kl * (v - l1);
      l2 += kl * (l1 - l2);
      m1 += km * (v - m1);
      final h = v - m1;
      m2 += km * (h - m2);
      low[s] += l2 * l2;
      metal[s] += (h - m2) * (h - m2);
    }
    // (A step is shorter than a wave of the low: over a few of them it is seen
    // as steady as it is heard.)
    final waves = [...low];
    for (var i = 0; i < steps; i++) {
      var sum = 0.0, many = 0;
      for (var d = -2; d <= 2; d++) {
        if (i + d < 0 || i + d >= steps) continue;
        sum += waves[i + d] * (3 - d.abs());
        many += 3 - d.abs();
      }
      low[i] = sum / many;
    }
    for (final x in [low, metal]) {
      final most = x.reduce(math.max);
      for (var i = 0; i < steps; i++) {
        x[i] = most <= 1e-12 ? 0 : math.sqrt(x[i] / most);
      }
    }
    return KickOutline(kick, List.unmodifiable(low), List.unmodifiable(metal));
  }

  /// Strikes [kick] and measures that.
  factory KickOutline.of(KickDesign kick, KickAt at) {
    final beat = 60 / at.bpm;
    return KickOutline.measure(
      kick,
      strikeDesign(
        kick,
        BeatStrike(
          homeHz: at.homeHz,
          beat: beat,
          sec: kick.beats * beat,
          cut: kick.beats < 0.5
              ? KickCut.quarter
              : kick.beats < 1
              ? KickCut.half
              : KickCut.whole,
          held: kick.beats > 1 || kick.beats == 1 && kick.asMove != null,
        ),
      ),
      beat,
    );
  }

  /// One of these at [beat].
  static double level(List<double> x, double beat) =>
      x[(beat * kMoveSteps).floor().clamp(0, x.length - 1)];
}
