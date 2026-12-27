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

  double _at(int i) {
    final k = i ~/ _step;
    return _on[k] + (_on[k + 1] - _on[k]) * (i % _step) / _step;
  }

  /// All of that with the voice [gain] louder.
  /// [song]: what plays [up] times as loud in between (null: nothing).
  _Shares _share(
    double gain,
    Float32List? song,
    double up, {
    bool parts = true,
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
    final v = sung;
    final loud = Float32List(_on.length);
    if (v == null) return loud;
    final peak = Float32List(loud.length);
    for (var i = 0; i < frames; i++) {
      final k = i ~/ _step;
      peak[k] = math.max(peak[k], v[i].abs());
    }
    _around(peak, loud);
    for (var k = 0; k < loud.length; k++) {
      loud[k] *= gain * master / ceiling;
    }
    return loud;
  }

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

  /// [song] as it plays on top of the press, [top] times as loud as before it.
  Float32List _onTop(Float32List song, Float32List top) {
    final band = _openOf(song).band;
    final n = _on.length;
    final level = Float32List(n);
    for (var k = 0; k < n; k++) {
      if (top[k] == 0) continue;
      level[k] =
          _on[k] * _calm[k] * top[k] * (1 - _quietAt(quiet, k * _step / sr));
    }
    final out = Float32List(2 * frames);
    final most = ceiling / master * kSongMost;
    for (var k = 0; k + 1 < n; k++) {
      var g = level[k];
      final more = (level[k + 1] - g) / _step;
      if (g == 0 && more == 0) continue;
      final end = math.min(frames, (k + 1) * _step);
      for (var i = k * _step; i < end; i++, g += more) {
        out[2 * i] = _bend(band[2 * i] * g, most);
        out[2 * i + 1] = _bend(band[2 * i + 1] * g, most);
      }
    }
    return out;
  }

  (Float32List, ({Float32List band, Float32List loud}))? _known;

  /// [song] without its low end, and how loud it is per step. (The same song is
  /// asked for again and again.)
  ({Float32List band, Float32List loud}) _openOf(Float32List song) {
    if (_known case (final of, final known) when identical(of, song)) {
      return known;
    }
    final band = _open(song);
    final peak = Float32List(_on.length), loud = Float32List(_on.length);
    for (var i = 0; i < 2 * frames; i++) {
      final k = i ~/ (2 * _step);
      peak[k] = math.max(peak[k], band[i].abs());
    }
    _around(peak, loud);
    final made = (band: band, loud: loud);
    _known = (song, made);
    return made;
  }

  /// [song] without its low end in the drops, a little before them on.
  Float32List _open(Float32List song) {
    final out = Float32List(2 * frames);
    for (final d in drops) {
      final from = ((d.start - 0.05) * sr).round().clamp(0, frames);
      final to = ((d.gone + 0.02) * sr).round().clamp(0, frames);
      out.setRange(2 * from, 2 * to, song, 2 * from);
      // (There and back: in step with the song under the press, or the two would
      // take from each other.)
      for (final back in const [false, true]) {
        final cut = [
          Biquad.highpass(kSongLowHz, sr),
          Biquad.lowpass(kSongHighHz, sr),
        ];
        for (var j = from; j < to; j++) {
          final i = back ? from + to - 1 - j : j;
          for (var c = 0; c < 2; c++) {
            var x = out[2 * i + c];
            for (final f in cut) {
              x = f.run(c, x);
            }
            out[2 * i + c] = x;
          }
        }
      }
    }
    return out;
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

  /// [whole] with its [song] played with [gain].
  Float32List _with(Float32List whole, Float32List song, Float32List gain) {
    final out = Float32List.fromList(whole);
    for (var k = 0; k + 1 < gain.length; k++) {
      if (gain[k] == 1 && gain[k + 1] == 1) continue;
      final from = k * _step, end = math.min(frames, from + _step);
      var g = gain[k] - 1;
      final more = (gain[k + 1] - gain[k]) / _step;
      for (var i = from; i < end; i++, g += more) {
        out[2 * i] += g * song[2 * i];
        out[2 * i + 1] += g * song[2 * i + 1];
      }
    }
    return out;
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
    final over = _onTop(song, top);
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
            final want = level(
              at(math.max(d.start, d.end - kLandFrom * beat)),
              at(d.end),
              (i, c) => pressed[2 * i + c] * master,
            );
            // (Past its knock.)
            final a = at(d.end + 0.01), b = at(d.end + kLandOver * beat);
            var lo = -kLandMaxDb, hi = kLandMaxDb;
            for (var round = 0; round < 9; round++) {
              final g = _gain(0.5 * (lo + hi));
              final now = level(a, b, (i, c) {
                final k = i ~/ _step, own = song[2 * i + c];
                final v = own * gain[k] + (whole[2 * i + c] - own) * g;
                final on = _on[k];
                return _bend(v * master * (1 + on * (up - 1)), room[k]) +
                    over[2 * i + c] * master +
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
  /// between the kicks as under them then.
  Float32List of(
    Float32List whole,
    double drive, {
    Float32List? song,
    double voiceDb = 0,
    bool fine = true,
    bool parts = true,
  }) {
    final up = _gain(drive);
    final (:room, :voice, :words, :top) = _share(
      _gain(voiceDb),
      song,
      up,
      parts: parts,
    );
    final mix = _under(
      song == null
          ? whole
          : _with(whole, song, _even(whole, room, up, voice).gain),
      words,
    );
    final out = Float32List.fromList(mix);
    // One short stretch at a time.
    for (var from = 0; from < frames; from += _block) {
      final end = math.min(frames, from + _block);
      var any = false;
      for (var k = from ~/ _step; k <= end ~/ _step && !any; k++) {
        any = _on[k] > 0;
      }
      if (any) _press(mix, out, room, from, end, up, fine);
    }
    if (song != null) _plus(out, _onTop(song, top));
    _sing(out, voice);
    return out;
  }

  static void _plus(Float32List x, Float32List more) {
    for (var i = 0; i < x.length; i++) {
      x[i] += more[i];
    }
  }

  static const _reach = 8, _block = 512;
  static const _room = _block + 2 * _reach + 2;
  final _loud = Float64List(_room), _lim = Float64List(_room);
  final _less = Float32x4List(_room);

  /// The frames [from] to [end] of [mix], [up] times as loud, bent into [room].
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
    final loud = _loud, lim = _lim, less = _less;
    final n = end - from + 2 * reach + 2;
    for (var j = 0; j < n; j++) {
      final i = (from - reach + j).clamp(0, frames - 1);
      final k = i ~/ _step;
      lim[j] = room[k] + (room[k + 1] - room[k]) * (i % _step) / _step;
    }
    for (var c = 0; c < 2; c++) {
      var peak = 0.0;
      for (var j = 0; j < n; j++) {
        final i = from - reach + j;
        if (i < 0 || i >= frames) {
          loud[j] = 0;
          continue;
        }
        final on = _at(i);
        final v = mix[2 * i + c] * master * (1 + on * (up - 1));
        loud[j] = v;
        peak = math.max(peak, v.abs() / lim[j]);
      }
      // (Between two samples it may be a little higher.)
      final bent = peak > kPressFrom * 0.8;
      if (bent && fine) {
        _over(loud, lim, less, n);
      }
      for (var i = from; i < end; i++) {
        final j = i - from + reach;
        final on = _at(i);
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

  /// [x] with its middle down under the [words].
  Float32List _under(Float32List x, Float32List words) {
    if (words.every((w) => w == 0)) return x;
    final out = Float32List.fromList(x);
    final middle = Biquad.bandpass(1100, sr, 0.45);
    final most = 1 - _gain(-kWordDb);
    // (The filter starts a few steps before a word.)
    const early = 12;
    var next = 0;
    for (var k = 0; k + 1 < words.length; k++) {
      next = math.max(next, k);
      while (next < words.length && words[next] == 0) {
        next++;
      }
      if (next >= words.length) break;
      if (next - k > early) continue;
      final w = words[k], more = (words[k + 1] - w) / _step;
      _dip(out, x, middle, k * _step, most * w, most * more);
    }
    return out;
  }

  void _dip(
    Float32List out,
    Float32List x,
    Biquad middle,
    int from,
    double by,
    double more,
  ) {
    final end = math.min(frames, from + _step);
    for (var i = from; i < end; i++, by += more) {
      out[2 * i] -= by * middle.run(0, x[2 * i]);
      out[2 * i + 1] -= by * middle.run(1, x[2 * i + 1]);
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
  /// drive and held back as much as all of it is.
  Float32List partOf(
    Float32List song,
    Float32List whole,
    double drive, {
    double voiceDb = 0,
  }) {
    final up = _gain(drive);
    final (:room, :voice, :words, :top) = _share(_gain(voiceDb), song, up);
    final (:left, :gain) = _even(whole, room, up, voice);
    final out = Float32List.fromList(_under(song, words));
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
    _plus(out, _onTop(song, top));
    _sing(out, voice);
    return out;
  }
}
