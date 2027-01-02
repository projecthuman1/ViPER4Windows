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

/// [hitKey] of the sound alone: not when it plays, nor how loud.
String soundKey(KickHit h) =>
    '${hitKey(h.copyAt(0, gainMul: h.gain <= 0 ? 1 : 1 / h.gain))} '
    '${h.own ?? ''}';

/// Which of the kicks in [from, to) seconds are the ones the edit was made
/// with: stretches from kick to kick, in order. [level]: how loud they are [now]
/// against how they [were]; null where other kicks sound than then.
List<({double from, double to, double? level})> sameKicks(
  List<KickHit> were,
  List<KickHit> now,
  double from,
  double to, {
  bool Function(double t)? subWas,
  bool Function(double t)? subNow,
}) {
  List<({double t, double end, double gain, String key})> heard(
    List<KickHit> hits,
    bool Function(double t)? sub,
  ) => [
    for (final h in hits)
      if (h.t < to && h.t + heardLen(h) > from)
        (
          t: h.t,
          end: h.t + heardLen(h),
          gain: h.gain,
          key:
              '${h.t.toStringAsFixed(4)} ${soundKey(h)}'
              '${sub?.call(h.t) ?? false ? ' sub' : ''}',
        ),
  ]..sort((a, b) => a.t.compareTo(b.t));
  final a = heard(were, subWas), b = heard(now, subNow);
  final starts = {
    from,
    for (final h in a.followedBy(b))
      if (h.t > from) h.t,
  }.toList()..sort();
  final out = <({double from, double to, double? level})>[];
  for (final (i, t) in starts.indexed) {
    bool on(({double t, double end, double gain, String key}) h) =>
        h.t <= t + 1e-6 && h.end > t + 1e-3;
    final x = a.where(on).toList(), y = b.where(on).toList();
    double? level = 1;
    if (x.length != y.length) level = null;
    for (var k = 0; level != null && k < x.length; k++) {
      // (The last one that started is what is heard.)
      level = x[k].key != y[k].key || x[k].gain < 1e-3
          ? null
          : y[k].gain / x[k].gain;
    }
    final end = i + 1 < starts.length ? starts[i + 1] : to;
    if (out.isNotEmpty && out.last.level == level) {
      out.last = (from: out.last.from, to: end, level: level);
    } else {
      out.add((from: t, to: end, level: level));
    }
  }
  return out;
}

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

  // The edit without its mixer, which the bed is a part of.
  Float32List? _plain;

  /// The kicks of the edit as they are in it over [from, to) seconds, all of
  /// the mix and the master in them: what it has over the bed, and over the
  /// melody it was made with (from [from] on), which the bed is without.
  /// Turned down these are the same kicks, only quieter.
  Float32List? madeKicks(double from, double to, {Float32List? melody}) {
    final plain = _plain;
    if (plain == null) return null;
    final f0 = _frame(from), n = ((to - from) * sr).round() + 1;
    final out = Float32List(2 * n);
    for (var i = 0; i < out.length; i++) {
      final at = 2 * f0 + i;
      if (at >= plain.length) break;
      final m = melody != null && i < melody.length ? melody[i] : 0.0;
      out[i] = plain[at] - (at < _bed.length ? _bedAt(at) : 0.0) - m;
    }
    return out;
  }

  /// What brings the preview's kicks to the tone of those of the edit: a level
  /// around each of [_toneHz], dB (see [tune]).
  List<double> tone = const [];
  static const _toneHz = [45.0, 90.0, 180.0, 360.0, 720.0, 1440.0, 2880.0];
  static const _toneHigh = [5760.0, 11500.0];
  static const _toneMost = 7.0;

  /// Finds [tone] in some stretches of the edit: its own kicks there ([made])
  /// and the preview's, both stereo at [sr].
  void tune(Iterable<(Float32List made, Float32List kicks)> parts) {
    final hz = [..._toneHz, ..._toneHigh];
    final was = Float64List(hz.length);
    for (final (made, _) in parts) {
      for (final (k, f) in hz.indexed) {
        was[k] += _around(made, f);
      }
    }
    if (was.every((x) => x <= 0)) return;
    tone = [for (final _ in hz) 0];
    // (The bells reach into each other: heard again with them, a few times.)
    for (var pass = 0; pass < 3; pass++) {
      final now = Float64List(hz.length);
      for (final (_, kicks) in parts) {
        final x = toned(Float32List.fromList(kicks));
        for (final (k, f) in hz.indexed) {
          now[k] += _around(x, f);
        }
      }
      tone = [
        for (var k = 0; k < hz.length; k++)
          was[k] <= 0 || now[k] <= 0
              ? 0.0
              : (tone[k] + 8 * math.log(was[k] / now[k]) / math.ln10).clamp(
                  -_toneMost,
                  _toneMost,
                ),
      ];
    }
  }

  /// [kicks] of the preview (stereo at [sr]) at the level and in the tone of the
  /// edit's, in place.
  Float32List toned(Float32List kicks) {
    final hz = [..._toneHz, ..._toneHigh];
    final on = [
      for (final (k, db) in tone.indexed)
        if (db.abs() > 0.3) _Bell(hz[k], db, sr),
    ];
    for (var i = 0; i < kicks.length; i++) {
      var v = kicks[i] * gain;
      for (final f in on) {
        v = f.run(i & 1, v);
      }
      kicks[i] = v;
    }
    return kicks;
  }

  /// The energy of [x] in the octave around [hz].
  double _around(Float32List x, double hz) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * 1.41);
    final b0 = al / (1 + al),
        a1 = -2 * math.cos(w) / (1 + al),
        a2 = (1 - al) / (1 + al);
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0, sum = 0.0;
    for (var i = 0; i + 1 < x.length; i += 2) {
      final v = x[i] + x[i + 1];
      final y = b0 * (v - x2) - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = v;
      y2 = y1;
      y1 = y;
      sum += y * y;
    }
    return sum;
  }

  /// The kicks over [from, to) seconds: [made], the edit's own, where they are
  /// the [same] (at its level there), and [fresh] in between, each from just
  /// before its kick on. [fresh] is null where none is needed.
  Float32List joinKicks(
    List<({double from, double to, double? level})> same,
    Float32List made,
    Float32List? fresh,
    double from,
  ) {
    const early = 0.003, wide = 0.004;
    final n = made.length ~/ 2;
    final out = Float32List(made.length);
    final ramp = (wide * sr).round();
    for (final (k, s) in same.indexed) {
      final a = k == 0 ? 0 : ((s.from - from - early) * sr).round();
      final b = k + 1 == same.length ? n : ((s.to - from - early) * sr).round();
      final now = s.level, was = k == 0 ? now : same[k - 1].level;
      for (var i = math.max(0, a); i < math.min(n, b); i++) {
        final u = k == 0 ? 1.0 : math.min(1.0, (i - a) / ramp);
        final g = (now ?? 0) * u + (was ?? 0) * (1 - u);
        final f = (now == null ? u : 0) + (was == null ? 1 - u : 0);
        for (var j = 2 * i; j < 2 * i + 2; j++) {
          out[j] =
              made[j] * g +
              (f > 0 && fresh != null && j < fresh.length ? fresh[j] * f : 0);
        }
      }
    }
    return out;
  }

  /// How well the render's kicks were found again in (render - bed), 0..1.
  double fit = 0;

  static const fadeSec = 0.008;

  /// Sets [gain] so that [kicks] (the preview's kicks of the rendered plan,
  /// the whole edit, stereo at [sr]) over the bed come closest to the
  /// render. The kicks may sit a few milliseconds off the render's (the
  /// lag of the best fit within 4 ms is taken). [against]: the edit without
  /// its mixer, where it has one.
  void calibrate(Float32List kicks, {Float32List? against}) {
    final render = _plain = against ?? this.render;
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
  /// (whose kicks may be muted here). [kickGain]: for [kicks], if not [gain].
  void patch(
    double from,
    double to,
    Float32List? kicks, {
    double Function(double t)? bedGain,
    Float32List? extra,
    GainCurve? song,
    GainCurve? vocals,
    (bool, bool) joins = (false, false),
    double? kickGain,
  }) {
    final gain = kickGain ?? this.gain;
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

/// A bell of an octave and a half around [hz], [db] high (stereo).
class _Bell {
  _Bell(double hz, double db, int sr) {
    final g = math.pow(10, db / 40).toDouble();
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / 2;
    final a0 = 1 + al / g;
    _b0 = (1 + al * g) / a0;
    _b1 = -2 * math.cos(w) / a0;
    _b2 = (1 - al * g) / a0;
    _a2 = (1 - al / g) / a0;
  }
  late final double _b0, _b1, _b2, _a2;
  final _z = Float64List(4);

  double run(int c, double x) {
    final y = _b0 * x + _z[c];
    _z[c] = _b1 * x - _b1 * y + _z[2 + c];
    _z[2 + c] = _b2 * x - _a2 * y;
    return y;
  }
}
