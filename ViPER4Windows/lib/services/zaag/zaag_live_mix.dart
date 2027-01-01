// The editor's live sound: the finished edit, with the stretches the user
// changed since played from the edit without its kicks (ZaagResult.bed)
// plus the kicks as they are now (ZaagHitPreview.layer). A preview, made in
// an instant: the song around a moved kick keeps the duck and level it was
// rendered with. "Remake" makes it for real.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_beat_kick.dart' show KickBend, KickCut;
import 'zaag_render.dart';
import 'zaag_studio.dart';
import 'zaag_studio_fx.dart';
import 'zaag_track_mix.dart';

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

/// The mixer for the live sound: what of it is heard in each bar, and how loud
/// each layer plays. The live file has the song with its singing at 0 dB.
class LiveTracks {
  /// [solo]: the tracks that play alone. [split]: the singing is there on its
  /// own ([ZaagLiveMix.setVoice]).
  LiveTracks(
    MixEdits mix,
    this.a, {
    Set<MixTrack> solo = const {},
    bool split = false,
    this.studio = StudioEdits.none,
  }) : _levels = TrackLevels(mix, solo: {...solo}, split: split),
       _beats = EditBeats(a);

  final Analysis a;

  /// What the Studio lays over the edit.
  final StudioEdits studio;
  final TrackLevels _levels;
  final EditBeats _beats;
  TrackLevels get volumes => _levels;
  EditBeats get beats => _beats;

  /// Whether everything plays as the edit makes it.
  bool get plain => _levels.allPlain && studio.isEmpty;

  /// [bars] (what sounds in each bar, see [barKeys]) with the mixer in each.
  List<String> keys(List<String> bars) =>
      studio.isEmpty ? _mixKeys(bars) : _studioKeys(_mixKeys(bars));

  /// [bars] with what the Studio does in each: a bar where an effect is heard
  /// is another one when something changes that the effect plays there.
  List<String> _studioKeys(List<String> bars) {
    double start(int b) => b < a.bars ? a.barStart(b) : a.duration;
    final lag = 4.2 / a.beatSec;
    return [
      for (var b = 0; b < bars.length; b++)
        () {
          final t0 = start(b), t1 = start(b + 1);
          final fx = studio.keyAt(_beats.at(t0), _beats.at(t1), lag: lag);
          if (fx.isEmpty) return bars[b];
          final (from, to) = studioReach(studio, _beats, t0, t1);
          var x = b, y = b + 1;
          while (x > 0 && start(x) > from + 1e-3) {
            x--;
          }
          while (y < bars.length && start(y) < to - 1e-3) {
            y++;
          }
          final around = Object.hashAll(bars.sublist(x, y));
          return '${bars[b]}|f${_levels.split}$fx|$around';
        }(),
    ];
  }

  List<String> _mixKeys(List<String> bars) {
    final turned = [
      for (final t in MixTrack.values)
        if (!_levels.isPlain(t)) t,
    ];
    if (turned.isEmpty) return bars;
    return [
      for (var b = 0; b < bars.length; b++)
        () {
          final from = _beats.at(a.barStart(b));
          final to = _beats.at(b + 1 < a.bars ? a.barStart(b + 1) : a.duration);
          final out = StringBuffer(bars[b]);
          for (final t in turned) {
            String at(double beat) =>
                _levels.gainAt(t, beat).toStringAsFixed(3);
            final line = [
              at(from),
              at(to),
              // (The corners of its curve.)
              if (_levels.hears(t))
                for (final p in _levels.beatsOf(t))
                  if (p > from && p < to) '${p.toStringAsFixed(3)}:${at(p)}',
            ];
            if (line.every((x) => x == '1.000')) continue;
            out.write('|v${t.index}$line');
          }
          return out.toString();
        }(),
    ];
  }

  /// How loud [t] plays over [frames] at [sr] from second [from] on; null: as
  /// it is.
  GainCurve? levels(MixTrack t, double from, int frames, int sr) =>
      _levels.isPlain(t)
      ? null
      : GainCurve.of(
          (b) => _levels.gainAt(t, b),
          _beats,
          sr,
          frames,
          from: from,
        );

  /// Plays [x] (stereo at [sr] from second [from] on) at [t]'s volume.
  Float32List? play(MixTrack t, Float32List? x, double from, int sr) {
    if (x != null) levels(t, from, x.length ~/ 2, sr)?.play(x);
    return x;
  }
}

/// The longest stretch the live sound makes at once, bars.
const kLiveRun = 4;

/// [runs] of bars in pieces of at most [kLiveRun], from the bar [playing] on
/// first: a change of the whole song is heard at once where it plays.
List<(int, int)> liveRuns(List<(int, int)> runs, int playing) {
  final all = [
    for (final (from, to) in runs)
      // (A piece starts where it plays.)
      for (final (a, z)
          in playing > from && playing < to
              ? [(from, playing), (playing, to)]
              : [(from, to)])
        for (var b = a; b < z; b += kLiveRun) (b, math.min(z, b + kLiveRun)),
  ];
  return [
    for (final r in all)
      if (r.$2 > playing) r,
    for (final r in all)
      if (r.$2 <= playing) r,
  ];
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

  // The singing in the bed on its own, where it is split.
  Int16List? _voice;
  bool get hasVoice => _voice != null;

  /// The singing as it is in the bed (stereo at [sr]).
  void setVoice(Float32List voice) {
    final v = _voice = Int16List(voice.length);
    for (var i = 0; i < v.length; i++) {
      v[i] = (voice[i] * 32767).round().clamp(-32768, 32767);
    }
  }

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
  /// lag of the best fit within 4 ms is taken). [against]: the edit without
  /// its mixer, where it has one.
  void calibrate(Float32List kicks, {Float32List? against}) {
    final render = against ?? this.render;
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

  /// [from, to) seconds play the render again. [joins]: whether what is live
  /// goes on before and after them (it is faded into).
  void restore(double from, double to, {(bool, bool) joins = (false, false)}) {
    final f0 = _frame(from), f1 = _frame(to), n = f1 - f0;
    final fade = math.min((fadeSec * sr).round(), n ~/ 2);
    for (var i = 0; i < n; i++) {
      var w = 1.0;
      if (joins.$1 && i < fade) w = i / fade;
      if (joins.$2 && n - 1 - i < fade) w = math.min(w, (n - 1 - i) / fade);
      for (var at = 2 * (f0 + i); at < 2 * (f0 + i) + 2; at++) {
        out[at] = w >= 1 ? render[at] : out[at] + (render[at] - out[at]) * w;
      }
    }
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
  /// [song] and [vocals]: the mixer's levels from [from] on (the vocals' only
  /// with a voice of its own, see [setVoice]). [joins]: at an end where the
  /// live sound goes on, it fades into what plays there, not into the render
  /// (whose kicks may be muted here).
  void patch(
    double from,
    double to,
    Float32List? kicks, {
    double Function(double t)? bedGain,
    Float32List? extra,
    GainCurve? song,
    GainCurve? vocals,
    (bool, bool) joins = (false, false),
  }) {
    final voice = song == null && vocals == null ? null : _voice;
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
      final pump = bedGain == null ? 1.0 : bedGain((f0 + i) / sr);
      final bg = pump * (song?.at(i) ?? 1);
      final vg = voice == null ? 0.0 : pump * (vocals?.at(i) ?? 1) - bg;
      final from = (i < n ~/ 2 ? joins.$1 : joins.$2) ? out : render;
      for (var c = 0; c < 2; c++) {
        final at = 2 * (f0 + i) + c;
        final k = kicks != null && 2 * i + c < kicks.length
            ? kicks[2 * i + c] * gain
            : 0.0;
        var b = at < _bed.length ? _bedAt(at) * bg : 0.0;
        if (vg != 0 && at < voice!.length) b += voice[at] / 32767 * vg;
        final x = extra != null && 2 * i + c < extra.length
            ? extra[2 * i + c]
            : 0.0;
        final live = _soft(b + k + x);
        out[at] = w >= 1 ? live : from[at] + (live - from[at]) * w;
      }
    }
  }

  /// The song (and its singing, where [apart] asks for it and it is there) as
  /// it is under the kicks over [from, to) seconds; the levels as in [patch].
  (Float32List song, Float32List? voice) under(
    double from,
    double to, {
    double Function(double t)? bedGain,
    GainCurve? song,
    GainCurve? vocals,
    bool apart = false,
  }) {
    final f0 = _frame(from), n = _frame(to) - f0;
    final voice = apart || vocals != null || song != null ? _voice : null;
    final out = Float32List(2 * n);
    final sung = voice == null ? null : Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      final pump = bedGain == null ? 1.0 : bedGain((f0 + i) / sr);
      final bg = pump * (song?.at(i) ?? 1), vg = pump * (vocals?.at(i) ?? 1);
      for (var at = 2 * (f0 + i); at < 2 * (f0 + i) + 2; at++) {
        final v = voice != null && at < voice.length ? voice[at] / 32767 : 0.0;
        final b = at < _bed.length ? _bedAt(at) : 0.0;
        out[at - 2 * f0] = (b - v) * bg;
        sung?[at - 2 * f0] = v * vg;
      }
    }
    return (out, sung);
  }

  /// [from, to) seconds play [x] (stereo at [sr], from second [at] on), faded
  /// into what is around them; [joins] as in [patch].
  void lay(
    double from,
    double to,
    Float32List x,
    double at, {
    (bool, bool) joins = (false, false),
  }) {
    final f0 = _frame(from), f1 = _frame(to), n = f1 - f0;
    final off = f0 - _frame(at);
    final fade = math.min((fadeSec * sr).round(), n ~/ 2);
    for (var i = 0; i < n; i++) {
      var w = 1.0;
      if (i < fade && f0 > 0) w = i / fade;
      if (n - 1 - i < fade && f1 < out.length ~/ 2) {
        w = math.min(w, (n - 1 - i) / fade);
      }
      final around = (i < n ~/ 2 ? joins.$1 : joins.$2) ? out : render;
      for (var c = 0; c < 2; c++) {
        final to = 2 * (f0 + i) + c, j = 2 * (off + i) + c;
        final live = j < x.length ? x[j] : 0.0;
        out[to] = w >= 1 ? live : around[to] + (live - around[to]) * w;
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
