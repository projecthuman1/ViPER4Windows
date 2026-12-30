// What is heard in the kick designer: the loop, and a kick once.
//
// The kicks are struck in a worker that lives as long as the window. The
// sound goes to the app's audio engine in small pieces, each put right behind
// the one before (the channel 'v4w/stream', whose clips of one tag follow each
// other without a gap). So what is not sent yet can still change: another kick
// comes in at the same place of the beat, faded into over a few milliseconds.

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../latency_service.dart';
import 'zaag_analysis.dart';
import 'zaag_beat_kick.dart';
import 'zaag_design.dart';
import 'zaag_design_kick.dart';
import 'zaag_design_pack.dart';
import 'zaag_dj.dart' show DjEdges;
import 'zaag_edits.dart' hide kTicksPerBeat;
import 'zaag_flavor.dart' show FlavorPicks, kickLength, ringsOut;
import 'zaag_kick_levels.dart';
import 'zaag_move_fit.dart' show kickFitOf;
import 'zaag_player.dart';
import 'zaag_render.dart';
import 'zaag_service.dart' show ZaagResult, decodeFile, presetLibrary;

const _sr = ZaagPlayer.sr;

/// Where the kick is heard.
enum HearMode {
  beat('On the beat'),
  drop('In a drop'),
  song('In my song');

  final String label;
  const HearMode(this.label);
}

/// One hit of what the loop plays, in beats from its start. [place]: the job
/// (index in [KickJob]) whose kick plays it; always 0 on the beat.
typedef LoopHit = ({double at, double len, int place});

/// How long the loops are, beats: two bars, and eight.
const kShortLoop = 8, kLongLoop = 32;

// ---------------------------------------------------------------------------
// The song under it

/// The stretch of the song's drop the kick is heard over, without its own
/// kicks: [kLongLoop] kick beats from a bar line on, 48 kHz stereo.
class SongBed {
  final Float32List pcm;

  /// One beat of the kicks there, seconds; the low note of the song, Hz.
  final double beatSec, homeHz;

  /// How far over that note the kicks of the edit are in each beat, semitones
  /// (empty: they stay on it).
  final List<int> steps;

  /// How loud a kick has to be over it.
  final double kickGain;

  const SongBed(
    this.pcm, {
    required this.beatSec,
    required this.homeHz,
    this.steps = const [],
    this.kickGain = 1,
  });

  /// That of the edit [r]: the file without its kicks that every edit is made
  /// with. null: it has none (it was made before there were any, or it was
  /// cleaned up), or no drop that is long enough.
  static Future<SongBed?> of(ZaagResult r, String ffmpeg) async {
    final bed = r.bed, options = r.options, analysis = r.analysis;
    if (bed == null || options == null || analysis == null) return null;
    final job = _BedJob(
      bed: bed,
      output: r.output,
      ffmpeg: ffmpeg,
      analysis: analysis,
      options: options,
      edits: r.editsJson,
      mix: r.mix,
      kickRatio: r.kickRatio.toDouble(),
      banks: r.banks,
      otherBanks: r.otherBanks,
      bankNames: r.bankNames,
      take: r.take,
      picks: r.picks,
      shift: r.songSemitones,
      cents: r.kickCents,
    );
    return Isolate.run(job.run, debugName: 'kick designer song');
  }
}

/// What the other isolate needs of an edit.
class _BedJob {
  final String bed, output, ffmpeg;
  final Map<String, dynamic> analysis, options;
  final Map<String, dynamic>? edits;
  final List<Map<String, dynamic>> mix;
  final double kickRatio, shift, cents;
  final int banks, take;
  final Map<String, int> otherBanks;
  final List<String> bankNames;
  final FlavorPicks picks;

  const _BedJob({
    required this.bed,
    required this.output,
    required this.ffmpeg,
    required this.analysis,
    required this.options,
    required this.edits,
    required this.mix,
    required this.kickRatio,
    required this.banks,
    required this.otherBanks,
    required this.bankNames,
    required this.take,
    required this.picks,
    required this.shift,
    required this.cents,
  });

  Future<SongBed?> run() async {
    final a = Analysis.fromJson(analysis);
    final spot = bestDrop(a, _plan(a), a.beatSec / kickRatio);
    if (spot == null) return null;
    final beat = spot.beat;
    Future<Float32List> cut(String path) => decodeFile(
      ffmpeg,
      path,
      sr: _sr,
      channels: 2,
      filter:
          'atrim=start=${spot.from.toStringAsFixed(6)}:'
          'end=${(spot.from + kLongLoop * beat).toStringAsFixed(6)}',
    );
    final frames = (kLongLoop * beat * _sr).round();
    final x = Float32List(2 * frames), under = await cut(bed);
    if (under.length < x.length * 0.98) return null;
    x.setRange(0, math.min(x.length, under.length), under);
    var gain = 1.0;
    try {
      gain = kickGainOf(await cut(output), x, frames ~/ kLongLoop);
    } catch (_) {} // (The edit itself was moved: as loud as they come.)
    _closeEnds(x);
    // (The analysis is that of the song as it is heard, but for what is less
    // than a semitone.)
    final note = a.key.root + shift - shift.round() + cents / 100;
    return SongBed(
      x,
      beatSec: beat,
      homeHz: 440 * math.pow(2, (24 + note - 69) / 12).toDouble(),
      steps: spot.steps,
      kickGain: gain,
    );
  }

  ZaagPlan _plan(Analysis a) {
    final o = ZaagOptions.fromJson(options);
    ZaagEdits? e;
    if (edits case final j?) {
      try {
        e = ZaagEdits.fromJson(j);
      } catch (_) {} // (The kicks as they were planned, then.)
    }
    return planKicks(
      a,
      kickRatio,
      e == null ? o : e.settingsOf(o),
      banks: banks,
      mix: [for (final m in mix) ZaagOptions.fromJson(m)],
      otherBanks: {for (final k in KickKind.values) k: ?otherBanks[k.name]},
      edits: e,
      take: take,
      picks: picks,
      bankNames: bankNames,
      styleLib: presetLibrary(),
      dj: DjEdges.fromJson(analysis['djEdges']),
    );
  }

  static void _closeEnds(Float32List x) {
    final n = x.length ~/ 2, fade = math.min(n ~/ 2, _sr ~/ 200);
    for (var i = 0; i < fade; i++) {
      final g = math.sin((i + 0.5) / fade * math.pi / 2);
      for (var c = 0; c < 2; c++) {
        x[2 * i + c] *= g;
        x[2 * (n - 1 - i) + c] *= g;
      }
    }
  }
}

/// Where in the edit [plan] there are [kLongLoop] kick beats of drop from a
/// bar line on, the more kicks and the nearer to the start of a drop the
/// better; how long a beat is there (a song played by hand is not the same
/// everywhere), and the note of its kicks in each. null: nowhere.
@visibleForTesting
({double from, double beat, List<int> steps})? bestDrop(
  Analysis a,
  ZaagPlan plan,
  double usual,
) {
  double? from;
  var at = usual;
  var best = 0.0;
  double beatFrom(int bar) {
    final n = kLongLoop * usual / a.beatSec, i = a.downbeatIndex(bar);
    final j = i + n.round();
    if ((n - n.round()).abs() > 1e-3 || j >= a.beats.length) return usual;
    final x = (a.beats[j] - a.beats[i]) / kLongLoop;
    return (x / usual - 1).abs() < 0.03 ? x : usual;
  }

  for (var b = 0; b < a.bars; b++) {
    if (a.downbeatIndex(b) >= a.beats.length) break;
    final t = a.barStart(b), beat = beatFrom(b), len = kLongLoop * beat;
    final end = t + len;
    if (end > a.duration) break;
    if (plan.pauses.any((p) => p.start < end - 0.01 && p.end > t + 0.01)) {
      continue;
    }
    // (Beats with a kick, or in one that rings.)
    final has = List.filled(kLongLoop, false);
    for (final h in plan.hits) {
      if (h.t >= end - 0.01 || h.t + math.max(h.maxLen, beat / 2) <= t) {
        continue;
      }
      final i = ((h.t - t) / beat + 0.01).floor();
      final j = ((h.t + math.max(h.maxLen, beat / 2) - t) / beat - 0.05).ceil();
      for (var k = math.max(0, i); k < math.min(j, kLongLoop); k++) {
        has[k] = true;
      }
    }
    final n = has.where((x) => x).length / kLongLoop;
    if (n < 0.7) continue;
    final score = n + (plan.dropTimes.any((d) => (d - t).abs() < 0.05) ? 1 : 0);
    if (score > best + 1e-9) {
      best = score;
      from = t;
      at = beat;
    }
  }
  if (from == null) return null;
  final start = from, beat = at, len = kLongLoop * at;
  var step = 0;
  final hits = [
    for (final h in plan.hits)
      if (h.t < start + len) h,
  ]..sort((x, y) => x.t.compareTo(y.t));
  var i = 0;
  while (i < hits.length && hits[i].t < start - 0.01) {
    step = hits[i++].step;
  }
  return (
    from: start,
    beat: beat,
    steps: [
      for (var k = 0; k < kLongLoop; k++)
        () {
          for (; i < hits.length; i++) {
            if (hits[i].t >= start + (k + 1) * beat - 0.01) break;
            step = hits[i].step;
          }
          return step;
        }(),
    ],
  );
}

/// How loud a kick is over a beat of it, in the middle of all of them, as
/// strikes come.
const kUsualKick = 0.46;

/// How loud the kicks in [edit] are over [bed] (the same place of both), as a
/// factor for [kUsualKick]. [beat]: frames.
@visibleForTesting
double kickGainOf(Float32List edit, Float32List bed, int beat) {
  final n = math.min(edit.length, bed.length) ~/ 2;
  final loud = <double>[];
  for (var f = 0; f + beat <= n; f += beat) {
    var e = 0.0;
    for (var i = f; i < f + beat; i++) {
      final d =
          (edit[2 * i] + edit[2 * i + 1] - bed[2 * i] - bed[2 * i + 1]) / 2;
      e += d * d;
    }
    loud.add(math.sqrt(e / beat));
  }
  if (loud.isEmpty) return 1;
  loud.sort();
  return (loud[loud.length * 2 ~/ 3] / kUsualKick).clamp(0.4, 1.3);
}

// ---------------------------------------------------------------------------
// What is played when

/// A step of the loop, before it is known how long it rings.
typedef _Step = ({double at, double? beats, bool held, int place});

/// Whether [k] is struck as a long one where it plays for [len] beats.
bool _isHeld(KickDesign k, double len) =>
    len >= 2 || len >= 1 && k.asMove != null;

/// The eight bars a collection is heard in. Every place has its turn, and the
/// strip under the places is a picture of it.
List<_Step> _dropSteps(List<KickDesign> places) {
  final out = <_Step>[];
  void fill(KickJob job, double from, double to) {
    final k = places[job.index], step = math.max(1.0, k.beats);
    for (var t = from; t < to - 1e-6; t += step) {
      final room = math.min(step, to - t), len = math.min(k.beats, room);
      out.add((at: t, beats: len, held: _isHeld(k, len), place: job.index));
    }
  }

  void run(KickJob job, double from, int count, double apart) {
    final k = places[job.index];
    for (var i = 0; i < count; i++) {
      out.add((
        at: from + i * apart,
        beats: 0.9 * math.min(apart, k.beats),
        held: false,
        place: job.index,
      ));
    }
  }

  // (As in an edit: one with a thin low has slower quick hits.)
  double least(KickJob job) {
    final fit = kickFitOf(
      places[job.index].base,
      driven: places[job.index].driven,
    );
    return fit.weakRow
        ? 1 / 2
        : fit.thirdsOnly
        ? 1 / 3
        : 0;
  }

  void call(double at) {
    run(KickJob.quick, at, 1, 1 / 2);
    least(KickJob.quick) > 0.25
        ? run(KickJob.quick, at + 0.5, 1, 1 / 2)
        : run(KickJob.quick, at + 0.5, 2, 1 / 4);
  }

  run(KickJob.quick, 0, 2, 1 / 2);
  fill(KickJob.main, 1, 2);
  fill(KickJob.main, 2, 7);
  fill(KickJob.answer, 7, 8);
  fill(KickJob.long, 8, 15);
  call(15);
  fill(KickJob.extra, 16, 20);
  fill(KickJob.answer, 20, 22);
  fill(KickJob.extra2, 22, 23);
  fill(KickJob.answer, 23, 24);
  fill(KickJob.main, 24, 28);
  run(KickJob.quick, 28, 1, 1 / 2);
  if (least(KickJob.fill) > 0) {
    run(KickJob.fill, 28.5, 1, 1 / 2);
    run(
      KickJob.fill,
      29,
      least(KickJob.fill) > 0.4 ? 2 : 3,
      least(KickJob.fill),
    );
  } else {
    run(KickJob.fill, 28.5, 4, 1 / 4);
    run(KickJob.fill, 29.5, 3, 1 / 6);
  }
  fill(KickJob.last, 30, 32);
  return out;
}

/// The rhythm of one kick, over two bars.
List<_Step> _beatSteps(KickDesign k) => [
  for (final (b, bar) in singleGroove(k).bars.indexed)
    for (final s in bar)
      (
        at: b * 4 + s.tick / kTicksPerBeat,
        beats: s.beats,
        held: s.held,
        place: 0,
      ),
];

/// Where in a collection the kick [hand] plays, given its kicks by place: where
/// it is; one that is not in it yet where it would be saved, or in place of the
/// main one.
Set<int> placesOfHand(List<KickDesign?> places, KickDesign hand) {
  final there = {
    for (final (i, k) in places.indexed)
      if (k?.id == hand.id) i,
  };
  if (there.isNotEmpty) return there;
  final free = [
    for (var i = 0; i < kPlaces; i++) i < places.length ? places[i] : null,
  ].indexOf(null);
  return {free < 0 ? 0 : free};
}

/// What has to be struck for a hit. (Two with the same [key] are the same,
/// one of them maybe longer.)
class _Ask {
  final String key;
  final KickDesign kick;
  final double homeHz, beat, sec;
  final KickCut cut;
  final bool held;

  /// The first [first] seconds are needed sooner than the rest; null: they
  /// are not.
  final double? first;

  const _Ask(
    this.key,
    this.kick, {
    required this.homeHz,
    required this.beat,
    required this.sec,
    required this.cut,
    required this.held,
    this.first,
  });

  factory _Ask.of(
    KickDesign k, {
    required double homeHz,
    required double beat,
    required double heard,
    required KickCut cut,
    required bool held,
  }) {
    // (How long it is and its rhythm are not in its sound.)
    final plain = k.copyWith(beats: 1, rhythmId: KickRhythm.straight.id);
    // As much of it as an edit makes (see BankStriker).
    final sec = held
        ? heard + 0.05 * beat
        : beat *
              const [
                0.5,
                1.0,
                2.0,
                4.0,
                8.0,
              ].firstWhere((x) => heard / beat <= x - 0.02 || x == 8);
    return _Ask(
      '${plain.sound}|${homeHz.toStringAsFixed(3)}|'
      '${beat.toStringAsFixed(6)}|${cut.name}|$held',
      k,
      homeHz: homeHz,
      beat: beat,
      sec: sec,
      cut: cut,
      held: held,
    );
  }

  _Ask soon(double first) => first >= sec * 0.7
      ? this
      : _Ask(
          key,
          kick,
          homeHz: homeHz,
          beat: beat,
          sec: sec,
          cut: cut,
          held: held,
          first: first,
        );

  int get frames => (sec * _sr).round();

  Float32List strike(double sec) => strikeDesign(
    kick,
    BeatStrike(
      homeHz: homeHz,
      beat: beat,
      sec: sec,
      sr: _sr,
      cut: cut,
      held: held,
    ),
  );
}

class _Hit {
  final int start, frames, fade;
  final _Ask ask;

  /// Whether it is the kick in hand.
  final bool hand;
  const _Hit(this.start, this.frames, this.fade, this.ask, this.hand);
}

/// Something that can be played: hits one after another, over the song or
/// alone, with what has been struck of them. It never changes; when more is
/// there it is another one.
class _Line {
  final int frames;
  final bool loops;
  final List<_Hit> hits;
  final List<Float32List?> strikes;
  final Float32List? bed;
  final double kickGain;

  _Line(
    this.frames,
    this.hits,
    this.strikes, {
    this.loops = true,
    this.bed,
    this.kickGain = 1,
  });

  /// The hits as they are on now with [struck].
  _Line withStrikes(Float32List? Function(_Ask a) struck) => _Line(
    frames,
    hits,
    [for (final h in hits) struck(h.ask)],
    loops: loops,
    bed: bed,
    kickGain: kickGain,
  );

  bool get isWhole {
    for (var i = 0; i < hits.length; i++) {
      if ((strikes[i]?.length ?? 0) < 2 * hits[i].frames) return false;
    }
    return true;
  }

  /// Whether all that sounds in the [n] frames from [from] on is there.
  bool ready(int from, int n) {
    final to = from + n;
    for (var i = 0; i < hits.length; i++) {
      final h = hits[i], end = math.min(to, h.start + h.frames);
      if (h.start >= to || end <= from) continue;
      if ((strikes[i]?.length ?? 0) < 2 * (end - h.start)) return false;
    }
    return true;
  }

  /// Its [n] frames from [from] on, into [out].
  void read(Float32List out, int from, int n) {
    out.fillRange(0, 2 * n, 0);
    if (bed case final b?) {
      for (var i = 0; i < 2 * n && 2 * from + i < b.length; i++) {
        out[i] = b[2 * from + i];
      }
    }
    for (var j = 0; j < hits.length; j++) {
      final h = hits[j], x = strikes[j];
      if (x == null || h.start >= from + n || h.start + h.frames <= from) {
        continue;
      }
      final a = math.max(from, h.start);
      final b = math.min(
        math.min(from + n, h.start + h.frames),
        h.start + x.length ~/ 2,
      );
      for (var f = a; f < b; f++) {
        final left = h.start + h.frames - f, i = f - h.start;
        final g = left < h.fade ? kickGain * left / h.fade : kickGain;
        out[2 * (f - from)] += x[2 * i] * g;
        out[2 * (f - from) + 1] += x[2 * i + 1] * g;
      }
    }
  }
}

// ---------------------------------------------------------------------------
// The way to the speaker

/// Keeps a clip of the audio engine fed with a [_Line], piece by piece.
class _Stream {
  final MethodChannel ch;
  final String tag;
  final double Function() delay;
  final void Function(_Stream s, {bool silent}) onEnd;
  final VoidCallback onTick;

  _Stream(
    this.ch,
    this.tag, {
    required this.delay,
    required this.onEnd,
    required this.onTick,
  });

  /// (When it began, until it is known what is heard.)
  double? _since;

  /// The size of a piece, frames: 10 ms.
  static const piece = _sr ~/ 100;

  /// How long one kick goes over into another, frames.
  static const over = 384;

  /// How far ahead it is sent at first, and at most (it is sent further ahead
  /// each time the computer was too slow), seconds.
  static const ahead = 0.06, mostAhead = 0.24;

  final _lines = <_Line>[];
  _Line? _last;
  double _ahead = ahead;
  int _sent = 0; // frames, from the start on
  int _voice = 0; // where in them the clip that plays now began
  Timer? _timer;
  bool _busy = false, over_ = false;
  int _dry = 0, _waits = 0;

  // What was heard at a moment.
  final _clock = Stopwatch()..start();
  double? _heard;
  double _heardAt = 0, _nextLook = 0;

  bool get started => _sent > 0;

  /// The place in the line that is sent next.
  int get next {
    final l = _lines.lastOrNull;
    return l == null || !l.loops ? _sent : _sent % l.frames;
  }

  /// The place that is heard now, frames; null: nothing yet.
  double? get heard {
    final h = _heard;
    if (h == null || over_) return null;
    final at =
        h + (_clock.elapsedMicroseconds / 1e6 - _heardAt - delay()) * _sr;
    if (at < 0) return null;
    final l = _lines.lastOrNull;
    if (l == null) return null;
    final x = math.min(at, _sent.toDouble());
    return l.loops ? x % l.frames : x;
  }

  _Line? get now => _lines.lastOrNull;

  /// Plays [l] from here on where it is there, and what was before where it is
  /// not yet. [same]: more of the last one.
  void offer(_Line l, {bool same = false}) {
    if (same && _lines.isNotEmpty) _lines.removeLast();
    if (l.isWhole) _lines.clear();
    _lines.add(l);
    if (_lines.length > 5) _lines.removeAt(1);
    if (over_) return;
    _timer ??= Timer.periodic(const Duration(milliseconds: 10), (_) => pump());
    pump();
  }

  Future<T?> _send<T>(String method, Object args) async {
    try {
      return await ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // tests
    } on PlatformException {
      return null;
    }
  }

  Future<void> pump() async {
    if (_busy || over_) return;
    _busy = true;
    try {
      final left = started
          ? await _send<double>('clipRemaining', {'tag': tag})
          : 0.0;
      if (over_ || left == null) return;
      if (started && left <= 0) {
        final l = _lines.last;
        if (!l.loops && _sent >= l.frames) return _end();
        // (It ran dry: from now on further ahead.)
        _voice = _sent;
        _heard = _since = null;
        _nextLook = 0;
        _ahead = math.min(mostAhead, _ahead + 0.04);
      } else if (started) {
        _dry = _waits = 0;
      }
      final t = _clock.elapsedMicroseconds / 1e6;
      if (started && left > 0 && _heard == null && t > (_since ??= t) + 0.4) {
        // (The engine can't tell: what it has written, and its way.)
        _heard = _sent - (left + 0.045) * _sr;
        _heardAt = t;
      }
      final want = ((_ahead - left) * _sr / piece).ceil();
      if (want > 0) {
        final dry = started && left <= 0;
        final x = _pieces(math.min(want, 40));
        // (It was given sound again and again and played none of it; or there
        // is none for it and none comes.)
        if (dry && x != null && ++_dry > 60) return _end(silent: true);
        if (dry && x == null && ++_waits > 500) return _end();
        if (x != null) {
          await _send<bool>('playClip', {
            'pcm': x,
            'sinks': ['default:'],
            'gains': [DesignPlayer.level],
            'tag': tag,
            'mode': 'queue',
          });
        }
      }
      if (started && t >= _nextLook) {
        _nextLook = _heard == null ? t : t + 0.2;
        final asked = _clock.elapsedMicroseconds / 1e6;
        final h = await _send<double>('clipClock', {'tag': tag});
        final now = _clock.elapsedMicroseconds / 1e6;
        if (h != null && now - asked < 0.03) {
          _heard = _voice + h * _sr;
          _heardAt = (asked + now) / 2;
        }
      }
      if (!over_) onTick();
    } finally {
      _busy = false;
    }
  }

  void _end({bool silent = false}) {
    if (over_) return;
    over_ = true;
    _timer?.cancel();
    onEnd(this, silent: silent);
  }

  /// The next [count] pieces; null: nothing is there to be played yet.
  Float32List? _pieces(int count) {
    final parts = <Float32List>[];
    for (var i = 0; i < count; i++) {
      final x = takePiece();
      if (x == null) break;
      parts.add(x);
    }
    if (parts.isEmpty) return null;
    final out = Float32List(parts.fold(0, (n, p) => n + p.length));
    var at = 0;
    for (final p in parts) {
      out.setAll(at, p);
      at += p.length;
    }
    return out;
  }

  Float32List? takePiece() {
    if (_lines.isEmpty) return null;
    final l0 = _lines.last, at = next;
    final n = math.min(piece, l0.frames - at);
    if (n <= 0) return null;
    _Line? line;
    for (final l in _lines.reversed) {
      if (l.ready(at, n)) {
        line = l;
        break;
      }
    }
    if (line == null) {
      // (A loop goes on over what is not struck yet; at its start, and for a
      // single kick, it is waited for.)
      if (!started || !l0.loops) return null;
      line = l0;
    }
    final out = Float32List(2 * n);
    line.read(out, at, n);
    final was = _last;
    if (was != null && !identical(was, line)) {
      final old = Float32List(2 * n);
      was.read(old, at, n);
      final m = math.min(over, n);
      for (var i = 0; i < m; i++) {
        final w = 0.5 - 0.5 * math.cos(math.pi * (i + 0.5) / m);
        for (var c = 0; c < 2; c++) {
          final j = 2 * i + c;
          out[j] = old[j] + (out[j] - old[j]) * w;
        }
      }
    }
    _last = line;
    for (var i = 0; i < out.length; i++) {
      out[i] = _soft(out[i]);
    }
    _sent += n;
    return out;
  }

  /// Under full scale: as it is up to 0.9, bent above it.
  static double _soft(double x) {
    final a = x.abs();
    if (a <= 0.9) return x;
    final y = 1 - 0.1 * math.exp(-(a - 0.9) / 0.1);
    return x < 0 ? -y : y;
  }

  /// Not heard for a while, or again.
  void mute(bool on) =>
      _send<bool>('setClipGain', {'tag': tag, 'gain': on ? 0.0 : 1.0});

  /// Ends it with a short fade.
  void stop() {
    if (over_) return;
    over_ = true;
    _timer?.cancel();
    if (!started) return;
    _send<bool>('setClipGain', {'tag': tag, 'gain': 0.0});
    Timer(
      const Duration(milliseconds: 60),
      () => _send<bool>('stopClips', {'tag': tag}),
    );
  }
}

// ---------------------------------------------------------------------------
// The worker

/// What comes back of an [_Ask]: [whole] false for its first part only, no
/// samples where it can't be made.
typedef _Struck = ({String key, int frames, Float32List? pcm, bool whole});

/// What is missing, and how many whole strikes had come back by then.
typedef _Asks = ({List<_Ask> list, int got});

/// Strikes what is on the last list it was sent, one after another, and looks
/// for a newer list after each.
void _work(SendPort to) {
  final from = ReceivePort();
  to.send(from.sendPort);
  var list = <_Ask>[];
  var busy = false;
  // (What is on its way: it is asked for only because it was not there yet.)
  var done = 0;
  final cost = <String, int>{}, sent = <(int, String)>[];
  String name(_Ask a) => '${a.key}|${a.frames}';
  Future<void> go() async {
    if (busy) return;
    busy = true;
    while (true) {
      while (list.isNotEmpty && sent.any((s) => s.$2 == name(list.first))) {
        list.removeAt(0);
      }
      if (list.isEmpty) break;
      final a = list.removeAt(0);
      _changed = false;
      Float32List? strike(double sec) {
        try {
          return a.strike(sec);
        } catch (_) {
          return null;
        }
      }

      // (The first part first where the whole takes long.)
      final what = '${a.kick.base}|${a.held}';
      if (a.first case final first? when (cost[what] ?? 999) > 70) {
        final x = strike(first);
        if (x != null) {
          to.send((key: a.key, frames: a.frames, pcm: x, whole: false));
        }
        await Future<void>.delayed(Duration.zero);
        // (Nobody waits for the rest of it any more.)
        if (_changed && !list.any((b) => name(b) == name(a))) continue;
      }
      final clock = Stopwatch()..start();
      final x = strike(a.sec);
      cost[what] = clock.elapsedMilliseconds;
      sent.add((++done, name(a)));
      to.send((key: a.key, frames: a.frames, pcm: x, whole: true));
      await Future<void>.delayed(Duration.zero);
    }
    busy = false;
  }

  from.listen((m) {
    final asks = m as _Asks;
    list = [...asks.list];
    sent.removeWhere((s) => s.$1 <= asks.got);
    _changed = true;
    go();
  });
}

/// (In the worker: a newer list has come.)
bool _changed = false;

// ---------------------------------------------------------------------------
// All of it

/// Everything that is heard in the designer. One per window; slow work is in a
/// worker of its own. Tells its listeners when [playing], [mode], [busy],
/// [problem] or [line] change (not for every step of the moving line: that is
/// [beat] and [inKick]).
class DesignPlayer extends ChangeNotifier {
  /// [clips]: the channel of the audio engine; [outputDelay]: ViPER's own
  /// delay of everything played, seconds (the app's setting unless given).
  DesignPlayer({MethodChannel? clips, double Function()? outputDelay})
    : _ch = clips ?? const MethodChannel('v4w/stream'),
      _delay = outputDelay ?? (() => LatencyService.instance.delayMs / 1000) {
    _plan();
  }

  final MethodChannel _ch;
  final double Function() _delay;

  /// How loud it plays, as "Hear it" on the Zaagify page.
  static const level = 0.8;

  /// While something is pulled it is struck again at most this often.
  static const pace = Duration(milliseconds: 120);

  static const _noDevice = 'No sound device found.';
  static const _noBed = 'Make an edit first, then I can play over it.';
  static const _noDrop =
      'This edit has no drop that is long enough. I play it on the beat.';

  // ----------------------------------------------------------- the worker

  ReceivePort? _from;
  SendPort? _to;
  Isolate? _isolate;
  int _run = 0;
  bool _open = false, _gone = false;

  /// Gets the sound ready (when the window opens).
  Future<void> open() async {
    if (_open || _gone) return;
    _open = true;
    final run = ++_run, from = _from = ReceivePort();
    from.listen((m) {
      if (run != _run) return;
      if (m is SendPort) {
        _to = m;
        _ask();
      } else {
        _got(m as _Struck);
      }
    });
    final i = await Isolate.spawn(
      _work,
      from.sendPort,
      debugName: 'kick designer sound',
      errorsAreFatal: false,
    );
    if (run != _run || !_open) return i.kill(priority: Isolate.immediate);
    _isolate = i;
  }

  /// Lets go of the sound (when the window closes; it can be opened again).
  Future<void> close() async {
    if (!_open) return;
    stop();
    _single?.stop();
    _single = null;
    _open = false;
    _run++;
    _from?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _from = _isolate = _to = null;
    _made.clear();
    _firsts.clear();
    _cant.clear();
    _back = 0;
    _pace?.cancel();
    _pace = null;
  }

  /// What was struck, the last used at the end, and the first parts of what is
  /// on its way.
  final _made = <String, Float32List>{}, _firsts = <String, Float32List>{};
  static const _mostKept = 24 * 1024 * 1024; // samples

  /// What can't be made, and how many whole strikes have come back.
  final _cant = <String>{};
  int _back = 0;

  Float32List? _struck(_Ask a) => _made[a.key] ?? _firsts[a.key];
  bool _has(_Ask a) => (_made[a.key]?.length ?? 0) >= 2 * a.frames;

  void _got(_Struck s) {
    if (s.whole) _back++;
    final x = s.pcm;
    if (x == null) {
      _cant.add('${s.key}|${s.frames}');
      return; // (The last one that worked goes on.)
    }
    if (s.whole) {
      _firsts.remove(s.key);
      // (A longer one of the same is as good.)
      final was = _made.remove(s.key);
      _made[s.key] = was != null && was.length > x.length ? was : x;
      var sum = _made.values.fold(0, (n, x) => n + x.length);
      while (sum > _mostKept && _made.length > 1) {
        sum -= _made.remove(_made.keys.first)!.length;
      }
    } else {
      _firsts[s.key] = x;
      if (_firsts.length > 4) _firsts.remove(_firsts.keys.first);
    }
    if (_wanted.hits.any((h) => h.ask.key == s.key)) {
      _wanted = _wanted.withStrikes(_struck);
      if (_playing) _offer();
    }
    final w = _wantedOnce;
    if (w != null && w.hits.first.ask.key == s.key) _playOnce();
  }

  /// The whole loop as it is to be played now, once it is struck.
  @visibleForTesting
  Future<Float32List> debugLoop() async {
    while (!_wanted.isWhole && !_gone) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final out = Float32List(2 * _wanted.frames);
    _wanted.read(out, 0, _wanted.frames);
    return out;
  }

  /// Tells the worker what is missing, what is needed first at the top.
  void _ask() {
    final to = _to;
    if (to == null) return;
    final asks = <String, _Ask>{};
    void want(_Ask a, {double? soon}) {
      if (_has(a) || _cant.contains('${a.key}|${a.frames}')) return;
      if (soon != null && _firsts[a.key] == null) a = a.soon(soon);
      final was = asks[a.key];
      if (was == null || was.sec < a.sec) asks[a.key] = a;
    }

    if (_wantedOnce case final w?) {
      final h = w.hits.first;
      want(h.ask, soon: 1.3 * h.ask.beat);
    }
    final l = _wanted, at = _playing ? _loop?.next ?? 0 : 0;
    if (l.hits.isNotEmpty) {
      var i = l.hits.lastIndexWhere((h) => h.start <= at);
      if (i < 0) i = 0;
      for (var k = 0; k < l.hits.length; k++) {
        final h = l.hits[(i + k) % l.hits.length];
        want(
          h.ask,
          soon: k > 0
              ? null
              : math.max(0, at - h.start) / _sr + 1.3 * h.ask.beat,
        );
      }
    }
    to.send((list: [...asks.values], got: _back));
  }

  // ------------------------------------------------------------ what plays

  KickDesign _kick = firstKick();
  List<KickDesign?> _places = const [];
  double _bpm = 170, _homeHz = 46.25;
  HearMode _mode = HearMode.beat;
  bool _playing = false;
  _Stream? _loop, _single;
  late _Line _wanted;
  _Line? _wantedOnce;
  List<LoopHit> _hits = const [];
  Timer? _pace;
  DateTime _askedAt = DateTime(0);
  int _streams = 0;
  String? _problem;

  /// What the kick is heard at: tempo and low note of the open song.
  void setPitch({double bpm = 170, double homeHz = 46.25}) {
    if (!bpm.isFinite || bpm <= 0 || !homeHz.isFinite || homeHz <= 0) return;
    if (bpm == _bpm && homeHz == _homeHz) return;
    final again = bpm != _bpm && _mode != HearMode.song;
    _bpm = bpm;
    _homeHz = homeHz;
    _change(again: again);
  }

  Future<SongBed?> Function()? _makeBed;
  SongBed? _bed;
  bool _busy = false;
  int _bedRun = 0;

  /// Gives the song's drop without its kicks for [HearMode.song] (see
  /// [SongBed.of]); asked for once, the first time it is needed. null: there
  /// is no edit yet.
  void setBed(Future<SongBed?> Function()? make) {
    _makeBed = make;
    _bed = null;
    _bedRun++;
    _busy = false;
    if (_mode == HearMode.song) {
      if (make == null) {
        mode = HearMode.beat;
      } else {
        _wantBed();
      }
    }
    _tell();
  }

  bool get hasBed => _makeBed != null;

  Future<void> _wantBed() async {
    final make = _makeBed;
    if (make == null || _bed != null || _busy) return;
    _busy = true;
    _tell();
    final run = ++_bedRun;
    SongBed? b;
    try {
      b = await make();
    } catch (_) {} // (As if there were none.)
    if (run != _bedRun || _gone) return;
    _busy = false;
    _bed = b;
    if (b == null) {
      // (It goes on, on the beat.)
      if (_mode == HearMode.song) mode = HearMode.beat;
      _problem = _noDrop;
    } else if (_mode == HearMode.song) {
      _change(again: true);
    }
    _tell();
  }

  /// The kick in hand and the kicks of the open collection (by place, null:
  /// empty). Call it on every change; [pulling]: it is still being pulled (at
  /// most one strike every [pace], the newest wins). A loop that plays goes on
  /// with the new sound at the same place of the beat.
  void show(
    KickDesign kick, {
    List<KickDesign?> places = const [],
    bool pulling = false,
  }) {
    _kick = kick;
    _places = places;
    if (!pulling) return _change();
    if (!_playing) return;
    if (_pace != null) return;
    final wait = pace - DateTime.now().difference(_askedAt);
    if (wait <= Duration.zero) return _change();
    _pace = Timer(wait, _change);
  }

  /// Works out again what is to be played. [again]: from its start.
  void _change({bool again = false}) {
    _pace?.cancel();
    _pace = null;
    _askedAt = DateTime.now();
    if (_gone) return;
    final was = _hits, old = _wanted;
    _plan();
    if (!listEquals(was, _hits)) _tell();
    final same =
        _wanted.frames == old.frames &&
        identical(_wanted.bed, old.bed) &&
        !again;
    if (_playing && !same) {
      _loop?.stop();
      _loop = null;
    }
    // (Nothing new to be heard: no other piece either.)
    if (_playing && !(same && _sameSound(old, _wanted))) {
      _offer(first: true);
    }
    _ask();
  }

  static bool _sameSound(_Line a, _Line b) {
    if (a.hits.length != b.hits.length) return false;
    for (var i = 0; i < a.hits.length; i++) {
      final x = a.hits[i], y = b.hits[i];
      if (x.start != y.start || x.frames != y.frames) return false;
      if (x.ask.key != y.ask.key || x.hand != y.hand) return false;
    }
    return true;
  }

  /// The kicks of all places of the drop, with the kick in hand (see
  /// [placesOfHand]).
  List<KickDesign> _filled() {
    final hand = placesOfHand(_places, _kick);
    final there = [
      for (var i = 0; i < kPlaces; i++)
        hand.contains(i)
            ? _kick
            : i < _places.length
            ? _places[i]
            : null,
    ];
    there[0] ??= there.nonNulls.first;
    return placesOf(
      KickCollection(
        id: 'c_heard',
        kicks: [
          for (var i = 0; i < kPlaces; i++) there[i] == null ? null : '$i',
        ],
      ),
      (ref) => there[int.parse(ref)],
    );
  }

  /// Between the levels of the bases the kicks are half evened out, as in an
  /// edit, so that one is not only better for being louder.
  static KickDesign _even(KickDesign k, [double? by]) =>
      k.copyWith(loud: k.loud + (by ?? evenDb(k.base, driven: k.driven)));

  void _plan() {
    final song = _mode == HearMode.song ? _bed : null;
    final beat = song?.beatSec ?? 60 / _bpm, home = song?.homeHz ?? _homeHz;
    final alone = _mode == HearMode.beat;
    final raw = alone ? [_kick] : _filled();
    final by = evenDb(raw.first.base, driven: raw.first.driven);
    final places = alone
        ? [_even(raw.first)]
        : [for (final k in evenPlaces(raw)) _even(k, by)];
    final len = designStyle('own:k_heard@1', '', places).flavors.first.len;
    final steps = alone ? _beatSteps(raw.first) : _dropSteps(raw);
    final beats = alone ? kShortLoop : kLongLoop;
    final hits = <_Hit>[], shown = <LoopHit>[];
    int frame(double beats) => (beats * beat * _sr).round();
    for (final (i, s) in steps.indexed) {
      final next = i + 1 < steps.length
          ? steps[i + 1].at
          : beats + steps.first.at;
      final way = (next - s.at) * beat, gate = s.beats;
      final l = gate != null && (s.held || !ringsOut(len, way, beat))
          ? () {
              final x = math.min(way, gate * beat);
              final cut = way - x < len.stopFade;
              return (
                len: x,
                fade: math.min(cut ? len.fade : len.stopFade, 0.3 * x),
              );
            }()
          : kickLength(len, way: way, room: way, beat: beat, toNext: way);
      final up = song == null || song.steps.isEmpty
          ? 0
          : song.steps[(s.at + 0.01).floor() % song.steps.length];
      final start = frame(s.at);
      hits.add(
        _Hit(
          start,
          math.min(frame(s.at + l.len / beat), frame(next)) - start,
          (l.fade * _sr).round(),
          _Ask.of(
            places[s.place % places.length],
            homeHz: up == 0 ? home : home * math.pow(2, up / 12),
            beat: beat,
            heard: l.len,
            cut: KickCut.of(next - s.at),
            held: s.held,
          ),
          identical(raw[s.place % raw.length], _kick),
        ),
      );
      shown.add((at: s.at, len: l.len / beat, place: s.place));
    }
    _hits = List.unmodifiable(shown);
    _wanted = _Line(
      frame(beats.toDouble()),
      hits,
      [for (final h in hits) _struck(h.ask)],
      bed: song?.pcm,
      kickGain: song?.kickGain ?? 1,
    );
  }

  /// Gives the loop what there is of [_wanted] now.
  void _offer({bool first = false}) {
    if (_mode == HearMode.song && _bed == null) return; // (It is being made.)
    final l = _loop;
    if (l == null) {
      _loop = _Stream(
        _ch,
        'zaag:design:${_streams++}',
        delay: _delay,
        onEnd: (s, {silent = false}) {
          if (!identical(s, _loop)) return;
          if (silent) _problem = _noDevice;
          stop();
        },
        onTick: _tick,
      )..offer(_wanted);
      if (_single != null) _loop!.mute(true);
    } else {
      l.offer(_wanted, same: !first);
    }
  }

  // --------------------------------------------------------------- the loop

  bool get playing => _playing;

  void hear() {
    if (_playing || _gone) return;
    _quiet();
    _single?.stop();
    _single = null;
    _wantedOnce = null;
    _playing = true;
    _problem = null;
    if (_mode == HearMode.song) unawaited(_wantBed());
    _plan();
    _offer(first: true);
    _ask();
    _tell();
  }

  /// One thing at a time: whatever else of Zaagify plays goes quiet, and this
  /// does when something else starts.
  void _quiet() {
    ZaagPlayer.sounding?.pause();
    if (ZaagPlayer.onStart != _others) ZaagPlayer.onStart?.call();
    ZaagPlayer.onStart = _others;
  }

  void _others() {
    stop();
    _single?.stop();
    _single = null;
    _wantedOnce = null;
  }

  void stop() {
    if (!_playing) return;
    _playing = false;
    _loop?.stop();
    _loop = null;
    _pace?.cancel();
    _pace = null;
    _beat.value = null;
    if (_single == null) _inKick.value = null;
    _tell();
  }

  void toggle() => playing ? stop() : hear();

  HearMode get mode => _mode;
  set mode(HearMode m) {
    if (m == HearMode.song && _makeBed == null) {
      _problem = _noBed;
      return _tell();
    }
    if (m == _mode) return;
    _mode = m;
    _problem = null;
    if (m == HearMode.song && _playing) unawaited(_wantBed());
    _change(again: true);
    _tell();
  }

  /// What the loop plays, for the picture under the places, and how long it is.
  List<LoopHit> get line => _hits;
  double get beats => (_mode == HearMode.beat ? kShortLoop : kLongLoop) + 0.0;

  /// The eight bars of [HearMode.drop], whatever plays now.
  List<LoopHit> get dropLine {
    if (_mode != HearMode.beat) return _hits;
    final steps = _dropSteps(_filled());
    return [
      for (final (i, s) in steps.indexed)
        (
          at: s.at,
          len: math.min(
            s.beats!,
            (i + 1 < steps.length ? steps[i + 1].at : kLongLoop) - s.at,
          ),
          place: s.place,
        ),
    ];
  }

  // ----------------------------------------------------------- a kick once

  /// Plays [kick] once (null: the one in hand), at once. While the loop plays
  /// the kick in hand it is already heard: then nothing more happens. (Under
  /// another one the loop is quiet, and goes on.)
  void once([KickDesign? kick]) {
    if (_gone) return;
    final k = kick ?? _kick;
    if (_playing &&
        (kick == null || k.id == _kick.id && k.sound == _kick.sound)) {
      return;
    }
    if (!_playing) _quiet();
    _problem = null;
    final beat = 60 / _bpm, len = k.beats * beat, held = _isHeld(k, k.beats);
    final frames = (len * _sr).round();
    _single?.stop();
    _single = null;
    _wantedOnce = _Line(
      frames,
      [
        _Hit(
          0,
          frames,
          math.min(0.02, 0.3 * len) * _sr ~/ 1,
          _Ask.of(
            _even(k),
            homeHz: _homeHz,
            beat: beat,
            heard: len,
            cut: KickCut.of(math.max(1, k.beats)),
            held: held,
          ),
          k.id == _kick.id,
        ),
      ],
      const [null],
      loops: false,
    );
    _playOnce();
    _ask();
  }

  void _playOnce() {
    final w = _wantedOnce;
    if (w == null) return;
    final l = w.withStrikes(_struck);
    if (l.strikes.first == null) return;
    if (l.isWhole) _wantedOnce = null;
    final s = _single;
    if (s != null) return s.offer(l, same: true);
    _loop?.mute(true);
    _inKick.value = null;
    _single = _Stream(
      _ch,
      'zaag:design:${_streams++}',
      delay: _delay,
      onEnd: (s, {silent = false}) {
        if (!identical(s, _single)) return;
        _single = null;
        _wantedOnce = null;
        _loop?.mute(false);
        if (!_playing) _inKick.value = null;
        if (silent) {
          _problem = _noDevice;
          _tell();
        }
      },
      onTick: _tick,
    )..offer(l);
  }

  // --------------------------------------------------------------- the clock

  final _beat = ValueNotifier<double?>(null);
  final _inKick = ValueNotifier<double?>(null);

  /// The place in the loop that is heard now, beats; null: it doesn't play.
  ValueListenable<double?> get beat => _beat;

  /// The place in the kick in hand that is heard now, beats; null: it isn't
  /// heard now.
  ValueListenable<double?> get inKick => _inKick;

  void _tick() {
    // ("Hear it" of the page has started meanwhile.)
    if (_playing && ZaagPlayer.onStart != _others) return stop();
    final l = _loop, at = l?.heard, line = l?.now;
    _beat.value = at == null || line == null ? null : at / line.frames * beats;
    final s = _single, once = s != null;
    final p = once ? s.heard : at;
    final hits = once ? s.now?.hits : line?.hits;
    double? inside;
    if (p != null && hits != null) {
      for (final h in hits) {
        if (p >= h.start && p < h.start + h.frames) {
          if (h.hand) inside = (p - h.start) / _sr / h.ask.beat;
          break;
        }
      }
    }
    _inKick.value = inside;
  }

  /// The song's drop is being made ("One moment...").
  bool get busy => _busy;

  /// For the user, null: all well.
  String? get problem => _problem;

  void _tell() {
    if (!_gone) notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    if (ZaagPlayer.onStart == _others) ZaagPlayer.onStart = null;
    _gone = true;
    _bedRun++;
    super.dispose();
  }
}
