// Synthesized kicks for the styles: each built-in style has a voice of its
// own (the long kick's synth, see zaag_kick_voice.dart, shaped into a
// struck kick: a knock, a body, a drive and a ring measured in kick beats),
// in three variations per pool (main, dark, bright). Nothing is read from
// a file: a render with this source needs no kick library.

import 'dart:math';
import 'dart:typed_data';

import 'zaag_beat_kick.dart' show KickFlavor;
import 'zaag_flavor.dart';
import 'zaag_kick_voice.dart';

part 'zaag_latin_growl.dart';

const styleVoiceVersion = 1;

// One row per ZaagPreset, in the app's menu order. Beats refer to the kick grid.
class StyleVoice {
  final String name;
  final int bpm;
  final bool bright;
  final double depth,
      throat,
      edge,
      grit,
      punch,
      knockHz,
      body,
      drive,
      cutoff,
      ring,
      decay,
      rebound;
  const StyleVoice(
    this.name,
    this.bpm,
    this.bright,
    this.depth,
    this.throat,
    this.edge,
    this.grit,
    this.punch,
    this.knockHz,
    this.body,
    this.drive,
    this.cutoff,
    this.ring,
    this.decay,
    this.rebound,
  );
  Map<String, double> settings([int bank = 0]) {
    final b = bank % 3;
    final v = b == 1
        ? -1.0
        : b == 2
        ? 1.0
        : 0.0;
    return {
      'screech': bright ? 1 : 0,
      'depth': depth * (1 + .14 * v),
      'throat': throat * (1 + .17 * v),
      'edge': edge * (1 + .27 * v),
      'grit': grit * (1 + .10 * v),
      'punch': punch * (1 + .12 * v),
      'knockHz': knockHz * pow(2, v / 5),
      'body': body,
      'drive': drive * (1 + .15 * v),
      'cutoff': min(19500.0, cutoff * pow(2, .45 * v)),
      'ring': ring,
      'decay': decay * (1 + .18 * v),
      'rebound': rebound,
    };
  }
}

const styleVoices = <StyleVoice>[
  // name, bpm, bright, depth, throat, edge, grit, punch, knockHz, body, drive, cutoff, ring, decay, rebound
  StyleVoice(
    'Uptempo',
    200,
    false,
    1.23,
    1.55,
    1.44,
    1.18,
    .47,
    1540,
    .87,
    1.23,
    15400,
    1.13,
    .66,
    .11,
  ),
  StyleVoice(
    'Zaagphoric',
    200,
    false,
    1.08,
    1.07,
    .91,
    .66,
    .29,
    1140,
    1.07,
    .73,
    12200,
    1.3,
    .45,
    .22,
  ),
  StyleVoice(
    'Hard',
    210,
    true,
    1.41,
    1.48,
    .86,
    1.36,
    .72,
    2210,
    .85,
    1.38,
    13100,
    .93,
    1.02,
    .24,
  ),
  StyleVoice(
    'Raw uptempo',
    205,
    true,
    1.57,
    1.8,
    1.19,
    1.45,
    .79,
    2760,
    .84,
    1.56,
    16900,
    .86,
    1.06,
    .17,
  ),
  StyleVoice(
    'Long zaag',
    160,
    false,
    1.35,
    1.55,
    1.48,
    1.18,
    .45,
    1670,
    .95,
    1.04,
    16000,
    1.15,
    .52,
    .10,
  ),
  // (Its voice in the engines before the one that makes it, see
  // zaag_high.dart: Long zaag's, a little brighter.)
  StyleVoice(
    'High zaag',
    160,
    false,
    1.35,
    1.62,
    1.55,
    1.05,
    .55,
    1950,
    1.0,
    1.1,
    17000,
    1.1,
    .55,
    .10,
  ),
  StyleVoice(
    'Frenchcore',
    200,
    false,
    .81,
    1.08,
    1.33,
    .81,
    .84,
    1910,
    1.18,
    1.72,
    11800,
    1.03,
    .37,
    .92,
  ),
  StyleVoice(
    'Hardstyle',
    150,
    false,
    1.09,
    1.21,
    .79,
    .79,
    .75,
    930,
    1.09,
    1.22,
    8800,
    1.18,
    .76,
    .61,
  ),
  StyleVoice(
    'Rawstyle',
    155,
    true,
    1.52,
    1.71,
    .87,
    1.31,
    .95,
    2020,
    .97,
    1.39,
    14600,
    1.01,
    .95,
    .52,
  ),
  StyleVoice(
    'Euphoric hardstyle',
    152,
    false,
    .93,
    .94,
    .53,
    .45,
    .57,
    815,
    1.14,
    .79,
    7800,
    1.23,
    .51,
    .46,
  ),
  StyleVoice(
    'Hardtekk',
    160,
    false,
    .47,
    .92,
    1.02,
    .56,
    .91,
    2460,
    1.15,
    1.31,
    11500,
    .67,
    2.81,
    .03,
  ),
  StyleVoice(
    'Tekk bounce',
    165,
    false,
    .64,
    1.17,
    .82,
    .76,
    .76,
    1320,
    1.18,
    1.08,
    9050,
    .78,
    2.04,
    .34,
  ),
  StyleVoice(
    'Oldschool hardcore',
    180,
    false,
    .49,
    .72,
    .61,
    .57,
    .69,
    785,
    1.32,
    2.69,
    5500,
    1.04,
    1.56,
    .05,
  ),
  StyleVoice(
    'Terror',
    160,
    false,
    .82,
    1.38,
    .54,
    1.25,
    .61,
    1460,
    1.04,
    1.66,
    4200,
    1.18,
    .89,
    .04,
  ),
  StyleVoice(
    kIndustrialStyle,
    160,
    false,
    1.05,
    1.62,
    1.12,
    1.42,
    .66,
    1760,
    1.08,
    1.74,
    8800,
    1.1,
    .74,
    .08,
  ),
  StyleVoice(
    'Switch-up',
    160,
    false,
    1.13,
    1.18,
    .82,
    .9,
    .53,
    1250,
    1.14,
    1.13,
    9400,
    1.19,
    .69,
    .16,
  ),
  // (Before P4.4, which gives it kicks of its own: Uptempo's.)
  StyleVoice(
    kMixUpStyle,
    160,
    false,
    1.23,
    1.55,
    1.44,
    1.18,
    .47,
    1540,
    .87,
    1.23,
    15400,
    1.13,
    .66,
    .11,
  ),
  // (Before P4.4 too: a hard one with a narrow middle.)
  StyleVoice(
    kKrachStyle,
    170,
    false,
    .9,
    1.6,
    .86,
    1.3,
    .55,
    1150,
    .92,
    1.62,
    9800,
    1.12,
    .84,
    .07,
  ),
  StyleVoice(
    'Slowtempo',
    115,
    false,
    1.18,
    1.22,
    1.1,
    1.12,
    .39,
    1100,
    1.06,
    .99,
    10300,
    1.54,
    .64,
    .14,
  ),
  StyleVoice(
    'Zaagahton',
    105,
    false,
    1.25,
    1.26,
    1.04,
    .91,
    .7,
    1770,
    1.04,
    1.19,
    12600,
    .87,
    1.42,
    .27,
  ),
  StyleVoice(
    'Zaag bounce',
    100,
    true,
    1.28,
    1.16,
    .56,
    .95,
    .52,
    1380,
    1.07,
    .91,
    9400,
    1.49,
    .77,
    .38,
  ),
  StyleVoice(
    'Latin zaag',
    110,
    false,
    1.32,
    1.36,
    .74,
    .89,
    .46,
    1430,
    1.23,
    .8,
    9700,
    1.24,
    .42,
    .04,
  ),
  StyleVoice(
    'Downtempo',
    90,
    false,
    .91,
    .97,
    .48,
    .86,
    .41,
    710,
    1.19,
    1.12,
    4900,
    2.0,
    1.24,
    .15,
  ),
  StyleVoice(
    'Sped up',
    200,
    true,
    .86,
    .86,
    .7,
    .64,
    .48,
    1980,
    .94,
    .83,
    15900,
    .94,
    1.29,
    .2,
  ),
  StyleVoice(
    'Happy hardcore',
    175,
    false,
    .69,
    1.02,
    1.32,
    .44,
    .82,
    2530,
    1.03,
    .97,
    16300,
    .79,
    1.85,
    .23,
  ),
  StyleVoice(
    'Drops only',
    200,
    false,
    1.11,
    1.26,
    1.08,
    .85,
    .49,
    1590,
    1.02,
    1.11,
    11300,
    1.09,
    .83,
    .12,
  ),
];
final _byName = {
  latinGrowl.name: latinGrowl,
  for (final p in styleVoices) p.name: p,
};
const familyDefaults = {
  'zaag': 'Uptempo',
  'long': 'Long zaag',
  'slow': 'Slowtempo',
  'oldschool': 'Oldschool hardcore',
  'tekk': 'Hardtekk',
  'hardstyle': 'Hardstyle',
};
StyleVoice styleVoice(String name, {String? family, double bpm = 200}) =>
    _byName[name] ??
    _byName[familyDefaults[family] ?? (bpm < 140 ? 'Slowtempo' : 'Uptempo')]!;

double _smooth(double t) {
  t = t.clamp(0, 1);
  return t * t * (3 - 2 * t);
}

// Generate a full strike. The existing planner still owns skips, gates and chokes.
// Pass the actual switched style per section. Use a stable local bank within a pool.
Float32List synthStyleStrike(
  StyleVoice style, {
  required double hz,
  required double beat,
  int sr = 44100,
  int bank = 0,
  Map<String, double> edits = const {},
}) {
  final p = style.settings(bank)..addAll(edits);
  if (!hz.isFinite ||
      hz <= 0 ||
      !beat.isFinite ||
      beat <= 0 ||
      sr < 22050 ||
      p.values.any((v) => !v.isFinite || v < 0) ||
      p['ring']! <= 0 ||
      p['drive']! <= 0) {
    throw ArgumentError('Invalid style voice settings');
  }
  final sec = beat * p['ring']!, n = (sec * sr).round();
  final x = synthZaagVoice(hz: hz, sec: sec, sr: sr, p: p, beat: beat);
  final pole = 1 - exp(-2 * pi * min(sr * .45, p['cutoff']!) / sr);
  final split = 1 - exp(-2 * pi * 155 / sr);
  final drive = p['drive']!,
      body = p['body']!,
      knock = p['knockHz']!,
      punch = p['punch']!,
      decay = p['decay']!,
      rebound = p['rebound']!;
  double low = 0, top = 0, peak = 0;
  for (int i = 0; i < n; i++) {
    final t = i / sr, u = t / beat;
    final mid = (x[2 * i] + x[2 * i + 1]) * .5;
    low += split * (mid - low);
    top += pole * (mid - top);
    // Short, pitched knock with a higher partial. No oscillators retrigger on the tail.
    final phase = 2 * pi * knock * (t + .004 * (1 - exp(-t / .0026)));
    final transient =
        punch *
        (.74 * sin(phase) * exp(-t / .009) +
            .31 * sin(phase * 1.53) * exp(-t / .004) +
            .57 *
                sin(2 * pi * (153 * t + 1.56 * (1 - exp(-t / .009)))) *
                exp(-t / .026));
    final pocket = _smooth((u - .075) / .13) * (1 - _smooth((u - .32) / .19));
    final recovery = _smooth((u - .31) / .21);
    final core =
        (top + (body - 1) * low) *
        (1 - rebound * pocket) *
        (1 + .32 * rebound * recovery);
    final z = (core + transient) * drive;
    final saturated = z / sqrt(1 + z * z);
    final env =
        exp(-decay * t / sec) *
        _smooth(t / .00035) *
        _smooth((sec - t) / min(.024, sec * .19));
    final side = (x[2 * i] - mid) * pole * .65;
    for (int ch = 0; ch < 2; ch++) {
      final y = (saturated + (ch == 0 ? side : -side)) * env;
      x[2 * i + ch] = y;
      peak = max(peak, y.abs());
    }
  }
  if (peak > 0) {
    for (int i = 0; i < x.length; i++) {
      x[i] *= .89 / peak;
    }
  }
  if (n > 0) x[2 * n - 2] = x[2 * n - 1] = 0;
  if (style.name == latinGrowl.name) return _growl(x, hz, beat, sr, bank);
  return x;
}

// For standalone previews. In the app prefer the existing hold growl and ending path.
Float32List synthStyleHold({
  required double hz,
  required double beat,
  required double sec,
  int sr = 44100,
  LongSound sound = LongSound.bite,
}) {
  if (!sound.synthesized) throw ArgumentError('Choose a synth hold');
  return synthZaagVoice(
    hz: hz,
    sec: sec,
    sr: sr,
    p: sound.controls,
    beat: beat,
  );
}

// ------------------------------------------------------- in the app

/// Where the kicks come from.
enum KickSource {
  /// The kick library's recordings.
  recorded('Recorded', 'The recorded kicks of the kick library.'),

  /// [synthStyleStrike], by the style.
  synth(
    'Style synth',
    'Every kick is synthesized for its note and tempo, with a sound of its '
        'own per style. No recordings are used, so the kick picked above '
        'and your own kicks are left out.',
  );

  final String label, help;
  const KickSource(this.label, this.help);

  /// The source saved as [name] (recorded for a name from before there was
  /// a choice, or an unknown one).
  static KickSource named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => recorded);
}

/// Where the kicks come from unless another source is picked.
const kMainKickSource = KickSource.synth;

/// The note a synthesized kick is "recorded" on, semitones above C: F (the
/// tuning then works as for a recorded kick named F, see kickSemis).
const kSynthKickPc = 5;

const _bankMark = 'Style synth';

/// A synthesized bank: a style's voice and which of its three variations, or
/// a flavor of a style that has kicks of its own and which of its tones.
class SynthBank {
  final StyleVoice voice;
  final int local;

  /// null: the style's kick from before it had flavors, and every other
  /// style's.
  final KickFlavor? flavor;
  const SynthBank(this.voice, this.local, [this.flavor]);

  /// The banks of [own], in the order of its pool.
  static List<SynthBank> of(OwnKick own) => [
    for (final b in own.banks)
      SynthBank(styleVoice(own.voice), b.variation, b.flavor),
  ];

  /// Its growl's name (Motor, Swing, Snarl), for a Latin Growl bank.
  String? get growl =>
      voice.name == latinGrowl.name ? growlBanks[local % 3].name : null;

  /// What the bank is called where a recorded kick has its file's name.
  String get name => flavor == null
      ? '$_bankMark · ${voice.name} · ${local + 1}'
      : '$_bankMark · ${voice.name} · ${flavor!.label} · ${local + 1}';

  /// The bank called [name] (null: a recorded kick's name).
  static SynthBank? named(String name) {
    final p = name.split(' · ');
    if (p.length == 4 && p[0] == _bankMark) {
      final f = ownKicks[p[1]]?.labelled(p[2]), n = int.tryParse(p[3]);
      final v = _byName[p[1]];
      return v == null || f == null || n == null || n < 1
          ? null
          : SynthBank(v, n - 1, f);
    }
    if (p.length != 3 || p[0] != _bankMark) return null;
    final v = _byName[p[1]], n = int.tryParse(p[2]);
    return v == null || n == null || n < 1 ? null : SynthBank(v, n - 1);
  }

  /// The note [semis] semitones from F1, in Hz.
  double hz(double semis) =>
      440 * pow(2, (24 + kSynthKickPc + semis - 69) / 12).toDouble();

  /// Its kick tuned [semis] semitones from F1, on a kick grid of [beat]
  /// seconds: the whole kick, peak 0.89.
  Float32List strike(double semis, double beat, int sr) =>
      synthStyleStrike(voice, hz: hz(semis), beat: beat, sr: sr, bank: local);
}

/// The bank [names] of a saved render as one made now has them: the pools of the
/// styles with flavors as they are today, whole and in their order, the main
/// style's first. A pool that has grown since would push every kick after it to
/// another number.
List<String> banksNow(List<String> names) {
  final voices = [
    for (final n in names) mainVoiceOf([n]),
  ];
  final here = {...voices.nonNulls};
  if (here.isEmpty) return names;
  final main = voices.first;
  return [
    if (main != null)
      for (final b in SynthBank.of(ownKicks[main]!)) b.name,
    for (final (i, n) in names.indexed)
      if (voices[i] == null) n,
    // (A render with one pool only has that of its style.)
    if (main == null || here.length > 1)
      for (final own in ownKicks.values)
        if (own.voice != main)
          for (final b in SynthBank.of(own)) b.name,
  ];
}

/// The style with flavors whose pool comes first in the bank [names] (null: the
/// main style has none).
String? mainVoiceOf(List<String> names) {
  final b = names.isEmpty ? null : SynthBank.named(names.first);
  return b?.flavor == null ? null : b!.voice.name;
}

/// Which synthesized kick the Latin styles play (Latin zaag and Latin
/// Growl: one arrangement, see [arrangeStyle]).
enum LatinVoice {
  /// The Latin zaag voice of [styleVoices], as before there was a choice.
  original(
    'Original',
    'The Latin zaag kick as it always was (recorded or synthesized, by '
        'Kicks from).',
  ),
  motor('Motor', 'Growl: the heavy, low one.'),
  swing('Swing', 'Growl: a cleaner attack and more space.'),
  snarl('Snarl', 'Growl: the higher, snarling one.'),

  /// Motor, Swing and Snarl take turns (a pool of three, as the planner
  /// changes kicks: by phrase and by drop).
  rotate(
    'Rotate',
    'Motor, Swing and Snarl take turns across the phrases and drops (with '
        'Kick variety on one kick, only Motor plays).',
  ),

  /// The kicks Long zaag plays (its recorded kicks or its synth voice, by
  /// Kicks from). Last, so the growls keep their place.
  long(
    'Long zaag',
    'The hard zaag kick of the Long zaag style, in the Latin rhythm.',
  ),

  /// The same, the hardest of them.
  longHard(
    'Long zaag (hardest)',
    'The kick of the Long zaag style, the hardest ones it has.',
  );

  /// Whether it is the kick of Long zaag.
  bool get isLong => this == long || this == longHard;

  final String label, help;
  const LatinVoice(this.label, this.help);

  /// The voice saved as [name] (the original for a missing or unknown one).
  static LatinVoice named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => original);
}

/// How the growls are performed.
enum GrowlEngine {
  /// One waveform per voice and note (zaag_latin_growl.dart).
  v1('Version 1', 'The first growl: every kick of a note sounds the same.'),

  /// A shape per hit (zaag_latin_v2.dart).
  v2(
    'Version 2',
    'Every kick is articulated by where it falls in the bar and how long '
        'it rings, and short chops open their growl early.',
  );

  final String label, help;
  const GrowlEngine(this.label, this.help);

  /// The engine saved as [name] (the first for a missing or unknown one:
  /// what anything saved before there was a choice was made with).
  static GrowlEngine named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => v1);
}

/// The bass under a growl of the second engine.
enum GrowlBass {
  /// The strike as the synth makes it (with the style's sine sub, where
  /// the style has one).
  off('Off', 'The growl as it is, with the style\'s own sub.'),

  /// A sine on the kick's own note (zaag_growl_bass.dart) in place of
  /// the style's sine sub.
  higher(
    'Higher bass',
    'A clean bass on the kick\'s own note under every growl that rings '
        'long enough, in place of the style\'s sub.',
  );

  final String label, help;
  const GrowlBass(this.label, this.help);

  /// The bass saved as [name] (off for a missing or unknown one: what
  /// anything saved before there was a choice was made with).
  static GrowlBass named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

/// The bass under the growls unless another is picked.
const kMainGrowlBass = GrowlBass.higher;

/// How the growls are performed unless another engine is picked.
const kMainGrowlEngine = GrowlEngine.v2;

/// The style whose arrangement (rhythm, chops, percussion, mix balance)
/// the Latin styles share.
const kLatinStyle = 'Latin zaag';

/// The style whose kick [LatinVoice.long] plays.
const kLongStyle = 'Long zaag';

/// The style made of the high zaag (see zaag_high.dart).
const kHighStyle = 'High zaag';

/// The style [style] is arranged and mixed as: Latin Growl is Latin zaag
/// with another kick, High zaag is Long zaag with one.
String arrangeStyle(String style) => style == latinGrowl.name
    ? kLatinStyle
    : style == kHighStyle
    ? kLongStyle
    : style;

/// Bank [i] of the synthesized pool of a part in [style]: the style's
/// voice in its variation [i], or for the Latin styles with a growl picked
/// that growl (always the same one, or the three in turn).
SynthBank synthBankFor(
  String style,
  LatinVoice latin,
  int i, {
  String? family,
  double bpm = 200,
}) {
  final key = arrangeStyle(style);
  if (key == kLatinStyle && latin.isLong) {
    return SynthBank(styleVoice(kLongStyle, family: 'long', bpm: bpm), i);
  }
  if (key == kLatinStyle && latin != LatinVoice.original) {
    return SynthBank(
      latinGrowl,
      latin == LatinVoice.rotate ? i % 3 : latin.index - 1,
    );
  }
  return SynthBank(
    styleVoice(style == kHighStyle ? style : key, family: family, bpm: bpm),
    i,
  );
}

/// What a long kick is made of when the kicks come from [source]: a
/// synthesized source has no recorded long kick to hold.
LongSound holdSound(KickSource source, LongSound sound) =>
    source == KickSource.synth && sound == LongSound.recorded
    ? kMainLongSound
    : sound;
