// A taste of the kicks as the options are now, without a song: a short loop
// (two bars of the kick tempo, one of a slow one) to play at once when a
// setting is changed. The kicks are the ones the render makes for these
// options (the same voices, tuning, filters and long kicks), over a soft
// chord and a hummed voice that stand in for the song: they duck, step back
// and come forward as the song would. Nothing is read from a file.

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_design.dart' show DesignUse;
import 'zaag_design_pack.dart';
import 'zaag_design_registry.dart';
import 'zaag_flavor.dart';
import 'zaag_growl_bass.dart';
import 'zaag_high.dart';
import 'zaag_hit_preview.dart' show placeHit, resample;
import 'zaag_kick_tekk.dart';
import 'zaag_latin_v2.dart';
import 'zaag_kick_voice.dart' show LongSound;
import 'zaag_long_kick.dart';
import 'zaag_perc.dart';
import 'zaag_render.dart';
import 'zaag_strike.dart';
import 'zaag_style_voice.dart';

/// A loop to play over and over.
class Taste {
  /// Stereo at 48 kHz; its end runs into its start without a click.
  final Float32List pcm;
  final double seconds;

  /// The kick tempo it plays.
  final double bpm;
  const Taste(this.pcm, this.seconds, this.bpm);
}

/// The kicks are made at the render's rate.
const _sr = 44100;

/// A kick at level 0 peaks here: a kick turned up has room to get louder
/// before the top is rounded off (from [_knee] on, never over [_top]).
const _kickPeak = 0.34, _knee = 0.55, _top = 0.88;

/// The level of the chord, and of the voice with "Vocals" at 0.
const _chordLevel = 0.055, _voiceLevel = 0.05;

/// The root of the loop: A minor.
const _root = 9;

/// The taste of [o], made in the background. [base]: the options of the
/// style picked, as it comes (a kick level the style itself sets is how it
/// should sound, not a louder kick). [seed]: another variation of the kick.
/// [songBpm]: the song's tempo, for "keep the song's speed" (without it that
/// plays at the kick tempo). [run] does the work (an isolate of its own
/// unless given).
Future<Taste> makeTaste(
  ZaagOptions o, {
  required ZaagOptions base,
  int seed = 0,
  double? songBpm,
  Future<R> Function<R>(FutureOr<R> Function())? run,
}) async {
  final key = '$seed ${tasteKey(o, base, songBpm: songBpm)}';
  final had = _tastes.remove(key);
  if (had != null) return _tastes[key] = had;
  final job = _job(
    ZaagOptions.fromJson(o.toJson()),
    _TastePlan(o, base, seed: seed, songBpm: songBpm),
    Map.of(_sounds),
    // (The isolate knows none of the user's kicks yet.)
    DesignRegistry.copies([o.style]),
  );
  final (taste, made) = await (run == null ? Isolate.run(job) : run(job));
  // (The oldest go first.)
  _sounds.addAll(made);
  while (_sounds.length > 40) {
    _sounds.remove(_sounds.keys.first);
  }
  _tastes[key] = taste;
  while (_tastes.length > 12) {
    _tastes.remove(_tastes.keys.first);
  }
  return taste;
}

/// The last tastes made, and the single sounds they were made of: a change
/// of level or rhythm doesn't make the kicks again.
final _tastes = <String, Taste>{};
final _sounds = <String, Float32List>{};

/// Drops everything kept: the next taste is made from nothing.
void forgetTastes() {
  _tastes.clear();
  _sounds.clear();
}

/// The same for two sets of options whose tastes sound the same.
String tasteKey(ZaagOptions o, ZaagOptions base, {double? songBpm}) =>
    _TastePlan(o, base, songBpm: songBpm).key;

/// The kicks a style with several of them plays one after the other while
/// the app chooses: first the one that would lead a song at this tempo, then
/// the others in the order of the list. Empty for a style with one kick, and
/// where the user picked one.
List<String> tasteFlavors(ZaagOptions o, {double? songBpm}) {
  final own = o.ownKickOf(o);
  if (own == null || own.has(o.kickFlavor)) return const [];
  final ids = [
    for (final c in own.choices)
      if (c.id != kAutoFlavor) c.id,
  ];
  final best = pickFlavor(
    own,
    SongFacts(kickBpm: _tasteBpm(o, songBpm), homeHz: 55),
    take: 1,
  );
  final first = math.max(0, ids.indexOf(best.id));
  return [ids[first], ...ids.take(first), ...ids.skip(first + 1)];
}

/// The tempo of the kicks of a taste.
double _tasteBpm(ZaagOptions o, double? songBpm) {
  var bpm = o.targetBpm;
  if (o.feel == TempoFeel.keep && songBpm != null && songBpm > 0) {
    bpm = tempoPlanFor(songBpm, o).kickBpm(songBpm);
  }
  return bpm.isFinite ? bpm.clamp(40.0, 320.0).toDouble() : 200;
}

// (On its own, so the isolate gets these and nothing around them.)
(Taste, Map<String, Float32List>) Function() _job(
  ZaagOptions o,
  _TastePlan plan,
  Map<String, Float32List> sounds,
  DesignUse? designs,
) => () {
  DesignRegistry.use(designs);
  return _Taster(o, plan, sounds).make();
};

/// What of the options a taste plays: its tempo, kicks and levels.
class _TastePlan {
  /// Kick beats: two bars, or one where two would take over 4 seconds.
  final int beats;

  /// Frames at [_sr]: whole at 48 kHz too.
  final int frames;

  /// The style's kick, in the variation that plays; where the style has
  /// several, all of them ([KickHit.bank]).
  final List<SynthBank> banks;
  final List<KickHit> hits;

  /// Kicks, voice, percussion and everything together, dB.
  final double kickDb, voiceDb, percDb, driveDb;
  final Percussion perc;

  /// Everything above, and what makes the kick's sound, in words.
  final String key;

  double get seconds => frames / _sr;
  double get beat => seconds / beats;

  _TastePlan._(
    this.beats,
    this.frames,
    this.banks,
    this.hits,
    this.kickDb,
    this.voiceDb,
    this.percDb,
    this.driveDb,
    this.perc,
    this.key,
  );

  factory _TastePlan(
    ZaagOptions o,
    ZaagOptions base, {
    int seed = 0,
    double? songBpm,
  }) {
    final bpm = _tasteBpm(o, songBpm);
    final beats = bpm >= 120 ? 8 : 4;
    final frames = 147 * (beats * 60 / bpm * _sr / 147).round();
    final beat = frames / _sr / beats;
    final long = _longOf(o);
    final dull = o.tone.lowPassHz > 0 && o.tone.lowPassHz < kHighLeastLp;
    final high =
        long == _Long.none ||
            dull ||
            // (At phrase ends: most long kicks hold their own sound.)
            const {HighZaag.off, HighZaag.ends}.contains(o.highNotes) &&
                o.style != kHighStyle
        ? HighTone.none
        : const [HighTone.ring, HighTone.cry, HighTone.open][seed.abs() % 3];
    final own = o.ownKickOf(o);
    final hits = own == null
        ? _hits(o, beats, beat, long, high, seed)
        : _ownHits(o, own, beats, beat, long, high, seed);
    final perc = o.percKit;
    final kickDb = o.kickDb - base.kickDb + o.power.db;
    final banks = own != null
        ? SynthBank.of(own)
        : [
            synthBankFor(
              kickVoiceOf(o, o.kickEngine, o.kickSound),
              o.latinVoice,
              seed.abs() % 3,
              family: o.kickKind.name,
              bpm: beats * 60 * _sr / frames,
            ),
          ];
    final bank = banks.first;
    // (As far under a flavor's kicks as the edit has them.)
    final percDb =
        o.percDb +
        (percKits[perc]?.levelDb ?? 0) +
        (hits.isEmpty
            ? 0
            : banks[hits.first.bank % banks.length].flavor?.mix.kitDb ?? 0);
    return _TastePlan._(
      beats,
      frames,
      banks,
      hits,
      kickDb,
      o.vocalDb + o.voiceAhead,
      percDb,
      o.power.drive,
      perc,
      [
        beats,
        frames,
        kickDb.toStringAsFixed(2),
        o.power.name,
        o.vocalDb.toStringAsFixed(2),
        o.voiceAhead.toStringAsFixed(2),
        o.vocalPump.name,
        o.songPlace.name,
        if (perc != Percussion.off) ...[perc.name, percDb.toStringAsFixed(2)],
        o.sidechain.toStringAsFixed(3),
        o.pump.name,
        // The kick's sound.
        bank.name,
        if (bank.flavor case final DesignFlavor f)
          for (final d in f.places) d.sound,
        if (bank.growl != null) ...[o.growlEngine.name, o.growlBass.name],
        o.kickEngine.name,
        o.kickSound.name,
        o.kickFinish.name,
        o.kickVowel.name,
        o.screech,
        o.kickSub,
        if (long != _Long.none) o.longSound.name,
        // The rhythm.
        for (final h in hits)
          [
            h.t.toStringAsFixed(4),
            h.gain.toStringAsFixed(2),
            h.maxLen.toStringAsFixed(4),
            h.duck.toStringAsFixed(3),
            h.step,
            h.lp.round(),
            h.skip,
            h.gateFade.toStringAsFixed(4),
            if (h.hold != null) h.hold!.high.name,
            if (own != null) ...[
              h.bank,
              h.rise,
              h.cut.name,
              h.sustain,
              h.bend.name,
            ],
          ].join(','),
      ].join(' '),
    );
  }
}

/// The kicks of the loop for a style that has several ([OwnKick]): the one
/// that would lead a song at this tempo, or the one picked, in its own
/// rhythm; of a plan, the first two of its sounds. Another [seed], another
/// kick.
List<KickHit> _ownHits(
  ZaagOptions o,
  OwnKick own,
  int beats,
  double beat,
  _Long long,
  HighTone high,
  int seed,
) {
  final bars = beats ~/ 4;
  // (Each one asked for is another than the last.)
  final facts = SongFacts(kickBpm: 60 / beat, homeHz: 55);
  var pick = pickFlavor(own, facts, take: 1, chosen: o.kickFlavor);
  for (var i = 1; i <= seed.abs() % 60; i++) {
    pick = pickFlavor(
      own,
      facts,
      take: i + 1,
      recent: [pick],
      chosen: o.kickFlavor,
    );
  }
  final laid = layFlavors(own, pick, [
    FlavorPart(
      bars,
      blockBars: own.plans.isEmpty ? kBlockBars : 1,
      rules: const FlavorRules(fills: 0, stops: false),
    ),
  ], take: seed).first;
  final rhythm =
      o.flavorRhythm &&
      long != _Long.whole &&
      o.pattern == ownPattern(own.voice) &&
      o.groove == Groove.onBeat &&
      o.fills != Fills.phrase;
  final hits = <KickHit>[];
  if (!rhythm) {
    for (final h in _hits(o, beats, beat, long, high, seed)) {
      final x = laid.bar((h.t / beat / 4 + 1e-6).floor());
      hits.add(
        KickHit(
          h.t,
          h.gain,
          h.hold != null ? h.maxLen : 0,
          h.duck,
          bank: own.bankOf(x.flavor, x.variation),
          step: h.step,
          lp: h.lp,
          gateFade: h.gateFade,
          low: h.low,
          hold: h.hold,
        ),
      );
    }
  } else {
    final played = <FlavorBar>[];
    for (var bar = 0; bar < bars; bar++) {
      final x = laid.bar(bar);
      var steps = x.steps;
      final fills = [
        for (final f in laid.blocks.first.groove?.smallFills ?? const [])
          if (f.isNotEmpty) f as List<KickStep>,
      ];
      if (bar > 0 &&
          bar == bars - 1 &&
          own.plans.isEmpty &&
          o.fills != Fills.off &&
          fills.isNotEmpty) {
        steps = fills[seed.abs() % fills.length];
      }
      played.add((
        steps: steps,
        flavor: x.flavor,
        variation: x.variation,
        special: false,
      ));
    }
    int noteOf(int bar) => beats > 4 && o.followChords && bar > 0 ? -4 : 0;
    final holds = GrooveHolds(
      played,
      end: bars * kTicksPerBar,
      songBar: kTicksPerBar,
    );
    for (final (bar, x) in played.indexed) {
      for (final s in holds.stepsOf(bar)) {
        final onBeat = s.tick % kTicksPerBeat == 0;
        if (s.held && x.flavor.len.longHolds) {
          for (final p in holds.pieces(bar, s, noteOf)) {
            final hold = KickHold(
              (p.to - p.from) / kTicksPerBeat,
              beatSec: beat,
              own: true,
            );
            hits.add(
              KickHit(
                p.from / kTicksPerBeat * beat,
                s.gain,
                hold.len,
                o.sidechain,
                bank: own.bankOf(x.flavor, s.variation ?? x.variation),
                step: noteOf(p.from ~/ kTicksPerBar),
                rise: s.rise,
                lp: o.tone.lowPassHz,
                gateFade: kHoldFade,
                hold: hold,
              ),
            );
          }
          continue;
        }
        hits.add(
          KickHit(
            (4 * bar + s.tick / kTicksPerBeat) * beat,
            s.gain,
            0,
            onBeat ? o.sidechain : o.sidechain * x.flavor.mix.offDuck,
            bank: own.bankOf(x.flavor, s.variation ?? x.variation),
            step: noteOf(bar),
            rise: s.rise,
            lp: o.tone.lowPassHz,
            gate: (s.beats ?? 0) * beat,
            sustain: s.held,
            bend: s.bend,
          ),
        );
      }
    }
    hits.sort((x, y) => x.t.compareTo(y.t));
  }
  return [
    for (final (i, h) in hits.indexed)
      () {
        if (h.hold != null) return h;
        final next = i + 1 < hits.length ? hits[i + 1].t : beats * beat;
        final way = next - h.t;
        final len = own.banks[h.bank].flavor.len;
        final cut = h.withCut(KickCut.of(way / beat));
        if (h.gate > 0 && (h.sustain || !ringsOut(len, way, beat))) {
          final l = math.min(way, h.gate);
          return cut.withLen(l, fade: math.min(len.fade, 0.3 * l));
        }
        final l = kickLength(len, way: way, room: way, beat: beat, toNext: way);
        return cut.withLen(l.len, fade: l.fade);
      }(),
  ];
}

/// How much of the loop a long kick takes.
enum _Long { none, some, whole }

_Long _longOf(ZaagOptions o) => switch (o.longKicks) {
  LongKicks.off => _Long.none,
  LongKicks.always => _Long.whole,
  LongKicks.auto => switch (AutoLong.of(o)) {
    AutoLong.drops || AutoLong.high => _Long.whole,
    AutoLong.accents || AutoLong.beat => _Long.none,
    _ => _Long.some,
  },
};

/// The bars of the loop on a groove over four bars: its first and its last,
/// which leads on, or the fill a phrase ends on.
List<int> _drive(ZaagOptions o, int bar, int bars, int seed) =>
    bar < bars - 1 || o.fills == Fills.off
    ? o.pattern.inBar(bar == 0 ? 0 : 3)
    : tekkFill(seed.abs(), big: o.fills == Fills.lots);

/// The kicks of the loop: the pattern, a long kick in the second bar and the
/// fill at the end, each as the planner shapes it.
List<KickHit> _hits(
  ZaagOptions o,
  int beats,
  double beat,
  _Long long,
  HighTone high,
  int seed,
) {
  final slow = beats == 4;
  final tone = o.tone.lowPassHz;
  final latin = o.fills == Fills.phrase;
  // The second bar plays a third lower (F), if the kicks follow the chords.
  int stepAt(double b) => !slow && o.followChords && b >= 4 ? -4 : 0;

  // The fill: where it starts, and its kicks (beat, level, most it rings).
  // (A lot of it leaves a long kick that should last its time: else it is as
  // short as one that comes now and then.)
  final driving = o.pattern.fourBars;
  final fill = switch (o.fills) {
    // (A groove over four bars has its own, see [_drive].)
    _ when driving => const <(double, double, double)>[],
    Fills.off => const <(double, double, double)>[],
    Fills.some => const [(-0.5, 0.7, 0.0), (-0.25, 0.85, 0.0)],
    Fills.lots when slow || long == _Long.whole => const [
      (-1.0, 0.8, 0.0),
      (-0.75, 0.75, 0.0),
      (-0.5, 0.85, 0.0),
      (-0.25, 0.95, 0.0),
    ],
    Fills.lots => const [
      (-2.0, 1.0, 0.3),
      (-1.5, 0.85, 0.3),
      (-1.0, 0.8, 0.0),
      (-0.75, 0.75, 0.0),
      (-0.5, 0.85, 0.0),
      (-0.25, 0.95, 0.0),
    ],
    Fills.phrase => const [
      (-1.0, 1.0, 0.28),
      (-0.5, 0.9, 0.15),
      (-0.25, 0.9, 0.15),
    ],
  };
  final fillAt = beats + (fill.isEmpty ? 0.0 : fill.first.$1);
  final holdAt = slow ? 1.0 : 4.0;
  final holdTo = switch (long) {
    _Long.none => holdAt,
    _Long.some => math.min(fillAt, holdAt + (slow ? 1.5 : 2)),
    // (Up to the last beat of such a groove, where its fill is.)
    _Long.whole => driving ? beats - 1.0 : fillAt,
  };

  final plain = <KickHit>[];
  void add(
    double b,
    double gain, {
    double most = 0,
    double? duck,
    double? lp,
    double skip = 0,
  }) => plain.add(
    KickHit(
      b * beat,
      gain,
      most * beat,
      duck ?? o.sidechain,
      step: stepAt(b),
      lp: lp ?? tone,
      skip: skip,
      low: long != _Long.none,
    ),
  );

  final rolls = o.pattern == KickPattern.roll;
  for (var bar = 0; bar < beats ~/ 4; bar++) {
    final cell = grooveCell(
      o.groove,
      o.pattern,
      bar: bar,
      kickBar: bar,
      m: 1,
      anchor: false,
      phrase: 0,
      start: seed.abs(),
    );
    for (final s
        in rolls
            ? o.pattern.sixteenths
            : driving
            ? _drive(o, bar, beats ~/ 4, seed)
            : cell ?? o.pattern.sixteenths) {
      final b = 4.0 * bar + s / 4;
      if (b >= fillAt - 1e-6) continue;
      if (b > holdAt - 1e-6 && b < holdTo - 1e-6) continue;
      // Rolling: the kick's dark tone between the beats, not ducking.
      final between = rolls && s % 4 != 0;
      add(
        b,
        rolls ? const [1.0, 0.55, 0.8, 0.9][s % 4] : 1,
        duck: !rolls
            ? null
            : between
            ? 0
            : o.sidechain * 0.6,
        lp: between ? (tone > 0 ? math.min(tone, 1800.0) : 1800.0) : null,
        skip: between ? 0.08 : 0,
      );
    }
  }
  for (final (b, gain, most) in fill) {
    add(beats + b, gain, most: most, duck: o.sidechain * 0.78);
  }
  if (holdTo > holdAt) {
    plain.add(
      KickHit(
        holdAt * beat,
        1,
        0,
        o.sidechain,
        step: stepAt(holdAt),
        lp: tone,
        low: true,
        hold: KickHold(holdTo - holdAt, beatSec: beat, high: high),
      ),
    );
  }
  plain.sort((x, y) => x.t.compareTo(y.t));

  // How long each rings.
  final style = o.style == kHighStyle ? o.style : arrangeStyle(o.style);
  return [
    for (final (i, h) in plain.indexed)
      () {
        final next = i + 1 < plain.length ? plain[i + 1].t : beats * beat;
        final room = next - h.t;
        if (h.hold != null) return h.withLen(h.hold!.len, fade: kHoldFade);
        var len = h.maxLen > 0 ? math.min(h.maxLen, room) : room;
        if (o.playsTekk(o)) {
          // (Kick and bass: up to the next one, see [planKicks].)
          if (room > kTekkMostBeats * beat + 0.01) {
            len = math.min(len, kTekkBeats * beat);
          }
          final at = h.t / beat;
          return h
              .withEarly(
                ((at - at.floor()) - 0.5).abs() < 0.06 &&
                    len > kTekkEarlyFrom * beat,
              )
              .withLen(len, fade: math.min(kTekkFade, 0.3 * len));
        }
        if (latin) {
          len = math.min(len, room - math.min(kGateLead, room / 2));
          return h.withLen(len, fade: kEarlyGateFade);
        }
        if (o.shortKicks == ShortKicks.tight) {
          len = math.min(len, tightLen(style, room, beat));
          return h.withLen(len, fade: math.min(0.03, 0.3 * len));
        }
        return h.withLen(
          len,
          fade: chokeFadeFrames(null, (len * _sr).round(), _sr) / _sr,
        );
      }(),
  ];
}

class _Taster {
  _Taster(this.o, this.plan, this.sounds);
  final ZaagOptions o;
  final _TastePlan plan;

  /// The sounds made before, by what they are.
  final Map<String, Float32List> sounds;
  final _made = <String, Float32List>{};

  // (One take of each kick: a loop this short plays it over and over.)
  late final _striker = BankStriker(
    o,
    kickBeat: plan.beat,
    sr: _sr,
    takes: false,
  );

  Float32List _keep(String key, Float32List Function() make) =>
      sounds[key] ?? _made.putIfAbsent(key, make);

  (Taste, Map<String, Float32List>) make() {
    final frames = plan.frames;
    final kicks = _kicks();
    final duck = _duck();
    final hold = _holding();
    final out = Float32List(2 * frames);
    final kickGain = _db(plan.kickDb) * _kickPeak / 0.89;
    // The song: ducked, and back for as long as a long kick holds. The voice
    // ducks less the further it is up front (as in renderZaag).
    final depth = math.min(1.0, o.sidechain / 0.55);
    final holdLow = o.power.holdLow * depth,
        holdHigh = o.power.holdHigh * depth;
    final light = o.vocalDb > 0 ? math.max(0.3, 1 - o.vocalDb / 9) : 1.0;
    final chord = _chord(), voice = _voice();
    // (No song to measure here: a step per choice.)
    final place = _db(switch (o.songPlace) {
      SongPlace.behind => 0,
      SongPlace.clear => 3,
      SongPlace.front => 5.5,
    });
    // (As there: not the low end.)
    final top = place == 1 ? null : _chord(kSongUpHz);
    final voiceGain = _voiceLevel * _db(plan.voiceDb) * place;
    // The singing's pump: down on the beat, up before the next.
    final pump = o.vocalPump, beatLen = frames / plan.beats;
    double pumped(int i) {
      if (pump == VocalPump.off) return 1;
      final x = math.min(1.0, (i / beatLen) % 1 / 0.85);
      return _db(-pump.down + (pump.down + pump.up) * x * x * (3 - 2 * x));
    }

    for (var i = 0; i < frames; i++) {
      final low = math.min(duck[i], 1 - holdLow * hold[i]);
      final high = math.min(1 - (1 - duck[i]) * light, 1 - holdHigh * hold[i]);
      final v = voice[i] * voiceGain * high * pumped(i);
      for (var c = 0; c < 2; c++) {
        final j = 2 * i + c;
        final song = chord[j] + (top == null ? 0 : top[j] * (place - 1));
        out[j] = song * _chordLevel * low + v + kicks[j] * kickGain;
      }
    }
    _addPerc(out, kicks, kickGain, duck, light);
    final drive = _db(plan.driveDb);
    // One frame more, the first again: the loop's end leads into its start.
    final loop = Float32List(2 * (frames + 1));
    for (var i = 0; i < loop.length; i++) {
      loop[i] = _soft(out[i % out.length] * drive);
    }
    final pcm = Float32List.sublistView(
      resample(loop, _sr, 48000),
      0,
      2 * (frames ~/ 147) * 160,
    );
    return (
      Taste(
        Float32List.fromList(pcm),
        plan.seconds,
        plan.beats * 60 / plan.seconds,
      ),
      _made,
    );
  }

  static double _db(double db) => math.pow(10, db / 20).toDouble();

  /// Left as it is up to [_knee], rounded off towards [_top] over it.
  static double _soft(double x) {
    final a = x.abs();
    if (a <= _knee) return x;
    final e = math.exp(-2 * (a - _knee) / (_top - _knee));
    return x.sign * (_knee + (_top - _knee) * (1 - e) / (1 + e));
  }

  // ---------------------------------------------------------- the kicks

  Float32List _kicks() {
    final out = Float32List(2 * plan.frames);
    for (final h in plan.hits) {
      placeHit(out, (h.t * _sr).round(), _kick(h), h, h.maxLen, _sr);
    }
    return out;
  }

  /// The kick [h] plays, as the render makes it (see kickFor in
  /// zaag_service.dart).
  Float32List _kick(KickHit h) {
    final beat = plan.beat;
    final bank = plan.banks[h.bank % plan.banks.length];
    final note = (_root + h.step) % 12;
    final semis = kickSemis(
      kickPc: kSynthKickPc,
      notePc: note,
      pitchShift: 0,
      h: h,
      homePc: _root,
    );
    final growl = bank.growl != null;
    final shape = growl && o.growlEngine == GrowlEngine.v2 && h.hold == null
        ? growlShape(
            t: h.t,
            maxLen: h.maxLen,
            gate: h.gate,
            beat: beat,
            beats: const [],
            downbeat: 0,
            beatSec: beat,
          )
        : -1;
    final id =
        '${_striker.key} '
        '${_striker.id(bank, h, semis, note.toDouble(), shape: shape)}';
    var kick = _keep(
      id,
      () => _striker.strike(bank, h, semis, note.toDouble(), shape: shape),
    );
    if (shape >= 0 && o.growlBass == GrowlBass.higher) {
      final frames = ((h.skip + h.maxLen) * _sr).round(), dry = kick;
      kick = _keep(
        '$id bass $frames',
        () => withGrowlBass(
          dry,
          _sr,
          hz: bank.hz(semis),
          beat: beat,
          frames: frames,
        ),
      );
    } else if (o.kickSub) {
      final dry = kick;
      kick = _keep('$id sub', () => kickSubLayer(dry, _sr));
    }
    if (h.hold == null) return kick;
    final struck = kick;
    final made = holdSound(KickSource.synth, o.longSound);
    final sound = holdsItself(bank.flavor, h, made) ? LongSound.kick : made;
    return _keep(
      '$id ${o.kickSub} held ${h.maxLen} ${h.hold!.high.name} ${sound.name}',
      () => HoldCache().of(
        struck,
        _sr,
        h,
        holdHz(
          kickPc: kSynthKickPc,
          semis: semis,
          notePc: note.toDouble(),
          cents: 0,
        ),
        sound: sound,
        held: (hz, frames, _) =>
            _striker.held(bank, h, hz, note.toDouble(), frames),
        heldHigh: bank.flavor != null,
      ),
    );
  }

  // -------------------------------------------------- how the song moves

  /// The song's level under the kicks, per frame (see duck in renderZaag);
  /// the kicks of the loop before and after count too.
  Float32List _duck() {
    final frames = plan.frames;
    final g = Float32List(frames)..fillRange(0, frames, 1);
    final held = o.pump == Pump.hold;
    final full = held ? plan.beat * kHoldDuck : 0.0;
    final end = plan.beat * (held ? kHoldRelease : 0.8);
    const pre = 0.003;
    for (final h in plan.hits) {
      if (h.duck <= 0) continue;
      final at = (h.t * _sr).round();
      for (var i = -(pre * _sr).round(); i < end * _sr; i++) {
        final d = i / _sr;
        final x = 1 - (d - full) / (end - full);
        final env = d < 0
            ? (d + pre) / pre
            : d < full
            ? 1.0
            : held
            ? x
            : x * x;
        final j = (at + i) % frames;
        g[j] = math.min(g[j], math.max(0.0, 1 - h.duck * env));
      }
    }
    return g;
  }

  /// 0..1 per frame: how much a long kick holds.
  Float32List _holding() {
    final frames = plan.frames;
    final g = Float32List(frames);
    const pre = 0.003, out = 0.06;
    for (final h in plan.hits) {
      if (h.hold == null) continue;
      final at = (h.t * _sr).round();
      for (var i = -(pre * _sr).round(); i < (h.maxLen + out) * _sr; i++) {
        final d = i / _sr;
        g[(at + i) % frames] = d < 0
            ? (d + pre) / pre
            : d < h.maxLen
            ? 1
            : 1 - (d - h.maxLen) / out;
      }
    }
    return g;
  }

  // ------------------------------------------------------- the soft song

  /// One turn of a tone whose overtone [h] has level [amp].
  static Float64List _wave(
    int most,
    double Function(int h) amp, {
    int from = 1, // only what is up from there, as loud as in all of it
  }) {
    const size = 1024;
    final x = Float64List(size + 1);
    var sum = 0.0;
    for (var h = 1; h <= most; h++) {
      final a = amp(h);
      sum += a * a;
      if (h < from) continue;
      for (var i = 0; i < size; i++) {
        x[i] += a * math.sin(2 * math.pi * h * i / size);
      }
    }
    // (All of them one RMS.)
    final g = 1 / math.sqrt(sum / 2);
    for (var i = 0; i < size; i++) {
      x[i] *= g;
    }
    x[size] = x[0];
    return x;
  }

  static double _at(Float64List wave, double turns) {
    final p = (turns - turns.floorToDouble()) * (wave.length - 1);
    final i = p.floor();
    return wave[i] + (wave[i + 1] - wave[i]) * (p - i);
  }

  /// In over [rise] seconds and out over [fall], from nothing to nothing.
  static double _swell(double t, double len, double rise, double fall) {
    final x = math.min(1.0, math.min(t / rise, (len - t) / fall));
    return x <= 0 ? 0 : x * x * (3 - 2 * x);
  }

  /// The chord: A minor, then F in a loop of two bars. Stereo, RMS about 1.
  /// The chord, or only what of it is [over] so many Hz.
  Float32List _chord([double over = 0]) =>
      _keep('chord $over ${plan.beats} ${plan.frames}', () {
        final out = Float32List(2 * plan.frames);
        final chords = [
          const [110.0, 164.81, 220.0, 261.63],
          if (plan.beats == 8) const [130.81, 174.61, 220.0, 261.63],
        ];
        final n = plan.frames ~/ chords.length;
        for (final (k, notes) in chords.indexed) {
          for (final hz in notes) {
            final wave = _wave(
              8,
              (h) => 1 / math.pow(h, 1.7),
              from: math.max(1, (over / hz).ceil()),
            );
            for (var i = 0; i < n; i++) {
              final t = i / _sr;
              final g = 0.5 * _swell(t, n / _sr, 0.03, 0.05);
              // (The sides a little apart: wide and soft.)
              out[2 * (k * n + i)] += g * _at(wave, t * hz * 0.9988);
              out[2 * (k * n + i) + 1] += g * _at(wave, t * hz * 1.0012);
            }
          }
        }
        return out;
      });

  /// The voice: a hummed "ah", a note every two beats. RMS about 1.
  Float32List _voice() => _keep('voice ${plan.beats} ${plan.frames}', () {
    final out = Float32List(plan.frames);
    final notes = [
      329.63,
      261.63,
      if (plan.beats == 8) ...const [349.23, 261.63],
    ];
    final n = plan.frames ~/ notes.length;
    for (final (k, hz) in notes.indexed) {
      // An open vowel: its rings stay put while the note moves.
      double ring(double f, double at, double wide) =>
          1 / (1 + math.pow((f - at) / wide, 2));
      final wave = _wave(12, (h) {
        final f = h * hz;
        return (ring(f, 760, 130) +
                0.55 * ring(f, 1180, 160) +
                0.16 * ring(f, 2700, 300) +
                0.1) /
            math.pow(h, 0.6);
      });
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        out[k * n + i] = _swell(t, n / _sr, 0.05, 0.11) * _at(wave, t * hz);
      }
    }
    return out;
  });

  // ------------------------------------------------------ the percussion

  /// The kit's claps and hats (or the dembow snare), set against the kick as
  /// the render does. (The recorded kits play their synthesized voices.)
  void _addPerc(
    Float32List out,
    Float32List kicks,
    double kickGain,
    Float32List duck,
    double light,
  ) {
    if (plan.perc == Percussion.off) return;
    final kit = percKits[plan.perc];
    // (As in the edit, see [PercPart.steadyMetal].)
    final steady = o.style == kIndustrialStyle;
    final onKicks = <PercHit>[], between = <PercHit>[];
    void play(
      List<int> steps,
      PercVoice voice,
      double gain, {
      bool offKicks = false,
      bool Function(int bar)? inBar,
    }) {
      final at = [
        for (var bar = 0; bar < plan.beats ~/ 4; bar++)
          if (inBar?.call(bar) ?? true)
            for (final s in steps)
              if (!(offKicks &&
                  plan.hits.any(
                    (h) => (h.t / plan.beat - (4 * bar + s / 4)).abs() < 0.08,
                  )))
                (4 * bar + s / 4) * plan.beat,
      ];
      for (final (i, t) in at.indexed) {
        (voice.withKicks ? onKicks : between).add(
          PercHit(
            t,
            gain,
            voice,
            variant: i % 2,
            pitchHz: voice == PercVoice.anvil && !steady
                ? snarePitch(_root)
                : 0,
            steady: steady && voice.struck,
            maxLen: (i + 1 < at.length ? at[i + 1] : plan.seconds) - t,
          ),
        );
      }
    }

    if (kit == null) {
      play(dembowSteps, PercVoice.snare, 1);
      if (plan.perc == Percussion.full) {
        play(const [2, 6, 10, 14], PercVoice.shaker, 0.25);
      }
    } else {
      // (Under kicks that ring as a tone, as the edit has it: [PercPart.kicksRing].)
      final ring =
          o.perc == Percussion.style &&
          plan.hits.any(
            (h) =>
                plan.banks[h.bank % plan.banks.length].flavor?.rings ?? false,
          );
      if (ring && kit.back.struck) {
        play(kit.backSteps, kit.hat, kit.hatGain);
      } else {
        play(kit.backSteps, kit.back, kit.backGain, offKicks: kit.offKicks);
      }
      play(kit.hatSteps, kit.hat, kit.hatGain);
      if (kit.ghostSteps.isNotEmpty && !(ring && kit.ghost.struck)) {
        play(
          kit.ghostSteps,
          kit.ghost,
          kit.ghostGain,
          offKicks: kit.offKicks,
          inBar: kit.ghostsIn,
        );
      }
    }
    final sound = percKit(sr: _sr);
    Float32List of(PercHit h) => _keep(
      'perc ${h.voice.name} ${h.variant & 1} ${h.steady}',
      () => sound(h),
    );
    // The first kick's first 60 ms, 15 dB over a plain snare's.
    var p = 0.0;
    final n = (0.06 * _sr).round();
    for (var i = 0; i < 2 * n; i++) {
      p += kicks[i] * kicks[i];
    }
    final kick60 =
        10 * math.log(p / (2 * n) * kickGain * kickGain + 1e-12) / math.ln10;
    final snare60 = percHitDb(of(const PercHit(0, 1, PercVoice.snare)), _sr);
    final gain = _db(kick60 - 15 + plan.percDb - snare60);
    // (With room for what rings past the end: it goes on at the start.)
    final frames = plan.frames, room = frames + _sr ~/ 4;
    for (final (list, ducks) in [(onKicks, false), (between, true)]) {
      if (list.isEmpty) continue;
      final track = buildPercTrack(list, of, room, _sr);
      for (var i = 0; i < room; i++) {
        final j = i % frames;
        final g = gain * (ducks ? 1 - (1 - duck[j]) * light : 1);
        out[2 * j] += track[2 * i] * g;
        out[2 * j + 1] += track[2 * i + 1] * g;
      }
    }
  }
}
