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

/// How far [prepared]'s tail (a kick from [prepareKick]) strays from one
/// pitch where it is heard at [kickBeatSec], in cents: the spread between
/// three readings of the [heardTailHz] window (its period, [kickTailHz];
/// its strongest partial within 150 cents of that; the energy-weighted
/// mean of its sub's cycles), or 0.6 times how far its strongest partial
/// over [kLongTailFromSec]..[kHeardTailMaxSec] (a hit that rings on into a
/// gap) is from that window's, whichever is more. A clean tail reads the
/// same every way (0-10 cents); a gliding or beating one (most of Kick
/// 01-11 among the zaag kicks, the oldschool ones) reads 20-150 cents
/// apart, so no tuning puts it on the note for every ear: the pool picks
/// such kicks last (see [kStableTailCents]). Infinite when the tail does
/// not read there (it rings out before, or holds no pitch): it plays no
/// note.
double kickTailSpread(Float32List prepared, int sr, double kickBeatSec) {
  final frames = prepared.length ~/ 2;
  final yin = heardTailHz(prepared, sr, kickBeatSec);
  if (yin == null) return double.infinity;
  final end = math.min(
    frames,
    (math.min(kHeardTailMaxSec, 0.95 * kickBeatSec) * sr).round(),
  );
  final from = (math.max(0.12, 0.35 * end / sr) * sr).round();
  double cents(double hz) => 1200 * math.log(hz / yin) / math.ln2;
  final peak = _partialHz(prepared, from, end, sr, yin, 150, 2);
  final cyc = _cycleMeanHz(prepared, end, from, sr, 1.6 * yin);
  final reads = [0.0, cents(peak), if (cyc != null) cents(cyc)];
  var spread = reads.reduce(math.max) - reads.reduce(math.min);
  final l0 = (kLongTailFromSec * sr).round();
  final l1 = math.min(frames, (kHeardTailMaxSec * sr).round());
  if (l1 - l0 >= (0.08 * sr).round()) {
    final coarse = _partialHz(prepared, l0, l1, sr, yin, 700, 10);
    final long = _partialHz(prepared, l0, l1, sr, coarse, 12, 2);
    spread = math.max(spread, 0.6 * (cents(long) - cents(peak)).abs());
  }
  return spread;
}

/// From where [kickTailSpread] reads a tail that rings on into a gap, in
/// seconds.
const kLongTailFromSec = 0.158;

/// The most a kick's tail may stray ([kickTailSpread]) for the pool to
/// count it as holding its note.
const kStableTailCents = 15.0;

/// The strongest partial of [st] (mono mix, Hann window) over frames
/// [from, end) within [range] cents of [near], scanned every [step] cents
/// (with a parabolic peak).
double _partialHz(
  Float32List st,
  int from,
  int end,
  int sr,
  double near,
  int range,
  int step,
) {
  final n = end - from;
  final x = Float64List(n);
  var mean = 0.0;
  for (var i = 0; i < n; i++) {
    x[i] = (st[2 * (from + i)] + st[2 * (from + i) + 1]) / 2;
    mean += x[i];
  }
  mean /= n;
  for (var i = 0; i < n; i++) {
    x[i] = (x[i] - mean) * (0.5 - 0.5 * math.cos(2 * math.pi * (i + 0.5) / n));
  }
  final ps = <double>[];
  for (var c = -range; c <= range; c += step) {
    final w = 2 * math.pi * near * math.pow(2, c / 1200) / sr;
    final cw = math.cos(w), sw = math.sin(w);
    var re = 0.0, im = 0.0, cr = 1.0, si = 0.0;
    for (var i = 0; i < n; i++) {
      re += x[i] * cr;
      im -= x[i] * si;
      final nc = cr * cw - si * sw;
      si = si * cw + cr * sw;
      cr = nc;
    }
    ps.add(re * re + im * im);
  }
  var b = 0;
  for (var i = 1; i < ps.length; i++) {
    if (ps[i] > ps[b]) b = i;
  }
  var d = 0.0;
  if (b > 0 && b < ps.length - 1) {
    final den = ps[b - 1] - 2 * ps[b] + ps[b + 1];
    if (den < 0) d = 0.5 * (ps[b - 1] - ps[b + 1]) / den;
  }
  return near * math.pow(2, (-range + step * (b + d)) / 1200).toDouble();
}

/// The energy-weighted mean pitch of [st]'s cycles (mono mix, low-passed
/// twice at [cutHz]) that start in frames [from, end), as a frequency;
/// null with fewer than two.
double? _cycleMeanHz(Float32List st, int end, int from, int sr, double cutHz) {
  final w = 2 * math.pi * cutHz / sr, al = math.sin(w) / (2 * 0.707);
  final cw = math.cos(w), a0 = 1 + al;
  final b0 = (1 - cw) / 2 / a0, b1 = (1 - cw) / a0, a1 = -2 * cw / a0;
  final a2 = (1 - al) / a0;
  final y = Float64List(end);
  for (var i = 0; i < end; i++) {
    y[i] = (st[2 * i] + st[2 * i + 1]) / 2;
  }
  for (var pass = 0; pass < 2; pass++) {
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < end; i++) {
      final x = y[i];
      final v = b0 * x + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = v;
      y[i] = v;
    }
  }
  final zc = <double>[];
  for (var i = math.max(1, from); i < end; i++) {
    if (y[i - 1] < 0 && y[i] >= 0) zc.add(i - 1 + y[i - 1] / (y[i - 1] - y[i]));
  }
  var sw = 0.0, sm = 0.0;
  for (var i = 1; i < zc.length; i++) {
    var e = 0.0;
    for (var j = zc[i - 1].floor(); j < zc[i].ceil() && j < end; j++) {
      e += y[j] * y[j];
    }
    final hz = sr / (zc[i] - zc[i - 1]);
    if (hz < 25 || hz > 200 || e <= 0) continue;
    sw += e;
    sm += e * _midi(hz);
  }
  if (sw == 0) return null;
  return 440 * math.pow(2, (sm / sw - 69) / 12).toDouble();
}
