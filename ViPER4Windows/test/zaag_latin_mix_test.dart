// The Latin zaag mix: the sine sub under a slow kick (and the kick pool
// that prefers kicks with an early sub and a small 1-4 kHz top), the
// snare that stands over a bright song, the lead-in snares only over an
// audible song, and the held, breathing sidechain shape. All of it only
// where the Latin preset (or percussion) turns it on.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
const _sr = 44100;

/// A 2nd-order Butterworth high- or low-pass, as a function.
double Function(double) _bq(double f, int sr, {required bool high}) {
  final w = 2 * math.pi * f / sr,
      c = math.cos(w),
      al = math.sin(w) / math.sqrt2;
  final a0 = 1 + al;
  final b0 = (high ? (1 + c) / 2 : (1 - c) / 2) / a0;
  final b1 = (high ? -(1 + c) : 1 - c) / a0;
  final b2 = b0, a1 = -2 * c / a0, a2 = (1 - al) / a0;
  var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
  return (x) {
    final y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1;
    x1 = x;
    y2 = y1;
    y1 = y;
    return y;
  };
}

/// [x]'s sub (under 90 Hz) per 20 ms window, in dB under its loudest
/// window, over the first [n] windows.
List<double> _subProfile(Float32List x, {int n = 12}) {
  final f1 = _bq(90, _sr, high: false), f2 = _bq(90, _sr, high: false);
  final w = (0.02 * _sr).round();
  final frames = x.length ~/ 2;
  final p = <double>[];
  for (var k = 0; k * w < frames; k++) {
    var s = 0.0;
    for (var i = k * w; i < math.min(frames, (k + 1) * w); i++) {
      final v = f2(f1((x[2 * i] + x[2 * i + 1]) / 2));
      s += v * v;
    }
    p.add(s);
  }
  final mx = p.reduce(math.max);
  return [for (final v in p.take(n)) 10 * math.log(v / mx + 1e-15) / math.ln10];
}

/// [out] (kickSubLayer of [k], tail note [f0]): the worst cycle of its
/// sub from 30 ms to the handover, in cents off [f0], and its sub level
/// over the attack (to 3 cycles past the handover) against [k]'s, in dB.
/// The sub is [k]'s low end as kickSubLayer splits it (under 1.5 times the
/// note, zero phase) plus the layer's change, so the kick's own body above
/// it doesn't count. [startLevel]: where the layer starts after the hit,
/// the kick's own low end there against its loudest (0 at the hit).
({double worstCents, double levelDb, double startLevel}) _subMeasure(
  Float32List k,
  Float32List out,
  double f0,
) {
  final n = k.length ~/ 2;
  final fc = (1.5 * f0).clamp(55.0, 260.0);
  final own = Float64List(n);
  for (var i = 0; i < n; i++) {
    own[i] = (k[2 * i] + k[2 * i + 1]) * 0.5;
  }
  for (var pass = 0; pass < 2; pass++) {
    final f1 = _bq(fc, _sr, high: false), f2 = _bq(fc, _sr, high: false);
    for (var j = 0; j < n; j++) {
      final i = pass == 0 ? j : n - 1 - j;
      own[i] = f2(f1(own[i]));
    }
  }
  final sub = Float64List(n);
  var tx = 0, i0 = -1;
  var ownPeak = 0.0;
  for (var i = 0; i < n; i++) {
    final d = ((out[2 * i] + out[2 * i + 1]) - (k[2 * i] + k[2 * i + 1])) / 2;
    sub[i] = own[i] + d;
    if (d != 0) {
      tx = i;
      if (i0 < 0) i0 = i;
    }
    if (i < _sr ~/ 2) ownPeak = math.max(ownPeak, own[i].abs());
  }
  final zs = <double>[];
  for (var i = 1; i <= tx; i++) {
    if (sub[i - 1] < 0 && sub[i] >= 0) {
      zs.add(i - sub[i] / (sub[i] - sub[i - 1]));
    }
  }
  var worst = 0.0;
  for (var j = 0; j + 1 < zs.length; j++) {
    if (zs[j] < 0.03 * _sr) continue;
    final c = 1200 * math.log(_sr / (zs[j + 1] - zs[j]) / f0) / math.ln2;
    if (c.abs() > worst.abs()) worst = c;
  }
  final w = math.min(n, tx + (3 * _sr / f0).round());
  var eOut = 0.0, eIn = 0.0;
  for (var i = 0; i < w; i++) {
    eOut += sub[i] * sub[i];
    eIn += own[i] * own[i];
  }
  return (
    worstCents: worst,
    levelDb: 10 * math.log(eOut / eIn) / math.ln10,
    startLevel: i0 > 1 && ownPeak > 0 ? own[i0].abs() / ownPeak : 0.0,
  );
}

/// A slow kick at [_sr]: a 1.5 kHz click, and a 50 Hz body that is full
/// from the hit ([lateMs] 0) or swells in over [lateMs], ringing on.
Float32List _slowKick({double lateMs = 0, double click = 0.3}) {
  final n = (0.8 * _sr).round();
  final k = Float32List(2 * n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    // The body falls onto 50 Hz from a little above.
    ph += 2 * math.pi * 50 * (1 + 0.6 * math.exp(-t / 0.01)) / _sr;
    final swell = lateMs <= 0
        ? 1.0
        : math.min(1.0, math.pow(t / (lateMs / 1000), 2).toDouble());
    final v =
        0.8 * swell * math.exp(-t * 2) * math.sin(ph) +
        click * math.exp(-t * 60) * math.sin(2 * math.pi * 1500 * t);
    k[2 * i] = k[2 * i + 1] = v;
  }
  return k;
}

void main() {
  group('options', () {
    test('the sine sub and the duck shape: saved, read back, defaults', () {
      final o = ZaagOptions()
        ..kickSub = true
        ..pump = Pump.hold;
      final back = ZaagOptions.fromJson(o.toJson());
      expect(back.kickSub, isTrue);
      expect(back.pump, Pump.hold);
      // Old settings (without the keys) and unknown values: off, quick.
      final old = o.toJson()
        ..remove('kickSub')
        ..remove('pump');
      expect(ZaagOptions.fromJson(old).kickSub, isFalse);
      expect(ZaagOptions.fromJson(old).pump, Pump.quick);
      expect(
        ZaagOptions.fromJson(o.toJson()..['pump'] = 'bouncy').pump,
        Pump.quick,
      );
    });

    test('only the Latin zaag preset turns them on', () {
      for (final p in zaagPresets) {
        final o = preset(p.name);
        final latin = p.name == 'Latin zaag';
        expect(o.kickSub, latin, reason: p.name);
        // (Long zaag's kicks hold for beats: its pump holds with them.)
        final hold = latin || p.name == 'Long zaag';
        expect(o.pump, hold ? Pump.hold : Pump.quick, reason: p.name);
      }
    });

    test('a plan marks the parts that take them, and only those', () {
      final a = steadySong(110, [
        ...List.filled(8, -30.0),
        ...List.filled(32, -10.0),
        ...List.filled(8, -30.0),
      ]);
      final latin = planFor(a, preset('Latin zaag'));
      expect(latin.subSpans, isNotEmpty);
      expect(latin.holdSpans, isNotEmpty);
      for (final h in latin.hits) {
        if (latin.kickSections.any((s) => h.t >= s.start && h.t < s.end)) {
          expect(
            latin.subSpans.any((s) => h.t >= s.start && h.t < s.end),
            isTrue,
          );
        }
      }
      for (final name in ['Uptempo', 'Slowtempo', 'Zaagahton']) {
        final p = planFor(a, preset(name));
        expect(p.subSpans, isEmpty, reason: name);
        expect(p.holdSpans, isEmpty, reason: name);
      }
    });
  });

  group('the sine sub', () {
    test('a late sub comes in full within 25 ms of the hit', () {
      final k = _slowKick(lateMs: 160);
      final before = _subProfile(k);
      // (The kick as it is: still 10 dB short after 40 ms.)
      expect(before[1], lessThan(-10));
      final out = kickSubLayer(k, _sr);
      final after = _subProfile(out);
      // The window 20-40 ms and every one after it within 6 dB of the
      // loudest.
      for (var w = 1; w < after.length; w++) {
        expect(after[w], greaterThan(-6), reason: 'window $w: $after');
      }
      expect(after[0], greaterThan(-9), reason: '$after');
    });

    test('a kick with its sub from the hit on is left as it is', () {
      final k = _slowKick();
      final out = kickSubLayer(k, _sr);
      final a = _subProfile(k), b = _subProfile(out);
      for (var w = 0; w < a.length; w++) {
        expect(b[w], closeTo(a[w], 1.5), reason: 'window $w: $a / $b');
      }
    });

    test('no click: the layer starts and hands over smoothly, no clipping', () {
      final k = _slowKick(lateMs: 160);
      final out = kickSubLayer(k, _sr);
      var jump = 0.0, peakIn = 0.0, peakOut = 0.0;
      for (var i = 1; i < k.length ~/ 2; i++) {
        // The layer alone (out less the kick): a smooth low sine.
        final d0 = out[2 * (i - 1)] - k[2 * (i - 1)];
        final d1 = out[2 * i] - k[2 * i];
        jump = math.max(jump, (d1 - d0).abs());
        peakIn = math.max(peakIn, k[2 * i].abs());
        peakOut = math.max(peakOut, out[2 * i].abs());
      }
      expect(out.every((v) => v.isFinite), isTrue);
      // A 0.8 sine at up to 80 Hz moves at most ~0.01 a sample.
      expect(jump, lessThan(0.015));
      expect(peakOut, lessThan(math.max(1.0, peakIn * 1.5)));
      // A sound without a ringing low end is left alone.
      final clap = Float32List(2 * 8000);
      final rnd = math.Random(3);
      for (var i = 0; i < clap.length; i++) {
        clap[i] = (rnd.nextDouble() * 2 - 1) * math.exp(-i / 4000);
      }
      expect(identical(kickSubLayer(clap, _sr), clap), isTrue);
    });

    // Every installed kick, tuned to each of the 12 notes: the sub the
    // layer builds (the kick's own low end, as kickSubLayer splits it, with
    // the layer's change on it) rings on the kick's tail note from 30 ms to
    // the handover, within 20 cents, and it never takes sub level away
    // (the sine pushes with the kick's own low end, never against it). A
    // layer that starts after the hit starts where the kick's own low end
    // is near a zero crossing (never cut off mid-swing).
    const kickDir = r'C:\Program Files\ViPER4Windows\kicks';
    final haveKicks =
        File(_ffmpeg).existsSync() && Directory(kickDir).existsSync();
    test(
      'every installed kick: the attack on the note, no cancellation',
      () async {
        final files =
            Directory(kickDir)
                .listSync()
                .whereType<File>()
                .where((f) => f.path.toLowerCase().endsWith('.wav'))
                .toList()
              ..sort((a, b) => a.path.compareTo(b.path));
        expect(files, isNotEmpty);
        var layered = 0;
        final bad = <String>[];
        for (final f in files) {
          final name = f.uri.pathSegments.last.replaceAll(
            RegExp(r'\.wav$', caseSensitive: false),
            '',
          );
          final raw = await decodeFile(_ffmpeg, f.path, sr: _sr, channels: 2);
          final pc = keyFromName(name) ?? detectKickKey(raw, _sr);
          if (pc == null) continue;
          for (var t = 0; t < 12; t++) {
            final k = prepareKick(raw, kickTuning(pc, t));
            final f0 = kickTailHz(k, _sr);
            if (f0 == null) continue;
            final out = kickSubLayer(k, _sr);
            if (identical(out, k)) continue;
            layered++;
            final m = _subMeasure(k, out, f0);
            if (m.worstCents.abs() > 20 ||
                m.levelDb < 0 ||
                m.startLevel > 0.2) {
              bad.add(
                '$name -> $t: ${m.worstCents.toStringAsFixed(1)} c, '
                '${m.levelDb.toStringAsFixed(2)} dB, starts at '
                '${m.startLevel.toStringAsFixed(2)} of its low end',
              );
            }
          }
        }
        expect(layered, greaterThan(0));
        expect(bad, isEmpty, reason: bad.take(20).join('\n'));
      },
      skip: haveKicks ? false : 'no installed kicks or ffmpeg',
      timeout: const Timeout(Duration(minutes: 20)),
    );
  });

  group('the Latin kick pool', () {
    test('clean kicks first, wider ones before gritty, gritty as a last '
        'resort', () async {
      Future<bool> gritty(String k) async => k.startsWith('g');
      expect(
        await cleanKicksFirst(['g1', 'c1', 'c2', 'g2'], gritty, poolSize: 3),
        ['c1', 'c2'],
      );
      expect(
        await cleanKicksFirst(
          ['g1', 'c1', 'g2'],
          gritty,
          poolSize: 3,
          wider: ['g3', 'c9', 'c8'],
        ),
        ['c1', 'c9', 'c8'],
      );
      // A wider kick whose top rubs stays out.
      expect(
        await cleanKicksFirst(
          ['g1', 'c1'],
          gritty,
          poolSize: 2,
          wider: ['c9', 'c8'],
          rubs: (k) async => k == 'c9',
        ),
        ['c1', 'c8'],
      );
      // Only one clean kick for a pool of three: the gritty ones follow.
      expect(await cleanKicksFirst(['g1', 'c1', 'g2'], gritty, poolSize: 3), [
        'c1',
        'g1',
        'g2',
      ]);
      expect(await cleanKicksFirst(['g1', 'c1'], gritty, poolSize: 1), ['c1']);
    });

    test('a late-sub or bright-topped kick reads gritty', () {
      // A small top: clean, late sub or not (the sine sub fills that in).
      expect(kickGritty(_slowKick(), _sr), isFalse);
      expect(kickGritty(_slowKick(lateMs: 160), _sr), isFalse);
      // A top as loud as the sub: gritty.
      expect(kickGritty(_slowKick(click: 6), _sr), isTrue);
      // A brighter top: fine over an early sub, gritty over a late one.
      expect(kickGritty(_slowKick(click: 2), _sr), isFalse);
      expect(kickGritty(_slowKick(lateMs: 160, click: 2), _sr), isTrue);
    });

    final kickDir = Directory(r'C:\Program Files\ViPER4Windows\kicks');
    final noKicks = !kickDir.existsSync() || !File(_ffmpeg).existsSync();
    test(
      'the installed slow kicks: 01 B, 11 F# and 12 G# (late sub or a '
      'gritty top) out, 02, 03, 04 and 10 in',
      () async {
        final slow = {
          for (final f in kickDir.listSync(recursive: true))
            if (f is File &&
                RegExp(r'^Slow Kick \d\d').hasMatch(f.uri.pathSegments.last))
              f.uri.pathSegments.last.substring(0, 'Slow Kick 00'.length):
                  f.path,
        };
        final gritty = <String>[];
        for (final MapEntry(key: name, value: path) in slow.entries) {
          final x = await decodeFile(
            _ffmpeg,
            path,
            sr: zaagSampleRate,
            channels: 2,
          );
          if (kickGritty(x, zaagSampleRate)) gritty.add(name);
        }
        for (final n in ['01', '11', '12']) {
          expect(gritty, contains('Slow Kick $n'));
        }
        for (final n in ['02', '03', '04', '10']) {
          expect(gritty, isNot(contains('Slow Kick $n')));
        }
      },
      skip:
          noKicks ||
          !File(
            '${kickDir.path}${Platform.pathSeparator}Slow Kick 12 G#.wav',
          ).existsSync(),
    );
  });

  group('the snare', () {
    test('lifted toward the bed by at most a few dB, never down', () {
      expect(snareLiftDb(-30, -40), 0);
      expect(snareLiftDb(-30, -33), closeTo(1.5, 1e-9));
      expect(snareLiftDb(-30, -20), kSnareLiftMaxDb);
      expect(kSnareLiftMaxDb, lessThanOrEqualTo(6));
    });

    test('the presence boost lifts 1.2-3 kHz, not the body', () {
      final n = _sr;
      double gainAt(double hz) {
        final x = Float32List(2 * n);
        for (var i = 0; i < n; i++) {
          x[2 * i] = x[2 * i + 1] = math.sin(2 * math.pi * hz * i / _sr);
        }
        final y = snareBright(x, 1, _sr);
        var px = 0.0, py = 0.0;
        for (var i = n ~/ 2; i < n; i++) {
          px += x[2 * i] * x[2 * i];
          py += y[2 * i] * y[2 * i];
        }
        return 10 * math.log(py / px) / math.ln10;
      }

      expect(gainAt(1900), closeTo(6, 0.2));
      expect(gainAt(1300), greaterThan(4));
      expect(gainAt(2800), greaterThan(4));
      expect(gainAt(200), lessThan(1));
    });
  });

  group('render', () {
    const sr = 22050;
    final a = steadySong(110, [
      ...List.filled(8, -30.0),
      ...List.filled(32, -10.0),
      ...List.filled(8, -30.0),
    ]);
    Float32List kick() {
      final k = Float32List((0.4 * sr).round() * 2);
      for (var i = 0; i < k.length ~/ 2; i++) {
        final t = i / sr;
        k[2 * i] = k[2 * i + 1] =
            math.exp(-t * 6) * math.sin(2 * math.pi * 50 * t);
      }
      return k;
    }

    /// [x]'s band [lo]-[hi] Hz (4th order each side), as power per frame.
    Float64List band(Float32List x, double lo, double hi) {
      final f = [
        _bq(lo, sr, high: true),
        _bq(lo, sr, high: true),
        _bq(hi, sr, high: false),
        _bq(hi, sr, high: false),
      ];
      final n = x.length ~/ 2;
      final y = Float64List(n);
      for (var i = 0; i < n; i++) {
        var v = (x[2 * i] + x[2 * i + 1]) / 2;
        for (final g in f) {
          v = g(v);
        }
        y[i] = v * v;
      }
      return y;
    }

    double dbOver(Float64List p, List<double> times, double at, double len) {
      var s = 0.0;
      var c = 0;
      for (final t in times) {
        final i0 = ((t + at) * sr).round();
        for (var i = i0; i < i0 + (len * sr).round() && i < p.length; i++) {
          s += p[i];
          c++;
        }
      }
      return 10 * math.log(s / math.max(1, c) + 1e-15) / math.ln10;
    }

    test('the held duck: down for a 16th and more, back by the next beat; '
        'the quick one is half back up by 120 ms', () {
      // A steady 1 kHz tone (no kick energy there).
      final n = (a.duration * sr).round();
      final tone = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        tone[2 * i] = tone[2 * i + 1] =
            0.2 * math.sin(2 * math.pi * 1000 * i / sr);
      }
      final shape = <Pump, List<double>>{};
      for (final pump in Pump.values) {
        final o = preset('Latin zaag')
          ..perc = Percussion.off
          // (The preset's vocal lift on: the held duck still takes the
          // mids all the way down.)
          ..pump = pump;
        final plan = planFor(a, o);
        final x = Float32List.fromList(tone);
        renderZaag(x, sr, plan, (_) => kick(), o);
        // Beat kicks with a whole beat to themselves.
        final hs = plan.hits;
        final beats = [
          for (var i = 0; i + 1 < hs.length; i++)
            if (hs[i].duck > 0 &&
                hs[i + 1].t - hs[i].t > 0.95 * plan.kickBeat &&
                plan.kickSections.any(
                  (s) => hs[i].t > s.start + 1 && hs[i + 1].t < s.end,
                ))
              hs[i].t,
        ];
        expect(beats.length, greaterThan(20), reason: pump.name);
        final p = band(x, 700, 1500);
        final ref = dbOver(p, beats, plan.kickBeat - 0.04, 0.02);
        shape[pump] = [
          for (final ms in [60, 120, 350])
            dbOver(p, beats, ms / 1000 - 0.005, 0.01) - ref,
        ];
      }
      final hold = shape[Pump.hold]!, quick = shape[Pump.quick]!;
      // The reference: about -8.6 dB at 60 ms and -6.8 at 120 ms.
      expect(hold[0], lessThan(-6), reason: '$hold');
      expect(hold[1], lessThan(-5), reason: '$hold');
      expect(hold[2], greaterThan(hold[1] + 2), reason: '$hold');
      expect(quick[1], greaterThan(hold[1] + 2), reason: '$quick / $hold');
    });

    test('the snare stands over a bright song (brightened, lifted, the song '
        'dipped under it), but the limiter never rides it', () {
      final o = preset('Slowtempo')
        ..setKickTempo(110)
        ..perc = Percussion.dembow;
      final plan = planFor(a, o);
      final n = (a.duration * sr).round();
      final rnd = math.Random(9);
      final hp = _bq(1200, sr, high: true), lp = _bq(3000, sr, high: false);
      final song = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        final loud = plan.kickSections.any((s) => t >= s.start && t < s.end);
        // A bright song: loud 1.2-3 kHz noise in the drop.
        final v = lp(hp(rnd.nextDouble() * 2 - 1)) * (loud ? 0.5 : 0.03);
        song[2 * i] = song[2 * i + 1] =
            v + 0.2 * math.sin(2 * math.pi * 55 * t);
      }
      final kicks = Float32List.fromList(song);
      renderZaag(kicks, sr, plan, (_) => kick(), o);
      final x = Float32List.fromList(song);
      final s = renderZaag(
        x,
        sr,
        plan,
        (_) => kick(),
        o,
        percFor: percKit(sr: sr),
      );
      expect(s.percHits, greaterThan(0));
      expect(x.every((v) => v.isFinite && v.abs() <= 1), isTrue);
      final snares = [
        for (final h in plan.perc)
          if (h.voice == PercVoice.snare &&
              plan.kickSections.any((s) => h.t > s.start && h.t < s.end))
            h.t,
      ];
      final pw = band(x, 1200, 3000), pk = band(kicks, 1200, 3000);
      // The snare's steps over the same steps without it.
      final up = dbOver(pw, snares, 0, 0.06) - dbOver(pk, snares, 0, 0.06);
      expect(up, greaterThan(2), reason: '$up');
      // The kicks' sub right after the snares between the kicks, against
      // right before them: as it falls without the snare (a snare past the
      // kicks' peaks would have the limiter duck the whole mix on it).
      final off = [
        for (final t in snares)
          if (!plan.hits.any((h) => (h.t - t).abs() < 0.08)) t,
      ];
      expect(off.length, greaterThan(8));
      double fall(Float64List p) =>
          dbOver(p, off, 0.005, 0.02) - dbOver(p, off, -0.025, 0.02);
      final dip = fall(band(x, 30, 90)) - fall(band(kicks, 30, 90));
      expect(dip, greaterThan(-0.5), reason: '$dip');
      // The user's percussion level still goes on top (the lift never
      // makes up for a snare turned down).
      final quiet = Float32List.fromList(song);
      renderZaag(
        quiet,
        sr,
        plan,
        (_) => kick(),
        ZaagOptions.fromJson(o.toJson())..percDb = -6,
        percFor: percKit(sr: sr),
      );
      final upQuiet =
          dbOver(band(quiet, 1200, 3000), snares, 0, 0.06) -
          dbOver(pk, snares, 0, 0.06);
      expect(upQuiet, lessThan(up - 1.5), reason: '$upQuiet / $up');
    });
  });

  group('lead-in snares', () {
    // A drop from 10 s to 30 s, bars of 2 s; lead-in snares at 2-8 s.
    final secs = [const Section(10, 30)];
    final hits = [
      for (final t in [2.0, 4.0, 6.0, 8.0, 12.0, 14.0])
        PercHit(t, 1, PercVoice.snare),
    ];

    /// Noise at [dbAt] (dB, by time) for 32 s.
    Float32List song(double Function(double t) dbAt) {
      final rnd = math.Random(5);
      final x = Float32List(2 * 32 * _sr);
      for (var i = 0; i < x.length ~/ 2; i++) {
        final g = math.pow(10, dbAt(i / _sr) / 20).toDouble();
        x[2 * i] = x[2 * i + 1] = g * 0.3 * (rnd.nextDouble() * 2 - 1);
      }
      return x;
    }

    List<double> kept(Float32List m) => [
      for (final h in audibleLeadIns(hits, secs, m, _sr, 2.0)) h.t,
    ];

    test('over a song as loud as the drop: all of them', () {
      expect(kept(song((_) => 0)), [2, 4, 6, 8, 12, 14]);
    });

    test('over a quiet fade-in: none, the drop\'s own stay', () {
      expect(kept(song((t) => t < 10 ? -30 : 0)), [12, 14]);
    });

    test('from where the song comes within 15 dB of the drop', () {
      expect(kept(song((t) => t < 5 ? -30 : (t < 10 ? -8 : 0))), [
        6,
        8,
        12,
        14,
      ]);
    });
  });
}
