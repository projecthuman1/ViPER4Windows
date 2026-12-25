// The editor's live sound: the finished edit, with the stretches the user
// changed since played from the edit without its kicks (ZaagResult.bed)
// plus the kicks as they are now (ZaagHitPreview.layer). A preview, made in
// an instant: the song around a moved kick keeps the duck and level it was
// rendered with. "Remake" makes it for real.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart' show KickBend, KickCut;
import 'zaag_render.dart';

/// What of a hit can be heard: two hits with the same key sound the same.
String hitKey(KickHit h) =>
    '${h.t.toStringAsFixed(4)} ${h.gain.toStringAsFixed(3)} '
    '${h.maxLen.toStringAsFixed(4)} ${h.bank} ${h.step} ${h.rise} '
    '${h.shift} ${h.hp.round()} ${h.lp.round()} ${h.stepUp} '
    '${h.skip.toStringAsFixed(3)} ${h.gate.toStringAsFixed(3)} '
    '${h.gateFade.toStringAsFixed(3)} ${h.lift ? 1 : 0}${h.low ? 1 : 0} '
    '${h.kickBeat > 0 ? '${h.kickBeat.toStringAsFixed(4)} ' : ''}'
    '${h.early ? 'e ' : ''}'
    '${h.cut == KickCut.whole ? '' : '${h.cut.name} '}'
    '${h.sustain ? 'held ' : ''}'
    '${h.bend == KickBend.none ? '' : '${h.bend.name} '}'
    '${h.hold == null ? '' : h.hold!.toJson()}';

/// Per bar, what the kicks that sound in it are: the keys of the hits that
/// start in the bar or still ring into it. [barStart] gives a bar's start
/// in seconds ([bars] of them; the last one ends at [duration]).
List<String> barKeys(
  List<KickHit> hits,
  int bars,
  double Function(int bar) barStart,
  double duration,
) {
  final out = List.generate(bars, (_) => StringBuffer());
  if (bars == 0) return const [];
  final starts = [for (var b = 0; b < bars; b++) barStart(b), duration];
  var bar = 0;
  final sorted = [...hits]..sort((x, y) => x.t.compareTo(y.t));
  for (final h in sorted) {
    while (bar + 1 < bars && starts[bar + 1] <= h.t + 1e-6) {
      bar++;
    }
    final key = hitKey(h);
    final end = h.t + heardLen(h);
    for (var b = bar; b < bars && starts[b] < end - 1e-3; b++) {
      out[b]
        ..write(key)
        ..write(';');
    }
  }
  return [for (final b in out) b.toString()];
}

/// How long a hit can be heard, seconds (as the preview plays it).
double heardLen(KickHit h) =>
    math.min(h.maxLen > 0 ? h.maxLen : 1.0, math.max(4.0, h.hold?.len ?? 0));

/// The runs of bars [from, to) where [a] and [b] differ.
List<(int, int)> changedRuns(List<String> a, List<String> b) {
  final out = <(int, int)>[];
  final n = math.min(a.length, b.length);
  int? from;
  for (var i = 0; i <= n; i++) {
    final diff = i < n && a[i] != b[i];
    if (diff) {
      from ??= i;
    } else if (from != null) {
      out.add((from, i));
      from = null;
    }
  }
  return out;
}

class ZaagLiveMix {
  /// [render] and [bed]: the edit and the edit without its kicks, stereo at
  /// [sr]. (The bed is read up to the render's length, silence after.)
  ZaagLiveMix(this.render, Float32List bed, {this.sr = 48000})
    : out = Float32List.fromList(render),
      _bed = Int16List(bed.length) {
    for (var i = 0; i < bed.length; i++) {
      _bed[i] = (bed[i] * 32767).round().clamp(-32768, 32767);
    }
  }

  final Float32List render;

  // (16 bits: half the memory, and it only plays under a preview.)
  final Int16List _bed;
  double _bedAt(int i) => _bed[i] / 32767;

  /// The edit without its kicks (for playing kicks to it).
  Float32List withoutKicks() {
    final all = Float32List(render.length);
    for (var i = 0; i < all.length && i < _bed.length; i++) {
      all[i] = _bedAt(i);
    }
    return all;
  }

  final int sr;

  /// What plays: the render, patched.
  final Float32List out;

  /// The level the preview's kicks play at over the bed (see [calibrate]).
  double gain = 1;

  /// How well the render's kicks were found again in (render - bed), 0..1.
  double fit = 0;

  static const fadeSec = 0.008;

  /// Sets [gain] so that [kicks] (the preview's kicks of the rendered plan,
  /// the whole edit, stereo at [sr]) over the bed come closest to the
  /// render. The kicks may sit a few milliseconds off the render's (the
  /// lag of the best fit within 4 ms is taken).
  void calibrate(Float32List kicks) {
    final n = math.min(math.min(render.length, _bed.length), kicks.length);
    if (n < 2 * sr) return;
    // Every 3rd frame is plenty for a level.
    const hop = 3;
    final maxLag = (0.004 * sr).round();
    var best = -1.0, bestG = 1.0;
    var pp = 0.0, dd = 0.0;
    for (var i = 0; i + 1 < n; i += 2 * hop) {
      final p = kicks[i] + kicks[i + 1];
      final d = render[i] + render[i + 1] - _bedAt(i) - _bedAt(i + 1);
      pp += p * p;
      dd += d * d;
    }
    if (pp <= 0 || dd <= 0) return;
    for (var lag = -maxLag; lag <= maxLag; lag += 4) {
      var dp = 0.0;
      for (var i = 0; i + 1 < n; i += 2 * hop) {
        final j = i + 2 * lag;
        if (j < 0 || j + 1 >= n) continue;
        final p = kicks[i] + kicks[i + 1];
        final d = render[j] + render[j + 1] - _bedAt(j) - _bedAt(j + 1);
        dp += d * p;
      }
      final corr = dp / math.sqrt(pp * dd);
      if (corr > best) {
        best = corr;
        bestG = dp / pp;
      }
    }
    fit = best.clamp(0.0, 1.0);
    // A poor fit (the limiter moved the song under the kicks) still gives
    // the kicks' size: the energy they add.
    final byEnergy = math.sqrt(dd / pp);
    gain = (fit >= 0.5 ? bestG : byEnergy).clamp(0.1, 8.0);
  }

  int _frame(double sec) => (sec * sr).round().clamp(0, out.length ~/ 2);

  /// [from, to) seconds play the render again.
  void restore(double from, double to) {
    final a = 2 * _frame(from), b = 2 * _frame(to);
    out.setRange(a, b, render, a);
  }

  /// The bed as samples.
  Float32List bedSamples() {
    final out = Float32List(_bed.length);
    for (var i = 0; i < out.length; i++) {
      out[i] = _bedAt(i);
    }
    return out;
  }

  /// [from, to) seconds play the bed with [kicks] over it ([kicks]: stereo
  /// at [sr] from [from] on, or null for none), faded into the render at
  /// both ends.
  /// [bedGain]: a level for the bed by time (seconds into the edit), for
  /// what changed in how the song ducks. [extra]: more to play over the bed
  /// as it is (stereo at [sr] from [from] on; the melody).
  void patch(
    double from,
    double to,
    Float32List? kicks, {
    double Function(double t)? bedGain,
    Float32List? extra,
  }) {
    final f0 = _frame(from), f1 = _frame(to);
    final n = f1 - f0;
    if (n <= 0) return;
    final fade = math.min((fadeSec * sr).round(), n ~/ 2);
    for (var i = 0; i < n; i++) {
      // 1 inside, 0 at the edges (the start of the edit has no edge).
      var w = 1.0;
      if (i < fade && f0 > 0) w = i / fade;
      if (n - 1 - i < fade && f1 < out.length ~/ 2) {
        w = math.min(w, (n - 1 - i) / fade);
      }
      final bg = bedGain == null ? 1.0 : bedGain((f0 + i) / sr);
      for (var c = 0; c < 2; c++) {
        final at = 2 * (f0 + i) + c;
        final k = kicks != null && 2 * i + c < kicks.length
            ? kicks[2 * i + c] * gain
            : 0.0;
        final b = at < _bed.length ? _bedAt(at) * bg : 0.0;
        final x = extra != null && 2 * i + c < extra.length
            ? extra[2 * i + c]
            : 0.0;
        final live = _soft(b + k + x);
        out[at] = w >= 1 ? live : render[at] + (live - render[at]) * w;
      }
    }
  }

  /// Keeps a sum under full scale: straight up to 0.9, bent above it.
  static double _soft(double x) {
    final a = x.abs();
    if (a <= 0.9) return x;
    final y = 0.9 + 0.1 * (1 - math.exp(-(a - 0.9) / 0.1));
    return x < 0 ? -y : y;
  }
}
