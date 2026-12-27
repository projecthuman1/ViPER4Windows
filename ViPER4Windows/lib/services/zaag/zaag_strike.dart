// The one place where a synthesized bank of an edit is struck and held: the
// render, the editor's single kicks and live sound, the keyboard and "Hear
// it" all come here, so all of them play the same.

import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_high.dart' show HighTone, overtoneStep;
import 'zaag_kick_v3.dart';
import 'zaag_latin_v2.dart';
import 'zaag_render.dart';
import 'zaag_style_voice.dart';

/// From how many times its low note on a long kick that sings is the higher
/// one: over the octave of the low note, so that what is left of it is still a
/// whole bass.
const kSingsFrom = 2.4;

/// How much of the higher kick is left where its own bass is, just over the
/// split of [joinLowHigh]: next to the bass of the lower one it would only
/// take the room of the rest.
const kSungBass = 0.4;

/// How far [joinLowHigh] drives the two together into their rounding: from the
/// first on, until they are as loud as the lower one alone.
const kJoinDrives = [1.2, 1.6, 2.1, 2.7];

double _round(double x) => x / math.sqrt(1 + x * x);

/// [low] under [hz] and [high] over it, two stereo kicks of one length, as one
/// kick with the same peak. The two halves of the split add up without a dip
/// where they meet (two equal filters in a row on each side).
Float32List joinLowHigh(Float32List low, Float32List high, int sr, double hz) {
  final n = math.min(low.length, high.length);
  final out = Float32List(n);
  void add(Float32List x, int from, double hz, double gain, {bool up = false}) {
    final w = 2 * math.pi * hz / sr, c = math.cos(w);
    final al = math.sin(w) * math.sqrt1_2, a0 = 1 + al;
    final a1 = -2 * c / a0, a2 = (1 - al) / a0;
    final b0 = (up ? 1 + c : 1 - c) / 2 / a0, b1 = up ? -2 * b0 : 2 * b0;
    var p1 = 0.0, p2 = 0.0, q1 = 0.0, q2 = 0.0;
    for (var i = from; i < n; i += 2) {
      final a = x[i];
      final u = b0 * a + p1;
      p1 = b1 * a - a1 * u + p2;
      p2 = b0 * a - a2 * u;
      final y = b0 * u + q1;
      q1 = b1 * u - a1 * y + q2;
      q2 = b0 * u - a2 * y;
      out[i] += gain * y;
    }
  }

  for (var ch = 0; ch < 2; ch++) {
    add(low, ch, hz, 1);
    add(high, ch, hz, kSungBass, up: true);
    add(high, ch, 2.5 * hz, 1 - kSungBass, up: true);
  }
  // As loud at its loudest as [low] was.
  var was = 0.0, top = 1e-9, power = 0.0;
  for (var i = 0; i < n; i++) {
    was = math.max(was, low[i].abs());
    top = math.max(top, out[i].abs());
    power += low[i] * low[i];
  }
  // (The highest points of the two together are round again, as each of them
  // was: held down whole, they would leave the kick much quieter.)
  final whole = Float32List(n);
  for (final drive in kJoinDrives) {
    final g = drive / top, end = was / _round(drive);
    var now = 0.0;
    for (var i = 0; i < n; i++) {
      final v = end * _round(out[i] * g);
      whole[i] = v;
      now += v * v;
    }
    if (now >= power) break;
  }
  return whole;
}

/// Strikes the synthesized kicks of an edit with the settings [o].
///
/// [kickBeat]: seconds per kick beat of its main grid; [note]: the pitch
/// class a hit plays (its bar's note, the song's root in it) before the song
/// is moved by [shift] semitones, [cents] included.
class BankStriker {
  final KickEngine engine;
  final KickSound3 sound;
  final KickFinish finish;
  final KickVowel vowel;
  final GrowlEngine growls;
  final bool screech;
  final double kickBeat;
  final int sr;

  /// Whether each hit plays a take of its own under the Studio finish (off
  /// where one short loop is all there is to hear).
  final bool takes;
  BankStriker(
    ZaagOptions o, {
    required this.kickBeat,
    required this.sr,
    this.takes = true,
  }) : engine = o.kickEngine,
       sound = o.kickSound,
       finish = o.kickFinish,
       vowel = o.kickVowel,
       growls = o.growlEngine,
       screech = o.screech;

  KickEngine _engineOf(SynthBank b) => engine.forStyle(b.voice.name, sound);

  /// What tells its kicks from those of other settings.
  String get key =>
      '${kickBeat.toStringAsFixed(6)}:$sr:$takes:${engine.name}:${sound.name}:'
      '${finish.name}:${vowel.name}:${growls.name}:$screech';

  double _beat(KickHit h) => h.kickBeat > 0 ? h.kickBeat : kickBeat;

  int _take(KickHit h, int shape) =>
      takes && finish == KickFinish.studio && shape < 0 ? kickTake(h.t) : 0;

  /// How many kick beats of a flavor's hit are made: a little more than is
  /// heard of it, in a few steps, so that one that is heard for longer or
  /// shorter need not be made again.
  static double _beats(KickFlavor f, KickHit h, double beat) {
    final heard = h.maxLen > 0 ? (h.maxLen + h.skip) / beat : f.len.tap;
    if (h.sustain) return heard + 0.05;
    // (Next to a long kick of its rhythm this is only what sets its level.)
    if (h.hold != null && f.len.longHolds) return 2;
    for (final x in const [0.5, 1.0, 2.0, 4.0]) {
      if (heard <= x - 0.02) return x;
    }
    return heard.ceilToDouble() + 0.5;
  }

  /// How far the next kick is for a flavor's hit. (A long kick of a rhythm is
  /// as loud as a whole kick, also where the next one is near.)
  static KickCut _cut(KickFlavor f, KickHit h) =>
      h.hold != null && f.len.longHolds ? KickCut.double : h.cut;

  /// The note of a flavor's hit, Hz, in any octave ([note]: with the song's
  /// shift and cents; the flavor puts it where it belongs).
  static double _home(double note) =>
      440 * math.pow(2, (24 + note % 12 - 69) / 12).toDouble();

  /// Semitones over its home note a flavor plays [h] on. (One that keeps its
  /// pitch knows only what the user did to it: see [KickFlavor.keepsPitch].)
  static int _interval(KickFlavor f, KickHit h) =>
      f.keepsPitch ? h.shift : h.rise + h.shift;

  static KickBend _bend(KickFlavor f, KickHit h) =>
      f.keepsPitch ? KickBend.none : h.bend;

  /// What tells the kick of [h] on bank [b] from every other: two hits with
  /// the same one play the same samples. [semis]: its tuning (see
  /// [kickSemis]); [note]: its bar's note as it sounds; [shape]: of a growl
  /// (-1: none).
  String id(
    SynthBank b,
    KickHit h,
    double semis,
    double note, {
    int shape = -1,
  }) {
    final take = _take(h, shape), up = shape < 0 ? h.stepUp : 0;
    final f = b.flavor;
    if (f != null) {
      final beat = _beat(h);
      return '${b.name}:${(note % 12).toStringAsFixed(3)}:${_interval(f, h)}:'
          '$take:$up:${beat.toStringAsFixed(6)}:${_cut(f, h).name}:'
          '${h.sustain ? 'h' : ''}${_bend(f, h).name}:'
          '${_beats(f, h, beat).toStringAsFixed(4)}';
    }
    return '${b.name}:${semis.toStringAsFixed(3)}:$shape'
        '${take > 0 ? ':t$take' : ''}${up > 0 ? ':u$up' : ''}'
        '${h.kickBeat > 0 ? ':b${h.kickBeat.toStringAsFixed(6)}' : ''}'
        '${h.early ? ':e' : ''}';
  }

  /// The same for a long kick of [frames] frames of a flavor (see [held]).
  String heldId(SynthBank b, KickHit h, double note, int frames) =>
      '${id(b, h, 0, note)}:held:$frames:${h.hold?.high.name}:${h.hold?.at}';

  /// The kick of [h] on bank [b] (see [id]).
  Float32List strike(
    SynthBank b,
    KickHit h,
    double semis,
    double note, {
    int shape = -1,
  }) {
    if (b.flavor case final f?) {
      final beat = _beat(h);
      return _level(
        f,
        f.strike(
          BeatStrike(
            homeHz: _home(note),
            interval: _interval(f, h),
            beat: beat,
            sec: _beats(f, h, beat) * beat,
            sr: sr,
            take: _take(h, shape),
            stepUp: h.stepUp.clamp(0, 2),
            variation: b.local % math.max(1, f.variations),
            cut: _cut(f, h),
            held: h.sustain,
            bend: _bend(f, h),
          ),
        ),
      );
    }
    if (shape >= 0 && growls == GrowlEngine.v2 && b.growl != null) {
      return growlStrike(b, semis, kickBeat, sr, shape);
    }
    final e = _engineOf(b);
    // (The third engine: every kick but the growls, which have engines of
    // their own.)
    if (b.growl != null || !e.third) return b.strike(semis, kickBeat, sr);
    return strikeV3(
      b.voice.name,
      hz: b.hz(semis),
      beat: _beat(h),
      sr: sr,
      bank: b.local,
      sound: sound,
      screech: screech,
      rev: e.rev,
      finish: finish,
      take: _take(h, shape),
      stepUp: shape < 0 ? h.stepUp : 0,
      vowel: vowel,
      early: h.early,
    );
  }

  /// The kick of bank [b] held for [frames] frames as the long kick [h], one
  /// note that rings on; on [hz], or for a flavor on its own octave of
  /// [note]. null: this engine holds none (the played kick is held then).
  Float32List? held(
    SynthBank b,
    KickHit h,
    double hz,
    double note,
    int frames,
  ) {
    if (b.flavor case final f?) {
      final hold = h.hold;
      // One that sings plays the flavor itself higher: on the note its synth
      // would sing over the kick's, or an octave up.
      var up = 0;
      if (hold != null && hold.high != HighTone.none && h.rise < 12) {
        final over = hold.at >= 1 ? overtoneStep(hold.at.round()) : 0;
        up = over == 0 ? 12 : over;
      }
      final own = _interval(f, h), home = _home(note);
      Float32List at(int interval, {bool harder = false}) => f.strike(
        BeatStrike(
          homeHz: home,
          interval: interval,
          beat: _beat(h),
          sec: frames / sr,
          sr: sr,
          take: _take(h, -1),
          stepUp: harder ? 2 : h.stepUp.clamp(0, 2),
          variation: harder
              ? f.variations - 1
              : b.local % math.max(1, f.variations),
          cut: KickCut.double,
          held: true,
        ),
      );
      final plain = at(own);
      if (up == 0) return _level(f, plain);
      // Only what is over the low note sings. The low note itself stays where
      // the bar has it: it is the bass of the song there.
      // (One that keeps its pitch never climbs: over its low a harder hit of the
      // same kick rings.)
      final low = f.noteHz(home) * math.pow(2, own / 12).toDouble();
      return _level(
        f,
        joinLowHigh(
          plain,
          f.keepsPitch ? at(own, harder: true) : at(own + up),
          sr,
          (kSingsFrom * low).clamp(80, 260),
        ),
      );
    }
    if (b.growl != null) return null;
    final e = _engineOf(b);
    if (!e.third) return null;
    return holdV3(
      b.voice.name,
      hz: hz,
      beat: _beat(h),
      frames: frames,
      sr: sr,
      sound: sound,
      rev: e.rev,
      bank: b.local,
    );
  }

  static Float32List _level(KickFlavor f, Float32List x) {
    if (f.gainDb == 0) return x;
    final g = math.pow(10, f.gainDb / 20).toDouble();
    for (var i = 0; i < x.length; i++) {
      x[i] *= g;
    }
    return x;
  }
}

/// A hit of a flavor to strike ahead: what [BankStriker.strike] is asked, or
/// with [frames] what [BankStriker.held] is.
typedef StrikeAhead = ({
  String bank,
  KickHit hit,
  double semis,
  double note,
  int? frames,
});

/// Strikes the [jobs] (by their id) on a few cores beside each other: the same
/// samples as one after the other, sooner. What fails is left out.
Future<Map<String, Float32List>> strikeBeside(
  BankStriker striker,
  Map<String, StrikeAhead> jobs, {
  int? workers,
}) async {
  // (Those of one bank and note together: they share their metal.)
  final ids = jobs.keys.toList()..sort();
  final cores = workers ?? (Platform.numberOfProcessors - 2).clamp(1, 6);
  double cost(String id) => 1.0 + (jobs[id]!.frames ?? 0) / striker.sr;
  final share = ids.fold(0.0, (s, id) => s + cost(id)) / cores;
  final parts = <List<(String, StrikeAhead)>>[[]];
  var has = 0.0;
  for (final id in ids) {
    if (has >= share && parts.length < cores) {
      parts.add([]);
      has = 0;
    }
    parts.last.add((id, jobs[id]!));
    has += cost(id);
  }
  final made = await Future.wait([
    for (final part in parts)
      if (part.isNotEmpty) _strikePart(striker, part),
  ]);
  return {
    for (final part in made)
      for (final (id, x) in part) id: x,
  };
}

Future<List<(String, Float32List)>> _strikePart(
  BankStriker striker,
  List<(String, StrikeAhead)> jobs,
) async {
  try {
    return await Isolate.run(() {
      final out = <(String, Float32List)>[];
      for (final (id, j) in jobs) {
        final b = SynthBank.named(j.bank);
        if (b == null) continue;
        final x = switch (j.frames) {
          null => striker.strike(b, j.hit, j.semis, j.note),
          final n => striker.held(b, j.hit, 0, j.note, n),
        };
        if (x != null) out.add((id, x));
      }
      return out;
    }, debugName: 'zaag kicks');
  } catch (_) {
    return const [];
  }
}
