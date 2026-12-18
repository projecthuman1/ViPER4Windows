part of 'zaag_style_voice.dart';

// Separate timbre under Latin zaag. Keep the arrangement's original style key.
const latinGrowl = StyleVoice(
  'Latin Growl',
  110,
  false,
  1.18,
  1.78,
  2.16,
  1.22,
  .59,
  1160,
  1.06,
  1.13,
  11200,
  1.12,
  .19,
  .02,
);
const latinGrowlVersion = 1;
const growlBanks = [
  (
    name: 'Motor',
    center: 248.0,
    amount: .70,
    shoulder: .30,
    bark: .30,
    air: .26,
    drive: 2.82,
  ),
  (
    name: 'Swing',
    center: 262.0,
    amount: .56,
    shoulder: .12,
    bark: .13,
    air: .25,
    drive: 2.13,
  ),
  (
    name: 'Snarl',
    center: 590.0,
    amount: .56,
    shoulder: .66,
    bark: .26,
    air: .17,
    drive: 2.90,
  ),
];

// The bass and first impact come from the app's normal oscillator.
// Add a pair of phase-locked formants. The centre never moves within a hit.
Float32List _growl(Float32List base, double hz, double beat, int sr, int bank) {
  final v = growlBanks[bank % 3], n = base.length ~/ 2;
  final h = (v.center / hz).round().clamp(4, 20);
  const tau = 2 * pi;
  double phase = -pi / 2, peak = 0, dc = 0, prev = 0;
  final rng = Random(414 + bank % 3);
  double a = 0, b = rng.nextDouble() * 2 - 1;
  int cycle = 0;
  for (int i = 0; i < n; i++) {
    final t = i / sr, u = t / beat, c = t * hz;
    if (c.floor() > cycle) {
      cycle = c.floor();
      a = b;
      b = rng.nextDouble() * 2 - 1;
    }
    final jitter = a + (b - a) * _smooth(c - cycle);
    final rise = _smooth((u - .11) / .79);
    final mouth = pow(rise, .77) * (1 - _smooth((u - .92) / .18));
    final crest = _smooth((u - .31) / .38);
    final blend = _smooth((t - .012) / .052);
    final mid = .5 * (base[2 * i] + base[2 * i + 1]), side = base[2 * i] - mid;
    double y = 0;
    for (int j = 0; j < 2; j++) {
      final time = (i + j * .5) / sr;
      phase +=
          tau *
          (hz + 175 * exp(-time / .013) + 1450 * exp(-time / .0014)) /
          (2 * sr);
      final p = phase;
      final angle = h * p + .51 + .38 * rise + .11 * jitter;
      final vowel =
          cos(angle) +
          v.shoulder * cos(angle + p + .38) +
          .13 * cos(angle - p - 1.2) +
          v.air *
              (.38 + .62 * crest) *
              (cos(2 * angle + .3) +
                  .63 * cos(3 * angle + p) +
                  .35 * cos(5 * angle - .41));
      final grow =
          (.085 + v.amount * (h == 4 ? .84 : 1.0) * mouth) *
          (1 + .09 * jitter) *
          vowel;
      final chest =
          v.bark * cos(2 * p + 2.5) +
          .095 * cos(3 * p + 2.8) +
          .11 * cos(4 * p - .22);
      final z = (mid * (1 - .21 * mouth) + blend * (chest + grow)) * v.drive;
      // Saturation intermodulates the dominant partial with its neighbours.
      y += .5 * z / sqrt(1 + z * z);
    }
    final hp = y - prev + exp(-tau * 14 / sr) * dc;
    prev = y;
    dc = hp;
    final fade = _smooth(t / .0004) * _smooth((n - 1 - i) / (.014 * sr));
    for (int ch = 0; ch < 2; ch++) {
      final value = (hp + (ch == 0 ? side : -side)) * fade;
      base[i * 2 + ch] = value;
      peak = max(peak, value.abs());
    }
  }
  if (peak > 0) {
    for (int i = 0; i < base.length; i++) {
      base[i] *= .89 / peak;
    }
  }
  return base;
}
