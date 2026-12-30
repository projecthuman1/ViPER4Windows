// A long kick in the mix. It fills the master up to its ceiling for as long
// as it holds, so every drum of the song that hits meanwhile goes over it,
// and the limiter turned the whole edit down for that: the held bass dipped
// by 4 to 8 dB on every drum and took 100 ms to come back. Here the drum
// gives way instead.

import 'dart:math' as math;
import 'dart:typed_data';

/// What a drum of the song does to a long kick (see [steadyHolds]).
enum HoldMix {
  classic(
    'Classic',
    'Every loud drum of the song pushes a long kick down for a moment.',
  ),
  steady(
    'Steady',
    'A long kick holds its level while the drums of the song hit, and a high '
        'note in it is never turned down for the voice.',
  );

  final String label, help;
  const HoldMix(this.label, this.help);

  static HoldMix named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => classic);
}

/// What the long kicks of KRACH sound like once their hit is over (its other kicks go
/// along: rough ones are all as they were before there was a choice).
enum LongKrach {
  rough(
    'Rough (before)',
    'KRACH as it was: its long kicks stay as rough as their hit, and its boom '
        'sinks onto its note.',
  ),
  electric(
    'Electric',
    'The hit stays rough, then a long KRACH kick buzzes on its low note, '
        'without static.',
  ),
  driven(
    'Driven',
    'One falling low note pushed through three clips: wide, deep, and all of it '
        'in tune.',
  );

  final String label, help;
  const LongKrach(this.label, this.help);

  /// [rough] for a missing or unknown one: what anything made before there was a
  /// choice was made with.
  static LongKrach named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => rough);
}

/// The most a drum is turned down under a long kick, dB; the rest of what
/// goes over the kick is cut off.
const kDrumDownDb = 4.0;

/// How far what plays with a long kick may go over it before it is turned
/// down, dB: so little is only cut off. (A long kick is flat on top, where
/// the quietest note of the song goes over it.)
const kOverHoldDb = 0.75;

/// Keeps the long kicks level under the master's limiter, in place. In every
/// one of [spans] (seconds, in time order) nothing goes over the kick's own
/// peaks, or over [room] where they are lower (the level the master's
/// ceiling stands at): what plays with the kick is turned down where it
/// would by more than [kOverHoldDb], by [kDrumDownDb] at most, and what is
/// over after that is cut off. [kicks] times [gain] are the kicks in [mix];
/// with [bed], the ones that play over it later: what plays with them is
/// only turned down (without them, nothing needs cutting).
void steadyHolds(
  Float32List mix,
  Float32List kicks,
  int sr, {
  required double gain,
  required double room,
  required List<(double, double)> spans,
  bool bed = false,
}) {
  final frames = math.min(mix.length, kicks.length) ~/ 2;
  if (gain <= 0 || room <= 0) return;
  // A turn of the lowest note either side: the kick's peak is the same all
  // through a hold.
  final turn = (0.031 * sr).round();
  final look = (0.003 * sr).round(), edge = math.max(1, (0.005 * sr).round());
  final release = math.exp(-1 / (0.05 * sr));
  final least = math.pow(10, -kDrumDownDb / 20).toDouble();
  final over = math.pow(10, kOverHoldDb / 20).toDouble();
  var done = 0;
  for (final (from, to) in spans) {
    final a = math.max(done, (from * sr).round());
    final b = math.min(frames, (to * sr).round());
    done = math.max(done, b);
    final n = b - a;
    if (n < 4 * edge) continue;
    // The kick's own peak around each frame.
    final own = Float32List(n);
    for (var i = 0; i < n; i++) {
      final j = 2 * (a + i);
      own[i] = gain * math.max(kicks[j].abs(), kicks[j + 1].abs());
    }
    final top = _around(own, turn, math.max);
    // How far what plays with it has to come down, frame by frame.
    final need = Float32List(n)..fillRange(0, n, 1);
    var any = false;
    for (var i = 0; i < n; i++) {
      final most = top[i] = math.max(top[i], room);
      for (var c = 0; c < 2; c++) {
        final j = 2 * (a + i) + c;
        final k = gain * kicks[j];
        final rest = bed ? mix[j].toDouble() : mix[j] - k;
        final sum = k + rest;
        if (sum.abs() <= most) continue;
        any = true;
        if (sum.abs() <= most * over) continue;
        final side = sum.sign;
        final g = (most * over - side * k) / (side * rest);
        need[i] = math.min(need[i], g.clamp(least, 1.0));
      }
    }
    if (!any) continue;
    // In over 3 ms before the drum, out over 50 ms after it.
    final ahead = _around(need, look, math.min);
    var g = 1.0;
    for (var i = 0; i < n; i++) {
      final want = ahead[i];
      g = want < g
          ? g + (want - g) * math.min(1, 6 / look)
          : want + (g - want) * release;
      g = need[i] = math.min(g, need[i]);
    }
    for (var i = 0; i < n; i++) {
      final fade = math.min(1.0, math.min(i + 1, n - i) / edge);
      for (var c = 0; c < 2; c++) {
        final j = 2 * (a + i) + c;
        final k = gain * kicks[j];
        final rest = bed ? mix[j].toDouble() : mix[j] - k;
        final all = k + need[i] * rest;
        final now = bed ? all : all.clamp(-top[i], top[i]).toDouble();
        mix[j] += fade * (now - k - rest);
      }
    }
  }
}

/// The largest ([math.max]) or smallest ([math.min]) of [x] within [reach]
/// either side of each of its values.
Float32List _around(
  Float32List x,
  int reach,
  double Function(double a, double b) most,
) {
  final n = x.length, width = 2 * reach + 1;
  // (Best up to here and from here on, in blocks as wide as the window: any
  // window is the end of one and the start of the next.)
  final left = Float32List(n), right = Float32List(n);
  for (var i = 0; i < n; i++) {
    left[i] = i % width == 0 ? x[i] : most(left[i - 1], x[i]);
  }
  for (var i = n - 1; i >= 0; i--) {
    right[i] = i == n - 1 || (i + 1) % width == 0
        ? x[i]
        : most(right[i + 1], x[i]);
  }
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    final a = math.max(0, i - reach), b = math.min(n - 1, i + reach);
    out[i] = a ~/ width != b ~/ width
        ? most(right[a], left[b])
        : a % width == 0
        ? left[b]
        : right[a];
  }
  return out;
}
