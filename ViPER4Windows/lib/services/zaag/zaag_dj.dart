// DJ mode's mixable intro and outro: bars of kicks before the song and
// after it, so the edit mixes into a DJ set (see [djExtend]).

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';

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
  const DjEdges(this.intro, this.outroFrom, this.outroTo, this.songEnd);

  /// Bar [b] is in the intro or the outro.
  bool edge(int b) => b < intro || (b >= outroFrom && b < outroTo);

  /// For the saved analysis (the editor plans with it again).
  List<int> toJson() => [intro, outroFrom, outroTo, songEnd];

  static DjEdges? fromJson(Object? j) {
    if (j is! List || j.length != 4) return null;
    final v = [for (final x in j) (x as num).toInt()];
    return DjEdges(v[0], v[1], v[2], v[3]);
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
    _band(x, sr, 300, math.min(6600, 0.45 * sr));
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
/// low-pass).
void _band(Float32List x, int sr, double lo, double hi) {
  for (final (f, high) in [(lo, true), (hi, false)]) {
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
