// The extra gallops and rows, on plans made by hand: how often they come, that
// they keep out of where they have no business, and that nothing else changes.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_extra_moves.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

/// Seconds per kick beat, at two kick beats per beat of the song.
double _beat = 60 / 170;
const _k = 2.0;

/// The banks of these plans: every tone of every kick of the app.
final _pool = [
  for (final b in baseKicks)
    for (var t = 0; t < b.tones; t++) b.base.withTone(t),
];
int? _bankOf(KickBase b) => _pool.contains(b) ? _pool.indexOf(b) : null;

/// A plan: drops of [bars] kick bars, eight bars of nothing between them. Each
/// bar: a kick, then one held for three beats.
class _Plan {
  final List<ExtraPart> parts = [];
  final List<KickHit> hits = [];
  final KickBase base;

  /// Where the drops start and end, kick beats.
  final List<(double, double)> spans = [];

  _Plan(
    this.base,
    List<int> bars, {
    bool holdsKick = true,
    bool sustain = false,
    int? intro,
  }) {
    var at = 0.0;
    for (final (i, n) in bars.indexed) {
      final beats = 4.0 * n;
      parts.add(
        ExtraPart(
          index: i,
          drop: i == intro ? null : i,
          style: base.style,
          from: at / _k,
          beats: beats,
          perBeat: _k,
          holdsKick: holdsKick,
        ),
      );
      spans.add((at, at + beats));
      for (var b = 0; b < n; b++) {
        final t = (at + 4 * b) * _beat;
        hits.add(KickHit(t, 1, 0, 0.7, bank: _bankOf(base)!, step: b % 3));
        final hold = KickHold(3 / _k, k: _k, beatSec: _beat * _k, own: true);
        hits.add(
          KickHit(
            t + _beat,
            0.9,
            0,
            0.7,
            bank: _bankOf(base)!,
            step: b % 3,
            hold: sustain ? null : hold,
            sustain: sustain,
            gate: sustain ? 3 * _beat : 0,
          ),
        );
      }
      at += beats + 32;
    }
  }

  List<KickHit> lay(
    ExtraMoves what, {
    int seed = 0,
    List<Section> keepOut = const [],
  }) => layExtraMoves(
    hits,
    what: what,
    parts: parts,
    baseOf: (b) => b < _pool.length ? _pool[b] : null,
    bankOf: _bankOf,
    beatTime: (p) => p * _k * _beat,
    keepOut: keepOut,
    seed: seed,
  );
}

const _drive = KickBase('Terror', 'terror_drive');
const _often = ExtraMoves(amount: ExtraGallops.often);
const _gallops = ExtraMoves(amount: ExtraGallops.often, row: false);
const _rows = ExtraMoves(amount: ExtraGallops.often, favourite: false);

/// Which blocks of eight bars gallop, kick beats of their start.
Set<int> _blocks(Iterable<KickHit> hits) => {
  for (final h in hits)
    if (h.move?.gallops ?? false) (h.t / _beat + 0.01) ~/ 32 * 32,
};

/// The bars (their first kick beat) that end in a row.
Set<int> _rowBars(_Plan p, List<KickHit> hits) => {
  for (final h in hits)
    if (!p.hits.contains(h)) (h.t / _beat + 0.01) ~/ 4 * 4,
};

void main() {
  setUp(() => _beat = 60 / 170);

  test('gallops come as often as they are to, over 200 seeds', () {
    final p = _Plan(_drive, [32, 32, 16]);
    for (final (amount, share) in [
      (ExtraGallops.some, 0.25),
      (ExtraGallops.often, 0.5),
    ]) {
      var got = 0;
      for (var s = 0; s < 200; s++) {
        final hits = p.lay(ExtraMoves(amount: amount, row: false), seed: s);
        expect(hits, hasLength(p.hits.length));
        final on = _blocks(hits);
        got += on.length;
        expect(on, isNotEmpty);
        expect(on, isNot(contains(0)), reason: 'the first eight bars');
        for (final b in on) {
          expect(on, isNot(contains(b + 32)), reason: 'two in a row');
        }
        for (final (i, h) in hits.indexed) {
          // Whole blocks, held ones only, and nothing else about a hit.
          final held = h.hold != null;
          expect(
            h.move != null,
            held && on.contains((h.t / _beat + 0.01) ~/ 32 * 32),
          );
          if (h.move == null) {
            expect(h, same(p.hits[i]));
          } else {
            expect(h.move, kFavouriteMove);
            expect(
              (h.t, h.gain, h.bank, h.step),
              (p.hits[i].t, p.hits[i].gain, p.hits[i].bank, p.hits[i].step),
            );
          }
        }
      }
      // (Ten blocks, nine of them may.)
      expect(got / 200 / 9, closeTo(share, 0.06), reason: '$amount');
    }
  });

  test('rows come at the end of eight bars and land on the next one', () {
    final p = _Plan(_drive, [32, 32]);
    var got = 0, long = 0;
    for (var s = 0; s < 200; s++) {
      final hits = p.lay(_rows, seed: s);
      expect(hits.any((h) => h.move?.gallops ?? false), isFalse);
      for (var i = 1; i < hits.length; i++) {
        expect(hits[i].t - hits[i - 1].t, greaterThan(0.05));
      }
      final bars = _rowBars(p, hits);
      got += bars.length;
      for (final bar in bars) {
        final start = bar < 160 ? bar : bar - 160;
        expect(start % 32, 28);
        expect(start, isNot(124), reason: 'the last bar of a drop');
        final land = (bar + 4) * _beat;
        expect(hits.where((h) => (h.t - land).abs() < 1e-6), hasLength(1));
        final row = [
          for (final h in hits)
            if (!p.hits.contains(h) &&
                h.t > bar * _beat - 0.01 &&
                h.t < land - 0.01)
              h,
        ];
        final at = [for (final h in row) h.t / _beat - bar];
        if (row.length == 7) {
          expect(at.first, closeTo(2.5, 1e-6));
          expect(at[4], closeTo(3.5, 1e-6));
          expect(at.last, closeTo(4 - 1 / 6, 1e-6));
          expect(row.first.gain, closeTo(0.85, 1e-9));
        } else {
          long++;
          expect(row, hasLength(16));
          expect(start % 64, 60, reason: 'a line of sixteen bars');
          expect(at.first, closeTo(0, 1e-6));
          expect(at.last, closeTo(3.5, 1e-6));
        }
        for (final h in row) {
          expect(
            h.step,
            p.hits[(p.hits.indexWhere((x) => x.t > h.t)) - 1].step,
          );
          expect((h.rise, h.hold, h.sustain), (0, null, false));
          expect(h.gate, greaterThan(0.03));
        }
      }
    }
    // (Three lines in each drop.)
    expect(got / 200 / 6, closeTo(0.5, 0.06));
    expect(long / 200 / 2, closeTo(0.5 / 3, 0.06));
  });

  test('a figure keeps its hits, but its long kick may gallop', () {
    final p = _Plan(_drive, [32]);
    final all = [Section(0, 128 * _beat)];
    List<KickHit> lay({
      List<Section> no = const [],
      List<Section> rows = const [],
    }) => layExtraMoves(
      p.hits,
      what: _often,
      parts: p.parts,
      baseOf: (b) => _pool[b],
      bankOf: _bankOf,
      beatTime: (x) => x * _k * _beat,
      keepOut: no,
      noRows: rows,
    );
    expect(lay(no: all), same(p.hits));
    final hits = lay(rows: all);
    expect(
      _rowBars(p, [
        for (final h in hits)
          if (h.move == null) h,
      ]),
      isEmpty,
    );
    expect(_blocks(hits), isNotEmpty);
  });

  test('the same seed gives the same, and off gives the hits back', () {
    final p = _Plan(_drive, [32, 32]);
    List<String> of(List<KickHit> l) => [
      for (final h in l) '${h.t} ${h.gain} ${h.bank} ${h.move?.key}',
    ];
    final a = of(p.lay(_often, seed: 7));
    expect(of(p.lay(_often, seed: 7)), a);
    expect(of(p.lay(_often, seed: 8)), isNot(a));
    expect(p.lay(const ExtraMoves()), same(p.hits));
    expect(
      p.lay(
        const ExtraMoves(
          amount: ExtraGallops.often,
          favourite: false,
          row: false,
        ),
      ),
      same(p.hits),
    );
  });

  test('another drop leaves the dice of the others alone', () {
    final a = _Plan(_drive, [32]).lay(_rows, seed: 3);
    final b = _Plan(_drive, [32, 16]).lay(_rows, seed: 3);
    expect([for (final h in b.take(a.length)) h.t], [for (final h in a) h.t]);
  });

  test('stops, pauses and kicks of the user are left alone', () {
    final p = _Plan(_drive, [32, 32]);
    // Every other line of eight bars, and one bar in the middle of each drop.
    final out = [
      for (final (from, _) in p.spans) ...[
        Section((from + 30) * _beat, (from + 32) * _beat),
        Section((from + 44) * _beat, (from + 48) * _beat),
        Section((from + 95.9) * _beat, (from + 96) * _beat),
      ],
    ];
    for (var s = 0; s < 200; s++) {
      final hits = p.lay(_often, seed: s, keepOut: out);
      for (final h in hits) {
        final was = p.hits.contains(h);
        if (was) continue;
        expect(
          out.any((k) => h.t > k.start - 0.01 && h.t < k.end - 0.01),
          isFalse,
        );
      }
      // Nothing that was there is gone from them either.
      for (final h in p.hits) {
        if (!out.any((k) => h.t > k.start - 0.01 && h.t < k.end - 0.01)) {
          continue;
        }
        expect(hits.any((x) => identical(x, h)), isTrue);
      }
    }
  });

  test('an intro, a silence and short kicks get nothing', () {
    final p = _Plan(_drive, [16, 16, 16], intro: 0);
    for (var s = 0; s < 50; s++) {
      final hits = p.lay(_often, seed: s);
      for (var i = 0; i < 32; i++) {
        expect(hits[i], same(p.hits[i]));
      }
      for (final h in hits) {
        expect(
          p.spans.any((x) => h.t > x.$1 * _beat - 0.01 && h.t < x.$2 * _beat),
          isTrue,
          reason: 'a break',
        );
      }
    }
    // A synth in place of the held kick, but not where the rhythm holds it.
    final synth = _Plan(_drive, [16, 16], holdsKick: false);
    expect(synth.lay(_gallops), same(synth.hits));
    final own = _Plan(_drive, [16, 16], holdsKick: false, sustain: true);
    expect(own.lay(_gallops).any((h) => h.move != null), isTrue);
  });

  test('styles that are to stay as they are do', () {
    for (final b in baseKicks) {
      final p = _Plan(b.base, [16, 16]);
      final rule = extraRules[b.base.style];
      for (var s = 0; s < 10; s++) {
        if (rule == null) expect(p.lay(_often, seed: s), same(p.hits));
        if (rule == null || rule.gallops != null) {
          final may = rule?.gallops?.contains(b.base.kick) ?? false;
          if (!may) expect(p.lay(_gallops, seed: s), same(p.hits));
        }
      }
    }
    expect(extraRules.keys, isNot(contains('Euphoric hardstyle')));
    // (Every name in the table is a style, every kick one of it.)
    for (final MapEntry(key: style, value: r) in extraRules.entries) {
      final kicks = {
        for (final b in baseKicks)
          if (b.base.style == style) b.base.kick,
      };
      expect(kicks, isNotEmpty, reason: style);
      expect(kicks, containsAll(r.gallops ?? const <String>{}));
      expect(kicks, containsAll(r.rows?.keys ?? const <String>[]));
    }
  });

  test('a kick with a thin low leaves the row to another of its style', () {
    final p = _Plan(const KickBase('Terror', 'terror_screech'), [32]);
    final played = <String>{};
    for (var s = 0; s < 40; s++) {
      for (final h in p.lay(_rows, seed: s)) {
        if (!p.hits.contains(h)) played.add(_pool[h.bank].kick);
      }
    }
    expect(played, isNotEmpty);
    expect(extraRules['Terror']!.rows!.keys, containsAll(played));
    // Quarters in place of sixths, and nothing for the tekk kicks.
    double least(KickBase b) {
      var x = 1.0;
      for (var s = 0; s < 40; s++) {
        final p = _Plan(b, [32]), hits = p.lay(_rows, seed: s);
        for (var i = 1; i < hits.length; i++) {
          x = x < hits[i].t - hits[i - 1].t ? x : hits[i].t - hits[i - 1].t;
        }
      }
      return x / _beat;
    }

    expect(least(const KickBase('Terror', 'terror_pulse')), closeTo(.25, 1e-6));
    expect(least(const KickBase('Hardtekk', 'style')), closeTo(1, 1e-6));
    expect(least(_drive), closeTo(1 / 6, 1e-6));
    // Over 200 beats a minute a sixth would be too short.
    _beat = 60 / 210;
    expect(least(_drive), closeTo(1 / 4, 1e-6));
  });

  test("the user's own gallop gets its share, on any kick", () {
    final mine = HitMove([BeatMove(Gallop.wave), BeatMove(Gallop.classic)]);
    final p = _Plan(const KickBase('Euphoric hardstyle', 'style'), [32, 32]);
    for (final share in [0.25, 0.5, 0.75, 1.0]) {
      for (var s = 0; s < 20; s++) {
        final hits = p.lay(
          ExtraMoves(mine: mine, share: share),
          seed: s,
        );
        expect(_blocks(hits), hasLength(8 * share));
        expect(
          hits.map((h) => h.move).nonNulls.every((m) => m == mine),
          isTrue,
        );
      }
    }
    // A kick that nobody knows the base of gets none.
    final other = _Plan(_drive, [16]);
    final hits = [
      for (final h in other.hits)
        KickHit(h.t, 1, 0, 1, bank: 999, hold: h.hold),
    ];
    expect(
      layExtraMoves(
        hits,
        what: ExtraMoves(mine: mine, share: 1),
        parts: other.parts,
        baseOf: (b) => null,
        bankOf: _bankOf,
        beatTime: (p) => p * _k * _beat,
      ),
      same(hits),
    );
  });

  test('a short hit is told how near the next one is', () {
    final p = _Plan(_drive, [32]);
    for (var s = 0; s < 20; s++) {
      for (final h in p.lay(_rows, seed: s)) {
        if (p.hits.contains(h)) continue;
        expect(h.cut.beats, lessThanOrEqualTo(KickCut.third.beats));
        expect(h.gate, lessThan(h.cut.beats * _beat));
      }
    }
  });
}
