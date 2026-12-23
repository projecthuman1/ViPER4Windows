// Remix parts (zaag_remix.dart): chops of the song's own main line and
// synth parts in its key. The test song is synthesized: a sung-like tone
// in the centre, a wide pad and a bass.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart' show RemixSound;
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const _sr = 44100;
const _bpm = 150.0;
const _beat = 60 / _bpm;
const _bars = 80;
const _roots = [9, 5, 0, 7]; // A minor: Am F C G
const _sung = 440.0; // A4

/// The song: in bars 8-15 (a break: no bass) the centre sings syllables
/// (bursts of a rich tone on A4, the last of each bar held); a pad wide
/// in the stereo picture all through, a bass outside the break.
Float32List _song() {
  final frames = (_bars * 4 * _beat * _sr).round();
  final out = Float32List(2 * frames);
  for (var i = 0; i < frames; i++) {
    final t = i / _sr;
    final bar = (t / (4 * _beat)).floor();
    final root = 110 * math.pow(2, (_roots[bar % 4] - 9) / 12);
    // (The pad: a different detune in each ear, so it is not in the centre.)
    final l =
        0.08 * math.sin(2 * math.pi * 4 * root * 1.003 * t) +
        0.05 * math.sin(2 * math.pi * 6 * root * 1.004 * t + 1);
    final r =
        0.08 * math.sin(2 * math.pi * 4 * root * 0.997 * t + 2) +
        0.05 * math.sin(2 * math.pi * 6 * root * 0.996 * t + 3);
    final sings = bar >= 8 && bar < 16 || bar >= 48 && bar < 56;
    var m = sings ? 0.0 : 0.25 * math.sin(2 * math.pi * root / 2 * t);
    if (sings) {
      final x = t / _beat % 4; // beat of the bar
      // Syllables on beats 0, 0.5, 1, 1.5 (150 ms each), a vowel from 2.
      final step = x < 2 ? x % 0.5 : x - 2;
      final len = x < 2 ? 0.15 : 0.6;
      final s = step * _beat;
      if (s < len) {
        final e = math.min(1.0, s / 0.004) * math.min(1.0, (len - s) / 0.02);
        var v = 0.0;
        for (var h = 1; h <= 6; h++) {
          v += math.sin(2 * math.pi * _sung * h * t) / h;
        }
        m += 0.25 * e * v;
      }
    }
    out[2 * i] = l + m;
    out[2 * i + 1] = r + m;
  }
  return out;
}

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

ZaagPlan _plan(Analysis a, String style) {
  final o = ZaagOptions();
  presetNamed(style)!.apply(o);
  return planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: 0);
}

double _cents(double hz, double ref) => 1200 * math.log(hz / ref) / math.ln2;

/// The level of [x] (mono) at [hz], by a single-bin transform.
double _at(Float32List x, double hz) {
  var re = 0.0, im = 0.0;
  for (var i = 0; i < x.length; i++) {
    re += x[i] * math.cos(2 * math.pi * hz * i / _sr);
    im += x[i] * math.sin(2 * math.pi * hz * i / _sr);
  }
  return math.sqrt(re * re + im * im) / x.length;
}

void main() {
  late Float32List song;
  late Analysis a;
  setUpAll(() {
    final d = zaagTempDir('zaag_remix_parts_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
    song = _song();
    a = _analysis();
  });

  group('remix parts', () {
    test('the option is off by default and saved only when on', () {
      final o = ZaagOptions();
      expect(o.remixParts, isFalse);
      expect(o.toJson().containsKey('remixParts'), isFalse);
      o.remixParts = true;
      expect(ZaagOptions.fromJson(o.toJson()).remixParts, isTrue);
      expect(ZaagOptions.fromJson(const {}).remixParts, isFalse);
    });

    test('the voice estimate keeps the centre and drops the wide pad', () {
      final from = (8 * 4 * _beat * _sr).round();
      final to = (10 * 4 * _beat * _sr).round();
      final v = voiceEstimate(song, _sr, from, to);
      final mid = Float32List(to - from);
      for (var i = 0; i < mid.length; i++) {
        mid[i] = 0.5 * (song[2 * (from + i)] + song[2 * (from + i) + 1]);
      }
      // (Bar 8 plays A minor: the pad's lower note is 440 Hz times 1.003
      // and 0.997, its upper one near 660 Hz; the voice's third harmonic
      // is 1320 Hz.)
      double db(Float32List x, double hz) =>
          20 * math.log(_at(x, hz) + 1e-12) / math.ln10;
      final voiceKept = db(v, 1320) - db(mid, 1320);
      final padKept = db(v, 660 * 1.004) - db(mid, 660 * 1.004);
      expect(voiceKept, greaterThan(-6));
      expect(padKept, lessThan(voiceKept - 6));
    });

    test('the chops: two syllables, a vowel on its note, a phrase', () {
      final from = (8 * 4 * _beat * _sr).round();
      final to = (12 * 4 * _beat * _sr).round();
      final barFrames = (4 * _beat * _sr).round();
      final chops = findChops(
        voiceEstimate(song, _sr, from, to),
        _sr,
        seed: 5,
        barStarts: [for (var k = 0; k < 4; k++) k * barFrames],
        barFrames: barFrames,
      );
      expect(chops.syllables, hasLength(2));
      for (final s in chops.syllables) {
        final ms = 1000 * s.pcm.length / _sr;
        expect(ms, inInclusiveRange(60, 250));
        // (Faded at both ends: no click.)
        expect(s.pcm.first.abs(), lessThan(1e-3));
        expect(s.pcm.last.abs(), lessThan(1e-3));
      }
      expect(chops.vowel, isNotNull);
      expect(_cents(chops.vowel!.hz, _sung).abs(), lessThan(40));
      expect(1000 * chops.vowel!.pcm.length / _sr, greaterThanOrEqualTo(120));
      expect(chops.phrase, isNotNull);
      expect(chops.phrase!.pcm.length, barFrames);
    });

    test('a silent song gives no chops', () {
      final chops = findChops(Float32List(4 * _sr), _sr, seed: 1);
      expect(chops.all, isEmpty);
    });

    for (final style in zaagPresets.map((p) => p.name)) {
      test('$style: on the grid, in the key, and not too much', () {
        final plan = _plan(a, style);
        final parts = planRemixParts(song, _sr, a, plan, style, seed: 3)!;
        final again = planRemixParts(song, _sr, a, plan, style, seed: 3)!;
        expect(
          [for (final h in again.hits) (h.t, h.kind, h.midi)],
          [for (final h in parts.hits) (h.t, h.kind, h.midi)],
        );
        const scale = [9, 11, 0, 2, 4, 5, 7];
        final moves = <int, int>{};
        for (final h in parts.hits) {
          // A 32nd of the beat grid (the rolls' finest step).
          final x = h.t / _beat * 8;
          expect((x - x.round()).abs() * _beat / 8, lessThan(0.002));
          if (h.midi > 0) {
            expect(scale, contains(h.midi % 12), reason: '${h.kind} ${h.t}');
          }
          if (h.kind.synth) {
            expect(h.slice, -1);
          } else {
            expect(h.slice, inInclusiveRange(0, parts.slices.length - 1));
          }
          final inDrop = plan.kickSections.any(
            (s) => h.t >= s.start - 0.01 && h.t < s.end - 0.01,
          );
          if (inDrop &&
              (h.kind == RemixKind.chop ||
                  h.kind == RemixKind.deep ||
                  h.kind == RemixKind.high)) {
            final pair = (h.t / (8 * _beat)).floor();
            moves[pair] = (moves[pair] ?? 0) + 1;
          }
        }
        // One move per two bars (the 3-3-2 figure is one move of three).
        for (final n in moves.values) {
          expect(n, lessThanOrEqualTo(3));
        }
      });
    }

    test('Uptempo plays chops, Euphoric hardstyle a lead and a bass', () {
      final up = planRemixParts(
        song,
        _sr,
        a,
        _plan(a, 'Uptempo'),
        'Uptempo',
        seed: 3,
      )!;
      expect(up.slices, isNotEmpty);
      expect(up.hits.where((h) => h.kind == RemixKind.chop), isNotEmpty);
      expect(up.hits.where((h) => h.kind == RemixKind.roll), isNotEmpty);
      final eu = planRemixParts(
        song,
        _sr,
        a,
        _plan(a, 'Euphoric hardstyle'),
        'Euphoric hardstyle',
        seed: 3,
      )!;
      expect(eu.hits.where((h) => h.kind == RemixKind.lead), isNotEmpty);
      expect(eu.hits.where((h) => h.kind == RemixKind.bass), isNotEmpty);
    });

    test('every style plays a melody of its own kind', () {
      // The hard styles a screech lead, Terror rave stabs, Downtempo an
      // arp; the ones that had them keep theirs.
      for (final (style, kind, sound) in const [
        ('Uptempo', RemixKind.lead, RemixSound.screech),
        ('Rawstyle', RemixKind.lead, RemixSound.screech),
        ('Hard', RemixKind.lead, RemixSound.screech),
        ('Raw uptempo', RemixKind.lead, RemixSound.screech),
        ('Long zaag', RemixKind.lead, RemixSound.screech),
        ('Terror', RemixKind.stab, RemixSound.auto),
        ('Downtempo', RemixKind.arp, RemixSound.auto),
        ('Euphoric hardstyle', RemixKind.lead, RemixSound.auto),
        ('Latin zaag', RemixKind.dembow, RemixSound.auto),
      ]) {
        final p = planRemixParts(
          song,
          _sr,
          a,
          _plan(a, style),
          style,
          seed: 3,
        )!;
        final notes = p.hits.where((h) => h.kind == kind).toList();
        expect(notes, isNotEmpty, reason: style);
        expect(notes.every((h) => h.sound == sound), isTrue, reason: style);
        if (kind == RemixKind.lead) {
          // Every 8th of a lead bar plays: under the singing 7 dB down,
          // else in full.
          final bars = <int, int>{};
          for (final h in notes) {
            bars[h.bar] = (bars[h.bar] ?? 0) + 1;
            expect([1.0, kLeadUnderVoice], contains(h.gain), reason: style);
          }
          expect(bars.values.every((n) => n == 8), isTrue, reason: style);
        }
      }
    });

    test('the written tune: every melody style, in key, on the grid', () {
      for (final style in zaagPresets.map((p) => p.name)) {
        final plan = _plan(a, style);
        List<RemixHit> hits(MelodyWriting w) => planRemixParts(
          song,
          _sr,
          a,
          plan,
          style,
          seed: 3,
          writing: w,
        )!.hits;
        final now = hits(MelodyWriting.written);
        final was = hits(MelodyWriting.dice);
        for (final k in RemixKind.values) {
          // The same kinds of parts, only their notes differ.
          expect(
            now.any((h) => h.kind == k),
            was.any((h) => h.kind == k),
            reason: '$style $k',
          );
        }
        for (final h in now) {
          final x = h.t / _beat * 8;
          expect((x - x.round()).abs() * _beat / 8, lessThan(0.002));
          if (h.midi == 0) continue;
          expect(
            const [9, 11, 0, 2, 4, 5, 7],
            contains(h.midi % 12),
            reason: '$style ${h.kind} ${h.t}',
          );
        }
        // Room to breathe: fewer notes than one on every 8th.
        final leads = now.where((h) => h.kind == RemixKind.lead).toList();
        if (leads.isNotEmpty) {
          final bars = {for (final h in leads) h.bar}.length;
          expect(leads.length / bars, inInclusiveRange(1.5, 6), reason: style);
        }
        expect(
          {for (final h in now) '${h.key}:${h.slice}'}.length,
          now.length,
          reason: '$style: a note twice',
        );
      }
    });

    test('the added melody waits where a long kick sings high', () {
      for (final (style, kind) in const [
        ('Long zaag', RemixKind.lead),
        ('Terror', RemixKind.stab),
        ('Latin zaag', RemixKind.dembow),
      ]) {
        for (final w in MelodyWriting.values) {
          ZaagPlan made(HighZaag high, int take) {
            final o = ZaagOptions();
            presetNamed(style)!.apply(o);
            o
              ..longKicks = LongKicks.always
              ..highZaag = high;
            return planKicks(
              a,
              tempoPlanFor(a.bpm, o).kickRatio,
              o,
              take: take,
            );
          }

          Set<int> bars(ZaagPlan plan) => {
            for (final h in planRemixParts(
              song,
              _sr,
              a,
              plan,
              style,
              seed: 3,
              writing: w,
            )!.hits)
              if (h.kind == kind) h.bar,
          };
          final why = '$style ${w.name}';
          var waits = 0, plays = 0;
          for (var take = 1; take <= 4; take++) {
            final plan = made(HighZaag.some, take);
            // The bars a long kick sings in (from a beat on).
            final sung = <int>{
              for (final h in plan.hits)
                if (h.hold != null &&
                    h.hold!.high != HighTone.none &&
                    h.maxLen > _beat - 0.01)
                  for (
                    var b = ((h.t + 0.05) / (4 * _beat)).floor();
                    b * 4 * _beat < h.t + h.maxLen - 0.05;
                    b++
                  )
                    if (plan.kickSections.any(
                      (s) =>
                          b * 4 * _beat >= s.start - 0.05 &&
                          b * 4 * _beat < s.end - 0.05,
                    ))
                      b,
            };
            expect(sung, isNotEmpty, reason: '$why take $take');
            final own = bars(plan);
            expect(own.intersection(sung), isEmpty, reason: '$why take $take');
            // Elsewhere it plays on, and everywhere with no high kick.
            plays += own.length;
            waits += bars(made(HighZaag.off, take)).intersection(sung).length;
          }
          expect(plays, greaterThan(0), reason: why);
          expect(waits, greaterThan(0), reason: why);
        }
      }
    });

    test('no chop plays over the song\'s own singing', () {
      final plan = _plan(a, 'Uptempo');
      final parts = planRemixParts(song, _sr, a, plan, 'Uptempo', seed: 3)!;
      for (final h in parts.hits) {
        if (h.kind.synth || h.kind == RemixKind.echo) continue;
        final bar = (h.t / (4 * _beat)).floor();
        final x = h.t / _beat % 4;
        final sung = (bar >= 8 && bar < 16 || bar >= 48 && bar < 56) && x < 3.4;
        if (h.kind == RemixKind.roll || h.kind == RemixKind.swell) continue;
        expect(sung, isFalse, reason: '${h.kind} bar $bar beat $x');
      }
    });

    test('the track: nothing under the kicks, every note on its pitch', () {
      final plan = _plan(a, 'Euphoric hardstyle');
      final parts = planRemixParts(
        song,
        _sr,
        a,
        plan,
        'Euphoric hardstyle',
        seed: 3,
        cents: 20,
      )!;
      final frames = song.length ~/ 2;
      final track = buildRemixTrack(parts, frames, _sr);
      var peak = 0.0;
      for (final v in track) {
        expect(v.isFinite, isTrue);
        peak = math.max(peak, v.abs());
      }
      expect(peak, greaterThan(0.01));
      // The low end of a drop bar with the bass part: 60 Hz and 90 Hz far
      // under the part's own note.
      final bass = parts.hits.firstWhere((h) => h.kind == RemixKind.bass);
      final f0 = (bass.t * _sr).round();
      final seg = Float32List((0.2 * _sr).round());
      for (var i = 0; i < seg.length; i++) {
        seg[i] = track[2 * (f0 + i)];
      }
      final note = _at(seg, remixHz(bass.midi, 20));
      expect(remixHz(bass.midi, 20), greaterThan(150));
      expect(_at(seg, 60), lessThan(note / 30));
      expect(_at(seg, 90), lessThan(note / 10));
      // Each synth's note, alone: within 15 cents of where it belongs.
      for (final k in [RemixKind.lead, RemixKind.pad, RemixKind.dembow]) {
        final hz = remixHz(64, 20);
        final x = remixSynth(k, hz, 0.4, _sr);
        final p = framePitch(x, _sr).where((v) => v > 0).toList()..sort();
        expect(p, isNotEmpty, reason: '$k');
        expect(_cents(p[p.length ~/ 2], hz).abs(), lessThan(15), reason: '$k');
      }
    });

    test('the vowel melody lands on the note asked for', () {
      final from = (8 * 4 * _beat * _sr).round();
      final to = (12 * 4 * _beat * _sr).round();
      final chops = findChops(voiceEstimate(song, _sr, from, to), _sr, seed: 5);
      final vowel = chops.vowel!;
      final parts = RemixParts(
        [const RemixHit(0.5, 0.3, RemixKind.melody, slice: 0, midi: 72)],
        [vowel],
        0.1,
        0,
      );
      final track = buildRemixTrack(parts, _sr * 2, _sr);
      final seg = Float32List((0.25 * _sr).round());
      for (var i = 0; i < seg.length; i++) {
        seg[i] = track[2 * ((0.52 * _sr).round() + i)];
      }
      final p = framePitch(seg, _sr).where((v) => v > 0).toList()..sort();
      expect(p, isNotEmpty);
      expect(_cents(p[p.length ~/ 2], remixHz(72, 0)).abs(), lessThan(15));
    });

    test('adding the parts changes the song only when there are some', () {
      final plan = _plan(a, 'Uptempo');
      final x = Float32List.fromList(song);
      final n = addRemixParts(x, _sr, a, plan, 'Uptempo', seed: 3);
      expect(n, greaterThan(0));
      var diff = 0.0;
      for (var i = 0; i < x.length; i += 97) {
        diff = math.max(diff, (x[i] - song[i]).abs());
      }
      expect(diff, greaterThan(0.01));
    });
  });
}
