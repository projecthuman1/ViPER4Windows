// Cleanify Studio v6: the tone read section by section (a drop that lost
// its punch gets its own fix, a song that sounds the same all through
// gets none), checked again after it is applied; the drum bus held under
// the master's line where the kick carries the peak (the rest of the mix
// untouched, a song loud enough left alone); the top end's out-of-phase
// smear focused (only where it rises past the stem's own width: a wide
// part and a centred one stay as they are).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_dynamics.dart';
import 'package:viper4windows/services/clean/clean_pipeline.dart';
import 'package:viper4windows/services/clean/clean_studio.dart';
import 'package:viper4windows/services/clean/clean_tone.dart';

const _sr = 44100;

/// Pink-ish noise (mono, [n] samples) from [seed].
Float32List _pink(int n, int seed) {
  final r = math.Random(seed);
  final out = Float32List(n);
  var b0 = 0.0, b1 = 0.0, b2 = 0.0;
  for (var i = 0; i < n; i++) {
    final w = r.nextDouble() - 0.5;
    b0 = 0.99765 * b0 + w * 0.0990460;
    b1 = 0.96300 * b1 + w * 0.2965164;
    b2 = 0.57000 * b2 + w * 1.0526913;
    out[i] = 0.2 * (b0 + b1 + b2 + w * 0.1848);
  }
  return out;
}

/// [m] as a centred stereo stem.
Float32List _centred(Float32List m) {
  final x = Float32List(2 * m.length);
  for (var i = 0; i < m.length; i++) {
    x[2 * i] = m[i];
    x[2 * i + 1] = m[i];
  }
  return x;
}

/// A dance song's stems over [seconds]: synths (pink over 180 Hz), a
/// 45 Hz bass and a kick body (noise at 60-110 Hz) whose level is
/// [punchAt] (linear) per second.
List<Float32List> _danceStems(
  int seconds,
  double Function(double sec) punchAt, {
  int seed = 1,
}) {
  final n = seconds * _sr;
  final other = filterStereo(_centred(_pink(n, seed)), [
    Biquad.highpass(180, _sr),
    Biquad.highpass(180, _sr),
  ]);
  final body = filterMono(_pink(n, seed + 1), [
    Biquad.highpass(60, _sr),
    Biquad.highpass(60, _sr),
    Biquad.lowpass(110, _sr),
    Biquad.lowpass(110, _sr),
  ]);
  final drums = Float32List(2 * n), bass = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final v = 6 * body[i] * punchAt(i / _sr);
    drums[2 * i] = drums[2 * i + 1] = v;
    bass[2 * i] = bass[2 * i + 1] = 0.12 * math.sin(2 * math.pi * 45 * i / _sr);
  }
  return [drums, bass, other, Float32List(2 * n)];
}

/// The 80 Hz band's level over the mix of [stems] (dB, as the tone plan
/// reads it) between [a] and [b] seconds.
double _band80(List<Float32List> stems, double a, double b) {
  final p = [for (final s in stems) bandPowers(s, _sr)];
  const hop = 4096 / _sr;
  final k0 = (a / hop).round(), k1 = (b / hop).round();
  final mix = List<double>.filled(toneBands.length, 0);
  for (final s in p) {
    for (var band = 0; band < toneBands.length; band++) {
      for (var k = k0; k < k1 && k < s[band].length; k++) {
        mix[band] += s[band][k];
      }
    }
  }
  return toneShape(mix)[1];
}

void main() {
  group('tone by section', () {
    test('a level turn cuts the song in two near the turn', () {
      final n = 30 * _sr;
      final m = _pink(n, 7);
      for (var i = 15 * _sr; i < n; i++) {
        m[i] *= 4; // +12 dB from 15 s
      }
      final p = bandPowers(_centred(m), _sr);
      final secs = toneSections(p, 4096 / _sr);
      expect(secs.length, 2);
      expect(secs[1].start * 4096 / _sr, closeTo(15, 0.7));
    });

    test('a song that sounds the same all through is one section', () {
      final p = bandPowers(_centred(_pink(30 * _sr, 8)), _sr);
      expect(toneSections(p, 4096 / _sr).length, 1);
    });

    test('a drop that lost its punch gets its own fix, the other not', () {
      // 0-15 s and 30-45 s: a full drop with its kick body; 15-30 s: the
      // same drop with the body 14 dB down (an AI second drop).
      final stems = _danceStems(45, (s) => s < 15 || s >= 30 ? 1.0 : 0.2);
      final plan = planTone(stems, _sr, dance: true);
      expect(plan.sections, isNotEmpty);
      final weak = plan.sections.firstWhere(
        (s) => (s.start * plan.hopSec - 15).abs() < 2,
      );
      expect(weak.correction[1], greaterThan(1));
      final out = [
        for (var s = 0; s < 4; s++) applyTone(stems[s], _sr, plan, s),
      ];
      final upWeak = _band80(out, 17, 28) - _band80(stems, 17, 28);
      final upFull = _band80(out, 2, 13) - _band80(stems, 2, 13);
      expect(upWeak, greaterThan(1.5));
      expect(upWeak - upFull, greaterThan(1));
      // Its loudness is kept (the fix changes its balance, not its level).
      expect(weak.levelDb.abs(), lessThanOrEqualTo(1.5));
      double lufs(List<Float32List> st, double a, double b) {
        final i0 = (a * _sr).round() * 2, i1 = (b * _sr).round() * 2;
        final m = Float32List(i1 - i0);
        for (final s in st) {
          for (var i = i0; i < i1; i++) {
            m[i - i0] += s[i];
          }
        }
        return integratedLufs(m, _sr);
      }

      expect(lufs(out, 17, 28), closeTo(lufs(stems, 17, 28), 0.8));
      // The self-check reads the fix as better, not worse.
      final chk = checkTone(plan, out, _sr);
      expect(chk.worse, isEmpty);
      expect(chk.after, lessThanOrEqualTo(chk.before + 0.05));
      // Turned off for that section, it keeps the song's correction.
      final skip = planTone(
        stems,
        _sr,
        dance: true,
        skipSections: {weak.start},
      );
      expect(skip.sections.any((s) => s.start == weak.start), isFalse);
    });

    test('a section that is most of the song is its character', () {
      // 8 s with the kick body, then 32 s without: the song is the 32 s.
      final stems = _danceStems(40, (s) => s < 8 ? 1.0 : 0.2);
      final plan = planTone(stems, _sr, dance: true);
      expect(plan.sections.where((s) => s.start * plan.hopSec >= 6), isEmpty);
    });

    test('the same balance all through: no section fixes', () {
      final stems = _danceStems(40, (_) => 1.0);
      final plan = planTone(stems, _sr, dance: true);
      expect(plan.sections, isEmpty);
      expect(plan.sectionDb, isEmpty);
    });

    test('toneOff is 0 inside the tolerance and grows outside', () {
      const t = ToneTarget.dance;
      expect(toneOff(t.level, t), 0);
      final off = [...t.level]..[1] -= t.below[1] + 3;
      expect(toneOff(off, t), closeTo(3 / 3, 0.01)); // sqrt(9 / 9)
    });
  });

  group('drum bus peaks', () {
    /// A pad (centred sine chord) and a kick (decaying 60 Hz burst every
    /// half second) that makes the peaks.
    ({Float32List mix, Float32List drums, Float32List pad}) song() {
      final n = 10 * _sr;
      final pad = Float32List(2 * n), drums = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        final p =
            0.08 * math.sin(2 * math.pi * 330 * t) +
            0.06 * math.sin(2 * math.pi * 523 * t);
        pad[2 * i] = pad[2 * i + 1] = p;
        final tk = t % 0.5;
        final k = 0.9 * math.sin(2 * math.pi * 60 * tk) * math.exp(-tk / 0.05);
        drums[2 * i] = drums[2 * i + 1] = k;
      }
      final mix = Float32List(2 * n);
      for (var i = 0; i < mix.length; i++) {
        mix[i] = pad[i] + drums[i];
      }
      return (mix: mix, drums: drums, pad: pad);
    }

    test('peaks held on the drums only, the pad untouched', () {
      final s = song();
      final thr = 0.6;
      final res = drumPeaks(s.mix, s.drums, _sr, thr, maxDb: 6);
      expect(res.mostDb, greaterThan(1));
      expect(res.mostDb, lessThanOrEqualTo(6.01));
      var peak = 0.0;
      for (var i = 0; i < s.mix.length; i++) {
        peak = math.max(peak, s.mix[i].abs());
        // What changed is a share of the drums, never the pad.
        final k = s.drums[i].abs() < 1e-3
            ? 0.0
            : (s.mix[i] - s.pad[i]) / s.drums[i];
        if (s.drums[i].abs() >= 1e-3) {
          expect(k, inInclusiveRange(fromDb(-6) - 1e-3, 1 + 1e-3));
        } else {
          expect((s.mix[i] - s.pad[i] - s.drums[i]).abs(), lessThan(1e-3));
        }
      }
      expect(peak, lessThan(thr * 1.06));
    });

    test('at most maxDb off the drums', () {
      final s = song();
      final res = drumPeaks(s.mix, s.drums, _sr, 0.1, maxDb: 2);
      expect(res.mostDb, closeTo(2, 0.05));
    });

    test('a song loud enough already is left as it is', () {
      final s = song();
      final before = Float32List.fromList(s.mix);
      final res = holdDrumPeaks(
        s.mix,
        s.drums,
        _sr,
        targetLufs: -30,
        ceilingDb: -1.5,
        limitRoomDb: 2,
        maxDb: 3,
      );
      expect(res.mostDb, 0);
      expect(s.mix, before);
    });

    test('a quiet song with kick peaks: the drums take the peaks', () {
      final s = song();
      for (var i = 0; i < s.mix.length; i++) {
        s.mix[i] *= 0.3;
        s.drums[i] *= 0.3;
        s.pad[i] *= 0.3;
      }
      final res = holdDrumPeaks(
        s.mix,
        s.drums,
        _sr,
        targetLufs: -11,
        ceilingDb: -1.5,
        limitRoomDb: 2,
        maxDb: 3,
      );
      expect(res.mostDb, greaterThan(0.3));
      expect(res.mostDb, lessThanOrEqualTo(3.01));
    });
  });

  group('top-end smear', () {
    /// A centred voice-like stem (pink over 300 Hz) with, over 6 kHz,
    /// [smear] of out-of-phase noise ([wide]: decorrelated noise at all
    /// frequencies instead).
    Float32List stem({double smear = 0, bool wide = false}) {
      final n = 12 * _sr;
      final c = filterMono(_pink(n, 3), [Biquad.highpass(300, _sr)]);
      final hi = filterMono(_pink(n, 4), [
        Biquad.highpass(6000, _sr),
        Biquad.highpass(6000, _sr),
      ]);
      final d = _pink(n, 5);
      final x = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final s = smear * hi[i] + (wide ? 0.8 * d[i] : 0);
        x[2 * i] = c[i] + s;
        x[2 * i + 1] = c[i] - s;
      }
      return x;
    }

    test('out-of-phase top end over a centred stem is focused', () {
      final x = stem(smear: 3);
      final before = sideOverMid(x, _sr, 7000, 14000);
      expect(before, greaterThan(0));
      final r = focusSmear(x, _sr);
      expect(r.db, greaterThan(1));
      expect(r.db, lessThanOrEqualTo(6));
      final after = sideOverMid(r.audio, _sr, 7000, 14000);
      expect(after, lessThan(before - 1));
      // The mid (L + R) is the same.
      var d = 0.0, e = 0.0;
      for (var i = 0; i < x.length; i += 2) {
        final a = x[i] + x[i + 1], b = r.audio[i] + r.audio[i + 1];
        d += (a - b) * (a - b);
        e += a * a;
      }
      expect(dbOf(d) - dbOf(e), lessThan(-40));
    });

    test('a centred stem and a wide one stay as they are', () {
      final c = stem();
      expect(identical(focusSmear(c, _sr).audio, c), isTrue);
      final w = stem(wide: true);
      expect(identical(focusSmear(w, _sr).audio, w), isTrue);
    });
  });

  group('a finished master', () {
    test('a loud, even, centred song: none of it is done', () async {
      // A kick on every beat at 128 BPM over pink synths, already loud.
      final n = 24 * _sr;
      final other = filterStereo(_centred(_pink(n, 11)), [
        Biquad.highpass(150, _sr),
      ]);
      final drums = Float32List(2 * n);
      final beat = 60 / 128;
      for (var i = 0; i < n; i++) {
        final t = (i / _sr) % beat;
        final k = 0.5 * math.sin(2 * math.pi * 55 * t) * math.exp(-t / 0.08);
        drums[2 * i] = drums[2 * i + 1] = k;
      }
      final x = Float32List(2 * n);
      for (var i = 0; i < x.length; i++) {
        x[i] = 3.0 * (drums[i] + other[i]);
      }
      Future<List<Float32List>> split(
        Float32List s,
        void Function(double) p,
      ) async {
        final d = Float32List(s.length), o = Float32List(s.length);
        for (var i = 0; i < s.length; i++) {
          d[i] = 3.0 * drums[i];
          o[i] = s[i] - d[i];
        }
        return [d, Float32List(s.length), o, Float32List(s.length)];
      }

      expect(integratedLufs(x, _sr), greaterThan(-8));
      final r = await studioAudio(
        x,
        _sr,
        const CleanOptions(studio: true, fixTuning: false),
        split,
      );
      final notes = r.report.notes.join('\n');
      expect(notes, isNot(contains('drum bus')));
      expect(notes, isNot(contains('balanced on its own')));
      expect(notes, isNot(contains('phasey smear')));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
