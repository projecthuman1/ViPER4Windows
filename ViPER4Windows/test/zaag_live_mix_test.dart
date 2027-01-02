// The editor's live sound: the edit without its kicks (the bed), and the
// live mix that plays the changed bars from it.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_live_mix.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

const _sr = 48000;

Float32List _noise(int frames, double amp, int seed) {
  final r = math.Random(seed);
  final x = Float32List(frames * 2);
  for (var i = 0; i < x.length; i++) {
    x[i] = amp * (2 * r.nextDouble() - 1);
  }
  return x;
}

/// A kick every half second.
Float32List _kicks(int frames) {
  final x = Float32List(frames * 2);
  for (var at = 0; at < frames; at += _sr ~/ 2) {
    for (var i = 0; i < _sr ~/ 5 && at + i < frames; i++) {
      final v = math.exp(-14 * i / _sr) * math.sin(2 * math.pi * 60 * i / _sr);
      x[2 * (at + i)] = x[2 * (at + i) + 1] = v;
    }
  }
  return x;
}

double _rms(Float32List x, int from, int to) {
  var e = 0.0;
  for (var i = 2 * from; i < 2 * to; i++) {
    e += x[i] * x[i];
  }
  return math.sqrt(e / (2 * (to - from)));
}

void main() {
  group('kicks turned up or down', () {
    final n = 6 * _sr;
    // The edit's kicks: brighter than those the preview makes, as the mix and
    // the master leave them.
    Float32List bright(Float32List x) {
      final out = Float32List(x.length), r = math.Random(5);
      for (var i = 0; i < x.length; i++) {
        out[i] = .5 * x[i] + .2 * x[i].abs() * (2 * r.nextDouble() - 1);
      }
      return out;
    }

    final kicks = _kicks(n), own = bright(kicks), bed = _noise(n, .05, 1);
    final render = Float32List.fromList([
      for (var i = 0; i < bed.length; i++) bed[i] + own[i],
    ]);
    KickHit at(double t, [double gain = 1, int bank = 1]) =>
        KickHit(t, gain, 0.3, 1, bank: bank);
    final was = [for (var k = 0; k < 12; k++) at(k / 2)];

    test('are the edit\'s own, only quieter', () {
      final live = ZaagLiveMix(render, bed)..calibrate(kicks);
      final now = [for (final h in was) at(h.t, .5)];
      final same = sameKicks(was, now, 2, 4);
      expect(same, [(from: 2.0, to: 4.0, level: .5)]);
      final x = live.joinKicks(same, live.madeKicks(2, 4)!, null, 2);
      var off = 0.0;
      for (var i = 0; i < 2 * 2 * _sr; i++) {
        off = math.max(off, (x[i] - .5 * own[4 * _sr + i]).abs());
      }
      expect(off, lessThan(1e-3));
      // At the level they had the edit is what it was.
      live.patch(
        2,
        4,
        live.joinKicks(
          sameKicks(was, was, 2, 4),
          live.madeKicks(2, 4)!,
          null,
          2,
        ),
        kickGain: 1,
      );
      for (var i = 4 * _sr; i < 8 * _sr; i += 7) {
        expect(live.out[i], closeTo(render[i], 1e-3));
      }
    });

    test('only what was changed is made anew', () {
      final now = [
        for (final h in was)
          if (h.t == 2.5) at(2.5, 1, 2) else if (h.t == 3) at(3.1) else h,
      ];
      expect(
        [for (final s in sameKicks(was, now, 2, 4)) (s.from, s.level)],
        // (From 3.0 on the kick that is gone there, then the one that came.)
        [(2.0, 1.0), (2.5, null), (3.5, 1.0)],
      );
      // One more, one less, one that is given the sine sub.
      expect(sameKicks(was, [...was, at(2.2)], 2, 2.5).last.level, isNull);
      expect(sameKicks(was, was.skip(5).toList(), 2, 2.5).first.level, isNull);
      expect(
        sameKicks(was, was, 2, 2.5, subNow: (_) => true).first.level,
        isNull,
      );
    });

    test('each at its own level, without a click between two', () {
      final live = ZaagLiveMix(render, bed)..calibrate(kicks);
      final same = [
        (from: 0.0, to: 1.0, level: 1.0),
        (from: 1.0, to: 2.0, level: .25),
        (from: 2.0, to: 3.0, level: null),
      ];
      final one = Float32List(2 * (3 * _sr + 1))
        ..fillRange(0, 2 * (3 * _sr + 1), 1);
      final x = live.joinKicks(same, one, Float32List.fromList(one), 0);
      expect([x[0], x[3 * _sr], x[5 * _sr]], [1, .25, 1]);
      for (var i = 2; i < x.length; i++) {
        expect((x[i] - x[i - 2]).abs(), lessThan(.006));
      }
    });

    test('a kick made anew has the tone of the others', () {
      final live = ZaagLiveMix(render, bed)..calibrate(kicks);
      final less = Float32List.fromList([
        for (var i = 0; i < own.length; i++) .8 * own[i] + .2 * kicks[i],
      ]);
      // (The same kicks, duller.)
      final dull = Float32List(own.length);
      for (var i = 2; i < own.length; i++) {
        dull[i] = dull[i - 2] + .45 * (less[i] - dull[i - 2]);
      }
      live
        ..gain = 1
        ..tune([(own, dull)]);
      final now = live.toned(Float32List.fromList(dull));
      expect(live.tone.every((x) => x.abs() <= 7), isTrue);
      expect(live.tone[7], greaterThan(3));
      // (Heard again there is next to nothing left to do.)
      live.tune([(own, now)]);
      expect(live.tone.take(8).every((x) => x.abs() < 1.5), isTrue);
    });
  });

  group('bars that changed', () {
    double barStart(int b) => 2.0 * b;

    test('a moved kick changes its bar only', () {
      final was = [
        const KickHit(0.5, 1, 0.3, 1),
        const KickHit(2.5, 1, 0.3, 1),
      ];
      final now = [
        const KickHit(0.5, 1, 0.3, 1),
        const KickHit(3.0, 1, 0.3, 1),
      ];
      final a = barKeys(was, 4, barStart, 8);
      final b = barKeys(now, 4, barStart, 8);
      expect(changedRuns(a, b), [(1, 2)]);
      expect(changedRuns(a, a), isEmpty);
    });

    test('a kick made longer changes the bars it now rings into', () {
      final was = [const KickHit(1.0, 1, 0.5, 1)];
      final now = [const KickHit(1.0, 1, 4.5, 1)];
      final a = barKeys(was, 4, barStart, 8);
      final b = barKeys(now, 4, barStart, 8);
      // (A kick is heard for 4 s at most unless it is a held one.)
      expect(changedRuns(a, b), [(0, 3)]);
    });

    test('a louder kick or another kick sound is a change', () {
      const h = KickHit(0.5, 1, 0.3, 1);
      expect(hitKey(h), isNot(hitKey(const KickHit(0.5, 0.8, 0.3, 1))));
      expect(hitKey(h), isNot(hitKey(const KickHit(0.5, 1, 0.3, 1, bank: 1))));
      expect(hitKey(h), hitKey(const KickHit(0.5, 1, 0.3, 1)));
    });
  });

  group('live mix', () {
    const frames = 6 * _sr;
    final bed = _noise(frames, 0.2, 1);
    final kicks = _kicks(frames);
    final render = Float32List(frames * 2);
    for (var i = 0; i < render.length; i++) {
      render[i] = bed[i] + 0.5 * kicks[i];
    }

    test('finds the level the kicks were mixed at', () {
      final live = ZaagLiveMix(render, bed)..calibrate(kicks);
      expect(live.gain, closeTo(0.5, 0.01));
      expect(live.fit, greaterThan(0.98));
    });

    test('plays the render until a stretch is patched, and again after a '
        'restore', () {
      final live = ZaagLiveMix(render, bed)..calibrate(kicks);
      expect(live.out, render);
      // No kicks from 2 s to 4 s.
      live.patch(2, 4, null);
      expect(
        _rms(live.out, 0, 2 * _sr),
        closeTo(_rms(render, 0, 2 * _sr), 1e-9),
      );
      expect(
        _rms(live.out, 2 * _sr + 2000, 4 * _sr - 2000),
        closeTo(_rms(bed, 2 * _sr + 2000, 4 * _sr - 2000), 2e-4),
      );
      expect(live.out[2 * 2 * _sr], render[2 * 2 * _sr]); // faded in
      expect(
        _rms(live.out, 4 * _sr, frames),
        closeTo(_rms(render, 4 * _sr, frames), 1e-9),
      );
      // The same kicks again: as the render.
      live.patch(
        2,
        4,
        Float32List.sublistView(kicks, 2 * 2 * _sr, 2 * 4 * _sr),
      );
      for (var i = 2 * 2 * _sr; i < 2 * 4 * _sr; i += 97) {
        expect(live.out[i], closeTo(render[i], 2e-3));
      }
      live.patch(2, 4, null);
      live.restore(2, 4);
      expect(live.out, render);
    });

    test('a loud patch stays under full scale', () {
      final live = ZaagLiveMix(render, bed)..gain = 8;
      live.patch(0, 6, kicks);
      for (final v in live.out) {
        expect(v.abs(), lessThanOrEqualTo(1.0));
      }
    });
  });

  group('the edit without its kicks', () {
    test('is the same mix, less the kicks', () {
      const bpm = 150.0, beat = 60 / bpm, bars = 16;
      final a = Analysis(
        bpm: bpm,
        beats: [for (var i = 0; i < bars * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(7, false, 0.8),
        barDb: List.filled(bars, -12.0),
        duration: bars * 4 * beat,
      );
      final o = ZaagOptions(
        ending: Ending.natural,
        structure: Structure.off,
        pauses: Pauses.off,
      );
      final plan = planKicks(a, 1, o);
      final n = (a.duration * zaagSampleRate).round();
      final kick = Float32List((0.2 * zaagSampleRate).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            math.exp(-12 * i / zaagSampleRate) *
            math.sin(2 * math.pi * 55 * i / zaagSampleRate);
      }
      Float32List song() {
        final r = math.Random(3);
        final x = Float32List(n * 2);
        for (var i = 0; i < x.length; i++) {
          x[i] = 0.2 * (2 * r.nextDouble() - 1);
        }
        return x;
      }

      final full = song(), bed = song();
      final s = renderZaag(full, zaagSampleRate, plan, (_) => kick, o);
      final b = renderZaag(
        bed,
        zaagSampleRate,
        plan,
        (_) => kick,
        o,
        bed: true,
      );
      expect(b.frames, s.frames);
      // What is left when the bed is taken off the edit is the kicks: it
      // lines up with the plan's hits, and the bed is the quieter of the
      // two.
      var onHit = 0.0, off = 0.0, nOn = 0, nOff = 0;
      final hitAt = <int>{
        for (final h in plan.hits) (h.t * zaagSampleRate).round(),
      };
      for (final at in hitAt) {
        for (var i = at + 200; i < at + 2000 && i < n; i++) {
          final d = full[2 * i] - bed[2 * i];
          onHit += d * d;
          nOn++;
        }
        // Just before the hit: the last one has rung out.
        for (var i = at - 1500; i < at - 200; i++) {
          if (i < 0) continue;
          final d = full[2 * i] - bed[2 * i];
          off += d * d;
          nOff++;
        }
      }
      expect(plan.hits, isNotEmpty);
      expect(onHit / nOn, greaterThan(20 * off / nOff));
      expect(_rms(bed, 0, n), lessThan(_rms(full, 0, n)));
    });

    test('plays the song as loud as the edit does, under a long kick too', () {
      const bpm = 160.0, beat = 60 / bpm;
      final barDb = [
        ...List.filled(8, -30.0),
        ...List.filled(16, -12.0),
        ...List.filled(8, -28.0),
      ];
      final a = Analysis(
        bpm: bpm,
        beats: [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: barDb,
        duration: barDb.length * 4 * beat,
      );
      final o = ZaagOptions();
      presetNamed(kHighStyle)!.apply(o);
      o.ending = Ending.natural;
      final plan = planKicks(a, 1, o, take: 1);
      final n = (a.duration * zaagSampleRate).round();
      final kick = Float32List((0.3 * zaagSampleRate).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            math.exp(-6 * i / zaagSampleRate) *
            math.sin(2 * math.pi * 55 * i / zaagSampleRate);
      }
      Float32List render({required bool bed, HoldMix mix = HoldMix.steady}) {
        final r = math.Random(3);
        final x = Float32List(n * 2);
        for (var i = 0; i < x.length; i++) {
          x[i] = 0.15 * (2 * r.nextDouble() - 1);
        }
        renderZaag(
          x,
          zaagSampleRate,
          plan,
          (_) => kick,
          o..holdMix = mix,
          bed: bed,
        );
        return x;
      }

      double db(Float32List x, double from, double to) =>
          20 *
          math.log(
            _rms(
              x,
              (from * zaagSampleRate).round(),
              (to * zaagSampleRate).round(),
            ),
          ) /
          math.ln10;
      final full = render(bed: false), bed = render(bed: true);
      // Before the first kick and after the last.
      for (final (from, to) in [(1.0, 5.5), (39.0, 46.0)]) {
        expect(plan.hits.where((h) => h.t > from - 1 && h.t < to), isEmpty);
        expect(db(bed, from, to), closeTo(db(full, from, to), 0.1));
      }
      // Under the long kicks: nothing of the song goes over them, so it is
      // not turned down.
      final classic = render(bed: true, mix: HoldMix.classic);
      var holds = 0;
      for (final h in plan.hits) {
        if (h.hold == null || h.maxLen < 0.8) continue;
        holds++;
        final from = h.t + 0.1, to = h.t + h.maxLen - 0.1;
        expect(db(bed, from, to), closeTo(db(classic, from, to), 0.3));
      }
      expect(holds, greaterThan(5));
    });

    test('no kick is left in it, in a build that is lifted either', () {
      // A dembow snare the kicks dip under (bright drops), and builds that
      // sag.
      const sr = zaagSampleRate, beat = 0.6;
      final barDb = [
        ...List.filled(8, -22.0),
        ...List.filled(12, -12.0),
        ...List.filled(8, -20.0),
        ...List.filled(12, -12.0),
        ...List.filled(4, -26.0),
      ];
      final a = Analysis(
        bpm: 60 / beat,
        beats: [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: barDb,
        duration: barDb.length * 4 * beat,
      );
      final o = ZaagOptions();
      presetNamed('Slowtempo')!.apply(o);
      final plan = planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: 1);
      final kick = Float32List((0.2 * sr).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            math.exp(-12 * i / sr) * math.sin(2 * math.pi * 55 * i / sr);
      }
      Float32List render(bool bed) {
        final x = Float32List((a.duration * sr).round() * 2);
        final hiss = math.Random(5);
        for (var i = 0; i < x.length ~/ 2; i++) {
          final t = i / sr;
          final db = barDb[math.min(barDb.length - 1, t ~/ (4 * beat))];
          var v = db > -13 ? 0.1 * (2 * hiss.nextDouble() - 1) : 0.0;
          for (final hz in const [220.0, 261.6, 329.6]) {
            for (var h = 1; h < 5; h++) {
              v += 0.05 / h * math.sin(2 * math.pi * hz * h * t + hz);
            }
          }
          x[2 * i] = x[2 * i + 1] = math.pow(10, (db + 12) / 20) * v;
        }
        renderZaag(
          x,
          sr,
          plan,
          (_) => kick,
          o,
          percFor: percKit(sr: sr),
          bed: bed,
        );
        return x;
      }

      // How much of the kick is in [x] at [t] (its first 100 ms).
      double left(Float32List x, double t) {
        final from = (t * sr).round();
        var dot = 0.0, own = 0.0;
        for (var i = 0; i < (0.1 * sr).round(); i++) {
          dot += kick[2 * i] * x[2 * (from + i)];
          own += kick[2 * i] * kick[2 * i];
        }
        return dot.abs() / own;
      }

      final full = render(false), bed = render(true);
      final inBuild = [
        for (final h in plan.hits)
          if (plan.builds.any((b) => h.t >= b.start && h.t < b.end)) h.t,
      ];
      expect(inBuild.length, greaterThan(8));
      for (final t in inBuild) {
        expect(left(full, t), greaterThan(0.005), reason: '$t');
        expect(left(bed, t), lessThan(0.05 * left(full, t)), reason: '$t');
      }
    });

    test('has its own file per edit, kept with the result', () {
      final x = liveBedFor(r'C:\Music\Song (Zaag Edit).mp3');
      expect(x, liveBedFor(r'c:\music\song (zaag edit).MP3'));
      expect(x, isNot(liveBedFor(r'C:\Music\Other (Zaag Edit).mp3')));
      expect(x, endsWith('.mp3'));
      expect(x, isNot(contains('Song')));
    });

    test('old live files are cleaned up, new ones stay', () {
      final dir = Directory.systemTemp.createTempSync('zaag_live');
      addTearDown(() => dir.deleteSync(recursive: true));
      final old = File('${dir.path}/a.mp3')..writeAsStringSync('x');
      final fresh = File('${dir.path}/b.mp3')..writeAsStringSync('x');
      final other = File('${dir.path}/c.txt')..writeAsStringSync('x');
      old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 9)));
      other.setLastModifiedSync(
        DateTime.now().subtract(const Duration(days: 9)),
      );
      cleanLiveBeds(dir.path);
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      expect(other.existsSync(), isTrue);
      expect(liveBedFor('x.mp3', dir: dir.path), startsWith(dir.path));
    });
  });
  group('pump under long kicks', () {
    Analysis song() {
      const bpm = 150.0, beat = 60 / bpm, bars = 64;
      return Analysis(
        bpm: bpm,
        beats: [for (var i = 0; i < bars * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: [
          ...List.filled(16, -30.0),
          ...List.filled(32, -12.0),
          ...List.filled(16, -28.0),
        ],
        duration: bars * 4 * beat,
      );
    }

    ZaagOptions style() {
      final o = ZaagOptions();
      presetNamed('Long zaag')!.apply(o);
      return o;
    }

    test('a sound profile: the parts play from the kicks of that kind, in the '
        'same places', () {
      final a = song();
      final blocks = blockStarts(a).length;
      final edits = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var i = 0; i < blocks; i++)
            i: const BlockEdit(sound: KickKind.hardstyle),
        },
      );
      final plain = planKicks(a, 1, style(), take: 1, banks: 3);
      // Without that kind's kicks in the render: the style's own.
      final waiting = planKicks(a, 1, style(), take: 1, banks: 3, edits: edits);
      expect(
        [for (final h in waiting.hits) hitKey(h)],
        [for (final h in plain.hits) hitKey(h)],
      );
      final plan = planKicks(
        a,
        1,
        style(),
        take: 1,
        banks: 3,
        otherBanks: {KickKind.hardstyle: 2},
        edits: edits,
      );
      expect(plan.hits.length, plain.hits.length);
      for (var i = 0; i < plan.hits.length; i++) {
        expect(plan.hits[i].t, plain.hits[i].t);
        if (plain.hits[i].bank < 0) continue;
        expect(plan.hits[i].bank, inInclusiveRange(3, 4));
      }
    });

    test('the song ducks on the beats a long kick holds, and is back up '
        'before the next', () {
      final a = song();
      final blocks = blockStarts(a).length;
      final edits = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var i = 0; i < blocks; i++) i: const BlockEdit(pump: true),
        },
      );
      final plain = planKicks(a, 1, style(), take: 1);
      final plan = planKicks(a, 1, style(), take: 1, edits: edits);
      // The kicks are the same: only the song moves.
      expect(
        [for (final h in plan.hits) hitKey(h)],
        [for (final h in plain.hits) hitKey(h)],
      );
      expect(LongPump.of(plain), isNull);
      final pump = LongPump.of(plan)!;
      final holds = [
        for (final h in plan.hits)
          if (h.hold != null) h,
      ];
      expect(holds, isNotEmpty);
      expect(pump.times, isNotEmpty);
      for (final t in pump.times) {
        // Inside a long kick, a whole beat after its hit or more.
        final h = holds.lastWhere((h) => h.t <= t);
        expect(t - h.t, greaterThan(0.9 * a.beatSec));
        expect(t, lessThan(h.t + h.maxLen));
        expect(pump.gainAt(t), closeTo(1 - LongPump.depth, 1e-6));
        expect(pump.gainAt(t - 0.02), greaterThan(0.95));
        expect(pump.gainAt(t + 0.5 * a.beatSec), greaterThan(0.85));
      }
      // Nothing between the long kicks.
      expect(pump.gainAt(0), 1);
      expect(pump.gainAt(a.duration - 0.01), 1);
    });

    test('is kept with the part\'s changes', () {
      const b = BlockEdit(pump: true);
      expect(b.isEmpty, isFalse);
      expect(BlockEdit.fromJson(b.toJson()).pump, isTrue);
      expect(BlockEdit.fromJson(const BlockEdit().toJson()).pump, isFalse);
      expect(b.copyWith(pump: false).isEmpty, isTrue);
    });
  });

  test('the live version is saved next to the edit', () {
    expect(
      liveExportFor(r'C:\Music\Song (Zaag Edit).mp3'),
      r'C:\Music\Song (Zaag Edit) (Live).mp3',
    );
    expect(liveExportFor(r'C:\My.Music\Song'), r'C:\My.Music\Song (Live).mp3');
  });
  group('chopping a long kick', () {
    test('every style: pieces in order, on the 16th grid, inside the kick', () {
      for (final style in ChopStyle.values) {
        for (final beats in [2.0, 3.75, 4.0, 7.75, 8.0]) {
          final p = chopPieces(style, beats);
          expect(p.length, greaterThanOrEqualTo(2), reason: '$style $beats');
          expect(p.first.at, 0);
          var end = 0.0;
          for (final x in p) {
            expect(x.at, greaterThanOrEqualTo(end - 1e-9));
            expect(x.len, greaterThanOrEqualTo(0.25));
            expect((x.at * 4 - (x.at * 4).round()).abs(), lessThan(1e-9));
            expect((x.len * 4 - (x.len * 4).round()).abs(), lessThan(1e-9));
            end = x.at + x.len;
          }
          expect(end, lessThanOrEqualTo(beats + 1e-9), reason: '$style $beats');
        }
        expect(chopPieces(style, 0.5), isEmpty);
      }
    });

    test('the styles are what they say', () {
      expect(chopPieces(ChopStyle.halves, 4), [
        (at: 0.0, len: 2.0),
        (at: 2.0, len: 2.0),
      ]);
      expect(chopPieces(ChopStyle.beats, 3).map((p) => p.at), [0, 1, 2]);
      expect(chopPieces(ChopStyle.stutter, 2).length, 4);
      // On / off: half a beat of silence after each piece.
      final gate = chopPieces(ChopStyle.gate, 4);
      expect(gate.map((p) => p.at), [0, 1, 2, 3]);
      expect(gate.every((p) => p.len == 0.5), isTrue);
      expect(chopPieces(ChopStyle.swing, 2).map((p) => p.len), [
        0.75,
        0.75,
        0.5,
      ]);
      // Speeds up: never a longer piece after a shorter one.
      final build = chopPieces(ChopStyle.build, 8);
      for (var i = 1; i < build.length; i++) {
        expect(build[i].len, lessThanOrEqualTo(build[i - 1].len));
      }
      expect(build.first.len, 4);
      expect(build.last.len, lessThanOrEqualTo(0.5));
      final tail = chopPieces(ChopStyle.tail, 4);
      expect(tail.first, (at: 0.0, len: 2.0));
      expect(tail.skip(1).every((p) => p.len == 0.5), isTrue);
    });
  });
}
