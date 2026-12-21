// The long kick's synthesized voice: one continuous note with a single
// punch at its start, whose vowel ("o" to "waa") opens and starts over on
// every kick beat. Forty harmonics of the note, each with its own level and
// phase (a closed and an open set, moved between over the beat), and
// fixed clusters of higher ones that rasp near the bass's zero crossings.
// Nothing is filtered, gated or struck again, and nothing glides.

import 'dart:math';
import 'dart:typed_data';

/// The version of [synthZaagVoice]'s sound: its tables and constants. A
/// change that is heard gets a new number.
const kZaagVoiceVersion = 1;

/// What a long kick is made of (see [synthZaagVoice]).
enum LongSound {
  /// The recorded long kicks, held (see loopKick in zaag_long_kick.dart).
  recorded('Recorded', 'The recorded long kicks, as before.', {}),
  plain('Plain', 'Synthesized: a deep growl that opens once per kick beat.', {
    'screech': 0,
    'depth': 1,
    'throat': 1,
    'edge': 1,
    'grit': 1,
  }),
  bite(
    'Bite',
    'Synthesized: Plain with a wider vowel, more throat and a sharper top.',
    {'screech': 0, 'depth': 1.35, 'throat': 1.55, 'edge': 1.48, 'grit': 1.18},
  ),
  screech(
    'Screech',
    'Synthesized: a bright saw tone on top that pumps only lightly.',
    {'screech': 1, 'depth': 1, 'throat': 1, 'edge': 1, 'grit': 1},
  ),
  razor(
    'Razor',
    'Synthesized: Screech with more throat and grit and a softer top.',
    {'screech': 1, 'depth': 1.45, 'throat': 1.65, 'edge': 0.70, 'grit': 1.40},
  ),

  /// The kick the style plays, held (see HoldCache in zaag_long_kick.dart).
  kick(
    'Same as the kicks',
    'The style\'s own kick, held on its note and pumping on every kick beat: '
        'one sound with the short kicks (P4\'s kick; with another kick '
        'engine, the kick played, held).',
    {},
  );

  final String label, help;

  /// [synthZaagVoice]'s controls for it, as they are (none: not synthesized).
  final Map<String, double> controls;
  const LongSound(this.label, this.help, this.controls);

  /// Whether [synthZaagVoice] makes it.
  bool get synthesized => controls.isNotEmpty;

  /// The sound saved as [name] (recorded for a name from before there was a
  /// choice, or an unknown one).
  static LongSound named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => recorded);
}

/// The long kicks' sound unless another is picked: the kick itself, held.
const kMainLongSound = LongSound.kick;

/// The settings' long kick sound version: settings saved before 2 that
/// play Screech (the default then) move to [kMainLongSound] once.
const kLongSoundVersion = 2;

// Harmonic levels in dB relative to the sub. Each row describes a vowel,
// not a recorded waveform. The oscillators run through the beat boundary.
const _closed = [
  0,
  0,
  -21,
  -13,
  -21,
  -20,
  -23,
  -25,
  -25,
  -31,
  -30,
  -38,
  -37,
  -34,
  -34,
  -35,
  -32,
  -35,
  -37,
  -33,
  -40,
  -37,
  -44,
  -32,
  -39,
  -32,
  -41,
  -35,
  -46,
  -47,
  -38,
  -44,
  -38,
  -38,
  -37,
  -36,
  -42,
  -39,
  -44,
  -47,
  -38,
];
const _open = [
  0,
  0,
  -28,
  -13,
  -24,
  -26,
  -24,
  -34,
  -24,
  -30,
  -24,
  -31,
  -23,
  -28,
  -25,
  -30,
  -26,
  -33,
  -32,
  -34,
  -42,
  -34,
  -38,
  -33,
  -37,
  -33,
  -39,
  -38,
  -36,
  -46,
  -36,
  -44,
  -40,
  -42,
  -45,
  -44,
  -40,
  -42,
  -37,
  -46,
  -37,
];
const _phase = [
  0,
  0,
  2.9,
  2.7,
  -.2,
  -.6,
  2.4,
  2.5,
  -1.4,
  -.8,
  1.1,
  .8,
  2.4,
  2.6,
  -2.2,
  -1.4,
  .1,
  .6,
  2.3,
  2.7,
  -1.9,
  -1.9,
  -1.4,
  .1,
  1.1,
  2.7,
  -2.8,
  -.8,
  -1.1,
  2.4,
  .4,
  1,
  2.8,
  3.1,
  -.7,
  -.2,
  2,
  2.2,
  -.2,
  -2.3,
  -2.7,
];
const _shift = [
  0,
  0,
  .9,
  -.1,
  .6,
  -.4,
  .7,
  2.1,
  .6,
  2,
  .6,
  2.6,
  1.9,
  3.35,
  2.9,
  3.4,
  3.2,
  3.7,
  3.6,
  4,
  3.8,
  4.5,
  4,
  5,
  4,
  5.2,
  4,
  6,
  4.1,
  5,
  5.4,
  5,
  6.7,
  6.6,
  6,
  7.8,
  6,
  8,
  6,
  7,
  8,
];
const _bright = [
  0,
  0,
  -24,
  -13,
  -23,
  -23,
  -26,
  -28,
  -26,
  -30,
  -28,
  -34,
  -32,
  -40,
  -30,
  -32,
  -29,
  -32,
  -37,
  -31,
  -28,
  -32,
  -22,
  -34,
  -18,
  -34,
  -22,
  -29,
  -18,
  -28,
  -26,
  -32,
  -32,
  -26,
  -31,
  -29,
  -27,
  -26,
  -35,
  -38,
  -33,
];
const _blade = [
  0,
  0,
  -2.4,
  2.8,
  .7,
  -1.2,
  -2.4,
  .3,
  .5,
  1.5,
  1.5,
  -2.5,
  -2.2,
  .1,
  .9,
  2,
  -2,
  -2,
  2.4,
  .4,
  -1,
  2.4,
  1.8,
  2.8,
  -1.5,
  -.1,
  1.5,
  2.7,
  -1.8,
  -.9,
  .4,
  .2,
  3.1,
  3,
  -.7,
  .3,
  2.2,
  3.1,
  -2.9,
  -2.6,
  -2.9,
];
double _smooth(double x) {
  x = x.clamp(0, 1);
  return x * x * (3 - 2 * x);
}

double _gain(num db) => exp(db * ln10 / 20);
double _limit(double x) {
  final a = x.abs();
  if (a < .86) return x;
  return x.sign * (1 - .14 * exp(-(a - .86) / .14));
}

/// A long kick on [hz] for [sec] seconds, stereo interleaved, peak 1. [beat]
/// is the kick beat in seconds: the vowel and the phase motion start over
/// on it, the note and the punch do not. [p]: screech (above 0: the bright
/// tables), depth (how far harmonics 9 to 17 move over the beat), throat
/// (harmonics 8 to 18), edge (19 to 40 and the rasp) and grit (how much one
/// cycle differs from the next); each 1 when left out.
///
/// The same note every time: its own random numbers, in a fixed order.
Float32List synthZaagVoice({
  required double hz,
  required double sec,
  int sr = 44100,
  Map<String, double> p = const {},
  double beat = .3875,
}) {
  if (beat <= 0) beat = .3875;
  final bright = (p['screech'] ?? 0) > 0,
      depth = p['depth'] ?? 1.0,
      edge = p['edge'] ?? 1.0,
      grit = p['grit'] ?? 1.0,
      throat = p['throat'] ?? 1.0;
  final rng = Random(2077), n = (sec * sr).round(), out = Float32List(n * 2);
  double rand() => rng.nextDouble() * 2 - 1;
  const tau = 2 * pi, size = 2048;
  // Fixed harmonic clusters form short rasps near the bass zero crossings.
  final tables = List.generate(3, (j) => Float64List(size + 1));
  for (int h = 41; h * hz < min(16500, sr * .44); h++) {
    final f = h * hz,
        a =
            (bright ? 0.039 : .011) *
            pow(2000 / f, .38) *
            (1 - _smooth((f - 11500) / 5000));
    final k = h % 3,
        ph =
            h * (pi / 2 + [.02, -.10, .13][k]) + rand() * (bright ? 1.8 : 1.25);
    for (int i = 0; i <= size; i++) {
      tables[k][i] += a * cos(tau * h * i / size + ph);
    }
  }
  double read(int k, double phase) {
    final u = (phase % 1) * size, i = u.floor();
    return tables[k][i] + (tables[k][i + 1] - tables[k][i]) * (u - i);
  }

  final jitter = List.generate(
    (sec * hz).ceil() + 4,
    (_) => List.generate(10, (_) => rand()),
  );
  double peak = 0, phase = -pi / 2, prev = 0;
  final amps = Float64List(41),
      angles = Float64List(41),
      da = Float64List(41),
      dp = Float64List(41);
  const block = 16;
  for (int i = 0; i < n * 2; i++) {
    final t = i / (sr * 2),
        u = t / beat % 1,
        c = t * hz,
        j = c.floor(),
        w = _smooth(c - j);
    double noise(int k) => jitter[j][k] * (1 - w) + jitter[j + 1][k] * w;
    final vowel = _smooth((u - .14) / .41) * (1 - _smooth((u - .75) / .24));
    final turn = _smooth((u - .12) / .55) * (1 - _smooth((u - .71) / .31));
    final motion = turn + .022 * noise(0) * grit;
    if (i % block == 0) {
      for (int h = 1; h <= 40; h++) {
        double db = (_closed[h] + (_open[h] - _closed[h]) * vowel).toDouble();
        double angle = _phase[h] + _shift[h] * motion;
        if (bright) {
          db =
              _bright[h] +
              (h == 4
                      ? -7
                      : h == 6
                      ? -4
                      : h == 12
                      ? 15
                      : h == 10
                      ? 6
                      : h == 11
                      ? 3
                      : h == 13
                      ? 10
                      : h >= 20
                      ? 1.2
                      : 0) *
                  vowel;
          angle = _blade[h] + (h <= 3 ? 0.1 : h * .064) * motion;
        }
        if (h >= 9 && h <= 17) db += (depth - 1) * 10 * (vowel - .48);
        if (h >= 4) db += grit * noise(h % 7) * (h < 8 ? 2.1 : 4.2);
        if (h >= 8) angle += grit * .12 * noise((h + 3) % 9);
        if (!bright && h == 12) db -= 1.5 * vowel;
        if (bright && h == 12) db += 3 * noise(8);
        if (bright && h >= 20) db -= 1.2;
        final a =
            _gain(db) *
            (h >= 19
                ? edge
                : h >= 8
                ? throat
                : 1);
        da[h] = (a - amps[h]) / block;
        dp[h] = (angle - angles[h]) / block;
      }
    }
    final drop = exp(-t / .013);
    phase += tau * (hz + 175 * drop + 1450 * exp(-t / .0014)) / (sr * 2);
    double body = 0;
    for (int h = 1; h <= 40; h++) {
      amps[h] += da[h];
      angles[h] += dp[h];
      if (h * (hz + 175 * drop) < sr * .43) {
        body += amps[h] * cos(h * phase + angles[h]);
      }
    }
    final q = phase / tau + (bright ? 0.010 : .031) * motion;
    double rasp = 0, side = 0;
    for (int k = 0; k < 3; k++) {
      final z =
          read(k, q + .0009 * grit * noise(7 + k)) *
          (1 + .36 * grit * noise(k + 2));
      rasp += z;
      side += z * (k - 1);
    }
    final air = edge * (bright ? 1.0 : .86 + .35 * vowel) * _smooth(t / .024);
    final click =
        exp(-t / .008) * (.65 * rand() + .6 * sin(phase * 2)) +
        .54 * exp(-t / .031) * sin(phase * 3.0);
    final dry = body * (bright ? 1.16 : .96) + click + rasp * air;
    final center = _limit(dry);
    final fade = _smooth(t / .0004) * _smooth((sec - t) / .012);
    final stereo = .10 * side * air * (1 - center.abs());
    if (i.isOdd) {
      final mono = (prev + center) * .5;
      out[i - 1] = (mono + stereo) * fade;
      out[i] = (mono - stereo) * fade;
      peak = max(peak, max(out[i - 1].abs(), out[i].abs()));
    }
    prev = center;
  }
  if (n > 0) out[0] = out[1] = out[2 * n - 2] = out[2 * n - 1] = 0;
  if (peak > 0) {
    for (int i = 0; i < out.length; i++) {
      out[i] /= peak;
    }
  }
  return out;
}
