// How loud each kick of the app is to the ear, and what it takes for one that
// plays in the place of others (a long kick made for the gallop, the hits of a
// row) to have the low and the level of those. One table, measured
// (tool/kick_levels.dart).

import 'zaag_design.dart';

/// What is measured of a kick for this.
class KickLevels {
  /// Its level to the ear, dB.
  final double ear;

  /// What a long one of it gets in the place of whole kicks, dB on its low and
  /// on all of it, and a hit of it in a row, dB on its low.
  final double heldLow, heldLoud, rowLow;

  /// How far the low of a short row is under that of whole kicks then, at the
  /// worst of the usual tempos, dB; and the same with quarters only.
  final double row, quarters;

  const KickLevels({
    this.ear = kUsualLevel,
    this.heldLow = 0,
    this.heldLoud = 0,
    this.rowLow = 0,
    this.row = 0,
    this.quarters = 0,
  });

  /// ear, heldLow, heldLoud, rowLow, row, quarters.
  factory KickLevels.ofRow(String row) {
    final p = [for (final x in row.split(' ')) double.parse(x)];
    return KickLevels(
      ear: p[0],
      heldLow: p[1],
      heldLoud: p[2],
      rowLow: p[3],
      row: p[4],
      quarters: p[5],
    );
  }

  String toRow() => [
    for (final x in [ear, heldLow, heldLoud, rowLow, row, quarters])
      x.toStringAsFixed(1),
  ].join(' ');
}

/// The level in the middle of all kicks of the app, dB.
const kUsualLevel = -18.0;

/// How far under whole kicks the low of a row may be, dB. (In the row the user
/// likes it is hardly under them; where it was 11 dB he heard that it is wrong.)
const kRowLow = -6.0;

/// The most a kick is brought up or down to go with another one, dB.
const _mostUp = 3.0, _mostDown = 6.0;

final _read = <(KickBase, bool), KickLevels>{};

/// The one of [base]; nothing for one that is not in the table.
KickLevels kickLevelsOf(KickBase base, {bool driven = true}) =>
    _read[(base, driven)] ??= () {
      final name = '${base.style}/${base.kick}';
      final rows = driven ? _driven[name] ?? _table[name] : _table[name];
      return rows == null || rows.isEmpty
          ? const KickLevels()
          : KickLevels.ofRow(rows[base.tone % rows.length]);
    }();

/// dB that bring a kick on [base] half of the way to one that is [to] dB loud
/// to the ear, for where kicks of several bases are heard one after another. On
/// top of its [KickDesign.loud], and never kept in it.
double evenDb(KickBase base, {double to = kUsualLevel, bool driven = true}) {
  final by = (to - kickLevelsOf(base, driven: driven).ear) / 2;
  return (by.clamp(-_mostDown, _mostUp) * 10).round() / 10;
}

/// A row per tone.
const _table = <String, List<String>>{
  'Terror/terror_drive': [
    '-20.8 -2.0 2.5 0.5 -4.8 -4.4',
    '-21.0 -2.0 2.0 4.0 -5.1 -4.4',
    '-17.7 0.0 0.0 0.0 -4.4 -4.4',
  ],
  'Terror/terror_sub_roll': [
    '-24.6 -2.0 2.0 0.0 -4.4 -4.6',
    '-22.6 -2.0 3.0 0.0 -4.1 -4.5',
    '-22.8 -2.0 2.5 2.5 -4.9 -3.8',
  ],
  'Terror/terror_screech': [
    '-21.6 -2.0 3.0 4.0 -6.7 -5.4',
    '-18.4 -1.0 1.0 4.0 -4.9 -4.3',
    '-21.8 -2.0 2.5 4.0 -9.7 -8.5',
    '-22.7 -2.0 2.0 4.0 -6.4 -5.6',
  ],
  'Terror/terror_pulse': [
    '-20.3 -2.0 3.0 2.0 -4.8 -3.8',
    '-25.3 -2.0 3.0 1.0 -4.8 -3.9',
  ],
  'Terror/terror_gate': [
    '-23.3 -2.0 2.0 3.5 -4.7 -5.1',
    '-24.5 -2.0 2.5 4.0 -6.5 -5.3',
    '-23.7 -2.0 2.0 0.0 -4.6 -5.0',
  ],
  'Terror/terror_fall': [
    '-26.1 -1.5 1.5 4.0 -6.9 -7.9',
    '-20.9 -1.0 1.0 4.0 -8.0 -6.6',
    '-23.9 -2.0 2.0 3.0 -4.9 -5.2',
    '-24.2 -2.0 2.0 1.5 -4.6 -4.2',
  ],
  'Uptempo/uptempo_beep': [
    '-20.0 -1.0 1.0 4.0 -7.2 -7.6',
    '-19.5 -1.0 1.0 3.5 -5.0 -5.4',
    '-18.5 -1.0 1.0 3.5 -5.0 -3.7',
  ],
  'Uptempo/uptempo_drop': [
    '-21.4 -1.0 1.0 4.0 -10.7 -9.5',
    '-20.2 -1.5 1.5 4.0 -12.3 -10.6',
    '-22.9 -2.0 3.0 4.0 -9.0 -7.4',
  ],
  'Uptempo/uptempo_crunch': [
    '-18.6 3.5 0.0 1.0 -4.8 -3.4',
    '-18.4 2.0 0.0 3.0 -4.9 -4.0',
    '-19.2 1.0 0.0 1.0 -4.9 -3.9',
  ],
  'Uptempo/uptempo_buzz': [
    '-18.0 0.0 0.5 4.0 -12.1 -11.4',
    '-18.6 0.5 0.0 4.0 -9.3 -8.5',
    '-19.5 0.0 0.0 3.5 -4.9 -3.9',
  ],
  'Uptempo/uptempo_step': [
    '-17.4 0.5 0.0 2.5 -5.0 -4.9',
    '-19.5 0.0 0.0 4.0 -4.9 -3.9',
    '-16.7 0.5 0.5 1.5 -4.8 -4.9',
  ],
  'Uptempo/uptempo_rumble': [
    '-22.2 -0.5 0.5 0.0 -4.6 -4.2',
    '-21.9 -2.0 2.5 0.5 -5.0 -4.4',
  ],
  'Uptempo/uptempo_riser': [
    '-18.3 -1.0 1.0 0.0 -1.9 -1.6',
    '-18.5 -1.0 1.0 0.0 -2.2 -1.9',
  ],
  'Uptempo/uptempo_biter': [
    '-23.0 0.0 0.0 0.0 -1.5 -1.4',
    '-21.0 0.0 0.0 0.0 -0.4 -0.4',
  ],
  'Uptempo/uptempo_howl': [
    '-18.5 -1.5 1.5 4.0 -6.7 -7.0',
    '-18.6 -0.5 0.5 4.0 -7.6 -7.8',
  ],
  'Uptempo/uptempo_stutter': [
    '-20.1 -0.5 0.5 1.0 -5.0 -4.8',
    '-19.3 2.0 0.0 2.0 -4.7 -3.7',
    '-20.2 1.0 0.0 1.0 -4.7 -3.9',
  ],
  'Uptempo/uptempo_ripper': [
    '-20.9 -2.0 3.0 3.5 -4.9 -3.7',
    '-18.4 -2.0 3.0 3.5 -4.9 -3.7',
  ],
  'Uptempo/uptempo_plunge': ['-22.6 -2.0 3.0 4.0 -17.8 -16.1'],
  'Hardstyle/hardstyle_gated_tok': [
    '-19.4 -2.0 2.0 0.0 -4.1 -4.6',
    '-18.4 -2.0 2.0 0.5 -4.7 -5.6',
    '-18.1 -1.0 1.0 4.0 -5.5 -5.7',
  ],
  'Hardstyle/hardstyle_falling_punch': [
    '-22.1 -0.5 0.5 4.0 -6.7 -7.5',
    '-20.7 -2.0 2.5 4.0 -6.5 -7.2',
    '-19.9 0.5 1.0 1.0 -4.9 -5.6',
  ],
  'Hardstyle/hardstyle_offbeat_bass': [
    '-19.5 2.0 1.0 0.0 -4.7 -5.7',
    '-20.6 -2.0 3.0 0.5 -4.7 -5.7',
  ],
  'Hardstyle/hardstyle_square_fall': [
    '-18.1 -1.5 2.0 1.5 -4.9 -5.3',
    '-20.6 -0.5 0.5 2.0 -4.9 -5.4',
    '-19.4 -1.5 1.5 2.5 -4.7 -6.0',
  ],
  'Hardstyle/hardstyle_one_note_tok': [
    '-18.9 -1.0 1.0 0.0 -3.2 -3.7',
    '-19.8 -1.0 1.0 4.0 -21.8 -21.9',
    '-19.6 -2.0 3.0 0.0 -2.1 -3.1',
  ],
  'Hardstyle/hardstyle_double_strike': [
    '-17.7 -2.0 3.0 0.0 -4.3 -5.1',
    '-19.4 -1.5 1.5 0.0 -4.7 -4.8',
    '-18.7 -1.5 1.5 0.0 -3.0 -3.4',
  ],
  'Hardstyle/hardstyle_half_beat_buzz': [
    '-18.0 0.0 0.0 1.0 -4.8 -4.9',
    '-16.3 0.0 0.0 0.0 -2.3 -2.7',
    '-21.6 0.0 0.0 1.0 -4.9 -5.2',
  ],
  'Hardstyle/hardstyle_swell': [
    '-22.5 0.0 0.0 0.0 -3.1 -3.1',
    '-22.4 0.0 0.5 0.0 -3.1 -3.1',
    '-23.4 -1.0 1.0 0.0 -3.2 -2.9',
  ],
  'Mix up/mixup_swell': [
    '-21.3 -1.5 1.5 0.5 -5.0 -5.0',
    '-20.4 -1.5 1.5 0.0 -3.8 -3.7',
    '-21.9 -2.0 2.0 0.5 -4.8 -4.8',
  ],
  'Mix up/mixup_round': [
    '-26.1 -1.0 1.0 0.0 -3.7 -3.6',
    '-24.1 -2.0 2.0 0.0 -3.6 -3.5',
    '-23.3 -2.0 3.0 0.0 -4.2 -4.1',
  ],
  'Mix up/mixup_sweep': [
    '-20.5 -2.0 3.0 0.0 -4.9 -4.6',
    '-21.8 -2.0 3.0 0.0 -4.7 -4.5',
  ],
  'Mix up/mixup_crackle': [
    '-24.2 0.0 0.0 0.0 -4.7 -4.2',
    '-21.0 0.0 0.0 0.0 -4.6 -4.1',
  ],
  'Mix up/mixup_head': [
    '-21.8 -2.0 3.0 0.0 -3.8 -3.7',
    '-24.1 -2.0 3.0 0.0 -3.9 -3.9',
  ],
  'Mix up/mixup_offbeat': [
    '-25.9 -1.5 1.5 0.0 -4.1 -3.7',
    '-25.9 -1.0 1.0 0.0 -3.7 -3.5',
  ],
  'Mix up/mixup_stabs': ['-26.7 -1.5 1.5 0.0 -4.1 -3.7'],
  'Mix up/mixup_octave': ['-21.6 -1.0 1.0 0.0 -4.3 -4.2'],
  'Industrial/industrial_anvil': [
    '-18.0 -2.0 3.0 4.0 -4.8 -5.5',
    '-18.6 -2.0 3.0 4.0 -4.7 -5.4',
    '-17.1 -2.0 3.0 4.0 -4.6 -5.3',
    '-17.6 -2.0 3.0 4.0 -5.0 -5.7',
  ],
  'Mix up/mixup_snarl': [
    '-18.8 0.0 0.0 0.0 -2.7 -2.7',
    '-18.2 0.0 0.0 0.0 -3.2 -3.2',
  ],
  'Industrial/industrial_press': [
    '-19.0 -2.0 3.0 2.5 -4.9 -5.7',
    '-19.6 -2.0 3.0 2.5 -4.9 -5.7',
    '-19.2 -2.0 2.5 2.5 -4.8 -5.5',
  ],
  'Industrial/industrial_pipe': [
    '-17.9 -2.0 3.0 0.0 -3.5 -3.4',
    '-17.7 -2.0 3.0 0.0 -4.5 -4.4',
    '-18.0 -2.0 3.0 0.0 -3.6 -3.5',
    '-17.7 -2.0 3.0 0.0 -3.4 -3.4',
  ],
  'Industrial/industrial_chain': [
    '-19.4 -2.0 3.0 2.0 -5.0 -5.0',
    '-19.4 -2.0 3.0 2.0 -5.0 -5.1',
    '-19.0 -2.0 3.0 2.5 -4.6 -4.6',
  ],
  'Industrial/industrial_rust': [
    '-17.3 -2.0 2.5 3.0 -4.7 -4.8',
    '-17.6 -2.0 2.5 3.0 -4.6 -4.8',
  ],
  'Industrial/industrial_slam': [
    '-20.0 -1.5 1.5 2.0 -5.0 -5.1',
    '-19.5 -2.0 2.0 2.0 -4.7 -4.9',
    '-21.6 -2.0 2.0 1.5 -4.8 -5.2',
    '-20.2 -1.5 1.5 1.5 -4.9 -5.2',
  ],
  'Industrial/industrial_grind': [
    '-16.3 -2.0 3.0 0.0 -4.3 -4.2',
    '-16.6 -2.0 3.0 0.0 -3.5 -3.6',
    '-17.1 -2.0 3.0 0.0 -4.2 -4.2',
    '-16.7 -2.0 3.0 0.0 -3.7 -3.7',
  ],
  'KRACH/krach_wall': [
    '-10.9 -2.0 3.0 0.0 -2.3 -1.9',
    '-11.2 -2.0 3.0 0.0 -2.4 -2.1',
    '-11.3 -2.0 3.0 0.0 -2.4 -2.1',
  ],
  'KRACH/krach_dark': [
    '-15.0 0.0 0.0 0.0 -3.1 -2.8',
    '-13.2 -2.0 3.0 0.0 -2.0 -1.7',
    '-15.0 0.0 0.0 0.0 -3.0 -2.8',
  ],
  'KRACH/krach_tone': [
    '-11.4 -0.5 0.5 0.0 -1.9 -1.9',
    '-11.0 -2.0 3.0 0.0 -2.2 -2.1',
    '-11.6 -1.0 1.0 0.0 -1.9 -1.9',
  ],
  'KRACH/krach_twin': [
    '-10.8 -2.0 3.0 0.0 -2.9 -2.7',
    '-10.9 -2.0 3.0 0.0 -2.8 -2.7',
    '-13.0 0.0 0.0 0.0 -2.7 -2.5',
  ],
  'KRACH/krach_bark': [
    '-11.9 -2.0 3.0 0.0 -3.2 -3.0',
    '-13.4 -0.5 0.5 0.0 -2.8 -2.7',
    '-12.7 -0.5 0.5 0.0 -2.9 -2.8',
  ],
  'KRACH/krach_triplet': [
    '-8.8 -2.0 3.0 0.0 -2.2 -1.8',
    '-8.9 -2.0 3.0 0.0 -0.8 -0.7',
    '-9.0 -2.0 3.0 0.0 -1.5 -1.3',
  ],
  'KRACH/krach_high': [
    '-11.8 -2.0 3.0 0.0 -1.9 -1.6',
    '-10.0 0.0 0.0 0.0 -3.4 -3.1',
    '-10.2 0.0 0.0 0.0 -3.3 -3.1',
  ],
  'KRACH/krach_roll': [
    '-13.8 -1.0 1.0 0.0 -2.7 -2.6',
    '-13.4 -2.0 3.0 0.0 -2.5 -2.4',
    '-15.0 -1.0 1.0 0.0 -2.7 -2.6',
  ],
  'Frenchcore/french_bounce': [
    '-13.4 1.5 0.0 0.0 -3.6 -2.9',
    '-14.7 0.0 0.0 0.0 -3.7 -3.6',
    '-13.9 2.5 0.0 0.0 -3.6 -2.9',
  ],
  'Frenchcore/french_roll': [
    '-15.4 0.0 0.0 0.0 -3.9 -4.3',
    '-14.1 0.0 0.0 0.0 -3.9 -4.1',
    '-14.8 0.0 0.0 0.0 -4.1 -4.2',
  ],
  'Frenchcore/french_growl': [
    '-13.5 1.5 0.0 0.0 -3.1 -3.3',
    '-13.7 2.0 0.0 0.0 -3.1 -3.2',
    '-14.1 0.5 0.0 0.0 -3.1 -3.1',
  ],
  'Zaagphoric/style': [
    '-15.7 0.0 0.0 0.0 -2.8 -2.9',
    '-15.3 0.0 0.0 0.0 -2.8 -2.9',
    '-16.1 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Hard/style': [
    '-15.7 0.0 0.0 0.0 -2.7 -2.8',
    '-15.5 0.0 0.0 0.0 -2.7 -2.8',
    '-16.0 0.0 0.0 0.0 -2.7 -2.8',
  ],
  'Raw uptempo/style': [
    '-16.0 0.0 0.0 0.0 -2.4 -2.5',
    '-15.6 0.0 0.0 0.0 -2.4 -2.5',
    '-16.2 0.0 0.0 0.0 -2.5 -2.5',
  ],
  'Long zaag/style': [
    '-16.2 0.0 0.0 0.0 -2.9 -2.9',
    '-15.7 0.0 0.0 0.0 -2.9 -2.9',
    '-16.6 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'High zaag/style': [
    '-20.6 -1.5 1.5 0.0 -4.4 -3.8',
    '-22.9 -2.0 2.0 0.0 -4.3 -3.8',
    '-18.6 -1.0 1.0 0.0 -4.5 -3.9',
  ],
  'Frenchcore/style': [
    '-16.1 0.0 0.0 0.0 -2.9 -2.9',
    '-15.6 0.0 0.0 0.0 -2.9 -2.9',
    '-16.1 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Rawstyle/style': [
    '-15.5 0.0 0.0 0.0 -2.9 -2.9',
    '-15.4 0.0 0.0 0.0 -2.9 -2.9',
    '-16.0 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Euphoric hardstyle/style': [
    '-15.0 0.0 0.0 0.0 -2.8 -2.9',
    '-14.9 0.0 0.0 0.0 -2.8 -2.9',
    '-15.6 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Hardtekk/style': [
    '-13.2 -2.0 3.0 4.0 -9.6 -8.6',
    '-16.0 -2.0 3.0 4.0 -8.9 -7.9',
    '-12.0 -2.0 3.0 4.0 -10.3 -9.2',
  ],
  'Tekk bounce/style': [
    '-16.0 -2.0 3.0 4.0 -8.9 -7.9',
    '-13.2 -2.0 3.0 4.0 -9.6 -8.6',
    '-12.0 -2.0 3.0 4.0 -10.3 -9.2',
  ],
  'Oldschool hardcore/style': [
    '-15.0 0.0 0.0 0.0 -2.9 -2.9',
    '-15.0 0.0 0.0 0.0 -2.9 -2.9',
    '-14.9 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Switch-up/style': [
    '-15.5 0.0 0.0 0.0 -2.9 -2.9',
    '-14.9 0.0 0.0 0.0 -2.8 -2.9',
    '-15.8 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Slowtempo/style': [
    '-15.7 0.0 0.0 0.0 -2.9 -2.9',
    '-15.0 0.0 0.0 0.0 -2.8 -2.9',
    '-15.9 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Zaagahton/style': [
    '-15.9 0.0 0.0 0.0 -2.5 -2.5',
    '-15.5 0.0 0.0 0.0 -2.5 -2.5',
    '-16.2 0.0 0.0 0.0 -2.5 -2.6',
  ],
  'Zaag bounce/style': [
    '-15.4 0.0 0.0 0.0 -2.9 -2.9',
    '-14.9 0.0 0.0 0.0 -2.8 -2.9',
    '-15.6 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Latin zaag/style': [
    '-15.4 0.0 0.0 0.0 -2.8 -2.9',
    '-14.8 0.0 0.0 0.0 -2.8 -2.9',
    '-15.6 0.0 0.0 0.0 -2.9 -2.9',
  ],
  'Downtempo/style': [
    '-14.8 0.0 0.0 0.0 -2.8 -2.9',
    '-14.8 0.0 0.0 0.0 -2.8 -2.9',
    '-14.8 0.0 0.0 0.0 -2.8 -2.9',
  ],
  'Sped up/style': [
    '-16.0 0.0 0.0 0.0 -2.8 -2.8',
    '-15.8 0.0 0.0 0.0 -2.8 -2.8',
    '-16.3 0.0 0.0 0.0 -2.8 -2.8',
  ],
  'Happy hardcore/style': [
    '-16.1 0.0 0.0 0.0 -2.1 -2.2',
    '-16.0 0.0 0.0 0.0 -2.1 -2.2',
    '-16.6 0.0 0.0 0.0 -2.1 -2.2',
  ],
  'Drops only/style': [
    '-15.7 0.0 0.0 0.0 -2.9 -2.9',
    '-15.2 0.0 0.0 0.0 -2.8 -2.9',
    '-16.0 0.0 0.0 0.0 -2.9 -2.9',
  ],
};

/// The same for the driven kicks of KRACH ([BeatStrike.driven]).
const _driven = <String, List<String>>{
  'KRACH/krach_wall': [
    '-14.2 -2.0 3.0 0.0 -4.6 -4.2',
    '-14.0 -2.0 3.0 0.0 -4.7 -4.3',
    '-14.5 -2.0 3.0 0.0 -4.7 -4.3',
  ],
  'KRACH/krach_dark': [
    '-13.7 1.5 0.0 0.0 -3.3 -2.9',
    '-13.8 1.5 0.0 0.0 -3.2 -2.8',
    '-13.6 1.5 0.0 0.0 -3.4 -2.9',
  ],
  'KRACH/krach_tone': [
    '-15.0 0.0 0.0 0.0 -3.9 -3.0',
    '-14.8 0.0 0.0 0.0 -3.9 -3.0',
    '-14.9 0.0 0.0 0.0 -3.8 -2.9',
  ],
  'KRACH/krach_twin': [
    '-11.4 -2.0 3.0 0.0 -2.8 -2.4',
    '-11.7 -2.0 3.0 0.0 -2.8 -2.4',
    '-11.2 -2.0 3.0 0.0 -2.9 -2.5',
  ],
  'KRACH/krach_bark': [
    '-14.7 -2.0 3.0 0.0 -3.9 -4.2',
    '-15.3 -2.0 3.0 0.0 -3.9 -4.1',
    '-14.1 -2.0 3.0 0.0 -4.1 -4.3',
  ],
  'KRACH/krach_triplet': [
    '-15.0 -2.0 2.0 0.0 -4.0 -3.6',
    '-15.5 -2.0 2.0 0.0 -4.0 -3.7',
    '-14.7 -2.0 2.0 0.0 -3.9 -3.6',
  ],
  'KRACH/krach_high': [
    '-14.3 0.0 0.0 0.0 -3.5 -3.0',
    '-14.2 0.0 0.0 0.0 -3.5 -3.1',
    '-14.4 0.0 0.0 0.0 -3.5 -3.0',
  ],
  'KRACH/krach_roll': [
    '-14.2 -0.5 0.5 0.0 -3.1 -2.7',
    '-14.4 0.0 0.0 0.0 -3.2 -2.8',
    '-13.9 -1.5 1.5 0.0 -3.1 -2.7',
  ],
};
