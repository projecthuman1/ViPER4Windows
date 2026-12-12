// Zaagify: clean-up and tuning of the kick samples as they are loaded.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_render.dart'
    show kickTailHz, prepareKick;

/// The shortest flat stretch [trimKickHold] treats as the end of a kick, in
/// seconds. Hard-clipped kicks hold each half-cycle of their tail flat for
/// 5-8 ms (Hardstyle Kick 16 and 39, Tekk Kick 01): that is their tone and
/// stays. The holds this is for last 150-330 ms.
const kKickHoldSec = 0.025;

/// How far into the kick a hold may start, at the earliest, in seconds:
/// the attack's first clipped cycles are part of the hit.
const kKickHoldFromSec = 0.05;

/// The fade-out that ends a trimmed kick, in seconds.
const kKickHoldFadeSec = 0.015;

/// [stereo] (interleaved, at [sr]) without the long DC hold some kick
/// samples end in: a stretch of at least [kKickHoldSec] where both
/// channels stay within 1e-4 of where it started, at half the kick's peak
/// or more, from [kKickHoldFromSec] on. The kick ends where the first such
/// hold starts, with a [kKickHoldFadeSec] cosine fade-out up to it. Taking
/// the offset off (prepareKick's running mean) leaves a burst at every
/// step of such a hold; choked by the next hit it doesn't matter, but a
/// kick that rings on (the last roll hit before a drop, the last kick of
/// the song) plays it into the silence. A kick without one comes back as
/// it is (the same list).
Float32List trimKickHold(Float32List stereo, int sr) {
  final frames = stereo.length ~/ 2;
  var peak = 0.0;
  for (var i = 0; i < 2 * frames; i++) {
    peak = math.max(peak, stereo[i].abs());
  }
  if (peak <= 0) return stereo;
  final minLen = math.max(1, (kKickHoldSec * sr).round());
  var i = (kKickHoldFromSec * sr).round();
  while (i < frames) {
    final l = stereo[2 * i], r = stereo[2 * i + 1];
    var j = i + 1;
    if (math.max(l.abs(), r.abs()) >= 0.5 * peak) {
      while (j < frames &&
          (stereo[2 * j] - l).abs() < 1e-4 &&
          (stereo[2 * j + 1] - r).abs() < 1e-4) {
        j++;
      }
      if (j - i >= minLen) return _cut(stereo, i, sr);
    }
    i = j;
  }
  return stereo;
}

/// The first [end] frames of [stereo], faded out over the last
/// [kKickHoldFadeSec] (a half cosine, reaching zero at [end]).
Float32List _cut(Float32List stereo, int end, int sr) {
  final out = Float32List.fromList(stereo.sublist(0, 2 * end));
  final fade = math.min(end, (kKickHoldFadeSec * sr).round());
  for (var n = 0; n < fade; n++) {
    // n = 0 is the last frame kept: (almost) silent.
    final g = 0.5 - 0.5 * math.cos(math.pi * (n + 1) / (fade + 1));
    final f = end - 1 - n;
    out[2 * f] *= g;
    out[2 * f + 1] *= g;
  }
  return out;
}

/// The latest a kick's tail is heard, in seconds ([heardTailHz]): the
/// next kick chokes it sooner at fast tempos.
const kHeardTailMaxSec = 0.45;

/// The frequency (Hz) of [prepared]'s tail as it is heard at a kick beat
/// of [kickBeatSec] (a kick from [prepareKick]): [kickTailHz] over
/// [max(0.12, 0.35 L), L] with L = min([kHeardTailMaxSec], 0.95 kick
/// beats), where the next hit cuts it. A gliding tail sounds at the pitch
/// it has there, not where the file's name says nor where it ends.
/// Null when it doesn't ring there.
double? heardTailHz(Float32List prepared, int sr, double kickBeatSec) {
  final frames = prepared.length ~/ 2;
  final end = math.min(
    frames,
    (math.min(kHeardTailMaxSec, 0.95 * kickBeatSec) * sr).round(),
  );
  final from = (math.max(0.12, 0.35 * end / sr) * sr).round();
  if (end - from < (0.08 * sr).round()) return null;
  // kickTailHz reads from 0.12 s or a quarter of what it gets, whichever
  // is less (here always the quarter): a slice from (4 from - end) / 3
  // puts that quarter at [from].
  final s0 = ((4 * from - end) / 3).round().clamp(0, from);
  return kickTailHz(Float32List.sublistView(prepared, 2 * s0, 2 * end), sr);
}

/// [hz] as a pitch on the A440 grid, in semitones (MIDI note numbers).
double _midi(double hz) => 69 + 12 * math.log(hz / 440) / math.ln2;

/// [semis] wrapped into -6..6 (the nearest octave).
double _fold(double semis) => ((semis % 12) + 18) % 12 - 6;

/// The pitch class to tune a kick by: [namePc] (its file name's note, or
/// the one found on loading), unless the tail heard at [kickBeatSec]
/// ([heardTailHz] of the kick as [prepareKick] plays it untuned) is more
/// than 50 cents off it, then that tail's nearest note: a kick named a
/// semitone off its real tail played every note a semitone wrong. A kick
/// with no note (null: played untuned) and null readings stay as they
/// are.
int? heardKickPc(Float32List raw, int sr, double kickBeatSec, int? namePc) {
  if (namePc == null) return null;
  final hz = heardTailHz(prepareKick(raw, 0), sr, kickBeatSec);
  if (hz == null) return namePc;
  final m = _midi(hz);
  if (_fold(m - namePc).abs() <= 0.5) return namePc;
  return (m.round() % 12 + 12) % 12;
}

/// The most a kick's heard tail may be off the note it should play, in
/// cents, before [heardSemis] corrects it.
const kHeardTailTolCents = 5.0;

/// How many times [heardSemis] measures and moves a kick at most: moved,
/// a gliding tail is heard a little further along its glide.
const kHeardPasses = 3;

/// [semis] (a kick of note [kickPc] moved by [semis] by [prepareKick])
/// corrected by where its tail is heard at [kickBeatSec]: the kick from
/// [prepare] at [semis] is measured ([heardTailHz]) against the pitch it
/// should play (kickPc + semis, the nearest octave); more than
/// [kHeardTailTolCents] off moves it by that, measured again (up to
/// [kHeardPasses] in all, at most a semitone in all, on a 2 cent grid).
/// A kick's tail glides and its name is only the nearest note: tuned by
/// the name, some played 30-80 cents off every chord.
/// [semis] as it is when no tail reads. See [heardSemisCheck] for whether
/// the semitone limit was reached.
double heardSemis(
  Float32List Function(double semis) prepare,
  int sr,
  double kickBeatSec,
  int kickPc,
  double semis,
) => heardSemisCheck(prepare, sr, kickBeatSec, kickPc, semis).semis;

/// [heardSemis], and whether its correction hit the one-semitone limit
/// with the tail still more than [kHeardTailTolCents] off ([saturated]: a
/// kick moved far down whose glide no longer reads as the note; the
/// planner picks such kicks last, and the log counts them).
({double semis, bool saturated}) heardSemisCheck(
  Float32List Function(double semis) prepare,
  int sr,
  double kickBeatSec,
  int kickPc,
  double semis,
) {
  var s = semis;
  var clamped = false;
  for (var pass = 0; pass < kHeardPasses; pass++) {
    final hz = heardTailHz(prepare(s), sr, kickBeatSec);
    if (hz == null) return (semis: s, saturated: false);
    final off = 100 * _fold(_midi(hz) - (kickPc + semis));
    if (off.abs() <= kHeardTailTolCents) return (semis: s, saturated: false);
    final want = s - off / 100;
    final fixed = want.clamp(semis - 1, semis + 1);
    clamped = fixed != want;
    s = (fixed * 50).round() / 50;
  }
  return (semis: s, saturated: clamped);
}

/// From this many semitones down a kick counts as moved far (the pool
/// picks nearer kicks first, see heardSemisCheck).
const kFarDownSemis = 6.0;
