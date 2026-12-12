// Zaagify: clean-up and tuning of the kick samples as they are loaded.

import 'dart:math' as math;
import 'dart:typed_data';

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
