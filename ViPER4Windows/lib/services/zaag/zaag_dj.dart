// DJ mode's mixable intro and outro: bars of kicks before the song and
// after it, so the edit mixes into a DJ set (see [djExtend]).

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_remix.dart' show centreShare, voiceEstimate;
import 'zaag_render.dart' show Section;

/// How long a mixable intro or outro is, in bars: 32 at a kick tempo of
/// 130 BPM or more, else 16.
int djEdgeBars(double kickBpm) => kickBpm >= 130 ? 32 : 16;

/// Where the mixable intro and outro sit on the extended edit's bars.
class DjEdges {
  /// Bars of kicks before the song (the song's first bar is this one).
  final int intro;

  /// The bar the outro's kicks start on, and the bar after its last.
  final int outroFrom, outroTo;

  /// The bar after the song's last (its echo rings out from here).
  final int songEnd;

  /// A two-song remix: the kick parts, fixed (4-bar blocks), and the bar
  /// song B starts on (its lead-in under the bridge); null for one song.
  final List<bool>? blocks;
  final int? songB;
  const DjEdges(
    this.intro,
    this.outroFrom,
    this.outroTo,
    this.songEnd, {
    this.blocks,
    this.songB,
  });

  /// Bar [b] is in the intro or the outro.
  bool edge(int b) => b < intro || (b >= outroFrom && b < outroTo);

  /// Bar [b] is in the bridge from song A to song B, where the kicks play
  /// alone.
  bool bridge(int b) {
    final to = songB ?? 0;
    return to > 0 && b >= to - 4 && b < to + 4;
  }

  /// For the saved analysis (the editor plans with it again).
  List<Object> toJson() => [
    intro,
    outroFrom,
    outroTo,
    songEnd,
    if (blocks != null) [for (final o in blocks!) o ? 1 : 0],
    if (blocks != null) songB ?? 0,
  ];

  static DjEdges? fromJson(Object? j) {
    if (j is! List || (j.length != 4 && j.length != 6)) return null;
    final v = [for (final x in j.take(4)) (x as num).toInt()];
    return DjEdges(
      v[0],
      v[1],
      v[2],
      v[3],
      blocks: j.length == 6 ? [for (final x in j[4] as List) x == 1] : null,
      songB: j.length == 6 ? (j[5] as num).toInt() : null,
    );
  }
}

/// The song with its mixable intro and outro.
class DjFrame {
  /// Interleaved stereo.
  final Float32List music;
  final Analysis a;
  final DjEdges edges;
  const DjFrame(this.music, this.a, this.edges);
}

/// [music] (interleaved stereo at [sr]) and its analysis [a] with [p] bars
/// before the song and an outro of [p] bars.
///
/// Intro: [p] silent bars, then the song from its first downbeat (what
/// plays before it is left out). Outro: from the last phrase line 8 or
/// more bars before the song's end, [p] bars on; the song stops at the end
/// of its last bar (a 10 ms fade) and its last beat echoes out (a beat
/// apart, each echo half as loud as the one before, four of them, 300 Hz
/// to 6.6 kHz), then the bars to the outro's end are silent. The beat grid
/// goes on at the song's tempo through both; the bars added read as
/// silent, holding the key of the song's first or last bars. [a]'s bars
/// should start on its phrases ([Analysis.phraseAligned]) and [p] be a
/// multiple of 8, so the phrases stay where they were.
DjFrame djExtend(Float32List music, int sr, Analysis a, {required int p}) {
  final beat = a.beatSec;
  final barSec = 4 * beat;
  // The song's whole bars.
  var e = a.bars;
  while (e > 0 && a.downbeatIndex(e) >= a.beats.length) {
    e--;
  }
  final t0 = a.barStart(0);
  final tEnd = a.beats[a.downbeatIndex(e)];
  // The outro's first bar: the last phrase line 8 bars or more before the
  // song's end.
  var s = e - 8;
  while (s > 0 && !a.isPhraseLine(s)) {
    s--;
  }
  s = math.max(0, s);
  final outroTo = s + p;
  final extra = math.max(0, outroTo - e); // bars after the song
  final intro = p * barSec;
  final frames = music.length ~/ 2;
  final f0 = (t0 * sr).round().clamp(0, frames);
  final f1 = (tEnd * sr).round().clamp(f0, frames);
  final introF = (intro * sr).round();
  final tailF = ((extra + 1) * barSec * sr).round();
  final out = Float32List(2 * (introF + (f1 - f0) + tailF));
  final fade = (0.01 * sr).round();
  for (var i = f0; i < f1; i++) {
    final g = i < f0 + fade
        ? (i - f0) / fade
        : i > f1 - fade
        ? (f1 - i) / fade
        : 1.0;
    final j = introF + (i - f0);
    out[2 * j] = music[2 * i] * g;
    out[2 * j + 1] = music[2 * i + 1] * g;
  }
  // The last beat's echoes.
  final beatF = (beat * sr).round();
  final from = math.max(f0, f1 - beatF);
  for (var c = 0; c < 2; c++) {
    final x = Float32List(f1 - from);
    for (var i = 0; i < x.length; i++) {
      x[i] = music[2 * (from + i) + c];
    }
    songBand(x, sr, 300, math.min(6600, 0.45 * sr));
    for (var i = 0; i < math.min(fade, x.length ~/ 2); i++) {
      x[i] *= i / fade;
      x[x.length - 1 - i] *= i / fade;
    }
    var g = 0.5;
    for (var k = 1; k <= 4; k++, g *= 0.5) {
      final at = introF + (f1 - f0) + (k - 1) * beatF;
      for (var i = 0; i < x.length; i++) {
        final j = at + i;
        if (j >= out.length ~/ 2) break;
        out[2 * j + c] += g * x[i];
      }
    }
  }
  // The beat grid: the intro's beats, the song's from its first downbeat,
  // then on at the song's tempo.
  final songBeats = [
    for (var i = a.downbeat; i <= a.downbeatIndex(e); i++)
      a.beats[i] - t0 + intro,
  ];
  final beats = [
    for (var i = 0; i < 4 * p; i++) i * beat,
    ...songBeats,
    for (var i = 1; i <= 4 * extra + 4; i++) songBeats.last + i * beat,
  ];
  final first = a.keyAt(0), last = a.keyAt(math.max(0, e - 1));
  List<T> wrap<T>(List<T> v, T before, T after, [int per = 1]) => v.isEmpty
      ? v
      : [
          for (var i = 0; i < per * p; i++) before,
          ...v.take(per * e),
          for (var i = 0; i < per * extra; i++) after,
        ];
  int keyOf(SongKey k) => keyCode(k.root, k.minor);
  final aOut = Analysis(
    closer: a.closer,
    bpm: a.bpm,
    beats: beats,
    downbeat: 0,
    key: a.key,
    barDb: wrap(a.barDb, -90.0, -90.0),
    barLowDb: wrap(a.barLowDb, -90.0, -90.0),
    barMidDb: wrap(a.barMidDb, -90.0, -90.0),
    barDensity: wrap(a.barDensity, 0.0, 0.0),
    barRoots: wrap(a.barRoots, first.root, last.root),
    duration: out.length / 2 / sr,
    steady: a.steady,
    tempoDrift: a.tempoDrift,
    beatLock: a.beatLock,
    beatFix: a.beatFix,
    lockOnHalf: a.lockOnHalf,
    bassHz: a.bassHz,
    bassHzQ75: a.bassHzQ75,
    bassClarity: a.bassClarity,
    barBassClarity: wrap(a.barBassClarity, 0.0, 0.0),
    barBassPc: wrap(a.barBassPc, first.root, last.root),
    tuningCents: a.tuningCents,
    shiftCents: a.shiftCents,
    barBassHz: wrap(a.barBassHz, 0.0, 0.0),
    barBassStable: wrap(a.barBassStable, 0.0, 0.0),
    barKey: wrap(a.barKey, keyOf(first), keyOf(last)),
    barKeyConf: wrap(a.barKeyConf, 1.0, 1.0),
    barRootConf: wrap(a.barRootConf, 1.0, 1.0),
    barTopPcs: wrap(a.barTopPcs, const <int>[], const <int>[]),
    halfNotes: wrap(a.halfNotes, -1, -1, 2),
    keySure: a.keySure,
    keyRunnerUp: a.keyRunnerUp,
    keyMargin: a.keyMargin,
    barNovelty: wrap(a.barNovelty, 0.0, 0.0),
    phraseBar: (a.phraseBar + p) % 8,
    phraseSure: a.phraseSure,
    barHook: wrap(a.barHook, 0.0, 0.0),
  );
  return DjFrame(out, aOut, DjEdges(p, p + s, p + outroTo, p + e));
}

/// [x] band-passed from [lo] to [hi] Hz in place (2nd-order high-pass and
/// low-pass; no low-pass when [hi] is null).
void songBand(Float32List x, int sr, double lo, double? hi) {
  for (final (f, high) in [(lo, true), if (hi != null) (hi, false)]) {
    final w = 2 * math.pi * f / sr;
    final c = math.cos(w), al = math.sin(w) / (2 * 0.707);
    final b0 = high ? (1 + c) / 2 : (1 - c) / 2;
    final b1 = high ? -(1 + c) : 1 - c;
    final a0 = 1 + al, a1 = -2 * c, a2 = 1 - al;
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < x.length; i++) {
      final v = x[i];
      final y = (b0 * v + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2) / a0;
      x2 = x1;
      x1 = v;
      y2 = y1;
      y1 = y;
      x[i] = y;
    }
  }
}

/// DJ mode's transitions on the song ([music], interleaved stereo at
/// [sr], in place), at the kick parts' edges ([drops]: each kick part's
/// start and end, seconds; [beat]: seconds a beat; [rolls]: the drops a
/// roll builds into):
/// - an echo-out where a kick part ends into a break: the part's last beat
///   repeats a beat apart, half as loud each time, three times, 300 Hz to
///   6.6 kHz;
/// - a filter-in at the break's start: the song's low end comes back over
///   two bars (a high-pass from 300 Hz falling to 20 Hz);
/// - a width ride into each drop: the song's sides narrow to 60 % over the
///   last four bars, and are back in full on the drop;
/// - a loop roll into the drops a roll builds into: the last two beats
///   play the beat before them in halves, then in quarters.
/// Nothing slides in pitch, and the top end is never cut.
void djTransitions(
  Float32List music,
  int sr, {
  required List<Section> parts,
  required double beat,
  List<double> rolls = const [],
  double? outroFrom,
}) {
  final frames = music.length ~/ 2;
  final bar = 4 * beat;
  int f(double t) => (t * sr).round().clamp(0, frames);
  for (var k = 0; k < parts.length; k++) {
    final e = parts[k].end;
    final next = k + 1 < parts.length ? parts[k + 1].start : double.infinity;
    // Only a real break: a bar or more before the next kick part, and the
    // song still playing.
    if (next - e < bar || e > frames / sr - 2 * bar) continue;
    // The echo-out.
    final from = f(e - beat), to = f(e);
    for (var c = 0; c < 2; c++) {
      final x = Float32List(to - from);
      for (var i = 0; i < x.length; i++) {
        x[i] = music[2 * (from + i) + c];
      }
      songBand(x, sr, 300, math.min(6600, 0.45 * sr));
      final fade = math.min((0.01 * sr).round(), x.length ~/ 2);
      for (var i = 0; i < fade; i++) {
        x[i] *= i / fade;
        x[x.length - 1 - i] *= i / fade;
      }
      var g = 0.5;
      for (var r = 0; r < 3; r++, g *= 0.5) {
        final at = to + r * (to - from);
        for (var i = 0; i < x.length && at + i < frames; i++) {
          music[2 * (at + i) + c] += g * x[i];
        }
      }
    }
    // The filter-in: the song's low end back over two bars.
    final a = f(e), b = f(math.min(next, e + 2 * bar));
    for (var c = 0; c < 2; c++) {
      var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
      for (var i = a; i < b; i++) {
        final u = (i - a) / math.max(1, b - a);
        final hz = 300 * math.pow(20 / 300, u);
        final w = 2 * math.pi * hz / sr;
        final cs = math.cos(w), al = math.sin(w) / (2 * 0.707);
        final a0 = 1 + al;
        final v = music[2 * i + c].toDouble();
        final y =
            ((1 + cs) / 2 * v -
                (1 + cs) * x1 +
                (1 + cs) / 2 * x2 +
                2 * cs * y1 -
                (1 - al) * y2) /
            a0;
        x2 = x1;
        x1 = v;
        y2 = y1;
        y1 = y;
        // (Crossfades back to the song over the last eighth.)
        final dry = ((u - 0.875) / 0.125).clamp(0.0, 1.0);
        music[2 * i + c] = (y * (1 - dry) + v * dry).toDouble();
      }
    }
  }
  for (final p in parts) {
    final d = p.start;
    if (d < 4 * bar || (outroFrom != null && (d - outroFrom).abs() < 0.01)) {
      continue;
    }
    // Only a drop after a break (a kick part ending right before is the
    // same drop going on).
    if (parts.any((q) => (q.end - d).abs() < bar && q.end <= d + 0.01)) {
      continue;
    }
    // The width ride.
    final a = f(d - 4 * bar), b = f(d);
    for (var i = a; i < b; i++) {
      final u = (i - a) / math.max(1, b - a);
      final w = 1 - 0.4 * u;
      final m = 0.5 * (music[2 * i] + music[2 * i + 1]);
      final s = 0.5 * (music[2 * i] - music[2 * i + 1]) * w;
      music[2 * i] = m + s;
      music[2 * i + 1] = m - s;
    }
    // The loop roll.
    if (!rolls.any((r) => (r - d).abs() < 0.05)) continue;
    final src = f(d - 3 * beat), start = f(d - 2 * beat);
    final half = f(d - 2.5 * beat) - src, quarter = half ~/ 2;
    if (half < 8) continue;
    final copy = Float32List.sublistView(music, 2 * src, 2 * start).sublist(0);
    final fade = math.min((0.004 * sr).round(), quarter ~/ 2);
    void place(int at, int len) {
      for (var i = 0; i < len && at + i < frames; i++) {
        final g = i < fade
            ? i / fade
            : i >= len - fade
            ? (len - i) / fade
            : 1.0;
        music[2 * (at + i)] = copy[2 * i] * g;
        music[2 * (at + i) + 1] = copy[2 * i + 1] * g;
      }
    }

    var at = start;
    for (var r = 0; r < 2; r++, at += half) {
      place(at, half);
    }
    for (var r = 0; r < 4; r++, at += quarter) {
      place(at, r == 3 ? f(d) - at : quarter);
    }
  }
}

// ------------------------------------------------------------ two songs

/// Bars of the joined song: song [src]'s bars [from]..[to], or (src null)
/// [to] - [from] bars that read as silent in [key].
class JoinBars {
  final Analysis? src;
  final int from, to;
  final SongKey key;
  const JoinBars(this.src, this.from, this.to, this.key);
  const JoinBars.fill(int bars, this.key) : src = null, from = 0, to = bars;
  int get bars => to - from;
}

/// The joined song's per-bar analysis: [pieces] one after the other, on
/// [beats] (the joined grid, its first downbeat at [downbeat]), the rest
/// ([Analysis.bpm], key, tuning ...) [lead]'s.
Analysis joinAnalysis(
  List<JoinBars> pieces, {
  required Analysis lead,
  required List<double> beats,
  required double duration,
  int downbeat = 0,
  String cut = '',
}) {
  List<T> col<T>(
    List<T> Function(Analysis) get,
    T Function(SongKey) fill, [
    int per = 1,
  ]) {
    if (get(lead).isEmpty) return const [];
    return [
      for (final p in pieces)
        if (p.src != null && get(p.src!).length >= per * p.to)
          ...get(p.src!).sublist(per * p.from, per * p.to)
        else
          for (var i = 0; i < per * p.bars; i++) fill(p.key),
    ];
  }

  return Analysis(
    closer: lead.closer,
    bpm: lead.bpm,
    beats: beats,
    downbeat: downbeat,
    cut: cut,
    key: lead.key,
    barDb: col((a) => a.barDb, (_) => -90.0),
    barLowDb: col((a) => a.barLowDb, (_) => -90.0),
    barMidDb: col((a) => a.barMidDb, (_) => -90.0),
    barDensity: col((a) => a.barDensity, (_) => 0.0),
    barRoots: col((a) => a.barRoots, (k) => k.root),
    duration: duration,
    steady: lead.steady,
    tempoDrift: lead.tempoDrift,
    beatLock: lead.beatLock,
    beatFix: lead.beatFix,
    lockOnHalf: lead.lockOnHalf,
    bassHz: lead.bassHz,
    bassHzQ75: lead.bassHzQ75,
    bassClarity: lead.bassClarity,
    barBassClarity: col((a) => a.barBassClarity, (_) => 0.0),
    barBassPc: col((a) => a.barBassPc, (k) => k.root),
    tuningCents: lead.tuningCents,
    shiftCents: lead.shiftCents,
    barBassHz: col((a) => a.barBassHz, (_) => 0.0),
    barBassStable: col((a) => a.barBassStable, (_) => 0.0),
    barKey: col((a) => a.barKey, (k) => keyCode(k.root, k.minor)),
    barKeyConf: col((a) => a.barKeyConf, (_) => 1.0),
    barRootConf: col((a) => a.barRootConf, (_) => 1.0),
    barTopPcs: col((a) => a.barTopPcs, (_) => const <int>[]),
    halfNotes: col((a) => a.halfNotes, (_) => -1, 2),
    keySure: lead.keySure,
    keyRunnerUp: lead.keyRunnerUp,
    keyMargin: lead.keyMargin,
    barNovelty: col((a) => a.barNovelty, (_) => 0.0),
    phraseBar: 0,
    phraseSure: lead.phraseSure,
    barHook: col((a) => a.barHook, (_) => 0.0),
  );
}

/// Where song [a] (bars counted from its phrases) is cut in a two-song
/// remix: its kick parts by [blockOn] (4-bar blocks, from planning it
/// alone). [drops] (1 or 2): how many drops it plays. Returns the bar range
/// it plays, [from] on a phrase line before the break into its first hook
/// drop ([lead]: from bar 0) and [to] on the phrase line after its last
/// drop (or its end).
({int from, int to}) twoSongCut(
  Analysis a,
  List<bool> blockOn, {
  required bool lead,
  int drops = 1,
}) {
  final n = math.min(blockOn.length, a.bars ~/ 4);
  // The kick parts, as block runs.
  final runs = <(int, int)>[];
  for (var i = 0; i < n;) {
    if (!blockOn[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && blockOn[j]) {
      j++;
    }
    runs.add((i, j));
    i = j;
  }
  int snapUp(int bar) => math.min(a.bars, (bar + 7) ~/ 8 * 8);
  if (runs.isEmpty) {
    final to = snapUp(math.min(a.bars, 64));
    return (from: 0, to: lead && a.bars >= 4 ? to ~/ 4 * 4 : to);
  }
  double hook((int, int) r) {
    if (a.barHook.length < 4 * r.$2) return 0;
    var s = 0.0;
    for (var b = 4 * r.$1; b < 4 * r.$2; b++) {
      s += a.barHook[b];
    }
    return s / (4 * (r.$2 - r.$1));
  }

  // The first hook drop: the first kick part of 16 bars or more that is
  // the hook, else the first that is the hook, else the first of 16 bars
  // or more, else the first.
  var k = runs.indexWhere((r) => r.$2 - r.$1 >= 4 && hook(r) >= 0.5);
  if (k < 0) k = runs.indexWhere((r) => hook(r) >= 0.5);
  if (k < 0) k = runs.indexWhere((r) => r.$2 - r.$1 >= 4);
  if (k < 0) k = 0;
  final last = math.min(runs.length - 1, k + drops - 1);
  final to = snapUp(4 * runs[last].$2);
  // (Whole 4-bar blocks, also where the song ends between two: the second
  // song's kick parts and the outro sit on that grid.)
  if (lead) return (from: 0, to: a.bars >= 4 ? to ~/ 4 * 4 : to);
  // The break before it: from the kick part before (or 16 bars back at
  // most), down to a phrase line.
  final d = 4 * runs[k].$1;
  final before = k > 0 ? 4 * runs[k - 1].$2 : 0;
  final from = math.max(math.max(before, d - 16), 0) ~/ 8 * 8;
  return (from: from, to: math.max(to, from + 8).clamp(0, a.bars));
}

/// The bars of [a]'s first hook drop by [blockOn] (as [twoSongCut] picks
/// it), or null when it has no kick parts.
({int from, int to})? hookDrop(Analysis a, List<bool> blockOn) {
  final n = math.min(blockOn.length, a.bars ~/ 4);
  final runs = <(int, int)>[];
  for (var i = 0; i < n;) {
    if (!blockOn[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && blockOn[j]) {
      j++;
    }
    runs.add((i, j));
    i = j;
  }
  if (runs.isEmpty) return null;
  double hook((int, int) r) {
    if (a.barHook.length < 4 * r.$2) return 0;
    var s = 0.0;
    for (var b = 4 * r.$1; b < 4 * r.$2; b++) {
      s += a.barHook[b];
    }
    return s / (4 * (r.$2 - r.$1));
  }

  var k = runs.indexWhere((r) => r.$2 - r.$1 >= 4 && hook(r) >= 0.5);
  if (k < 0) k = runs.indexWhere((r) => hook(r) >= 0.5);
  if (k < 0) k = runs.indexWhere((r) => r.$2 - r.$1 >= 4);
  if (k < 0) k = 0;
  return (from: 4 * runs[k].$1, to: 4 * runs[k].$2);
}

/// Whether two hooks can play at once (the Double drop finale): bar by
/// bar, [a]'s bars from [aFrom] and [b]'s from [bFrom] ([bars] of each)
/// hold the same notes (their root and top notes, 0.6 or more alike) on 75 %
/// of the bars or more. The keys must already match (same or relative).
bool hooksFit(Analysis a, int aFrom, Analysis b, int bFrom, int bars) {
  if (bars <= 0) return false;
  List<double> notes(Analysis s, int bar) {
    final v = List<double>.filled(12, 0);
    if (bar < s.barRoots.length) v[(s.barRoots[bar] % 12 + 12) % 12] += 1;
    if (bar < s.barTopPcs.length) {
      for (final pc in s.barTopPcs[bar]) {
        v[(pc % 12 + 12) % 12] += 1;
      }
    }
    return v;
  }

  var fit = 0;
  for (var i = 0; i < bars; i++) {
    final x = notes(a, aFrom + i), y = notes(b, bFrom + i);
    var xy = 0.0, xx = 0.0, yy = 0.0;
    for (var k = 0; k < 12; k++) {
      xy += x[k] * y[k];
      xx += x[k] * x[k];
      yy += y[k] * y[k];
    }
    if (xx > 0 && yy > 0 && xy / math.sqrt(xx * yy) >= 0.6) fit++;
  }
  return fit >= 0.75 * bars;
}

/// Two songs back to back (the two-song remix): [p] bars of kicks (0 for
/// none), song A's bars [aCut], an 8-bar kick bridge, song B's bars
/// [bCut], then (with [p]) an outro like [djExtend]'s. Both songs are
/// already at the joint tempo and key (interleaved stereo at [sr]).
///
/// The bridge: A's last beat echoes out (a beat apart, half as loud each
/// time, four times, 300 Hz to 6.6 kHz); in its last 4 bars B's 4 bars
/// before its cut come in under a high-pass falling from 1 kHz to 150 Hz,
/// so B's low end arrives on the first bar of its part. Each cut has a
/// 10 ms fade. [aBlocks] and [bBlocks]: each song's kick parts (4-bar
/// blocks, from planning it alone); the joined song keeps them, with kicks
/// all through the intro, the bridge and the outro.
///
/// [finale] (the Double drop finale): A's bars that play on top of B's
/// last drop, from its first downbeat, high-passed at 300 Hz so there is
/// one bass; both songs 3 dB lower there than alone.
DjFrame backToBack({
  required Float32List aMusic,
  required Analysis a,
  required ({int from, int to}) aCut,
  required List<bool> aBlocks,
  required Float32List bMusic,
  required Analysis b,
  required ({int from, int to}) bCut,
  required List<bool> bBlocks,
  required int sr,
  int p = 0,
  ({int from, int to})? finale,
}) {
  final beat = a.beatSec;
  final barSec = 4 * beat;
  const bridge = 8;
  double at(Analysis s, int bar) {
    if (s.downbeatIndex(bar) < s.beats.length) return s.barStart(bar);
    final last = (s.beats.length - 1 - s.downbeat) ~/ 4;
    return s.barStart(last) + (bar - last) * 4 * s.beatSec;
  }

  final fade = (0.01 * sr).round();
  final aF0 = (at(a, aCut.from) * sr).round();
  final aF1 = math.min(aMusic.length ~/ 2, (at(a, aCut.to) * sr).round());
  final bLead = math.min(4, bCut.from);
  final bF0 = (at(b, bCut.from) * sr).round();
  final bFLead = (at(b, bCut.from - bLead) * sr).round();
  final bF1 = math.min(bMusic.length ~/ 2, (at(b, bCut.to) * sr).round());
  final introF = (p * barSec * sr).round();
  final bridgeF = (bridge * barSec * sr).round();
  final bStartF = introF + (aF1 - aF0) + bridgeF;
  // The outro: from the last phrase line 8 bars or more before B's end.
  final bBars = bCut.to - bCut.from;
  var s = bBars - 8;
  while (s > 0 && s % 8 != 0) {
    s--;
  }
  s = math.max(0, s);
  final extra = p == 0 ? 0 : math.max(0, s + p - bBars);
  final tailF = p == 0 ? 0 : ((extra + 1) * barSec * sr).round();
  final total = bStartF + (bF1 - bF0) + tailF;
  final out = Float32List(2 * total);
  void copy(Float32List src, int f0, int f1, int to, {bool fadeIn = true}) {
    for (var i = f0; i < f1; i++) {
      final g = fadeIn && i < f0 + fade
          ? (i - f0) / fade
          : i > f1 - fade
          ? (f1 - i) / fade
          : 1.0;
      final j = to + (i - f0);
      if (j >= total) break;
      out[2 * j] += src[2 * i] * g;
      out[2 * j + 1] += src[2 * i + 1] * g;
    }
  }

  copy(aMusic, aF0, aF1, introF);
  // A's last beat echoes into the bridge.
  void echo(Float32List src, int f1, int to, int repeats) {
    final beatF = (beat * sr).round();
    final from = math.max(0, f1 - beatF);
    for (var c = 0; c < 2; c++) {
      final x = Float32List(f1 - from);
      for (var i = 0; i < x.length; i++) {
        x[i] = src[2 * (from + i) + c];
      }
      songBand(x, sr, 300, math.min(6600, 0.45 * sr));
      for (var i = 0; i < math.min(fade, x.length ~/ 2); i++) {
        x[i] *= i / fade;
        x[x.length - 1 - i] *= i / fade;
      }
      var g = 0.5;
      for (var k = 1; k <= repeats; k++, g *= 0.5) {
        final o = to + (k - 1) * beatF;
        for (var i = 0; i < x.length && o + i < total; i++) {
          out[2 * (o + i) + c] += g * x[i];
        }
      }
    }
  }

  echo(aMusic, aF1, introF + (aF1 - aF0), 4);
  // B: its lead-in under the bridge's last bars (filtered in), then its
  // part, one piece of audio.
  final leadAt = bStartF - (bF0 - bFLead);
  copy(bMusic, bFLead, bF1, leadAt);
  if (bF0 > bFLead) {
    for (var c = 0; c < 2; c++) {
      var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
      final n = bF0 - bFLead;
      final xf = math.min(n, (0.05 * sr).round());
      for (var i = 0; i < n; i++) {
        final j = leadAt + i;
        final u = i / n;
        final hz = 1000 * math.pow(150 / 1000, u);
        final w = 2 * math.pi * hz / sr;
        final cs = math.cos(w), al = math.sin(w) / (2 * 0.707);
        final v = out[2 * j + c].toDouble();
        final y =
            ((1 + cs) / 2 * v -
                (1 + cs) * x1 +
                (1 + cs) / 2 * x2 +
                2 * cs * y1 -
                (1 - al) * y2) /
            (1 + al);
        x2 = x1;
        x1 = v;
        y2 = y1;
        y1 = y;
        // (Back to the full song over the last 50 ms.)
        final dry = i >= n - xf ? (i - (n - xf)) / xf : 0.0;
        out[2 * j + c] = y * (1 - dry) + v * dry;
      }
    }
  }
  if (p > 0) echo(bMusic, bF1, bStartF + (bF1 - bF0), 4);
  // The Double drop finale: A's hook on B's last drop.
  final bOn = [
    for (var k = bCut.from ~/ 4; k < (bCut.to + 3) ~/ 4; k++)
      k < bBlocks.length && bBlocks[k],
  ];
  final lastOn = bOn.lastIndexOf(true);
  if (finale != null && lastOn >= 0) {
    var first = lastOn;
    while (first > 0 && bOn[first - 1]) {
      first--;
    }
    final dropBar = bCut.from + 4 * first;
    final bars = math.min(finale.to - finale.from, 4 * (lastOn + 1 - first));
    final d0 = bStartF + ((at(b, dropBar) - at(b, bCut.from)) * sr).round();
    final s0 = (at(a, finale.from) * sr).round();
    final len = math.min(
      ((at(a, finale.from + bars) - at(a, finale.from)) * sr).round(),
      math.min(aMusic.length ~/ 2 - s0, total - d0),
    );
    if (len > 2 * fade) {
      const down = 0.7079; // -3 dB
      final xf = (0.02 * sr).round();
      for (var c = 0; c < 2; c++) {
        final x = Float32List(len);
        for (var i = 0; i < len; i++) {
          x[i] = aMusic[2 * (s0 + i) + c];
        }
        songBand(x, sr, 300, null);
        for (var i = 0; i < len; i++) {
          // (B eases down to -3 dB over 20 ms at the drop and back after.)
          final g = i < fade
              ? i / fade
              : i >= len - fade
              ? (len - i) / fade
              : 1.0;
          final bg = i < xf
              ? 1 - (1 - down) * i / xf
              : i >= len - xf
              ? down + (1 - down) * (i - (len - xf)) / xf
              : down;
          final j = d0 + i;
          out[2 * j + c] = out[2 * j + c] * bg + down * g * x[i];
        }
      }
    }
  }
  // The beat grid.
  final beats = <double>[for (var i = 0; i < 4 * p; i++) i * beat];
  final intro = p * barSec;
  final aT0 = at(a, aCut.from);
  for (var i = a.downbeatIndex(aCut.from); i < a.downbeatIndex(aCut.to); i++) {
    beats.add(intro + (i < a.beats.length ? a.beats[i] : _past(a, i)) - aT0);
  }
  final aEnd = intro + (aF1 - aF0) / sr;
  for (var i = 0; i < 4 * bridge; i++) {
    beats.add(aEnd + i * beat);
  }
  final bT0 = at(b, bCut.from), bAt = bStartF / sr;
  for (var i = b.downbeatIndex(bCut.from); i <= b.downbeatIndex(bCut.to); i++) {
    beats.add(bAt + (i < b.beats.length ? b.beats[i] : _past(b, i)) - bT0);
  }
  for (var i = 1; i <= 4 * extra + 4; i++) {
    beats.add(beats.last + beat);
  }
  SongKey keyAt(Analysis s, int bar) =>
      s.keyAt(bar.clamp(0, math.max(0, s.bars - 1)));
  final pieces = [
    JoinBars.fill(p, keyAt(a, aCut.from)),
    JoinBars(a, aCut.from, aCut.to, a.key),
    JoinBars.fill(bridge ~/ 2, keyAt(a, aCut.to - 1)),
    JoinBars.fill(bridge ~/ 2, keyAt(b, bCut.from)),
    JoinBars(b, bCut.from, bCut.to, b.key),
    JoinBars.fill(extra, keyAt(b, bCut.to - 1)),
  ];
  final aOut = joinAnalysis(
    pieces,
    lead: a,
    beats: beats,
    duration: total / sr,
  );
  // The kick parts: each song's own, kicks all through the bridge.
  List<bool> part(List<bool> on, ({int from, int to}) cut) => [
    for (var k = cut.from ~/ 4; k < (cut.to + 3) ~/ 4; k++)
      k < on.length && on[k],
  ];
  final aPart = part(aBlocks, aCut);
  final blocks = [
    for (var i = 0; i < p ~/ 4; i++) true,
    ...aPart.take((aCut.to - aCut.from) ~/ 4),
    for (var i = 0; i < bridge ~/ 4; i++) true,
    ...part(bBlocks, bCut),
    for (var i = 0; i < (extra + 3) ~/ 4; i++) true,
  ];
  final bBar0 = p + (aCut.to - aCut.from) + bridge;
  return DjFrame(
    out,
    aOut,
    DjEdges(
      p,
      p == 0 ? aOut.bars + 1 : bBar0 + s,
      p == 0 ? aOut.bars + 1 : bBar0 + s + p,
      bBar0 + bBars,
      blocks: blocks,
      songB: bBar0 - bridge ~/ 2,
    ),
  );
}

/// Beat [i] of [a] past its last measured beat, on at its tempo.
double _past(Analysis a, int i) =>
    a.beats.last + (i - a.beats.length + 1) * a.beatSec;

/// How the two songs of a two-song remix join.
enum TwoSongJoin {
  backToBack('Back to back'),
  mashup('Mashup'),
  doubleDrop('Double drop finale');

  final String label;
  const TwoSongJoin(this.label);
}

/// The second song of a two-song remix (song B; the song picked first is
/// song A, which leads).
class SecondSong {
  final String path;
  final TwoSongJoin join;

  /// Two drops of each song (else one).
  final bool full;
  const SecondSong(
    this.path, {
    this.join = TwoSongJoin.backToBack,
    this.full = false,
  });

  Map<String, Object> toJson() => {
    'path': path,
    'join': join.name,
    if (full) 'full': true,
  };

  static SecondSong? fromJson(Object? j) {
    if (j is! Map || j['path'] is! String) return null;
    return SecondSong(
      j['path'] as String,
      join: TwoSongJoin.values.firstWhere(
        (v) => v.name == j['join'],
        orElse: () => TwoSongJoin.backToBack,
      ),
      full: j['full'] == true,
    );
  }
}

/// The share of each bar of [a] that the song's voice holds (0..1, from
/// [centreShare] of [music]; a quiet stretch holds none, and a song that
/// is nearly mono reads as no voice anywhere).
List<double> barVoiceShare(Float32List music, int sr, Analysis a) {
  final cs = centreShare(music, sr);
  final sorted = [...cs.share]..sort();
  double q(double p) =>
      sorted.isEmpty ? 0 : sorted[((sorted.length - 1) * p).round()];
  final knows = q(0.9) - q(0.1) > 0.1;
  final power = [...cs.power]..sort();
  final mid = power.isEmpty ? 0.0 : power[power.length ~/ 2];
  return [
    for (var b = 0; b < a.bars; b++)
      () {
        if (!knows || a.downbeatIndex(b + 1) >= a.beats.length) return 0.0;
        final f0 = (a.barStart(b) * sr / cs.hop).floor().clamp(
          0,
          cs.share.length,
        );
        final f1 = (a.barStart(b + 1) * sr / cs.hop).ceil().clamp(
          f0,
          cs.share.length,
        );
        if (f1 <= f0) return 0.0;
        var s = 0.0;
        for (var f = f0; f < f1; f++) {
          if (cs.power[f] >= 0.05 * mid) s += cs.share[f];
        }
        return s / (f1 - f0);
      }(),
  ];
}

/// A's voice over B's music (the two-song remix's Mashup), with [p] bars
/// of kicks before and after (0 for none). Both songs are already at the
/// joint tempo and in B's key ([b] leads).
///
/// The bed: B's 8-bar phrases where its voice holds under 0.3 of every
/// bar ([bVoice], see [barVoiceShare]), in their order; fewer than 16 such
/// bars: a [StateError]. The voice: A's main line ([voiceEstimate]),
/// never stretched apart from A: its hook (8 bars that are the hook and
/// sung, see [Analysis.barHook]) over the bed's kick parts (B's own,
/// [bBlocks]), its sung verses in order over the rest, each starting on a
/// phrase line. While the voice sings, the bed's middle dips (-4 dB at
/// 800 Hz, -3 dB at 2.5 kHz, attack 10 ms, release 150 ms), so the voice
/// sits in it.
DjFrame mashup({
  required Float32List aMusic,
  required Analysis a,
  required List<double> aVoice,
  required Float32List bMusic,
  required Analysis b,
  required List<double> bVoice,
  required List<bool> bBlocks,
  required int sr,
  int p = 0,
}) {
  final beat = b.beatSec;
  final barSec = 4 * beat;
  final whole = (b.beats.length - 1 - b.downbeat) ~/ 4;
  // The bed's phrases.
  final bed = <int>[
    for (var s = 0; s + 8 <= math.min(b.bars, whole); s += 8)
      if ([
        for (var k = s; k < s + 8; k++) k < bVoice.length ? bVoice[k] : 1.0,
      ].every((v) => v < 0.3))
        s,
  ];
  if (bed.length < 2) {
    throw StateError(
      'Song B sings almost all the time, so its music can\'t carry another '
      'voice. Try Back to back.',
    );
  }
  // A's sung phrases: its hook, and its verses.
  final aWhole = (a.beats.length - 1 - a.downbeat) ~/ 4;
  double mean(List<double> v, int s) {
    var t = 0.0;
    for (var k = s; k < s + 8; k++) {
      t += k < v.length ? v[k] : 0;
    }
    return t / 8;
  }

  final sung = [
    for (var s = 0; s + 8 <= math.min(a.bars, aWhole); s += 8)
      if (mean(aVoice, s) >= 0.5) s,
  ];
  if (sung.isEmpty) {
    throw StateError(
      'Song A has no clear voice to lay over song B. Try Back to back.',
    );
  }
  var hook = sung.first;
  var best = -1.0;
  for (final s in sung) {
    final h = mean(a.barHook, s);
    if (h > best) {
      best = h;
      hook = s;
    }
  }
  final verses = [
    for (final s in sung)
      if (s != hook) s,
  ];
  // The joined bars: the bed's phrases, back to back.
  final onOf = [
    for (final s in bed) s ~/ 4 < bBlocks.length && bBlocks[s ~/ 4],
  ];
  final fade = (0.01 * sr).round();
  final introF = (p * barSec * sr).round();
  double at(Analysis s, int bar) => s.downbeatIndex(bar) < s.beats.length
      ? s.barStart(bar)
      : s.barStart(0) + bar * 4 * s.beatSec;
  final segF = [for (final s in bed) ((at(b, s + 8) - at(b, s)) * sr).round()];
  final bedF = segF.fold(0, (x, y) => x + y);
  final bedBars = 8 * bed.length;
  var o = bedBars - 8;
  while (o > 0 && o % 8 != 0) {
    o--;
  }
  final extra = p == 0 ? 0 : math.max(0, o + p - bedBars);
  final tailF = p == 0 ? 0 : ((extra + 1) * barSec * sr).round();
  final total = introF + bedF + tailF;
  final out = Float32List(2 * total);
  final voice = Float32List(total);
  final beats = <double>[for (var i = 0; i < 4 * p; i++) i * beat];
  var pos = introF;
  var verse = 0;
  for (var k = 0; k < bed.length; k++) {
    final s = bed[k];
    final f0 = (at(b, s) * sr).round();
    final joinsOn = k > 0 && bed[k - 1] + 8 == s;
    final joinsNext = k + 1 < bed.length && bed[k + 1] == s + 8;
    for (var i = 0; i < segF[k]; i++) {
      final src = f0 + i;
      if (src >= bMusic.length ~/ 2) break;
      final g = !joinsOn && i < fade
          ? i / fade
          : !joinsNext && i >= segF[k] - fade
          ? (segF[k] - i) / fade
          : 1.0;
      out[2 * (pos + i)] = bMusic[2 * src] * g;
      out[2 * (pos + i) + 1] = bMusic[2 * src + 1] * g;
    }
    final t0 = at(b, s), at0 = pos / sr;
    for (var i = b.downbeatIndex(s); i < b.downbeatIndex(s + 8); i++) {
      beats.add(at0 + (i < b.beats.length ? b.beats[i] : _past(b, i)) - t0);
    }
    // A's voice: the hook over kick parts, a verse over the rest.
    final from = onOf[k] || verses.isEmpty
        ? hook
        : verses[verse++ % verses.length];
    final v0 = (at(a, from) * sr).round();
    final v1 = (at(a, from + 8) * sr).round();
    final v = voiceEstimate(aMusic, sr, v0, v1);
    for (var i = 0; i < v.length && pos + i < total; i++) {
      final g = i < fade
          ? i / fade
          : i >= v.length - fade
          ? (v.length - i) / fade
          : 1.0;
      voice[pos + i] += v[i] * g;
    }
    pos += segF[k];
  }
  for (var i = 1; i <= 4 * extra + 4; i++) {
    beats.add(beats.last + beat);
  }
  if (p > 0) {
    // The bed's last beat echoes out under the outro.
    final beatF = (beat * sr).round();
    final from = math.max(introF, introF + bedF - beatF);
    for (var c = 0; c < 2; c++) {
      final x = Float32List(introF + bedF - from);
      for (var i = 0; i < x.length; i++) {
        x[i] = out[2 * (from + i) + c];
      }
      songBand(x, sr, 300, math.min(6600, 0.45 * sr));
      var g = 0.5;
      for (var r = 0; r < 4; r++, g *= 0.5) {
        final o0 = introF + bedF + r * beatF;
        for (var i = 0; i < x.length && o0 + i < total; i++) {
          out[2 * (o0 + i) + c] += g * x[i];
        }
      }
    }
  }
  _voiceDip(out, voice, sr);
  for (var i = 0; i < total; i++) {
    out[2 * i] += voice[i];
    out[2 * i + 1] += voice[i];
  }
  final pieces = [
    JoinBars.fill(p, b.keyAt(0)),
    for (final s in bed) JoinBars(b, s, s + 8, b.key),
    JoinBars.fill(extra, b.keyAt(math.max(0, b.bars - 1))),
  ];
  final aOut = joinAnalysis(
    pieces,
    lead: b,
    beats: beats,
    duration: total / sr,
  );
  final blocks = [
    for (var i = 0; i < p ~/ 4; i++) true,
    for (final on in onOf) ...[on, on],
    for (var i = 0; i < (extra + 3) ~/ 4; i++) true,
  ];
  return DjFrame(
    out,
    aOut,
    DjEdges(
      p,
      p == 0 ? aOut.bars + 1 : p + o,
      p == 0 ? aOut.bars + 1 : p + o + p,
      p + bedBars,
      blocks: blocks,
      songB: 0,
    ),
  );
}

/// Dips the middle of [music]'s Mid (interleaved stereo, in place) while
/// [voice] sings: -4 dB at 800 Hz and -3 dB at 2.5 kHz (Q 1) at the
/// voice's full level, less as it gets quieter (attack 10 ms, release
/// 150 ms).
void _voiceDip(Float32List music, Float32List voice, int sr) {
  final n = math.min(music.length ~/ 2, voice.length);
  final env = Float32List(n);
  final att = math.exp(-1 / (0.01 * sr)), rel = math.exp(-1 / (0.15 * sr));
  var e = 0.0;
  for (var i = 0; i < n; i++) {
    final x = voice[i].abs();
    e = x > e ? att * e + (1 - att) * x : rel * e + (1 - rel) * x;
    env[i] = e;
  }
  final sorted = [for (var i = 0; i < n; i += 64) env[i]]..sort();
  final full = sorted.isEmpty ? 0.0 : sorted[(sorted.length * 9) ~/ 10];
  if (full <= 1e-6) return;
  final mid = Float32List(n);
  for (var i = 0; i < n; i++) {
    mid[i] = 0.5 * (music[2 * i] + music[2 * i + 1]);
  }
  final y = Float32List.fromList(mid);
  for (final (hz, db) in const [(800.0, -4.0), (2500.0, -3.0)]) {
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
    final w = 2 * math.pi * hz / sr;
    final cs = math.cos(w), al = math.sin(w) / 2; // Q 1
    for (var i = 0; i < n; i++) {
      if (i % 32 == 0) {
        final g = db * (env[i] / full).clamp(0.0, 1.0);
        final amp = math.pow(10, g / 40).toDouble();
        final a0 = 1 + al / amp;
        b0 = (1 + al * amp) / a0;
        b1 = -2 * cs / a0;
        b2 = (1 - al * amp) / a0;
        a1 = -2 * cs / a0;
        a2 = (1 - al / amp) / a0;
      }
      final v = y[i];
      final r = b0 * v + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = v;
      y2 = y1;
      y1 = r;
      y[i] = r;
    }
  }
  for (var i = 0; i < n; i++) {
    final d = y[i] - mid[i];
    music[2 * i] += d;
    music[2 * i + 1] += d;
  }
}
