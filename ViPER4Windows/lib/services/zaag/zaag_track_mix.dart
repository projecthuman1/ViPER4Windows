// The editor's mixer: four tracks (the kicks, the added melody, the singing of
// the song and the rest of it), each with a volume, a mute and a curve of its
// volume over the edit.
//
// The volumes come after the edit's own levels: at 0 dB a track is as loud as
// the edit makes it, and turning one moves none of the others (see
// zaag_tape.dart).

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';

/// A track of the mixer (saved by name). The added percussion and the sound FX
/// go with [song].
enum MixTrack { kicks, melody, vocals, song, beat, sounds }

/// The range of a track's volume, dB.
const kTrackDbMin = -24.0, kTrackDbMax = 9.0;

/// A point of a curve this low is silent.
const kCurveSilentDb = -60.0;

/// One point of a volume curve: the beat of the edit from its first downbeat
/// on, and the level there on top of the track's volume.
typedef CurvePoint = (double beat, double db);

class TrackMix {
  final double db;
  final bool mute;

  /// In the order of their beats; straight lines in dB between them, level
  /// before the first and after the last. Two on the same beat: a step.
  final List<CurvePoint> curve;
  const TrackMix._(this.db, this.mute, this.curve);

  factory TrackMix({
    double db = 0,
    bool mute = false,
    List<CurvePoint> curve = const [],
  }) {
    // (Sorted by hand: points on one beat keep their order.)
    final points = <CurvePoint>[];
    for (final (beat, level) in curve) {
      if (!beat.isFinite || level.isNaN) continue;
      final p = (beat, level.clamp(kCurveSilentDb, kTrackDbMax).toDouble());
      var i = points.length;
      while (i > 0 && points[i - 1].$1 > beat) {
        i--;
      }
      points.insert(i, p);
    }
    return TrackMix._(
      db.isFinite ? db.clamp(kTrackDbMin, kTrackDbMax).toDouble() : 0,
      mute,
      List.unmodifiable(points),
    );
  }

  static const plain = TrackMix._(0, false, []);

  /// Whether the track plays as the edit makes it.
  bool get isPlain => !mute && db == 0 && curve.every((p) => p.$2 == 0);

  TrackMix copyWith({double? db, bool? mute, List<CurvePoint>? curve}) =>
      TrackMix(
        db: db ?? this.db,
        mute: mute ?? this.mute,
        curve: curve ?? this.curve,
      );

  /// The level of the curve at [beat], dB.
  double curveAt(double beat) {
    if (curve.isEmpty) return 0;
    if (beat < curve.first.$1) return curve.first.$2;
    // The last point at or before it.
    var lo = 0, hi = curve.length - 1;
    while (lo < hi) {
      final m = (lo + hi + 1) ~/ 2;
      if (curve[m].$1 <= beat) {
        lo = m;
      } else {
        hi = m - 1;
      }
    }
    if (lo == curve.length - 1) return curve.last.$2;
    final (b0, d0) = curve[lo];
    final (b1, d1) = curve[lo + 1];
    return d0 + (d1 - d0) * (beat - b0) / (b1 - b0);
  }

  /// How loud the track is at [beat]: a factor, 0 for silence.
  double gainAt(double beat) {
    if (mute) return 0;
    final c = curveAt(beat);
    return c <= kCurveSilentDb ? 0 : math.pow(10, (db + c) / 20).toDouble();
  }

  Map<String, Object> toJson() => {
    if (db != 0) 'db': db,
    if (mute) 'mute': true,
    if (curve.isNotEmpty)
      'curve': [
        for (final (beat, level) in curve) [beat, level],
      ],
  };

  static TrackMix fromJson(Object? j) {
    if (j is! Map) return plain;
    return TrackMix(
      db: j['db'] is num ? (j['db'] as num).toDouble() : 0,
      mute: j['mute'] == true,
      curve: [
        if (j['curve'] case final List l)
          for (final p in l)
            if (p case [final num beat, final num level])
              (beat.toDouble(), level.toDouble()),
      ],
    );
  }

  /// Whether nothing was touched (a curve that is flat at 0 dB still shows).
  bool get isUntouched => !mute && db == 0 && curve.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is TrackMix && jsonEncode(toJson()) == jsonEncode(other.toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// The mixer of an edit.
class MixEdits {
  final Map<MixTrack, TrackMix> _tracks;
  const MixEdits._(this._tracks);
  static const none = MixEdits._({});

  TrackMix of(MixTrack t) => _tracks[t] ?? TrackMix.plain;

  MixEdits put(MixTrack t, TrackMix m) => MixEdits._({
    for (final e in _tracks.entries)
      if (e.key != t) e.key: e.value,
    if (!m.isUntouched) t: m,
  });

  /// Nothing to save.
  bool get isEmpty => _tracks.isEmpty;

  /// Whether every track plays as the edit makes it.
  bool get isPlain => _tracks.values.every((m) => m.isPlain);

  /// Whether singing and song play at different levels: that needs the voice
  /// on its own.
  bool get needsVoice => of(MixTrack.vocals) != of(MixTrack.song);

  Map<String, Object> toJson() => {
    for (final t in MixTrack.values)
      if (_tracks[t] case final m?) t.name: m.toJson(),
  };

  static MixEdits fromJson(Object? j) {
    var out = none;
    if (j is! Map) return out;
    for (final t in MixTrack.values) {
      out = out.put(t, TrackMix.fromJson(j[t.name]));
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      other is MixEdits && MixTrack.values.every((t) => of(t) == other.of(t));
  @override
  int get hashCode => Object.hashAll([for (final t in MixTrack.values) of(t)]);
}

/// The beats of an edit, counted from its first downbeat.
class EditBeats {
  EditBeats(Analysis a)
    : _beats = a.beats,
      _first = a.downbeat,
      _sec = a.beatSec;

  /// Beats at [beats] seconds, the first downbeat at [first].
  EditBeats.of(List<double> beats, [int first = 0])
    : _beats = beats,
      _first = first,
      _sec = beats.length < 2
          ? .5
          : (beats.last - beats.first) / (beats.length - 1);
  final List<double> _beats;
  final int _first;
  final double _sec;

  /// The beat at [t] seconds (under 0 before the first downbeat).
  double at(double t) {
    final n = _beats.length;
    if (n == 0) return t / _sec;
    if (t < _beats.first) return (t - _beats.first) / _sec - _first;
    if (t >= _beats.last) return n - 1 - _first + (t - _beats.last) / _sec;
    var lo = 0, hi = n - 2;
    while (lo < hi) {
      final m = (lo + hi + 1) ~/ 2;
      if (_beats[m] <= t) {
        lo = m;
      } else {
        hi = m - 1;
      }
    }
    return lo - _first + (t - _beats[lo]) / (_beats[lo + 1] - _beats[lo]);
  }

  /// Where [beat] is, seconds.
  double secAt(double beat) {
    final n = _beats.length, i = beat + _first;
    if (n == 0) return beat * _sec;
    if (i < 0) return _beats.first + i * _sec;
    if (i >= n - 1) return _beats.last + (i - n + 1) * _sec;
    final k = i.floor();
    return _beats[k] + (_beats[k + 1] - _beats[k]) * (i - k);
  }
}

/// A level per [step] frames, in straight lines between them: no clicks.
class GainCurve {
  static const step = 32;
  final Float32List steps;
  const GainCurve(this.steps);

  /// How long a level takes to become another one, and how long before the line
  /// it is there, seconds: a kick on the beat comes in whole.
  static const fade = 0.015, _early = 0.004;

  /// The level [gain] (by beat) over [frames] at [sr] from second [from] on.
  factory GainCurve.of(
    double Function(double beat) gain,
    EditBeats beats,
    int sr,
    int frames, {
    double from = 0,
  }) {
    final n = frames ~/ step + 2,
        wide = math.max(1, (fade * sr / step).round());
    // (The mean of what comes next.)
    final sum = Float64List(n + wide + 1);
    for (var k = 0; k < n + wide; k++) {
      sum[k + 1] = sum[k] + gain(beats.at(from + k * step / sr + _early));
    }
    return GainCurve(
      Float32List.fromList([
        for (var k = 0; k < n; k++) (sum[k + wide] - sum[k]) / wide,
      ]),
    );
  }

  double at(int frame) {
    final k = frame ~/ step;
    if (k + 1 >= steps.length) return steps.isEmpty ? 1 : steps.last;
    return steps[k] + (steps[k + 1] - steps[k]) * (frame - k * step) / step;
  }

  /// Plays [x] ([channels] interleaved) at this level, in place.
  void play(Float32List x, {int channels = 2}) {
    final frames = x.length ~/ channels;
    for (var i = 0; i < frames; i++) {
      final g = at(i);
      for (var c = 0; c < channels; c++) {
        x[channels * i + c] *= g;
      }
    }
  }
}

/// How loud each track plays at a [beat]. [solo] (listening only): none, or the
/// only ones that play. Without a voice of its own ([split]) the singing is
/// part of the song, and goes with it.
class TrackLevels {
  const TrackLevels(this.mix, {this.solo = const {}, this.split = false});
  final MixEdits mix;
  final Set<MixTrack> solo;
  final bool split;

  bool hears(MixTrack t) {
    if (solo.isEmpty || solo.contains(t)) return true;
    // (One sound of the two: heard when either is asked for.)
    return !split &&
        (t == MixTrack.song || t == MixTrack.vocals) &&
        (solo.contains(MixTrack.song) || solo.contains(MixTrack.vocals));
  }

  MixTrack _own(MixTrack t) =>
      t == MixTrack.vocals && !split ? MixTrack.song : t;

  double gainAt(MixTrack t, double beat) =>
      hears(t) ? mix.of(_own(t)).gainAt(beat) : 0;

  /// Whether [t] is heard at all (a curve may still silence it in places).
  bool sounds(MixTrack t) => hears(t) && !mix.of(_own(t)).mute;

  /// The beats where the curve of [t] has its points.
  Iterable<double> beatsOf(MixTrack t) =>
      mix.of(_own(t)).curve.map((p) => p.$1);

  bool isPlain(MixTrack t) => hears(t) && mix.of(_own(t)).isPlain;
  bool get allPlain => MixTrack.values.every(isPlain);

  /// Whether the singing plays at another level than the rest of the song.
  bool get voiceApart =>
      split &&
      (hears(MixTrack.vocals) != hears(MixTrack.song) || mix.needsVoice) &&
      !(isPlain(MixTrack.vocals) && isPlain(MixTrack.song));
}
