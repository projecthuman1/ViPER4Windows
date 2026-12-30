// What a kick with a sound of its own is made of: the description every such
// kick gives of itself (how it is struck, how long it lasts, how it sits in
// the mix, which grooves it plays) and the few steps all of them share.
//
// A style owns a list of these kicks, its flavors ([KickFlavor]). The
// planner and the mixer ask the flavor and never the style. The synths are
// one file per style and import only this one.

import 'dart:math' as math;
import 'dart:typed_data';

/// How far the next hit is, in kick beats. A few steps only, because it is
/// part of the key under which a struck kick is kept.
enum KickCut {
  double(2),
  whole(1),
  half(1 / 2),
  third(1 / 3),
  quarter(1 / 4),
  sixth(1 / 6),
  eighth(1 / 8);

  final num beats;
  const KickCut(this.beats);

  /// The longest one that fits into [room] kick beats (the shortest where
  /// none does).
  static KickCut of(num room) =>
      values.firstWhere((c) => c.beats <= room + 0.03, orElse: () => eighth);
}

/// Where the low note of a held kick goes, in semitones over kick beats.
/// Only the low note moves; the middle and the top stay where they are.
enum KickBend {
  none([]),

  /// One semitone up in the first beat, then steady.
  up([(0.6, 0), (1.0, 1)]),

  /// One up, then two under the note, then steady.
  upDown([(0.6, 0), (1.0, 1), (1.1, 1), (1.5, -2)]),

  /// The two halves of a dive over a bar: five semitones down over two
  /// beats, and five more.
  dive([(0.15, 0), (2.0, -5)]),
  diveOn([(0.0, -5), (2.0, -10)]);

  /// (Kick beats after the hit, semitones), straight lines between.
  final List<(double, double)> points;
  const KickBend(this.points);

  /// The bend [beats] kick beats after the hit, semitones.
  double at(double beats) {
    if (points.isEmpty) return 0;
    if (beats <= points.first.$1) return points.first.$2;
    for (var i = 1; i < points.length; i++) {
      final (t1, v1) = points[i];
      if (beats < t1) {
        final (t0, v0) = points[i - 1];
        return v0 + (v1 - v0) * (beats - t0) / (t1 - t0);
      }
    }
    return points.last.$2;
  }
}

/// One hit, as a flavor is asked for it.
class BeatStrike {
  /// The note of the bar, in any octave: the flavor folds it into its own
  /// ([foldHome] with [KickFlavor.lowest]).
  final double homeHz;

  /// Semitones over the home note, added after the folding and never folded
  /// back: 12 is an octave up.
  final int interval;

  /// Seconds per kick beat, and seconds to render.
  final double beat, sec;
  final int sr;

  /// 0 to 3: hits that are not quite alike. Their grit, never their note.
  final int take;

  /// 0 to 2: a harder one.
  final int stepUp;

  /// 0 to [KickFlavor.variations] - 1: another tone of the same flavor.
  final int variation;

  /// How far the next hit is. A kick before a close one is the same kick cut
  /// short, not a squeezed one; a flavor may still make its first part
  /// shorter or brighter here.
  final KickCut cut;

  /// Semitones over its note its metal sings, for a kick that can do that by itself
  /// ([KickFlavor.singsItself]): its low stays on the note.
  final int sings;

  /// Whether KRACH is struck as it is now: a crisp hit, a long one that turns into a
  /// buzz on its low note, and one that sings without crying out. Off: as it was
  /// before.
  final bool calm;

  /// Whether KRACH is struck through its chain of clips (with [calm]).
  final bool driven;

  /// A long kick: the same hit, then its sound held for all of [sec],
  /// steady, with no new hit and no pumping.
  final bool held;
  final KickBend bend;

  const BeatStrike({
    required this.homeHz,
    this.interval = 0,
    required this.beat,
    required this.sec,
    this.sr = 44100,
    this.take = 0,
    this.stepUp = 0,
    this.variation = 0,
    this.cut = KickCut.whole,
    this.held = false,
    this.sings = 0,
    this.calm = true,
    this.driven = true,
    this.bend = KickBend.none,
  });

  int get frames => math.max(64, (sec * sr).round());

  /// The same with [calm] and [driven] off.
  BeatStrike get asItWas => BeatStrike(
    homeHz: homeHz,
    interval: interval,
    beat: beat,
    sec: sec,
    sr: sr,
    take: take,
    stepUp: stepUp,
    variation: variation,
    cut: cut,
    sings: sings,
    calm: false,
    driven: false,
    held: held,
    bend: bend,
  );

  /// The same with [driven] off.
  BeatStrike get electric => BeatStrike(
    homeHz: homeHz,
    interval: interval,
    beat: beat,
    sec: sec,
    sr: sr,
    take: take,
    stepUp: stepUp,
    variation: variation,
    cut: cut,
    sings: sings,
    calm: calm,
    driven: false,
    held: held,
    bend: bend,
  );

  void check() {
    if (!homeHz.isFinite ||
        homeHz <= 0 ||
        !beat.isFinite ||
        beat <= 0 ||
        !sec.isFinite ||
        sec <= 0 ||
        sr < 22050) {
      throw ArgumentError('Invalid kick settings');
    }
  }
}

/// Strikes one hit: stereo interleaved, 2 x [BeatStrike.frames] long, the hit
/// at sample 0, peak 0.89 (or as much more as [KickFlavor.gainDb] takes away
/// again), no DC, closed at its end, mono in the low end.
/// The same strike gives the same samples. Every shorter piece of it, from
/// its start, is a whole kick too: the next hit cuts it anywhere.
typedef StrikeFn = Float32List Function(BeatStrike s);

/// [hz] in the octave that starts at [lowest], which is a note: one that is
/// a little flat, as the songs are that are not tuned to 440 Hz, is still
/// that note and not the one an octave up.
double foldHome(double hz, {required double lowest}) {
  if (!hz.isFinite || hz <= 0) return lowest;
  lowest *= 0.9715; // (half a semitone)
  while (hz >= lowest * 2) {
    hz /= 2;
  }
  while (hz < lowest) {
    hz *= 2;
  }
  return hz;
}

/// The last step of every strike: takes the DC out, keeps the sides out of
/// the low end ([monoBelow] Hz), closes the end over [close] seconds and sets
/// the peak.
Float32List finishStrike(
  Float64List mid,
  Float64List side,
  int sr, {
  double monoBelow = 150,
  double peak = 0.89,
  double close = 0.002,
}) {
  final n = mid.length;
  final out = Float32List(2 * n);
  // One-pole high-pass far under the note for the DC, two for the sides.
  final dc = math.exp(-2 * math.pi * 4 / sr);
  final sk = 1 - math.exp(-2 * math.pi * monoBelow * 1.5 / sr);
  var mx = 0.0, my = 0.0, l1 = 0.0, l2 = 0.0, top = 1e-9;
  final fade = math.min(n, math.max(1, (close * sr).round()));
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
    final l = (my + s) * g, r = (my - s) * g;
    out[2 * i] = l;
    out[2 * i + 1] = r;
    top = math.max(top, math.max(l.abs(), r.abs()));
  }
  final g = peak / top;
  for (var i = 0; i < 2 * n; i++) {
    out[i] *= g;
  }
  return out;
}

/// The same noise for the same [seed], on every computer.
class KickNoise {
  int _s;
  KickNoise(int seed) : _s = (seed * 2654435761 + 1013904223) & 0x7fffffff {
    if (_s == 0) _s = 1;
  }

  /// -1 to 1.
  double next() {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return ((_s >> 8) & 0x3fffff) / 0x1fffff - 1;
  }
}

/// How long a flavor's kick is, in kick beats.
class KickLen {
  /// The longest it rings while nothing follows, its length before a longer
  /// gap or a silence, and that of a single key.
  final double most, rest, tap;

  /// A hit that was to end a little before the next one rings on up to it if
  /// it would last at least this much of the way.
  final double fill;

  /// Where on a half beat with more than this much room the bass comes in
  /// early (the tekk kicks only); null: never.
  final double? earlyFrom;

  /// The fades where the next kick cuts it, where nothing starts there, and
  /// of an edit's last kick, seconds (the last: a share of its length).
  final double fade, stopFade, lastFade;

  /// Whether a hit its rhythm cuts short rings on all the same where the kicks
  /// stop, so that there is no hole behind it: over more than [most], it is as
  /// long as [rest]. (A held one is as long as it is written.)
  final bool ringsOut;

  /// Whether the held steps of its rhythms are long kicks: they may ring on
  /// over the bar line, are struck again where the chord changes there, and
  /// sit in the mix as long kicks do.
  final bool longHolds;

  const KickLen({
    this.most = 2,
    this.rest = 1,
    this.tap = 1,
    this.fill = 0.7,
    this.earlyFrom,
    this.fade = 0.003,
    this.stopFade = 0.02,
    this.lastFade = 0.5,
    this.ringsOut = false,
    this.longHolds = false,
  });
}

/// The ducking up to which [KickMixRule.songDuck] counts
/// ([ZaagOptions.sidechain]).
const kUsualDuck = 0.75;

/// How a flavor sits in the mix.
class KickMixRule {
  /// How much further than the style's older kick its hits stand over the
  /// song, and its mids over the voice before they are cut for it, dB; null:
  /// as every other kick.
  final double? leadDb, midDb;

  /// The furthest the level by ear moves it, dB; how much of its duck the
  /// song keeps up to the next kick (0 to 1); how much louder its drops are
  /// mastered; how deep the drums may dip into it; how far a long one may
  /// stand over the song, dB.
  final double corrMaxDb, duckStay, masterDb, roomDb, overDb;

  /// How much of the duck its hits between the beats have (0 to 1). A kick
  /// that comes on every half beat wants 1: the song would swell up under
  /// every second one.
  final double offDuck;

  /// Where the kicks pause in a drop, how far under the drop the song comes
  /// up to until the next one, dB to the ear; null: it stays where it is,
  /// however far under the kicks that may be.
  final double? gapUnder;

  /// How much the claps and hats of the style are turned under its kicks, dB
  /// (0 or less): a kick whose own noise already fills the time between two
  /// hits needs little of them.
  final double kitDb;

  /// How much further back the middle of a long kick of its rhythm stands
  /// where somebody sings, dB.
  final double sungDb;

  /// How much further back than under other kicks the song stands for as long
  /// as a drop of these lasts, under them and between them, dB (the singing
  /// stays where it is); and where its low end stops meanwhile, Hz (0: where it
  /// always does).
  final double songDownDb, songHpHz;

  /// How much wider it is under them, over 300 Hz, dB.
  final double sideDb;

  /// How loud kick and song of the drops are pressed together, LUFS; null:
  /// the limiter alone, as every other mix. (What is around them stays as
  /// loud as it is without.)
  final double? pressK;

  /// How much of their duck the song over 250 Hz has, also under a long one (0
  /// to 1). A kick that opens for a moment and shuts again wants 0: the song
  /// would come up in every gap. (Who asks for more ducking than
  /// [kUsualDuck] gets that, with any kick.)
  final double songDuck;

  /// How far the song may stand over them where somebody sings, dB over 300 to
  /// 4000 Hz (see [levelSinging]); how far they stay under the song outside the
  /// drops, dB (see [kicksUnderSong]); null: as it comes.
  final double? songOver, breakUnder;

  /// Whether the song makes room for them in a way of its own.
  bool get shapesSong => songDownDb != 0 || songHpHz > 0 || sideDb > 0;

  const KickMixRule({
    this.leadDb,
    this.midDb,
    this.corrMaxDb = 3,
    this.duckStay = 0,
    this.masterDb = 0,
    this.roomDb = 3,
    this.overDb = 0,
    this.offDuck = 0.6,
    this.gapUnder,
    this.kitDb = 0,
    this.sungDb = 0,
    this.songDownDb = 0,
    this.songHpHz = 0,
    this.sideDb = 0,
    this.pressK,
    this.songDuck = 1,
    this.songOver,
    this.breakUnder,
  });
}

/// The grid of a flavor's own grooves: 24 ticks to a kick beat, which holds
/// 16ths (6), triplets (8), 32nds (3) and sixths (4) exactly.
const kTicksPerBeat = 24, kTicksPerBar = 96;

class KickStep {
  /// Where in its kick bar (four kick beats), 0 to 95.
  final int tick;

  /// Semitones over the bar's note.
  final int rise;

  /// Its level, 0 to 1.
  final double gain;

  /// Its own length in kick beats (then silence, or its hold); null: it rings
  /// until the next hit, as [KickLen] says.
  final double? beats;

  /// A long kick of [beats] kick beats, with this bend.
  final bool held;
  final KickBend bend;

  /// Another tone of the flavor for this hit; null: the drop's own.
  final int? variation;

  const KickStep(
    this.tick, {
    this.rise = 0,
    this.gain = 1,
    this.beats,
    this.held = false,
    this.bend = KickBend.none,
    this.variation,
  });
}

/// One kick bar, written in 16ths (0 to 15.99; 8.67 is a triplet).
List<KickStep> bar16(List<num> at) => [
  for (final s in at) KickStep((s * 6).round()),
];

/// A rhythm of a flavor over a phrase.
class KickGroove {
  final String id;

  /// 1, 2, 4 or 8 kick bars that repeat, without the fills.
  final List<List<KickStep>> bars;

  /// What may stand in for the last bar of 8 kick bars, and for the last bar
  /// of 16 or of the drop. An empty bar is a stop.
  final List<List<KickStep>> smallFills, bigFills;

  /// What a drop that starts with it plays in its first bar; null: the first
  /// of [bars].
  final List<KickStep>? opens;

  const KickGroove(
    this.id,
    this.bars, {
    this.opens,
    this.smallFills = const [],
    this.bigFills = const [],
  });
}

/// What is known about a song when its kick is chosen.
class SongFacts {
  /// The kick tempo, BPM, and the note its kicks stand on most, Hz (any
  /// octave).
  final double kickBpm, homeHz;

  /// 0 to 1: how full its loud parts are, how much of it is sung, how clear
  /// its bass line is, and how bright it is.
  final double energy, vocals, bassClarity, brightness;
  final bool minor;

  const SongFacts({
    required this.kickBpm,
    required this.homeHz,
    this.energy = 0.5,
    this.vocals = 0.5,
    this.bassClarity = 0.5,
    this.brightness = 0.5,
    this.minor = true,
  });
}

/// One kick of a style.
class KickFlavor {
  /// Saved in the settings; never changed once released.
  final String id;

  /// Its name in the app and in the name of its bank (no ' · '), and one
  /// plain sentence about how it sounds.
  final String label, help;

  /// The kick tempos it is made for, BPM.
  final (double, double) bpm;

  /// How well it suits a song, 0 to 1.
  final double Function(SongFacts f) fit;
  final StrikeFn strike;

  /// The lowest note of its home octave, Hz.
  final double lowest;

  /// Whether its metal has a pitch of its own: the same in every song, on every
  /// chord, in every rhythm, run and fill, short and held, in every tone of it.
  /// Only its low plays the note of the bar, and that is all the notes it gets:
  /// no steps of a rhythm, no rolls that climb, no [BeatStrike.bend]. The pitch
  /// the user sets by hand moves metal and low together
  /// ([BeatStrike.interval] is nothing else for it).
  final bool ownMetal;

  /// Whether whoever plans or plays kicks gives it no notes of its own.
  bool get keepsPitch => ownMetal;

  /// Whether a long one of it that sings is one strike ([BeatStrike.sings]): its
  /// metal stands higher over the same low, in the same clip. Else two strikes are
  /// joined.
  final bool singsItself;

  /// The low note it plays, Hz, where the song's is [homeHz].
  double noteHz(double homeHz) => foldHome(homeHz, lowest: lowest);

  /// How many tones of it there are (1 to 4).
  final int variations;

  /// How many of them, the first ones, take turns where nobody asks for one:
  /// all, but for a sound whose tones are kicks with a job each.
  int get turning => math.max(1, variations);

  /// The tone that is the harder one of [tone]: what rings over a long kick of
  /// it that keeps its pitch.
  int harderTone(int tone) => variations - 1;

  /// How many of these, the last ones, came after its style was released (all
  /// of them: the flavor did). Their banks stand behind all others, so that a
  /// kick saved with the number of its bank stays the one it was.
  final int later;
  final KickLen len;
  final KickMixRule mix;

  /// Its level against the style's first flavor, dB, so that all of them are
  /// equally loud to the ear.
  final double gainDb;

  /// Whether a hit takes long to make: those of an edit are struck beside
  /// each other then ([strikeBeside]).
  final bool slow;

  /// Its rhythms; the first is the typical one.
  final List<KickGroove> grooves;

  /// Rhythms that came later: only the drops of a [FlavorPick.laid] one go
  /// through them too (a saved edit counts through [grooves]).
  final List<KickGroove> more;

  /// 0 to 1: how hard it is (the last drop takes a hard one).
  final double hardness;

  /// Whether its low note follows every chord (else it changes with the bar
  /// at the earliest), and whether kicks may play a tune in it.
  final bool melodic;

  /// One that is not the sound of its style but a change from it: an edit has
  /// one of them at most, never without another flavor, and does not end on it
  /// after another drop.
  final bool guest;

  /// The sound its style is known for: every edit with two drops or more has
  /// it in one of them.
  final bool main;

  /// Whether its metal rings on as a tone. Nothing else in its drops rings or
  /// sings then: no struck metal between its kicks, no high notes in the long
  /// ones, no metal lead (unless the user asks for them by name).
  final bool rings;

  /// The earliest tick of a bar at which its kicks may leave room for the song
  /// (see [PartFlavors.breathes]): with 48 the first two beats always play.
  final int roomFrom;

  /// Whether the stop before a drop of it stays empty to the end: no pickup
  /// kicks in it.
  final bool stopsClean;

  const KickFlavor({
    required this.id,
    required this.label,
    required this.help,
    required this.bpm,
    required this.fit,
    required this.strike,
    required this.grooves,
    this.more = const [],
    this.lowest = 36.7,
    this.ownMetal = false,
    this.singsItself = false,
    this.variations = 1,
    this.later = 0,
    this.len = const KickLen(),
    this.mix = const KickMixRule(),
    this.gainDb = 0,
    this.slow = false,
    this.hardness = 0.5,
    this.melodic = false,
    this.guest = false,
    this.main = false,
    this.rings = false,
    this.roomFrom = 0,
    this.stopsClean = false,
  });
}

/// How a block of a [KickPlan] ends, in its last bar.
enum BlockEnd {
  /// As the groove goes on, silence, four short stabs, or a dive.
  none,
  stop,
  stabs,
  dive,
}

/// 8 kick bars on one sound.
class KickBlock {
  /// [KickFlavor.id].
  final String flavor;
  final BlockEnd end;
  const KickBlock(this.flavor, {this.end = BlockEnd.stop});
}

/// The order of sounds in a drop whose kick changes as it goes: a new one
/// every 8 kick bars, always on a 1. It goes round again when the drop is
/// longer, and a drop that is shorter stops where it stops.
class KickPlan {
  final String id, label, help;

  /// One list per drop of the song (it goes round again after the last).
  final List<List<KickBlock>> drops;

  /// The last bar of a block that ends in stabs (one of these; each one's
  /// flavor is the block's own or the next one's), and in a dive.
  final List<List<KickStep>> stabs, dives;

  /// What stands in for the stabs once in every drop of 16 bars or more: the
  /// song is alone before them, and no kick rings into it. (With them a drop
  /// that is over ends in a fill: there is nothing to call.)
  final List<List<KickStep>> breathers;
  const KickPlan(
    this.id,
    this.label,
    this.help,
    this.drops, {
    this.stabs = const [],
    this.dives = const [],
    this.breathers = const [],
  });
}
