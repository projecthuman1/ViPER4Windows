// The bass of the second Latin Growl engine ("Higher bass"): one sine on
// the kick's own note under each strike, as long as the hit is heard,
// level-matched to the strike and in phase with it. The send is kept
// exactly as it was handed over; the part under "in the app" adds it to
// a strike.

import 'dart:math';
import 'dart:typed_data';

double _ease(double x) {
  x = x.clamp(0, 1);
  return x * x * (3 - 2 * x);
}

// One pitched oscillator, no reverb or noise. Add the mono return once.
// Compensate for coherent reinforcement when the sine shares the kick note.
Float32List focusSend(
  Float32List x,
  int sr, {
  required double hz,
  required double beat,
  required int frames,
  bool lower = false,
  double level = 1,
}) {
  final n = min(frames, x.length ~/ 2);
  final out = Float32List(n);
  final duration = n / sr;
  if (duration <= .205 || level <= 0) return out;
  final half = hz > 74 || (lower && hz >= 45);
  final f = half ? hz * .5 : hz;
  if (f < 22 || f > 74) return out;
  double re = 0, im = 0, energy = 0;
  final omega = 2 * pi * hz / sr;
  for (int i = 0; i < n; i++) {
    final m = (x[2 * i] + x[2 * i + 1]) * .5;
    final w = _ease((i / sr - .065) / .05) * _ease((duration - i / sr) / .04);
    re += m * w * cos(i * omega);
    im -= m * w * sin(i * omega);
    energy += m * m;
  }
  final phase = atan2(im, re) * (half ? .5 : 1);
  double power = 0, cross = 0, env2 = 0;
  for (int i = 0; i < n; i++) {
    final env =
        _ease((i / sr - .075) / min(.104, beat * .21)) *
        _ease(((n - 1 - i) / sr - .018) / min(.118, duration * .32));
    final s = env * cos(2 * pi * f * i / sr + phase);
    power += s * s;
    env2 += env * env;
    cross += s * (x[2 * i] + x[2 * i + 1]) * .5;
    out[i] = s;
  }
  if (power < 1e-10) return Float32List(n);
  final target =
      energy /
      n *
      env2 *
      1.13 *
      pow(level.clamp(0, 1.5) * _ease((duration - .205) / .18), 2);
  final gain =
      (sqrt(cross * cross + power * target) - cross.abs()) /
      power *
      (cross < 0 ? -1 : 1);
  for (int i = 0; i < n; i++) {
    out[i] *= gain;
  }
  return out;
}

// ------------------------------------------------------- in the app

/// [strike] (stereo, as the synth made it) with its bass for a hit that is
/// heard for [frames] frames (0 or less: the whole strike): the send added
/// once to both channels, nothing else touched. A new buffer.
Float32List withGrowlBass(
  Float32List strike,
  int sr, {
  required double hz,
  required double beat,
  required int frames,
}) {
  final whole = strike.length ~/ 2;
  final wet = focusSend(
    strike,
    sr,
    hz: hz,
    beat: beat,
    frames: frames > 0 ? frames : whole,
  );
  final out = Float32List.fromList(strike);
  for (var i = 0; i < wet.length; i++) {
    out[2 * i] += wet[i];
    out[2 * i + 1] += wet[i];
  }
  return out;
}
