// Simple tuning: a handful of plain questions that set the real options
// (see ZaagOptions), for people who have never made music. Each question
// always shows an answer, also for settings made in the advanced tab.

import 'dart:math' as math;

import 'zaag_flavor.dart';
import 'zaag_high.dart' show HighZaag;
import 'zaag_long_kick.dart';
import 'zaag_melody.dart';
import 'zaag_render.dart';
import 'zaag_thinker.dart' show SongShape;

/// One answer: its name, its picture (assets/icons3d), what it does in plain
/// words, and the options it sets. [base]: the options of the style picked,
/// as it comes.
class SimpleChoice {
  final String label;
  final String icon;
  final String help;
  final void Function(ZaagOptions o, ZaagOptions base) apply;

  /// Why it can do nothing with these settings (null: it can).
  final String? Function(ZaagOptions o, ZaagOptions base)? whyNot;
  const SimpleChoice(
    this.label,
    this.icon,
    this.help,
    this.apply, {
    this.whyNot,
  });

  bool works(ZaagOptions o, ZaagOptions base) => whyNot?.call(o, base) == null;
}

/// One question and which of its answers the options are now.
class SimpleQuestion {
  final String id;
  final String title;

  /// Its 3D icon (assets/icons3d).
  final String icon;
  final List<SimpleChoice> choices;
  final int Function(ZaagOptions o, ZaagOptions base) selected;

  /// How likely "Surprise me" picks each answer (0: never).
  final List<double> dice;

  /// Shown only with "More to play with".
  final bool more;

  /// Whether "Hear it" plays every answer the same: only the edit has it.
  final bool Function(ZaagOptions o)? songOnly;

  /// The answers of a question that has others in every style, Auto first,
  /// or none: then it is not asked. ([choices] and [dice] are empty.)
  final List<SimpleChoice> Function(ZaagOptions o)? byStyle;

  /// Its title where the answers of a style need another one (null: [title]).
  final String? Function(ZaagOptions o)? retitled;
  const SimpleQuestion(
    this.id,
    this.title,
    this.icon,
    this.choices,
    this.selected,
    this.dice, {
    this.more = false,
    this.songOnly,
    this.byStyle,
    this.retitled,
  });

  String titleOf(ZaagOptions o) => retitled?.call(o) ?? title;

  List<SimpleChoice> choicesOf(ZaagOptions o) => byStyle?.call(o) ?? choices;

  /// (Auto is the likeliest: only that goes on to another one with every
  /// Zaagify.)
  List<double> diceOf(ZaagOptions o) => byStyle == null
      ? dice
      : [for (final (i, _) in choicesOf(o).indexed) i == 0 ? 3 : 1];

  /// Whether it is asked with these settings.
  bool asked(ZaagOptions o) => choicesOf(o).isNotEmpty;
}

/// The pictures of the kicks a style can have, by [FlavorChoice.id].
const _kickIcons = {
  kAutoFlavor: 'sparkles',
  'terror_drive': 'flame',
  'terror_sub_roll': 'subwoofer',
  'terror_screech': 'saw',
  'terror_pulse': 'heart',
  'terror_gate': 'hammer',
  'terror_fall': 'drop',
  'uptempo_beep': 'megaphone',
  'uptempo_drop': 'drop',
  'uptempo_crunch': 'rocket',
  'uptempo_buzz': 'bolt',
  'uptempo_step': 'pads',
  'uptempo_rumble': 'subwoofer',
  'hardstyle_gated_tok': 'hammer',
  'hardstyle_falling_punch': 'bomb',
  'hardstyle_offbeat_bass': 'vinyl',
  'hardstyle_square_fall': 'chip',
  'hardstyle_one_note_tok': 'note',
  'hardstyle_double_strike': 'drum',
  'hardstyle_half_beat_buzz': 'bolt',
  'mixup_story': 'chip',
  'mixup_round_first': 'planet',
  'mixup_two_faces': 'swap',
  'mixup_growl': 'flame',
  'mixup_all': 'layers',
  'mixup_clean_start': 'sun',
  'industrial_anvil': 'anvil',
  'industrial_press': 'press',
  'industrial_pipe': 'pipe',
  'industrial_chain': 'chain',
  'industrial_rust': 'nut',
  'industrial_slam': 'door',
  'industrial_grind': 'grindstone',
  'krach_wall_first': 'wall',
  'krach_dark_up': 'steps',
  'krach_rolling': 'drum',
  'krach_shuffle': 'swap',
  'krach_long': 'longbar',
  'krach_all': 'layers',
};

/// For one that has no picture of its own yet.
const _spareIcons = [
  'drum',
  'speaker',
  'wave',
  'spring',
  'gem',
  'target',
  'gear',
  'star',
  'crown',
  'equalizer',
  'moon',
  'sun',
];

/// A picture for each of [list], never the same one twice.
List<String> kickIcons(List<FlavorChoice> list) {
  final used = {for (final c in list) ?_kickIcons[c.id]};
  final spare = _spareIcons.where((i) => !used.contains(i)).iterator;
  return [
    for (final c in list)
      _kickIcons[c.id] ?? (spare.moveNext() ? spare.current : 'drum'),
  ];
}

/// What the style's kick can be (empty: it has one only).
List<FlavorChoice> _kicksOf(ZaagOptions o) =>
    o.ownKickOf(o)?.choices ?? const [];

void _tempo(ZaagOptions o, ZaagOptions base, double factor) {
  o.feel = base.feel == TempoFeel.keep ? TempoFeel.auto : base.feel;
  if (factor == 1) {
    o
      ..targetBpm = base.targetBpm
      ..minBpm = base.minBpm
      ..maxBpm = base.maxBpm;
    return;
  }
  final bpm = (base.targetBpm * factor / 5).round() * 5.0;
  o.setKickTempo(bpm.clamp(90.0, 240.0));
  // (A style that speeds the song up as far as it can take needs the room it
  // has: within 6 % many a song could not speed up at all.)
  if (o.feel == TempoFeel.faster) {
    final f = o.targetBpm / base.targetBpm;
    o
      ..minBpm = base.minBpm * math.min(1, f)
      ..maxBpm = base.maxBpm * f;
  }
}

int _speedOf(ZaagOptions o, ZaagOptions base) {
  if (o.feel == TempoFeel.keep) return 3;
  final d = o.targetBpm - base.targetBpm;
  return d < -1
      ? 0
      : d > 1
      ? 2
      : 1;
}

/// How busy the kicks are. The answer a style comes with is the style's own
/// fills, stops and surprises. The Latin chops program is its own rhythm:
/// only its variation changes.
void _wild(
  ZaagOptions o,
  ZaagOptions base,
  Variation v,
  Fills f,
  Pauses p,
  Randomize r,
) {
  o.variation = v;
  if (v == base.variation) {
    o
      ..fills = base.fills
      ..pauses = base.pauses
      ..randomize = base.randomize;
    return;
  }
  o.randomize = r;
  if (o.fills == Fills.phrase) return;
  o
    ..fills = f
    ..pauses = p;
}

int _voiceOf(double db) => db < 2
    ? 0
    : db < 5.5
    ? 1
    : 2;

/// (As with [_wild]: the answer a style comes with is its own level.)
void _voice(ZaagOptions o, ZaagOptions base, double db) =>
    o.vocalDb = _voiceOf(db) == _voiceOf(base.vocalDb) ? base.vocalDb : db;

/// A remix made of long kicks, whatever else is picked.
bool _longRemix(ZaagOptions o) =>
    o.melody == KickMelody.remix && o.remixFlavor.longBars != null;

/// Whether the rhythms of the style are made of long kicks.
bool _longStyle(ZaagOptions o) => o.ownKickOf(o)?.longHolds ?? false;

/// Why "Sometimes" can't thin out the long kicks (null: it can).
String? _allLong(ZaagOptions o) {
  final now = ZaagOptions.fromJson(o.toJson())..highZaag = HighZaag.some;
  if (AutoLong.of(now) != AutoLong.drops) return null;
  return o.melody == KickMelody.low || _longRemix(o)
      ? 'This tune is made of long kicks.'
      : 'This style is made of long kicks.';
}

bool _always(ZaagOptions _) => true;

final simpleQuestions = <SimpleQuestion>[
  SimpleQuestion(
    'kick',
    'Which kick?',
    'drum',
    const [],
    // (One of another style counts for nothing: that is Auto.)
    (o, _) => math.max(0, _kicksOf(o).indexWhere((c) => c.id == o.kickFlavor)),
    const [],
    // (A style that changes its kick all the time has orders to pick from.)
    retitled: (o) => o.ownKickOf(o)?.plans.isEmpty ?? true
        ? null
        : 'Which kicks, in what order?',
    byStyle: (o) {
      final list = _kicksOf(o), icons = kickIcons(list);
      return [
        for (final (i, c) in list.indexed)
          SimpleChoice(
            c.label,
            icons[i],
            c.help,
            (o, _) => o.kickFlavor = c.id,
          ),
      ];
    },
  ),
  SimpleQuestion(
    'tune',
    'What tune do the kicks play?',
    'note',
    [
      for (final (m, icon) in const [
        (KickMelody.song, 'headphones'),
        (KickMelody.own, 'star'),
        (KickMelody.low, 'subwoofer'),
        (KickMelody.remix, 'vinyl'),
      ])
        SimpleChoice(m.label, icon, m.help, (o, _) => o.melody = m),
    ],
    (o, _) => o.melody.index,
    const [2, 3, 2, 0],
    songOnly: _always,
  ),
  SimpleQuestion(
    'power',
    'How loud are the kicks?',
    'megaphone',
    [
      for (final (p, icon) in const [
        (KickPower.soft, 'cloud'),
        (KickPower.balanced, 'smile'),
        (KickPower.front, 'speaker'),
        (KickPower.max, 'bomb'),
      ])
        SimpleChoice(p.label, icon, p.help, (o, _) => o.power = p),
    ],
    (o, _) => o.power.index,
    const [0, 2, 3, 2],
  ),
  SimpleQuestion(
    'speed',
    'How fast?',
    'gauge',
    [
      SimpleChoice(
        'Slower',
        'moon',
        'Slower and heavier than the style normally is.',
        (o, b) => _tempo(o, b, 0.87),
        // (The slowest kick tempo there is.)
        whyNot: (_, b) => b.targetBpm > 92
            ? null
            : 'This style is already as slow as kicks go.',
      ),
      SimpleChoice(
        'Just right',
        'check',
        'The speed this style is made for.',
        (o, b) => _tempo(o, b, 1),
      ),
      SimpleChoice(
        'Faster',
        'rocket',
        'Faster than the style normally is.',
        (o, b) => _tempo(o, b, 1.13),
        whyNot: (_, b) => b.targetBpm < 238
            ? null
            : 'This style is already as fast as kicks go.',
      ),
      SimpleChoice(
        'Like the song',
        'note',
        'The song keeps its own speed and the kicks follow it.',
        (o, _) => o.feel = TempoFeel.keep,
      ),
    ],
    _speedOf,
    const [1, 5, 1, 1],
  ),
  SimpleQuestion(
    'crazy',
    'How crazy?',
    'dice',
    [
      SimpleChoice(
        'Chill',
        'sun',
        'A steady beat with few surprises.',
        (o, b) => _wild(
          o,
          b,
          Variation.subtle,
          Fills.off,
          Pauses.some,
          Randomize.some,
        ),
      ),
      SimpleChoice(
        'Fun',
        'smile',
        'Rolls, little stops and rhythm changes here and there.',
        (o, b) => _wild(
          o,
          b,
          Variation.lively,
          Fills.some,
          Pauses.some,
          Randomize.some,
        ),
      ),
      SimpleChoice(
        'Crazy',
        'skull',
        'Something new all the time: lots of rolls, stops and switches.',
        (o, b) => _wild(
          o,
          b,
          Variation.wild,
          Fills.lots,
          Pauses.lots,
          Randomize.lots,
        ),
      ),
    ],
    (o, _) => o.variation.index,
    const [1, 3, 2],
    songOnly: (o) => o.fills == Fills.phrase,
  ),
  SimpleQuestion(
    'long',
    'Long zaag kicks?',
    'saw',
    [
      SimpleChoice(
        'No',
        'drum',
        'Only short kicks.',
        (o, _) => o.longKicks = LongKicks.off,
        whyNot: (o, _) => _longRemix(o)
            ? 'This tune is made of long kicks.'
            : _longStyle(o)
            ? 'This style always keeps its own long kicks.'
            : null,
      ),
      SimpleChoice(
        'Sometimes',
        'swap',
        'The app picks which versions and drops get them.',
        (o, _) {
          o.longKicks = LongKicks.auto;
          // (A lot of high notes means every drop, but in a switch-up. The
          // service gives them back with the next style.)
          if (AutoLong.of(o) == AutoLong.drops &&
              o.highNotes.everyDrop &&
              !o.switchUp) {
            o.highZaag = HighZaag.some;
          }
        },
        whyNot: (o, _) => _allLong(o),
      ),
      SimpleChoice(
        'Every drop',
        'saw',
        'Kicks that hold one long, high note in every drop.',
        (o, _) {
          o.longKicks = LongKicks.always;
          if (o.highZaag == HighZaag.some) o.highZaag = HighZaag.auto;
        },
      ),
    ],
    // (What the drops get, whatever puts them there.)
    (o, _) => switch (o.longKicks) {
      _ when _longRemix(o) => 2,
      LongKicks.off => _longStyle(o) ? 1 : 0,
      LongKicks.auto => AutoLong.of(o) == AutoLong.drops ? 2 : 1,
      LongKicks.always => 2,
    },
    // (A surprise leaves the high notes as they are.)
    const [1, 0, 5],
  ),
  SimpleQuestion(
    'tone',
    'What do the kicks sound like?',
    'knob',
    [
      SimpleChoice(
        'Sharp',
        'bolt',
        'The full kick, with all its bite.',
        (o, _) => o.tone = KickTone.open,
      ),
      SimpleChoice(
        'Dark',
        'planet',
        'Less fizz, more weight.',
        (o, _) => o.tone = KickTone.dark,
      ),
      SimpleChoice(
        'Next door',
        'home',
        'Muffled, like a party behind a wall.',
        (o, _) => o.tone = KickTone.muffled,
      ),
    ],
    (o, _) => o.tone.index,
    const [6, 2, 0],
  ),
  SimpleQuestion(
    'voice',
    'How loud is the singing?',
    'mic',
    [
      SimpleChoice(
        'Quiet',
        'speech',
        'The voice stays as it is in the song.',
        (o, b) => _voice(o, b, 0),
      ),
      SimpleChoice(
        'Normal',
        'mic',
        'The voice comes forward a little, so you can follow it.',
        (o, b) => _voice(o, b, 4),
      ),
      SimpleChoice(
        'Loud',
        'megaphone',
        'The voice is right up front.',
        (o, b) => _voice(o, b, 7),
      ),
    ],
    (o, _) => _voiceOf(o.vocalDb),
    const [0, 4, 1],
  ),
  SimpleQuestion(
    'voicepump',
    'Should the singing pump?',
    'wave',
    [
      SimpleChoice(
        'No',
        'stop',
        'The singing stays steady.',
        (o, _) => o.vocalPump = VocalPump.off,
      ),
      SimpleChoice(
        'A little',
        'wave',
        'It goes up and down with the beat.',
        (o, _) => o.vocalPump = VocalPump.light,
      ),
      SimpleChoice(
        'A lot',
        'bolt',
        'It jumps with every kick.',
        (o, _) => o.vocalPump = VocalPump.strong,
      ),
    ],
    (o, _) => o.vocalPump.index,
    const [6, 1, 0],
  ),
  SimpleQuestion(
    'shape',
    'How does the song go?',
    'swap',
    [
      SimpleChoice(
        'Like the song',
        'forward',
        'Drops, builds and breaks where the song has them.',
        (o, _) => o.shape = SongShape.song,
      ),
      SimpleChoice(
        'Remixed',
        'swap',
        'The best parts in a new order, another one every time.',
        (o, _) => o.shape = SongShape.remix,
      ),
    ],
    (o, _) => remixes(o) ? 1 : 0,
    const [3, 2],
    songOnly: _always,
  ),
  SimpleQuestion(
    'melodies',
    'Add new melodies?',
    'keyboard',
    [
      SimpleChoice(
        'No',
        'stop',
        'Just your song and the kicks.',
        (o, _) => o.remixParts = false,
      ),
      SimpleChoice(
        'Yes!',
        'sparkles',
        'New synth tunes that fit the song, and chops of its own voice.',
        (o, _) => o.remixParts = true,
      ),
    ],
    (o, _) => o.remixParts ? 1 : 0,
    const [2, 3],
    songOnly: _always,
  ),
  SimpleQuestion(
    'where',
    'Where do the kicks play?',
    'target',
    [
      SimpleChoice(
        'Only the drops',
        'target',
        'Just the biggest moments.',
        (o, _) => o.amount = KickAmount.drops,
      ),
      SimpleChoice(
        'All loud parts',
        'speaker',
        'The drops and the other loud parts.',
        (o, _) => o.amount = KickAmount.auto,
      ),
      SimpleChoice(
        'Everywhere',
        'surround',
        'Kicks through most of the song.',
        (o, _) => o.amount = KickAmount.whole,
      ),
    ],
    (o, _) => o.amount.index,
    const [1, 4, 2],
    more: true,
    songOnly: _always,
  ),
  SimpleQuestion(
    'drums',
    'Extra drums?',
    'maracas',
    [
      SimpleChoice(
        'No',
        'stop',
        'Only kicks.',
        (o, _) => o.perc = Percussion.off,
      ),
      SimpleChoice(
        'Yes!',
        'maracas',
        'Claps, hats or other sounds that fit the style.',
        (o, b) => o.perc = b.perc == Percussion.off ? Percussion.style : b.perc,
      ),
    ],
    (o, _) => o.perc == Percussion.off ? 0 : 1,
    const [1, 6],
    more: true,
  ),
  SimpleQuestion(
    'end',
    'How does it end?',
    'warning',
    [
      for (final (e, label, icon, help) in const [
        (Ending.natural, 'Normal', 'play', 'The song just plays out.'),
        (Ending.fade, 'Fade away', 'cloud', 'It gets quieter and quieter.'),
        (
          Ending.lastKick,
          'One big kick',
          'hammer',
          'The music stops and one last kick rings.',
        ),
        (
          Ending.tapeStop,
          'Power cut',
          'power',
          'Everything slows down until it stands still.',
        ),
      ])
        SimpleChoice(label, icon, help, (o, _) => o.ending = e),
    ],
    (o, _) => o.ending.index,
    const [3, 1, 2, 1],
    more: true,
    songOnly: _always,
  ),
  SimpleQuestion(
    'dj',
    'Made for DJs?',
    'vinyl',
    [
      SimpleChoice(
        'No',
        'headphones',
        'Made for listening.',
        (o, _) => o.djMode = false,
      ),
      SimpleChoice(
        'Yes!',
        'vinyl',
        'Tidy 8-bar parts, with kicks at the start and end to mix with.',
        (o, _) => o.djMode = true,
      ),
    ],
    (o, _) => o.djMode ? 1 : 0,
    const [1, 0],
    more: true,
    songOnly: _always,
  ),
];

/// The question called [id].
SimpleQuestion simpleQuestion(String id) =>
    simpleQuestions.firstWhere((q) => q.id == id);

/// A whole set of answers with one press.
class SimpleMood {
  final String label;
  final String icon;
  final String help;

  /// The answers, by question (see [SimpleQuestion.id]); the others stay.
  final Map<String, int> answers;
  const SimpleMood(this.label, this.icon, this.help, this.answers);

  void apply(ZaagOptions o, ZaagOptions base) {
    for (final e in _working(o, base)) {
      simpleQuestion(e.key).choices[e.value].apply(o, base);
    }
  }

  /// Whether the options are this mood's now.
  bool on(ZaagOptions o, ZaagOptions base) => _working(
    o,
    base,
  ).every((e) => simpleQuestion(e.key).selected(o, base) == e.value);

  /// (An answer that can do nothing: the style's own speed, or the long
  /// kicks the tune or style is made of.)
  Iterable<MapEntry<String, int>> _working(ZaagOptions o, ZaagOptions base) => [
    for (final e in answers.entries)
      simpleQuestion(e.key).choices[e.value].works(o, base)
          ? e
          : MapEntry(
              e.key,
              // (No long kicks but the style's own: as it comes.)
              e.key == 'long' &&
                      !(e.value == 0 && _longStyle(o) && _allLong(o) == null)
                  ? 2
                  : 1,
            ),
  ];
}

const simpleMoods = <SimpleMood>[
  SimpleMood('Sweet', 'heart', 'Soft kicks, lots of singing.', {
    'power': 0,
    'speed': 1,
    'crazy': 0,
    'long': 1,
    'tone': 1,
    'voice': 2,
    'melodies': 1,
  }),
  SimpleMood('Party', 'smile', 'A bit of everything. Always works.', {
    'power': 1,
    'speed': 1,
    'crazy': 1,
    'long': 2,
    'tone': 0,
    'voice': 1,
    'melodies': 0,
  }),
  SimpleMood('Rave', 'rocket', 'Faster and louder, with new melodies.', {
    'power': 2,
    'speed': 2,
    'crazy': 1,
    'long': 2,
    'tone': 0,
    'voice': 1,
    'melodies': 1,
  }),
  SimpleMood('Monster', 'skull', 'Full power, and never the same twice.', {
    'power': 3,
    'speed': 1,
    'crazy': 2,
    'long': 2,
    'tone': 0,
    'voice': 0,
    'melodies': 0,
  }),
  SimpleMood('Late night', 'moon', 'Slow, dark and heavy.', {
    'power': 2,
    'speed': 0,
    'crazy': 0,
    'long': 2,
    'tone': 1,
    'voice': 1,
    'melodies': 0,
  }),
  SimpleMood('Next door', 'home', 'A party behind the wall.', {
    'power': 1,
    'speed': 1,
    'crazy': 0,
    'long': 0,
    'tone': 2,
    'voice': 0,
    'melodies': 0,
  }),
];

/// How wild the settings are, 0 to 1: what the party meter shows.
double partyLevel(ZaagOptions o, ZaagOptions base) {
  double at(String id, List<double> v) =>
      v[simpleQuestion(id).selected(o, base)];
  final x =
      at('power', const [0, 0.35, 0.7, 1]) * 0.3 +
      at('crazy', const [0, 0.5, 1]) * 0.25 +
      at('long', const [0, 0.5, 1]) * 0.15 +
      at('speed', const [0, 0.5, 1, 0.4]) * 0.15 +
      at('tone', const [1, 0.5, 0]) * 0.1 +
      at('melodies', const [0, 1]) * 0.05;
  return x.clamp(0.0, 1.0);
}

/// The meter's word and picture at [level].
(String, String) partyWords(double level) => switch (level) {
  < 0.2 => ('Sleepy', 'moon'),
  < 0.42 => ('Chilled', 'sun'),
  < 0.64 => ('Party!', 'smile'),
  < 0.84 => ('On fire!', 'flame'),
  _ => ('Monster!!', 'skull'),
};

/// "Surprise me": a random answer to every question. Never the same set as
/// before. [more]: the "More to play with" questions too (off while they are
/// hidden: nobody would see what changed).
void surpriseMe(
  ZaagOptions o,
  ZaagOptions base,
  math.Random random, {
  bool more = true,
}) {
  int draw(List<double> w) {
    var x = random.nextDouble() * w.fold(0.0, (a, b) => a + b);
    for (var i = 0; i < w.length; i++) {
      x -= w[i];
      if (x < 0) return i;
    }
    return w.lastIndexWhere((v) => v > 0);
  }

  List<int> now() => [for (final q in simpleQuestions) q.selected(o, base)];
  final before = now();
  for (var tries = 0; tries < 20; tries++) {
    for (final q in simpleQuestions) {
      // (Made for DJs is a need, not a taste: it stays.)
      if (q.id == 'dj' || q.more && !more || !q.asked(o)) continue;
      final c = q.choicesOf(o)[draw(q.diceOf(o))];
      if (c.works(o, base)) c.apply(o, base);
    }
    final after = now();
    if ([
      for (var i = 0; i < after.length; i++) after[i] != before[i],
    ].contains(true)) {
      return;
    }
  }
}
