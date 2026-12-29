// A song that brings kicks of its own: under the kicks an edit adds, two
// kicks sound on every beat, and the song's (its click and its distorted
// body; its bass is filtered out anyway) rubs against the new one. Where
// the song has them, each of its hits is levelled: every part of the
// spectrum from 150 Hz to 6 kHz is brought down to what the song plays
// there between its kicks. Held notes, chords and voices stay as they
// are; only what the kick adds on top for a moment goes.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart' show Fft;
import 'zaag_render.dart' show Section;

/// What [tameOwnKicks] found and did.
class OwnKickReport {
  /// The song's own kick hits under the edit's kicks.
  final int hits;

  /// Seconds of the song that were levelled.
  final double seconds;

  /// How much came off the levelled hits' first 60 ms, 150 Hz to 6 kHz
  /// (dB, 0 or more).
  final double cutDb;
  const OwnKickReport(this.hits, this.seconds, this.cutDb);

  static const none = OwnKickReport(0, 0, 0);

  Map<String, Object> toJson() => {
    'hits': hits,
    'seconds': double.parse(seconds.toStringAsFixed(1)),
    'cutDb': double.parse(cutDb.toStringAsFixed(1)),
  };
}

/// Off: songs are left as they are (to compare by).
var ownKickTaming = true;

/// The least of a section's beats that must carry a hit of the song's own
/// for it to count as having kicks (a bass note now and then is no kick
/// drum).
const kOwnKickShare = 0.4;

/// The most that comes off a part of the spectrum on a hit (a factor).
const kOwnKickFloor = 0.2;

/// Levels the song's own kicks in [music] (stereo, interleaved; changed in
/// place) inside [sections], where the edit's kicks play every [beatSec]
/// seconds or so. [part]: something the song is made of (its voice), which goes
/// the same way.
OwnKickReport tameOwnKicks(
  Float32List music,
  int sr,
  List<Section> sections,
  double beatSec, {
  Float32List? part,
}) {
  if (!ownKickTaming || sections.isEmpty || beatSec <= 0) {
    return OwnKickReport.none;
  }
  // About 23 ms windows, a quarter apart.
  var n = 256;
  while (n < 0.02 * sr) {
    n *= 2;
  }
  final hop = n ~/ 4, half = n ~/ 2;
  final fft = Fft(n);
  final win = Float64List(n);
  for (var i = 0; i < n; i++) {
    win[i] = math.sqrt(0.5 - 0.5 * math.cos(2 * math.pi * i / n));
  }
  final hz = sr / n;
  final lo = math.max(2, (150 / hz).ceil());
  final hi = math.min(half - 1, (6000 / hz).round());
  final taper = math.max(lo + 1, (4500 / hz).round());
  final lowA = math.max(1, (40 / hz).round());
  final lowB = math.max(lowA, (130 / hz).round());
  final frames = music.length ~/ 2;
  // Thirds of an octave from 150 Hz to 6 kHz: their first lines, and
  // their centres.
  final edge = <int>[lo];
  for (
    var f = 150 * math.pow(2, 1 / 3);
    edge.last <= hi;
    f *= math.pow(2, 1 / 3)
  ) {
    final b = math.min(hi + 1, math.max(edge.last + 1, (f / hz).round()));
    edge.add(b);
    if (b > hi) break;
  }
  final nb = edge.length - 1;
  final centre = [for (var k = 0; k < nb; k++) (edge[k] + edge[k + 1] - 1) / 2];
  final re = Float64List(n), im = Float64List(n);

  // How loud the song's low end gets anywhere (its loudest tenth, window by
  // window): a kick drum is among the loudest things down there, a bass
  // note in a quiet part is not.
  double lowOf() {
    var e = 0.0;
    for (var b = lowA; b <= lowB; b++) {
      e += re[b] * re[b] + im[b] * im[b];
    }
    return e;
  }

  final all = <double>[];
  for (var at = 0; at + n <= frames; at += n) {
    for (var i = 0; i < n; i++) {
      re[i] = 0.5 * (music[2 * (at + i)] + music[2 * (at + i) + 1]) * win[i];
      im[i] = 0;
    }
    fft.run(re, im);
    all.add(lowOf());
  }
  if (all.isEmpty) return OwnKickReport.none;
  all.sort();
  final loud = all[(0.9 * (all.length - 1)).round()];
  if (loud <= 0) return OwnKickReport.none;

  var hits = 0, seconds = 0.0, before = 0.0, after = 0.0;
  for (final s in sections) {
    final from = math.max(0, ((s.start - 0.1) * sr).round());
    final to = math.min(frames, ((s.end + 0.1) * sr).round());
    final count = (to - from - n) ~/ hop + 1;
    if (count < 16) continue;
    final bins = hi + 1;
    // The mid channel's magnitudes, per window.
    final mag = Float32List(count * bins);
    for (var f = 0; f < count; f++) {
      final at = from + f * hop;
      for (var i = 0; i < n; i++) {
        re[i] = 0.5 * (music[2 * (at + i)] + music[2 * (at + i) + 1]) * win[i];
        im[i] = 0;
      }
      fft.run(re, im);
      for (var b = 0; b < bins; b++) {
        mag[f * bins + b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      }
    }
    // Its own hits: where the low end (40-130 Hz) jumps by 6 dB within
    // 60 ms, to near the section's loud level.
    final low = Float64List(count);
    for (var f = 0; f < count; f++) {
      var e = 0.0;
      for (var b = lowA; b <= lowB; b++) {
        final m = mag[f * bins + b];
        e += m * m;
      }
      low[f] = e;
    }
    final back = math.max(3, (0.06 * sr / hop).round());
    final apart = math.max(2, (0.11 * sr / hop).round());
    final onsets = <int>[];
    for (var f = back; f < count - 1; f++) {
      if (low[f] < 0.2 * loud) continue;
      var least = double.infinity;
      for (var k = f - back; k <= f - 2; k++) {
        least = math.min(least, low[k]);
      }
      if (low[f] < 4 * least) continue;
      if (onsets.isNotEmpty && f - onsets.last < apart) continue;
      // (The window the jump starts in.)
      var start = f;
      while (start > f - back && low[start - 1] > 1.5 * least) {
        start--;
      }
      onsets.add(start);
    }
    // (A kick's body is heard before its low end has risen that far:
    // 45 ms earlier.)
    final lead = (0.045 * sr / hop).round();
    for (var i = 0; i < onsets.length; i++) {
      onsets[i] = math.max(0, onsets[i] - lead);
    }
    final beats = (s.end - s.start) / beatSec;
    if (onsets.length < math.max(4, kOwnKickShare * beats)) continue;

    // The level of each third of an octave, per window: what a kick adds
    // shows there as a jump of several dB, which single lines of the
    // spectrum hide in their own flutter.
    final level = Float32List(count * nb);
    for (var f = 0; f < count; f++) {
      for (var k = 0; k < nb; k++) {
        var e = 0.0;
        for (var b = edge[k]; b < edge[k + 1]; b++) {
          final m = mag[f * bins + b];
          e += m * m;
        }
        level[f * nb + k] = math.sqrt(e / (edge[k + 1] - edge[k]));
      }
    }
    // What each of them holds between the kicks: the middle of its
    // level over two and a half beats, read every 46 ms.
    final reach = math.max(8, (1.25 * beatSec * sr / hop).round());
    const coarse = 8;
    final steps = (count + coarse - 1) ~/ coarse + 1;
    final floor = Float32List(steps * nb);
    final col = Float32List(2 * reach + 2);
    for (var k = 0; k < steps; k++) {
      final f = math.min(count - 1, k * coarse);
      for (var b = 0; b < nb; b++) {
        var m = 0;
        for (var j = f - reach; j <= f + reach; j++) {
          if (j < 0 || j >= count) continue;
          col[m++] = level[j * nb + b];
        }
        final part = Float32List.sublistView(col, 0, m)..sort();
        floor[k * nb + b] = part[(0.5 * (m - 1)).round()];
      }
    }
    // How much of each window is a hit's: all of it from just before the
    // hit to the next one (a beat at most), out over the last 20 ms.
    final weight = Float32List(count);
    final most = math.max(4, (beatSec * sr / hop).round());
    final out = math.max(2, (0.02 * sr / hop).round());
    for (var i = 0; i < onsets.length; i++) {
      final a = math.max(0, onsets[i] - 1);
      final z = math.min(
        count,
        math.min(
          onsets[i] + most,
          i + 1 < onsets.length ? onsets[i + 1] - 1 : count,
        ),
      );
      for (var f = a; f < z; f++) {
        final left = z - f;
        weight[f] = math.max(weight[f], left <= out ? left / (out + 1) : 1.0);
      }
    }
    // The gains (each third's, from one centre to the next across the
    // lines between them), then each channel through them.
    final gain = Float32List(count * bins)..fillRange(0, count * bins, 1);
    final early = math.max(2, (0.06 * sr / hop).round());
    final gb = Float64List(nb);
    for (var f = 0; f < count; f++) {
      if (weight[f] <= 0) continue;
      final k = f ~/ coarse, u = (f - k * coarse) / coarse;
      final k1 = math.min(steps - 1, k + 1);
      final hit = onsets.any((o) => f >= o && f < o + early);
      // How long ago its hit was, in beats: the kick's body sounds in the
      // first third of a beat or so, where it is brought to under what the song
      // holds there otherwise (as a kick ducks it); after that only what
      // still stands well over it is.
      var since = double.infinity;
      for (final o in onsets) {
        if (o - 1 <= f) since = (f - (o - 1)) * hop / sr / beatSec;
      }
      final keep = since <= 0.35
          ? 0.7
          : since >= 0.55
          ? 1.4
          : 0.7 + 0.7 * (since - 0.35) / 0.2;
      for (var b = 0; b < nb; b++) {
        final m = level[f * nb + b];
        final fl = floor[k * nb + b] * (1 - u) + floor[k1 * nb + b] * u;
        var g = m <= 0 ? 1.0 : (keep * fl / m).clamp(kOwnKickFloor, 1.0);
        // (Less and less from 4.5 kHz up: the hats and the air stay.)
        if (centre[b] > taper) {
          g = 1 - (1 - g) * math.max(0, hi - centre[b]) / (hi - taper);
        }
        gb[b] = 1 - weight[f] * (1 - g);
      }
      for (var b = lo; b <= hi; b++) {
        var k = 0;
        while (k < nb - 1 && centre[k + 1] <= b) {
          k++;
        }
        final double g;
        if (b <= centre[0] || k == nb - 1) {
          g = gb[k];
        } else {
          final v = (b - centre[k]) / (centre[k + 1] - centre[k]);
          g = gb[k] * (1 - v) + gb[k + 1] * v;
        }
        gain[f * bins + b] = g;
        if (hit) {
          final m = mag[f * bins + b];
          before += m * m;
          after += m * m * g * g;
        }
      }
    }
    final span = (count - 1) * hop + n;
    for (final (x, c) in [
      (music, 0),
      (music, 1),
      if (part != null) ...[(part, 0), (part, 1)],
    ]) {
      final sum = Float64List(span);
      for (var f = 0; f < count; f++) {
        // (Untouched windows add up to the song as it was.)
        final at = from + f * hop;
        for (var i = 0; i < n; i++) {
          re[i] = x[2 * (at + i) + c] * win[i];
          im[i] = 0;
        }
        if (weight[f] > 0) {
          fft.run(re, im);
          for (var b = lo; b <= hi; b++) {
            final g = gain[f * bins + b];
            re[b] *= g;
            im[b] *= g;
            re[n - b] *= g;
            im[n - b] *= g;
          }
          // Back: the same transform on the swapped halves.
          fft.run(im, re);
          for (var i = 0; i < n; i++) {
            re[i] /= n;
          }
        }
        for (var i = 0; i < n; i++) {
          sum[f * hop + i] += re[i] * win[i];
        }
      }
      // (Four windows overlap, each weighted twice by the root of a Hann
      // window: they add up to 2. The first and last window's length keep
      // the song as it was.)
      for (var i = n; i < span - n; i++) {
        x[2 * (from + i) + c] = sum[i] / 2;
      }
    }
    hits += onsets.length;
    for (var f = 0; f < count; f++) {
      if (weight[f] > 0) seconds += hop / sr;
    }
  }
  final cut = before > 0 && after > 0
      ? 10 * math.log(before / after) / math.ln10
      : 0.0;
  return OwnKickReport(hits, seconds, cut);
}
