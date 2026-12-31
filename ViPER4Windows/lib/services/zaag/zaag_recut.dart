// The song as the thinker's plan plays it (see zaag_thinker.dart): its bars
// put one after the other in the plan's order, and what is known about them
// with them, so that everything after it (kicks, fills, melodies, the editor)
// works on it as on any song.
//
// A cut never goes through a word where there is a way round it (see
// [cutBefore]), falls just before the line so the first hit of the next part is
// whole, and what was playing before it echoes on for a moment.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_dj.dart';
import 'zaag_song_map.dart';
import 'zaag_thinker.dart';

/// A stretch of the song's bars `[from, to)`; the cut into it goes [early]
/// quarters of a beat before the line, and what it plays takes [soft] of them to
/// come in, over what played before it.
typedef CutRange = ({int from, int to, int early, int soft});

/// One piece of an edit, by the song's own bars. [role] null: what plays there
/// (kicks or none) is the planner's to say.
typedef CutPiece = ({PieceRole? role, List<CutRange> ranges});

/// How an edit goes through its song. Saved with it as [code], so that it comes
/// out the same when it is made again.
class SongCut {
  final List<CutPiece> pieces;
  const SongCut(this.pieces);

  static const _letters = 'ibudo';

  /// "i2-18 b18-26 d26-42 q2~48-58": the pieces by the first letter of their
  /// role (i intro, b breakdown, u build, d drop, o outro, x the planner's).
  String get code => [
    for (final p in pieces)
      '${p.role == null ? 'x' : _letters[p.role!.index]}'
          '${[for (final r in p.ranges) '${r.early > 0 || r.soft > 0 ? '${r.early}${r.soft > 0 ? '^${r.soft}' : ''}~' : ''}${r.from}-${r.to}'].join('+')}',
  ].join(' ');

  static final _range = RegExp(r'^(?:(\d+)(?:\^(\d+))?~)?(\d+)-(\d+)$');

  /// Reads [code]; null for anything else (and '', the song as it is).
  static SongCut? of(Object? code) {
    if (code is! String || code.isEmpty) return null;
    final out = <CutPiece>[];
    for (final s in code.split(' ')) {
      if (s.length < 4) return null;
      final role = _letters.indexOf(s[0]);
      if (role < 0 && s[0] != 'x') return null;
      final ranges = <CutRange>[];
      for (final part in s.substring(1).split('+')) {
        final m = _range.firstMatch(part);
        if (m == null) return null;
        final from = int.parse(m[3]!), to = int.parse(m[4]!);
        if (to <= from) return null;
        ranges.add((
          from: from,
          to: to,
          early: int.parse(m[1] ?? '0'),
          soft: int.parse(m[2] ?? '0'),
        ));
      }
      out.add((role: role < 0 ? null : PieceRole.values[role], ranges: ranges));
    }
    return SongCut(out);
  }

  /// [plan], made on [straight], in the bars of the song [map] is of. [closer]:
  /// whether it gets a way in, where it starts in the song (see [startAt]).
  factory SongCut.from(
    SongPlan plan,
    StraightSong straight,
    SongMap map, {
    bool closer = false,
  }) {
    final out = <CutPiece>[];
    var last = -1; // the bar after the last one so far
    for (final p in plan.pieces) {
      final ranges = <CutRange>[];
      for (var i = p.from; i < p.to; i++) {
        final b = straight.bars[i];
        if (ranges.isNotEmpty && b == last) {
          final r = ranges.removeLast();
          ranges.add((from: r.from, to: b + 1, early: r.early, soft: r.soft));
        } else {
          final c = last < 0 && closer && b >= 4
              ? startAt(map, b)
              : b == last || last < 0
              ? (early: 0, soft: 0, sung: 0.0)
              : cutBefore(map, last, b, calm: !p.kicks);
          ranges.add((from: b, to: b + 1, early: c.early, soft: c.soft));
        }
        last = b + 1;
      }
      out.add((role: p.role, ranges: ranges));
    }
    return SongCut(out);
  }

  int barsOf(CutPiece p) => p.ranges.fold(0, (s, r) => s + r.to - r.from);
  int get bars => pieces.fold(0, (s, p) => s + barsOf(p));

  /// Whether the song has all of its bars.
  bool fits(int songBars) =>
      bars >= 8 && pieces.every((p) => p.ranges.every((r) => r.to <= songBars));

  /// Kicks or none for every whole 4 bars; null where a piece leaves that open.
  List<bool>? get shape {
    if (pieces.any((p) => p.role == null)) return null;
    final by = [
      for (final p in pieces)
        for (var b = 0; b < barsOf(p); b++) p.role == PieceRole.drop,
    ];
    return [for (var b = 0; b + 4 <= by.length; b += 4) by[b]];
  }

  /// What each bar is.
  List<PieceRole?> get roles => [
    for (final p in pieces)
      for (var b = 0; b < barsOf(p); b++) p.role,
  ];

  /// Whether its parts come in another order than the song's.
  bool get mixed {
    final s = stretches;
    for (var i = 1; i < s.length; i++) {
      // (A part made even plays its last bars twice.)
      if (s[i].from < s[i - 1].to - 4) return true;
    }
    return false;
  }

  /// What it did, for the result.
  String get note {
    final n = pieces.where((p) => p.role == PieceRole.drop).length;
    final drops = n == 1 ? '1 drop' : '$n drops';
    return mixed
        ? 'Song parts: remixed into a new order, $drops'
        : 'Song parts: $drops where the song has them';
  }

  /// Its stretches, those that go on in the song as one.
  List<CutRange> get stretches {
    final out = <CutRange>[];
    for (final p in pieces) {
      for (final r in p.ranges) {
        if (out.isNotEmpty && out.last.to == r.from) {
          final l = out.removeLast();
          out.add((from: l.from, to: r.to, early: l.early, soft: l.soft));
        } else {
          out.add(r);
        }
      }
    }
    return out;
  }
}

/// The bars [code] goes through and what each is there for, as text: the same
/// for two cuts that only differ in how their stretches go over into each
/// other. null: it is no cut.
String? _barsOf(String code) {
  final c = SongCut.of(code);
  if (c == null) return null;
  final roles = c.roles;
  final bars = [
    for (final p in c.pieces)
      for (final r in p.ranges)
        for (var b = r.from; b < r.to; b++) b,
  ];
  return [
    for (final (i, b) in bars.indexed) '$b${roles[i]?.index ?? ''}',
  ].join(' ');
}

/// Whether the cuts [a] and [b] play the same bars in the same order.
bool sameBars(String a, String b) {
  if (a == b) return true;
  if (a.isEmpty || b.isEmpty) return false;
  final x = _barsOf(a);
  return x != null && x == _barsOf(b);
}

/// [cut] with every jump from one stretch into another that has no way over yet
/// put where the thinker would put it (see [cutBefore]), from the [map] of the
/// song. [kicks]: whether bar b of the edit has kicks.
SongCut joinCut(SongCut cut, SongMap map, bool Function(int bar) kicks) {
  final out = <CutPiece>[];
  var last = -1, bar = 0;
  for (final p in cut.pieces) {
    final ranges = <CutRange>[];
    for (final r in p.ranges) {
      if (last < 0 || r.from == last || r.early > 0 || r.soft > 0) {
        ranges.add(r);
      } else {
        final c = cutBefore(map, last, r.from, calm: !kicks(bar));
        ranges.add((from: r.from, to: r.to, early: c.early, soft: c.soft));
      }
      last = r.to;
      bar += r.to - r.from;
    }
    out.add((role: p.role, ranges: ranges));
  }
  return SongCut(out);
}

/// How long before a line a cut goes, seconds: a hit on the line stays whole.
const kCutLead = 0.012;

/// The fade from one stretch into the next.
const _fade = 0.010;

/// [music] (interleaved stereo at [sr]) and its analysis [a] as [cut] plays
/// them. A cut that starts within the song's first 4 bars keeps all that comes
/// before; one that ends where the song does keeps its end, any other fades
/// over a bar.
({Float32List music, Analysis a}) recutSong(
  Float32List music,
  int sr,
  Analysis a,
  SongCut cut,
) {
  final all = cut.stretches;
  final beat = a.beatSec;
  final songEnd = music.length / 2 / sr;
  // Where a beat of the song is; past the last one, at its tempo.
  double at(int i) => i < a.beats.length
      ? a.beats[i]
      : a.beats.last + (i - a.beats.length + 1) * beat;
  double line(int bar) => at(a.downbeatIndex(bar));

  final beats = <double>[];
  final first = all.first;
  final head = first.from < 4
      ? line(first.from)
      : kCutLead + first.early * beat / 4;
  var downbeat = 0;
  if (all.first.from < 4) {
    downbeat = a.downbeatIndex(all.first.from);
    for (var i = 0; i < downbeat; i++) {
      beats.add(at(i));
    }
  }
  // Each stretch: what it plays of the song, and where.
  final plays =
      <({double from, double to, double at, double fade, bool jump})>[];
  var t = head;
  for (var k = 0; k < all.length; k++) {
    final r = all[k], last = k == all.length - 1;
    double lead(CutRange r) => kCutLead + r.early * beat / 4;
    final s0 = line(r.from), s1 = line(r.to);
    final before = k == 0 ? head : lead(r);
    final toEnd = last && r.to >= a.bars;
    final till = toEnd
        ? songEnd
        : last
        ? math.min(songEnd, s1 + 4 * beat)
        : s1 - lead(all[k + 1]);
    plays.add((
      from: s0 - before,
      to: till,
      at: t - before,
      fade: math.max(_fade, r.soft * beat / 4),
      // (A start with no way in begins at once: its hit is on the line.)
      jump: k > 0 || first.from >= 4 && (first.early > 0 || first.soft > 0),
    ));
    for (var i = a.downbeatIndex(r.from); i < a.downbeatIndex(r.to); i++) {
      beats.add(t + at(i) - s0);
    }
    t += s1 - s0;
    if (!last) continue;
    // The beats after the last bar.
    beats.add(t);
    for (var i = a.downbeatIndex(r.to) + 1; at(i) < till; i++) {
      beats.add(t + at(i) - s1);
    }
  }
  final duration = plays.last.at + plays.last.to - plays.last.from;
  final frames = (duration * sr).ceil();
  final out = Float32List(2 * frames);
  final fade = (_fade * sr).round();
  for (final (k, p) in plays.indexed) {
    final src = (p.from * sr).round(), dst = (p.at * sr).round();
    final n = ((p.to - p.from) * sr).round(), end = k == plays.length - 1;
    // (Half of the fade before and after the cut; a soft one is all after it,
    // and what was playing goes on under it.)
    final way = p.fade > _fade ? (p.fade * sr).round() : fade;
    final on = !end && plays[k + 1].fade > _fade
        ? (plays[k + 1].fade * sr).round()
        : fade;
    final i0 = p.jump ? (way > fade ? 0 : -fade ~/ 2) : 0;
    final i1 = end
        ? n
        : on > fade
        ? n + on
        : n + fade - fade ~/ 2;
    final gone = end && p.to < songEnd - 0.01;
    final tail = (4 * beat * sr).round();
    for (var i = i0; i < i1; i++) {
      final s = 2 * (src + i), d = 2 * (dst + i);
      if (s < 0 || s + 1 >= music.length || d < 0 || d + 1 >= out.length) {
        continue;
      }
      var g = 1.0;
      if (p.jump && i < i0 + way) {
        g = math.sin(math.pi / 2 * (i - i0 + 0.5) / way);
        // (A voice comes from far away.)
        if (way > fade) g *= g;
      }
      if (!end && i >= i1 - on) {
        g *= math.cos(math.pi / 2 * (i - (i1 - on) + 0.5) / on);
      }
      if (gone && i > n - tail) {
        final u = (n - i) / tail;
        g *= u * u;
      }
      out[d] += g * music[s];
      out[d + 1] += g * music[s + 1];
    }
  }
  // What was playing before a jump echoes on: its last beat, twice.
  for (var k = 1; k < plays.length; k++) {
    final p = plays[k];
    final to = (p.at * sr).round(), len = (beat * sr).round();
    final from = to - len;
    if (from < 0 || to > frames || p.fade > _fade) continue;
    for (var c = 0; c < 2; c++) {
      final x = Float32List(len);
      for (var i = 0; i < len; i++) {
        x[i] = out[2 * (from + i) + c];
      }
      songBand(x, sr, 350, 5000);
      for (var i = 0; i < 4 * fade && i < len ~/ 2; i++) {
        x[i] *= i / (4 * fade);
        x[len - 1 - i] *= i / (4 * fade);
      }
      var g = 0.32;
      for (var r = 0; r < 2; r++, g *= 0.45) {
        for (var i = 0; i < len; i++) {
          final d = 2 * (to + r * len + i) + c;
          if (d < out.length) out[d] += g * x[i];
        }
      }
    }
  }
  return (
    music: out,
    a: joinAnalysis(
      [for (final r in all) JoinBars(a, r.from, r.to, a.key)],
      lead: a,
      beats: beats,
      duration: duration,
      downbeat: downbeat,
      cut: cut.code,
    ),
  );
}
