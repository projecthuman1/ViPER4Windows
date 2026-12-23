// Simple tuning: a handful of plain questions that set the real options
// (see ZaagOptions), for people who have never made music. Each question
// always shows an answer, also for settings made in the advanced tab.

import 'dart:math' as math;

import 'zaag_high.dart' show HighZaag;
import 'zaag_long_kick.dart';
import 'zaag_melody.dart';
import 'zaag_render.dart';

/// One answer: its name, what it does in plain words, and the options it
/// sets. [base]: the options of the style picked, as it comes.
class SimpleChoice {
  final String label;
  final String help;
  final void Function(ZaagOptions o, ZaagOptions base) apply;

  /// Whether it can do anything on a style (null: always).
  final bool Function(ZaagOptions base)? works;
  const SimpleChoice(this.label, this.help, this.apply, {this.works});
}

/// One question and which of its answers the options are now.
class SimpleQuestion {
  final String title;

  /// Its 3D icon (assets/icons3d).
  final String icon;
  final List<SimpleChoice> choices;
  final int Function(ZaagOptions o, ZaagOptions base) selected;

  /// How likely "Surprise me" picks each answer (0: never).
  final List<double> dice;
  const SimpleQuestion(
    this.title,
    this.icon,
    this.choices,
    this.selected,
    this.dice,
  );
}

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

/// How busy the kicks are. The Latin chops program is its own rhythm: only
/// its variation changes.
void _wild(ZaagOptions o, Variation v, Fills f, Pauses p, Randomize r) {
  o
    ..variation = v
    ..randomize = r;
  if (o.fills == Fills.phrase) return;
  o
    ..fills = f
    ..pauses = p;
}

final simpleQuestions = <SimpleQuestion>[
  SimpleQuestion(
    'How loud are the kicks?',
    'megaphone',
    [
      for (final p in KickPower.values)
        SimpleChoice(p.label, p.help, (o, _) => o.power = p),
    ],
    (o, _) => o.power.index,
    const [0, 2, 3, 2],
  ),
  SimpleQuestion(
    'How fast?',
    'gauge',
    [
      SimpleChoice(
        'Slower',
        'Slower and heavier than the style normally is.',
        (o, b) => _tempo(o, b, 0.87),
        // (The slowest kick tempo there is.)
        works: (b) => b.targetBpm > 92,
      ),
      SimpleChoice(
        'Just right',
        'The speed this style is made for.',
        (o, b) => _tempo(o, b, 1),
      ),
      SimpleChoice(
        'Faster',
        'Faster than the style normally is.',
        (o, b) => _tempo(o, b, 1.13),
        works: (b) => b.targetBpm < 238,
      ),
      SimpleChoice(
        'Same as the song',
        'The song keeps its own speed and the kicks follow it.',
        (o, _) => o.feel = TempoFeel.keep,
      ),
    ],
    _speedOf,
    const [1, 5, 1, 1],
  ),
  SimpleQuestion(
    'How crazy?',
    'dice',
    [
      SimpleChoice(
        'Chill',
        'A steady beat with few surprises.',
        (o, _) =>
            _wild(o, Variation.subtle, Fills.off, Pauses.some, Randomize.some),
      ),
      SimpleChoice(
        'Fun',
        'Rolls, little stops and rhythm changes here and there.',
        (o, _) =>
            _wild(o, Variation.lively, Fills.some, Pauses.some, Randomize.some),
      ),
      SimpleChoice(
        'Crazy',
        'Something new all the time: lots of rolls, stops and switches.',
        (o, _) =>
            _wild(o, Variation.wild, Fills.lots, Pauses.lots, Randomize.lots),
      ),
    ],
    (o, _) => o.variation.index,
    const [1, 3, 2],
  ),
  SimpleQuestion(
    'Long zaag kicks?',
    'saw',
    [
      SimpleChoice(
        'No',
        'Only short kicks.',
        (o, _) => o.longKicks = LongKicks.off,
      ),
      SimpleChoice(
        'Sometimes',
        'The app picks which versions and drops get them.',
        (o, _) {
          o.longKicks = LongKicks.auto;
          if (o.highZaag == HighZaag.lots) o.highZaag = HighZaag.some;
        },
      ),
      SimpleChoice(
        'Every drop',
        'Kicks that hold one long, high note in every drop.',
        (o, _) {
          o.longKicks = LongKicks.always;
          if (o.highZaag == HighZaag.some) o.highZaag = HighZaag.lots;
        },
      ),
    ],
    (o, _) => switch (o.longKicks) {
      LongKicks.off => 0,
      // (With a lot of high notes they are in every drop.)
      LongKicks.auto =>
        o.highZaag == HighZaag.lots && o.tone != KickTone.muffled ? 2 : 1,
      LongKicks.always => 2,
    },
    // (A surprise leaves the high notes as they are.)
    const [1, 0, 5],
  ),
  SimpleQuestion(
    'What do the kicks sound like?',
    'knob',
    [
      SimpleChoice(
        'Sharp',
        'The full kick, with all its bite.',
        (o, _) => o.tone = KickTone.open,
      ),
      SimpleChoice(
        'Dark',
        'Less fizz, more weight.',
        (o, _) => o.tone = KickTone.dark,
      ),
      SimpleChoice(
        'Next door',
        'Muffled, like a party behind a wall.',
        (o, _) => o.tone = KickTone.muffled,
      ),
    ],
    (o, _) => o.tone.index,
    const [6, 2, 0],
  ),
  SimpleQuestion(
    'How loud is the singing?',
    'mic',
    [
      SimpleChoice(
        'Quiet',
        'The voice stays as it is in the song.',
        (o, _) => o.vocalDb = 0,
      ),
      SimpleChoice(
        'Normal',
        'The voice comes forward a little, so you can follow it.',
        (o, _) => o.vocalDb = 4,
      ),
      SimpleChoice(
        'Loud',
        'The voice is right up front.',
        (o, _) => o.vocalDb = 7,
      ),
    ],
    (o, _) => o.vocalDb < 2
        ? 0
        : o.vocalDb < 5.5
        ? 1
        : 2,
    const [0, 4, 1],
  ),
  SimpleQuestion(
    'Where do the kicks play?',
    'target',
    [
      SimpleChoice(
        'Only the drops',
        'Just the biggest moments.',
        (o, _) => o.amount = KickAmount.drops,
      ),
      SimpleChoice(
        'All loud parts',
        'The drops and the other loud parts.',
        (o, _) => o.amount = KickAmount.auto,
      ),
      SimpleChoice(
        'Almost everywhere',
        'Kicks through most of the song.',
        (o, _) => o.amount = KickAmount.whole,
      ),
    ],
    (o, _) => o.amount.index,
    const [1, 4, 2],
  ),
];

/// "Surprise me": a random answer to every question and a random kick
/// melody. Never the same set as before.
void surpriseMe(ZaagOptions o, ZaagOptions base, math.Random random) {
  int draw(List<double> w) {
    var x = random.nextDouble() * w.fold(0.0, (a, b) => a + b);
    for (var i = 0; i < w.length; i++) {
      x -= w[i];
      if (x < 0) return i;
    }
    return w.lastIndexWhere((v) => v > 0);
  }

  List<int> now() => [
    o.melody.index,
    for (final q in simpleQuestions) q.selected(o, base),
  ];
  final before = now();
  for (var tries = 0; tries < 20; tries++) {
    o.melody = KickMelody.values[draw(const [2, 3, 2])];
    for (final q in simpleQuestions) {
      q.choices[draw(q.dice)].apply(o, base);
    }
    final after = now();
    if ([
      for (var i = 0; i < after.length; i++) after[i] != before[i],
    ].contains(true)) {
      return;
    }
  }
}
