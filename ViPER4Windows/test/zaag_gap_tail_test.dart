// Silences in the song only where kicks come in after them, and an echo
// ringing out in them instead of dead air (see gapTails).

import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const _bpm = 150.0;
const _beat = 60 / _bpm;
const _bars = 80;
const _roots = [9, 5, 0, 7]; // A minor: Am F C G

Analysis _analysis() {
  final db = [
    for (var b = 0; b < _bars; b++)
      b < 8 || b >= 40 && b < 48
          ? -26.0
          : b < 16 || b >= 48 && b < 56
          ? -18.0
          : -12.0,
  ];
  return Analysis(
    bpm: _bpm,
    beats: [for (var i = 0; i < _bars * 4 + 1; i++) i * _beat],
    downbeat: 0,
    key: const SongKey(9, true, 0.9),
    keySure: 0.9,
    barDb: db,
    barLowDb: [
      for (var b = 0; b < _bars; b++)
        b >= 8 && b < 16 || b >= 48 && b < 56 ? -40.0 : -14.0,
    ],
    duration: _bars * 4 * _beat,
    barRoots: [for (var b = 0; b < _bars; b++) _roots[b % 4]],
    barRootConf: List.filled(_bars, 0.9),
    barTopPcs: [
      for (var b = 0; b < _bars; b++) [_roots[b % 4], (_roots[b % 4] + 7) % 12],
    ],
    bassClarity: 0.8,
    barBassClarity: List.filled(_bars, 0.8),
  );
}

void main() {
  setUpAll(() {
    final d = zaagTempDir('zaag_gap_tail_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  test('every full silence leads into kicks: none where nothing follows', () {
    final a = _analysis();
    var cuts = 0;
    for (final style in zaagPresets.map((p) => p.name)) {
      for (final pauses in Pauses.values) {
        final o = ZaagOptions();
        presetNamed(style)!.apply(o);
        o.pauses = pauses;
        final plan = planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o);
        for (final p in plan.pauses.where((p) => p.cutMusic)) {
          cuts++;
          // (A kick where it ends: the drop's first, or the pickups into it.)
          expect(
            plan.hits.any((h) => h.t >= p.end - 0.06 && h.t < p.end + 0.06),
            isTrue,
            reason:
                '$style, ${pauses.name}: the song silent ${p.start}-${p.end} '
                'and no kicks after it',
          );
        }
      }
    }
    expect(cuts, greaterThan(0));
  });

  group('the echo in a silence', () {
    const sr = 44100;
    Float32List song() {
      final m = Float32List(2 * 2 * sr);
      final r = math.Random(1);
      for (var i = 0; i < sr; i++) {
        final v = 0.3 * (2 * r.nextDouble() - 1);
        m[2 * i] = v;
        m[2 * i + 1] = 0.8 * v;
      }
      return m;
    }

    double db(Float32List m, double from, double to) {
      var e = 0.0;
      final a = (from * sr).round(), b = (to * sr).round();
      for (var i = a; i < b; i++) {
        e += 0.5 * (m[2 * i] * m[2 * i] + m[2 * i + 1] * m[2 * i + 1]);
      }
      return 10 * math.log(e / (b - a) + 1e-30) / math.ln10;
    }

    test('rings out under the music, fades before the drop, stays inside', () {
      final m = song(), before = Float32List.fromList(m);
      gapTails(m, sr, const [Pause(1.0, 1.85)], 0.4);
      // Nothing before the silence changes, nor after it.
      for (var i = 0; i < 2 * sr; i++) {
        expect(m[i], before[i]);
      }
      for (var i = 2 * (1.85 * sr).round(); i < m.length; i++) {
        expect(m[i], 0);
      }
      final lead = db(m, 0.5, 1.0);
      final echo = db(m, 1.0, 1.3);
      expect(echo, inInclusiveRange(lead - 10, lead - 3));
      // Quieter repeat by repeat, and gone by the drop.
      expect(db(m, 1.3, 1.6), lessThan(echo - 3));
      expect(db(m, 1.82, 1.85), lessThan(-120));
      var peak = 0.0;
      for (var i = sr; i < 2 * sr; i++) {
        peak = math.max(peak, m[2 * i].abs());
      }
      expect(peak, lessThanOrEqualTo(0.3 + 1e-6));
    });

    test('a kicks-only stop or a very short silence gets none', () {
      for (final p in const [
        Pause(1.0, 1.85, cutMusic: false),
        Pause(1.0, 1.1),
      ]) {
        final m = song(), before = Float32List.fromList(m);
        gapTails(m, sr, [p], 0.4);
        expect(m, before);
      }
    });
  });
}
