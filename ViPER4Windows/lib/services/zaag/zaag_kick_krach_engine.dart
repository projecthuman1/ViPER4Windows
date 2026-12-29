part of 'zaag_kick_krach.dart';

// How a krach kick is made.
//
// The metal is a wave made of whole multiples of the note. A few copies of it
// are read at once, each of them a tiny bit early and late in turn, one swing
// per beat and the right side a quarter of a beat behind: its tones get louder
// and softer one after the other. Then low and metal go into the clip
// together, live, on every sample of the kick, and whichever is louder pushes
// the other one out. Two curves say how much there is of each: the metal roars
// at the hit, falls away until the low stands alone, and grows back into the
// next beat. A long kick may play a figure over that ([KrachFigure]). The wall
// kick has one clip more in front ([KrachGrind]): only the sign of low and metal
// is left of it.

/// One tone of the metal that stands out.
class KrachTone {
  /// Where it stands (it goes on the multiple of the note next to that; the
  /// first one of a [KrachMetal.hard] metal on the next octave, fifth or ninth
  /// of the note), and its level against the other parts of its metal, dB.
  final double hz, db;

  /// How far it bends up and down inside one wave of the low, in Hz for a
  /// tone of 1000 Hz, and where in the wave it is highest (0 to 1, the low
  /// starts upwards at 0).
  final double bend, bendAt;

  /// How much of it is only there in one part of the wave (0: it is always
  /// there, 1: it is silent half a wave later), and where that is.
  final double gate, gateAt;

  /// Where in its own turn it is when the low starts upwards (0 to 1).
  final double turn;

  /// Where it may stand, as multiples of the note in any octave (1 is the
  /// note, 3 its fifth, 9 its ninth): it goes to the next one of them, so it
  /// is in tune on every note. (Empty: to any multiple.)
  final List<int> on;

  const KrachTone(
    this.hz, {
    this.db = 0,
    this.bend = 0,
    this.bendAt = 0,
    this.gate = 0,
    this.gateAt = 0,
    this.turn = 0,
    this.on = const [],
  });
}

/// One colour of the metal: tones that stand out, over a rough part.
class KrachMetal {
  final List<KrachTone> tones;

  /// The rough part: every multiple from [gritFrom] Hz on, dB (as strong as a
  /// tone of that level at 1000 Hz), and dB less per octave.
  final double grit, gritFrom, gritFall;

  /// Where the rough part is stronger: Hz and dB, each [width] of its Hz wide.
  final List<(double, double)> peaks;
  final double width;

  /// How much of the rough part is only there while the low goes through
  /// zero (0 to 1), and how much less of it there is on its way up than on its
  /// way down (under 0: how much less on its way down).
  final double burst, burstDown;

  /// How much later in the wave that is than at the zero, waves.
  final double burstAt;

  /// How much the rough part jumps between two levels (over 0: 1 is all the
  /// way) or is made of single spikes (under 0); 0 leaves it as it is.
  final double edge;

  /// How much the tones are pushed into a clip of their own before they come
  /// to the low (0: not at all, they stay sines; 1: only their sign is left,
  /// one clean jump up and one down per turn). Each jump sags back in [sag] ms
  /// to [stays] of its height.
  final double hard, sag, stays;

  /// How much these jumps lean with the low (0: not at all, they are as even
  /// as the tones; 1: the metal just stays down while the low falls and is up
  /// for most of the way while it rises, which leaves one clear stroke per
  /// wave), and where in the wave it is up the longest, waves.
  final double lean, leanAt;

  /// How much of all of this metal is gone while the low goes down (0 to 1).
  final double shut;

  /// How far its copies swing, against [KrachMove.swing] (1: as far).
  final double swings;

  /// How far apart its copies are in the wave of the low (1: anywhere in it,
  /// which makes rough metal; 0: at one place, which leaves tones that bend
  /// or take turns as they are).
  final double apart;
  final int seed;

  const KrachMetal({
    this.tones = const [],
    this.grit = -30,
    this.gritFrom = 400,
    this.gritFall = 3,
    this.peaks = const [],
    this.width = 0.2,
    this.burst = 0,
    this.burstDown = 0,
    this.burstAt = 0,
    this.edge = 0,
    this.hard = 0,
    this.sag = 0.25,
    this.stays = 0.45,
    this.lean = 0,
    this.leanAt = -0.05,
    this.shut = 0,
    this.swings = 1,
    this.apart = 0,
    this.seed = 1,
  });
}

/// How the copies of the metal move.
class KrachMove {
  /// Copies that move, and how loud the one is that stands still.
  final int copies;
  final double still;

  /// How far they swing, ms to each side; swings per beat; how much later the
  /// right side is, beats; where in its swing a kick starts, beats.
  final double swing, rate, sides, start;

  /// How far each copy also strays from one wave to the next, ms: so no wave is
  /// like the one before it, however little they swing.
  final double strays;

  const KrachMove({
    this.copies = 3,
    this.still = 1,
    this.swing = 0.155,
    this.rate = 1,
    this.sides = 0.26,
    this.start = 0,
    this.strays = 0,
  });
}

/// A clip in front of the last one, of which only the sign is left.
class KrachGrind {
  /// How strong the metal is in it against the low, and how much further the
  /// low is in its wave there than in the last clip, waves.
  final double metal, ahead;

  /// What is left out of it below, Hz (each jump sags back).
  final double cut;

  /// How much of it goes through a filter that rings at the top of what can
  /// be heard.
  final double ring;

  const KrachGrind({
    this.metal = 1.4,
    this.ahead = 0,
    this.cut = 400,
    this.ring = 0.5,
  });
}

/// One tone of a [KrachRing].
class KrachMode {
  /// Where it stands, how loud it is on the left, and how much louder on the
  /// right, dB. 0 is as loud as all of the metal.
  final double hz, db, right;

  /// Where in its wave it starts, and how much further on the right side is,
  /// waves.
  final double turn, apart;

  /// When it is there, ms, and how fast it dies away from then on, dB per ms.
  final double at, fall;

  const KrachMode(
    this.hz, {
    this.db = 0,
    this.right = 0,
    this.turn = 0,
    this.apart = 0,
    this.at = 15,
    this.fall = 0,
  });
}

/// The ring of a struck piece of metal, a pot, at the start of a kick: a few
/// clear tones, each on its own. It goes into the clip together with the metal,
/// which is rough and steps back for it: behind a clip a tone is only clear
/// while it is by far the loudest.
///
/// Its tones are those of the pot, not of the note, so they are not moved to
/// multiples of it: the hit is the same one whatever the bass of the song is,
/// as the rest of the metal stays where it is too. But a kick on another step
/// of the tune is the whole kick played higher or lower, and there the ring goes
/// along with the low (as in a run of one kick on five notes, where it stays at
/// 20.6 times the low).
class KrachRing {
  final List<KrachMode> modes;

  /// How much higher all of them stand than written (0.85: a bigger pot).
  final double tune;

  /// How long a tone takes to be there, when all of them are gone, and how long
  /// before that they start to go, ms.
  final double rise, ms, out;

  /// How far the metal steps back, dB, how long that takes it, from when on it
  /// comes again, and when it is all there, ms.
  final double under, down, from, to;

  const KrachRing({
    required this.modes,
    this.tune = 1,
    this.rise = 4.8,
    this.ms = 90,
    this.out = 14,
    this.under = -15,
    this.down = 11,
    this.from = 35,
    this.to = 78,
  });

  /// How much there is of the metal at [t] ms.
  double metalAt(double t) {
    final away = down <= 0 ? 1.0 : math.min(1.0, t / down);
    return _lin(under * away * (1 - (t - from) / (to - from)).clamp(0.0, 1.0));
  }

  /// How much there is of [m] at [t] ms, on the left.
  double modeAt(KrachMode m, double t) {
    final up = ((t - m.at) / rise + 1).clamp(0.0, 1.0);
    final gone = ((ms - t) / out).clamp(0.0, 1.0);
    return _lin(m.db - m.fall * math.max(0, t - m.at)) *
        up *
        up *
        (3 - 2 * up) *
        gone;
  }
}

/// How much low and metal there is at one moment: 1 is a sine that just
/// touches the clip. [color]: which of the kick's metals it is; 0.5 is half
/// of the first and half of the second.
class KrachAt {
  final double ms, low, metal, color;
  const KrachAt(this.ms, this.low, this.metal, [this.color = 0]);
}

/// One step of a [KrachFigure]: from [at] beats on it is [metal] of the figure
/// (-1: nothing), [level] loud: 1 is a sine that just touches the clip, however
/// much there is of the metal of the kick.
class KrachStep {
  final double at, level;
  final int metal;
  const KrachStep(this.at, this.metal, this.level);
}

/// What a long kick plays while it is held: colours that take turns on the beat
/// of the edit, each in one place. Nothing slides from one to the next, one goes
/// and the other comes.
class KrachFigure {
  final List<KrachMetal> metals;

  /// In the order of their time, the first one at 0; after [beats] it starts
  /// again.
  final List<KrachStep> steps;
  final double beats;

  /// How long one step takes to go over into the next, ms.
  final double turns;

  const KrachFigure({
    required this.metals,
    required this.steps,
    this.beats = 1,
    this.turns = 24,
  });

  /// Adds to [share] how much there is of each metal, [beat] beats after the
  /// hit, in a kick with a beat of [beatMs].
  void at(double beat, double beatMs, List<double> share) {
    final t = beat % beats;
    var i = steps.length - 1;
    while (i > 0 && steps[i].at > t) {
      i--;
    }
    final now = steps[i], old = steps[i > 0 ? i - 1 : steps.length - 1];
    final x = math.min(1.0, (t - now.at) * beatMs / turns);
    final u = 0.5 - 0.5 * math.cos(math.pi * x);
    if (now.metal >= 0) share[now.metal] += u * now.level;
    if (old.metal >= 0) share[old.metal] += (1 - u) * old.level;
  }
}

/// What keeps a kick from screaming. Metal that goes into the clip far louder than
/// the low pushes it out: what is left is one tone, chopped flat at the full
/// height of the kick, a shriek with no low under it. More so on a high note
/// (its multiples are far apart, so one of them has it all) and in the harder
/// kicks of a later drop. So the metal gives way until its loudest tone stands
/// where it may, on every note and however hard it is struck, and the low is there
/// from the start.
class KrachCalm {
  /// How loud one tone may be against the whole kick, dB: at the hit, and from
  /// [ms] after it on.
  final double hit, then, ms;

  /// How far the low of the hit may be under its best from [lowMs] on, dB.
  final double sinks, lowMs;

  /// How much of what the metal gives way at its loudest it gives way everywhere (0
  /// to 1): in the hit and what comes after it, and in every beat of a long one.
  final double fall, gallop;
  const KrachCalm({
    this.hit = -11,
    this.then = -16,
    this.ms = 80,
    this.sinks = 1.5,
    this.lowMs = 25,
    this.fall = 0.15,
    this.gallop = 0.7,
  });

  /// The same for a long one that sings: another note is heard as it is, it need not
  /// cry out.
  KrachCalm get sung => KrachCalm(
    hit: math.min(hit, -9),
    then: math.min(then, -15),
    ms: ms,
    sinks: math.min(sinks, 3),
    lowMs: lowMs,
    fall: fall,
    gallop: gallop,
  );

  /// How loud one tone may be [at] ms after the hit, dB.
  double at(double at) =>
      hit + (then - hit) * ((at - 20) / (ms - 20)).clamp(0.0, 1.0);
}

/// One kick.
class KrachKick {
  final List<KrachMetal> metals;
  final KrachMove move;
  final KrachGrind? grind;

  /// What rings at the hit (null: nothing).
  final KrachRing? ring;

  /// What it plays while it is held, over all of that.
  final KrachFigure? figure;

  /// Low and metal after a hit, and through every further beat of a long
  /// kick. Without a [roll] a long kick stays as the hit ends.
  final List<KrachAt> hit, roll;

  /// The length of a beat the times of a kick with a [roll] are written for,
  /// ms. At another tempo what comes after the first [_same] ms goes along
  /// with the beat.
  final double beatMs;

  /// From when on a long kick is on its [roll] in its first beat already, ms,
  /// so that its low does not sink again before the second one (0: from the
  /// second beat on).
  final double rollsFrom;

  /// The times of the [hit] are ms at every tempo, and only the [roll] goes along
  /// with the beat.
  final bool hitStays;

  /// The way of the low after a hit: ms, and semitones over where it ends,
  /// which is always the note.
  final List<(double, double)> fall;

  /// Where the low is rounded off by itself, before the metal comes to it (1
  /// just touches the clip; 0: it is not). Near 1 the metal stays on the flat
  /// parts of the low as well, however hard that is pushed.
  final double lowTop;

  /// How far what is over the clip still rises out of it (0: it is cut off
  /// flat; 0.4: the loudest waves come up to 40 % over the edge of the clip,
  /// ever more slowly), and how far over it something has to be to come half of
  /// that way. Then the low has a round top with the metal on it, and no wave is
  /// as high as the one before.
  final double rise, riseAt;

  /// Where low and metal together are rounded off before the last clip (1 just
  /// touches it; 0: they are not, and all that is louder ends at one height).
  /// Then a peak that is louder stays a little higher than the next one, but none
  /// of them comes over the clip, as with [rise]: a denser sound than that.
  final double top;

  /// Where in its wave the low starts.
  final double lowAt;

  /// A knock at the very start: its level, where it settles, how long it is.
  final double knock, knockHz, knockMs;

  /// How much higher it starts (1: twice as high), and how fast it comes down,
  /// ms.
  final double knockUp, knockUpMs;

  /// Noise at the very start: its level, how long it is, from where on it is
  /// and up to where (0: as far as it goes), Hz.
  final double hiss, hissMs, hissHz, hissTop;

  /// Dark noise that rubs along where the low pushes: its level, up to where it
  /// reaches, Hz, and how long it takes to die away after a hit, ms. It has no
  /// pitch that could fall with the low.
  final double rub, rubHz, rubMs;

  /// How far the sides of the metal are apart (1: as they are), and how long
  /// it takes them to get there after a hit.
  final double wide, opensMs;

  /// Under this the metal is in the middle, Hz.
  final double monoHz;

  /// Before a hit closer than a beat: how much quicker all of this is (0: as
  /// ever, only cut; 1: all of it fits into the room there is).
  final double quick;

  /// How much of the room before such a hit may be over until the low is there,
  /// when that is a third of a beat or less: a kick that only roars at first
  /// roars no longer than that. (Of more room it may take more.)
  final double waits;

  /// How loud its loudest single tone may be where it sings; null: as loud as it
  /// comes.
  final KrachCalm? calm;

  /// How far the low of a long kick may go under its best, dB: where its curve
  /// would leave it lower, it is pushed harder. That holds for the metal it is
  /// really struck with ([BeatStrike.stepUp]), so a harder strike has more metal
  /// over the same steady low.
  final double dips;

  /// A harder one (see [BeatStrike.stepUp]) keeps its shape: it takes on a
  /// little less metal than others do, and its waves are rounded off earlier, so
  /// that they do not get flat.
  final bool shapely;

  /// Its level, dB, so that all kicks are equally loud. Over 0 its peaks are
  /// higher than 0.89: only for a kick whose waves stand out, and no more than
  /// its flavor takes away again ([KickFlavor.gainDb]).
  final double levelDb;

  /// Beats of a long one that are struck again on their half, of every eight
  /// from its hit on (0: the hit). Only the metal is: the low runs on.
  final List<int> halves;

  /// Whether its hit is crisp: brighter right at the start, then less of the harsh
  /// top that the clip adds to the metal.
  final bool crisp;

  /// Whether a long one turns into a buzz on its low note after the hit (see
  /// [_waveOf]).
  final bool hums;

  /// What a long one is made of, if not of this: a kick whose single hits end
  /// in a way of their own can move as another one while it is held. (Then
  /// this has no [roll], but its times go along with the beat all the same.)
  final KrachKick? held;

  const KrachKick({
    required this.metals,
    this.move = const KrachMove(),
    this.grind,
    this.ring,
    this.figure,
    required this.hit,
    this.roll = const [],
    this.beatMs = 375,
    this.rollsFrom = 0,
    this.hitStays = false,
    this.fall = const [],
    this.lowTop = 0,
    this.rise = 0,
    this.riseAt = 4,
    this.top = 0,
    this.lowAt = 0,
    this.knock = 0,
    this.knockHz = 500,
    this.knockMs = 15,
    this.knockUp = 2,
    this.knockUpMs = 1.2,
    this.hiss = 0,
    this.hissMs = 15,
    this.hissHz = 2000,
    this.hissTop = 0,
    this.rub = 0,
    this.rubHz = 1200,
    this.rubMs = 150,
    this.wide = 1,
    this.opensMs = 0,
    this.monoHz = 200,
    this.quick = 0.6,
    this.waits = 0.24,
    this.calm,
    this.crisp = false,
    this.hums = true,
    this.dips = 0.4,
    this.shapely = false,
    this.levelDb = 0,
    this.halves = const [],
    this.held,
  });

  /// The same with other levels.
  KrachKick _with(List<KrachAt> hit, List<KrachAt> roll) => KrachKick(
    metals: metals,
    move: move,
    grind: grind,
    ring: ring,
    figure: figure,
    hit: hit,
    roll: roll,
    beatMs: beatMs,
    rollsFrom: rollsFrom,
    hitStays: hitStays,
    fall: fall,
    lowTop: lowTop,
    rise: rise,
    riseAt: riseAt,
    top: top,
    lowAt: lowAt,
    knock: knock,
    knockHz: knockHz,
    knockMs: knockMs,
    knockUp: knockUp,
    knockUpMs: knockUpMs,
    hiss: hiss,
    hissMs: hissMs,
    hissHz: hissHz,
    hissTop: hissTop,
    rub: rub,
    rubHz: rubHz,
    rubMs: rubMs,
    wide: wide,
    opensMs: opensMs,
    monoHz: monoHz,
    quick: quick,
    waits: waits,
    calm: calm,
    crisp: crisp,
    hums: hums,
    dips: dips,
    shapely: shapely,
    levelDb: levelDb,
    halves: halves,
    held: held,
  );
}

double _lin(double db) => math.exp(db * 0.11512925464970229);

// ---- the metal as waves of the note

/// How many points a wave has.
const _size = 8192;

/// The highest multiple that goes into a wave, Hz.
const _topHz = 15000.0;

/// A sine, with one point more than it needs so that it can be read between
/// two of them.
final Float64List _sine = Float64List.fromList([
  for (var i = 0; i <= _size; i++) math.sin(2 * math.pi * i / _size),
]);

final _fft = FastFft(_size);

/// Where a tone goes that would stand on the major third of the note, which
/// half of all songs do not have: next to it, on the ninth or the seventh.
int _aside(int multiple) => switch (multiple) {
  10 => 9,
  20 => 21,
  40 => 42,
  _ => multiple,
};

/// Where the first tone of a hard metal goes. It stands alone at times, so it
/// has to be in tune: on an octave or a fifth of the note, or on its ninth.
int _inTune(double multiple) => const [
  2,
  3,
  4,
  6,
  8,
  9,
  12,
  16,
  18,
  24,
].reduce((a, b) => a * b > multiple * multiple ? a : b);

/// The multiple [t] stands on, on a note of [hz], [by] higher than written.
int _multiple(KrachTone t, double hz, double by) {
  final want = t.hz * by / hz;
  if (t.on.isEmpty) return _aside(math.max(2, want.round()));
  var best = 0, off = double.infinity;
  for (final on in t.on) {
    for (var k = on; k < _size ~/ 2; k *= 2) {
      final d = (math.log(k / want)).abs();
      if (k > 1 && d < off) (best, off) = (k, d);
    }
  }
  // Heard where it is highest in its wave, a tone that bends sounds higher than
  // it stands.
  final a = 1 - t.gate / 2, b = t.gate / 2;
  final more =
      t.bend /
      1000 *
      math.cos(2 * math.pi * (t.gateAt - t.bendAt)) *
      a *
      b /
      (a * a + b * b / 2);
  return math.max(2, (best / (1 + more)).round());
}

/// One metal on one note, a wave per side.
class _Wave {
  final Float64List left, right;
  _Wave(this.left, this.right);
}

typedef _WaveKey = (KrachMetal, KrachMove, double, double, int, bool);

/// The last few waves: a drop strikes the same few notes again and again.
final _waves = <_WaveKey, _Wave>{};
const _keeps = 40;

/// Where in the wave the copies of a side are, the still one first. [hums]: see
/// [_waveOf].
List<double> _places(
  KrachMetal m,
  KrachMove move,
  bool right, {
  bool hums = false,
}) {
  if (hums && m.hard <= 0) return List.filled(move.copies + 1, 0.0);
  final r = KickNoise(m.seed * 13 + (right ? 5 : 1));
  for (var i = 0; i < 6; i++) {
    r.next();
  }
  return [for (var v = 0; v <= move.copies; v++) m.apart * r.next() / 2];
}

/// How far a copy swings, more in one beat than in the next, so that no beat
/// is like the one before it.
double _swingAt(double beats, int copy) =>
    1 + 0.12 * math.sin(2 * math.pi * (beats / 5.37 + copy * 0.41));

/// Where a copy strays to, -1 to 1, [waves] after the hit: to another place in
/// every wave.
double _strayAt(double waves, int copy, bool right) {
  final i = waves.floor(), u = waves - i;
  double of(int i) {
    final r = KickNoise(i * 4 + copy * 2 + (right ? 1 : 0) + 977);
    r.next();
    r.next();
    return r.next();
  }

  final e = u * u * (3 - 2 * u);
  return of(i) * (1 - e) + of(i + 1) * e;
}

/// Makes jumps ([edge] over 0) or spikes (under 0) of the wave [x], as loud as
/// it was and with nothing over its multiple [top].
void _shape(Float64List x, double edge, int top) {
  const n = _size;
  double power(Float64List v) => v.fold(0.0, (a, b) => a + b * b) / n;
  final was = power(x);
  final by = 1 / math.sqrt(was + 1e-30);
  final a = Float64List(n), b = Float64List(n);
  for (var i = 0; i < n; i++) {
    final y = x[i] * by;
    a[i] = edge > 0
        ? y * (1 + 9 * edge) / math.sqrt(1 + 100 * edge * edge * y * y)
        : y * math.pow(y.abs() + 1e-9, -2 * edge);
  }
  _fft.run(a, b);
  a[0] = b[0] = 0;
  for (var k = 1; k <= n ~/ 2; k++) {
    final g = k > top ? 0.0 : math.min(1.0, 4 * (1 - k / (top + 1)));
    a[k] *= g;
    b[k] *= g;
    if (k == n ~/ 2) break;
    a[n - k] = a[k];
    b[n - k] = -b[k];
  }
  _fft.run(b, a);
  final g = math.sqrt(was / (power(a) + 1e-30));
  for (var i = 0; i < n; i++) {
    x[i] = a[i] * g;
  }
}

/// The tones [x] as jumps, [hard] of the way: each sags back in [sag] waves to
/// [stays] of its height. As loud as they were, nothing over multiple [top].
void _square(Float64List x, double hard, double sag, double stays, int top) {
  const n = _size;
  double power(Float64List v) => v.fold(0.0, (a, b) => a + b * b) / n;
  final was = power(x);
  if (was <= 0) return;
  final by = math.exp(5 * hard) / math.sqrt(was);
  final a = Float64List(n), b = Float64List(n);
  for (var i = 0; i < n; i++) {
    final y = x[i] * by;
    a[i] = y / math.sqrt(1 + y * y);
  }
  _fft.run(a, b);
  a[0] = b[0] = 0;
  for (var k = 1; k <= n ~/ 2; k++) {
    // (Rounded off towards the top, so that no jump rings.)
    final u = k / (top + 1), v = u * u * u * u;
    final g = k > top ? 0.0 : 1 - v * v;
    final w = 2 * math.pi * k * sag, q = (1 - stays) / (1 + w * w);
    final hr = g * (stays + q * w * w), hi = g * q * w;
    final re = a[k] * hr - b[k] * hi, im = a[k] * hi + b[k] * hr;
    a[k] = re;
    b[k] = im;
    if (k == n ~/ 2) break;
    a[n - k] = re;
    b[n - k] = -im;
  }
  _fft.run(b, a);
  final g = math.sqrt(was / (power(a) + 1e-30));
  for (var i = 0; i < n; i++) {
    x[i] = a[i] * g;
  }
}

/// The waves of [m] on [hz]. [by]: how much higher its tones stand than
/// written; [take]: see [BeatStrike]. [hums]: all multiples of its rough
/// part start together, each as loud as ever, and its copies stand at one place.
/// Starting anywhere they are a hiss that turns with the note; together they are
/// one buzz on the low note itself. (A hard metal has no rough part to speak of.)
_Wave _waveOf(
  KrachMetal m,
  KrachMove move,
  double hz,
  double by,
  int take, {
  bool hums = false,
}) {
  if (m.hard > 0) hums = false;
  final key = (m, move, hz, by, take, hums);
  final had = _waves.remove(key);
  if (had != null) return _waves[key] = had;
  const n = _size, half = _size ~/ 2;
  final top = math.min(half - 1, (_topHz / hz).floor());

  // The rough part.
  final re = Float64List(n), im = Float64List(n);
  final noise = KickNoise(m.seed * 7919 + 13);
  final other = KickNoise(m.seed * 31 + take * 977);
  for (var k = 2; k <= top; k++) {
    final f = k * hz / by;
    var turn = noise.next() / 2;
    // (Another take is another one at the top only.)
    if (take > 0 && f > 2500) {
      turn += 0.1 * other.next() * math.log(f / 2500) / math.ln2;
    }
    if (hums) turn = 0.25;
    var db = m.grit - m.gritFall * math.log(f / 1000) / math.ln2;
    if (f < m.gritFrom) db -= 12 * math.log(m.gritFrom / f) / math.ln2;
    var power = 1.0;
    for (final (at, more) in m.peaks) {
      final x = 2 * (f - at) / (at * m.width);
      power += _lin(2 * more) / (1 + x * x * x * x);
    }
    final a = _lin(db) * math.sqrt(power * hz / 41.2);
    re[k] = a * math.cos(2 * math.pi * turn);
    im[k] = a * math.sin(2 * math.pi * turn);
  }
  _fft.run(im, re);
  if (m.edge != 0) _shape(re, m.edge, top);
  final wave = Float64List(n);
  for (var i = 0; i < n; i++) {
    final e = math.cos(2 * math.pi * (i / n - m.burstAt));
    final less = m.burstDown < 0
        ? 1 + m.burstDown * (0.5 - 0.5 * e)
        : 1 - m.burstDown * (0.5 + 0.5 * e);
    final both = 2 * e * e * e * e * less;
    wave[i] = re[i] * (1 - m.burst + m.burst * both);
  }

  // The tones.
  final tones = m.hard > 0 ? Float64List(n) : wave;
  for (final (nth, t) in m.tones.indexed) {
    final k = m.hard > 0 && nth == 0
        ? _inTune(t.hz * by / hz)
        : _multiple(t, hz, by);
    // (Another take of a hard metal has its jumps a little earlier or later.)
    final turn = m.hard > 0 && take > 0
        ? t.turn + (nth == 0 ? 0.06 : 0.3) * other.next()
        : t.turn;
    if (k > top) continue;
    // (Turns of the tone, for a bend given in thousandths of it.)
    final bend = t.bend / 1000 * k;
    final a = _lin(t.db);
    for (var i = 0; i < n; i++) {
      final x = i / n;
      final e =
          1 - t.gate * (0.5 - 0.5 * math.cos(2 * math.pi * (x - t.gateAt)));
      final p =
          k * x + bend / (2 * math.pi) * math.sin(2 * math.pi * (x - t.bendAt));
      tones[i] += a * e * math.sin(2 * math.pi * (p + turn));
    }
  }

  if (m.hard > 0) {
    for (var i = 0; i < n && m.lean > 0; i++) {
      final u = 2 * math.pi * (i / n - m.leanAt);
      tones[i] += m.lean * (1.28 * math.cos(u) - 0.72 * math.cos(2 * u));
    }
    _square(tones, m.hard, m.sag / 1000 * hz, m.stays, top);
    for (var i = 0; i < n; i++) {
      wave[i] += tones[i];
    }
  }
  if (m.shut > 0) {
    for (var i = 0; i < n; i++) {
      final e = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
      wave[i] *= 1 - m.shut * e * e * e * e;
    }
  }

  // Copies of a wave that stand anywhere in it add up on one multiple and
  // cancel out on the next, on every note another way. So every multiple gets
  // the level it should have over a whole swing.
  Float64List closed(Float64List x) {
    var e = 0.0;
    for (var i = 0; i < n; i++) {
      e += x[i] * x[i];
    }
    final g = math.sqrt(0.5 * n / math.max(e, 1e-20));
    final o = Float64List(n + 1);
    for (var i = 0; i < n; i++) {
      o[i] = g * x[i];
    }
    o[n] = o[0];
    return o;
  }

  _Wave done;
  if (m.apart <= 0) {
    final w = closed(wave);
    done = _Wave(w, w);
  } else {
    final fr = Float64List.fromList(wave), fi = Float64List(n);
    _fft.run(fr, fi);
    Float64List side(bool right) {
      final at = _places(m, move, right, hums: hums);
      final a = Float64List(n), b = Float64List(n);
      for (var k = 2; k <= top; k++) {
        var p = 0.0;
        const steps = 24;
        for (var j = 0; j < steps; j++) {
          var x = move.still * math.cos(2 * math.pi * k * at[0]);
          var y = move.still * math.sin(2 * math.pi * k * at[0]);
          for (var v = 1; v <= move.copies; v++) {
            final late =
                move.swing /
                1000 *
                hz *
                m.swings *
                math.sin(2 * math.pi * (j / steps + (v - 1) / move.copies));
            x += math.cos(2 * math.pi * k * (at[v] - late));
            y += math.sin(2 * math.pi * k * (at[v] - late));
          }
          p += (x * x + y * y) / steps;
        }
        final all = move.copies + move.still * move.still;
        // (Not all of the way: one that is nearly gone has no level.)
        final g = 1 / math.sqrt(p / all + 0.04);
        a[k] = fr[k] * g;
        b[k] = fi[k] * g;
      }
      _fft.run(b, a);
      return closed(a);
    }

    done = _Wave(side(false), side(true));
  }
  if (_waves.length >= _keeps) _waves.remove(_waves.keys.first);
  return _waves[key] = done;
}

// ---- the clip

const _clip = 0.985;

/// How often the clip runs per sample, and the filter back to one: a middle
/// part and [_half] on each side of it.
const _over = 4, _half = 40;

/// Where the filter turns, as a part of the high rate.
const _turn = 0.108;

final Float64List _fir = () {
  final h = Float64List(_half + 1);
  var sum = 0.0;
  for (var i = 0; i <= _half; i++) {
    final s = i == 0
        ? 2 * _turn
        : math.sin(2 * math.pi * _turn * i) / (math.pi * i);
    final x = math.pi * i / (_half + 1);
    h[i] = s * (0.42 + 0.5 * math.cos(x) + 0.08 * math.cos(2 * x));
    sum += i == 0 ? h[i] : 2 * h[i];
  }
  for (var i = 0; i <= _half; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// The area under a clip at 1 up to [x].
@pragma('vm:prefer-inline')
double _area(double x) {
  final a = x < 0 ? -x : x;
  return a <= 1 ? 0.5 * x * x : a - 0.5;
}

/// What a clip at 1 makes of the way from [a] to [b], on average: a jump
/// between two steps comes out where it is, and nothing folds back.
@pragma('vm:prefer-inline')
double _clipped(double a, double b) {
  final d = b - a;
  if (d < 1e-5 && d > -1e-5) return b > 1 ? 1 : (b < -1 ? -1 : b);
  return (_area(b) - _area(a)) / d;
}

/// As [_area], for a clip out of which [rise] still comes (see
/// [KrachKick.rise]).
@pragma('vm:prefer-inline')
double _areaOver(double x, double rise, double at) {
  final a = x < 0 ? -x : x;
  if (a <= 1) return 0.5 * x * x;
  final z = a - 1;
  return 0.5 + z + rise * (z - at * math.log(1 + z / at));
}

/// What such a clip makes of [x].
@pragma('vm:prefer-inline')
double _risen(double x, double rise, double at) {
  final a = x < 0 ? -x : x;
  if (a <= 1) return x;
  final y = 1 + rise * (a - 1) / (a - 1 + at);
  return x < 0 ? -y : y;
}

/// As [_clipped], for such a clip.
@pragma('vm:prefer-inline')
double _clippedOver(double a, double b, double rise, double at) {
  final d = b - a;
  if (d < 1e-5 && d > -1e-5) return _risen(b, rise, at);
  return (_areaOver(b, rise, at) - _areaOver(a, rise, at)) / d;
}

/// How hard the first clip is.
const _hard = 80.0;

/// [x], and little of what is over the clip: it would only take level away
/// from all the rest.
double _held(double x) {
  final a = x.abs();
  if (a <= _clip) return x;
  final over = (a - _clip) / 0.12;
  final y = _clip + 0.03 * over / (1 + over);
  return x < 0 ? -y : y;
}

// ---- the curves

/// Levels change slowly: they are worked out once per this many steps of the
/// clip.
const _step = 16;

/// The first ms of a beat are the same at every tempo.
const _same = 40.0;

double _along(List<(double, double)> way, double t) {
  if (way.isEmpty) return 0;
  if (t <= way.first.$1) return way.first.$2;
  for (var i = 1; i < way.length; i++) {
    final (b, y) = way[i];
    if (t < b) {
      final (a, x) = way[i - 1];
      return x + (y - x) * (t - a) / (b - a);
    }
  }
  return way.last.$2;
}

/// A curve of [KrachAt], ready to be read: levels as logarithms.
class _Curve {
  final List<double> at, low, metal, color;
  _Curve(List<KrachAt> c)
    : at = [for (final p in c) p.ms],
      low = [for (final p in c) math.log(p.low + _least)],
      metal = [for (final p in c) math.log(p.metal + _least)],
      color = [for (final p in c) p.color];

  static const _least = 0.004;

  /// (Low, metal, color) at [ms].
  (double, double, double) read(double ms) {
    var i = 1;
    while (i < at.length && at[i] <= ms) {
      i++;
    }
    final a = math.min(i - 1, at.length - 1), b = math.min(i, at.length - 1);
    final u = a == b || ms <= at[a] ? 0.0 : (ms - at[a]) / (at[b] - at[a]);
    double on(List<double> v) => v[a] + (v[b] - v[a]) * u;
    return (
      math.max(0, math.exp(on(low)) - _least),
      math.max(0, math.exp(on(metal)) - _least),
      on(color),
    );
  }
}

/// [x], rounded off at [top] (0: as it is).
@pragma('vm:prefer-inline')
double _topped(double x, double top) {
  if (top <= 0) return x;
  final a = x / top, b = a * a;
  return x / math.sqrt(math.sqrt(1 + b * b));
}

/// How loud the low comes out of the clip when it goes in with [low] and the
/// metal with [metal].
double _lowOut(double low, double metal, KrachKick k) {
  const n = 48, turns = 8;
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final s = math.sin(2 * math.pi * (i + 0.5) / n);
    for (var j = 0; j < turns; j++) {
      final x =
          _topped(low * s, k.lowTop) +
          metal * math.sin(2 * math.pi * (j + 0.5) / turns);
      sum +=
          2 *
          s *
          (k.rise > 0 ? _risen(x, k.rise, k.riseAt) : x.clamp(-1.0, 1.0));
    }
  }
  return sum / n / turns;
}

/// The roll of [k] with a low that is never more than [KrachKick.dips] dB
/// under its best: it is pushed harder where it would be, and where that is not
/// enough (its [KrachKick.lowTop] is near the clip) there is less metal.
/// [harder]: how much more metal it is struck with. (The halves
/// of a beat that start over, [KrachKick.halves], read the same roll.)
List<KrachAt> _steady(KrachKick k, double harder) =>
    _steadied(k.roll, k.roll, k, harder);

/// The same for [roll] in place of the one of [k], against the best of the
/// low of [as].
List<KrachAt> _steadied(
  List<KrachAt> roll,
  List<KrachAt> as,
  KrachKick k,
  double harder,
) {
  final dips = k.dips, top = k.lowTop;
  if (roll.isEmpty) return roll;
  double lowOut(double low, double metal) => _lowOut(low, metal * harder, k);
  final best = as.map((p) => lowOut(p.low, p.metal)).reduce(math.max);
  final least = best * _lin(-dips);
  return [
    for (final p in roll)
      () {
        var a = p.low, b = top > 0 ? 8.0 : 40.0;
        if (lowOut(a, p.metal) >= least) return p;
        if (lowOut(b, p.metal) < least) {
          var most = p.metal, few = 0.0;
          for (var i = 0; i < 24; i++) {
            final c = (few + most) / 2;
            if (lowOut(b, c) < least) {
              most = c;
            } else {
              few = c;
            }
          }
          return KrachAt(p.ms, b, few, p.color);
        }
        for (var i = 0; i < 24; i++) {
          final c = math.sqrt(a * b);
          if (lowOut(c, p.metal) < least) {
            a = c;
          } else {
            b = c;
          }
        }
        return KrachAt(p.ms, b, p.metal, p.color);
      }(),
  ];
}

/// Before a close hit: after how many ms of the [hit] of [k] its low is there for
/// good.
double _lowFrom(_Curve hit, double beatMs, KrachKick k) {
  const by = 2.0;
  final out = <double>[
    for (var ms = 0.0; ms <= beatMs; ms += by)
      () {
        final (low, metal, _) = hit.read(ms);
        return _lowOut(low, metal, k);
      }(),
  ];
  final best = out.reduce(math.max);
  var i = out.indexOf(best);
  while (i > 0 && out[i - 1] >= 0.8 * best) {
    i--;
  }
  return i * by;
}

// ---- calm metal

/// The last few kicks with calm metal: a drop strikes the same few again and again.
final _calms = <(KrachKick, double, double, double), KrachKick>{};

const _calmSize = 512, _calmPlaces = 4;
final _calmFft = FastFft(_calmSize);

/// The metal of [k] over one wave of the low, with its copies at a few places of
/// their swing, one after the other. [rings]: the tones that ring at that moment,
/// as multiples and levels.
Float64List _metalOver(
  KrachKick k,
  double hz,
  double color,
  List<_Wave> waves,
  List<(int, double)> rings,
  double back,
) {
  const n = _calmSize;
  final move = k.move, y = Float64List(n * _calmPlaces);
  final loud = back / math.sqrt(move.copies + move.still * move.still);
  for (var w = 0; w < waves.length; w++) {
    final share = loud * math.max(0.0, 1 - (color - w).abs());
    if (share <= 0) continue;
    final at = _places(k.metals[w], move, false), wave = waves[w].left;
    final swing = move.swing / 1000 * hz * k.metals[w].swings;
    for (var q = 0; q < _calmPlaces; q++) {
      for (var v = 0; v <= move.copies; v++) {
        final turn = 2 * math.pi * (q / _calmPlaces + (v - 1) / move.copies);
        final from = at[v] - (v == 0 ? 0 : swing * math.sin(turn));
        final level = share * (v == 0 ? move.still : 1);
        for (var i = 0; i < n; i++) {
          y[q * n + i] += level * _read(wave, from + i / n);
        }
      }
    }
  }
  for (final (on, level) in rings) {
    for (var i = 0; i < n; i++) {
      final v = level * _read(_sine, (on * i / n + 0.37 * on) % 1);
      for (var q = 0; q < _calmPlaces; q++) {
        y[q * n + i] += v;
      }
    }
  }
  return y;
}

/// How much of a kick is its loudest tone, dB, with [low] and [metal] times [over]
/// ([_metalOver]) in the clip.
double _loudest(
  KrachKick k,
  double hz,
  double low,
  double metal,
  Float64List over,
) {
  const n = _calmSize;
  final power = Float64List(n ~/ 2 + 1), lows = Float64List(n);
  for (var i = 0; i < n; i++) {
    lows[i] = _topped(low * _read(_sine, i / n), k.lowTop);
  }
  double out(int q, int i) {
    final v = _topped((lows[i] + metal * over[q * n + i]) / _clip, k.top);
    return k.rise > 0 ? _risen(v, k.rise, k.riseAt) : v.clamp(-1.0, 1.0);
  }

  final re = Float64List(n), im = Float64List(n);
  // (Two places in one go: together the two halves of what comes out are the sum of
  // both.)
  for (var q = 0; q < _calmPlaces; q += 2) {
    for (var i = 0; i < n; i++) {
      re[i] = out(q, i);
      im[i] = out(q + 1, i);
    }
    _calmFft.run(re, im);
    for (var j = 1; j < n ~/ 2; j++) {
      final o = n - j;
      power[j] += re[j] * re[j] + im[j] * im[j] + re[o] * re[o] + im[o] * im[o];
    }
  }
  var all = 1e-12, most = 0.0;
  for (var j = 1; j < n ~/ 2; j++) {
    all += power[j];
    if (j * hz > 500 && power[j] > most) most = power[j];
  }
  return 10 * math.log(most / all + 1e-12) / math.ln10;
}

/// [k] as it is struck on [hz], [harder], with its metal [by] higher than
/// written: its [KrachKick.calm] in its curves.
KrachKick _calmed(KrachKick k, double hz, double by, double harder) {
  final calm = k.calm?.sung;
  if (calm == null) return k;
  final key = (k, hz, by, harder);
  final had = _calms.remove(key);
  if (had != null) return _calms[key] = had;
  final waves = [for (final m in k.metals) _waveOf(m, k.move, hz, by, 0)];
  KrachAt held(KrachAt p, double most, {double? ringAt}) {
    final ring = ringAt == null ? null : k.ring;
    final ringing = [
      if (ring != null)
        for (final m in ring.modes)
          if (ring.modeAt(m, ringAt!) case final v when v > 0.01)
            (math.max(2, (m.hz * ring.tune * by / hz).round()), v),
    ];
    final over = _metalOver(
      k,
      hz,
      p.color,
      waves,
      ringing,
      ring == null ? 1 : ring.metalAt(ringAt!),
    );
    double loudest(double metal) =>
        _loudest(k, hz, p.low, metal * harder, over);
    if (loudest(p.metal) <= most) return p;
    var a = 0.0, b = p.metal;
    for (var i = 0; i < 7; i++) {
      final c = (a + b) / 2;
      if (loudest(c) <= most) {
        a = c;
      } else {
        b = c;
      }
    }
    return KrachAt(p.ms, p.low, a, p.color);
  }

  // First the low, then what metal fits over it.
  double lowOut(KrachAt p) => _lowOut(p.low, p.metal * harder, k);
  double best(List<KrachAt> way) =>
      way.isEmpty ? 0 : way.map(lowOut).reduce(math.max) * _lin(-calm.sinks);
  KrachAt based(KrachAt p, double least) {
    if (lowOut(p) >= least) return p;
    var a = math.max(p.low, 0.05), b = 8.0;
    for (var i = 0; i < 16; i++) {
      final c = math.sqrt(a * b);
      if (_lowOut(c, p.metal * harder, k) < least) {
        a = c;
      } else {
        b = c;
      }
    }
    return KrachAt(p.ms, b, p.metal, p.color);
  }

  final least = best(k.hit), under = best(k.roll);
  final hit = [
    for (final p in k.hit)
      held(
        p.ms < calm.lowMs ? p : based(p, least),
        calm.at(p.ms),
        ringAt: p.ms,
      ),
  ];
  // (It keeps its way all the same, the shout of the hit and the gallop of every
  // beat: where the metal gives way at its loudest, it goes a little further where
  // it is away already. Else what comes after a hit is as loud as the hit itself.)
  List<KrachAt> kept(List<KrachAt> was, List<KrachAt> now, double share) {
    var less = 0.0;
    for (final (i, p) in was.indexed) {
      less = math.max(less, math.log(p.metal / math.max(now[i].metal, 1e-3)));
    }
    return [
      for (final (i, p) in was.indexed)
        KrachAt(
          p.ms,
          now[i].low,
          math.min(now[i].metal, p.metal * math.exp(-share * less)),
          p.color,
        ),
    ];
  }

  // (It hits as ever: only what it holds after that gives way.)
  const hits = 60;
  final gone = kept(k.hit, hit, calm.fall);
  final done = k._with(
    [for (final (i, p) in k.hit.indexed) p.ms < hits ? p : gone[i]],
    kept(k.roll, [
      for (final p in k.roll) held(based(p, under), calm.then),
    ], calm.gallop),
  );
  if (_calms.length >= _keeps) _calms.remove(_calms.keys.first);
  return _calms[key] = done;
}

// ---- a long kick with another gallop

/// How far the metal of a long kick gives way in its beats, in place of the
/// kick's own roll. It goes into the clip together with the low as that one
/// does, so the low comes up where the metal goes and stays as loud as it is.
class KrachGallop {
  /// One per beat from the hit on; it goes round. null: the kick's own.
  final List<KrachGiving?> beats;
  const KrachGallop(this.beats);
}

/// One beat of a [KrachGallop].
class KrachGiving {
  /// How loud the metal is on its way, for a beat of 375 ms: ms, and dB under
  /// its loudest (0 or less); straight lines between, from 0 to 375.
  final List<(double, double)> way;

  /// In place of [way]: the roll of the kick itself.
  final bool own;

  /// How much of all that there is: 0 leaves the metal standing.
  final double depth;

  /// Whether the metal starts over on the half of the beat.
  final bool half;

  const KrachGiving(this.way, {this.depth = 1, this.half = false})
    : own = false;
  const KrachGiving.own({this.depth = 1, this.half = false})
    : own = true,
      way = const [];
}

/// The krach kick that is variation [variation] of the flavor [id], and how much
/// of the way its metal goes along (see [strikeKrach]); null: no such flavor,
/// or one that is never held.
({KrachKick kick, double follows})? krachRecipe(String id, int variation) {
  final kicks = switch (id) {
    'krach_wall' => const [krachWall1, krachWall2, krachWall3],
    'krach_dark' => const [krachDark1, krachDark2, krachDark3],
    'krach_tone' => const [krachTone1, krachTone2, krachTone3],
    'krach_twin' => const [krachTwin1, krachTwin2, krachTwin3],
    'krach_bark' => const [krachBark1, krachBark2, krachBark3],
    'krach_triplet' => const [krachTriplet1, krachTriplet2, krachTriplet3],
    'krach_high' => const [krachHigh1, krachHigh2, krachHigh3],
    'krach_roll' => const [krachRoll1, krachRoll2, krachRoll3],
    _ => null,
  };
  return kicks == null
      ? null
      : (
          kick: kicks[variation % kicks.length],
          follows: id == 'krach_high' ? 0.5 : 1,
        );
}

/// From when on another gallop than its own can move the metal of [k] in its
/// first beat, ms (for the beat it is written for); null: only from the second
/// one on, because its low is not there before that.
double? krachMovesFrom(KrachKick k) {
  k = k.held ?? k;
  final at = math.max(52.0, _lowFrom(_Curve(k.hit), k.beatMs, k));
  return at > 0.4 * k.beatMs ? null : at;
}

/// The most metal there is under a gallop that is not the kick's own.
const _full = 1.1;

/// The levels of a long kick with a [KrachGallop].
class _Moved {
  final KrachKick k;
  final KrachGallop gallop;
  final _Curve hit, roll;
  final double beatMs, harder;

  /// Its beats, ready to be read (null: its own).
  late final List<_Curve?> _beats;

  /// Until when the hit lasts.
  late final double _turns;

  /// Its metal where it is loudest.
  late final double _most;

  _Moved(this.k, this.gallop, this.hit, this.roll, this.beatMs, this.harder) {
    final own = k.roll.isEmpty ? [k.hit.last] : k.roll;
    final loud = own.reduce((a, b) => b.metal > a.metal ? b : a);
    final still = own.reduce((a, b) => b.metal < a.metal ? b : a);
    // (More of it than this only makes the clip fuller: it would not get quieter
    // when it gives way.)
    _most = math.min(
      loud.metal,
      gallop.beats.every((g) => g == null || g.own) ? 99 : _full,
    );
    final curve = own.length < 2 ? null : _Curve(own);
    final by = <(List<(double, double)>, bool, double), _Curve>{};
    _Curve make(KrachGiving g) => _Curve(
      _steadied(
        [
          if (g.own && k.roll.isNotEmpty)
            for (final p in k.roll)
              g.depth == 1
                  ? p
                  : _level(loud, still, p, p.ms, _part(_dbOf(p.metal), g.depth))
          else
            for (final (ms, db) in g.way)
              () {
                final at = ms <= _same
                    ? ms
                    : _same + (ms - _same) * (k.beatMs - _same) / (375 - _same);
                final color = curve?.read(at).$3 ?? loud.color;
                return _level(
                  loud,
                  still,
                  KrachAt(at, 0, 0, color),
                  at,
                  _part(db, g.depth),
                );
              }(),
        ],
        own,
        k,
        harder,
      ),
    );
    _beats = [
      for (final g in gallop.beats)
        g == null
            ? null
            : by.putIfAbsent((g.way, g.own, g.depth), () => make(g)),
    ];
    final rolls = k.roll.isNotEmpty;
    final usual = rolls && k.rollsFrom > 0
        ? math.min(beatMs, k.rollsFrom)
        : beatMs;
    final first = gallop.beats.first;
    final from = krachMovesFrom(k);
    _turns =
        first == null || first.own && rolls && first.depth == 1 || from == null
        ? usual
        : math.min(beatMs, k.hitStays ? from : _read(from));
  }

  double _dbOf(double metal) =>
      20 * math.log(math.max(metal / _most, 1e-3)) / math.ln10;

  /// [db] of a way of which there is only [depth].
  static double _part(double db, double depth) =>
      depth == 1 ? db : math.max(db, -40) * depth;

  /// The metal [db] under its loudest, and the low that belongs to it.
  KrachAt _level(KrachAt loud, KrachAt least, KrachAt p, double ms, double db) {
    final m = db <= -59 ? 0.0 : _most * _lin(db);
    final way = loud.metal - least.metal;
    final u = way < 1e-6
        ? 1.0
        : ((m - least.metal) / way).clamp(0.0, 1.0).toDouble();
    return KrachAt(ms, least.low + (loud.low - least.low) * u, m, p.color);
  }

  double get _fits => (beatMs - _same) / (k.beatMs - _same);

  /// Where [ms] of the kick as it is written are in this beat.
  double _read(double ms) => ms <= _same ? ms : _same + (ms - _same) * _fits;
  double _written(double ms) => ms <= _same ? ms : _same + (ms - _same) / _fits;

  _Curve? _curveOf(int beat) {
    final b = _beats[beat % _beats.length];
    return b ?? (k.roll.isEmpty ? null : roll);
  }

  bool _halfOf(int beat) =>
      gallop.beats[beat % gallop.beats.length]?.half ??
      k.halves.contains(beat % 8);

  (double, double, double) levels(double ms) {
    final timed = k.roll.isNotEmpty;
    final (a, b, c) = hit.read(k.hitStays || !timed ? ms : _written(ms));
    const joins = 12.0;
    if (ms < _turns - joins) return (a, b * harder, c);
    final u = ((ms - _turns) / joins + 1).clamp(0.0, 1.0);
    final at = (ms - beatMs) % beatMs, beat = ms ~/ beatMs;
    final now = _curveOf(beat);
    // (A kick without a roll stays as its hit ends.)
    var (d, e, f) = now == null ? (a, b, c) : now.read(_written(at));
    void mix((double, double, double) to, double by) {
      d += (to.$1 - d) * by;
      e += (to.$2 - e) * by;
      f += (to.$3 - f) * by;
    }

    if (now != null && _halfOf(beat)) {
      const over = 8.0;
      final past = at - beatMs / 2;
      final w = math.min(past / over + 1, (beatMs - at) / over);
      if (w > 0) mix(now.read(_written(past % beatMs)), math.min(1.0, w));
    }
    final next = _curveOf(beat + 1);
    const over = 8.0;
    if (!identical(next, now) && at > beatMs - over) {
      mix(next == null ? (a, b, c) : next.read(0), (at - beatMs) / over + 1);
    }
    e *= 1 + 0.09 * math.sin(2 * math.pi * (ms / beatMs / 2.7));
    if (u >= 1) return (d, e * harder, f);
    return (a + (d - a) * u, (b + (e - b) * u) * harder, c + (f - c) * u);
  }

  /// How much of its figure there is: it gives way as the metal does.
  double figureAt(double ms) {
    if (ms < _turns) return 1;
    final beat = ms ~/ beatMs, g = gallop.beats[beat % gallop.beats.length];
    if (g == null || g.own && g.depth == 1) return 1;
    return math.min(1, levels(ms).$2 / harder / _most);
  }
}

// ---- the strike

/// Before a hit closer than this, ms, a kick is quicker.
const _whole = 320.0;

/// The highest its loudest tone may stand when it sings, Hz: from there on up it is
/// a shriek.
const _singsTo = 1700.0;

/// The semitones the metal of [k] stands higher when it is to sing [sings] over its
/// note, [up] higher than written already: the same note an octave lower where that
/// would be too high.
double _singing(KrachKick k, double up, int sings) {
  if (sings == 0) return 0;
  var tone = const KrachTone(1000, db: -99);
  for (final t in k.metals.expand((m) => m.tones)) {
    if (t.db > tone.db) tone = t;
  }
  var by = sings;
  while (by > 0 && tone.hz * math.exp((up + by) * math.ln2 / 12) > _singsTo) {
    by -= 12;
  }
  // (An octave up it would be back where it is: the fifth under it.)
  return (by == 0 ? -5 : by).toDouble();
}

/// What of [x] is over the pole [by], taken twice.
Float64List _overPole(Float64List x, double by) {
  final o = Float64List(x.length);
  var l1 = 0.0, l2 = 0.0;
  for (var i = 0; i < x.length; i++) {
    l1 += by * (x[i] - l1);
    final h = x[i] - l1;
    l2 += by * (h - l2);
    o[i] = h - l2;
  }
  return o;
}

/// Makes the hit in [out] crisp ([KrachKick.crisp]), what came out of the clip where
/// [from] went in: half of what the clip added over 3 kHz goes, and the top is 3 dB
/// up for the first 10 ms and 3 dB down from there on.
void _crisp(Float64List out, Float64List from, double rate) {
  const clean = 0.5, cleanHz = 3000, topHz = 3500, up = 3.0, ms = 10;
  final n = out.length;
  final by = 1 - math.exp(-2 * math.pi * cleanHz / rate);
  final slow = 1 - math.exp(-1 / (0.012 * rate));
  final x = _overPole(out, by), y = _overPole(from, by);
  // How much of the metal's own top gets through, on average over a wave: what is
  // left is the clip's.
  var xy = 0.0, yy = 1e-9;
  final first = math.min(n, _half + (0.02 * rate).round());
  for (var i = _half; i < first; i++) {
    xy += slow * x[i] * y[i];
    yy += slow * y[i] * y[i];
  }
  for (var i = _half; i < n - _half; i++) {
    xy += slow * (x[i] * y[i] - xy);
    yy += slow * (y[i] * y[i] - yy);
    out[i] -= clean * (x[i] - xy / yy * y[i]);
  }
  final topBy = 1 - math.exp(-2 * math.pi * topHz / rate);
  final high = _lin(up), low = _lin(-up);
  var l1 = 0.0, l2 = 0.0;
  for (var i = _half; i < n - _half; i++) {
    l1 += topBy * (out[i] - l1);
    l2 += topBy * (l1 - l2);
    final t = (i - _half) * 1000 / rate, e = t / ms;
    final g = low + (high - low) * math.exp(-e * e);
    out[i] += (g - 1) * (out[i] - l2);
  }
}

/// From when to when a long kick goes over from its hit to its body, seconds.
const _hitTo = 0.05, _bodyFrom = 0.08;

/// How much is made of its hit, seconds: a little more, its end is closed.
const _hitMade = 0.09;

/// How far the copies of a body that buzzes swing, against those of the hit: just
/// enough for it to live.
const _bodySwings = 0.15;

/// Strikes [k]. [follows]: how much of the way its metal goes along when the
/// kick is on another note than the bass of the song. A long
/// kick breathes with the beat of the edit, counted from its hit; [gallop]:
/// how, in place of its own way (a long one only).
Float32List strikeKrach(
  BeatStrike s,
  KrachKick k, {
  double follows = 1,
  KrachGallop? gallop,
}) {
  final long = k.held ?? k;
  if (!s.calm || !s.held || !long.hums || long.metals.first.hard > 0) {
    return _strikeKrach(s, k, follows: follows, gallop: gallop);
  }
  // The rough metal is what makes the hit bite, but held on it is only static. So
  // a long one is struck twice, and goes over from the one to the other. (Of the
  // hit only as much is made as is heard of it.)
  final hit = _strikeKrach(
    s,
    k,
    follows: follows,
    gallop: gallop,
    upTo: (_hitMade * s.sr).round(),
  );
  final body = _strikeKrach(s, k, follows: follows, gallop: gallop, hums: true);
  final from = _hitTo * s.sr, joins = (_bodyFrom - _hitTo) * s.sr;
  for (var i = 0; i < hit.length ~/ 2 && i < from + joins; i++) {
    final u = math.max(0.0, (i - from) / joins), w = u * u * (3 - 2 * u);
    for (var j = 2 * i; j < 2 * i + 2; j++) {
      body[j] = hit[j] + w * (body[j] - hit[j]);
    }
  }
  return body;
}

/// One strike of [k] as it is, or as the body of a long one that [hums].
Float32List _strikeKrach(
  BeatStrike s,
  KrachKick k, {
  required double follows,
  KrachGallop? gallop,
  bool hums = false,
  int? upTo,
}) {
  // (From here on all goes by what is really played, also how steady its low is
  // when it is struck harder.)
  if (s.held) k = k.held ?? k;
  s.check();
  final n = math.min(s.frames, upTo ?? s.frames), sr = s.sr;
  final rate = sr * _over;
  final home = foldHome(s.homeHz, lowest: _lowest);
  final hz = home * math.exp(s.interval * math.ln2 / 12);
  final by = math.exp(
    (s.interval * follows + _singing(k, s.interval * follows, s.sings)) *
        math.ln2 /
        12,
  );
  final beatMs = s.beat * 1000;
  final room = s.cut.beats * beatMs;
  final hurry = s.held || room >= _whole
      ? 1.0
      : math.pow(math.max(0.2, room / _whole), -k.quick).toDouble();
  final bent = s.held && s.bend != KickBend.none;
  final move = k.move;

  final harder = _lin((k.shapely ? 1.2 : 1.5) * s.stepUp);
  final crisp = s.calm && k.crisp && !hums;
  if (s.calm && s.sings != 0) k = _calmed(k, hz, by, harder);

  // The curves: where the hit ends and the beats of a long kick start.
  final rolls = k.roll.isNotEmpty || k.held != null;
  final hit = _Curve(k.hit);
  final top = k.shapely ? k.top * _lin(-0.65 * s.stepUp) : k.top;
  final roll = rolls && s.held ? _Curve(_steady(k, harder)) : hit;

  // Of a kick cut short that only roars at first, the roar is cut as well: its
  // low has to come while there is still some room for it. (What rings first is
  // heard first: under the low it would be gone.)
  final lead = math.max(
    room * (k.waits + 0.96 * math.max(0, s.cut.beats - 1 / 3)),
    k.ring == null ? 0.0 : math.min(35.0, 0.45 * room),
  );
  final from = hurry > 1 && s.cut.beats < 1 ? _lowFrom(hit, beatMs, k) : 0.0;
  final squeezed = from > lead * hurry;
  double onWay(double ms) => !squeezed
      ? ms * hurry
      : ms < lead
      ? ms * from / lead
      : from + (ms - lead) * hurry;
  final turns = k.rollsFrom > 0 ? math.min(beatMs, k.rollsFrom) : beatMs;
  final fits = (beatMs - _same) / (k.beatMs - _same);
  double written(double ms) =>
      !rolls || ms <= _same ? ms : _same + (ms - _same) / fits;
  final moves = s.held && gallop != null
      ? _Moved(k, gallop, hit, roll, beatMs, harder)
      : null;
  (double, double, double) levels(double ms) {
    if (moves != null) return moves.levels(ms);
    ms = onWay(ms);
    final (a, b, c) = hit.read(k.hitStays ? ms : written(ms));
    const joins = 12.0;
    if (!rolls || !s.held || ms < turns - joins) return (a, b * harder, c);
    final u = ((ms - turns) / joins + 1).clamp(0.0, 1.0);
    final at = (ms - beatMs) % beatMs;
    var (d, e, f) = roll.read(written(at));
    if (k.halves.isNotEmpty && k.halves.contains(ms ~/ beatMs % 8)) {
      // From its half on, the beat starts over.
      const over = 8.0;
      final past = at - beatMs / 2;
      final w = math.min(past / over + 1, (beatMs - at) / over);
      if (w > 0) {
        final (x, y, z) = roll.read(written(past % beatMs));
        final by = math.min(1.0, w);
        d += (x - d) * by;
        e += (y - e) * by;
        f += (z - f) * by;
      }
    }
    // (No beat is quite as rough as the one before it.)
    e *= 1 + 0.09 * math.sin(2 * math.pi * (ms / beatMs / 2.7));
    if (u >= 1) return (d, e * harder, f);
    return (a + (d - a) * u, (b + (e - b) * u) * harder, c + (f - c) * u);
  }

  // How far the low is ahead of the metal by its fall. The metal starts that
  // much further on, so that they are together when the fall is over: then the
  // metal sits at the same place of the low on every note.
  double fallAt(double ms) => k.fall.isEmpty
      ? 0
      : math.exp(math.ln2 / 12 * (_along(k.fall, onWay(ms)) - k.fall.last.$2)) -
            1;
  var ahead = k.lowAt;
  if (k.fall.isNotEmpty) {
    for (var ms = 0.05; onWay(ms) < k.fall.last.$1; ms += 0.1) {
      ahead += fallAt(ms) * hz * 0.0001;
    }
  }
  double bendAt(double ms) =>
      !bent ? 0 : math.exp(math.ln2 / 12 * s.bend.at(ms / 1000 / s.beat)) - 1;

  final copies = move.copies;
  final placeL = [
    for (final m in k.metals) _places(m, move, false, hums: hums),
  ];
  final placeR = [for (final m in k.metals) _places(m, move, true, hums: hums)];
  final loud = 1 / math.sqrt(copies + move.still * move.still);

  // Where every copy is at the start of a step of the curves, and how far it
  // moves in one sample: left, then right.
  final lateAt = Float64List(2 * (copies + 1));
  final lateBy = Float64List(2 * (copies + 1));
  final lateTo = Float64List(2 * (copies + 1));
  double late(double ms, int v, bool right) {
    if (v == 0) return 0;
    final beats = ms / beatMs;
    final turn =
        beats * move.rate +
        move.start +
        (v - 1) / copies -
        (right ? move.sides : 0);
    return move.swing /
            1000 *
            hz *
            _swingAt(beats, v) *
            math.sin(2 * math.pi * turn) +
        (move.strays > 0
            ? move.strays / 1000 * hz * _strayAt(ms * hz / 1000, v, right)
            : 0);
  }

  // The same for the metals of the figure: one still copy, in the middle.
  final figure = s.held ? k.figure : null;
  final onF = <Float64List>[], shareF = <double>[], shareFBy = <double>[];
  List<double> plays(double ms) {
    final o = List.filled(figure?.metals.length ?? 0, 0.0);
    figure?.at(ms / beatMs, beatMs, o);
    final gone = moves?.figureAt(ms) ?? 1;
    // (The hit is over first.)
    final comes = ((ms - _same) / 60).clamp(0.0, 1.0);
    return [for (final x in o) x * comes * gone];
  }

  // The waves that are read in this step, with their share.
  final onL = <Float64List>[], onR = <Float64List>[];
  final atL = <List<double>>[], atR = <List<double>>[];
  final share = <double>[], shareBy = <double>[], swings = <double>[];
  final found = <(int, int), _Wave>{};
  void reads(
    double c0,
    double c1,
    double bend,
    List<double> p0,
    List<double> p1,
  ) {
    onF.clear();
    shareF.clear();
    shareFBy.clear();
    onL.clear();
    onR.clear();
    atL.clear();
    atR.clear();
    share.clear();
    shareBy.clear();
    swings.clear();
    // While its note bends, the metal stays where it is: it is read from the
    // waves of the two notes next to it. (The one tone of a hard metal goes over
    // to the next place where it is in tune.)
    final semis = bent ? 12 * math.log(1 + bend) / math.ln2 : 0.0;
    final note = semis.floor(), up = semis - note;
    for (var i = 0; i < p0.length; i++) {
      if (p0[i] <= 0 && p1[i] <= 0) continue;
      for (final (st, w) in [(note, 1 - up), (note + 1, up)]) {
        if (w < 1e-6) continue;
        final wave = found[(-1 - i, st)] ??= _waveOf(
          figure!.metals[i],
          move,
          st == 0 ? hz : hz * math.exp(st * math.ln2 / 12),
          by,
          s.take,
          hums: hums,
        );
        onF.add(wave.left);
        shareF.add(p0[i] * w);
        shareFBy.add((p1[i] - p0[i]) * w / _step);
      }
    }
    for (var i = 0; i < k.metals.length; i++) {
      double of(double c) => math.max(0, 1 - (c - i).abs());
      final a = of(c0), b = of(c1);
      if (a <= 0 && b <= 0) continue;
      for (final (st, w) in [(note, 1 - up), (note + 1, up)]) {
        if (w < 1e-6) continue;
        final wave = found[(i, st)] ??= _waveOf(
          k.metals[i],
          move,
          st == 0 ? hz : hz * math.exp(st * math.ln2 / 12),
          by,
          s.take,
          hums: hums,
        );
        onL.add(wave.left);
        onR.add(wave.right);
        atL.add(placeL[i]);
        atR.add(placeR[i]);
        share.add(a * w * loud);
        shareBy.add((b - a) * w * loud / _step);
        swings.add((hums ? _bodySwings : 1) * k.metals[i].swings);
      }
    }
  }

  // The ring: where in its wave each tone is, its way in one step of the clip,
  // and its level on both sides at the start and at the end of a step of the
  // curves.
  final ring = k.ring;
  final modes = ring?.modes ?? const <KrachMode>[];
  // (Before a close hit it is shorter too, or a row of short kicks would ring
  // like a tune. But not as much shorter as the rest: it needs some time to be a
  // tone.)
  final soon = math.sqrt(hurry);
  final rings = ring == null ? 0.0 : ring.ms / soon;
  final backs = ring == null ? 0.0 : math.max(rings, ring.to / soon);
  final modeAt = Float64List.fromList([for (final m in modes) m.turn]);
  final modeBy = [for (final m in modes) m.hz * ring!.tune * by / rate];
  final right = [for (final m in modes) _lin(m.right)];
  final level = Float64List(modes.length), levelBy = Float64List(modes.length);

  final count = n * _over;
  final outL = Float64List(count + 2 * _half);
  final outR = Float64List(count + 2 * _half);
  final inL = crisp ? Float64List(outL.length) : outL;
  final inR = crisp ? Float64List(outR.length) : outR;
  final grind = k.grind;
  final still = move.still;
  final perStep = hz / rate;
  var way = ahead - ahead.floorToDouble(); // of the metal
  var low = k.lowAt - k.lowAt.floorToDouble(), knockAt = 0.0;
  for (var j = 0; j < lateTo.length; j++) {
    lateTo[j] = late(0, j >> 1, j.isOdd);
  }
  var (d0, m0, c0) = levels(0);
  var f0 = fallAt(0), b0 = bendAt(0);
  var p0 = plays(0);

  // The filters: the sag behind the first clip, the ring, and the low part of
  // the sides.
  final sag = grind == null ? 0.0 : math.exp(-2 * math.pi * grind.cut / rate);
  final ringBy = 2 * math.sin(math.pi * 15700 / rate);
  final monoBy = 1 - math.exp(-2 * math.pi * k.monoHz / rate);
  final hissBy = 1 - math.exp(-2 * math.pi * k.hissHz / rate);
  final topBy = k.hissTop <= 0
      ? 1.0
      : 1 - math.exp(-2 * math.pi * k.hissTop / rate);
  var gl = 0.0, gr = 0.0, sl = 0.0, sr1 = 0.0, hl = 0.0, hr = 0.0;
  var r1 = 0.0, r2 = 0.0, q1 = 0.0, q2 = 0.0, w1 = 0.0, w2 = 0.0;
  var pl = 0.0, pr = 0.0, h1 = 0.0, h2 = 0.0, noise = 0.0, before = 0.0;
  final hiss = KickNoise(k.metals.first.seed + 101);
  final knocks = k.knock > 0 ? 2.2 * k.knockMs : 0.0;
  final hisses = k.hiss > 0 ? 5 * k.hissMs : 0.0;
  final rub = KickNoise(k.metals.first.seed + 211);
  final rubBy = 1 - math.exp(-2 * math.pi * k.rubHz / rate);
  final rubCut = 1 - math.exp(-2 * math.pi * 250 / rate);
  var rubAt = 0.0, u1 = 0.0, u2 = 0.0, u3 = 0.0, x1 = 0.0, x2 = 0.0;
  const inv = 1 / _clip;
  final rise = k.rise, riseAt = k.riseAt;
  final under = _clip / (1 + rise);

  for (var i = 0; i < count; i += _step) {
    final t0 = i * 1000 / rate, t1 = (i + _step) * 1000 / rate;
    final (d1, m1, c1) = levels(t1);
    final f1 = fallAt(t1), b1 = bendAt(t1);
    final p1 = plays(t1);
    reads(c0, c1, b0, p0, p1);
    for (var v = 0; v <= copies; v++) {
      for (var side = 0; side < 2; side++) {
        final j = 2 * v + side;
        final a = lateTo[j], b = late(t1, v, side > 0);
        lateAt[j] = a;
        lateTo[j] = b;
        lateBy[j] = (b - a) / _step;
      }
    }
    final open = k.opensMs <= 0
        ? k.wide
        : k.wide * math.min(1.0, onWay(t0) / k.opensMs);
    final waves = onL.length;
    final ringing = ring != null && t0 < backs;
    var back = 1.0, backBy = 0.0;
    if (ringing) {
      back = ring.metalAt(t0 * soon);
      backBy = (ring.metalAt(t1 * soon) - back) / _step;
      for (var q = 0; q < modes.length; q++) {
        level[q] = ring.modeAt(modes[q], t0 * soon);
        levelBy[q] = (ring.modeAt(modes[q], t1 * soon) - level[q]) / _step;
      }
    }
    final early = t0 < knocks || t0 < hisses;
    final end = math.min(_step, count - i);
    for (var j = 0; j < end; j++) {
      final u = j / _step;
      final d = d0 + (d1 - d0) * u, m = m0 + (m1 - m0) * u;
      var l = 0.0, r = 0.0;
      for (var w = 0; w < waves; w++) {
        final a = onL[w], b = onR[w], pa = atL[w], pb = atR[w];
        final far = swings[w];
        var x = still * _read(a, way + pa[0]);
        var y = still * _read(b, way + pb[0]);
        for (var v = 1; v <= copies; v++) {
          final q = 2 * v;
          x += _read(a, way + pa[v] - far * lateAt[q] - far * lateBy[q] * j);
          y += _read(
            b,
            way + pb[v] - far * lateAt[q + 1] - far * lateBy[q + 1] * j,
          );
        }
        final g = share[w] + shareBy[w] * j;
        l += g * x;
        r += g * y;
      }
      if (ringing) {
        final g = back + backBy * j;
        l *= g;
        r *= g;
        for (var q = 0; q < modes.length; q++) {
          final g = level[q] + levelBy[q] * j;
          l += g * _read(_sine, modeAt[q]);
          r += g * right[q] * _read(_sine, modeAt[q] + modes[q].apart);
          modeAt[q] += modeBy[q];
          if (modeAt[q] >= 1) modeAt[q] -= 1;
        }
      }
      if (grind != null) {
        final base = d * _read(_sine, low + grind.ahead);
        final a = _hard * (base + grind.metal * l);
        final b = _hard * (base + grind.metal * r);
        final ca = _clipped(gl, a), cb = _clipped(gr, b);
        gl = a;
        gr = b;
        hl = sag * (hl + ca - sl);
        sl = ca;
        hr = sag * (hr + cb - sr1);
        sr1 = cb;
        l = hl;
        r = hr;
        if (grind.ring > 0) {
          r2 += ringBy * r1;
          r1 += ringBy * (l - r2 - _ringLoss * r1);
          q2 += ringBy * q1;
          q1 += ringBy * (r - q2 - _ringLoss * q1);
          l += grind.ring * (r2 - l);
          r += grind.ring * (q2 - r);
        }
      }
      // The lows of the metal go to the middle.
      final mid = (l + r) / 2;
      var side = (l - r) / 2;
      w1 += monoBy * (side - w1);
      side -= w1;
      w2 += monoBy * (side - w2);
      side = (side - w2) * open;

      var v = _topped(d * _read(_sine, low), k.lowTop);
      for (var w = 0; w < onF.length; w++) {
        v += (shareF[w] + shareFBy[w] * j) * _read(onF[w], way);
      }
      if (k.rub > 0) {
        if ((i + j) % _over == 0) rubAt = rub.next();
        u1 += rubBy * (rubAt - u1);
        u2 += rubBy * (u1 - u2);
        u3 += rubCut * (u2 - u3);
        v += k.rub * v.abs() * math.exp(-onWay(t0) / k.rubMs) * (u2 - u3);
      }
      if (early) {
        final at = t0 + j * 1000 / rate;
        if (at < knocks) {
          final e = at / k.knockMs;
          v -= k.knock * math.exp(-e * e * e) * math.cos(2 * math.pi * knockAt);
          knockAt +=
              k.knockHz * (1 + k.knockUp * math.exp(-at / k.knockUpMs)) / rate;
        }
        if (at < hisses) {
          final part = (i + j) % _over;
          if (part == 0) {
            before = noise;
            noise = hiss.next();
          }
          final x = before + (noise - before) * part / _over;
          h1 += hissBy * (x - h1);
          h2 += hissBy * (x - h1 - h2);
          final e = at / k.hissMs;
          x1 += topBy * (x - h1 - h2 - x1);
          x2 += topBy * (x1 - x2);
          v += k.hiss * math.exp(-e * e) * x2;
        }
      }
      final a = _topped(inv * (v + m * (mid + side)), top);
      final b = _topped(inv * (v + m * (mid - side)), top);
      if (crisp) {
        inL[i + j + _half] = a;
        inR[i + j + _half] = b;
      }
      if (rise > 0) {
        outL[i + j + _half] = under * _clippedOver(pl, a, rise, riseAt);
        outR[i + j + _half] = under * _clippedOver(pr, b, rise, riseAt);
      } else {
        outL[i + j + _half] = _clip * _clipped(pl, a);
        outR[i + j + _half] = _clip * _clipped(pr, b);
      }
      pl = a;
      pr = b;
      final more = 1 + b0 + (b1 - b0) * u;
      final falls = f0 + (f1 - f0) * u;
      way += perStep * more;
      if (way >= 1) way -= 1;
      low += perStep * (more + falls);
      if (low >= 1) low -= 1;
    }
    (d0, m0, c0, f0, b0, p0) = (d1, m1, c1, f1, b1, p1);
  }

  if (crisp) {
    _crisp(outL, inL, rate.toDouble());
    _crisp(outR, inR, rate.toDouble());
  }

  // ---- back to one step per sample
  // (Past its end it goes on as it was, or the last samples would sink.)
  for (var i = count + _half; i < outL.length; i++) {
    outL[i] = outL[count + _half - 1];
    outR[i] = outR[count + _half - 1];
  }
  final mid = Float64List(n), side = Float64List(n);
  for (var i = 0; i < n; i++) {
    final c = i * _over + _half;
    var l = _fir[0] * outL[c], r = _fir[0] * outR[c];
    for (var j = 1; j <= _half; j++) {
      final h = _fir[j];
      l += h * (outL[c - j] + outL[c + j]);
      r += h * (outR[c - j] + outR[c + j]);
    }
    mid[i] = (l + r) / 2;
    side[i] = (l - r) / 2;
  }

  // A kick before a close one leaves a little air in front of it. (Closed
  // twice: the end of the strike takes the middle of its last wave out, which
  // must not be left in the air.)
  final air = !s.held && s.cut.beats < 1 ? _airOf(room) : 0.0;
  final shuts = air > 0 ? (room - air) * sr / 1000 : double.infinity;
  final fade = 0.006 * sr;
  double open(int i) => i >= shuts
      ? 0
      : 0.5 - 0.5 * math.cos(math.pi * math.min(1, (shuts - i) / fade));
  final closes = air > 0 ? math.max(0, (shuts - fade).ceil()) : n;
  for (var i = closes; i < n; i++) {
    mid[i] *= open(i);
    side[i] *= open(i);
  }
  final out = _finish(
    mid,
    side,
    sr,
    // (A higher one is louder to the ear.)
    0.89 *
        _lin(
          (k.levelDb - 0.1 * s.interval).clamp(-0.9, math.max(0.0, k.levelDb)),
        ),
  );
  for (var i = closes; i < n; i++) {
    out[2 * i] *= open(i);
    out[2 * i + 1] *= open(i);
  }
  return out;
}

/// The sides are kept out of what is under this, Hz.
const _monoHz = 120.0;

/// The last step of a strike. As [finishStrike], but the DC goes out far more
/// slowly: that one lets the flat top of a wave of this low sag by a quarter.
Float32List _finish(Float64List mid, Float64List side, int sr, double peak) {
  final n = mid.length;
  final out = Float32List(2 * n);
  final dc = math.exp(-2 * math.pi * 0.8 / sr);
  final sk = 1 - math.exp(-2 * math.pi * _monoHz * 1.5 / sr);
  final fade = math.min(n, math.max(1, (0.002 * sr).round()));
  var mx = 0.0, my = 0.0, l1 = 0.0, l2 = 0.0, top = 1e-9;
  for (var i = 0; i < n; i++) {
    my = mid[i] - mx + dc * my;
    mx = mid[i];
    var s = side[i];
    l1 += sk * (s - l1);
    s -= l1;
    l2 += sk * (s - l2);
    s -= l2;
    final left = n - 1 - i;
    final g = left < fade ? left / fade : 1.0;
    out[2 * i] = _held(my + s) * g;
    out[2 * i + 1] = _held(my - s) * g;
    top = math.max(top, math.max(out[2 * i].abs(), out[2 * i + 1].abs()));
  }
  for (var i = 0; i < 2 * n; i++) {
    out[i] *= peak / top;
  }
  return out;
}

/// How fast the ring dies away.
const _ringLoss = 1 / 6;

/// How much air there is before the next hit when that is [room] ms away, ms.
double _airOf(double room) => math.min(24, 0.16 * room);

/// The wave [w] at [x] of it (-4 or more), on a straight line between two
/// points.
@pragma('vm:prefer-inline')
double _read(Float64List w, double x) {
  final p = (x + 4) * _size;
  final i = p.toInt(), at = i & (_size - 1);
  final a = w[at];
  return a + (w[at + 1] - a) * (p - i);
}
