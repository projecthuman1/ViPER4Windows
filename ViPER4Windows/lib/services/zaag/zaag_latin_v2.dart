// The second Latin Growl performance: every strike is articulated by
// where it falls and how long it rings (six shapes per voice), so the
// same note never repeats one waveform beat after beat. The synthesis is
// kept exactly as it was handed over; the part under "in the app" picks
// the shape of a hit.

import 'dart:math';
import 'dart:typed_data';

import 'zaag_style_voice.dart';

const latinV2Version = 2;
// Private name intentionally avoids stacking the V1 processor on this voice.
const _source = StyleVoice(
  'V2 source',
  110,
  false,
  1.14,
  1.45,
  1.75,
  1.35,
  .63,
  1110,
  1.08,
  1.02,
  12600,
  1.12,
  .16,
  .04,
);
double _s(double u) {
  u = u.clamp(0, 1);
  return u * u * (3 - 2 * u);
}

double _sat(double z) => z / sqrt(1 + z * z);

// grid16 is a sixteenth index relative to the start of the phrase.
int articulation(int grid16, double audibleBeats) {
  if (audibleBeats < .39) return 5;
  if (audibleBeats < .69) return 4;
  return const [0, 1, 2, 3, 0, 2, 1, 3][(grid16 ~/ 4) % 8];
}

Float32List latinV2({
  required double hz,
  required double beat,
  int sr = 44100,
  int bank = 0,
  int shape = 0,
}) {
  final k = bank % 3, v = shape % 6;
  final x = synthStyleStrike(
    _source,
    hz: hz,
    beat: beat,
    sr: sr,
    bank: k,
    edits: {
      'punch': const [.71, .46, .60, .52, .64, .46][v],
      'knockHz': const [980.0, 1420.0, 1180.0, 820.0, 1480.0, 1780.0][v],
      'edge': const [2.38, 1.83, 2.46][k],
    },
  );
  final n = x.length ~/ 2;
  final h = ([246, 274, 298][k] / hz).round().clamp(4, 10);
  final q = ([508, 534, 597][k] / hz).round().clamp(h + 2, 19);
  final rng = Random(3908 + 71 * k + v);
  final random = List.generate(
    3,
    (_) => List.generate(
      (hz * n / sr).ceil() + 4,
      (_) => rng.nextDouble() * 2 - 1,
    ),
  );
  final stretch = const [1.0, .92, 1.04, .86, .49, .26][v];
  final delay = const [.12, .19, .075, .11, .055, .025][v];
  final accent = const [.22, .48, .31, .63, .32, .50][v];
  final tilt = const [0.0, .8, -.51, 1.45, -.19, 1.22][v];
  double phase = -pi / 2, last = 0, dc = 0, peak = 0;
  final pole = exp(-2 * pi * 16 / sr);
  for (int i = 0; i < n; i++) {
    final t = i / sr,
        u = t / beat / stretch,
        c = t * hz,
        cy = c.floor(),
        w = _s(c - cy);
    double grain(int k) => random[k][cy] * (1 - w) + random[k][cy + 1] * w;
    final a = grain(0), b = grain(1), r = grain(2);
    final open = _s((u - delay) / (k == 1 ? .72 : .50));
    final turn = _s((u - .47) / .34);
    final dip = _s((u - .33) / .12) * (1 - _s((u - .46) / .11));
    final snap = _s((u - .043) / .08) * (1 - _s((u - .15) / .19));
    final close = 1 - _s((u - .87) / .21);
    final env = _s((t - .009) / .036) * close;
    final rasp =
        (.07 + (k == 1 ? .41 : .15) * snap + open * (.13 + accent * turn)) *
        (1 + .26 * a);
    final low =
        (.12 + .64 * open + .16 * snap) *
        (1 - (k == 1 ? .63 : .12) * dip) *
        (1 + .14 * r);
    final mid = .5 * (x[2 * i] + x[2 * i + 1]), side = x[2 * i] - mid;
    double sum = 0;
    for (int j = 0; j < 2; j++) {
      final time = (i + .5 * j) / sr;
      phase +=
          pi * (hz + 175 * exp(-time / .013) + 1450 * exp(-time / .0014)) / sr;
      final p = phase;
      final l = h * p + .42 + .29 * open + .34 * a + tilt * .35;
      final g = q * p + 1.27 + tilt + .81 * b + .62 * turn;
      // Neighbouring partials trade strength over each cycle. The bass never detunes.
      final chest =
          .22 * cos(2 * p + 2.6) +
          .11 * cos(3 * p + .8) +
          .08 * cos(4 * p - .6);
      final throat =
          cos(l) +
          (.36 + .28 * b) * cos(l + p + .6) +
          (.13 + .12 * a) * cos(l - p - 1.5);
      final teeth =
          cos(g) + (.5 + .22 * r) * cos(g + p - .6) + .24 * cos(g - p + 1.6);
      final split = const [.9, .77, .53][k];
      final grow =
          split * low * throat + const [.60, .78, 1.32][k] * rasp * teeth;
      // Asymmetric clipping of the upper layer gives a moving edge to the growl.
      final bias = .24 + .19 * b + .24 * sin(p + .7);
      final bite = _sat((2.3 + 1.6 * turn) * grow + bias) - _sat(bias);
      final buzz =
          .12 *
          (.36 + open) *
          (1 + .45 * r) *
          (cos(3 * l + 1.2 * b) +
              .72 * cos(5 * l + p + .9 * a) +
              .44 * cos(7 * g + 1.8 * r));
      final z =
          mid * (1 - .21 * open * close) +
          env * (chest + .84 * grow + .24 * bite + buzz);
      sum += .5 * _sat(z * (2.57 + .49 * snap + .27 * r));
    }
    final hp = sum - last + pole * dc;
    dc = hp;
    last = sum;
    final fade =
        _s(t / .00045) *
        _s((n - 1 - i) / (.013 * sr)) *
        (1 - (k == 1 ? .27 : .055) * dip) *
        (1 - (k == 1 ? .37 : .11) * _s((u - .86) / .2));
    for (int ch = 0; ch < 2; ch++) {
      final y = (hp + (ch == 0 ? side : -side)) * fade;
      peak = max(peak, y.abs());
      x[2 * i + ch] = y;
    }
  }
  if (peak > 0) {
    for (int i = 0; i < x.length; i++) {
      x[i] *= .89 / peak;
    }
  }
  return x;
}

// ------------------------------------------------------- in the app

/// The shape ([articulation]) of a hit at [t] seconds that rings [maxLen]
/// seconds (0: as long as it likes) and is gated after [gate] seconds (0:
/// not gated), on a kick grid of [beat] seconds. Its place is counted in
/// sixteenths of that grid from the song's first downbeat along the song's
/// own [beats] (the beat grid of the edit, [downbeat] the first bar's), so
/// it stays where it is when other hits are skipped, moved or edited, and
/// only a changed gate or length gives the hit another shape.
int growlShape({
  required double t,
  required double maxLen,
  required double gate,
  required double beat,
  required List<double> beats,
  required int downbeat,
  required double beatSec,
}) {
  final rings = maxLen > 0 && gate > 0
      ? min(maxLen, gate)
      : gate > 0
      ? gate
      : maxLen;
  final audible = rings > 0 ? rings / beat : 1.0;
  final sixteenth = beat / 4;
  int grid;
  if (beats.isEmpty) {
    grid = (t / sixteenth).round();
  } else {
    // The last song beat at or before the hit, then sixteenths from it.
    var lo = 0, hi = beats.length - 1;
    while (lo < hi) {
      final m = (lo + hi + 1) >> 1;
      if (beats[m] <= t + 1e-4) {
        lo = m;
      } else {
        hi = m - 1;
      }
    }
    final from = min(max(downbeat, 0), beats.length - 1);
    grid =
        ((lo - from) * 4 * beatSec / beat).round() +
        ((t - beats[lo]) / sixteenth).round();
  }
  return articulation(grid % 128, audible);
}

/// [bank]'s strike in the second performance, as [SynthBank.strike] makes
/// the first: on its note, for the grid, whole, peak 0.89.
Float32List growlStrike(
  SynthBank bank,
  double semis,
  double beat,
  int sr,
  int shape,
) => latinV2(
  hz: bank.hz(semis),
  beat: beat,
  sr: sr,
  bank: bank.local,
  shape: shape,
);
