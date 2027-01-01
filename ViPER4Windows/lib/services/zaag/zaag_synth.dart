part of 'zaag_remix.dart';

// The synth sound of the remix parts under [SynthTone.richer] and
// [SynthTone.deep]. [SynthTone.classic] never comes here: it stays the
// code in zaag_remix.dart, sample for sample.
//
// One engine builds every note ([_synthNote]) from a [_Spec]: stacks of
// oscillators (saws, pulses, sines, FM, or a classic build copied and
// detuned), each voice on a new start phase per note and drifting a little
// around its pitch (never off it: the drift averages to zero, nothing
// slides), spread across the stereo picture with the outer voices widest;
// a filter that follows the key and opens on each note; drive at four
// times the rate (so it does not fold back as fizz); curved envelopes.
// Each part then plays into its own bus ([_SynthBus]): a light two-band
// squeeze, a chorus, a ping-pong delay that steps back while the part
// plays, and a stereo room with a pre-delay and filters. The low end stays
// mono: the Side under 200 Hz is cut over the whole track, and the track is
// high-passed at 150 Hz as always.
//
// [SynthTone.richer] has only the small changes: the same parts in the
// centre, alive (new phases, drift, the uneven JP-8000 spacing on seven
// voices, curved envelopes, clean drive), and a stereo room in place of
// the plain one. [SynthTone.deep] has all of them.

/// The JP-8000's uneven spacing of seven saws (normalised to the outer
/// one), the outer pair furthest out.
const _jp7 = [-1.000, -0.572, -0.275, 0.0, 0.268, 0.565, 0.977];

/// One stack of oscillators in a note.
class _Osc {
  /// 0 sine, 1 triangle, 2 saw, 3 pulse ([pw] wide), 5 a sine bent by one
  /// [fmRatio] times the note ([fmIndex] deep, dying over [fmDecay] s), -1
  /// the classic build of [_Spec.classic].
  final int wave;
  final double pw;
  final int voices;

  /// Cents to the outer voice; [ratio]: × the note (2: an octave up).
  final double detune, ratio;

  /// The level: [abs] when set (a sine of a patch, its own level), else
  /// [db] against the first stack (whose voices each play [g], 0: one
  /// over the voices, as the classic builds do).
  final double db, abs, g;

  /// How far the voices are panned apart (0..1) and the side voices'
  /// level against the centre one.
  final double width, sideMix;

  /// How the voices crowd around the note (1: evenly spread; more: most of
  /// them near it, a few far out, as the big leads have it).
  final double crowd;

  /// Seconds it rings down over (0: it holds).
  final double ring;
  final double fmRatio, fmIndex, fmDecay;
  const _Osc({
    this.wave = 2,
    this.pw = 0.5,
    this.voices = 1,
    this.detune = 0,
    this.ratio = 1,
    this.db = 0,
    this.abs = 0,
    this.g = 0,
    this.width = 0,
    this.sideMix = 1,
    this.crowd = 1,
    this.ring = 0,
    this.fmRatio = 1,
    this.fmIndex = 0,
    this.fmDecay = 0,
  });
}

/// How one note is built (see [_synthNote]).
class _Spec {
  final List<_Osc> oscs;

  /// The sound a [_Osc.wave] -1 stack copies.
  final RemixSound classic;

  /// Seven voices on the JP-8000's spacing (every voice starts on a new
  /// phase on each note); each voice's slow wander, cents.
  final bool jp;
  final double drift;

  /// A noise burst at the start: its level against the first stack (dB;
  /// 0: none), seconds, and its high-pass (or, [airBp] set, band-pass).
  final double airDb, airMs, airHp, airBp;

  /// A low cut that follows the key (0.7 × the note), and a fixed one
  /// before the filter (Hz, 0: none).
  final bool keyHp;
  final double preHp;

  /// The filter: 0 none, 1 low-pass, 2 band-pass. Its cutoff moves from
  /// [cut] to [cutB] over [cutDecay] s (0: it stays at [cut]), follows the
  /// key ([kt]: × (note / 261.6 Hz)^kt), opens [envOct] octaves on each
  /// note and settles over [envT] s, scales with a build's tone
  /// (× 10^([toneExp] × tone)), and stays under [cutMax] × the rate.
  final int filter, poles;
  final double cut, cutB, cutDecay, kt, envOct, envT, q, toneExp, cutMax;

  /// Drive after the filter, at four times the rate: tanh(k x) / tanh(k),
  /// or with [soft] x / (1 + |x|) as the classic builds have it.
  final double drive;
  final bool soft;

  /// After the drive: a high-pass, peaking EQs (Hz, dB, Q) and a low-pass.
  final double hp, lp;
  final int lpPoles;
  final List<(double, double, double)> eq;

  /// The level over time: seconds in (curved), the decay's time (0:
  /// none) to [sus], seconds out after the note (exponential, about
  /// -26 dB by its end). [rings]: the note rings at least [minLen] s and
  /// has no release. [swell]: the level rises over the note along
  /// 0.25 + 0.75 (t / len)^swell (the reverse bass). [trem]: a 5 Hz level
  /// tremolo.
  final double att, dec, sus, rel, minLen, swell, trem;

  /// How deep the note dips on every quarter of a beat (0: not at all).
  final double pulse;
  final bool rings;

  /// Notes alternate a little left and right (mallets).
  final bool alternate;
  const _Spec({
    required this.oscs,
    this.classic = RemixSound.auto,
    this.jp = false,
    this.drift = 0,
    this.airDb = 0,
    this.airMs = 0.03,
    this.airHp = 4000,
    this.airBp = 0,
    this.keyHp = false,
    this.preHp = 0,
    this.filter = 0,
    this.poles = 2,
    this.cut = 0,
    this.cutB = 0,
    this.cutDecay = 0.1,
    this.kt = 0,
    this.envOct = 0,
    this.envT = 0.1,
    this.q = 0.707,
    this.toneExp = 0,
    this.cutMax = 0.45,
    this.drive = 0,
    this.soft = false,
    this.hp = 0,
    this.eq = const [],
    this.lp = 0,
    this.lpPoles = 2,
    this.att = 0.002,
    this.dec = 0,
    this.sus = 0,
    this.rel = 0.05,
    this.minLen = 0,
    this.swell = 0,
    this.trem = 0,
    this.pulse = 0,
    this.rings = false,
    this.alternate = false,
  });
}

/// The big leads ([RemixSound.big]): many saws far apart but crowded around the
/// note, a layer below and one above, all of it driven hard before the echo.
_Spec _bigSpec(RemixSound s) => switch (s) {
  // (Hollow and narrow: nearly one line of pitch, chopped by the beat.)
  RemixSound.siren => const _Spec(
    oscs: [
      _Osc(wave: 3, voices: 2, detune: 7, width: 0.25),
      _Osc(voices: 2, detune: 9, width: 0.4, db: -10),
      _Osc(wave: 3, ratio: 2, db: -17),
    ],
    drift: 1,
    keyHp: true,
    filter: 1,
    cut: 6500,
    kt: 0.5,
    drive: 2.6,
    eq: [(2600, 2, 0.8)],
    att: 0.003,
    rel: 0.03,
    pulse: 0.85,
  ),
  // (A root, its fifth and its octave, with a hiss on the front.)
  RemixSound.chopped => const _Spec(
    oscs: [
      _Osc(voices: 7, detune: 26, sideMix: 0.85, width: 1, crowd: 1.6),
      _Osc(voices: 5, detune: 22, ratio: 1.5, width: 1, db: -5),
      _Osc(voices: 5, detune: 18, ratio: 2, width: 1, db: -3),
    ],
    jp: true,
    drift: 1.5,
    airDb: -16,
    airMs: 0.05,
    airHp: 3000,
    keyHp: true,
    filter: 1,
    cut: 9000,
    envOct: 0.7,
    envT: 0.1,
    drive: 3.5,
    eq: [(1900, 2, 0.8), (4200, 3, 0.8)],
    att: 0.002,
    dec: 0.22,
    sus: 0.35,
    rel: 0.04,
    pulse: 0.95,
  ),
  RemixSound.festival => const _Spec(
    oscs: [
      _Osc(voices: 15, detune: 46, crowd: 1.7, sideMix: 0.85, width: 1),
      _Osc(
        voices: 7,
        detune: 26,
        crowd: 1.4,
        ratio: 2,
        width: 1,
        sideMix: 0.8,
        db: -7,
      ),
      _Osc(wave: 3, ratio: 0.5, db: -10),
    ],
    drift: 1.2,
    keyHp: true,
    airDb: -20,
    airMs: 0.035,
    airHp: 5000,
    filter: 1,
    cut: 7500,
    kt: 0.3,
    envOct: 0.6,
    envT: 0.15,
    drive: 3.2,
    eq: [(380, -3, 0.8), (1700, 3.5, 0.7), (3600, 1.5, 1)],
    lp: 13000,
    att: 0.004,
    rel: 0.16,
  ),
  RemixSound.rolling => const _Spec(
    oscs: [
      _Osc(voices: 11, detune: 40, crowd: 1.6, sideMix: 0.85, width: 0.9),
      _Osc(
        voices: 7,
        detune: 30,
        crowd: 1.5,
        ratio: 4,
        width: 1,
        sideMix: 0.85,
        db: -8,
      ),
      _Osc(voices: 5, detune: 14, ratio: 0.5, width: 0.3, db: -8),
    ],
    drift: 1.2,
    keyHp: true,
    filter: 1,
    cut: 9000,
    drive: 4,
    eq: [(700, -5, 0.6), (2600, 2, 0.8), (6500, 0.5, 0.8)],
    lp: 11000,
    att: 0.003,
    rel: 0.12,
    pulse: 0.75,
  ),
  _ => const _Spec(
    oscs: [
      _Osc(voices: 13, detune: 34, crowd: 1.8, sideMix: 0.9, width: 0.8),
      _Osc(wave: 3, pw: 0.3, voices: 3, detune: 9, ratio: 0.5, db: -4),
    ],
    drift: 1.5,
    preHp: 250,
    filter: 1,
    cut: 5200,
    kt: 0.3,
    q: 1.6,
    envOct: 0.7,
    envT: 0.2,
    drive: 7,
    hp: 280,
    eq: [(950, 7, 1.8), (1700, -4, 1.6), (2750, 9, 1.8), (6500, -3, 1)],
    lp: 9500,
    att: 0.004,
    rel: 0.1,
  ),
};

_Route _bigRoute(RemixSound s) => switch (s) {
  RemixSound.siren => const _Route(
    'b:siren',
    _BusFx(dlBeats: 0.75, dlFb: 0.25, rvSec: 1.1, rvHp: 500),
    dry: 1.6,
    delay: 0.16,
    reverb: 0.19,
  ),
  RemixSound.chopped => const _Route(
    'b:chopped',
    _BusFx(glue: 0.25, rvSec: 0.8, rvHp: 500),
    reverb: 0.12,
  ),
  RemixSound.festival => const _Route(
    'b:festival',
    _BusFx(glue: 0.6, dlBeats: 0.75, dlFb: 0.4, rvSec: 2.6, rvHp: 400),
    chorus: 0.12,
    delay: 0.2,
    reverb: 0.34,
  ),
  RemixSound.rolling => const _Route(
    'b:rolling',
    _BusFx(glue: 0.6, dlBeats: 0.5, dlFb: 0.45, rvSec: 1.4, rvHp: 400),
    delay: 0.14,
    reverb: 0.3,
  ),
  _ => const _Route(
    'b:crying',
    _BusFx(glue: 0.5, dlBeats: 0.75, dlFb: 0.33, rvSec: 1.5, rvHp: 500),
    chorus: 0.15,
    delay: 0.13,
    reverb: 0.22,
  ),
};

/// A part's own effects (see [_SynthBus]).
class _BusFx {
  /// The two-band squeeze's blend (0: none).
  final double glue;

  /// The chorus: LFO Hz, base delay and depth, ms.
  final double chRate, chBase, chDepth;

  /// The delay: time in beats, feedback (each echo × this).
  final double dlBeats, dlFb;

  /// The room: seconds, pre-delay (s), high-pass in, low-pass out.
  final double rvSec, rvPre, rvHp, rvLp;
  const _BusFx({
    this.glue = 0,
    this.chRate = 0.5,
    this.chBase = 7,
    this.chDepth = 2.5,
    this.dlBeats = 0.75,
    this.dlFb = 0.3,
    this.rvSec = 2.2,
    this.rvPre = 0.02,
    this.rvHp = 300,
    this.rvLp = 8000,
  });
}

/// Where a note goes: its bus ([key] names it, [fx] its effects), how much
/// of it plays dry and how much goes to the chorus, the delay and the room.
class _Route {
  final String key;
  final _BusFx fx;
  final double dry, chorus, delay, reverb;
  const _Route(
    this.key,
    this.fx, {
    this.dry = 1,
    this.chorus = 0,
    this.delay = 0,
    this.reverb = 0,
  });
}

// ---------------------------------------------------------- what plays

/// The styles whose bass is an off-beat pluck (the others swell up as a
/// reverse bass).
const _offBeatBass = {'Hardtekk', 'Tekk bounce', 'Happy hardcore', 'Sped up'};

/// The styles whose stabs are a rave piano in Deep.
const _pianoStabs = {'Happy hardcore', 'Sped up'};

/// How much each sound group's voices drift, cents (Richer and Deep).
double _groupDrift(String group) => switch (group) {
  'Leads' => 1.5,
  'Soft' => 2.5,
  'Stabs' => 1.0,
  'Plucks' => 0.8,
  'Hard leads' => 0.6,
  _ => 1.0,
};

/// The note [kind] (or [sound]) plays under [tone] in [style]; null: its
/// classic build, as it is (the chip sounds).
_Spec? _synthSpec(
  RemixKind kind,
  RemixSound sound,
  SynthTone tone,
  String style,
) {
  if (sound.big) return _bigSpec(sound);
  final deep = tone == SynthTone.deep;
  if (sound != RemixSound.auto) {
    if (sound.group == 'Chip') return null;
    final p = sound.patch;
    if (p != null) return _patchSpec(p, sound, deep);
    return switch (sound) {
      RemixSound.supersaw => _synthSpec(
        RemixKind.lead,
        RemixSound.auto,
        tone,
        style,
      ),
      RemixSound.stab => _stabSpec(deep, style, piano: false),
      RemixSound.pluck => _synthSpec(
        RemixKind.arp,
        RemixSound.auto,
        tone,
        style,
      ),
      RemixSound.marimba => _synthSpec(
        RemixKind.dembow,
        RemixSound.auto,
        tone,
        style,
      ),
      RemixSound.screech => _screechSpec(deep),
      _ => _classicSpec(sound, deep),
    };
  }
  switch (kind) {
    case RemixKind.lead:
      if (!deep) {
        return const _Spec(
          oscs: [_Osc(voices: 7, detune: 24, sideMix: 0.75)],
          jp: true,
          drift: 1.5,
          keyHp: true,
          filter: 1,
          cut: 6000,
          att: 0.004,
          rel: 0.12,
        );
      }
      return _Spec(
        oscs: [
          const _Osc(voices: 7, detune: 24, sideMix: 0.75, width: 0.9),
          // (The octave on top: brighter, wider.)
          _Osc(
            voices: 5,
            detune: 14,
            ratio: 2,
            width: 1,
            sideMix: 0.75,
            db: style == 'Zaagphoric' ? -9 : -11,
          ),
          // (A solid middle under the wide stack.)
          const _Osc(wave: 3, db: -8),
        ],
        jp: true,
        drift: 1.5,
        keyHp: true,
        airDb: -26,
        airMs: 0.03,
        airHp: 4000,
        filter: 1,
        cut: 5000,
        kt: 0.4,
        envOct: 0.8,
        envT: 0.12,
        q: 0.8,
        drive: 1.4,
        eq: const [(3000, 1.5, 0.8)],
        att: 0.004,
        rel: 0.12,
      );
    case RemixKind.pad:
      if (!deep) {
        return const _Spec(
          oscs: [_Osc(voices: 4, detune: 9.5)],
          drift: 2.5,
          filter: 1,
          cut: 2500,
          poles: 4,
          att: 0.25,
          rel: 0.4,
        );
      }
      return const _Spec(
        oscs: [
          _Osc(voices: 7, detune: 16, sideMix: 0.8, width: 1),
          _Osc(voices: 3, detune: 7, width: 0.3, db: -6),
          _Osc(
            wave: 3,
            pw: 0.35,
            voices: 2,
            detune: 6,
            ratio: 2,
            width: 0.8,
            db: -18,
          ),
        ],
        jp: true,
        drift: 2.5,
        filter: 1,
        cut: 1800,
        kt: 0.2,
        envOct: 0.4,
        envT: 0.6,
        att: 0.35,
        rel: 0.5,
      );
    case RemixKind.stab:
      return _stabSpec(deep, style, piano: _pianoStabs.contains(style));
    case RemixKind.arp:
      if (!deep) {
        return const _Spec(
          oscs: [_Osc()],
          filter: 1,
          cut: 800,
          toneExp: 1,
          att: 0.0005,
          dec: 0.08,
          rings: true,
          minLen: 0.2,
        );
      }
      return const _Spec(
        oscs: [
          _Osc(voices: 3, detune: 10, sideMix: 0.7, width: 0.8),
          _Osc(wave: 3, pw: 0.3, ratio: 2, db: -10),
        ],
        drift: 0.8,
        filter: 1,
        cut: 600,
        toneExp: 0.8,
        kt: 0.6,
        envOct: 2.2,
        envT: 0.06,
        q: 1.2,
        drive: 1.2,
        att: 0.001,
        dec: 0.1,
        rings: true,
        minLen: 0.35,
      );
    case RemixKind.dembow:
      if (!deep) {
        return const _Spec(
          oscs: [
            _Osc(wave: 0, ring: 0.05),
            _Osc(wave: 0, ratio: 4, db: -10.5, ring: 0.02),
          ],
          att: 0.001,
          rings: true,
          minLen: 0.4,
        );
      }
      // A struck bar: three partials a little off the harmonic row, the
      // high ones dying first, and a mallet's click.
      return const _Spec(
        oscs: [
          _Osc(wave: 0, ring: 0.18),
          _Osc(wave: 0, ratio: 3.93, db: -9.1, ring: 0.05),
          _Osc(wave: 0, ratio: 9.2, db: -18.4, ring: 0.015),
        ],
        airDb: -20,
        airMs: 0.004,
        airHp: 1500,
        att: 0.001,
        rings: true,
        minLen: 0.45,
        alternate: true,
      );
    case RemixKind.bass:
      final offBeat = _offBeatBass.contains(style);
      if (!deep) {
        return const _Spec(
          oscs: [_Osc(g: 1), _Osc(wave: 0, abs: 0.7)],
          filter: 1,
          cut: 900,
          swell: 1.6,
          att: 0.003,
          rel: 0.02,
        );
      }
      if (offBeat) {
        return const _Spec(
          oscs: [_Osc(wave: 3), _Osc(db: -4)],
          filter: 1,
          cut: 600,
          kt: 0.3,
          envOct: 1.5,
          envT: 0.05,
          q: 1.0,
          drive: 1.8,
          att: 0.002,
          rel: 0.03,
        );
      }
      return const _Spec(
        oscs: [_Osc(voices: 2, detune: 3.5), _Osc(wave: 3, db: -6)],
        // (A low-pass opening with the swell, from 3 to 4.5 times the
        // note: it follows the note, so it never sweeps across the note
        // itself and bends it.)
        filter: 1,
        cut: 4.5 * 261.6,
        kt: 1,
        envOct: -0.6,
        envT: 0.15,
        q: 0.9,
        drive: 2.0,
        swell: 1.6,
        att: 0.003,
        rel: 0.02,
      );
    default:
      return null;
  }
}

/// The stabs: saws (or, [piano], a rave piano built from FM).
_Spec _stabSpec(bool deep, String style, {required bool piano}) {
  if (!deep) {
    return const _Spec(
      oscs: [_Osc(voices: 3, detune: 7, g: 0.25), _Osc(wave: 0, abs: 0.4)],
      drift: 1.0,
      hp: 200,
      lp: 5000,
      att: 0.002,
      dec: 0.0833,
      rings: true,
      minLen: 0.5,
    );
  }
  if (piano) {
    return const _Spec(
      oscs: [
        // (The tine: two copies 5 cents apart, one to each side.)
        _Osc(
          wave: 5,
          voices: 2,
          detune: 2.5,
          width: 0.5,
          fmIndex: 1.6,
          fmDecay: 0.12,
        ),
        // (The hammer's brightness.)
        _Osc(wave: 5, fmRatio: 4, fmIndex: 0.6, fmDecay: 0.03, db: -12),
        // (An edge of saws.)
        _Osc(voices: 2, detune: 4, width: 0.4, db: -14),
      ],
      airDb: -22,
      airMs: 0.008,
      airHp: 2500,
      filter: 1,
      cut: 5500,
      kt: 0.5,
      envOct: 0.8,
      envT: 0.15,
      drive: 1.2,
      eq: [(500, -3, 0.8), (2500, 3, 0.8)],
      att: 0.001,
      dec: 0.35,
      sus: 0.12,
      rel: 0.12,
    );
  }
  final darker = style == 'Oldschool hardcore';
  final rough = style == 'Frenchcore' || darker;
  return _Spec(
    oscs: [
      const _Osc(voices: 5, detune: 15, sideMix: 0.7, width: 0.7),
      if (!darker)
        const _Osc(voices: 3, detune: 10, ratio: 2, width: 0.9, db: -8),
    ],
    drift: 1.0,
    airDb: -24,
    airMs: 0.015,
    airHp: 3000,
    filter: 1,
    cut: 2200,
    kt: 0.5,
    envOct: 1.6,
    envT: 0.07,
    q: 0.9,
    drive: rough ? 2.5 : 2.0,
    hp: 200,
    att: 0.002,
    dec: 0.11,
    rel: 0.05,
  );
}

/// The screech: a vowel that follows the note (a band-pass on it), driven
/// after the filter. Nothing in it moves the pitch.
_Spec _screechSpec(bool deep) {
  if (!deep) {
    return const _Spec(
      oscs: [_Osc(g: 1), _Osc(wave: 3, abs: 1)],
      preHp: 300,
      filter: 2,
      cut: 2200,
      q: 2.5,
      drive: 6,
      soft: true,
      lp: 7000,
      att: 0.004,
      rel: 0.05,
    );
  }
  return const _Spec(
    oscs: [_Osc(voices: 2, detune: 5, width: 0.4), _Osc(wave: 3, db: -6)],
    drift: 0.6,
    filter: 2,
    cut: 3.2 * 261.6,
    kt: 1,
    q: 3,
    envOct: 0.5,
    envT: 0.15,
    drive: 3,
    hp: 250,
    eq: [(4500, -5, 1.5)],
    lp: 6000,
    lpPoles: 4,
    att: 0.003,
    rel: 0.04,
  );
}

/// The sounds with a build of their own that follow their group: the
/// classic build, copied and detuned where the group widens.
_Spec _classicSpec(RemixSound s, bool deep) {
  if (!deep) return _Spec(oscs: const [_Osc(wave: -1)], classic: s);
  return switch (s.group) {
    'Mallets' => _Spec(
      oscs: const [_Osc(wave: -1)],
      classic: s,
      airDb: -20,
      airMs: 0.004,
      airHp: 1500,
      alternate: true,
    ),
    'Bells' => _Spec(
      oscs: const [_Osc(wave: -1, voices: 2, detune: 2, width: 0.6)],
      classic: s,
    ),
    'Organs' => _Spec(
      oscs: const [_Osc(wave: -1)],
      classic: s,
      airDb: -24,
      airMs: 0.003,
      airHp: 2000,
    ),
    'Brass' => _Spec(
      oscs: const [_Osc(wave: -1, voices: 3, detune: 8, width: 0.5)],
      classic: s,
      airDb: -26,
      airMs: 0.04,
      airBp: 2000,
      drive: 1.3,
    ),
    'Soft' => _Spec(
      oscs: const [
        _Osc(wave: -1, voices: 3, detune: 3, width: 0.8, sideMix: 0.7),
      ],
      classic: s,
    ),
    _ => _Spec(oscs: const [_Osc(wave: -1)], classic: s),
  };
}

/// A sound of the Melody sound list built from its [RemixPatch]: Richer
/// keeps the patch and makes it alive; Deep adds its group's changes.
_Spec _patchSpec(RemixPatch p, RemixSound s, bool deep) {
  final group = s.group;
  final wave = switch (p.osc) {
    1 => 1,
    2 => 2,
    3 || 4 => 3,
    5 => 5,
    _ => 0,
  };
  final pw = p.osc == 4 ? 0.25 : 0.5;
  var voices = p.voices.clamp(1, 7);
  var detune = p.detune;
  var width = 0.0, sideMix = 1.0;
  final rings = p.dec > 0 && p.sus <= 0;
  var drift = _groupDrift(group);
  var airDb = 0.0, airMs = 0.03, airHp = 4000.0, airBp = 0.0;
  var kt = 0.0, envOct = 0.0, envT = 0.1;
  var drive = p.drive;
  var soft = p.drive > 0;
  final eq = <(double, double, double)>[];
  final extra = <_Osc>[];
  var trem = 0.0;
  var alternate = false;
  final fixedCut = p.cutA > 0 && p.cutA == p.cutB;
  if (deep) {
    switch (group) {
      case 'Leads':
        if (voices >= 3) {
          sideMix = 0.75;
          width = 0.8;
        }
        if (wave == 2 && voices >= 5) {
          extra.add(
            _Osc(
              voices: 5,
              detune: 0.75 * detune,
              ratio: 2,
              width: 1,
              sideMix: 0.75,
              db: -12,
            ),
          );
          airDb = -28;
        }
        if (fixedCut) {
          envOct = 0.6;
          envT = 0.1;
        }
        if (p.cutA > 0) kt = 0.4;
        if (drive <= 0) {
          drive = 1.3;
          soft = false;
        }
      case 'Hard leads':
        voices = 2;
        detune = 5;
        width = 0.4;
        if (p.cutA > 0) {
          envOct = 0.5;
          envT = 0.15;
        }
        eq.add((4500, -4, 1.2));
      case 'Stabs':
        if (voices > 1) width = 0.7;
        airDb = -24;
        airMs = 0.015;
        airHp = 3000;
      case 'Plucks':
        if (voices >= 3) width = 0.6;
        if (p.cutA > 0) kt = 0.6;
      case 'Mallets':
        airDb = -20;
        airMs = 0.004;
        airHp = 1500;
        alternate = true;
        if (s == RemixSound.vibraphone) trem = 0.15;
      case 'Bells':
        if (voices == 1) {
          voices = 2;
          detune = 2;
        }
        width = 0.6;
      case 'Keys':
        if (voices == 1) {
          voices = 2;
          detune = 2.5;
        }
        width = 0.5;
        airDb = -22;
        airMs = 0.008;
        airHp = 2500;
        if (drive <= 0) {
          drive = 1.2;
          soft = false;
        }
        if (s == RemixSound.housePiano || s == RemixSound.brightPiano) {
          eq
            ..add((500, -3, 0.8))
            ..add((2500, 3, 0.8));
        }
      case 'Organs':
        airDb = -24;
        airMs = 0.003;
        airHp = 2000;
        if (s == RemixSound.fullOrgan && drive <= 0) {
          drive = 1.2;
          soft = false;
        }
      case 'Brass':
        if (voices == 1 && s != RemixSound.horn) {
          voices = 3;
          detune = 8;
        }
        if (voices > 1) width = 0.5;
        airDb = -26;
        airMs = 0.04;
        airBp = 2000;
        if (drive <= 0) {
          drive = 1.3;
          soft = false;
        }
      case 'Soft':
        if (voices == 1) {
          // (The note in the middle, a copy 3 cents either side.)
          voices = 3;
          detune = 3;
          sideMix = 0.7;
        }
        width = 0.8;
        drift = 2.5;
        if (s == RemixSound.warmPad ||
            s == RemixSound.strings ||
            s == RemixSound.slowStrings) {
          extra.add(const _Osc(voices: 3, detune: 7, width: 0.3, db: -6));
          envOct = 0.4;
          envT = 0.6;
        }
    }
  }
  return _Spec(
    oscs: [
      _Osc(
        wave: wave,
        pw: pw,
        voices: voices,
        detune: detune,
        width: width,
        sideMix: sideMix,
        fmRatio: p.fmRatio,
        fmIndex: p.fmIndex,
        fmDecay: p.fmDecay,
      ),
      // (The patch's sines, as it has them.)
      if (p.sub > 0) _Osc(wave: 0, ratio: 0.5, abs: p.sub),
      if (p.oct > 0) _Osc(wave: 0, ratio: 2, abs: p.oct),
      if (p.h3 > 0) _Osc(wave: 0, ratio: 3, abs: p.h3),
      if (p.h4 > 0) _Osc(wave: 0, ratio: 4, abs: p.h4),
      ...extra,
    ],
    jp: voices == 7,
    drift: drift,
    airDb: airDb,
    airMs: airMs,
    airHp: airHp,
    airBp: airBp,
    filter: p.cutA > 0 ? 1 : 0,
    cut: p.cutA,
    cutB: p.cutB,
    cutDecay: p.cutDecay,
    q: p.q.clamp(0.5, 8.0),
    kt: kt,
    envOct: envOct,
    envT: envT,
    // (As the classic patches have it, so a patch keeps its tone.)
    cutMax: 0.15,
    drive: drive,
    soft: soft,
    hp: p.hp,
    eq: eq,
    att: p.att,
    dec: p.dec,
    sus: p.sus,
    rel: p.rel,
    rings: rings,
    minLen: rings ? math.min(1.2, 4 * p.dec) : 0,
    trem: trem,
    alternate: alternate,
  );
}

/// Where [kind] (or [sound]) plays under [tone] in [style].
_Route _synthRoute(
  RemixKind kind,
  RemixSound sound,
  SynthTone tone,
  String style,
) {
  if (sound.big) return _bigRoute(sound);
  final deep = tone == SynthTone.deep;
  final (send, dry) = _send(kind, sound);
  if (!deep || sound.group == 'Chip') {
    // Richer: the same share of the room as Classic, in a stereo room.
    final soft = kind == RemixKind.pad || sound.group == 'Soft';
    return _Route(
      'r:${soft ? 'soft' : 'room'}',
      _BusFx(rvPre: soft ? 0.03 : 0.02),
      dry: dry,
      reverb: send,
    );
  }
  if (sound != RemixSound.auto) {
    final p = sound.patch;
    return switch (sound) {
      RemixSound.supersaw => _synthRoute(
        RemixKind.lead,
        RemixSound.auto,
        tone,
        style,
      ),
      RemixSound.stab => _Route(
        'd:stab',
        const _BusFx(glue: 0.25, dlBeats: 0.5, dlFb: 0.2, rvSec: 0.9),
        delay: 0.08,
        reverb: 0.15,
      ),
      RemixSound.pluck => _synthRoute(
        RemixKind.arp,
        RemixSound.auto,
        tone,
        style,
      ),
      RemixSound.marimba => _synthRoute(
        RemixKind.dembow,
        RemixSound.auto,
        tone,
        style,
      ),
      RemixSound.screech => const _Route(
        'd:screech',
        _BusFx(rvSec: 1.2, rvHp: 500),
        reverb: 0.1,
      ),
      _ => switch (sound.group) {
        'Leads' => _Route(
          'g:Leads',
          const _BusFx(dlFb: 0.25, rvSec: 1.8),
          chorus: 0.2,
          delay: 0.12,
          reverb: send,
        ),
        'Hard leads' => const _Route(
          'g:Hard leads',
          _BusFx(rvSec: 1.2, rvHp: 500),
          reverb: 0.1,
        ),
        'Stabs' => const _Route(
          'g:Stabs',
          _BusFx(glue: 0.25, rvSec: 0.9),
          reverb: 0.15,
        ),
        'Plucks' => _Route(
          'g:Plucks',
          const _BusFx(rvSec: 1.4),
          chorus: (p?.voices ?? 1) < 3 ? 0.1 : 0,
          delay:
              sound == RemixSound.trancePluck ||
                  sound == RemixSound.widePluck ||
                  sound == RemixSound.brightPluck
              ? 0.15
              : 0,
          reverb: send,
        ),
        'Mallets' => const _Route(
          'g:Mallets',
          _BusFx(rvSec: 0.8),
          reverb: 0.14,
        ),
        'Bells' => const _Route(
          'g:Bells',
          _BusFx(rvSec: 2.2, rvPre: 0.025),
          reverb: 0.2,
        ),
        'Keys' => const _Route(
          'g:Keys',
          _BusFx(dlBeats: 0.5, dlFb: 0.2, rvSec: 0.8),
          reverb: 0.18,
        ),
        'Organs' => _Route(
          'g:Organs',
          const _BusFx(chRate: 0.8),
          chorus: 0.35,
          reverb: send,
        ),
        'Brass' => _Route('g:Brass', const _BusFx(rvSec: 1.8), reverb: send),
        'Soft' => _Route(
          'g:Soft',
          const _BusFx(
            chRate: 0.83,
            chBase: 8,
            chDepth: 3,
            rvSec: 3.0,
            rvPre: 0.03,
            rvHp: 350,
            rvLp: 6000,
          ),
          chorus: 0.4,
          reverb: send,
        ),
        _ => _Route('g:${sound.group}', const _BusFx(), reverb: send),
      },
    };
  }
  return switch (kind) {
    RemixKind.lead => const _Route(
      'd:lead',
      _BusFx(glue: 0.3, dlBeats: 0.75, dlFb: 0.3, rvSec: 1.8),
      chorus: 0.25,
      delay: 0.16,
      reverb: 0.28,
    ),
    RemixKind.pad => _Route(
      'd:pad',
      _BusFx(
        chRate: 0.83,
        chBase: 8,
        chDepth: 3,
        rvSec: style == 'Downtempo' ? 3.5 : 3.0,
        rvPre: 0.03,
        rvHp: 350,
        rvLp: 6000,
      ),
      dry: 0.7,
      chorus: 0.45,
      reverb: 0.5,
    ),
    RemixKind.stab when _pianoStabs.contains(style) => const _Route(
      'd:piano',
      _BusFx(dlBeats: 0.5, dlFb: 0.2, rvSec: 0.8),
      delay: 0.08,
      reverb: 0.18,
    ),
    RemixKind.stab => _Route(
      'd:stab',
      _BusFx(
        glue: 0.25,
        dlBeats: 0.5,
        dlFb: 0.2,
        rvSec: style == 'Frenchcore' ? 0.7 : 0.9,
      ),
      delay: 0.08,
      reverb: 0.15,
    ),
    RemixKind.arp => const _Route(
      'd:arp',
      _BusFx(dlBeats: 0.75, dlFb: 0.35, rvSec: 1.4),
      delay: 0.22,
      reverb: 0.2,
    ),
    RemixKind.dembow => const _Route(
      'd:dembow',
      _BusFx(dlBeats: 0.75, dlFb: 0.25, rvSec: 0.8),
      delay: 0.1,
      reverb: 0.14,
    ),
    // (The basses stay dry and mono.)
    _ => const _Route('d:dry', _BusFx()),
  };
}

// ---------------------------------------------------------------- a note

/// tanh, near enough (a rational curve, within 2.5 % and as smooth; flat
/// at ±1 from ±3 on).
double _tanh(double x) {
  if (x >= 3) return 1;
  if (x <= -3) return -1;
  final x2 = x * x;
  return x * (27 + x2) / (27 + 9 * x2);
}

/// A 2-pole state-variable filter (stable up to Nyquist; the cutoff can
/// change on every sample).
class _Svf {
  double _ic1 = 0, _ic2 = 0;
  double _a1 = 0, _a2 = 0, _a3 = 0, _k = 1;
  void set(double fc, double q, int sr) {
    final g = math.tan(math.pi * fc / sr);
    _k = 1 / q;
    _a1 = 1 / (1 + g * (g + _k));
    _a2 = g * _a1;
    _a3 = g * _a2;
  }

  /// Low-pass (or, [band], band-pass with a 0 dB peak).
  double run(double x, bool band) {
    final v3 = x - _ic2;
    final v1 = _a1 * _ic1 + _a2 * v3;
    final v2 = _ic2 + _a2 * _ic1 + _a3 * v3;
    _ic1 = 2 * v1 - _ic1;
    _ic2 = 2 * v2 - _ic2;
    return band ? _k * v1 : v2;
  }
}

/// The 4× drive's anti-alias filter: a Kaiser-windowed sinc, 49 taps at
/// four times the rate, passing up to about 18.7 kHz (at 44.1 kHz).
final Float64List _osTaps = () {
  const n = 49, beta = 7.5;
  const fc = 0.5 / 4 * 0.85;
  double i0(double x) {
    var s = 1.0, t = 1.0;
    for (var k = 1; k < 30; k++) {
      t *= (x / (2 * k)) * (x / (2 * k));
      s += t;
    }
    return s;
  }

  final h = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final m = i - (n - 1) / 2;
    final sinc = m == 0
        ? 2 * fc
        : math.sin(2 * math.pi * fc * m) / (math.pi * m);
    final r = 2 * i / (n - 1) - 1;
    h[i] = sinc * i0(beta * math.sqrt(math.max(0, 1 - r * r))) / i0(beta);
    sum += h[i];
  }
  for (var i = 0; i < n; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// [x] through [f] at four times the rate (in place): up, [f], down.
void _drive4(Float32List x, double Function(double) f) {
  final h = _osTaps, n = h.length, len = x.length;
  if (len == 0) return;
  final up = Float32List(4 * len + n);
  for (var m = 0; m < up.length; m++) {
    var v = 0.0;
    // (Only every fourth input of the zero-stuffed signal is not zero.)
    for (var j = m % 4; j < n; j += 4) {
      final i = (m - j) >> 2;
      if (i < 0) break;
      if (i < len) v += h[j] * x[i];
    }
    up[m] = f(4 * v);
  }
  // (Both filters delay by (n - 1) / 2 at the high rate: 48 in all, 12
  // frames at the base rate.)
  const shift = 48;
  for (var i = 0; i < len; i++) {
    final c = 4 * i + shift;
    var v = 0.0;
    for (var j = 0; j < n; j++) {
      final m = c - j;
      if (m >= 0 && m < up.length) v += h[j] * up[m];
    }
    x[i] = v;
  }
}

/// A peaking EQ (RBJ).
_Bq _peak(double f, int sr, double db, double q) {
  final a = math.pow(10, db / 40).toDouble();
  final w = 2 * math.pi * f.clamp(10.0, 0.45 * sr) / sr;
  final al = math.sin(w) / (2 * q), c = math.cos(w);
  return _Bq(1 + al * a, -2 * c, 1 - al * a, 1 + al / a, -2 * c, 1 - al / a);
}

/// A hash of [s] (FNV-1a), the same on every run.
int _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// One note of [spec] on [hz] for [len] s: left and right. [seed]: its
/// start phases, drift and noise. [tone]: a build's opening. [pan]: the
/// whole note, -1..1.
(Float32List, Float32List) _synthNote(
  _Spec spec,
  double hz,
  double len,
  int sr, {
  int seed = 0,
  double tone = 1,
  double pan = 0,
  double beat = 0.5,
}) {
  const tau = 2 * math.pi;
  final hold = math.max(1, (len * sr).round());
  final first = spec.oscs.first;
  Float32List? classicNote;
  int n;
  if (first.wave == -1) {
    classicNote = _soundSynth(spec.classic, hz, len, sr);
    n = classicNote.length;
  } else if (spec.rings) {
    n = math.max(hold, (spec.minLen * sr).round());
  } else {
    n = hold + math.max(1, (spec.rel * sr).round());
  }
  final l = Float32List(n), r = Float32List(n);
  var unit = 0;
  double rnd() => _unit(seed, 977 + unit++);
  // The voices on the note itself (no detune) start together on one phase
  // per note, as the classic builds' layers do: layers on one pitch then
  // keep their blend instead of adding or cancelling by chance.
  final notePh = rnd();
  // The first stack's level (its voices' root-sum-square): the others are
  // set against it.
  final mainG = first.g > 0 ? first.g : 1 / first.voices;
  final mainRss = mainG * math.sqrt(first.voices.toDouble());
  for (final o in spec.oscs) {
    final v = o.voices.clamp(1, 15);
    // Offsets: the JP spacing on seven voices, else even steps (the
    // positive side × 0.97 in all but a single pair, so no two beat alike).
    final offs = List<double>.generate(
      v,
      (i) => v == 1
          ? 0.0
          : spec.jp && v == 7
          ? _jp7[i]
          : () {
              final x = 2 * i / (v - 1) - 1;
              final y = o.crowd == 1
                  ? x
                  : x.sign * math.pow(x.abs(), o.crowd).toDouble();
              return y > 0 ? 0.97 * y : y;
            }(),
    );
    // The centre voice (offset 0) at 1, the side ones at sideMix, scaled
    // to the stack's level.
    final gains = [for (final x in offs) x == 0 ? 1.0 : o.sideMix];
    var ss = 0.0;
    for (final g in gains) {
      ss += g * g;
    }
    final rss = o.abs > 0
        ? o.abs
        : o == first
        ? mainRss
        : mainRss * math.pow(10, o.db / 20).toDouble();
    final norm = rss / math.sqrt(ss);
    // The side voices alternate left and right, the outer (most
    // detuned) ones widest.
    final sides = [
      for (var i = 0; i < v; i++)
        if (offs[i] != 0) i,
    ]..sort((a, b) => offs[a].compareTo(offs[b]));
    final pans = List<double>.filled(v, 0);
    // (Two voices a few cents apart, one in each ear, would turn the two
    // ears against each other as they drift apart: a pair stays near the
    // middle.)
    final wide = v == 2 ? math.min(o.width, 0.35) : o.width;
    for (var k = 0; k < sides.length; k++) {
      final i = sides[k];
      pans[i] = (k.isEven ? -1 : 1) * wide * (0.5 + 0.5 * offs[i].abs());
    }
    for (var vi = 0; vi < v; vi++) {
      final p0 = (pans[vi] + pan).clamp(-1.0, 1.0);
      final ang = (p0 + 1) * math.pi / 4;
      final gl = math.cos(ang) * math.sqrt2 * gains[vi] * norm;
      final gr = math.sin(ang) * math.sqrt2 * gains[vi] * norm;
      final cents0 = o.detune * offs[vi];
      // The drift: two slow sines around 0 (so the note never moves).
      final r1 = 0.07 + 0.18 * rnd(), r2 = 0.3 + 0.4 * rnd();
      final q1 = tau * rnd(), q2 = tau * rnd();
      // (Two or three voices a few cents apart would add or cancel by
      // chance on random phases: they start near the note's phase.)
      final ph0 = offs[vi] == 0
          ? notePh * o.ratio % 1.0
          : v <= 3
          ? (notePh * o.ratio + 0.15 * (2 * rnd() - 1)) % 1.0
          : rnd();
      if (o.wave == -1) {
        // A classic build, detuned (and its own envelope).
        final f = math.pow(2, cents0 / 1200).toDouble();
        final x = f == 1
            ? classicNote!
            : _soundSynth(spec.classic, hz * f, len, sr);
        for (var i = 0; i < math.min(n, x.length); i++) {
          l[i] += gl * x[i];
          r[i] += gr * x[i];
        }
        continue;
      }
      final base = hz * o.ratio;
      if (base * math.pow(2, cents0.abs() / 1200) > 0.45 * sr) continue;
      var ph = ph0;
      var dp = base / sr;
      for (var i = 0; i < n; i++) {
        if (i % 32 == 0 && spec.drift > 0) {
          final t = i / sr;
          final c =
              cents0 +
              spec.drift *
                  (0.7 * math.sin(tau * r1 * t + q1) +
                      0.3 * math.sin(tau * r2 * t + q2));
          dp = base * math.pow(2, c / 1200) / sr;
        } else if (i == 0) {
          dp = base * math.pow(2, cents0 / 1200) / sr;
        }
        double x;
        switch (o.wave) {
          case 1:
            x =
                math.sin(tau * ph) -
                math.sin(tau * 3 * ph) / 9 +
                math.sin(tau * 5 * ph) / 25;
          case 2:
            x = _saw(ph, dp);
          case 3:
            var q = ph + o.pw;
            if (q >= 1) q -= 1;
            x = 0.5 * (_saw(ph, dp) - _saw(q, dp));
          case 5:
            final bend = o.fmDecay > 0 ? math.exp(-i / (o.fmDecay * sr)) : 1.0;
            x = math.sin(
              tau * ph + o.fmIndex * bend * math.sin(tau * o.fmRatio * ph),
            );
          default:
            x = math.sin(tau * ph);
        }
        if (o.ring > 0) x *= math.exp(-i / (o.ring * sr));
        l[i] += gl * x;
        r[i] += gr * x;
        ph += dp;
        if (ph >= 1) ph -= 1;
      }
    }
  }
  // The noise at the start (in the centre).
  if (spec.airDb != 0) {
    final m = math.min(n, (6 * spec.airMs * sr).round());
    final f = spec.airBp > 0
        ? _Bq.bandpass(spec.airBp, sr, 1.5)
        : _Bq.highpass(spec.airHp, sr);
    final g = mainRss * math.pow(10, spec.airDb / 20) * 2;
    for (var i = 0; i < m; i++) {
      final x =
          f.run(2 * _unit(seed, 50000 + i) - 1) *
          g *
          math.exp(-i / (spec.airMs * sr));
      l[i] += x;
      r[i] += x;
    }
  }
  for (final ch in [l, r]) {
    if (spec.keyHp) {
      _filter(ch, [_Bq.highpass(0.7 * hz, sr), _Bq.highpass(0.7 * hz, sr)]);
    }
    if (spec.preHp > 0) _filter(ch, [_Bq.highpass(spec.preHp, sr)]);
    if (spec.filter > 0) {
      final band = spec.filter == 2;
      final f1 = _Svf(), f2 = _Svf();
      final key = spec.kt == 0 ? 1.0 : math.pow(hz / 261.6, spec.kt).toDouble();
      final build = spec.toneExp == 0
          ? 1.0
          : math.pow(10, spec.toneExp * tone).toDouble();
      final top = spec.cutMax * sr;
      final moves = spec.envOct != 0 || spec.cutB > 0;
      for (var i = 0; i < n; i++) {
        if (i % 32 == 0) {
          final t = i / sr;
          final moving = spec.cutB > 0
              ? spec.cutB +
                    (spec.cut - spec.cutB) * math.exp(-t / spec.cutDecay)
              : spec.cut;
          final open = spec.envOct == 0
              ? 1.0
              : math.pow(2, spec.envOct * math.exp(-t / spec.envT)).toDouble();
          // (A moving low-pass stays over three times the note: sweeping
          // across the note's first harmonics would bend its pitch a
          // little as it moves.)
          final floor = !band && moves ? math.min(3 * hz, top) : 40.0;
          final fc = (moving * key * build * open).clamp(floor, top);
          f1.set(fc, spec.q, sr);
          f2.set(fc, spec.poles == 4 ? 0.707 : spec.q, sr);
        }
        var x = f1.run(ch[i], band);
        if (spec.poles == 4) x = f2.run(x, band);
        ch[i] = x;
      }
    }
    if (spec.drive > 0) {
      final k = spec.drive;
      if (spec.soft) {
        _drive4(ch, (x) {
          final v = k * x;
          return v / (1 + v.abs());
        });
      } else {
        final norm = 1 / _tanh(k);
        _drive4(ch, (x) => _tanh(k * x) * norm);
      }
    }
    if (spec.hp > 0) {
      _filter(ch, [_Bq.highpass(spec.hp, sr)]);
    }
    if (spec.eq.isNotEmpty) {
      _filter(ch, [for (final (f, db, q) in spec.eq) _peak(f, sr, db, q)]);
    }
    if (spec.lp > 0) {
      _filter(ch, [
        _Bq.lowpass(spec.lp, sr),
        if (spec.lpPoles == 4) _Bq.lowpass(spec.lp, sr),
      ]);
    }
  }
  // Its level over time (a classic build has its own).
  if (classicNote == null) {
    final att = math.max(1, (spec.att * sr).round());
    final fade = math.max(1, (0.005 * sr).round());
    final relN = math.max(1, n - hold);
    for (var i = 0; i < n; i++) {
      var e = 1.0;
      if (i < att) {
        final u = 1 - i / att;
        e = 1 - u * u * u;
      }
      if (spec.dec > 0) {
        e *= spec.sus + (1 - spec.sus) * math.exp(-i / (spec.dec * sr));
      }
      if (spec.swell > 0 && i < hold) {
        e *= 0.25 + 0.75 * math.pow(i / hold, spec.swell);
      }
      if (!spec.rings && i >= hold) e *= math.exp(-3 * (i - hold) / relN);
      if (spec.pulse > 0) {
        // (Down at once after the hit of each quarter, and up again to the
        // next: a cosine, so nothing clicks.)
        final u = i / (sr * beat / 4) % 1.0;
        e *= 1 - spec.pulse * (0.5 - 0.5 * math.cos(tau * math.sqrt(u)));
      }
      if (spec.trem > 0) e *= 1 + spec.trem * math.sin(tau * 5 * i / sr);
      if (n - 1 - i < fade) e *= (n - 1 - i) / fade;
      l[i] *= e;
      r[i] *= e;
    }
  }
  return (l, r);
}

/// Notes built before (the editor plays the same ones again and again):
/// up to about 8,000,000 samples.
final _noteCache = <String, (Float32List, Float32List)>{};
var _noteCacheSize = 0;

(Float32List, Float32List) _cachedNote(
  String key,
  (Float32List, Float32List) Function() make,
) {
  final hit = _noteCache.remove(key);
  if (hit != null) {
    _noteCache[key] = hit;
    return hit;
  }
  final v = make();
  _noteCache[key] = v;
  _noteCacheSize += 2 * v.$1.length;
  while (_noteCacheSize > 8000000 && _noteCache.length > 1) {
    final k = _noteCache.keys.first;
    _noteCacheSize -= 2 * _noteCache.remove(k)!.$1.length;
  }
  return v;
}

// ----------------------------------------------------------------- a bus

/// One part's bus over frames [start, start + length): its notes dry (in
/// stereo, for the squeeze), and its send (mono) to the chorus, the delay
/// and the room.
class _SynthBus {
  final _Route route;
  final int start;
  final Float32List l, r, send;

  /// Frames the notes start and end on (for the room, which runs only
  /// where something rings).
  final List<(int, int)> spans = [];
  _SynthBus(this.route, this.start, int length)
    : l = Float32List(length),
      r = Float32List(length),
      send = Float32List(length);
}

/// Adds the buses' sound into [track] (interleaved stereo).
void _mixBuses(
  Iterable<_SynthBus> buses,
  Float32List track,
  int frames,
  int sr, {
  required double beat,
  required double from,
  required bool clean,
  required List<double> drops,
}) {
  for (final b in buses) {
    final n = b.l.length, fx = b.route.fx;
    final dry = b.route.dry;
    // The squeeze on the dry part: two bands (split at 2.5 kHz), each
    // pulled toward its own loud level, 2:1 up and down.
    if (fx.glue > 0) _glue(b.l, b.r, sr, fx.glue);
    final out = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      out[2 * i] = dry * b.l[i];
      out[2 * i + 1] = dry * b.r[i];
    }
    if (b.route.chorus > 0) _chorus(b.send, out, sr, fx, b.route.chorus);
    if (b.route.delay > 0) {
      _pingPong(b.send, out, sr, fx, b.route.delay, beat);
    }
    if (b.route.reverb > 0) {
      final rv = _room(b.send, b.spans, sr, fx, b.route.reverb);
      if (clean) {
        // (The tidy mix: a drop starts dry, as the classic room does.)
        final fade = (0.05 * sr).round();
        for (final d in drops) {
          final at = ((d - from) * sr).round() - b.start;
          final back = at + (beat * sr).round();
          for (
            var i = math.max(0, at - fade);
            i < math.min(n, back + fade);
            i++
          ) {
            final g = i < at
                ? (at - i) / fade
                : i < back
                ? 0.0
                : (i - back) / fade;
            rv[2 * i] *= g;
            rv[2 * i + 1] *= g;
          }
        }
      }
      for (var i = 0; i < 2 * n; i++) {
        out[i] += rv[i];
      }
    }
    for (var i = 0; i < n; i++) {
      final j = b.start + i;
      if (j < 0) continue;
      if (j >= frames) break;
      track[2 * j] += out[2 * i];
      track[2 * j + 1] += out[2 * i + 1];
    }
  }
}

/// The two-band squeeze on [l], [r] (in place), blended at [blend].
void _glue(Float32List l, Float32List r, int sr, double blend) {
  final n = l.length;
  final lo = [Float32List(n), Float32List(n)];
  for (final (c, x) in [(0, l), (1, r)]) {
    final f1 = _Bq.lowpass(2500, sr, 0.5);
    for (var i = 0; i < n; i++) {
      lo[c][i] = f1.run(x[i]);
    }
  }
  final a = math.exp(-1 / (0.03 * sr));
  // Each band's gain first (from the band as it is), then both at once.
  final gains = <Float32List?>[null, null];
  for (var band = 0; band < 2; band++) {
    // The band's level (mid, 30 ms) and its loud level (the level it holds
    // at or over a tenth of the time it plays).
    final env = Float32List(n);
    var e = 0.0;
    for (var i = 0; i < n; i++) {
      final ml = band == 0 ? lo[0][i] : l[i] - lo[0][i];
      final mr = band == 0 ? lo[1][i] : r[i] - lo[1][i];
      final m = 0.5 * (ml + mr);
      e = a * e + (1 - a) * m * m;
      env[i] = e;
    }
    final heard = [
      for (var i = 0; i < n; i += 64)
        if (env[i] > 1e-10) env[i],
    ]..sort();
    if (heard.isEmpty) continue;
    final loud = heard[(0.9 * (heard.length - 1)).round()];
    final g = Float32List(n);
    for (var i = 0; i < n; i++) {
      final db = env[i] > 1e-12
          ? 10 * math.log(env[i] / loud) / math.ln10
          : -60.0;
      g[i] = math.pow(10, (-db / 2).clamp(-6.0, 12.0) / 20).toDouble();
    }
    gains[band] = g;
  }
  final gLo = gains[0], gHi = gains[1];
  for (var i = 0; i < n; i++) {
    for (final (c, x) in [(0, l), (1, r)]) {
      final low = lo[c][i], high = x[i] - low;
      x[i] +=
          blend *
          ((gLo == null ? 0 : gLo[i] - 1) * low +
              (gHi == null ? 0 : gHi[i] - 1) * high);
    }
  }
}

/// A Juno-style chorus of [send] × [wet] into [out] (interleaved): one
/// moving delay per ear, the two ears moving opposite ways.
void _chorus(Float32List send, Float32List out, int sr, _BusFx fx, double wet) {
  final n = send.length;
  final x = Float32List.fromList(send);
  _filter(x, [_Bq.highpass(250, sr)]);
  for (var c = 0; c < 2; c++) {
    for (var i = 0; i < n; i++) {
      // (A triangle from -1 to 1, the right ear half a turn on.)
      var ph = fx.chRate * i / sr + (c == 1 ? 0.5 : 0);
      ph -= ph.floorToDouble();
      final tri = ph < 0.5 ? 4 * ph - 1 : 3 - 4 * ph;
      final d = (fx.chBase + fx.chDepth * tri) * 0.001 * sr;
      final p = i - d;
      if (p < 0) continue;
      final k = p.floor(), f = p - k;
      final y = x[k] + f * ((k + 1 < n ? x[k + 1] : 0) - x[k]);
      out[2 * i + c] += wet * y;
    }
  }
}

/// A ping-pong delay of [send] × [wet] into [out]: up to six echoes, each
/// × the feedback, left then right, filtered (300 Hz to 5 kHz) and turned
/// down (up to 6 dB) while the part itself plays.
void _pingPong(
  Float32List send,
  Float32List out,
  int sr,
  _BusFx fx,
  double wet,
  double beat,
) {
  final n = send.length;
  final x = Float32List.fromList(send);
  _filter(x, [_Bq.highpass(300, sr), _Bq.lowpass(5000, sr)]);
  // The part's own level (50 ms) against its loudest.
  final env = Float32List(n);
  var e = 0.0, peak = 1e-9;
  final rel = math.exp(-1 / (0.05 * sr));
  for (var i = 0; i < n; i++) {
    final v = send[i].abs();
    e = v > e ? v : rel * e + (1 - rel) * v;
    env[i] = e;
    if (e > peak) peak = e;
  }
  final step = (fx.dlBeats * beat * sr).round();
  if (step <= 0) return;
  var g = wet;
  for (var k = 1; k <= 6; k++) {
    final c = k.isOdd ? 0 : 1;
    final at = k * step;
    for (var i = 0; i + at < n; i++) {
      final j = i + at;
      final duck = math.pow(10, -0.3 * (env[j] / peak).clamp(0.0, 1.0));
      out[2 * j + c] += g * x[i] * duck;
    }
    g *= fx.dlFb;
  }
}

/// The room of [send] × [wet] (interleaved stereo out): pre-delayed,
/// high-passed in, the two ears' combs a little apart, low-passed out. It
/// runs only over [spans] and their tails.
Float32List _room(
  Float32List send,
  List<(int, int)> spans,
  int sr,
  _BusFx fx,
  double wet,
) {
  final n = send.length;
  final out = Float32List(2 * n);
  final pre = (fx.rvPre * sr).round();
  final tail = (1.5 * fx.rvSec * sr).round() + pre;
  // Where something rings: the notes' spans and their tails, merged.
  final runs = <(int, int)>[];
  for (final (a, b) in [...spans]..sort((x, y) => x.$1.compareTo(y.$1))) {
    final s = math.max(0, a), e = math.min(n, b + tail);
    if (runs.isNotEmpty && s <= runs.last.$2) {
      runs[runs.length - 1] = (runs.last.$1, math.max(runs.last.$2, e));
    } else {
      runs.add((s, e));
    }
  }
  for (final (a, b) in runs) {
    if (b <= a) continue;
    final len = b - a;
    final input = Float32List(len);
    for (var i = 0; i < len; i++) {
      final k = a + i - pre;
      if (k >= 0 && k < n) input[i] = wet * send[k];
    }
    _filter(input, [_Bq.highpass(fx.rvHp, sr), _Bq.highpass(fx.rvHp, sr)]);
    for (var c = 0; c < 2; c++) {
      final x = Float32List.fromList(input);
      _reverb(x, 0, sr, fx.rvSec, c == 0 ? 0 : 37);
      _filter(x, [_Bq.lowpass(fx.rvLp, sr)]);
      for (var i = 0; i < len; i++) {
        out[2 * (a + i) + c] += x[i];
      }
    }
  }
  return out;
}

// ------------------------------------------------------------- the track

/// [hits] as Deep voices its chords: the stabs get their lowest note's
/// octave on top, the pad its root's (Richer and Classic play them as
/// planned).
List<RemixHit> _voiced(List<RemixHit> hits, SynthTone synth) {
  if (synth != SynthTone.deep) return hits;
  final chords = <String, List<RemixHit>>{};
  for (final h in hits) {
    if ((h.kind == RemixKind.stab || h.kind == RemixKind.pad) &&
        h.sound == RemixSound.auto &&
        h.midi > 0) {
      chords
          .putIfAbsent('${h.kind.index}|${h.key.split('|')[1]}', () => [])
          .add(h);
    }
  }
  final extra = <RemixHit>[];
  for (final c in chords.values) {
    if (c.length < 2) continue;
    final low = c.reduce((a, b) => a.midi <= b.midi ? a : b);
    final top = low.midi + 12;
    if (c.any((h) => h.midi == top)) continue;
    extra.add(
      RemixHit(
        low.t,
        low.len,
        low.kind,
        midi: top,
        gain: low.gain,
        tone: low.tone,
        bar: low.bar,
      ),
    );
  }
  return extra.isEmpty ? hits : [...hits, ...extra];
}

/// The frames each bus with effects takes: from its first note to its
/// last one's end and the tail of its echoes and room (a bus with no
/// effects has none: its notes go straight into the track).
Map<String, (int, int)> _busSpans(
  List<RemixHit> hits,
  int frames,
  int sr,
  bool? tune,
  double from,
  SynthTone synth,
  String style,
  double beat,
) {
  final out = <String, (int, int)>{};
  for (final h in hits) {
    if (tune != null && h.kind.tune != tune) continue;
    final sound = h.kind.tune ? h.sound : RemixSound.auto;
    if (!h.kind.synth && sound == RemixSound.auto) continue;
    if (synth == SynthTone.classic && !sound.big) continue;
    if (_synthSpec(h.kind, sound, synth, style) == null) continue;
    final r = _synthRoute(h.kind, sound, synth, style);
    final fx = r.fx;
    if (fx.glue <= 0 && r.chorus <= 0 && r.delay <= 0 && r.reverb <= 0) {
      continue;
    }
    final tail =
        math.max(h.len, 1.2) +
        (r.delay > 0 ? 6 * fx.dlBeats * beat : 0) +
        (r.reverb > 0 ? 1.5 * fx.rvSec + fx.rvPre : 0) +
        0.1;
    final a = ((h.t - from) * sr).round();
    final b = math.min(frames, ((h.t - from + tail) * sr).round());
    if (b <= 0 || a >= frames) continue;
    final was = out[r.key];
    out[r.key] = was == null
        ? (a, b)
        : (math.min(was.$1, a), math.max(was.$2, b));
  }
  return out;
}

/// What a note of [spec] is measured at so it plays as loud as Classic's
/// [kind] (or [sound]): Classic's own measure (the RMS of a 0.25 s note on
/// 330 Hz), × how much more (or less) the new note's Mid carries than
/// Classic's on notes of the lengths and pitches the part plays
/// ([_refLen], [_refHz]), as the track
/// plays them (over 150 Hz). A note that rings or holds longer is not
/// heard louder for it. Measured once per sound ([key]).
final _ownCache = <String, double>{};
double _synthOwn(
  _Spec spec,
  RemixKind kind,
  RemixSound sound,
  int sr,
  String key,
) => _ownCache[key] ??= () {
  final c = remixSynth(kind, 330, 0.25, sr, sound: sound);
  final ownC = math.max(
    1e-6,
    _rms(c, 0, math.min(c.length, (0.25 * sr).round())),
  );
  double energy(Float32List x) {
    _filter(x, [_Bq.highpass(150, sr, 0.54), _Bq.highpass(150, sr, 1.31)]);
    var e = 0.0;
    for (final v in x) {
      e += v * v;
    }
    return e;
  }

  // (Note by note, each on its own start phases, the ratios averaged:
  // no one long note decides it.)
  var sum = 0.0, count = 0;
  for (final hz in _refHz(kind, sound)) {
    for (final len in _refLen(kind)) {
      final eC = energy(remixSynth(kind, hz, len, sr, sound: sound));
      final (l, r) = _synthNote(spec, hz, len, sr, seed: 1 + count);
      final m = Float32List(l.length);
      for (var i = 0; i < l.length; i++) {
        m[i] = 0.5 * (l[i] + r[i]);
      }
      final eD = energy(m);
      if (eC > 1e-20 && eD > 1e-20) {
        sum += eD / eC;
        count++;
      }
    }
  }
  return ownC * math.sqrt(count == 0 ? 1 : sum / count);
}();

/// The low end of [x] (interleaved stereo, in place) in mono: its Side
/// high-passed at 400 Hz, 48 dB per octave (two Linkwitz-Riley pairs), so
/// under 200 Hz both ears carry the same sound; the Mid as it is.
void _monoUnder(Float32List x, int sr) {
  final f = [for (var i = 0; i < 4; i++) _Bq.highpass(400, sr)];
  for (var i = 0; i + 1 < x.length; i += 2) {
    final m = 0.5 * (x[i] + x[i + 1]);
    var s = 0.5 * (x[i] - x[i + 1]);
    for (final b in f) {
      s = b.run(s);
    }
    x[i] = m + s;
    x[i + 1] = m - s;
  }
}

/// Three pitches where [kind] plays (see planRemixParts): its level is
/// matched there.
List<double> _refHz(RemixKind kind, RemixSound sound) =>
    sound != RemixSound.auto
    ? const [262, 392, 587, 784]
    : switch (kind) {
        RemixKind.bass => const [165, 220, 294],
        RemixKind.pad => const [147, 220, 330],
        RemixKind.stab => const [220, 330, 440],
        RemixKind.arp => const [220, 392, 659],
        _ => const [330, 523, 784],
      };

/// [x] driven as the Richer and Deep synths drive (tanh, × [k], at four
/// times the rate; in place), for the tests.
void synthDrive(Float32List x, double k) {
  final norm = 1 / _tanh(k);
  _drive4(x, (v) => _tanh(k * v) * norm);
}

/// One Richer or Deep note of [kind] (or [sound]) in [style] on [hz]: left
/// and right, at its own level (for the tests).
(Float32List, Float32List) synthNote(
  RemixKind kind,
  RemixSound sound,
  SynthTone tone,
  String style,
  double hz,
  double len, {
  int sr = 44100,
  int seed = 1,
}) =>
    _synthNote(_synthSpec(kind, sound, tone, style)!, hz, len, sr, seed: seed);

/// Note lengths [kind] plays (s): its level is matched on them.
List<double> _refLen(RemixKind kind) => switch (kind) {
  RemixKind.bass => const [0.1, 0.2, 0.4],
  RemixKind.pad => const [1.6, 3.2],
  RemixKind.stab => const [0.15, 0.3],
  RemixKind.arp => const [0.1, 0.2],
  _ => const [0.15, 0.3, 0.6],
};
