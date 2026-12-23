// Kick figures: how a drop's long kicks and its chops are phrased. A plain
// kick, then a long one from the next beat, then a beat of chops or a beat
// of the song alone; and at the end of a phrase a bar of chops that leads
// into the next one. The long ones may sing high (see zaag_high.dart).
//
// A chop is a whole kick struck again and cut off after half a 16th: its
// punch and one turn of its note. They come in two shapes only: a kick, a
// 16th of rest and two chops; and four chops over the last beat of a
// phrase, with a kick on the next downbeat.

/// How often the kicks are chopped (see [figureSteps]).
enum KickChops {
  off('Off', 'No chopped kicks but the ones a style has of its own.'),
  some(
    'Sometimes',
    'Some phrases end on chopped kicks: a kick and two short cuts, or four '
        'of them into the next phrase.',
  ),
  lots('A lot', 'Many more phrases end on chopped kicks.');

  final String label, help;
  const KickChops(this.label, this.help);

  static KickChops named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

/// The phrases, each over two bars of the kick grid (or one).
enum Figure {
  /// The long kick to the last beat, which rests.
  ride,

  /// The long kick, a beat of chops, a beat of rest.
  long,

  /// A shorter long kick, then two kicks, a beat of chops and a rest.
  short,

  /// Kick and chops first, the long kick from the third beat, a rest, and
  /// chops into the next phrase.
  late,

  /// The long kick, then a bar of chops: kick and two cuts, a kick that
  /// stutters out, one an octave up, and four cuts.
  fill,
}

/// What one kick of a figure is.
enum FigureKick {
  /// A short kick on the beat.
  plain,

  /// The kick a beat of chops starts with, a 16th long.
  pick,

  /// One of the two cuts after it.
  chop,

  /// One of four cuts in a beat.
  roll,

  /// The long one.
  held,

  /// A beat long, its second half broken into pulses.
  stutter,

  /// An octave up, half a beat.
  octave,

  /// The synth of a high long kick without its sub, over a resting beat.
  tone,
}

/// One kick of a figure: where it starts and how long it may ring, in kick
/// beats from the figure's start.
typedef FigureStep = ({FigureKick kick, double at, double len});

/// The kicks of [figure] over [beats] kick beats, in time order. [lead]: a
/// plain kick on the first beat, the long one from the second. [chops]
/// off: a plain kick where a beat of chops would be, and no bar of them.
/// [tone]: the synth sings on over the resting beat of a [Figure.ride].
/// (A figure too long for [beats] gives way to a simpler one.)
List<FigureStep> figureSteps(
  Figure figure,
  int beats, {
  bool lead = true,
  bool chops = true,
  bool tone = false,
}) {
  final out = <FigureStep>[];
  void add(FigureKick kick, double at, double len) =>
      out.add((kick: kick, at: at, len: len));
  void plain(double at) => add(FigureKick.plain, at, 0.5);
  void cell(double at) {
    if (!chops) return plain(at);
    add(FigureKick.pick, at, 0.25);
    add(FigureKick.chop, at + 0.5, 0.25);
    add(FigureKick.chop, at + 0.75, 0.25);
  }

  // The long kick up to [to], after a plain one if it is led in.
  void held(double to) {
    if (lead) plain(0);
    final from = lead ? 1.0 : 0.0;
    add(FigureKick.held, from, to - from);
  }

  final n = beats.toDouble();
  final kind = switch (figure) {
    Figure.fill when !chops => Figure.ride,
    Figure.short || Figure.late when beats < 6 => Figure.long,
    _ => figure,
  };
  if (beats < 4) {
    held(n - 0.25);
    return out;
  }
  switch (kind) {
    case Figure.ride:
      held(n - 1);
      if (tone) add(FigureKick.tone, n - 1, 0.92);
    case Figure.long:
      final at = beats < 6 ? n - 1 : n - 2;
      held(at);
      cell(at);
    case Figure.short:
      final kicks = beats < 8 ? 1 : 2;
      held(n - 2 - kicks);
      for (var k = kicks; k > 0; k--) {
        plain(n - 2 - k);
      }
      cell(n - 2);
    case Figure.late:
      plain(0);
      cell(1);
      add(FigureKick.held, 2, n - 4);
      cell(n - 1);
    case Figure.fill:
      if (beats >= 8) {
        held(n - 4);
      } else if (beats > 4) {
        add(FigureKick.held, 0, n - 4);
      }
      cell(n - 4);
      add(FigureKick.stutter, n - 3, 1);
      add(FigureKick.octave, n - 2, 0.5);
      for (var k = 0; k < 4; k++) {
        add(FigureKick.roll, n - 1 + k / 4, 0.25);
      }
  }
  return out;
}

/// How likely each [Figure] is in the four two-bar places of an eight-bar
/// phrase: long notes at its start, chops where its halves end.
const _weights = [
  // ride, long, short, late, fill
  [0.35, 0.45, 0.20, 0.0, 0.0],
  [0.10, 0.20, 0.30, 0.0, 0.40],
  [0.25, 0.30, 0.05, 0.40, 0.0],
  [0.10, 0.20, 0.25, 0.0, 0.45],
];

/// The same where long kicks answer two bars of the style's own kicks: the
/// first answer of an eight-bar phrase, and the one that ends it.
const _answers = [
  [0.25, 0.50, 0.15, 0.10, 0.0],
  [0.10, 0.25, 0.15, 0.10, 0.40],
];

/// The figure for the two bars at [place] (0..3) of an eight-bar phrase
/// ([answer]: 0..1, of the two answers in one), by dice [u] (0..1), never
/// the one [before] it again.
Figure pickFigure(int place, double u, {Figure? before, bool answer = false}) {
  final likely = answer
      ? _answers[place.clamp(0, 1)]
      : _weights[place.clamp(0, 3)];
  final row = [
    for (var i = 0; i < Figure.values.length; i++)
      Figure.values[i] == before ? 0.0 : likely[i],
  ];
  var x = u * row.fold(0.0, (s, w) => s + w);
  for (var i = 0; i < row.length; i++) {
    x -= row[i];
    if (x < 0 && row[i] > 0) return Figure.values[i];
  }
  return Figure.long;
}

/// The kicks that end a phrase on chops where the style plays its own
/// kicks: over the last beats of the bar, [beats] kick beats long. [u]
/// (0..1) picks one of them. They are placed from the bar's start; the
/// first one says from where on the bar's own kicks give way.
List<FigureStep> chopEnd(int beats, double u) {
  final n = beats.toDouble();
  if (beats < 2) return const [];
  if (u < 0.3 || (beats < 4 && u < 0.6)) {
    // Kick and two cuts, then the song alone for a beat.
    return [
      (kick: FigureKick.pick, at: n - 2, len: 0.25),
      (kick: FigureKick.chop, at: n - 1.5, len: 0.25),
      (kick: FigureKick.chop, at: n - 1.25, len: 0.25),
    ];
  }
  if (u < 0.65 || beats < 4) {
    // Four cuts into the next phrase.
    return [
      for (var k = 0; k < 4; k++)
        (kick: FigureKick.roll, at: n - 1 + k / 4, len: 0.25),
    ];
  }
  return [
    for (final s in figureSteps(Figure.fill, 4))
      (kick: s.kick, at: s.at + n - 4, len: s.len),
  ];
}

/// How long a chopped kick rings, seconds, where a 16th is [s16] long:
/// about half of it (a little more in a pair than in a roll of four), long
/// enough for the punch and one turn of the note, and with a gap before
/// the next one.
double chopLen(FigureKick kick, double s16) => switch (kick) {
  FigureKick.pick => (1.05 * s16).clamp(0.07, 0.16),
  FigureKick.chop => (0.64 * s16).clamp(0.048, 0.1),
  _ => (0.57 * s16).clamp(0.045, 0.09),
}.clamp(0.02, s16 * (kick == FigureKick.pick ? 1.6 : 0.8));

/// How loud a kick of a figure is against a plain one. (A chop is as loud:
/// it is one.)
double figureGain(FigureKick kick) => switch (kick) {
  FigureKick.octave => 0.6,
  FigureKick.tone => 0.6,
  _ => 1,
};

/// The fade a chop is cut with, seconds.
const kChopFade = 0.009;

/// The low end taken off the synth that sings on alone, Hz.
const kToneHp = 240.0;

/// How far the quiet side of a roll's cut is under the loud one, as a
/// factor (-5.5 dB), and the low end that stays the same in both, Hz (see
/// rollSides).
const kRollSide = 0.53, kRollMonoHz = 150.0;
