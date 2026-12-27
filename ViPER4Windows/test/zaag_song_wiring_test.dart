// What the song of a KRACH and of an Industrial edit goes through on its way
// into the mix, heard in the finished edit: each of these steps has tests of its
// own, and these fail when one of them is no longer taken.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_even_song.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;

const _sr = 44100;

/// Where the song and the kicks have their tones, Hz: far enough from each other
/// to be told apart in the mix.
const _songHz = 900.0, _lowHz = 200.0, _kickHz = 2400.0;

Analysis _song(double bpm, List<int> bars) {
  final barDb = [
    for (final (i, n) in bars.indexed)
      ...List.filled(n, i.isOdd ? -11.0 : -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: List.filled(barDb.length, 9),
    duration: beats.last,
  );
}

/// The level of [hz] in [x] from [t], over [len] seconds, dB.
double _at(Float32List x, double hz, double t, double len) {
  final a = (t * _sr).round(), n = (len * _sr).round();
  var re = 0.0, im = 0.0, w = 0.0;
  for (var i = 0; i < n; i++) {
    final q = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    final p = 2 * math.pi * hz * (a + i) / _sr;
    final v = (x[2 * (a + i)] + x[2 * (a + i) + 1]) / 2 * q;
    re += v * math.cos(p);
    im += v * math.sin(p);
    w += q;
  }
  return 10 * math.log((re * re + im * im) / w / w * 2 + 1e-14) / math.ln10;
}

/// A low thump with a ring at [_kickHz] that dies away.
final Float32List _kick = () {
  final x = Float32List(2 * _sr ~/ 2);
  for (var i = 0; i < x.length ~/ 2; i++) {
    final t = i / _sr;
    x[2 * i] = x[2 * i + 1] =
        0.6 * math.sin(2 * math.pi * 52 * t) +
        0.28 * math.sin(2 * math.pi * _kickHz * t) * math.exp(-t / 0.12);
  }
  return x;
}();

/// The two tones of the song over [sec] seconds, each as loud as [amp] says.
Float32List _tones(double sec, double Function(double t) amp) {
  final x = Float32List(2 * (sec * _sr).round());
  for (var i = 0; i < x.length ~/ 2; i++) {
    final t = i / _sr;
    x[2 * i] = x[2 * i + 1] =
        amp(t) *
        (math.sin(2 * math.pi * _songHz * t) +
            math.sin(2 * math.pi * _lowHz * t));
  }
  return x;
}

void main() {
  group('Industrial', () {
    final a = _song(160, const [8, 16, 16, 16, 8]);
    final o = fresh(kIndustrialStyle)
      ..kickFlavor = 'industrial_anvil'
      ..highZaag = HighZaag.off;
    final picks = {kIndustrialStyle: const FlavorPick('industrial_anvil')};
    final beat = a.beatSec, bar = 4 * beat;

    (Float32List, RenderStats, ZaagPlan) edit(
      double Function(double t) amp, {
      ZaagEdits? edits,
    }) {
      final x = _tones(a.duration, amp);
      final p = planOf(o, on: a, picks: picks, edits: edits);
      return (x, renderZaag(x, _sr, p, (_) => _kick, o), p);
    }

    test('a song that pumps by itself is steadier under the kicks', () {
      final (x, _, p) = edit(
        (t) => (t / beat) % 1 < 0.5 ? 0.12 : 0.12 * math.pow(10, -8 / 20),
      );
      final s = p.kickSections.first;
      var swing = 0.0, n = 0;
      for (var t = s.start + bar; t + beat < s.end - bar; t += beat) {
        swing +=
            _at(x, _songHz, t + 0.1 * beat, 0.3 * beat) -
            _at(x, _songHz, t + 0.6 * beat, 0.3 * beat);
        n++;
      }
      // (8 dB as it comes in.)
      expect(swing / n, inInclusiveRange(1, 5));
    });

    test('a loud line of the song does not jump out over them', () {
      late double from;
      from = planOf(o, on: a, picks: picks).kickSections.first.start + 6 * bar;
      final (x, _, _) = edit(
        (t) => t >= from && t < from + 2 * bar ? 0.36 : 0.09,
      );
      double level(double t) {
        var s = 0.0;
        for (var b = 0; b < 4; b++) {
          s += _at(x, _songHz, t + b * beat + 0.1 * beat, 0.8 * beat) / 4;
        }
        return s;
      }

      // (12 dB as it comes in.)
      expect(level(from + 0.5 * bar) - level(from - 2 * bar), lessThan(7));
    });

    test('the kicks of a break stay under it, and as far apart as the user '
        'moved them', () {
      final (_, was, plan) = edit((_) => 0.1);
      final deep = was.kickDowns.reduce((a, b) => b.db < a.db ? b : a);
      expect(deep.db, lessThan(-2));
      for (final d in downsOutside(was.kickDowns, [
        for (final s in plan.kickSections) (s.start, s.end),
      ])) {
        expect(was.kickDowns, contains(d), reason: 'none lies in a drop');
      }
      void same(ZaagEdits edits, {required bool part}) {
        final (_, now, p) = edit((_) => 0.1, edits: edits);
        expect(p.partKickDb, part ? isNotEmpty : isEmpty);
        expect(p.ownKickDb, part ? isEmpty : isNotEmpty);
        for (final (i, d) in now.kickDowns.indexed) {
          expect(d.db, closeTo(was.kickDowns[i].db, 0.3), reason: '$d');
        }
      }

      final blocks = (a.bars / 4).ceil();
      same(
        ZaagEdits(input: '', blocks: blocks).updateBlocks([
          for (var b = 0; b < blocks; b++) b,
        ], (e) => e.copyWith(kickDb: -6)),
        part: true,
      );
      final k = plan.hits.firstWhere((h) => h.t >= deep.start - 1e-3);
      expect(k.t, lessThan(deep.end));
      for (final by in const [0.5, 2.0]) {
        same(
          ZaagEdits(input: '', blocks: blocks).withKicks(
            const KickEdits().put(
              KickEdit(
                kickPosOf(a, k.t),
                mark: KickMark.keep,
                snap: KickSnap.of(k).withGain(by * k.gain),
              ),
            ),
          ),
          part: false,
        );
      }
    });
  });

  group('KRACH', () {
    final a = _song(170, const [8, 16, 8, 16, 8]);
    final o = fresh(kKrachStyle)
      ..kickFlavor = 'krach_wall_first'
      ..highZaag = HighZaag.off
      ..sidechain = 1.6;
    final picks = {kKrachStyle: const FlavorPick('krach_wall_first')};
    final p = planOf(o, take: 1, on: a, picks: picks);

    test('the song leaves its low end to the kicks', () {
      final x = _tones(a.duration, (_) => 0.06);
      renderZaag(x, _sr, p, (_) => _kick, o);
      final s = p.kickSections.first;
      double over(double t) => _at(x, _songHz, t, 2) - _at(x, _lowHz, t, 2);
      expect(over(s.start / 2 - 1).abs(), lessThan(2));
      // (The bass cut under the kicks alone leaves 17.)
      expect(over(s.start + 4), greaterThan(21));
    });

    test('no kick ducks it', () {
      final x = _tones(a.duration, (_) => 0.06);
      renderZaag(x, _sr, p, (_) => _kick, o);
      for (final s in p.kickSections) {
        final by = List.filled(8, 0.0);
        var n = 0;
        for (
          var t = s.start + 4 * p.kickBeat;
          t + p.kickBeat < s.end;
          t += p.kickBeat
        ) {
          for (var q = 0; q < 8; q++) {
            by[q] += _at(x, _songHz, t + q * p.kickBeat / 8, p.kickBeat / 8);
          }
          n++;
        }
        expect((by.reduce(math.max) - by.reduce(math.min)) / n, lessThan(0.25));
      }
    });
  });
}
