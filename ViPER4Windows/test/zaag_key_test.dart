// The key analyzer: the song's tuning, the bass in Hz, the key with its
// home note and changes, how sure each bar is, and what the planner makes
// of it (the safe-note ladder, fine kick tuning, the percussion's tuning).
// Synthetic songs with known keys, tunings, key changes and pedal parts;
// an A440 control whose plan the new measures leave exactly as it was.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_key.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart';

const _sr = 22050;

/// One bar of a synthetic song: a triad on [root] ([minor]), the bass on
/// [bass] (the root when null), or nothing tonal with [drumsOnly]; [sus]
/// plays root, fourth and fifth instead of a triad.
class SynthBar {
  final int root;
  final bool minor;
  final int? bass;
  final bool drumsOnly;
  final bool sus;
  const SynthBar(
    this.root, {
    this.minor = false,
    this.bass,
    this.drumsOnly = false,
    this.sus = false,
  });
}

/// The bars of a progression in [root] (major I IV V I or natural minor
/// i VI VII i), repeated [times].
List<SynthBar> progression(int root, bool minor, int times) => [
  for (var i = 0; i < times; i++)
    ...(minor
        ? [
            SynthBar(root, minor: true),
            SynthBar(root + 8),
            SynthBar(root + 10),
            SynthBar(root, minor: true),
          ]
        : [
            SynthBar(root),
            SynthBar(root + 5),
            SynthBar(root + 7),
            SynthBar(root),
          ]),
];

/// A song at 120 BPM (2 s bars, from 0.25 s): additive chords (root an
/// octave down, the triad over middle C, four harmonics each) [detune]
/// cents off A440, a sine bass [bassDetune] cents off (the chords' when
/// null), a swept kick on every beat and noise hats on the 8ths.
Float32List synthSong(
  List<SynthBar> bars, {
  double detune = 0,
  double? bassDetune,
  int seed = 3,
}) {
  const bar = 2.0, offset = 0.25;
  final n = ((bars.length * bar + offset + 1) * _sr).round();
  final x = Float32List(n);
  final rnd = math.Random(seed);
  double hz(num midi, double cents) =>
      440 * math.pow(2, (midi - 69 + cents / 100) / 12).toDouble();
  void tone(double f, double amp, int a, int b, {int harmonics = 4}) {
    for (var h = 1; h <= harmonics; h++) {
      final w = 2 * math.pi * f * h / _sr;
      if (f * h > _sr / 2 - 500) break;
      final g = amp / h;
      for (var i = a; i < b; i++) {
        final env = math.min(1.0, math.min(i - a, b - i) / (0.02 * _sr));
        x[i] += g * env * math.sin(w * i);
      }
    }
  }

  for (var k = 0; k < bars.length; k++) {
    final s = bars[k];
    final a = ((offset + k * bar) * _sr).round();
    final b = ((offset + (k + 1) * bar) * _sr).round();
    if (!s.drumsOnly) {
      final r = s.root % 12;
      final third = s.sus ? 5 : (s.minor ? 3 : 4);
      for (final m in [48 + r, 60 + r, 60 + r + third, 60 + r + 7]) {
        tone(hz(m, detune), 0.05, a, b);
      }
      final bp = (s.bass ?? s.root) % 12;
      final bm = 28 + ((bp - 4) % 12 + 12) % 12; // E1..D#2
      tone(hz(bm, bassDetune ?? detune), 0.22, a, b, harmonics: 2);
    }
    // Drums: a kick on each beat (150 -> 50 Hz sweep), hats on the 8ths.
    for (var q = 0; q < 8; q++) {
      final t0 = a + (q * bar / 8 * _sr).round();
      if (q.isEven) {
        var ph = 0.0;
        for (var i = 0; i < 0.25 * _sr && t0 + i < n; i++) {
          final t = i / _sr;
          ph += 2 * math.pi * (50 + 100 * math.exp(-t * 40)) / _sr;
          x[t0 + i] += 0.45 * math.exp(-t * 22) * math.sin(ph);
        }
      }
      for (var i = 0; i < 0.03 * _sr && t0 + i < n; i++) {
        x[t0 + i] +=
            0.06 * math.exp(-i / _sr * 120) * (rnd.nextDouble() * 2 - 1);
      }
    }
  }
  return x;
}

/// [a] as an older version saved it: none of the key analyzer's fields.
Analysis legacy(Analysis a) {
  final j = jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>
    ..removeWhere(
      (k, _) => const [
        'tuningCents',
        'barBassHz',
        'barBassStable',
        'barKey',
        'barKeyConf',
        'barRootConf',
        'keySure',
        'keyRunnerUp',
        'keyMargin',
        'barTopPcs',
      ].contains(k),
    );
  return Analysis.fromJson(j);
}

/// Cents from [a] to [b], folded into -600..600.
double centsBetween(double a, double b) {
  final c = 1200 * math.log(b / a) / math.ln2;
  return ((c + 600) % 1200 + 1200) % 1200 - 600;
}

void main() {
  group('tuning', () {
    test('a tone 37 cents flat reads -37, A440 reads 0 (strong)', () {
      for (final cents in [-37.0, 0.0, 25.0]) {
        final x = synthSong(progression(0, false, 4), detune: cents);
        final t = estimateTuning(x, _sr);
        expect(t.cents, closeTo(cents, 5), reason: '$cents');
        expect(t.strength, greaterThan(tuningMinStrength), reason: '$cents');
      }
    });

    test('guards: under 12 cents or weak, the tuning stays 0', () {
      expect(usableTuning((cents: 8, strength: 0.9)), 0);
      expect(usableTuning((cents: -11.9, strength: 0.9)), 0);
      expect(usableTuning((cents: -37, strength: 0.2)), 0);
      expect(usableTuning((cents: -37, strength: 0.5)), -37);
      // Noise has no tuning.
      final rnd = math.Random(1);
      final noise = Float32List.fromList([
        for (var i = 0; i < _sr * 20; i++) rnd.nextDouble() * 2 - 1,
      ]);
      expect(usableTuning(estimateTuning(noise, _sr)), 0);
    });
  });

  group('the key of a song', () {
    // Keys C, A minor, F#, Eb at A440, 37 cents flat and 25 sharp; C and
    // A minor also half a semitone off (either neighbour, with the tuning
    // to match).
    final cases = <(int, bool, double)>[
      for (final d in [0.0, -37.0, 25.0]) ...[
        (0, false, d),
        (9, true, d),
        (6, false, d),
        (3, false, d),
      ],
      (0, false, 50),
      (9, true, -50),
    ];
    for (final (root, minor, detune) in cases) {
      final name = '${noteNames[root]}${minor ? 'm' : ''} at $detune cents';
      test(name, () {
        final a = analyze(
          synthSong(progression(root, minor, 8), detune: detune),
          _sr,
        );
        // The pitch the analysis heard: its root in its tuning.
        final heard = a.key.root * 100 + a.tuningCents;
        expect(
          centsBetween(
            math.pow(2, heard / 1200).toDouble(),
            math.pow(2, (root * 100 + detune) / 1200).toDouble(),
          ).abs(),
          lessThan(6),
          reason: '${a.keySummary} (tuning ${a.tuningCents})',
        );
        expect(a.key.minor, minor, reason: a.keySummary);
        if (detune.abs() < 12) expect(a.tuningCents, 0);
        if (detune.abs() >= 12 && detune.abs() < 45) {
          expect(a.tuningCents, closeTo(detune, 5));
          expect(a.key.root, root);
        }
        expect(a.keySure, greaterThan(0.6), reason: a.keySummary);
        expect(a.barKey.toSet(), {keyCode(a.key.root, a.key.minor)});
        // The chord roots follow the progression.
        final want = progression(a.key.root, minor, 8);
        var right = 0;
        for (var b = 0; b < a.bars; b++) {
          final i = ((a.barStart(b) - 0.25) / 2).round();
          if (i >= 0 && i < want.length && a.barRoots[b] == want[i].root % 12) {
            right++;
          }
        }
        expect(right / a.bars, greaterThan(0.8), reason: a.keySummary);
      });
    }
  });

  group('key changes', () {
    for (final (from, to, minor) in [(0, 2, false), (9, 1, true)]) {
      test('${noteNames[from]}${minor ? 'm' : ''} to '
          '${noteNames[to]}${minor ? 'm' : ''} at bar 16, nowhere else', () {
        final a = analyze(
          synthSong([
            ...progression(from, minor, 4),
            ...progression(to, minor, 4),
          ]),
          _sr,
        );
        final changes = [
          for (var b = 1; b < a.bars; b++)
            if (a.barKey[b] != a.barKey[b - 1]) b,
        ];
        expect(changes, hasLength(1), reason: '${a.barKey}');
        // Song bar 16 starts at 32.25 s.
        final at = a.barStart(changes.single);
        expect((at - 32.25).abs(), lessThanOrEqualTo(4 * 2.0 + 0.1));
        expect(a.barKey.first, keyCode(from, minor));
        expect(a.barKey.last, keyCode(to, minor));
        // Away from the change both halves are sure of their key.
        for (var b = 0; b < a.bars; b++) {
          if ((a.barStart(b) - 32.25).abs() < 10) continue;
          expect(a.barKeyConf[b], greaterThan(keySureMin), reason: 'bar $b');
        }
      });
    }

    // A change to the parallel mode: the new part's scale set is another
    // key's (C minor is on Eb major's), but its home note is the song's.
    // (A minor to A major at A=431 Hz: at A440 the trusted profile key,
    // A minor, is kept on the song's best set, here A major's.)
    for (final (root, minor, detune) in [(0, false, 0.0), (9, true, -37.0)]) {
      final from = '${noteNames[root]}${minor ? 'm' : ''}';
      final to = '${noteNames[root]}${minor ? '' : 'm'}';
      test('$from to $to at bar 16 ($detune cents): the new part reads '
          '$to', () {
        final a = analyze(
          synthSong([
            ...progression(root, minor, 4),
            ...progression(root, !minor, 4),
          ], detune: detune),
          _sr,
        );
        expect(a.barKey.first, keyCode(root, minor), reason: '${a.barKey}');
        expect(a.barKey.last, keyCode(root, !minor), reason: '${a.barKey}');
        // Every bar reads one of the two keys (never the relative of the
        // new part's set), and the ambiguous bars' fallback root, the
        // bar key's tonic, stays the song's root.
        expect(a.barKey.toSet(), {keyCode(root, minor), keyCode(root, !minor)});
        for (var b = 0; b < a.bars; b++) {
          expect(a.keyAt(b).root, root, reason: 'bar $b');
        }
      });
    }
  });

  group('unsure parts', () {
    // A minor, then 8 bars of Asus4 over an A pedal, 4 of drums only, and
    // A minor again.
    final bars = [
      ...progression(9, true, 3),
      for (var i = 0; i < 8; i++) const SynthBar(9, sus: true),
      for (var i = 0; i < 4; i++) const SynthBar(9, drumsOnly: true),
      ...progression(9, true, 3),
    ];
    late Analysis a;
    setUpAll(() => a = analyze(synthSong(bars), _sr));
    int songBar(int b) => ((a.barStart(b) - 0.25) / 2).round();

    test('a pedal and a drums-only part keep the song key; the kicks keep '
        'to the bass, the tonic or its fifth', () {
      expect(a.key.root, 9);
      expect(a.key.minor, isTrue);
      expect(a.barKey.toSet(), {keyCode(9, true)});
      var pedalConf = 0.0, pedal = 0, drumsUnsure = 0;
      for (var b = 0; b < a.bars; b++) {
        final s = songBar(b);
        if (s < 13 || s >= 24) continue;
        // The bass (A) where it is stable, else the tonic or its fifth.
        expect(
          [9, 4].contains(safeRoot(a, b)),
          isTrue,
          reason: 'bar $b: ${noteNames[safeRoot(a, b)]}',
        );
        if (s < 20) {
          pedal++;
          pedalConf += a.barKeyConf[b];
        } else if (s >= 22 && unsureBar(a, b)) {
          drumsUnsure++;
        }
      }
      // The clear parts are sure.
      var clearConf = 0.0, clear = 0, sure = 0;
      for (var b = 0; b < a.bars; b++) {
        final s = songBar(b);
        if (s < 2 || (s >= 9 && s < 30) || s >= 34) continue;
        clear++;
        clearConf += a.barKeyConf[b];
        if (!unsureBar(a, b)) sure++;
      }
      expect(sure, greaterThanOrEqualTo(clear - 1), reason: '$clear bars');
      // (An A pedal under Asus4 still reads as A minor: A, D and E are the
      // key's tonic, fourth and fifth. It is not surer than the clear parts.)
      expect(pedalConf / pedal, lessThanOrEqualTo(clearConf / clear + 1e-9));
      // Drums only, no bass: the chord reading is unsure.
      expect(drumsUnsure, greaterThanOrEqualTo(1));
    });

    test('fills over the unsure bars keep to root, fifth and octave', () {
      for (final p in zaagPresets) {
        final o = preset(p.name);
        final plan = planFor(a, o);
        final tp = tempoPlanFor(a.bpm, o);
        final s = a.scaled(tp.speed, semitones: tp.semitones.round());
        for (final h in plan.hits) {
          if (inBuild(plan, h.t)) continue;
          final b = barAt(s, h.t);
          if (!unsureBar(s, b)) continue;
          final r = (h.rise % 12 + 12) % 12;
          expect(
            passingRises.contains(r),
            isFalse,
            reason: '${p.name} at ${h.t.toStringAsFixed(2)}: rise ${h.rise}',
          );
        }
      }
    });
  });

  group('no kick rubs against a stable bass', () {
    final songs = {
      'Am -37': synthSong(progression(9, true, 8), detune: -37),
      'C': synthSong(progression(0, false, 8)),
      'bass a fifth under (C/G)': synthSong([
        for (var i = 0; i < 8; i++) ...[
          const SynthBar(0),
          const SynthBar(0, bass: 7),
          const SynthBar(5),
          const SynthBar(7),
        ],
      ]),
    };
    for (final e in songs.entries) {
      test(e.key, () {
        final a = analyze(e.value, _sr);
        for (final p in zaagPresets) {
          final plan = planFor(a, preset(p.name));
          // (planFor scales the analysis to the style's speed.)
          final tp = tempoPlanFor(a.bpm, preset(p.name));
          final s = a.scaled(tp.speed, semitones: tp.semitones.round());
          for (final h in plan.hits) {
            final b = barAt(s, h.t);
            final bass = s.stableBassPc(b);
            if (bass == null) continue;
            final note = (s.key.root + h.step) % 12;
            expect(
              const {1, 6, 11}.contains(((note - bass) % 12 + 12) % 12),
              isFalse,
              reason:
                  '${p.name} at ${h.t.toStringAsFixed(2)} (bar $b): '
                  '${noteNames[note]} over a ${noteNames[bass]} bass',
            );
          }
        }
      });
    }
  });

  test('a bass 40 cents over the chords: the kicks stay with the chords, '
      'every note in the same tuning', () {
    // A minor at A=431 Hz (-37 cents), the bass at +3 cents: too far off
    // the harmony for the kicks to follow it (the song's bass is
    // high-passed under them; the chords are what they play against).
    final a = analyze(
      synthSong(progression(9, true, 8), detune: -37, bassDetune: 3),
      _sr,
    );
    expect(a.tuningCents, closeTo(-37, 5));
    final k = songKickTuning(a);
    expect(k.source, KickCentsSource.harmony);
    expect((k.cents - a.tuningCents).abs(), lessThanOrEqualTo(1));
    // A bass 6 cents under the chords on every note: the kicks lean 6
    // cents toward it.
    final b = analyze(
      synthSong(progression(9, true, 8), detune: -37, bassDetune: -43),
      _sr,
    );
    final kb = songKickTuning(b);
    expect(kb.source, KickCentsSource.bass);
    expect(kb.cents, closeTo(-43, 4));
  });

  test('A440 control: given the same phrase chroma, tuning and bass '
      'measures only move notes on a clear song, towards its bass', () {
    // The builds' notes read the bar's bass (a whole step against it
    // rubs, see buildStep and fitRise), and so do the phrases' (a clear
    // root in the bass keeps the kicks on it); everything else is as before.
    List<String> lines(ZaagPlan p) {
      final key = planKey(p).split('\n');
      return [
        for (var i = 0; i < key.length; i++)
          if (i >= p.hits.length)
            key[i]
          else
            // Without step and rise (fields 5 and 6).
            (key[i].split('|')..removeRange(5, 7)).join('|'),
      ];
    }

    int onRoot(ZaagPlan p) => p.hits.where((h) => h.rise % 12 == 0).length;

    for (final (root, minor) in [(7, false), (4, true)]) {
      final a = analyze(synthSong(progression(root, minor, 8)), _sr);
      expect(a.tuningCents, 0);
      // Chroma now drives both rhythm and pitch. Keep it constant while
      // testing the effect of the other measurements on a clean A440 song.
      final old = Analysis.fromJson(
        legacy(a).toJson()..['barTopPcs'] = a.barTopPcs,
      );
      for (final p in zaagPresets) {
        // (How long a high long kick rings on over the next chord goes by
        // the bass as well.)
        if (p.name == kHighStyle) continue;
        for (var t = 0; t <= 1; t++) {
          // (How clear the bass is also chooses the flavor.)
          final o = before44(preset(p.name));
          final now = planFor(a, o, take: t), was = planFor(old, o, take: t);
          final why = '${noteNames[root]}${minor ? 'm' : ''} ${p.name} take $t';
          expect(lines(now), lines(was), reason: why);
          bool inBuild(double t) =>
              now.builds.any((s) => t >= s.start - 1e-6 && t < s.end + 1e-6);
          for (var i = 0; i < now.hits.length; i++) {
            if (inBuild(now.hits[i].t)) continue;
            expect(now.hits[i].step, was.hits[i].step, reason: why);
          }
          expect(onRoot(now), greaterThanOrEqualTo(onRoot(was)), reason: why);
        }
      }
    }
  });

  group('the analysis copies', () {
    test('JSON keeps the key analyzer\'s fields; older results read as '
        'not measured', () {
      final a = analyze(synthSong(progression(9, true, 4), detune: -37), _sr);
      final b = Analysis.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map);
      expect(b.toJson(), a.toJson());
      expect(b.tuningCents, a.tuningCents);
      expect(b.barKey, a.barKey);
      final old = legacy(a);
      expect(old.tuningCents, 0);
      expect(old.barKey, isEmpty);
      expect(old.barRootConf, isEmpty);
      expect(old.barTopPcs, isEmpty);
      expect(a.barTopPcs, hasLength(a.bars));
      expect(old.keySure, 0);
      expect(old.keyRunnerUp, -1);
      expect(old.keyAt(3), old.key);
      expect(old.stableBassPc(3), isNull);
      expect(unsureBar(old, 3), isFalse);
      expect(songKickTuning(old).cents, 0);
      expect(safeRoot(old, 3), old.barRoots[3]);
    });

    test('scaled moves the bar keys and the bar bass by whole semitones and '
        'keeps the tuning', () {
      final a = analyze(synthSong(progression(9, true, 4), detune: -37), _sr);
      final up = a.scaled(1.2, semitones: 2, pitchRatio: 1.2);
      expect(up.tuningCents, a.tuningCents);
      expect(up.barKey, [
        for (final k in a.barKey) keyCode(keyCodeRoot(k) + 2, keyCodeMinor(k)),
      ]);
      for (var b = 0; b < a.bars; b++) {
        expect(
          up.barBassHz[b],
          closeTo(a.barBassHz[b] * math.pow(2, 2 / 12), 1e-9),
        );
        final pc = a.stableBassPc(b);
        expect(up.stableBassPc(b), pc == null ? null : (pc + 2) % 12);
      }
      expect(up.shifted(0.1).barKeyConf, a.barKeyConf);
      expect(up.barTopPcs, [
        for (final t in a.barTopPcs) [for (final p in t) (p + 2) % 12],
      ]);
    });

    test('the key summary', () {
      final a = analyze(synthSong(progression(9, true, 4), detune: -37), _sr);
      expect(a.keySummary, matches(RegExp(r'^A minor · A=431 Hz · \d+%$')));
      final old = legacy(a);
      expect(old.keySummary, matches(RegExp(r'^A minor · \d+%$')));
      // "Sped up" by +0.6 semitones: the notes move by 1, the readout
      // shows the 40 cents under it (A=431 Hz less 40 cents), the notes
      // are read as before.
      final up = a.scaled(1.035, semitones: 1, pitchRatio: 1.035, cents: -40);
      final whole = a.scaled(1.035, semitones: 1, pitchRatio: 1.035);
      expect(up.keySummary, matches(RegExp(r'^A# minor · A=421 Hz · \d+%$')));
      expect(up.tuningCents, a.tuningCents);
      for (var b = 0; b < a.bars; b++) {
        expect(up.stableBassPc(b), whole.stableBassPc(b));
      }
      expect(songKickTuning(up), songKickTuning(whole));
      // Kept through JSON (the editor's copy).
      final back = Analysis.fromJson(
        jsonDecode(jsonEncode(up.toJson())) as Map,
      );
      expect(back.keyDetails, up.keyDetails);
      // An A440 song: A=430 Hz.
      final c = analyze(synthSong(progression(0, false, 4)), _sr);
      expect(c.tuningCents, 0);
      expect(
        c.scaled(1.035, semitones: 1, cents: -40).keyDetails,
        startsWith('A=430 Hz'),
      );
    });
  });

  group('the safe-note ladder', () {
    // Bars in A minor: a sure E, an unsure root over a stable G bass,
    // an unsure root without bass after a sure bar, and one 3 bars after
    // the last sure one.
    Analysis song({List<double> conf = const [1, 0.1, 0.1, 0.1, 0.1]}) =>
        Analysis(
          bpm: 120,
          beats: [for (var i = 0; i < 21; i++) i * 0.5],
          downbeat: 0,
          key: const SongKey(9, true, 0.8),
          barDb: List.filled(5, -12),
          barRoots: const [4, 0, 2, 5, 5],
          duration: 10,
          barRootConf: conf,
          barKeyConf: List.filled(5, 1),
          barKey: List.filled(5, keyCode(9, true)),
          barBassHz: const [41.2, 49, 0, 0, 0],
          barBassStable: const [1, 0.9, 0, 0, 0],
        );

    test('sure root, then the stable bass, then holding, then the tonic', () {
      final a = song();
      expect(safeRoot(a, 0), 4); // sure
      expect(safeRoot(a, 1), 7); // the stable bass (G at 49 Hz)
      expect(safeRoot(a, 2), 4); // holds bar 0's E
      expect(safeRoot(a, 3), 9); // no sure root 2 bars back: the tonic
      expect(safeRoot(a, 3, split: (from, to) => true), 9);
      // A section starts between: no holding, the tonic.
      expect(safeRoot(a, 2, split: (from, to) => true), 9);
    });

    test('a sure root outside the key is kept on its bass, when very sure, '
        'or in a song whose key is trusted', () {
      Analysis song({double tuning = 0, double keyFit = 0.8}) => Analysis(
        bpm: 120,
        beats: [for (var i = 0; i < 13; i++) i * 0.5],
        downbeat: 0,
        key: SongKey(9, true, keyFit),
        barDb: List.filled(3, -12),
        barRoots: const [1, 1, 1], // C# in A minor
        duration: 6,
        tuningCents: tuning,
        barRootConf: const [0.35, 0.45, 0.7],
        barKeyConf: const [1, 1, 1],
      );
      // A440 with a trusted key: a borrowed chord's root plays from 0.4
      // (as it did before the safe-note ladder); a stray one just over
      // 0.3 (a drums-only bar) does not.
      final a = song();
      expect(safeRoot(a, 0), 9);
      expect(safeRoot(a, 1), 1);
      expect(safeRoot(a, 2), 1);
      // Off A440, or an unsure key: only when very sure.
      for (final b in [song(tuning: -37), song(keyFit: 0.3)]) {
        expect(safeRoot(b, 1), 9);
        expect(safeRoot(b, 2), 1);
      }
    });

    test('a bar whose note the ladder moved is unsure for the fills, and '
        'the plan shows the editor that note', () {
      // F major at A=431 Hz: 16 bars of F, every 4th of them read as a
      // B root (outside the key, 0.45 sure, no bass to back it): the
      // ladder holds the F before it.
      final roots = [for (var b = 0; b < 16; b++) b % 4 == 2 ? 11 : 5];
      final a = Analysis(
        bpm: 120,
        beats: [for (var i = 0; i < 16 * 4 + 1; i++) i * 0.5],
        downbeat: 0,
        key: const SongKey(5, false, 0.8),
        barDb: List.filled(16, -10),
        barRoots: roots,
        duration: 32,
        tuningCents: -37,
        barRootConf: [for (final r in roots) r == 11 ? 0.45 : 1.0],
        barKeyConf: List.filled(16, 1),
        barKey: List.filled(16, keyCode(5, false)),
      );
      expect(unsureBar(a, 2), isFalse);
      expect(safeRoot(a, 2), 5);
      final plan = planKicks(a, 1, preset('Uptempo'));
      expect(plan.barNotes, hasLength(16));
      expect(plan.barNotes[2], 5);
      expect(plan.barLoose[2], isTrue);
      expect(plan.barLoose[1], isFalse);
      // The editor's bars are the plan's.
      final bars = barInfos(a, plan: plan);
      expect(bars[2].rootPc, 5);
      expect(bars[2].loose, isTrue);
    });

    test('the editor shows the note the plan plays where a section starts '
        '(no root held across it)', () {
      final db = [
        ...List.filled(8, -30.0),
        ...List.filled(16, -10.0),
        ...List.filled(8, -30.0),
      ];
      Analysis song(List<int> roots, List<double> conf) {
        final s = steadySong(
          120,
          db,
          key: const SongKey(9, true, 0.8),
          barRoots: roots,
        );
        return Analysis(
          bpm: s.bpm,
          beats: s.beats,
          downbeat: 0,
          key: s.key,
          barDb: db,
          barRoots: roots,
          duration: s.duration,
          barRootConf: conf,
          barKeyConf: List.filled(db.length, 1),
          barKey: List.filled(db.length, keyCode(9, true)),
        );
      }

      final o = preset('Uptempo');
      final first = planKicks(
        song(List.filled(db.length, 9), List.filled(db.length, 1)),
        1,
        o,
      );
      expect(first.kickSections, isNotEmpty);
      final t0 = first.kickSections.first.start;
      final s = first.hits.isEmpty
          ? 0
          : [
              for (var b = 1; b < db.length; b++)
                if ((b * 2.0 - t0).abs() < 1e-6) b,
            ].single;
      // An unsure bar where the section starts, after a sure E.
      // (No chord loop around it, which would name the note itself.)
      final roots = [
        for (var i = 0; i < db.length; i++) const [9, 0, 2, 4, 7][(i * i) % 5],
      ];
      final conf = List.filled(db.length, 1.0);
      roots[s - 1] = 4;
      roots[s] = 3;
      conf[s] = 0.1;
      final a = song(roots, conf);
      final plan = planKicks(a, 1, o);
      expect(plan.kickSections.first.start, t0);
      // Without the plan's sections the ladder would hold E; the plan
      // does not hold across its section start and plays the tonic.
      expect(safeRoot(a, s), 4);
      expect(plan.barNotes[s], 9);
      expect(barInfos(a, plan: plan)[s].rootPc, 9);
      expect(barInfos(a)[s].rootPc, 4);
    });

    test('the tonic gives way to its fifth over a rubbing bass', () {
      final a = Analysis(
        bpm: 120,
        beats: [for (var i = 0; i < 5; i++) i * 0.5],
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: const [-12],
        barRoots: const [3],
        duration: 2,
        barRootConf: const [0.1],
        barKeyConf: const [1],
        // G# (51.9 Hz), steady for half the bar: not stable enough to play.
        barBassHz: const [51.91],
        barBassStable: const [0.5],
      );
      expect(safeRoot(a, 0), 4);
    });

    test('a held root must fit the bar: not out of its key, not a '
        'semitone off a half-steady bass', () {
      // F# major: a sure A (outside the key), then unsure bars over a
      // half-steady G# bass (103.8 Hz), a loose bass, a sure G# bar, a
      // bar without bass and one over a half-steady G (98 Hz).
      final a = Analysis(
        bpm: 120,
        beats: [for (var i = 0; i < 25; i++) i * 0.5],
        downbeat: 0,
        key: const SongKey(6, false, 0.7),
        barDb: List.filled(6, -12),
        barRoots: const [9, 1, 6, 8, 6, 1],
        duration: 12,
        barRootConf: const [1, 0.05, 0, 0.9, 0.1, 0.1],
        barKeyConf: List.filled(6, 1),
        barKey: List.filled(6, keyCode(6, false)),
        barBassHz: const [110, 103.83, 107, 103.83, 0, 98],
        barBassStable: const [0.9, 0.5, 0.1, 0.9, 0, 0.45],
      );
      expect(safeRoot(a, 0), 9); // very sure, kept
      expect(safeRoot(a, 1), 8); // A would rub on G#: the bass, in key
      expect(safeRoot(a, 2), 6); // A is outside F# major: the tonic
      expect(safeRoot(a, 4), 8); // holds bar 3's G# (in key, no bass)
      // G is outside the key; the held G# rubs on it, and so do the
      // tonic F# and its fifth C#: the third, A#.
      expect(safeRoot(a, 5), 10);
    });

    test('song kick cents: one value per song, the harmony unless the bass '
        'agrees with itself; nothing under 10', () {
      // [bass]: per bar, (Hz, stable).
      Analysis at(double tuning, List<(double, double)> bass) => Analysis(
        bpm: 120,
        beats: [for (var i = 0; i <= 4 * bass.length; i++) i * 0.5],
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: List.filled(bass.length, -12),
        duration: 2.0 * bass.length,
        tuningCents: tuning,
        barBassHz: [for (final b in bass) b.$1],
        barBassStable: [for (final b in bass) b.$2],
      );
      double hzAt(int midi, double cents) =>
          440 * math.pow(2, (midi - 69 + cents / 100) / 12).toDouble();
      // Claim it: the harmony at A=431 Hz (-37 c); the A bass 24 cents
      // under it (53.1 Hz), the G bass 41 over (49.1 Hz). The bass
      // disagrees with itself: every kick plays the harmony's tuning, on
      // the 2 cent grid, whatever the bar.
      final claim = at(-37, [
        for (var i = 0; i < 4; i++) ...[(53.1, 0.9), (49.1, 0.9)],
      ]);
      final k = songKickTuning(claim);
      expect(k.cents, anyOf(-36, -38));
      expect(k.source, KickCentsSource.harmony);
      // (The G bass at +4 c off A440 no longer zeroes the song's -37 c.)
      expect(songKickTuning(at(-37, [(49.1, 0.9), (49.1, 0.9)])).cents, -38);
      // A bass 8 cents under the harmony on every note (A, G, C): -45
      // (on the 2 cent grid).
      final uniform = at(-37, [
        for (var i = 0; i < 3; i++) ...[
          (hzAt(33, -45), 0.9),
          (hzAt(31, -45), 0.9),
          (hzAt(36, -45), 0.9),
        ],
      ]);
      expect(songKickTuning(uniform).cents, anyOf(-44, -46));
      expect(songKickTuning(uniform).source, KickCentsSource.bass);
      // ... and at most 10 cents off the harmony.
      final far = at(-37, [
        for (var i = 0; i < 3; i++) ...[
          (hzAt(33, -48), 0.9),
          (hzAt(31, -48), 0.9),
        ],
      ]);
      expect(songKickTuning(far).cents, -48); // -37 - 10, on the grid
      // A bass 30 cents off on every note: too far from the harmony.
      final off = at(-37, [
        for (var i = 0; i < 3; i++) ...[
          (hzAt(33, -67), 0.9),
          (hzAt(31, -67), 0.9),
        ],
      ]);
      expect(songKickTuning(off).cents, -38);
      expect(songKickTuning(off).source, KickCentsSource.harmony);
      // Unstable bars, and notes with a single bar, do not count.
      expect(
        songKickTuning(
          at(-37, [(hzAt(33, -60), 0.3), (hzAt(33, -60), 0.3)]),
        ).cents,
        -38,
      );
      expect(
        songKickTuning(
          at(-37, [(hzAt(33, -45), 0.9), (hzAt(33, -45), 0.9), (49.1, 0.9)]),
        ).cents,
        anyOf(-44, -46),
      );
      // An A440 song with a bass 6 cents off: whole semitones.
      expect(
        songKickTuning(at(0, [(55.2, 0.9), (55.2, 0.9), (49.2, 0.9)])).cents,
        0,
      );
      // Always on the 2 cent grid (the snare plays the harmony's tuning:
      // the two stay within the 10 cents the bass may pull the kicks).
      for (var c = -60.0; c < -14; c += 0.7) {
        final v = songKickTuning(
          at(c, [(hzAt(33, c - 3), 0.9), (hzAt(33, c - 3), 0.9)]),
        ).cents;
        expect(v % fineKickStepCents, 0, reason: '$c: $v');
      }
    });

    // Per bar: (root, conf, bass Hz, stable, top pcs, bass pc, clarity).
    Analysis bars(
      SongKey key,
      List<(int, double, double, double, List<int>, int, double)> b,
    ) => Analysis(
      bpm: 120,
      beats: [for (var i = 0; i <= 4 * b.length; i++) i * 0.5],
      downbeat: 0,
      key: key,
      barDb: List.filled(b.length, -12),
      barRoots: [for (final x in b) x.$1],
      duration: 2.0 * b.length,
      barRootConf: [for (final x in b) x.$2],
      barKeyConf: List.filled(b.length, 1),
      barKey: List.filled(b.length, keyCode(key.root, key.minor)),
      barBassHz: [for (final x in b) x.$3],
      barBassStable: [for (final x in b) x.$4],
      barTopPcs: [for (final x in b) x.$5],
      barBassPc: [for (final x in b) x.$6],
      barBassClarity: [for (final x in b) x.$7],
    );

    test('a root without a steady bass needs the bar\'s chroma behind it '
        '(Claim it bars 92-95: no C over a B chord)', () {
      final a = bars(const SongKey(9, true, 0.8), [
        (9, 1, 55, 0.9, [9, 4, 7, 11], 9, 0.5), // A, sure on its bass
        // C read very sure, but the bar plays B, A#, A, G: the held A.
        (0, 0.9, 120.9, 0.24, [11, 10, 9, 7], 0, 0.2),
        // C in the chroma under a stronger B a semitone off it: not
        // sure; A is not played here either: the tonic.
        (0, 0.9, 46.9, 0.2, [11, 0, 4, 7], 7, 0.18),
        // The bar plays C: kept.
        (0, 0.9, 0, 0, [0, 4, 7, 9], 0, 0),
        // An unsure bar holds that C (played here too).
        (5, 0.1, 0, 0, [5, 0, 3, 10], 5, 0),
        // ... but not into a bar that does not play it: the tonic.
        (5, 0.1, 0, 0, [5, 9, 2, 10], 5, 0),
      ]);
      expect(safeRoot(a, 0), 9);
      expect(safeRoot(a, 1), 9);
      expect(safeNote(a, 1).backed, isFalse);
      expect(safeRoot(a, 2), 9);
      expect(safeRoot(a, 3), 0);
      expect(safeRoot(a, 4), 0);
      expect(safeRoot(a, 5), 9);
      // A steady bass (from 0.3) keeps the root as read.
      final steady = bars(const SongKey(9, true, 0.8), [
        (0, 0.9, 65.4, 0.35, [11, 10, 9, 7], 0, 0.3),
      ]);
      expect(safeRoot(steady, 0), 0);
      // Older analyses (no top pitch classes): roots taken as read.
      final old = Analysis.fromJson(
        jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>
          ..remove('barTopPcs'),
      );
      expect(safeRoot(old, 1), 0);
    });

    test('Extra Life (C minor, C-Eb-F-Ab): a busy F bass under a loose chord '
        'plays F, not the held Eb', () {
      final a = bars(const SongKey(0, true, 0.8), [
        (0, 1, 65.4, 0.7, [0, 3, 7, 10], 0, 0.2),
        (3, 0.9, 77.8, 0.62, [3, 10, 7, 0], 3, 0.2),
        // No root (the tonic kept), the bass too busy to hold a
        // frequency; the chord's strongest note and the bass notes: F.
        (0, 0, 79.5, 0.21, [5, 0, 3, 10], 5, 0.23),
        (8, 0.9, 103.7, 0.67, [8, 0, 3, 11], 8, 0.2),
        // A half-steady F bass (0.45) wins over the held Ab.
        (0, 0, 87.3, 0.45, [0, 3, 7, 10], 5, 0.2),
      ]);
      expect([for (var b = 0; b < 5; b++) safeRoot(a, b)], [0, 3, 5, 8, 5]);
      expect(safeNote(a, 2).backed, isTrue);
      // The bar's strongest note alone (the bass notes elsewhere) is
      // not enough: the held Eb (played in the bar).
      final loose = bars(const SongKey(0, true, 0.8), [
        (3, 0.9, 77.8, 0.62, [3, 10, 7, 0], 3, 0.2),
        (0, 0, 79.5, 0.21, [5, 0, 3, 10], 1, 0.23),
      ]);
      expect(safeRoot(loose, 1), 3);
    });

    test('Extra Life bar 62: a bass median between F2 and Eb2 is no Eb '
        'to keep the F off', () {
      // The line alternates F2 (87.3 Hz) and about 79 Hz: its median,
      // 79.4 Hz, sits 37 cents over Eb2 and reads as a half-steady Eb;
      // the bar's bass notes and its chroma lead with F.
      final between = bars(const SongKey(0, true, 0.8), [
        (0, 0, 79.4, 0.45, [5, 0, 10, 8], 5, 0.2),
      ]);
      expect(between.stableBassPc(0, stable: 0.4), 3);
      expect(between.bassOffGridCents(0), closeTo(36, 2));
      expect(safeRoot(between, 0), 5);
      // On the grid it is an Eb bass: F would rub (a whole step), so Eb.
      final onGrid = bars(const SongKey(0, true, 0.8), [
        (0, 0, 77.8, 0.45, [5, 0, 10, 8], 5, 0.2),
      ]);
      expect(safeRoot(onGrid, 0), 3);
      // Between notes but the chroma leads with another note: the reading
      // still counts (Eb, in the key).
      final other = bars(const SongKey(0, true, 0.8), [
        (0, 0, 79.4, 0.45, [0, 5, 10, 8], 5, 0.2),
      ]);
      expect(safeRoot(other, 0), 3);
    });

    test('against the bass a whole step rubs too: the tonic gives way to '
        'its fifth, a held root to the tonic', () {
      // C major over a half-steady A# (out of the key): C is a whole step
      // above it, so G.
      final c = bars(const SongKey(0, false, 0.8), [
        (2, 0.1, 58.3, 0.45, [10, 2, 5, 0], -1, 0),
      ]);
      expect(safeRoot(c, 0), 7);
      // A minor: a held E over a half-steady F# (out of the key): the
      // tonic A.
      final am = bars(const SongKey(9, true, 0.8), [
        (4, 1, 41.2, 0.9, [4, 11, 7, 9], 4, 0.5),
        (2, 0.1, 46.2, 0.45, [4, 6, 9, 1], -1, 0),
      ]);
      expect(safeRoot(am, 1), 9);
    });
  });

  test('the percussion plays in the song\'s tuning', () {
    expect(snarePitch(7), closeTo(196, 0.5));
    expect(snarePitch(7, -37), closeTo(196 * math.pow(2, -37 / 1200), 0.5));
    expect(pcHz(9, 160, -37), closeTo(220 * math.pow(2, -37 / 1200), 0.01));
  });

  test('top pitch classes: the chord of each bar; a steady bass replaces a '
      'root it cut to a guess', () {
    expect(
      barTopPcsOf(Float64List.fromList([0, 0, 1, 0, 0, 3, 0, 0, 0, 2, 0, 0])),
      [5, 9, 2],
    );
    expect(barTopPcsOf(Float64List(12)), isEmpty);
    // Strongest first, at most 4, none under a tenth of the strongest.
    expect(
      barTopPcsOf(
        Float64List.fromList([9, 1, 8, 0.5, 7, 6, 5, 0, 0, 0, 0, 0.1]),
      ),
      [0, 2, 4, 5],
    );
    // A minor at A=431: each bar's triad is in its top pitch classes.
    final bars = progression(9, true, 4);
    final a = analyze(synthSong(bars, detune: -37), _sr);
    for (var b = 0; b < a.bars; b++) {
      final s = bars[b % bars.length];
      final third = s.root + (s.minor ? 3 : 4);
      for (final pc in [s.root, third, s.root + 7]) {
        expect(a.barTopPcs[b], contains(pc % 12), reason: 'bar $b');
      }
    }
    // An F triad over a steady G bass: G, or F read surely.
    final over = analyze(
      synthSong([
        for (var i = 0; i < 4; i++) ...[
          const SynthBar(9, minor: true),
          const SynthBar(5, bass: 7),
        ],
      ], detune: -37),
      _sr,
    );
    for (var b = 0; b < over.bars; b++) {
      final bass = over.stableBassPc(b, stable: rootBassSteady);
      if (bass == null || over.barRoots[b] == bass) continue;
      expect(
        over.barRootConf[b],
        greaterThanOrEqualTo(rootSureLevel),
        reason: 'bar $b: ${noteNames[over.barRoots[b]]} over $bass',
      );
    }
  });

  test('readKey: the home note of a scale set follows the roots', () {
    // White-key chroma; roots mostly A and G: A minor, not C major.
    final c = <double>[3, 0, 2, 0, 3, 1, 0, 2, 0, 3, 0, 2];
    final r = readKey(
      barChroma: List.filled(16, c),
      rootsFor: (_) => [for (var b = 0; b < 16; b++) b % 4 < 2 ? 9 : 7],
      barBass: [for (var b = 0; b < 16; b++) b % 4 < 2 ? 9 : 7],
    );
    expect(r.key, keyCode(9, true));
    // Roots on C and F: C major.
    final r2 = readKey(
      barChroma: List.filled(16, c),
      rootsFor: (_) => [for (var b = 0; b < 16; b++) b % 4 < 2 ? 0 : 5],
      barBass: List.filled(16, -1),
    );
    expect(r2.key, keyCode(0, false));
  });
}
