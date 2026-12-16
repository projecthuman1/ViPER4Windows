// Cleanify Studio's kick styles and hard-dance targets: the synthesized
// kick's tail sits on its note within a few cents and its shape is the
// classic reference's (a tok at 600 Hz, scooped low mids, a long tail),
// a tail read between two notes goes to the song's scale, a bar keeps its
// note, the swap puts every new kick on its hit (no flam: the same start
// on every hit), takes the old kick's muddy tail out, keeps a soft hit
// soft and plays its tails on the scale; the choice is saved and named in
// the file, and music that is not hard dance keeps its kick whatever is
// chosen; the pro hardstyle reference sits inside the hard-dance tone
// target (a pro master is left alone), and an AI hard-dance low end (all
// sub, no punch) gets its punch without more sub.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_kick.dart' show bestLag;
import 'package:viper4windows/services/clean/clean_kicksynth.dart';
import 'package:viper4windows/services/clean/clean_pipeline.dart';
import 'package:viper4windows/services/clean/clean_studio.dart' show StudioRef;
import 'package:viper4windows/services/clean/clean_tone.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart' show Fft;
import 'package:viper4windows/services/zaag/zaag_kick_tune.dart'
    show heardTailHz;

const _sr = 44100;

double _cents(double hz, double ref) => 1200 * math.log(hz / ref) / math.ln2;

/// An AI-like hard-dance kick track at [bpm] for [seconds]: each hit a
/// sweep from 900 Hz onto a [tailHz] sub that rings until the next hit,
/// with a muddy 470 Hz partial (between the
/// sub's harmonics) through its tail; the hit at [softAt] (an
/// index) at a third of the level. Returns the stereo track and the
/// hits' starts.
({Float32List x, List<int> starts}) _aiKicks(
  double bpm,
  double seconds, {
  double tailHz = 55,
  int softAt = -1,
}) {
  final n = (seconds * _sr).round();
  final x = Float32List(2 * n);
  final beat = (60 / bpm * _sr).round();
  final starts = <int>[];
  var q = 0;
  for (var o = (0.1 * _sr).round(); o + beat < n; o += beat, q++) {
    starts.add(o);
    final lvl = q == softAt ? 1 / 3 : 1.0;
    var ph = 0.0;
    for (var i = 0; i < beat; i++) {
      final t = i / _sr;
      final f = tailHz + 845 * math.exp(-t / 0.02);
      ph += 2 * math.pi * f / _sr;
      final env = math.min(1.0, i / 20) * math.exp(-t / 0.25);
      var v = 0.6 * math.sin(ph) * env;
      final tail = math.min(1.0, t / 0.06) * math.exp(-t / 0.3);
      v += 0.15 * math.sin(2 * math.pi * 470 * t) * tail;
      // Out over the last 5 ms before the next hit.
      final left = beat - i;
      if (left < 220) v *= left / 220;
      x[2 * (o + i)] = lvl * v;
      x[2 * (o + i) + 1] = lvl * v;
    }
  }
  return (x: x, starts: starts);
}

/// Energy of [x]'s mono in [lo]-[hi] Hz over [from]..[to] s after each of
/// [starts] (the first and last two left out).
double _bandAfter(
  Float32List x,
  List<int> starts,
  double lo,
  double hi,
  double from,
  double to,
) {
  final y = filterMono(monoOf(x), [
    Biquad.highpass(lo, _sr),
    Biquad.highpass(lo, _sr),
    Biquad.lowpass(hi, _sr),
    Biquad.lowpass(hi, _sr),
  ]);
  var e = 0.0;
  for (final s in starts.sublist(1, starts.length - 2)) {
    for (var i = s + (from * _sr).round(); i < s + (to * _sr).round(); i++) {
      e += y[i] * y[i];
    }
  }
  return e;
}

/// Band powers (dB) of [m]'s spectrum over [a]..[b) (Hann, 8192 points).
double _bandDb(Float32List m, int a, int b, double lo, double hi) {
  const n = 8192;
  final re = Float64List(n), im = Float64List(n);
  final len = math.min(b - a, n);
  for (var i = 0; i < len; i++) {
    re[i] = m[a + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / (len - 1)));
  }
  Fft(n).run(re, im);
  var s = 1e-30;
  for (var k = (lo * n / _sr).ceil(); k <= (hi * n / _sr).floor(); k++) {
    s += re[k] * re[k] + im[k] * im[k];
  }
  return dbOf(s);
}

Float32List _stereo(Float32List m) {
  final x = Float32List(2 * m.length);
  for (var i = 0; i < m.length; i++) {
    x[2 * i] = m[i];
    x[2 * i + 1] = m[i];
  }
  return x;
}

void main() {
  group('synthesized kick', () {
    test('its tail is on its note within a few cents', () {
      for (final style in [KickVoice.classic, KickVoice.raw]) {
        for (final pc in [0, 4, 5, 7, 9, 11]) {
          for (final bpm in [150.0, 200.0]) {
            final beat = 60 / bpm;
            final hz = tailHzOf(pc);
            expect(hz, inInclusiveRange(36.5, 73));
            final k = synthKick(_sr, hz, (beat * _sr).round() - 88, style);
            final heard = heardTailHz(_stereo(k), _sr, beat);
            expect(heard, isNotNull);
            expect(
              _cents(heard!, hz).abs(),
              lessThan(4),
              reason: '${style.name} pc $pc at $bpm BPM',
            );
          }
        }
      }
      // A song tuned off A440 gets its tails there.
      expect(_cents(tailHzOf(9, 20), tailHzOf(9)), closeTo(20, 1e-6));
    });

    test('the classic kick is shaped like the classic reference', () {
      // Read as the reference was (head 0-60 ms, tail 100-300 ms).
      final k = synthKick(
        _sr,
        tailHzOf(5),
        (0.4 * _sr).round(),
        KickVoice.classic,
      );
      final h = (0.06 * _sr).round();
      final t0 = (0.1 * _sr).round(), t1 = (0.3 * _sr).round();
      final headSub = _bandDb(k, 0, h, 35, 80);
      final tok = _bandDb(k, 0, h, 500, 800) - headSub;
      // The reference: the tok 8 dB under the sub (500-800 Hz, d+b stems).
      expect(tok, inInclusiveRange(-14, -4));
      final tailSub = _bandDb(k, t0, t1, 35, 80);
      // A long tail (as loud as the head's sub, or louder) ...
      expect(tailSub - headSub, greaterThan(0));
      // ... and its low mids scooped (the reference: 160-400 Hz 11-15 dB
      // under its sub).
      expect(_bandDb(k, t0, t1, 160, 400) - tailSub, lessThan(-10));
      // Raw is harder: more of its tail over 300 Hz.
      final r = synthKick(_sr, tailHzOf(5), (0.4 * _sr).round(), KickVoice.raw);
      expect(
        _bandDb(r, t0, t1, 300, 2000) - _bandDb(r, t0, t1, 35, 80),
        greaterThan(_bandDb(k, t0, t1, 300, 2000) - tailSub + 3),
      );
    });
  });

  group('tail notes', () {
    test('a tail between two notes goes to the scale\'s', () {
      final am = scaleOf(9, true);
      // 47 cents over A: A# is not in A minor, A is.
      expect(nearestInScale(57 + 0.47, am), 9);
      // 30 cents under C (in A minor): C.
      expect(nearestInScale(60 - 0.3, am), 0);
      // F# is not in A minor: F or G, whichever is nearer.
      expect(nearestInScale(54.2, am), 7);
      expect(nearestInScale(53.8, am), 5);
    });

    test('a bar keeps its note; gaps take the nearest read', () {
      expect(tailNotes([5, 5, 7, 5, 5, 0, 0, 0, 0], 9), [
        5, 5, 5, 5, 5, 0, 0, 0, 0, //
      ]);
      expect(tailNotes([null, null, null, null, 4], 9), [4, 4, 4, 4, 4]);
      expect(tailNotes([null, null], 2), [2, 2]);
    });
  });

  group('kick swap', () {
    test('every hit gets its new kick on its start, its tail on the '
        'scale, the old mud out, a soft hit soft', () {
      // A tail 40 cents sharp of A (55 Hz): read between A and A#.
      final ai = _aiKicks(150, 12, tailHz: 55 * 1.0234, softAt: 10);
      final drums = Float32List.fromList(ai.x);
      final bass = Float32List(ai.x.length);
      final res = swapKicks(
        drums,
        bass,
        _sr,
        ai.starts,
        150,
        KickVoice.classic,
        keyRoot: 9,
        minor: true,
        readTail: (seg, beat) => heardTailHz(seg, _sr, beat),
      );
      expect(res.swapped, ai.starts.length);
      // Each from its punch: here the hit itself (the soft one within 10 ms).
      for (var q = 0; q < ai.starts.length; q++) {
        expect((res.onsets[q] - ai.starts[q]).abs(), lessThan(0.01 * _sr));
      }
      // The tails on A (55 Hz), within a few cents, read on the output.
      final beat = 60 / 150;
      final bf = (beat * _sr).round();
      for (final s in ai.starts.sublist(2, 8)) {
        final hz = heardTailHz(
          Float32List.sublistView(drums, 2 * s, 2 * (s + bf - 100)),
          _sr,
          beat,
        );
        expect(hz, isNotNull);
        expect(_cents(hz!, 55).abs(), lessThan(5));
      }
      // No flam: every hit of the output lines up with their average (its
      // low end, the first 60 ms, within a quarter of a millisecond).
      final low = filterMono(monoOf(drums), [
        Biquad.lowpass(300, _sr),
        Biquad.lowpass(300, _sr),
      ]);
      final w = (0.06 * _sr).round();
      final avg = Float32List(w);
      final loud = [
        for (var q = 1; q < ai.starts.length - 1; q++)
          if (q != 10) ai.starts[q],
      ];
      for (final s in loud) {
        for (var i = 0; i < w; i++) {
          avg[i] += low[s + i] / loud.length;
        }
      }
      for (final s in loud) {
        final l = bestLag(low, s, avg, (0.003 * _sr).round());
        expect(l.lag.abs(), lessThanOrEqualTo(0.00025 * _sr));
        expect(l.corr, greaterThan(0.95));
      }
      // The old kick's muddy tail partial (470 Hz) is gone.
      double mud(Float32List x) {
        final m = monoOf(x);
        var e = 0.0;
        for (final s in ai.starts.sublist(2, 8)) {
          final a = s + (0.1 * _sr).round(), b = s + (0.3 * _sr).round();
          e += math.pow(10, _bandDb(m, a, b, 465, 475) / 10);
        }
        return dbOf(e);
      }

      expect(mud(drums) - mud(ai.x), lessThan(-15));
      // The soft hit stays soft (its low end against its neighbours').
      double lowAt(int s) =>
          _bandAfter(drums, [s - 1, s, s + 1, s + 2], 30, 120, 0, 0.12);
      final soft = lowAt(ai.starts[10]);
      final next = lowAt(ai.starts[11]);
      expect(dbOf(soft) - dbOf(next), lessThan(-6));
    });

    test('a smeared punch before the tail: the new kick starts at the '
        'punch, nothing of the old one before it', () {
      // Each hit: a 1 kHz band "punch" smear 90 ms before the sub tail
      // rises (as an AI kick's punch often is); the hits given where the
      // tail rises (as kickStarts finds them).
      final ai = _aiKicks(150, 12);
      final lead = (0.09 * _sr).round();
      final r = math.Random(3);
      final burst = Float32List(lead);
      for (var i = 0; i < lead; i++) {
        burst[i] = (r.nextDouble() * 2 - 1) * math.min(1.0, i / 40);
      }
      final band = filterMono(burst, [
        Biquad.bandpass(1000, _sr, 1.5),
        Biquad.bandpass(1000, _sr, 1.5),
      ]);
      final x = Float32List.fromList(ai.x);
      final shifted = Float32List(x.length);
      // The whole kick moved 90 ms later, its punch before it.
      for (var i = 0; i + 2 * lead < x.length; i++) {
        shifted[i + 2 * lead] = x[i];
      }
      for (final s in ai.starts) {
        for (var i = 0; i < lead; i++) {
          shifted[2 * (s + i)] += 2 * band[i];
          shifted[2 * (s + i) + 1] += 2 * band[i];
        }
      }
      final tails = [for (final s in ai.starts) s + lead];
      final res = swapKicks(
        shifted,
        Float32List(shifted.length),
        _sr,
        tails,
        150,
        KickVoice.classic,
        keyRoot: 9,
        minor: true,
        readTail: (seg, beat) => heardTailHz(seg, _sr, beat),
      );
      expect(res.swapped, ai.starts.length);
      for (var q = 0; q < ai.starts.length; q++) {
        expect((res.onsets[q] - ai.starts[q]).abs(), lessThan(0.005 * _sr));
      }
      // Before each new kick (the 30 ms up to it), nothing of the old
      // punch: 15 dB under the kick's first 30 ms (300 Hz-8 kHz; the
      // smear was as loud as it).
      final hp = filterMono(monoOf(shifted), [
        Biquad.highpass(300, _sr),
        Biquad.highpass(300, _sr),
      ]);
      final w = (0.03 * _sr).round();
      for (final o in res.onsets.sublist(1, res.onsets.length - 1)) {
        var pre = 0.0, post = 0.0;
        for (var i = 0; i < w; i++) {
          pre += hp[o - w + i] * hp[o - w + i];
          post += hp[o + i] * hp[o + i];
        }
        expect(dbOf(pre) - dbOf(post), lessThan(-15));
      }
    });

    test('too few hits: nothing is done', () {
      final ai = _aiKicks(150, 2);
      final d = Float32List.fromList(ai.x);
      final res = swapKicks(
        d,
        Float32List(d.length),
        _sr,
        ai.starts.sublist(0, 4),
        150,
        KickVoice.classic,
        keyRoot: 0,
        minor: false,
        readTail: (seg, beat) => heardTailHz(seg, _sr, beat),
      );
      expect(res.swapped, 0);
      expect(d, ai.x);
    });
  });

  group('options', () {
    test('the kick style is saved, read back and named in the file', () {
      const o = CleanOptions(
        studio: true,
        strength: CleanStrength.strong,
        rebuild: 1,
        kickStyle: KickStyle.classic,
      );
      final back = CleanOptions.fromJson(o.toJson());
      expect(back.kickStyle, KickStyle.classic);
      expect(o.tag, 'Studio Strong Rebuild Classic Kick');
      expect(
        o.copyWith(kickStyle: KickStyle.raw).tag,
        'Studio Strong Rebuild Raw Kick',
      );
      expect(
        o.copyWith(kickStyle: KickStyle.auto).tag,
        'Studio Strong Rebuild',
      );
      // Not in the fast mode's name (it has no kick style).
      expect(o.copyWith(studio: false).tag, 'Strong');
      // An unknown or missing value is Auto.
      expect(
        CleanOptions.fromJson({'kickStyle': 'boom'}).kickStyle,
        KickStyle.auto,
      );
      expect(CleanOptions.fromJson({}).kickStyle, KickStyle.auto);
    });
  });

  group('not hard dance', () {
    test('a 100 BPM song keeps its kick whatever style is chosen', () async {
      final ai = _aiKicks(100, 24);
      Future<List<Float32List>> split(
        Float32List x,
        void Function(double) p,
      ) async {
        final z = Float32List(x.length);
        return [Float32List.fromList(x), z, Float32List(x.length), z];
      }

      Future<Float32List> run(KickStyle s, List<String> notes) async {
        final r = await studioAudio(
          Float32List.fromList(ai.x),
          _sr,
          CleanOptions(studio: true, kickStyle: s, fixTuning: false),
          split,
          levelIt: false,
        );
        notes.addAll(r.report.notes);
        return r.audio;
      }

      final nAuto = <String>[], nClassic = <String>[];
      final a = await run(KickStyle.auto, nAuto);
      final c = await run(KickStyle.classic, nClassic);
      expect(c, a);
      expect(nClassic.any((l) => l.contains('the song\'s own kept')), isTrue);
      expect(nClassic.any((l) => l.contains('swapped')), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('hard-dance targets', () {
    test('the pro hardstyle master sits inside the hard-dance target', () {
      // Its band levels as toneShape reads them: the drop from 3:00 and
      // the whole song.
      const drop = [11.5, 8.8, 2.1, 0.0, 4.1, 0.2, -1.7, -2.5, -3.8];
      const whole = [12.4, 7.6, 2.4, 0.6, 3.8, 0.1, -1.6, -2.8, -4.3];
      const t = ToneTarget.hardDance;
      for (final m in [drop, whole]) {
        for (var b = 0; b < m.length; b++) {
          final d = m[b] - t.level[b];
          expect(d, inInclusiveRange(-t.below[b], t.above[b]), reason: '$b');
        }
      }
      // Its synths are inside the synth references too.
      expect(-6.6 - StudioRef.otherLowMidHard, lessThan(2));
      expect(-1.0, greaterThan(StudioRef.otherWidthHard));
    });

    test('all sub and no punch: the punch comes without more sub', () {
      final r = math.Random(4);
      final n = 20 * _sr;
      // Pink-ish noise over 150 Hz (no 80 Hz) and a loud 42 Hz tail.
      final hi = Float32List(2 * n), lo = Float32List(2 * n);
      var b0 = 0.0, b1 = 0.0, b2 = 0.0;
      for (var i = 0; i < n; i++) {
        final w = r.nextDouble() - 0.5;
        b0 = 0.99765 * b0 + w * 0.0990460;
        b1 = 0.96300 * b1 + w * 0.2965164;
        b2 = 0.57000 * b2 + w * 1.0526913;
        hi[2 * i] = hi[2 * i + 1] = 0.2 * (b0 + b1 + b2 + w * 0.1848);
        lo[2 * i] = lo[2 * i + 1] = 0.9 * math.sin(2 * math.pi * 42 * i / _sr);
      }
      final other = filterStereo(hi, [
        Biquad.highpass(180, _sr),
        Biquad.highpass(180, _sr),
        Biquad.highpass(180, _sr),
      ]);
      final z = Float32List(2 * n);
      final p = planTone([lo, z, other, z], _sr, dance: true, hardDance: true);
      expect(p.correction[1], greaterThan(1));
      // The 80 Hz boost spills half way into the 40 Hz band: that band,
      // over its target already, comes down by at least the spill.
      expect(p.correction[0], lessThanOrEqualTo(-0.5 * p.correction[1] + 0.01));
    });
  });
}
