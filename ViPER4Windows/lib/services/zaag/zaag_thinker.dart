// The thinker: decides how an edit goes, from the map of the song
// (zaag_song_map.dart): what plays before the first drop, where the drops come
// in, what the breaks are, which part builds into which drop, and how it ends.
//
// It puts whole plans together piece by piece (intro, break, build, drop,
// ending), from the song's own parts and on their own bar lines, and keeps the
// best few hundred at every step. What makes a plan good is written down in
// [_Judge]: a drop is loud, a hook, and the song lifts into it; no kicks over a
// quiet part; a break is sung or calm, and never dead; the song's own build
// leads into its own drop; nobody is cut off while singing.
//
// In the song's order ([SongShape.song]) it may leave a little out; as a remix
// ([SongShape.remix]) it may put parts elsewhere and bring the hook back.
// Every take weighs the parts a little differently, so it comes to another
// plan that is about as good.

import 'dart:math' as math;

import 'zaag_song_map.dart';

/// How an edit goes through its song.
enum SongShape {
  auto(
    'Auto',
    'In the song\'s order, or as a remix when the kicks play a remix.',
  ),
  song(
    'The song\'s order',
    'Drops, builds and breaks where the song has them. Long quiet parts get '
        'shorter.',
  ),
  remix(
    'Remixed',
    'The parts in a new order: a sung break, its build, the biggest hook as '
        'the finale. Another one every time.',
  ),
  classic('Classic', 'As older versions did it: by loudness, every 4 bars.');

  final String label, help;
  const SongShape(this.label, this.help);
  static SongShape named(Object? n) =>
      values.firstWhere((v) => v.name == n, orElse: () => classic);
}

/// What a piece of the plan is.
enum PieceRole { intro, breakdown, build, drop, outro }

/// One piece of a plan: the song's bars `[from, to)`.
class Piece {
  final PieceRole role;
  final int from, to;
  const Piece(this.role, this.from, this.to);
  int get bars => to - from;
  bool get kicks => role == PieceRole.drop;

  @override
  String toString() => '${role.name} $from-$to';
}

/// How long the pieces should be, in 4-bar blocks.
typedef PieceSizes = ({int intro, int drop, int minDrop, int breakLen});

/// A plan of an edit: its pieces, one after the other.
class SongPlan {
  final List<Piece> pieces;

  /// How good it is by the thinker's own measure.
  final double score;
  const SongPlan(this.pieces, [this.score = 0]);

  int get bars => pieces.fold(0, (s, p) => s + p.bars);

  /// Kicks or none for every 4 bars of the edit (the last ones may be fewer).
  List<bool> get blocks => [
    for (final p in pieces)
      for (var b = 0; b < p.bars; b += 4) p.kicks,
  ];

  /// The bars it plays, as few stretches as it can be said in.
  List<(int, int)> get stretches {
    final out = <(int, int)>[];
    for (final p in pieces) {
      if (out.isNotEmpty && out.last.$2 == p.from) {
        out[out.length - 1] = (out.last.$1, p.to);
      } else {
        out.add((p.from, p.to));
      }
    }
    return out;
  }

  /// "i2-18 b18-26 d26-42": to save it.
  String get code => [
    for (final p in pieces) '${_letters[p.role.index]}${p.from}-${p.to}',
  ].join(' ');
  static const _letters = 'ibudo';

  /// Reads [code]; null for one that is none, or not of a song of [bars] bars.
  static SongPlan? of(Object? code, int bars) {
    if (code is! String || code.isEmpty) return null;
    final out = <Piece>[];
    for (final s in code.split(' ')) {
      final m = RegExp(r'^([ibudo])(\d+)-(\d+)$').firstMatch(s);
      if (m == null) return null;
      final from = int.parse(m[2]!), to = int.parse(m[3]!);
      if (to <= from || to > bars) return null;
      out.add(Piece(PieceRole.values[_letters.indexOf(m[1]!)], from, to));
    }
    return SongPlan(out);
  }

  @override
  String toString() => '${score.toStringAsFixed(2)}: ${pieces.join(', ')}';
}

double _noise(int seed, int a, int b, int c) {
  var h = seed ^ (a * 0x9E3779B1) ^ (b * 0x85EBCA77) ^ (c * 0xC2B2AE3D);
  h &= 0xffffffff;
  h = ((h ^ (h >> 15)) * 0x2C1B3C6D) & 0xffffffff;
  h = ((h ^ (h >> 12)) * 0x297A2D39) & 0xffffffff;
  return (h ^ (h >> 15)) / 0x100000000;
}

/// What makes a piece, and a step from one to the next, a good one.
class _Judge {
  final SongMap m;
  final PieceSizes size;
  final double barSec;
  final bool remix;
  final int seed;
  final double loose;

  /// Whether the edit keeps from starting in the middle of a line, and which bar
  /// of the song the first of these is.
  final bool closer;
  final int lead;
  final List<double> _hook, _level, _low, _voice, _drop, _twice;
  final Set<int> starts;

  _Judge(
    this.m,
    this.size,
    this.barSec,
    this.remix,
    this.seed,
    this.loose, {
    this.closer = false,
    this.lead = 0,
  }) : _hook = _sums([for (var b = 0; b < m.bars; b++) m.partAt(b).hook]),
       _level = _sums(m.level),
       _low = _sums(m.low),
       _voice = _sums(m.voice),
       _drop = _sums([
         for (var b = 0; b < m.bars; b++)
           m.partAt(b).role == PartRole.drop ? 1 : 0,
       ]),
       _twice = _sums([
         for (var b = 0; b < m.bars; b++) m.twice.contains(b) ? 1.0 : 0.0,
       ]),
       starts = {for (final p in m.parts) p.from};

  static List<double> _sums(List<double> v) {
    final out = List.filled(v.length + 1, 0.0);
    for (var i = 0; i < v.length; i++) {
      out[i + 1] = out[i] + v[i];
    }
    return out;
  }

  double _of(List<double> s, int from, int to) {
    final a = from.clamp(0, m.bars), b = to.clamp(0, m.bars);
    return b <= a ? 0 : (s[b] - s[a]) / (b - a);
  }

  double level(int from, int to) => _of(_level, from, to);
  double voice(int from, int to) => _of(_voice, from, to);

  /// Whether a line of singing starts on bar [b], or just ahead of it (0..1):
  /// the best place for a drop to come in.
  double lineStarts(int b) {
    double at(int q) => q < 0 || q >= m.sung.length ? 0 : m.sung[q];
    if (m.sung.isEmpty) return 0;
    var best = 0.0;
    for (var q = 16 * b - 4; q <= 16 * b + 2; q++) {
      final before = math.max(at(q - 1), math.max(at(q - 2), at(q - 3)));
      final after = math.min(at(q + 1), math.min(at(q + 2), at(q + 3)));
      best = math.max(best, after - before);
    }
    return best;
  }

  /// How many of the bars are as loud as a drop.
  int _loud(int from, int to) {
    var k = 0;
    for (var b = from; b < to; b++) {
      if (m.level[b] > -3) k++;
    }
    return k;
  }

  double _len(int bars, int want, double cost) {
    final off = (bars - 4 * want) / (4 * want);
    return -cost * (off > 0 ? off : -off);
  }

  /// How good [p] is in its place. [nth]: which drop it is.
  double piece(Piece p, int nth) {
    final f = p.from, t = p.to, lv = level(f, t), vo = voice(f, t);
    final u = loose * (_noise(seed, p.role.index, f, p.bars) - 0.5) * 2;
    // (The first bars of a part, and not somewhere in it.)
    final own = starts.contains(f) ? 1.0 : 0.0;
    // Bars that play twice to make a part even: a line heard again at once.
    final again = p.kicks ? 0.0 : (0.25 + 0.5 * vo) * (_twice[t] - _twice[f]);
    switch (p.role) {
      case PieceRole.drop:
        var worst = 0.0, inside = 0.0;
        for (var b = f; b < t; b += 4) {
          worst = math.min(worst, level(b, math.min(t, b + 4)));
          // A part that starts between two of its lines, or the song falling
          // away in the middle of the drop.
          if (b > f && m.lift[b] < -3) inside += 0.5;
          // (Kicks from before the place where the song itself drops.)
          if (b > f &&
              starts.contains(b) &&
              m.lift[b] >= 1.5 &&
              m.partAt(b - 1).role != PartRole.drop) {
            inside += 0.5 * math.min(5, m.lift[b]);
          }
        }
        for (final s in starts) {
          if (s > f && s < t && (s - f) % 4 != 0) inside += 0.7;
        }
        final low = _of(_low, f, t);
        // (A long one is worth more than a short one, but not twice as much: two
        // drops with a break that is none between them are not better than one.)
        final full = math.sqrt(p.bars / (4 * size.drop)).clamp(0.0, 1.2);
        return full * (1.0 + 0.8 * _of(_hook, f, t)) +
            0.09 * lv +
            0.05 * math.max(-10, low) +
            0.35 * own +
            // (What the song itself drops into.)
            0.35 * _of(_drop, f, t) -
            // (Kicks over a quiet part.)
            0.30 * math.max(0.0, -4.0 - worst) -
            inside +
            _len(p.bars, size.drop, p.bars > 4 * size.drop ? 0.3 : 0.45) -
            (p.bars < 4 * size.minDrop ? 0.35 : 0) +
            u;
      case PieceRole.breakdown:
        final calm = ((-lv - 1.5) / 6).clamp(0.0, 1.0);
        return 0.35 +
            0.55 * vo +
            0.45 * calm +
            0.15 * own -
            // (Dead air; the loudest part of the song without its kicks.)
            0.09 * math.max(0.0, -15 - lv) -
            1.1 * ((lv + 3.5) / 3).clamp(0.0, 1.0) -
            // (The song in full swing: that is what the kicks are for.)
            0.16 * _loud(f, t) +
            _len(p.bars, size.breakLen, 0.5) -
            again +
            u;
      case PieceRole.build:
        final up = level(t - 2, t) - level(f, f + 2);
        return 0.15 +
            0.04 * up.clamp(-4.0, 8.0) -
            0.06 * math.max(0.0, -18 - lv) -
            (lv > -1 ? 0.2 : 0) -
            again +
            0.6 * u;
      case PieceRole.intro:
        return 0.35 +
            0.35 * vo +
            0.04 * (-lv).clamp(0.0, 8.0) +
            // (With a way in anywhere, a remix need not begin as the song does.)
            (f < 8
                ? (!remix
                      ? 0.6
                      : closer
                      ? 0.3
                      : 0.8)
                : 0) +
            0.2 * own -
            // (The song in full swing: an intro starts smaller than its drop.)
            0.08 * _loud(f, t) -
            0.05 * math.max(0.0, -20 - lv) +
            _len(p.bars, size.intro, 0.55) -
            again -
            // (From the first four bars on it plays all that comes before.)
            (closer && f + lead >= 4 ? 2.5 * startAt(m, f).sung : 0) +
            0.6 * u;
      case PieceRole.outro:
        return 0.2 +
            (t == m.bars ? 0.6 : 0) +
            0.03 * (-lv).clamp(0.0, 10.0) -
            0.5 * math.max(0, p.bars * barSec - 14) / 14 -
            // (The song up again, and no kicks.)
            0.12 * _loud(f, t);
    }
  }

  /// [plan] with a short break of four bars in every drop of 24 bars and more:
  /// the kicks stop where a line of singing starts or the song itself lets go,
  /// and come back with it. The song plays on as it is.
  List<Piece> breathe(List<Piece> plan) {
    const most = 24, first = 12, rest = 4, last = 8;
    final out = <Piece>[];
    for (final p in plan) {
      if (!p.kicks || p.bars < most) {
        out.add(p);
        continue;
      }
      int? at;
      var best = -9.0;
      for (var b = p.from + first; b + rest + last <= p.to; b += 4) {
        final e = b + rest, lv = level(b, e);
        final off = ((b - p.from) / p.bars - 0.5).abs();
        final s =
            voice(b, e) +
            0.5 * lineStarts(b) +
            0.07 * (-lv).clamp(0.0, 8.0) -
            0.15 * math.max(0.0, -14 - lv) +
            0.08 * m.lift[e].clamp(-2.0, 5.0) -
            (starts.contains(b) && m.lift[b] >= 1.5 ? 0.6 : 0) +
            ((b - p.from) % 8 == 0 ? 0.2 : 0) -
            0.5 * off +
            0.3 * _noise(seed, 17, b, p.bars);
        if (s > best) {
          best = s;
          at = b;
        }
      }
      if (at == null) {
        out.add(p);
        continue;
      }
      out
        ..add(Piece(PieceRole.drop, p.from, at))
        ..add(Piece(PieceRole.breakdown, at, at + rest))
        ..add(Piece(PieceRole.drop, at + rest, p.to));
    }
    return out;
  }

  /// How good it is to go from [p] to [q].
  double step(Piece p, Piece q) {
    var s = 0.0;
    final on = p.to == q.from;
    if (on) {
      s += 0.35;
    } else {
      final gone = q.from - p.to;
      s -= remix ? 0.15 : 0.45;
      s -= gone < 0 ? (remix ? 0.3 : 9) : (remix ? 0 : 0.012 * gone);
      final calm = !q.kicks;
      s -= (calm ? 1.2 : 0.8) * cutBefore(m, p.to, q.from, calm: calm).sung;
      // Out of one quiet part into another from elsewhere: nothing carries over
      // it, and the build is not the one of its break.
      if (calm && !p.kicks) s -= 0.8;
    }
    final before = level(p.to - 2, p.to), after = level(q.from, q.from + 4);
    if (q.role == PieceRole.drop) {
      final c = after - before;
      s += 0.09 * c.clamp(-3.0, 8.0);
      s += 0.15 * lineStarts(q.from);
      if (on && m.lift[q.from] >= 1.5) s += 0.45;
      // (The song's own lift is a bar or two away: the drop would come in
      // beside it.)
      for (var d = 1; d <= 3; d++) {
        for (final b in [q.from - d, q.from + d]) {
          if (b > 0 && b < m.bars && starts.contains(b) && m.lift[b] >= 1.5) {
            s -= 0.5;
          }
        }
      }
    } else if (p.role == PieceRole.drop) {
      s += 0.05 * (before - after).clamp(0.0, 7.0);
      if (on && m.lift[q.from] <= -2) s += 0.25;
    }
    return s;
  }
}

/// The bar the song's ending starts on: from here on it only goes down, or runs
/// out. Its last two bars belong to it in any case.
int endingOf(SongMap m) {
  final n = m.bars;
  var b = n;
  // (The last ones that are well under the song.)
  while (b > 0 && b > n - 24 && m.level[b - 1] < -4) {
    b--;
  }
  return math.min(b, n - 2);
}

class _Way {
  final _Way? back;
  final Piece last;
  final double score;
  final int drops, bars, offBars;

  /// The kinds of music its drops played (a bit each, see [SongPart.kind]).
  final int kinds;

  /// The drop so far with the most hook, and the last one's.
  final double topHook, lastHook;

  /// Whether it went back in the song somewhere: a remix, not the song with
  /// kicks.
  final bool turned;
  const _Way(
    this.back,
    this.last,
    this.score,
    this.drops,
    this.bars,
    this.offBars,
    this.topHook,
    this.lastHook,
    this.kinds,
    this.turned,
  );

  List<Piece> get pieces {
    final out = <Piece>[];
    for (_Way? w = this; w != null; w = w.back) {
      out.add(w.last);
    }
    return out.reversed.toList();
  }

  /// How many of the bars of [p] have played before.
  int again(Piece p) {
    var n = 0;
    for (_Way? w = this; w != null; w = w.back) {
      n += math.max(
        0,
        math.min(p.to, w.last.to) - math.max(p.from, w.last.from),
      );
    }
    return n;
  }
}

/// The styles whose long drops stop for a short break.
const kShortBreakStyles = {'Uptempo', 'Raw uptempo'};

/// The best plans for the song [m], the best first (none: a song too short to
/// plan, or one the map found no parts of). [barSec]: a bar of the edit in
/// seconds; [seed]: the take's; [loose]: how much a take may weigh the parts
/// another way (0: not).
/// [closer]: not to start in the middle of a sung line; [lead]: how many bars the
/// song has before the first of [m] (see StraightSong).
/// [breathers]: long drops stop for four bars on their way.
List<SongPlan> thinkPlans(
  SongMap m, {
  required PieceSizes size,
  required double barSec,
  required bool remix,
  int seed = 0,
  double loose = 0,
  int most = 6,
  bool closer = false,
  int lead = 0,
  bool breathers = false,
}) {
  final n = m.bars;
  if (n < 24) return const [];
  final j = _Judge(
    m,
    size,
    barSec,
    remix,
    seed,
    loose,
    closer: closer,
    lead: lead,
  );
  // The lines a piece may start on: every 4 bars from the start of each part.
  final lines = <int>{};
  for (final p in m.parts) {
    for (var b = p.from; b < p.to; b += 4) {
      if (b + 4 <= n) lines.add(b);
    }
  }
  final at = lines.toList()..sort();
  final maxDrop = math.max(4 * (size.drop + 2), 32);
  final byRole = <PieceRole, List<Piece>>{
    PieceRole.intro: [
      for (final f in at)
        if (f < 8 || remix)
          for (final l in const [4, 8, 12, 16, 24])
            if (f + l <= n && l <= 4 * size.intro + 8)
              Piece(PieceRole.intro, f, f + l),
    ],
    PieceRole.breakdown: [
      for (final f in at)
        for (final l in const [4, 8, 12, 16, 20, 24])
          if (f + l <= n && l <= 4 * size.breakLen + 8)
            Piece(PieceRole.breakdown, f, f + l),
    ],
    PieceRole.build: [
      for (final f in at)
        for (final l in const [4, 8])
          if (f + l < n) Piece(PieceRole.build, f, f + l),
    ],
    PieceRole.drop: [
      for (final f in at)
        for (var l = 8; l <= maxDrop; l += l < 16 ? 4 : 8)
          if (f + l <= n) Piece(PieceRole.drop, f, f + l),
    ],
    PieceRole.outro: [
      for (var b = math.max(0, n - 20); b < n; b++)
        if (at.contains(b) || j.starts.contains(b))
          Piece(PieceRole.outro, b, n),
    ],
  };
  // The song's way out is its ending, and nothing else.
  final out = endingOf(m);
  for (final r in const [
    PieceRole.intro,
    PieceRole.breakdown,
    PieceRole.build,
  ]) {
    byRole[r]!.removeWhere((p) => p.to > out);
  }
  // Nobody starts in the middle of a line, where there is any other way.
  if (closer) {
    bool clean(Piece p) => p.from + lead < 4 || startAt(m, p.from).sung <= 0.35;
    final intros = byRole[PieceRole.intro]!;
    if (intros.any(clean)) intros.removeWhere((p) => !clean(p));
  }
  // (A drop on a part that is far too quiet is none.)
  byRole[PieceRole.drop]!.removeWhere((p) => j.piece(p, 1) < 0.2);
  final byFrom = <PieceRole, Map<int, List<Piece>>>{
    for (final e in byRole.entries)
      e.key: () {
        final o = <int, List<Piece>>{};
        for (final p in e.value) {
          (o[p.from] ??= []).add(p);
        }
        return o;
      }(),
  };
  final songSec = n * barSec;
  final want = remix ? (0.85 * songSec).clamp(100.0, 210.0) : songSec;
  const next = {
    PieceRole.intro: [PieceRole.build, PieceRole.drop],
    PieceRole.breakdown: [PieceRole.build, PieceRole.drop],
    PieceRole.build: [PieceRole.drop],
    PieceRole.drop: [PieceRole.breakdown, PieceRole.outro],
    PieceRole.outro: <PieceRole>[],
  };
  final values = <int, double>{};
  double valueOf(Piece p, int nth) =>
      values[(p.role.index * 2 + (nth == 0 ? 0 : 1)) * 1000000 +
          p.from * 1000 +
          p.bars] ??= j.piece(
        p,
        nth,
      );
  final steps = <int, double>{};
  double stepOf(Piece p, Piece q) =>
      steps[((p.role.index * 5 + q.role.index) * 1000 + p.to) * 100000 +
          q.from * 8 +
          p.role.index] ??= j.step(
        p,
        q,
      );
  double hookOf(Piece p) =>
      j._of(j._hook, p.from, p.to) + 0.02 * j.level(p.from, p.to);

  double end(_Way w) {
    var s = w.score;
    final sec = w.bars * barSec;
    s -= (remix ? 1.1 : 1.3) * (sec - want).abs() / 45;
    // The last drop is the biggest.
    s += w.drops >= 2 ? 0.5 * (w.lastHook >= w.topHook - 0.02 ? 1 : 0) : -0.8;
    // (The song as it goes, with kicks on it, is no remix.)
    if (remix && !w.turned) s -= 1.2;
    // Not too long without kicks, all in all.
    s -= 2.5 * math.max(0.0, w.offBars / w.bars - 0.48);
    if (w.last.role == PieceRole.drop && w.last.to < n - 4) {
      s -= remix ? 0.25 : 0.6;
    }
    return s;
  }

  var beam = <_Way>[
    for (final p in byRole[PieceRole.intro]!)
      _Way(
        null,
        p,
        valueOf(p, 0) - (remix ? 0 : 0.03 * p.from),
        0,
        p.bars,
        p.bars,
        -9,
        -9,
        0,
        false,
      ),
  ];
  final done = <(double, _Way)>[];
  // A break or build that goes on in the song is worth trying before all of the
  // others: where a drop can start from.
  for (var depth = 0; depth < 18 && beam.isNotEmpty; depth++) {
    final grown = <_Way>[];
    for (final w in beam) {
      final p = w.last;
      if (w.drops > 0 && p.role == PieceRole.drop ||
          p.role == PieceRole.outro) {
        done.add((end(w), w));
      }
      for (final r in next[p.role]!) {
        void add(Piece q) {
          final bars = w.bars + q.bars;
          if (bars * barSec > want * 1.2 + 20) return;
          final again = w.again(q) / q.bars;
          if (again > 0 && !remix) return;
          // Which drops may come back: the hook, once.
          if (again > 0 &&
              q.role != PieceRole.drop &&
              q.role != PieceRole.build) {
            return;
          }
          var s = w.score + valueOf(q, w.drops) + stepOf(p, q);
          s -= (q.role == PieceRole.drop ? 1.2 : 0.35) * again;
          // The build and what is before it are one break: not too long.
          if (q.role == PieceRole.build) {
            final sec = (p.bars + q.bars) * barSec;
            final most = 4 * math.max(2, size.breakLen) * barSec;
            if (sec > most) s -= 0.5 * (sec - most) / 10;
          }
          // The first drop doesn't keep anyone waiting.
          if (q.role == PieceRole.drop && w.drops == 0) {
            final sec = w.bars * barSec;
            s -= (remix ? 0.5 : 0.35) * math.max(0.0, sec - 26) / 10;
            s -= 0.5 * math.max(0.0, 14 - sec) / 7;
          }
          // Another drop than the ones before.
          final kind = q.role == PieceRole.drop
              ? 1 << (m.partAt(q.from).kind % 30)
              : 0;
          if (kind != 0 && w.kinds != 0 && w.kinds & kind == 0) s += 0.25;
          final hook = q.role == PieceRole.drop ? hookOf(q) : w.lastHook;
          grown.add(
            _Way(
              w,
              q,
              s,
              w.drops + (q.role == PieceRole.drop ? 1 : 0),
              bars,
              w.offBars + (q.role == PieceRole.drop ? 0 : q.bars),
              math.max(w.topHook, hook),
              hook,
              w.kinds | kind,
              w.turned || q.from < p.to,
            ),
          );
        }

        if (p.role == PieceRole.build) {
          // A build leads into the drop that follows it in the song.
          (byFrom[r]![p.to] ?? const []).forEach(add);
        } else {
          for (final q in byRole[r]!) {
            if (!remix && (q.from < p.to || q.from > p.to + 40)) continue;
            add(q);
          }
        }
      }
    }
    // The best of them, not too many that are about the same.
    double promise(_Way w) => w.score - 0.9 * w.bars * barSec / 45;
    final ranked = [for (final w in grown) (promise(w), w)]
      ..sort((x, y) => y.$1.compareTo(x.$1));
    final seen = <int, int>{};
    beam = [];
    for (final (_, w) in ranked) {
      final k = w.last.role.index * 100000 + w.last.to * 100 + w.drops;
      final c = seen[k] ?? 0;
      if (c >= 6) continue;
      seen[k] = c + 1;
      beam.add(w);
      if (beam.length >= 420) break;
    }
  }
  done.sort((x, y) => y.$1.compareTo(x.$1));
  final best = <SongPlan>[];
  for (final (s, w) in done) {
    final plan = SongPlan(breathers ? j.breathe(w.pieces) : w.pieces, s);
    final drops = {
      for (final p in plan.pieces)
        if (p.kicks) p.from,
    };
    // (Only plans that differ in where a drop comes from.)
    if (best.any(
      (o) =>
          o.pieces.where((p) => p.kicks).length == drops.length &&
          o.pieces.every((p) => !p.kicks || drops.contains(p.from)),
    )) {
      continue;
    }
    best.add(plan);
    if (best.length >= most) break;
  }
  return best;
}
