// What each kick of the app needs so that a movement laid over it is as deep
// to the ear as on the kick the gallops come from, and what of the designer
// does nothing on it. One table, measured (tool/kick_fit.dart).

import 'dart:math' as math;

import 'zaag_design.dart';

/// How a kick takes what is laid over it.
class KickFit {
  /// How far the body gives way with the metal, dB (0 or less), and from
  /// where on the metal is, Hz.
  final double body, over;

  /// The furthest the metal goes down in a gap, dB; null: it is shut. (Less far
  /// on a kick on which a gap would be too deep.)
  final double? floor;

  /// The first beat that moves (1 for a kick whose hit is another sound than
  /// what it holds, or whose low is only there after it).
  final int from;

  /// How deep the favourite gallop moves on it, dB to the ear.
  final double ear;

  /// What can be pulled without anything to hear.
  final Set<KickPart> dead;

  /// Whether its low is thin in a row of fast hits: it plays none in the
  /// styles of the app, or ([thirdsOnly]) only slower ones.
  final bool weakRow, thirdsOnly;

  /// Whether its gallops are a part of how it is made (see movesInRecipe).
  final bool recipe;

  /// How its metal moves by itself while it is held: a letter for each of the
  /// [kMoveSteps] steps of a beat, dB under its loudest from 'a' (0) on.
  final String moves;

  /// The same while it should stand still, where that is another way; and how
  /// much of it is taken out under every other gallop, 0 to 1.
  final String? sways;
  final double evens;

  /// Whether its own movement can be taken out, so that [Gallop.still] is
  /// another sound than [Gallop.own]. (Not where it stands by itself.)
  final bool still;

  const KickFit({
    this.body = -2,
    this.over = 520,
    this.floor = -24,
    this.from = 0,
    this.ear = 11.6,
    this.dead = const {},
    this.weakRow = false,
    this.thirdsOnly = false,
    this.recipe = false,
    this.moves = _stands,
    this.sways,
    this.evens = 0,
    this.still = false,
  });

  static const _stands = 'aaaaaaaaaaaaaaaaaaaaaaaa';

  /// Whether a gallop is only soft on it: next to nothing but low.
  bool get softGallop => ear < 9.6;

  /// [moves] as dB.
  List<int> get own => _dbs(moves);

  /// How much louder its metal must be in each step to stand still, dB, while it
  /// stays as loud as it is over the whole beat.
  List<double> get evening {
    final o = _dbs(sways ?? moves), mean = _mean(o);
    return [for (final v in o) v - mean];
  }

  /// How far under its loudest its metal is over the whole beat, dB.
  double get stands => _mean(own);

  static List<int> _dbs(String s) => [for (final c in s.codeUnits) c - 97];
  static double _mean(List<int> db) =>
      -10 *
      math.log(db.fold(0.0, (s, v) => s + math.pow(10, -v / 10)) / db.length) /
      math.ln10;

  /// The row of the table (see [toRow]) for a kick of [style].
  factory KickFit.ofRow(String row, String style) {
    final p = row.split(' ');
    final body = double.parse(p[0]), marks = p[5];
    return KickFit(
      body: body,
      over: overFor(body),
      floor: p[1] == '-' ? null : double.parse(p[1]),
      from: int.parse(p[2]),
      ear: double.parse(p[3]),
      evens: double.parse(p[4]),
      dead: {
        for (final MapEntry(:key, :value) in _marks.entries)
          if (marks.contains(key)) value,
      },
      still: marks.contains('s'),
      weakRow: marks.contains('w'),
      thirdsOnly: marks.contains('t'),
      recipe: style == 'KRACH',
      moves: p[6],
      sways: p.length > 7 ? p[7] : null,
    );
  }

  static const _marks = {
    'h': KickPart.hit,
    'f': KickPart.fall,
    'm': KickPart.metal,
    'd': KickPart.dirt,
  };

  /// A body that gives way more is also more of the kick.
  static double overFor(double body) => 520 + (body + 2) * 17;

  /// body, floor, first beat, ear, evens, marks (what is dead, s: can
  /// stand still, w: weak in rows, t: thirds only), moves and sways.
  String toRow() => [
    body.toStringAsFixed(1),
    floor?.toStringAsFixed(1) ?? '-',
    from,
    ear.toStringAsFixed(1),
    evens.toStringAsFixed(1),
    [
      '.',
      for (final MapEntry(:key, :value) in _marks.entries)
        if (dead.contains(value)) key,
      if (still) 's',
      if (weakRow) 'w',
      if (thirdsOnly) 't',
    ].join(),
    moves,
    ?sways,
  ].join(' ');
}

final _read = <(KickBase, bool), KickFit>{};

/// The one of [base]; that of a usual kick for one that is not in the table.
KickFit kickFitOf(KickBase base, {bool driven = true}) =>
    _read[(base, driven)] ??= () {
      final name = '${base.style}/${base.kick}';
      final rows = driven ? _driven[name] ?? _table[name] : _table[name];
      return rows == null || rows.isEmpty
          ? KickFit(recipe: base.style == 'KRACH')
          : KickFit.ofRow(rows[base.tone % rows.length], base.style);
    }();

/// A row per tone, measured on 170 beats a minute and an F sharp.
const _table = <String, List<String>>{
  'Terror/terror_drive': [
    '-2.0 -24.0 0 11.3 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -24.0 0 12.9 0.0 .t aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -24.0 0 11.2 0.0 . bbbabbabbabbbbbbbbbbbbbb',
  ],
  'Terror/terror_sub_roll': [
    '-2.0 -18.2 0 13.0 0.0 . aaaaaaaaaaaaabaaaaaaaaaa',
    '-2.0 -24.0 0 13.6 0.0 . aabaaaabbbbabbaaaaaaabaa',
    '-2.0 -24.0 0 13.2 0.0 .t bbbbbbbbabaaaaabaababbab',
  ],
  'Terror/terror_screech': [
    '-2.0 -24.0 0 11.9 0.0 .t abbbbbbbbbbabbabaabaaaaa',
    '-2.0 -24.0 0 11.7 0.0 . abaaaaaaaaaaaaaaaaaaaaaa',
    '-4.1 - 1 11.6 0.0 .t bbbaaaabaabbabbbbbbbbbbb',
    '-2.0 -24.0 0 11.0 0.0 .t aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Terror/terror_pulse': [
    '-2.0 -17.4 0 13.0 0.0 . aaaaabaabaaaababbabbaaaa',
    '-9.0 - 1 9.7 0.0 . bbbbaaaaaaaaaaaaaababbbb',
  ],
  'Terror/terror_gate': [
    '-4.7 - 1 11.6 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.2 - 0 11.6 0.0 .t aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -24.0 0 14.0 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Terror/terror_fall': [
    '-2.0 -24.0 1 12.6 0.0 .t aaaaaaaaaaaaaaaaaaaabbba',
    '-2.0 -15.4 0 13.0 0.0 .t aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -14.7 0 12.9 0.0 . aaaabaaaaaaabbbbbbbbbbab',
    '-2.0 -24.0 0 11.3 0.0 . aaabaabbaaabbbbbbbbbbbba',
  ],
  'Uptempo/uptempo_beep': [
    '-3.5 - 0 11.6 0.0 .t aaabbbaaaaaaaaaabaaaaaba',
    '-2.3 - 1 11.6 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.6 - 0 11.6 0.0 .w aaabbbbbabbabaaabbbaaaaa',
  ],
  'Uptempo/uptempo_drop': [
    '-2.0 -24.0 0 13.2 0.0 .t baaaaaaaabaabaabbbbaaaab',
    '-2.0 -18.0 0 13.0 0.0 .t aababbabbbbaaaabbbbbbaab',
    '-9.0 - 0 6.0 0.0 .t bbbccccbbccbbbbbbbbbbabb',
  ],
  'Uptempo/uptempo_crunch': [
    '-4.4 - 0 11.6 0.0 .t aabbbbbcbbbbaaaabaaaabaa',
    '-5.2 - 0 11.6 0.0 .t baabbaabbbbaaabbbbbbbaaa',
    '-4.8 - 0 11.7 0.0 . aaabbaaaaaaaaaaabbaaaabb',
  ],
  'Uptempo/uptempo_buzz': [
    '-2.0 -24.0 0 13.5 0.0 .t aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -24.0 0 12.2 0.0 .t aaaabaabaabaaaaaaaaabbab',
    '-2.0 -24.0 0 11.7 0.0 .t bbaababbaabaabbbbaabaaaa',
  ],
  'Uptempo/uptempo_step': [
    '-2.4 - 0 11.6 0.0 . aaabbbababbabaabbbaabaaa',
    '-4.8 - 0 11.7 0.0 .t aaabaaababbaaaaababbbbbb',
    '-2.0 -24.0 0 11.8 0.0 . bbaaaaaaaaaaaaaaaaababba',
  ],
  'Uptempo/uptempo_rumble': [
    '-2.0 -24.0 0 10.7 0.0 . baabbabbbbbbbbbbbbbbbbbb',
    '-2.0 -24.0 0 11.2 0.0 . aabbbbbbbbbabbbbbbbbbbbb',
  ],
  'Uptempo/uptempo_riser': [
    '-2.0 -24.0 1 13.7 0.0 .f abaaaaaaaaaaaaaaaaaaaaaa',
    '-2.2 - 0 11.6 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Uptempo/uptempo_biter': [
    '-3.1 - 0 11.6 0.0 . baaaaaaaaabbbbbbbabbaaaa',
    '-2.4 - 0 11.6 0.0 .d aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Uptempo/uptempo_howl': [
    '-3.8 - 0 11.7 0.0 .t aaabbaabbbbaaaaabbaabbab',
    '-4.0 - 0 11.7 0.0 .t aaaabbbbabbbaaabbbbbbaaa',
  ],
  'Uptempo/uptempo_stutter': [
    '-2.0 -24.0 0 12.1 0.0 . aaaaaaaaabaaaaaaaaaaaaaa',
    '-4.6 - 0 11.7 0.0 . aaaaaaaaaaaaaaaabbaaaaaa',
    '-6.1 - 0 11.6 0.0 . aabbbbaaabaabaaabbbbbbab',
  ],
  'Uptempo/uptempo_ripper': [
    '-5.9 - 0 11.6 0.0 .t aabbbbbbbbbaabaabbabbbba',
    '-2.6 - 0 11.6 0.0 .t babbbabbbbcbbbbbcbbbcbab',
  ],
  'Uptempo/uptempo_plunge': ['-9.0 - 0 9.2 0.0 .ft aaaabaaaabaaaaaabbbbbaaa'],
  'Hardstyle/hardstyle_gated_tok': [
    '-2.0 -24.0 0 12.6 0.0 . bbaaaaaabbaaaaaabbaaaaab',
    '-2.0 -24.0 0 13.8 0.0 .f bbbbabbbaaabbaaaaaabbaaa',
    '-2.8 - 0 11.6 0.0 . aaaaaaaaaaaaaaaabbaaaaaa',
  ],
  'Hardstyle/hardstyle_falling_punch': [
    '-5.2 - 0 11.6 0.0 .f bbbbbbbbbabbaaaabaabaabb',
    '-2.0 -24.0 0 11.9 0.0 . abaaaaabbbaabaaabbaaaaaa',
    '-5.1 - 0 11.6 0.0 . aaaaaaaaaaabbaaaaaaaaaaa',
  ],
  'Hardstyle/hardstyle_offbeat_bass': [
    '-2.0 -13.6 1 13.0 0.0 . abaaaaaabaaaabaaaaaabaaa',
    '-2.7 - 0 11.6 0.0 . babbaabaaaaaabbaaaaaaaaa',
  ],
  'Hardstyle/hardstyle_square_fall': [
    '-2.0 -24.0 0 12.5 0.0 . aaabbaaaaaaabaabaabbabba',
    '-2.4 - 0 11.6 0.0 . aaaaaaaaaaaabaabbbbaabbb',
    '-4.1 - 0 11.7 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Hardstyle/hardstyle_one_note_tok': [
    '-3.5 - 0 11.6 0.0 . aaaaaabbbabbbbbaaabbaabb',
    '-2.0 -24.0 1 13.6 0.0 .fw aabaaabaaaaaabaaaaaaaaaa',
    '-9.0 - 1 10.6 0.0 .f bbaabbbbbbbbbbcbbcbbbbbb',
  ],
  'Hardstyle/hardstyle_double_strike': [
    '-2.0 -24.0 1 13.4 0.0 .f aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -24.0 1 12.1 0.0 . baaaabbabaababbaaaabaabb',
    '-2.0 -24.0 0 11.0 0.0 . aabbabbbbaaaabaaaaaaaaaa',
  ],
  'Hardstyle/hardstyle_half_beat_buzz': [
    '-5.8 - 0 11.6 0.0 . bbbbbaaabaabaaaaababbbbb',
    '-2.9 - 0 11.6 0.0 . abaabbbbbbbbaabbaabaaaaa',
    '-3.9 - 0 11.6 0.0 . aaaaaaaabbababaabaabaaaa',
  ],
  'Hardstyle/hardstyle_swell': [
    '-4.2 - 1 11.6 0.0 . aaaaaaaaaaaaaaabbbbbaaaa',
    '-2.3 - 1 11.6 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
    '-5.1 - 0 11.6 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Mix up/mixup_swell': [
    '-9.0 - 1 10.1 0.0 . bbbaaabbbbaabbaabbbbbaaa',
    '-7.6 - 1 11.6 0.0 . bbbbabbbbbaabbbabbbbbaaa',
    '-9.0 - 1 9.4 0.0 . abbbabbabbaabbaabbabbaaa',
  ],
  'Mix up/mixup_round': [
    '-9.0 - 0 7.8 0.0 . cdcbcbacddecacdcbbcccccb',
    '-9.0 - 0 10.5 0.0 . baaabbcddcbcbdcabccebabb',
    '-9.0 - 0 8.2 0.0 . bccbbaabcccbabbbbabbbbbb',
  ],
  'Mix up/mixup_sweep': [
    '-9.0 - 0 11.0 0.0 .f aaaaabaaaaaaaaaabaabaaaa',
    '-9.0 - 0 9.0 0.0 .fd aaaabbaaaaaaaaaabaaaaaaa',
  ],
  'Mix up/mixup_crackle': [
    '-8.8 - 0 11.6 0.0 . bbbbbbbbbbabbbbbbcbabbaa',
    '-2.0 -24.0 0 11.7 0.0 . ababbbbbbaababbbabbabbaa',
  ],
  'Mix up/mixup_head': [
    '-9.0 - 0 7.0 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
    '-9.0 - 0 5.5 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Mix up/mixup_offbeat': [
    '-9.0 - 0 6.6 0.0 . ababbabbaabbaabaabbaaaab',
    '-9.0 - 0 6.5 0.0 . bbabbabbaabaaabbabbaaabb',
  ],
  'Mix up/mixup_stabs': ['-9.0 - 0 6.6 0.0 . ababbabbaabbaabaabbaaaab'],
  'Mix up/mixup_octave': ['-2.0 -24.0 0 13.7 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa'],
  'Industrial/industrial_anvil': [
    '-2.0 -24.0 0 11.7 0.0 .f aaababbaaaaabaaabaaaaaaa',
    '-6.2 - 0 11.6 0.0 .f aaabbbbabaaaaaaabaaaaaaa',
    '-2.0 -24.0 0 13.2 0.0 .f aaabbbbabaaabaaabaaabaaa',
    '-2.0 -24.0 0 11.5 0.0 .f aaababbaaaaaaaaaaaaaaaaa',
  ],
  'Mix up/mixup_snarl': [
    '-2.0 -24.0 1 12.7 0.0 . aaaaaaaaaaaabaabaaaaaaaa',
    '-2.0 -24.0 1 11.8 0.0 . aaaaaaaaaaaaaaaaaaaaaaaa',
  ],
  'Industrial/industrial_press': [
    '-5.1 - 0 11.6 0.0 .f aaaabaaaaaaaaaaaaaaaaaab',
    '-9.0 - 1 10.1 0.0 .f aaaabbbaaaaaaaaaaaaaaaab',
    '-6.6 - 1 11.6 0.0 .f aaaababaaaaaaaaaaaaaaaab',
  ],
  'Industrial/industrial_pipe': [
    '-5.2 - 0 11.6 0.0 . abbaabbabbbbcbbbbbbbbcba',
    '-6.2 - 0 11.6 0.0 . abbaabbabbbbcbbbbbbbbcba',
    '-5.2 - 0 11.6 0.0 . abbaabbabbbbcbbbbbbbbcba',
    '-4.9 - 0 11.6 0.0 . abbaabbabbbbcbbbbbbbbcba',
  ],
  'Industrial/industrial_chain': [
    '-9.0 - 1 8.4 0.0 . aaaabbaabaaaaaabbbbbbbaa',
    '-9.0 - 1 8.4 0.0 . aaaabbaabaaaaaabbbbbbbaa',
    '-9.0 - 1 9.4 0.0 . aaaabbaabaaaaaabbbbbbbaa',
  ],
  'Industrial/industrial_rust': [
    '-7.4 - 1 11.6 0.0 . abbabcbaaabcbbbcbaabbabb',
    '-8.6 - 1 11.6 0.0 . bbbcccbabbacbcbbbbbddbbc',
  ],
  'Industrial/industrial_slam': [
    '-2.0 -24.0 1 10.9 0.0 .f bbbabbbbcbbbbbbabbbbbbba',
    '-2.0 -24.0 1 11.0 0.0 .f bbbabbbbcbbbbbbabbbbbbba',
    '-3.6 - 1 11.6 0.0 .f bbbabcbccbbbbcbbbbccbbba',
    '-2.0 -24.0 1 10.9 0.0 .f bbbabbbbcbbbbbbabbbbbbba',
  ],
  'Industrial/industrial_grind': [
    '-2.0 -17.5 0 13.0 0.0 . aababbbbaaaaabbbbabbbbba',
    '-2.0 -16.3 0 13.0 0.0 . abbbbbabbabbbbaabbbbabaa',
    '-2.0 -24.0 1 12.3 0.0 . bbbaaaababbbbbbabbbbbaba',
    '-2.0 -16.3 0 13.0 0.0 . abbbbbaaabbabbbbbabaaabb',
  ],
  'KRACH/krach_wall': [
    '-2.0 - 1 12.6 0.0 .f cbbbbbaaaabbbbbbbbbbbccc',
    '-2.0 -24.0 1 13.9 0.0 .fs aaaaaceffeeeddddddccbbbb',
    '-2.0 -18.1 1 13.0 0.0 .fs baaacfijjjjihfedddcdcccc',
  ],
  'KRACH/krach_dark': [
    '-2.0 - 0 11.1 0.0 .s cbabdjyxxtmheeedddcddcdd',
    '-2.0 - 0 11.1 0.0 .s cbabdjyxxtmheeedddcddcdd',
    '-2.0 - 0 11.4 1.0 .s cbabdizyywniffeeeedddddd '
        'baacddddedddcddcdddddcdd',
  ],
  'KRACH/krach_tone': [
    '-2.0 -13.7 0 12.9 1.0 .s baaaabehkooqrpomkigffedd '
        'cbaaabeffeefgfffeeeeeddd',
    '-2.0 -13.7 0 12.9 1.0 .s aaaaabegiihiigggfedcccbb '
        'aaaaabcdeeeffddeedccccbb',
    '-2.0 -13.2 0 12.9 1.0 .s cbaaacgilnoprqqolkhgfedd '
        'cbaaacefdccdfeeeefeeeddd',
  ],
  'KRACH/krach_twin': [
    '-2.0 -18.5 0 13.0 0.0 .s baaabehjkjihfeddcdcccbbb',
    '-2.0 - 0 11.7 0.0 .s bbaaaabcefgggffeddcccbbb',
    '-2.0 -14.7 0 12.9 0.0 .s baabdeeeedccccddccbbbccc',
  ],
  'KRACH/krach_bark': [
    '-2.0 - 0 11.3 0.0 .s cbbaabddgkmmlkkjiigggeed',
    '-2.0 - 0 11.7 1.0 .s aaabbdfjnnnnmkkjhhfefddd '
        'aaaaabcccccdcbccbcbabbcc',
    '-2.0 - 0 12.6 1.0 .s aabcehlnnmllkjjihhgggeed '
        'aaabcccccccdccdcbccccbcc',
  ],
  'KRACH/krach_triplet': [
    '-2.0 -24.0 1 13.8 1.0 .fs aabcdfjllkiihfeccdeddcbb '
        'abbddeeeedbbaabcdeeeedcb',
    '-2.0 -17.3 1 13.0 1.0 .s babbcdefffeecbbaaaabbbbb '
        'baabbabcccccbabbaabcdccc',
    '-2.0 -16.7 1 12.9 1.0 .fds aabdhmomifddccdeegggfecb '
        'abcefgihgecbaacdehhhgecb',
  ],
  'KRACH/krach_high': [
    '-2.0 - 1 11.3 0.0 .s baaabhjjkgdddbccbcbbcbab',
    '-2.0 -16.5 0 12.9 0.0 .s aabbbdgiiijiggfeddcccccb',
    '-2.0 -17.0 0 13.0 0.0 .s aabcgjjjihfeddddccccbbcb',
  ],
  'KRACH/krach_roll': [
    '-2.0 -16.4 0 13.0 1.0 .s dbabcdgknpqpqnkihhhgggfe '
        'cbaabcdefggffeccccccdedd',
    '-2.0 - 0 7.5 1.0 .s cbaaadhpvvutsppnkihhgffe '
        'dcbbbcbacdcdcbcccbbdeddd',
    '-2.0 -18.2 0 12.9 1.0 .s cbabcdglpqqqqpnmkigfffed '
        'ccbcdefgghhgfffgfcbaabcd',
  ],
  'Frenchcore/french_bounce': [
    '-2.0 -24.0 1 11.1 0.0 .d aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.0 -24.0 1 11.3 0.0 .d aaaaaaaaaaaaaaaaaaabaaaa',
    '-4.5 - 1 11.7 0.0 .d aaaaaaaaaaaaaaaabaaaaaaa',
  ],
  'Frenchcore/french_roll': [
    '-2.0 -24.0 1 10.9 0.0 . aaaaaaaaaaaaaaaaaaabaaaa',
    '-2.0 -24.0 1 10.8 0.0 . babbabbaaaaaaaaaaaaaaaaa',
    '-2.7 - 0 11.7 0.0 . bbabbbbbbbbbabbaabaabaaa',
  ],
  'Frenchcore/french_growl': [
    '-2.0 -24.0 1 10.6 0.0 .d bbbbbbaaaaaaaaabbbbbbbbb',
    '-2.0 -24.0 1 11.3 0.0 .d aaaaaaaaaaaaaaaaaaaaaaaa',
    '-2.2 - 1 11.7 0.0 .d baaaaaaaaaaaabbbaaaaaaab',
  ],
  'Zaagphoric/style': [
    '-2.0 -24.0 0 11.8 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.5 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 12.1 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Hard/style': [
    '-2.0 -24.0 0 12.3 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.9 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.6 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Raw uptempo/style': [
    '-2.0 -24.0 0 12.7 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.3 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 13.2 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Long zaag/style': [
    '-2.0 -24.0 0 12.5 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.1 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.9 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'High zaag/style': [
    '-3.6 - 0 11.6 0.0 .s ccdeeeeeeddcccbbaaaaabbb',
    '-9.0 - 0 11.5 0.0 .s ccdddeeeedccbcbbaaaaabbb',
    '-2.0 -24.0 0 11.5 0.0 .s ccdddeeeedccbbbbaaaaabbb',
  ],
  'Frenchcore/style': [
    '-2.0 -24.0 0 11.8 0.0 . baabbabbbbbbbbbbababbabb',
    '-2.0 -24.0 0 11.5 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 12.1 0.0 . baabbabbbbbbbbbbababbabb',
  ],
  'Rawstyle/style': [
    '-2.0 -24.0 0 12.5 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.1 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.9 0.0 . bbabbabbbbbbbbbbbbbbbabb',
  ],
  'Euphoric hardstyle/style': [
    '-2.0 -24.0 0 11.5 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.2 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 11.7 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Hardtekk/style': [
    '-9.0 - 1 9.6 0.0 .fw cbcbcccbbabbbbbbbccbaabb',
    '-9.0 - 1 6.6 0.0 .w cccccccbbabbbbbbbccaaabb',
    '-7.3 - 1 11.6 0.0 .fw cbcbccbcbabbbcbbbccbaabb',
  ],
  'Tekk bounce/style': [
    '-9.0 - 1 6.6 0.0 .w cccccccbbabbbbbbbccaaabb',
    '-9.0 - 1 9.6 0.0 .fw cbcbcccbbabbbbbbbccbaabb',
    '-7.3 - 1 11.6 0.0 .fw cbcbccbcbabbbcbbbccbaabb',
  ],
  'Oldschool hardcore/style': [
    '-2.0 -24.0 0 11.1 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 11.0 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 11.3 0.0 . baabbabbbbbbbbbbabbbbabb',
  ],
  'Switch-up/style': [
    '-2.0 -24.0 0 11.9 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.5 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.2 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Slowtempo/style': [
    '-2.0 -24.0 0 12.0 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.7 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.3 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Zaagahton/style': [
    '-2.0 -24.0 0 12.1 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.7 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.4 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Zaag bounce/style': [
    '-2.0 -24.0 0 11.8 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.5 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.1 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Latin zaag/style': [
    '-2.0 -24.0 0 12.0 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.6 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.4 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Downtempo/style': [
    '-2.0 -24.0 0 11.4 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.2 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 11.6 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Sped up/style': [
    '-2.0 -24.0 0 11.6 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 11.4 0.0 . baabbabbbbbbbbbbabbbbabb',
    '-2.0 -24.0 0 11.8 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
  'Happy hardcore/style': [
    '-2.0 -24.0 0 11.8 0.0 . baabbabbbbbbbbbbababbabb',
    '-2.0 -24.0 0 11.5 0.0 . baabbabbbbbbbbbbababbabb',
    '-2.0 -24.0 0 12.0 0.0 . baabbabbbbbbbbbbababbabb',
  ],
  'Drops only/style': [
    '-2.0 -24.0 0 12.0 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 11.7 0.0 . baabbabbbbbbbbbbbbbbbabb',
    '-2.0 -24.0 0 12.4 0.0 . baabbabbbbbbbbbbbbbbbabb',
  ],
};

/// The same for the driven kicks of KRACH ([BeatStrike.driven]).
const _driven = <String, List<String>>{
  'KRACH/krach_wall': [
    '-2.0 -17.8 0 12.9 1.0 . bbbaaaaabcccccbcbbcbbbbb '
        'dddccaaabccbbbbbbcdccddd',
    '-2.0 -18.4 0 12.9 1.0 . cccbbaaabccbbbbcccccccbb '
        'eeddcbaabccbbbbcccdddddd',
    '-2.0 -17.3 0 13.0 1.0 . aaabbaabbccccccccbbbbbaa '
        'cccdcbaabbcbbbbccccccccc',
  ],
  'KRACH/krach_dark': [
    '-2.0 -23.9 0 12.3 1.0 .s edbaemwwutrjgeeefffffffe '
        'baacdcddccbbbbbbbbcbbbba',
    '-2.0 -23.9 0 12.8 1.0 .s edbaenwwutqkgedeffgfffff '
        'baacdcccbbbaababbbbbbbbb',
    '-2.0 -23.9 0 12.6 0.0 .s edbaemwvutqjfddeeeffeffe',
  ],
  'KRACH/krach_tone': [
    '-2.0 -15.7 0 13.0 0.0 .s baaabceefhgfffeeddddcccb',
    '-2.0 -16.8 0 12.9 0.0 .s bbaabcdeeggffeeeddcccbbb',
    '-2.0 -16.8 0 12.9 0.0 .s baaabceffggfeeeedddcccbb',
  ],
  'KRACH/krach_twin': [
    '-2.0 -24.0 0 13.6 0.0 .s cdccccccbbbaaaababbabbbc',
    '-2.0 -24.0 0 13.7 0.0 . cdcbbbcbbbaaaabbabaabbbb',
    '-2.0 -24.0 0 13.6 0.0 .s cdccccccbbbbbaaaaaaabbcc',
  ],
  'KRACH/krach_bark': [
    '-2.0 - 0 11.3 1.0 .s dfecbddddddcddcbbbaabbcc '
        'bccbabbbbbbbcdcbccbbbbbb',
    '-2.0 - 0 10.1 1.0 .s dfgffghggfedcbbabaabcccb '
        'bcefeeeeedddcbbbcbbcccba',
    '-2.0 - 0 11.4 0.0 .s dfeccdeffeddcccbbaabcccc',
  ],
  'KRACH/krach_triplet': [
    '-2.0 -14.7 0 12.9 0.0 . cbbbaaaaaaabbbcccdcdcccc',
    '-2.0 -15.4 0 12.9 0.0 . ccbbbbbaababbbbbbbbccccc',
    '-2.0 -14.9 0 12.9 1.0 .s ccbbbabbaaabcddddedddddc '
        'cbabbabbaaabbbbccdcddddd',
  ],
  'KRACH/krach_high': [
    '-2.0 -21.2 0 12.9 0.0 .s baaaacdegggfedddddddddcc',
    '-2.0 -24.0 0 14.0 0.0 .s caaaaccdfffeddeedddddddc',
    '-2.0 -24.0 0 13.6 1.0 .s baaaabbbdddeeddddddddccc '
        'dcddcbaaaaacdddddddddddc',
  ],
  'KRACH/krach_roll': [
    '-2.0 - 0 11.4 1.0 .s behiijklnoonlkkigfeeccba '
        'bbccccccccdddeededdcbbba',
    '-2.0 - 0 11.7 1.0 .s bdghhijlnoonllkigfeeccba '
        'abbbbcccccdddeeeedddcbba',
    '-2.0 - 0 11.1 1.0 .s beghijjkmnnmkkjhgfeedcba '
        'aabbbcbbbbcccdddddcccbba',
  ],
};
