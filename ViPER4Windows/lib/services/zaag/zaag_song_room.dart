// The song under kicks that roar and hold: how far back it stands under them,
// at one level for as long as a drop lasts, over the kicks and between them.
// And the press at the end, which makes one sound of the two.
//
// Only for kicks that ask for it ([KickMixRule.shapesSong],
// [KickMixRule.pressK]); every other mix goes past all of this.

import 'dart:math' as math;
import 'dart:typed_data';

import '../clean/clean_dsp.dart' show Biquad;
import 'zaag_beat_kick.dart' show KickMixRule;
import 'zaag_tape.dart';
import 'zaag_voice.dart' show SongVoice;

/// A drop the song makes room in, seconds: to its [end], and then less and
/// less while the kick rings that it ends on, until [rings].
class DropSpan {
  final double start, end, rings;
  const DropSpan(this.start, this.end, [double? rings]) : rings = rings ?? end;

  /// Whether a kick rings on after it.
  bool get lands => rings > end + 0.1;

  /// How long all of it stays under that kick: this much of its ring.
  static const _stays = 0.2;
  static const _in = 0.005, _out = 0.03;

  /// Where nothing is left of it, seconds.
  double get gone => lands ? rings : end + _out;

  /// How much of the room there is at [t], 0 to 1.
  double at(double t) {
    if (t < start || t >= gone) return 0;
    if (t < end) return math.min(1, (t - start) / _in);
    if (!lands) return 1 - (t - end) / _out;
    final x = (t - end) / (rings - end);
    return 1 - _smooth((x - _stays) / (1 - _stays));
  }
}

/// A song nobody found a voice in may have one: it is not held as far back.
const kDownUnsure = 0.75;

/// How much further than its sides the middle of the song goes down, dB: that
/// is where the kick is.
const kMiddleDownDb = 2.0;

/// How long before somebody sings what is taken off the voice goes back on it,
/// and how long after, seconds.
const kSingLead = 0.12, kSingTail = 0.3;

/// How long the song's low middle takes to come and go where the kicks stop
/// for longer, seconds.
const kStopEdge = 0.06;

/// How long the song takes to let go where the music itself stops for a moment
/// in a drop, and to step back before it goes on, seconds.
const kQuietEdge = 0.01;

/// How far into one of the [quiet] moments [t] is, 0 to 1. Of the music only its
/// echo is there: that stays what it is, or nothing at all would be heard.
double _quietAt(List<(double, double)> quiet, double t) {
  for (final (a, b) in quiet) {
    if (t > a && t < b) return _smooth(math.min(t - a, b - t) / kQuietEdge);
  }
  return 0;
}

/// Between these a voice counts as more and more surely one, as for its level.
const _sungFrom = 0.25, _sungTo = 0.6;

/// How much of a voice its line holds.
const _held = 0.6;

const _step = 32;

double _gain(double db) => math.pow(10, db / 20).toDouble();
double _smooth(double x) {
  final v = x.clamp(0.0, 1.0);
  return v * v * (3 - 2 * v);
}

/// How surely somebody sings, a little before and after it too: [n] steps from the
/// [first] on.
Float32List _singing(SongVoice voice, int first, int n, int sr) {
  final raw = Float32List(n);
  for (var k = 0; k < n; k++) {
    raw[k] = _smooth(
      (voice.sungAt((first + k) * _step) - _sungFrom) / (_sungTo - _sungFrom),
    );
  }
  final rate = sr / _step;
  final lead = (kSingLead * rate).round(), tail = (kSingTail * rate).round();
  final wide = Float32List(n);
  // (The most of the moments around it, by the next one that is as much.)
  final best = <int>[];
  var head = 0;
  for (var k = 0, next = 0; k < n; k++) {
    while (next < n && next <= k + lead) {
      while (best.length > head && raw[best.last] <= raw[next]) {
        best.removeLast();
      }
      best.add(next++);
    }
    while (best[head] < k - tail) {
      head++;
    }
    wide[k] = raw[best[head]];
  }
  // In and out over some 40 ms.
  final by = 1 - math.exp(-1 / (0.02 * rate));
  for (final back in const [false, true]) {
    var y = 0.0;
    for (var j = 0; j < n; j++) {
      final k = back ? n - 1 - j : j;
      wide[k] = y += (wide[k] - y) * by;
    }
  }
  return wide;
}

/// Makes room in [music] (interleaved, [sr]) for the kicks of [drops], which
/// are in order and ask for [rule]. The song does not go up and down with
/// them: it stands as far back between two kicks as under one. Where they
/// stop for longer ([stops], in order) its low middle comes back. In [quiet]
/// moments, where the music stops as well, its echo stays as it is.
///
/// Only the song goes down: what this takes off the voice, which plays
/// [voiceOn] of its level per frame, goes on [sung] (mono). [further]: how
/// much further back the song goes than the kicks ask for, dB.
void makeSongRoom(
  Float32List music,
  int sr,
  List<DropSpan> drops,
  KickMixRule rule, {
  List<(double, double)> stops = const [],
  List<(double, double)> quiet = const [],
  SongVoice? voice,
  Float32List? voiceOn,
  Float32List? sung,
  double further = 0,
}) {
  final frames = music.length ~/ 2;
  final known = voice != null && !voice.isEmpty;
  final downAll = rule.songDownDb <= 0
      ? 0.0
      : math.max(0.0, rule.songDownDb * (known ? 1 : kDownUnsure) + further);
  final wider = _gain(rule.sideDb) - 1;
  final warm = (0.05 * sr).ceil();
  for (final d in drops) {
    final first = (d.start * sr / _step).floor();
    final last = math.min(frames ~/ _step + 1, (d.gone * sr / _step).ceil());
    if (last <= first) continue;
    final n = last - first + 1;
    final on = Float32List(n), low = Float32List(n);
    for (var k = 0; k < n; k++) {
      final t = (first + k) * _step / sr;
      on[k] = d.at(t) * (1 - _quietAt(quiet, t));
    }
    for (final (a, b) in stops) {
      if (b <= d.start || a >= d.end) continue;
      final from = (a * sr / _step).round() - first;
      final to = (b * sr / _step).round() - first;
      final edge = kStopEdge * sr / _step;
      for (var k = math.max(0, from); k < math.min(n, to); k++) {
        low[k] = _smooth(math.min((k - from) / edge, (to - k) / edge));
      }
    }
    final sings = known ? _singing(voice, first, n, sr) : null;
    final cut = [
      Biquad.highpass(math.max(20, rule.songHpHz), sr),
      Biquad.highpass(300, sr),
    ];
    // (The filters start a little before it.)
    for (var i = math.max(0, first * _step - warm); i < first * _step; i++) {
      final m = 0.5 * (music[2 * i] + music[2 * i + 1]);
      final s = 0.5 * (music[2 * i] - music[2 * i + 1]);
      cut[0].run(0, m);
      cut[0].run(1, s);
      cut[1].run(0, s);
    }
    double mid(int k) => _gain(-on[k] * (downAll + kMiddleDownDb));
    double side(int k) => _gain(-on[k] * downAll);
    double thin(int k) => rule.songHpHz <= 0 ? 0 : on[k] * (1 - low[k]);
    double voiceOff(int k) =>
        sings == null ? 0 : sings[k] * (1 - mid(k)) / _held;
    for (var k = 0; k + 1 < n; k++) {
      final from = (first + k) * _step, end = math.min(frames, from + _step);
      final m0 = mid(k), m1 = mid(k + 1), s0 = side(k), s1 = side(k + 1);
      final h0 = thin(k), h1 = thin(k + 1);
      final v0 = voiceOff(k), v1 = voiceOff(k + 1);
      final w0 = on[k] * wider, w1 = on[k + 1] * wider;
      for (var i = math.max(0, from); i < end; i++) {
        final u = (i - from) / _step;
        final l = music[2 * i], r = music[2 * i + 1];
        final m = 0.5 * (l + r), s = 0.5 * (l - r);
        final thinM = cut[0].run(0, m), thinS = cut[0].run(1, s);
        final top = cut[1].run(0, s);
        final h = h0 + (h1 - h0) * u;
        final a = (m + h * (thinM - m)) * (m0 + (m1 - m0) * u);
        final b =
            (s + h * (thinS - s) + (w0 + (w1 - w0) * u) * top) *
            (s0 + (s1 - s0) * u);
        music[2 * i] = a + b;
        music[2 * i + 1] = a - b;
        final v = v0 + (v1 - v0) * u;
        if (v > 0 && sung != null) {
          sung[i] += voice!.at(i) * v * (voiceOn?[i] ?? 1);
        }
      }
    }
  }
}

/// Up to here of the ceiling the press leaves a sound as it is.
const kPressFrom = 0.6;

/// How much of the ceiling the singing gets over the kicks, at the most, and
/// from where on it is held back on its way there. What is left is the kicks'
/// and the song's: the same for eight bars, or their low end would heave with
/// the words.
const kVoiceMost = 0.33, kVoiceFrom = 0.19;

/// How much of what plays on top of them the kicks and the song make room for: of
/// the louder one of singing and song, and then of the other one. They are
/// seldom at their loudest in the same instant as a kick, and the limiter holds
/// the rest.
const kTopTakes = 0.7, kTopBoth = 0.2;

/// How much of what is sung in them has to stay under that share by itself. The
/// singing is held to a little over it as a whole, over some seconds
/// ([kVoiceSlow]), so that no word goes up or down by itself; only the loudest
/// moments are ([kVoiceTips] of it on), and the tips of their waves are rounded
/// off ([kVoiceRound] of what they would be).
const kVoiceMostly = 0.8, kVoiceOver = 1.55, kVoiceRound = 0.9;
const kVoiceSlow = 1.5, kVoiceTips = 1.4;

/// How much louder the kicks may get from one of these stretches to the next,
/// where the singing stops: a share of what they have.
const kRoomApart = 1.19;

/// How far the middle of kick and song goes down where somebody sings, dB: for a
/// whole line, or the kick would flicker with the words. Their low end stays as
/// it is.
const kWordDb = 8.0;

/// Words less than [kLineJoins] seconds apart are one line, something shorter
/// than [kLineLeast] is none, and before and after it the kicks take [kLineFade]
/// seconds; and from which share of the ceiling on something is a word.
const kLineJoins = 1.5, kLineLeast = 0.2, kLineFade = 0.8, kLineFrom = 0.15;

/// The song itself has a share of the ceiling all through a drop, over the kicks
/// as between them, whether somebody sings or not: all but its low end, Hz,
/// played on top of the press this much louder than in it, dB. Pressed into one
/// with a kick that holds, it would be as good as gone.
const kSongLowHz = 250.0, kSongHighHz = 9000.0, kSongOnTopDb = 4.0;

/// How much of the ceiling that is at the most. It is held to that as a whole,
/// over [kSongSlow] seconds, and what is over it then is rounded off
/// ([kSongRound] of what it would be): it is there all the time, and every bit
/// more would be taken from the kicks.
const kSongMost = 0.31, kSongRound = 0.85, kSongSlow = 1.0;

/// Quiet stretches of it come up half of the way to this much of that share, by
/// this at the most, dB; what is under [kSongNone] of the ceiling is none.
const kSongLeast = 0.6, kSongUpDb = 4.0, kSongNone = 0.03;

/// How far the middle of the kicks goes down for it, a share of [kWordDb]: the
/// same all the time.
const kSongDip = 0.6;

/// How much louder the kicks of one part are for [db] more of them, where they
/// are [pressed]: they stand at the ceiling, so hardly at all. Turned down they
/// are as far down as asked for.
double heardKickDb(double db, {required bool pressed}) =>
    pressed && db > 0 ? db * kPressedUp : db;

/// What is left of what is asked for over that, measured on finished edits.
const kPressedUp = 0.17;

/// Pressed into one with a kick the song is as good as gone at the top of its
/// waves, and there again where it stops. So it is played with more in the one
/// place and with less in the other, and is as loud over the kicks as between
/// them: at the most this much more, dB; from what is left of it as a mean over
/// this long, seconds (longer than a wave of the low lasts).
const kEvenUpDb = 5.0, kEvenOver = 0.028;

/// How much quieter than over a kick the song and the singing are between two,
/// dB: with nothing over them they sound louder than they are, and no kick
/// brings the limiter down.
const kBetweenDb = 3.0, kVoiceBetweenDb = 4.5;

/// But nobody should think that all of it stopped: where the kicks do for this
/// long, seconds, what plays there is at the least this far under the ceiling,
/// dB, if that takes no more than so much.
const kStillFrom = 0.25, kStillDb = 21.0, kStillUpDb = 6.0;

/// The kick that rings on after a drop is as loud over its first beats
/// ([kLandOver]) as the last ones of that drop were ([kLandFrom]); the furthest
/// it is turned for that, dB.
const kLandFrom = 8, kLandOver = 2, kLandMaxDb = 12.0;

/// How far under that it is, dB: a low note that stands alone booms where the same
/// level of kick and song together is only full.
const kLandUnderDb = 3.0;

/// [_fine] for the four places from one sample to the next, all at once: what
/// each of the 16 samples around them gives; and the way back, for each of the
/// 16 fours around a sample.
final Float32x4List _up = _fours((q, p) => p - 4 * (q - 7) + 30);
final Float32x4List _down = _fours((q, p) => 4 * (q - 8) + p + 30, by: 0.25);

Float32x4List _fours(int Function(int q, int p) tap, {double by = 1}) {
  double at(int t) => t >= 0 && t <= 60 ? by * _fine[t] : 0;
  return Float32x4List.fromList([
    for (var q = 0; q < 16; q++)
      Float32x4(at(tap(q, 0)), at(tap(q, 1)), at(tap(q, 2)), at(tap(q, 3))),
  ]);
}

/// What [_bend] takes off four at once.
@pragma('vm:prefer-inline')
Float32x4 _bentOff(Float32x4 x, double most) {
  final from = Float32x4.splat(kPressFrom * most);
  final room = Float32x4.splat((1 - kPressFrom) * most);
  final a = x.abs();
  final u = ((a - from) / room).clamp(_zero4, _three4), uu = u * u;
  final y = from + room * u * (_n27 + uu) / (_n27 + _n9 * uu);
  final less = y - a; // (0 or less)
  final off = a.greaterThan(from).select(less, _zero4);
  return x.lessThan(_zero4).select(-off, off);
}

final _zero4 = Float32x4.zero(), _three4 = Float32x4.splat(3);
final _n27 = Float32x4.splat(27), _n9 = Float32x4.splat(9);

// (Two small ones of their own: called often, they are quick from the start.)

/// What the bend at [lim] takes off [n] samples of [loud], at the fine rate.
void _over(Float64List loud, Float64List lim, Float32x4List less, int n) {
  final up = _up;
  for (var m = 0; m < n; m++) {
    var v = _zero4;
    final a = math.max(0, 7 - m), b = math.min(16, n + 7 - m);
    for (var q = a; q < b; q++) {
      v += up[q].scale(loud[m - 7 + q]);
    }
    less[m] = _bentOff(v, lim[m]);
  }
}

/// [less] back at the rate of the song, at sample [j] of [n].
double _backAt(Float32x4List less, int j, int n) {
  final down = _down;
  var v = _zero4;
  final a = math.max(0, 8 - j), b = math.min(16, n + 8 - j);
  for (var q = a; q < b; q++) {
    v += less[j - 8 + q] * down[q];
  }
  return v.x + v.y + v.z + v.w;
}

double _bend(double x, double most) {
  final a = x.abs(), from = kPressFrom * most;
  if (a <= from) return x;
  final room = most - from;
  final u = (a - from) / room;
  // (tanh, near enough and far quicker.)
  final y = u >= 3 ? 1.0 : u * (27 + u * u) / (27 + 9 * u * u);
  return (from + room * y) * x.sign;
}

/// What is left at [x] of something small that rides on it.
double _slope(double x, double most) {
  final a = x.abs(), from = kPressFrom * most;
  if (a <= from) return 1;
  final u = (a - from) / (most - from), uu = u * u;
  if (uu >= 9) return 0;
  final y = (9 - uu) / (3 * (3 + uu));
  return y * y;
}

/// A low-pass for four times the rate, 15 taps of the slow one long.
final Float64List _fine = () {
  const half = 30;
  final h = Float64List(2 * half + 1);
  for (var i = -half; i <= half; i++) {
    final x = math.pi * i / 4;
    final w =
        0.42 +
        0.5 * math.cos(math.pi * i / (half + 1)) +
        0.08 * math.cos(2 * math.pi * i / (half + 1));
    h[i + half] = (i == 0 ? 1 : math.sin(x) / x) * w;
  }
  return h;
}();

/// Per step: what is left for kick and song, the level of the voice, how far the
/// middle of the kicks is down, and how loud the song is on top.
typedef _Shares = ({
  Float32List room,
  Float32List voice,
  Float32List words,
  Float32List top,
});

/// Parts of a sound (interleaved), each from its frame on.
typedef _Band = List<({int from, Float32List x})>;

/// Kick and song of the kick parts pressed into one: [drive] dB louder, and
/// bent at the ceiling together, so that the loud one of the two always wins.
/// The parts without kicks stay as they are.
class DropPress {
  DropPress(
    this.frames,
    this.sr,
    this.drops, {
    required this.master,
    required this.ceiling,
    this.sung,
    this.kicks = const [],
    this.quiet = const [],
    this.phrase = 8,
    this.kickDb = 0,
    this.partDb = const [],
    this.voiceDb = 0,
  }) : _on = Float32List(frames ~/ _step + 2) {
    for (final d in drops) {
      final a = d.start, b = d.end;
      final n = math.max(1, ((b - a) / phrase).round());
      for (var i = 0; i < n; i++) {
        _phrases.add((
          from: a + i * phrase - 0.03,
          to: i == n - 1 ? b : a + (i + 1) * phrase - 0.03,
          until: i == n - 1 ? d.gone : a + (i + 1) * phrase - 0.03,
          joined: i > 0,
        ));
      }
      final (from, to) = _steps(a, d.gone);
      for (var k = from; k < to; k++) {
        _on[k] = math.max(_on[k], d.at((k + 1) * _step / sr));
      }
    }
  }

  final int frames, sr;

  /// What the limiter plays the mix with after this, and where it stops it.
  final double master, ceiling;

  /// The singing that goes on top, mono: the press makes room for it and
  /// leaves it alone.
  final Float32List? sung;

  /// The drops, in order.
  final List<DropSpan> drops;

  /// From when to when the kicks sound, seconds, in order.
  final List<(double, double)> kicks;

  /// Where the music itself stops for a moment (see [makeSongRoom]).
  final List<(double, double)> quiet;
  final Float32List _on;

  /// How long the singing has the same share, seconds (from the start of each
  /// part on).
  final double phrase;
  final _phrases = <({double from, double to, double until, bool joined})>[];

  /// What is asked of the kicks and of the singing over what the style gives
  /// them, dB: of all kicks, and of those of some parts on top.
  final double kickDb, voiceDb;
  final List<({double start, double end, double db})> partDb;

  /// Whether a kick sounds, per step.
  late final Uint8List _sounds = () {
    final x = Uint8List(_on.length);
    for (final (a, b) in kicks) {
      final (i, j) = _steps(a, b);
      if (j > i) x.fillRange(i, j, 1);
    }
    return x;
  }();

  /// How loud song and singing are for it, softly from the one to the other.
  late final Float32List _calm = _betweenBy(kBetweenDb);
  late final Float32List _calmVoice = _betweenBy(kVoiceBetweenDb);

  Float32List _betweenBy(double db) {
    final n = _on.length;
    final x = Float32List(n)..fillRange(0, n, 1);
    final between = _gain(-db);
    for (final d in drops) {
      final (from, to) = _steps(d.start, d.gone);
      for (var k = from; k < to; k++) {
        if (_sounds[k] == 0) x[k] = 1 + _on[k] * (between - 1);
      }
    }
    return _soft(x, (kEvenOver * sr / _step / 2).round());
  }

  (int, int) _steps(double a, double b) => (
    (a * sr / _step).round().clamp(0, _on.length),
    (b * sr / _step).round().clamp(0, _on.length),
  );

  /// All of that with the voice [gain] louder.
  /// [song]: what plays [up] times as loud in between (null: nothing).
  _Shares _share(
    double gain,
    Float32List? song,
    double up, {
    bool parts = true,
  }) {
    // (Asked for once more with the same: the landings after the last trial.)
    final of = (gain, song, up, parts || partDb.isEmpty);
    if (_shared case (final was, final known)
        when was.$1 == of.$1 &&
            identical(was.$2, of.$2) &&
            was.$3 == of.$3 &&
            was.$4 == of.$4) {
      return known;
    }
    final made = _makeShare(gain, song, up, parts: parts);
    _shared = (of, made);
    return made;
  }

  ((double, Float32List?, double, bool), _Shares)? _shared;

  _Shares _makeShare(
    double gain,
    Float32List? song,
    double up, {
    required bool parts,
  }) {
    final n = _on.length;
    int at(double t) => (t * sr / _step).round().clamp(0, n);
    // Kicks that are turned down stop under the ceiling; ones that are turned
    // up take some of the singing's share.
    final less = Float32List(n)..fillRange(0, n, _gain(math.min(0, kickDb)));
    final asked = Float32List(n)..fillRange(0, n, kickDb);
    if (parts) {
      for (final p in partDb) {
        final db = kickDb + p.db;
        less.fillRange(at(p.start), at(p.end), _gain(math.min(0, db)));
        asked.fillRange(at(p.start), at(p.end), db);
      }
    }
    final room = Float32List(n);
    for (var k = 0; k < n; k++) {
      room[k] = ceiling * less[k];
    }
    final level = Float32List(n)..fillRange(0, n, 1);
    final words = Float32List(n);
    final loud = _loudness(gain);
    final lines = _lines(loud);
    final own = song == null ? null : _openOf(song).loud;
    final top = song == null ? Float32List(n) : _topOf(own!, up);
    // The share of the voice, for eight bars at a time, by what is sung in
    // them; and all that the kicks make room for: that and the song.
    final shares = <double>[], tops = <double>[];
    // (How much of its share the song has left where the kicks are turned up, and
    // how much of it there is to hear.)
    final left = <double>[], there = <double>[];
    for (final p in _phrases) {
      final from = at(p.from), to = at(p.to);
      final near = [
        for (var k = from; k < to; k++)
          if (loud[k] > 0.05) loud[k],
      ]..sort();
      final some = near.length > 0.02 * (to - from);
      final x = some ? near[((near.length - 1) * kVoiceMostly).round()] : 0.0;
      final a = asked[math.min(n - 1, at(0.5 * (p.from + p.to)))];
      final louder = _gain(-0.5 * math.max(0, a));
      final by = _gain(0.5 * voiceDb) * louder;
      final voice = math.min(
        0.6,
        _heldTo(x * by, kVoiceFrom * by, kVoiceMost * by),
      );
      final plays = <double>[
        if (own != null)
          for (var k = from; k < to; k++) own[k] * top[k] * master / ceiling,
      ]..sort();
      final mostly = plays.isEmpty
          ? 0.0
          : plays[((plays.length - 1) * kVoiceMostly).round()];
      final plain = _heldTo(mostly, 0.5 * kSongMost, kSongMost);
      final under = plain * louder;
      shares.add(voice);
      tops.add(math.max(voice, under) + kTopBoth * math.min(voice, under));
      left.add(louder);
      there.add(plain / kSongMost);
    }
    // (And no leap from one to the next in the same drop.)
    for (final x in [shares, tops]) {
      for (final back in const [true, false]) {
        for (var j = 1; j < x.length; j++) {
          final i = back ? x.length - 1 - j : j;
          final of = back ? i + 1 : i - 1;
          if (!_phrases[back ? of : i].joined) continue;
          x[i] = math.max(x[i], 1 - kRoomApart * (1 - x[of]));
        }
      }
    }
    final share = _along(shares), taken = _along(tops);
    final whole = _slowly(loud, kVoiceSlow);
    final dip = _along(there), rest = _along(left);
    for (var k = 0; k < n; k++) {
      room[k] = ceiling * (1 - kTopTakes * taken[k]) * less[k];
      final most = math.max(0.15, kVoiceOver * share[k]) / kVoiceRound;
      final x = whole[k];
      var g = x > 0 ? _heldTo(x, 0.7 * most, most) / x : 1.0;
      final tips = kVoiceTips * most, now = loud[k] * g;
      if (now > 0) g *= _heldTo(now, 0.7 * tips, tips) / now;
      level[k] = _calmVoice[k] * gain * g;
      _round[k] = ceiling / master * most * kVoiceRound;
      final song = dip[k] * kSongDip;
      words[k] = _on[k] * (song + (1 - song) * lines[k]);
      top[k] *= rest[k];
    }
    return (room: room, voice: level, words: words, top: top);
  }

  /// How much louder than before the press a song this [loud] plays on top of it,
  /// per step, where it is [up] times as loud in there.
  Float32List _topOf(Float32List loud, double up) {
    final lift = up * _gain(kSongOnTopDb);
    const top = kSongMost / kSongRound, least = kSongLeast * top;
    final most = _gain(kSongUpDb);
    final slow = _slowly(loud, kSongSlow);
    final out = Float32List(slow.length);
    for (var k = 0; k < out.length; k++) {
      final x = slow[k] * lift * master / ceiling;
      if (x == 0) continue;
      final more = x >= least ? 1.0 : math.min(most, math.sqrt(least / x));
      final y = x * (1 + (more - 1) * _smooth(x / kSongNone - 1));
      out[k] = lift * _heldTo(y, 0.7 * top, top) / x;
    }
    return out;
  }

  /// [x], bent from [from] on so that it stays under [top].
  static double _heldTo(double x, double from, double top) => x <= from
      ? x
      : from + (top - from) * (1 - math.exp((from - x) / (top - from)));

  /// How loud the singing is per step, [gain] times as loud, as a share of the
  /// ceiling: never under what plays there.
  Float32List _loudness(double gain) {
    final loud = Float32List.fromList(_sungLoud);
    if (sung == null) return loud;
    for (var k = 0; k < loud.length; k++) {
      loud[k] *= gain * master / ceiling;
    }
    return loud;
  }

  /// How loud the singing itself is, per step.
  late final Float32List _sungLoud = () {
    final v = sung;
    final loud = Float32List(_on.length);
    if (v == null) return loud;
    final peak = Float32List(loud.length);
    for (var i = 0; i < frames; i++) {
      final k = i ~/ _step, a = v[i].abs();
      if (a > peak[k]) peak[k] = a;
    }
    _around(peak, loud);
    return loud;
  }();

  /// The loudest around each step of [peak], then the mean of those.
  static void _around(Float32List peak, Float32List out) {
    const wide = 9, soft = 4;
    final n = peak.length;
    final most = Float32List(n);
    for (var k = 0; k < n; k++) {
      for (var j = math.max(0, k - wide); j <= math.min(n - 1, k + wide); j++) {
        most[k] = math.max(most[k], peak[j]);
      }
    }
    for (var k = 0; k < n; k++) {
      var s = 0.0;
      var m = 0;
      for (var j = math.max(0, k - soft); j <= math.min(n - 1, k + soft); j++) {
        s += most[j];
        m++;
      }
      out[k] = s / m;
    }
  }

  /// Where somebody sings, 0 to 1 per step: a whole line of it at a time.
  Float32List _lines(Float32List loud) {
    final n = loud.length;
    final x = Float32List(n);
    if (sung == null) return x;
    final joins = kLineJoins * sr / _step, least = kLineLeast * sr / _step;
    var from = -1, to = -1, held = 0;
    void line() {
      if (from >= 0 && held >= least) x.fillRange(from, to, 1);
    }

    for (var k = 0; k < n; k++) {
      if (loud[k] < kLineFrom) continue;
      if (from < 0 || k - to > joins) {
        line();
        from = k;
        held = 0;
      }
      to = k + 1;
      held++;
    }
    line();
    // (There when the line starts, and as slowly back after it.)
    final by = _step / (kLineFade * sr);
    for (var k = 1; k < n; k++) {
      x[k] = math.max(x[k], x[k - 1] - by);
    }
    for (var k = n - 2; k >= 0; k--) {
      x[k] = math.max(x[k], x[k + 1] - by);
    }
    for (var k = 0; k < n; k++) {
      x[k] = _smooth(x[k]);
    }
    return x;
  }

  /// What each phrase has ([shares]), per step.
  Float32List _along(List<double> shares) {
    final n = _on.length;
    final share = Float32List(n);
    for (final (i, p) in _phrases.indexed) {
      final (a, b) = _steps(p.from, p.until);
      share.fillRange(a, b, shares[i]);
    }
    // (It changes on the hit of a kick.)
    for (final (t, _) in kicks) {
      final (from, k) = _steps(t - 0.12, t);
      if (k >= n || share[from] == share[k]) continue;
      for (var j = k - 1; j >= from && share[j] != share[from]; j--) {
        share[j] = share[from];
      }
    }
    // (Over within a few milliseconds before the next hit.)
    for (var k = 0; k < n; k++) {
      final to = share[math.min(n - 1, k + 4)];
      share[k] = to + (share[k] - to) * 0.7;
    }
    return share;
  }

  /// How loud [song] plays on top of the press per step, [top] times as loud as
  /// before it.
  Float32List _topLevel(Float32List top) {
    final n = _on.length;
    final level = Float32List(n);
    for (var k = 0; k < n; k++) {
      if (top[k] == 0) continue;
      level[k] =
          _on[k] * _calm[k] * top[k] * (1 - _quietAt(quiet, k * _step / sr));
    }
    return level;
  }

  /// The step [k] of the [band] that plays on top, as loud as [level] says, in
  /// [out]; false: nothing plays there.
  bool _topStep(_Band band, Float32List level, int k, Float32List out) {
    var g = level[k];
    final more = (level[k + 1] - g) / _step;
    if (g == 0 && more == 0) return false;
    final most = ceiling / master * kSongMost;
    final from = k * _step, n = math.min(frames, from + _step) - from;
    if (n <= 0) return false;
    final (x, at) = _bandAt(band, from);
    for (var j = 0; j < n; j++, g += more) {
      out[2 * j] = _bend(x[2 * (at + j)] * g, most);
      out[2 * j + 1] = _bend(x[2 * (at + j) + 1] * g, most);
    }
    return true;
  }

  /// Adds it all to [x].
  void _addTop(Float32List x, Float32List song, Float32List top) {
    final band = _openOf(song).band, level = _topLevel(top);
    final some = Float32List(2 * _step);
    for (var k = 0; k + 1 < level.length; k++) {
      if (!_topStep(band, level, k, some)) continue;
      final from = 2 * k * _step;
      final n = math.min(2 * frames, from + 2 * _step) - from;
      for (var j = 0; j < n; j++) {
        x[from + j] += some[j];
      }
    }
  }

  (Float32List, ({_Band band, Float32List loud}))? _known;

  /// [song] without its low end, and how loud it is per step. (The same song is
  /// asked for again and again.)
  ({_Band band, Float32List loud}) _openOf(Float32List song) {
    if (_known case (final of, final known) when identical(of, song)) {
      return known;
    }
    _known = null;
    final band = _open(song);
    final peak = Float32List(_on.length), loud = Float32List(_on.length);
    for (final (:from, :x) in band) {
      for (var i = 0; i < x.length; i++) {
        final k = (2 * from + i) ~/ (2 * _step), a = x[i].abs();
        if (a > peak[k]) peak[k] = a;
      }
    }
    _around(peak, loud);
    final made = (band: band, loud: loud);
    _known = (song, made);
    return made;
  }

  /// Where the frames from [i] on are in [band].
  static (Float32List, int) _bandAt(_Band band, int i) {
    for (final (:from, :x) in band) {
      if (i >= from && i < from + x.length ~/ 2) return (x, i - from);
    }
    throw StateError('nothing plays there');
  }

  /// [song] without its low end in the drops, a little before them on. Only
  /// there: around them none of it is asked for.
  _Band _open(Float32List song) {
    // (Whole steps, and drops that touch as one.)
    final spans = [
      for (final d in drops)
        (
          from: ((d.start - 0.05) * sr).round().clamp(0, frames),
          to: ((d.gone + 0.02) * sr).round().clamp(0, frames),
        ),
    ];
    final all = <({int from, int to})>[];
    for (final s in [...spans]..sort((a, b) => a.from.compareTo(b.from))) {
      final from = s.from ~/ _step * _step;
      final to = math.min(frames, (s.to ~/ _step + 1) * _step);
      if (all.isNotEmpty && from <= all.last.to) {
        final last = all.removeLast();
        all.add((from: last.from, to: math.max(last.to, to)));
      } else if (to > from) {
        all.add((from: from, to: to));
      }
    }
    final band = [
      for (final s in all) (from: s.from, x: Float32List(2 * (s.to - s.from))),
    ];
    for (final (:from, :to) in spans) {
      if (to <= from) continue;
      final (out, at) = _bandAt(band, from);
      final n = to - from;
      out.setRange(2 * at, 2 * (at + n), song, 2 * from);
      // (There and back: in step with the song under the press, or the two would
      // take from each other.)
      for (final back in const [false, true]) {
        final low = Biquad.highpass(kSongLowHz, sr);
        final high = Biquad.lowpass(kSongHighHz, sr);
        for (var j = 0; j < n; j++) {
          final i = 2 * (at + (back ? n - 1 - j : j));
          out[i] = high.run(0, low.run(0, out[i]));
          out[i + 1] = high.run(1, low.run(1, out[i + 1]));
        }
      }
    }
    return band;
  }

  /// What is left of the song under the press as a mean, per step, and what it
  /// is played with so that this is the same all through a drop. [whole]: with
  /// its kicks, [up] times as loud, in [room].
  ({Float32List left, Float32List gain}) _even(
    Float32List whole,
    Float32List room,
    double up,
    Float32List voice,
  ) {
    final n = _on.length;
    final left = Float32List(n)..fillRange(0, n, 1);
    final gain = Float32List(n)..fillRange(0, n, 1);
    final reach = math.max(1, (kEvenOver * sr / _step / 2).round());
    final most = _gain(kEvenUpDb);
    for (final d in drops) {
      final (from, to) = _steps(d.start, d.gone);
      if (to - from < 2) continue;
      final raw = Float32List(to - from);
      for (var k = from; k < to; k++) {
        final g = master * (1 + _on[k] * (up - 1)), lim = room[k];
        var s = 0.0;
        var m = 0;
        for (var i = k * _step; i < math.min(frames, (k + 1) * _step); i += 4) {
          s +=
              _slope(whole[2 * i] * g, lim) + _slope(whole[2 * i + 1] * g, lim);
          m += 2;
        }
        raw[k - from] = m == 0 ? 1 : s / m;
      }
      final mean = _soft(_soft(raw, reach ~/ 2), reach ~/ 2);
      left.setRange(from, to, mean);
      // As loud as it is under the kicks of this drop...
      final end = _steps(d.start, d.end).$2 - from;
      double under(double Function(int k) of) {
        var s = 0.0;
        var m = 0;
        for (var k = 0; k < end; k++) {
          if (_sounds[from + k] == 0) continue;
          s += of(k);
          m++;
        }
        return m == 0 ? 0 : s / m;
      }

      var level = under((k) => mean[k]);
      if (level == 0) continue;
      // ...and rather less than more for the moment in which a kick stops.
      final want = Float32List(raw.length);
      late Float32List soft;
      // (The second time by what the kicks leave of it after the first: it does
      // not come up for all they take.)
      for (var round = 0; round < 2; round++) {
        for (var k = 0; k < want.length; k++) {
          var open = 0.0;
          final a = math.max(0, k - reach ~/ 2);
          final b = math.min(want.length - 1, k + reach ~/ 2);
          for (var j = a; j <= b; j++) {
            open = math.max(open, mean[j]);
          }
          // (After the drop it goes back to what it is without a press.)
          final on = _on[from + k];
          final aim = on == 1
              ? level
              : math.pow(level * up, on) / (1 + on * (up - 1));
          want[k] = math.min(most, aim / math.max(open, 1e-3));
        }
        soft = _soft(want, reach ~/ 2);
        level = under((k) => mean[k] * soft[k]);
      }
      final still = _stillUp(whole, soft, mean, voice, from, end, up);
      for (var k = from; k < to; k++) {
        final own = soft[k - from] * _calm[k] * still[k - from];
        gain[k] = own + (1 - own) * _quietAt(quiet, k * _step / sr);
      }
    }
    return (left: left, gain: gain);
  }

  /// How much louder the song has to be from step [from] on where the kicks are
  /// silent for a while ([kStillFrom]), for [end] steps, or hardly anything
  /// would be heard there: with [soft] it is played, [left] stays of it.
  Float32List _stillUp(
    Float32List whole,
    Float32List soft,
    Float32List left,
    Float32List voice,
    int from,
    int end,
    double up,
  ) {
    final more = Float32List(soft.length)..fillRange(0, soft.length, 1);
    final least = ceiling * _gain(-kStillDb), most = _gain(kStillUpDb);
    for (var a = 0; a < end; a++) {
      if (_sounds[from + a] != 0) continue;
      var b = a;
      while (b < end && _sounds[from + b] == 0) {
        b++;
      }
      if ((b - a) * _step >= kStillFrom * sr) {
        var song = 0.0, sings = 0.0;
        var m = 0;
        for (var k = a; k < b; k++) {
          final at = from + k;
          if (_quietAt(quiet, at * _step / sr) > 0) continue;
          final g = master * up * soft[k] * left[k] * _calm[at];
          for (
            var i = at * _step;
            i < math.min(frames, (at + 1) * _step);
            i += 4
          ) {
            final x = g * 0.5 * (whole[2 * i] + whole[2 * i + 1]);
            final v = sung == null ? 0.0 : master * voice[at] * sung![i];
            song += x * x;
            sings += v * v;
            m++;
          }
        }
        if (m > 0 && song > 0) {
          final want = math.max(0.0, least * least * m - sings);
          more.fillRange(a, b, math.sqrt(want / song).clamp(1.0, most));
        }
      }
      a = b;
    }
    return _soft(more, (kEvenOver * sr / _step / 4).round());
  }

  /// How loud [x] is as a whole over [over] seconds to either side.
  Float32List _slowly(Float32List x, double over) {
    final p = Float32List(x.length);
    for (var k = 0; k < p.length; k++) {
      p[k] = x[k] * x[k];
    }
    final wide = (0.5 * over * sr / _step).round();
    final y = _soft(_soft(p, wide), wide);
    for (var k = 0; k < y.length; k++) {
      y[k] = math.sqrt(y[k]);
    }
    return y;
  }

  /// The mean of [x] over [wide] steps to either side.
  static Float32List _soft(Float32List x, int wide) {
    final sum = Float64List(x.length + 1);
    for (var k = 0; k < x.length; k++) {
      sum[k + 1] = sum[k] + x[k];
    }
    final y = Float32List(x.length);
    for (var k = 0; k < x.length; k++) {
      final a = math.max(0, k - wide), b = math.min(x.length, k + wide + 1);
      y[k] = (sum[b] - sum[a]) / (b - a);
    }
    return y;
  }

  /// How loud the kick that rings on after each of [drops] has to be so that it
  /// starts as loud as that drop is where it ends: a factor (1: none does).
  /// [pressed]: what [of] made of the [whole].
  List<double> landings(
    Float32List pressed,
    Float32List whole,
    Float32List song,
    double drive,
    double beat, {
    double voiceDb = 0,
  }) {
    if (!drops.any((d) => d.lands)) return List.filled(drops.length, 1);
    final up = _gain(drive);
    final (:room, :voice, words: _, :top) = _share(_gain(voiceDb), song, up);
    final gain = _even(whole, room, up, voice).gain;
    final band = _openOf(song).band, tops = _topLevel(top);
    double level(int from, int to, double Function(int i, int c) of) {
      var s = 0.0;
      for (var i = from; i < to; i++) {
        for (var c = 0; c < 2; c++) {
          final v = of(i, c);
          s += v * v;
        }
      }
      return s / math.max(1, 2 * (to - from));
    }

    int at(double t) => (t * sr).round().clamp(0, frames);
    return [
      for (final d in drops)
        if (!d.lands)
          1
        else
          () {
            final want =
                level(
                  at(math.max(d.start, d.end - kLandFrom * beat)),
                  at(d.end),
                  (i, c) => pressed[2 * i + c] * master,
                ) *
                _gain(-2 * kLandUnderDb);
            // (Past its knock.)
            final a = at(d.end + 0.01), b = at(d.end + kLandOver * beat);
            // (What plays on top there, from the step of [a] on.)
            final first = a ~/ _step;
            final over = Float32List(
              2 * _step * math.max(1, b ~/ _step + 1 - first),
            );
            for (var k = first; k * _step < b; k++) {
              _topStep(
                band,
                tops,
                k,
                Float32List.sublistView(over, 2 * _step * (k - first)),
              );
            }
            var lo = -kLandMaxDb, hi = kLandMaxDb;
            for (var round = 0; round < 9; round++) {
              final g = _gain(0.5 * (lo + hi));
              final now = level(a, b, (i, c) {
                final k = i ~/ _step, own = song[2 * i + c];
                final v = own * gain[k] + (whole[2 * i + c] - own) * g;
                final on = _on[k];
                return _bend(v * master * (1 + on * (up - 1)), room[k]) +
                    over[2 * (i - first * _step) + c] * master +
                    (sung == null ? 0 : sung![i] * voice[k] * master);
              });
              if (now < want) {
                lo = 0.5 * (lo + hi);
              } else {
                hi = 0.5 * (lo + hi);
              }
            }
            return _gain(0.5 * (lo + hi));
          }(),
    ];
  }

  /// Where the waves of the voice are rounded off, per step.
  late final Float32List _round = Float32List(_on.length);

  /// The [whole] with [drive] dB, ready for the limiter. [fine]: at four times the
  /// rate, so that the bend makes no false tones (a level can be told without).
  /// [voiceDb]: how much louder the voice gets. [parts]: with what is asked of
  /// single parts ([partDb]). [song]: what of it is not a kick, which is as loud
  /// between the kicks as under them then. [into]: where it goes, for one the
  /// caller has at hand; it may be the [whole] itself.
  Float32List of(
    Float32List whole,
    double drive, {
    Float32List? song,
    double voiceDb = 0,
    bool fine = true,
    bool parts = true,
    Float32List? into,
  }) {
    final up = _gain(drive);
    final (:room, :voice, :words, :top) = _share(
      _gain(voiceDb),
      song,
      up,
      parts: parts,
    );
    final gain = song == null ? null : _even(whole, room, up, voice).gain;
    final out = _in(into, whole);
    // One short stretch at a time, with what is next to it: what plays there
    // before the press, the last [_reach] frames before it and all of the next
    // one.
    final early = _early(words);
    final middle = Biquad.bandpass(1100, sr, 0.45);
    final mix = Float32List(2 * (_reach + 2 * _block));
    final next = Float32List.sublistView(mix, 2 * (_reach + _block));
    final blocks = (frames + _block - 1) ~/ _block;
    var ready = -1; // the stretch that is in [next]
    for (var b = 0; b < blocks; b++) {
      final from = b * _block, end = math.min(frames, from + _block);
      final press = _any(_on, from ~/ _step, end ~/ _step + 1);
      if (!press && !_changes(b, gain, early)) continue;
      if (ready != b) {
        // (Nothing was changed right before it.)
        final a = math.max(0, from - _reach);
        mix.setRange(2 * (_reach - from + a), 2 * _reach, out, 2 * a);
        _mixed(whole, song, gain, words, early, middle, b, next);
      } else {
        mix.setRange(0, 2 * _reach, mix, 2 * _block);
      }
      mix.setRange(2 * _reach, 2 * (_reach + _block), next);
      if (b + 1 < blocks) {
        _mixed(whole, song, gain, words, early, middle, b + 1, next);
      }
      ready = b + 1;
      out.setRange(2 * from, 2 * end, mix, 2 * _reach);
      if (press) _press(mix, out, room, from, end, up, fine);
    }
    if (song != null) _addTop(out, song, top);
    _sing(out, voice);
    return out;
  }

  static Float32List _in(Float32List? into, Float32List x) => into == null
      ? Float32List.fromList(x)
      : identical(into, x)
      ? into
      : (into..setAll(0, x));

  static bool _any(Float32List x, int from, int to) {
    for (var k = from; k < math.min(to, x.length); k++) {
      if (x[k] > 0) return true;
    }
    return false;
  }

  /// Whether stretch [b] is another one before the press already.
  bool _changes(int b, Float32List? gain, Uint8List? early) {
    const steps = _block ~/ _step;
    for (
      var k = b * steps;
      k < math.min((b + 1) * steps, _on.length - 1);
      k++
    ) {
      if (gain != null && (gain[k] != 1 || gain[k + 1] != 1)) return true;
      if (early != null && early[k] != 0) return true;
    }
    return false;
  }

  /// Stretch [b] of the [whole] before the press, in [out]: its [song] played with
  /// [gain], and the middle of both down under the [words].
  void _mixed(
    Float32List whole,
    Float32List? song,
    Float32List? gain,
    Float32List words,
    Uint8List? early,
    Biquad middle,
    int b,
    Float32List out,
  ) {
    const steps = _block ~/ _step;
    final start = b * _block, stop = math.min(frames, start + _block);
    out.setRange(0, 2 * (stop - start), whole, 2 * start);
    for (
      var k = b * steps;
      k < math.min((b + 1) * steps, _on.length - 1);
      k++
    ) {
      final from = 2 * (k * _step - start);
      final n = 2 * (math.min(stop, (k + 1) * _step) - k * _step);
      if (n <= 0) break;
      if (gain != null && (gain[k] != 1 || gain[k + 1] != 1)) {
        var g = gain[k] - 1;
        final more = (gain[k + 1] - gain[k]) / _step;
        for (var j = 0; j < n; j += 2, g += more) {
          out[from + j] += g * song![2 * start + from + j];
          out[from + j + 1] += g * song[2 * start + from + j + 1];
        }
      }
      if (early != null && early[k] != 0) {
        _dip(Float32List.sublistView(out, from, from + n), middle, words, k);
      }
    }
  }

  static const _reach = 8, _block = 512;
  static const _room = _block + 2 * _reach + 2;
  final _loud = Float64List(_room), _lim = Float64List(_room);
  final _ons = Float64List(_room);
  final _less = Float32x4List(_room);

  /// The frames [from] to [end], [up] times as loud, bent into [room]. [mix]: how
  /// they play before it, from [_reach] frames before [from] on.
  void _press(
    Float32List mix,
    Float32List out,
    Float32List room,
    int from,
    int end,
    double up,
    bool fine,
  ) {
    const reach = _reach;
    final loud = _loud, lim = _lim, less = _less, ons = _ons;
    final n = end - from + 2 * reach + 2;
    for (var j = 0; j < n; j++) {
      final i = (from - reach + j).clamp(0, frames - 1);
      final k = i ~/ _step, u = i % _step;
      lim[j] = room[k] + (room[k + 1] - room[k]) * u / _step;
      ons[j] = _on[k] + (_on[k + 1] - _on[k]) * u / _step;
    }
    for (var c = 0; c < 2; c++) {
      var peak = 0.0;
      for (var j = 0; j < n; j++) {
        final i = from - reach + j;
        if (i < 0 || i >= frames) {
          loud[j] = 0;
          continue;
        }
        final v = mix[2 * j + c] * master * (1 + ons[j] * (up - 1));
        loud[j] = v;
        final p = v.abs() / lim[j];
        if (p > peak) peak = p;
      }
      // (Between two samples it may be a little higher.)
      final bent = peak > kPressFrom * 0.8;
      if (bent && fine) {
        _over(loud, lim, less, n);
      }
      for (var i = from; i < end; i++) {
        final j = i - from + reach;
        final on = ons[j];
        if (on == 0) continue;
        var d = 0.0;
        if (bent && fine) {
          d = _backAt(less, j, n);
        } else if (bent) {
          d = _bend(loud[j], lim[j]) - loud[j];
        }
        out[2 * i + c] = (loud[j] + on * d) / master;
      }
    }
  }

  /// The steps in which the middle goes down under the [words], and a few before
  /// each of them, where the filter starts; null: none.
  static Uint8List? _early(Float32List words) {
    const early = 12;
    Uint8List? x;
    for (var k = 0; k < words.length; k++) {
      if (words[k] == 0) continue;
      (x ??= Uint8List(
        words.length,
      )).fillRange(math.max(0, k - early), k + 1, 1);
    }
    return x;
  }

  /// Step [k], which is [x], with its [middle] down under the [words].
  static void _dip(Float32List x, Biquad middle, Float32List words, int k) {
    final most = 1 - _gain(-kWordDb);
    final w = words[k], more = most * ((words[k + 1] - w) / _step);
    var by = most * w;
    for (var i = 0; i < x.length; i += 2, by += more) {
      x[i] -= by * middle.run(0, x[i]);
      x[i + 1] -= by * middle.run(1, x[i + 1]);
    }
  }

  void _sing(Float32List out, Float32List level) {
    final v = sung;
    if (v == null) return;
    for (var k = 0; k * _step < frames; k++) {
      _add(v, out, k, level[k], (level[k + 1] - level[k]) / _step);
    }
  }

  void _add(Float32List v, Float32List out, int k, double gain, double more) {
    final from = k * _step, end = math.min(frames, from + _step);
    final on = _on[k], onMore = (_on[k + 1] - on) / _step;
    final most = _round[k];
    for (var i = from; i < end; i++) {
      final j = i - from;
      var x = v[i] * (1 + (on + onMore * j) * (gain + more * j - 1));
      // (The line of the voice has little over 5 kHz: this makes no false
      // tones.)
      if (on > 0) x += on * (_bend(x, most) - x);
      out[2 * i] += x;
      out[2 * i + 1] += x;
    }
  }

  /// The [song] of the [whole] alone, as it is in [of] of that: louder by the
  /// drive and held back as much as all of it is. [into]: where it goes; it may
  /// be the [song] itself.
  Float32List partOf(
    Float32List song,
    Float32List whole,
    double drive, {
    double voiceDb = 0,
    Float32List? into,
  }) {
    final up = _gain(drive);
    final (round, (:room, :voice, :words, :top), (:left, :gain)) = taped(() {
      final shares = _share(_gain(voiceDb), song, up);
      final even = _even(whole, shares.room, up, shares.voice);
      return (Float32List.fromList(_round), shares, even);
    });
    _round.setAll(0, round);
    // (Its top as it is before anything is done to it: [into] may be the song,
    // and the second pass of a [MixTape] has not asked for it yet.)
    _openOf(song);
    final out = _in(into, song);
    if (_early(words) case final early?) {
      final middle = Biquad.bandpass(1100, sr, 0.45);
      for (var k = 0; k + 1 < words.length; k++) {
        if (early[k] == 0) continue;
        final int end = 2 * math.min(frames, (k + 1) * _step);
        if (2 * k * _step >= end) break;
        _dip(
          Float32List.sublistView(out, 2 * k * _step, end),
          middle,
          words,
          k,
        );
      }
    }
    double by(int k) => (1 + _on[k] * (up - 1)) * gain[k] * left[k];
    for (var k = 0; k + 1 < _on.length; k++) {
      if (_on[k] == 0 && _on[k + 1] == 0) continue;
      final from = k * _step, end = math.min(frames, from + _step);
      var g = by(k);
      final more = (by(k + 1) - g) / _step;
      for (var i = from; i < end; i++, g += more) {
        out[2 * i] *= g;
        out[2 * i + 1] *= g;
      }
    }
    _addTop(out, song, top);
    _sing(out, voice);
    if (identical(out, song)) {
      // (It is another sound now.)
      _known = null;
      _shared = null;
    }
    return out;
  }
}
