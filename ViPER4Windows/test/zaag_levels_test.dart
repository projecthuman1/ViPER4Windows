// Levels and endings in renderZaag on synthetic songs: the natural
// ending of a source that stops dead, the kick level by ear, the level of
// the parts without kicks.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

/// RMS (dBFS) of interleaved stereo [x] over frames [a, b).
double _rmsDb(Float32List x, int a, int b) {
  var s = 0.0;
  for (var i = 2 * a; i < 2 * b; i++) {
    s += x[i] * x[i];
  }
  return 10 * math.log(s / (2 * (b - a)) + 1e-20) / math.ln10;
}

/// A noise song at [level] (peak) that, with [fadeOut], fades to silence
/// over its last 3 s.
Float32List _noise(
  int frames,
  double level, {
  bool fadeOut = false,
  int sr = 8000,
}) {
  final x = Float32List(frames * 2);
  final rnd = math.Random(3);
  for (var i = 0; i < frames; i++) {
    final left = (frames - i) / sr;
    final g = fadeOut ? (left / 3).clamp(0.0, 1.0) : 1.0;
    x[2 * i] = x[2 * i + 1] = level * g * (rnd.nextDouble() * 2 - 1);
  }
  return x;
}

// A synthetic edit for the mix rules: a 160 BPM grid song of 48 bars,
// bars 8-40 loud (the kick part), as in zaag_mix_test.
const _sr = 16000;

Analysis _grid({List<double>? barDb}) {
  const bpm = 160.0;
  const beat = 60 / bpm;
  const bars = 48;
  return Analysis(
    bpm: bpm,
    beats: [for (var i = 0; i < bars * 4 + 1; i++) i * beat],
    downbeat: 0,
    key: const SongKey(7, false, 0.8),
    barDb:
        barDb ??
        [for (var b = 0; b < bars; b++) b >= 8 && b < 40 ? -12.0 : -26],
    duration: bars * 4 * beat,
  );
}

/// Noise music (low-heavy) with a bass line; [gainAt] gives each bar's
/// level (default: 1 in bars 8-40, 0.7 elsewhere).
Float32List _music(
  Analysis a, {
  double mid = 0.15,
  double Function(int bar)? gainAt,
}) {
  final n = (a.duration * _sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(4);
  var lp = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final bar = (t / (4 * a.beatSec)).floor().clamp(0, a.bars - 1);
    final g = gainAt?.call(bar) ?? (bar >= 8 && bar < 40 ? 1.0 : 0.7);
    final w = rnd.nextDouble() * 2 - 1;
    lp += 0.2 * (w - lp);
    x[2 * i] = x[2 * i + 1] =
        g * (mid * w + 0.4 * lp + 0.3 * math.sin(2 * math.pi * 50 * t));
  }
  return x;
}

/// A kick: a [hz] body plus a [click] amount of 1-3 kHz edge.
Float32List _kick({double click = 0.1, double hz = 55}) {
  final k = Float32List((0.3 * _sr).round() * 2);
  final rnd = math.Random(9);
  for (var i = 0; i < k.length ~/ 2; i++) {
    final t = i / _sr;
    final body = math.exp(-t * 9) * math.sin(2 * math.pi * hz * t);
    final edge =
        math.exp(-t * 30) *
        (math.sin(2 * math.pi * 1500 * t) + 0.5 * (rnd.nextDouble() * 2 - 1));
    k[2 * i] = k[2 * i + 1] = body + click * edge;
  }
  return k;
}

ZaagOptions _style(String name) {
  final o = ZaagOptions();
  zaagPresets.firstWhere((p) => p.name == name).apply(o);
  // (A flavor brings rules of its own, see flavorMix.)
  return before44(o)
    ..fills = Fills.off
    ..pauses = Pauses.off
    ..structure = Structure.off;
}

// Hand-made edits for the parts without kicks: 160 BPM, a kick on every
// beat of [drops] (bars), noise music whose RMS in each bar is set by
// [barDb] (with [spikes]: a short burst on every beat, 12 dB over the bar).
const _pBeat = 60 / 160;
const _pBar = 4 * _pBeat;
double _bt(num bar) => bar * _pBar;

Float32List _partsSong(
  double Function(int bar) barDb, {
  int bars = 80,
  bool Function(int bar)? spikes,
}) {
  final n = (bars * _pBar * _sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(4);
  var lp = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final w = rnd.nextDouble() * 2 - 1;
    lp += 0.2 * (w - lp);
    x[2 * i] = x[2 * i + 1] =
        0.15 * w + 0.4 * lp + 0.3 * math.sin(2 * math.pi * 50 * t);
  }
  var ss = 0.0;
  for (final v in x) {
    ss += v * v;
  }
  final baseDb = 10 * math.log(ss / x.length) / math.ln10;
  final spike = (0.004 * _sr).round();
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final b = (t / _pBar).floor().clamp(0, bars - 1);
    var g = math.pow(10, (barDb(b) - baseDb) / 20).toDouble();
    if (spikes?.call(b) ?? false) {
      if (i % (_pBeat * _sr).round() < spike) g *= 4;
    }
    x[2 * i] *= g;
    x[2 * i + 1] *= g;
  }
  return x;
}

ZaagPlan _partsPlan(
  List<(int, int)> drops, {
  List<Section> loudBreaks = const [],
}) => ZaagPlan(
  [
    for (final (a, b) in drops)
      for (var i = a * 4; i < b * 4; i++) KickHit(i * _pBeat, 1, _pBeat, 0.55),
  ],
  [for (final (a, b) in drops) Section(_bt(a), _bt(b))],
  const [],
  _pBeat,
  barSec: _pBar,
  loudBreaks: loudBreaks,
);

/// What the limiter took in [a, b) seconds: the output over the input
/// (both untouched by kicks there) per 5 ms, in dB under its median, as
/// (the median gain, 95th percentile, max).
(double, double, double) _limited(
  Float32List input,
  Float32List out,
  double a,
  double b,
) {
  final w = (0.005 * _sr).round();
  final g = <double>[];
  for (var i = (a * _sr).round(); i + w <= (b * _sr).round(); i += w) {
    var si = 0.0, so = 0.0;
    for (var j = i; j < i + w; j++) {
      si += input[2 * j] * input[2 * j];
      so += out[2 * j] * out[2 * j];
    }
    if (si > 1e-12) g.add(10 * math.log(so / si) / math.ln10);
  }
  g.sort();
  final med = g[g.length ~/ 2];
  return (med, med - g[(g.length * 0.05).floor()], med - g.first);
}

void main() {
  group('natural ending', () {
    const sr = 8000;

    test('a hard cut at full level fades out over its last bar', () {
      final x = _noise(20 * sr, 0.5);
      naturalEndFade(x, sr, 1.5, outroStart: 12);
      // Silent at the very end, untouched before the fade.
      expect(_rmsDb(x, 20 * sr - sr ~/ 20, 20 * sr), lessThan(-50));
      final y = _noise(20 * sr, 0.5);
      for (var i = 0; i < 2 * (20 * sr - (1.5 * sr).round()); i++) {
        expect(x[i], y[i]);
      }
      // The last 300 ms fall in every 50 ms step.
      var last = double.infinity;
      for (var k = 6; k >= 1; k--) {
        final b = 20 * sr - (k - 1) * sr ~/ 20;
        final v = _rmsDb(x, b - sr ~/ 20, b);
        expect(v, lessThan(last));
        last = v;
      }
    });

    test('the fade is at most 2 s and 30 % of the outro (or the edit)', () {
      // A slow bar: 2 s at most.
      final a = _noise(20 * sr, 0.5);
      naturalEndFade(a, sr, 3.0, outroStart: 10);
      final b = _noise(20 * sr, 0.5);
      final from = 20 * sr - 2 * sr;
      expect(a[2 * from - 2], b[2 * from - 2]);
      expect(a[2 * from + 2 * sr ~/ 2], isNot(b[2 * from + 2 * sr ~/ 2]));
      // A 2 s outro: 0.6 s.
      final c = _noise(20 * sr, 0.5);
      naturalEndFade(c, sr, 1.5, outroStart: 18);
      final f = 20 * sr - (0.6 * sr).round();
      expect(c[2 * (f - 1)], b[2 * (f - 1)]);
      expect(c[2 * (f + 100)], isNot(b[2 * (f + 100)]));
      // Kicks to the very end (no outro): 30 % of the edit, so the bar.
      final d = _noise(20 * sr, 0.5);
      naturalEndFade(d, sr, 1.5, outroStart: 20);
      final g = 20 * sr - (1.5 * sr).round();
      expect(d[2 * (g - 1)], b[2 * (g - 1)]);
      expect(d[2 * (g + 100)], isNot(b[2 * (g + 100)]));
    });

    test('a song that ends quietly keeps its ending exactly', () {
      final x = _noise(20 * sr, 0.5, fadeOut: true);
      final y = Float32List.fromList(x);
      naturalEndFade(x, sr, 1.5, outroStart: 12);
      expect(x, y);
    });

    test('renderZaag fades a loud natural end, and only that', () {
      const bpm = 150.0;
      const beat = 60 / bpm;
      const bars = 24;
      final a = Analysis(
        bpm: bpm,
        beats: [for (var i = 0; i < bars * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(7, false, 0.8),
        barDb: List.filled(bars, -12.0),
        duration: bars * 4 * beat,
      );
      final o = ZaagOptions(
        ending: Ending.natural,
        structure: Structure.off,
        pauses: Pauses.off,
      );
      final plan = planKicks(a, 1, o);
      final frames = (a.duration * sr).round();
      final kick = Float32List((0.2 * sr).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            math.exp(-12 * i / sr) * math.sin(2 * math.pi * 55 * i / sr);
      }
      final loud = _noise(frames, 0.4);
      final s = renderZaag(loud, sr, plan, (_) => kick, o, adaptiveMix: false);
      expect(s.frames, frames);
      expect(_rmsDb(loud, frames - sr ~/ 20, frames), lessThan(-50));
      // The same song fading out by itself ends as it did.
      final quiet = _noise(frames, 0.4, fadeOut: true);
      renderZaag(quiet, sr, plan, (_) => kick, o, adaptiveMix: false);
      expect(_rmsDb(quiet, frames - sr ~/ 10, frames), lessThan(-40));
    });
  });

  group('kick level by ear', () {
    test('a sub-heavy kick 2.7 dB under the reference gets all of it', () {
      // A 40 Hz body without any edge: K-weighting hears little of it, so
      // the RMS match leaves it well under the style's loudness.
      final o = _style('Terror');
      final ref = mixRefFor(o);
      final a = _grid();
      final s = renderZaag(
        _music(a),
        _sr,
        planKicks(a, 1, o),
        (_) => _kick(click: 0, hz: 40),
        o,
      );
      expect(ref.hitK - s.rawHitK, greaterThan(2));
      expect(s.kickCorrDb, greaterThan(1.5));
      expect(s.kickCorrDb, lessThanOrEqualTo(3));
      expect(s.kickHitVsMusicK, closeTo(ref.hitK, 0.1));
      // Still under the voice, and the hits limited no more than allowed.
      expect(s.vocalVsKickDb, greaterThanOrEqualTo(1.0 - 1e-6));
      expect(
        s.limOnHitDb,
        lessThanOrEqualTo(math.max(1.0, ref.limitDb) + 0.15),
      );
    });

    test('the correction stops at 3 dB', () {
      // Terror wants the kicks 6 dB over the music by ear; a 30 Hz body
      // without any edge is heard far under that.
      final o = _style('Terror');
      final ref = mixRefFor(o);
      final a = _grid();
      final s = renderZaag(
        _music(a),
        _sr,
        planKicks(a, 1, o),
        (_) => _kick(click: 0, hz: 30),
        o,
      );
      expect(ref.hitK - s.rawHitK, greaterThan(3));
      expect(s.kickCorrDb, closeTo(3, 1e-9));
    });
  });

  group('parts without kicks', () {
    // Drops at -12 dB in bars 8-24, 32-48 and 56-72.
    const drops = [(8, 24), (32, 48), (56, 72)];
    double dropOr(int b, double other) =>
        drops.any((d) => b >= d.$1 && b < d.$2) ? -12 : other;
    ZaagOptions uptempo() => _style('Uptempo')..ending = Ending.natural;

    test('an intro as loud as the drops is not lifted into the limiter', () {
      final song = _partsSong(
        (b) => dropOr(b, b < 8 ? -12 : -18),
        spikes: (b) => b < 8,
      );
      final input = Float32List.fromList(song);
      renderZaag(song, _sr, _partsPlan(drops), (_) => _kick(), uptempo());
      final (_, p95, max) = _limited(input, song, _bt(1), _bt(7));
      expect(p95, lessThanOrEqualTo(1.5));
      expect(max, lessThanOrEqualTo(3.5));
    });

    test('a spiky break is brought down until the limiter barely touches '
        'it', () {
      final song = _partsSong(
        (b) => dropOr(b, -18),
        spikes: (b) => b >= 24 && b < 32,
      );
      final input = Float32List.fromList(song);
      final s = renderZaag(
        song,
        _sr,
        _partsPlan(drops),
        (_) => _kick(),
        uptempo(),
      );
      final (_, p95, max) = _limited(input, song, _bt(25), _bt(31));
      expect(s.restSpanCorrDb[0], lessThan(s.restCorrDb - 1));
      expect(p95, lessThanOrEqualTo(1.5));
      expect(max, lessThanOrEqualTo(3.5));
      // The other break is not pulled down with it.
      expect(s.restSpanCorrDb[1], lessThanOrEqualTo(s.restCorrDb));
      expect(s.restSpanCorrDb[1], greaterThan(s.restSpanCorrDb[0] + 3));
    });

    test('loud breaks alone are still set: 1.5 LU under the reference gap, '
        '2.5 to 5 LU under the drops', () {
      // Kicks from the start to the end but for one loud break (12 s).
      for (final name in ['Uptempo', 'Raw uptempo', 'Hard']) {
        final o = _style(name)..ending = Ending.natural;
        final ref = mixRefFor(o);
        final song = _partsSong((b) => b >= 24 && b < 32 ? -12.5 : -12);
        final s = renderZaag(
          song,
          _sr,
          _partsPlan(
            [(0, 24), (32, 80)],
            loudBreaks: [Section(_bt(24), _bt(32))],
          ),
          (_) => _kick(),
          o,
        );
        expect(s.restSpanCorrDb, hasLength(1), reason: name);
        expect(s.restSpanCorrDb[0], lessThan(0), reason: name);
        // Within the 0.5 LU it is left alone in (and the limiter's give):
        // Raw uptempo's own gap (-0.14) would leave it 1.6 LU under.
        final want = (ref.restGapLu - 1.5).clamp(-4.25, -3.25);
        expect(s.restGapLu, closeTo(want, 0.75), reason: name);
        expect(s.restGapLu, inInclusiveRange(-5.0, -2.5), reason: name);
      }
    });

    test('a loud break too short to measure is never raised', () {
      // A 2-bar loud break (3 s) between quiet ordinary parts that are
      // lifted, and a spiky break the limiter trial brings down: the
      // second look added its give-back to the loud break too.
      const drops = [(8, 24), (26, 48), (56, 72)];
      final o = uptempo();
      final song = _partsSong(
        (b) => b >= 24 && b < 26
            ? -12.5
            : drops.any((d) => b >= d.$1 && b < d.$2)
            ? -12
            : b >= 48 && b < 56
            ? -10
            : -19,
        spikes: (b) => b >= 48 && b < 56,
      );
      final s = renderZaag(
        song,
        _sr,
        _partsPlan(drops, loudBreaks: [Section(_bt(24), _bt(26))]),
        (_) => _kick(),
        o,
      );
      expect(s.restCorrDb, greaterThan(2), reason: 'the others go up');
      expect(s.restSpanCorrDb[0], lessThanOrEqualTo(0));
    });
  });
}
