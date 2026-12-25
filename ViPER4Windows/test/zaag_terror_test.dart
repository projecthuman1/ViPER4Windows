// Terror / switch-up: rolling 16th kicks, kick tone, chops, pitched fills,
// switch-up parts and takes (each Redo a new take).
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

Analysis fake(List<double> barDb, {double bpm = 160}) {
  final beat = 60 / bpm;
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(4, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

String key(ZaagPlan p) => [
  for (final h in p.hits)
    '${h.t.toStringAsFixed(3)}:${h.rise}:${h.gain.toStringAsFixed(2)}',
].join(' ');

List<KickHit> inBar(ZaagPlan p, Analysis a, int bar) => [
  for (final h in p.hits)
    if (h.t >= a.barStart(bar) - 1e-6 && h.t < a.barStart(bar + 1) - 1e-6) h,
];

void main() {
  final flat = List.filled(96, -12.0);
  // intro 8 bars quiet, drop 16 loud, break 8 quiet, drop 16 loud.
  final bars = [
    ...List.filled(8, -30.0),
    ...List.filled(16, -12.0),
    ...List.filled(8, -26.0),
    ...List.filled(16, -12.0),
  ];
  final plain = ZaagOptions(
    targetBpm: 160,
    fills: Fills.off,
    builds: false,
    structure: Structure.off,
    pauses: Pauses.off,
  );

  test('takes: 0 is the song\'s own, others differ, a take repeats', () {
    final a = fake(flat);
    final o = ZaagOptions(targetBpm: 160);
    expect(key(planKicks(a, 1, o, take: 0)), key(planKicks(a, 1, o)));
    final keys = {
      for (var t = 1; t <= 6; t++) key(planKicks(a, 1, o, take: t)),
    };
    expect(keys.length, greaterThanOrEqualTo(4), reason: 'takes vary');
    expect(key(planKicks(a, 1, o, take: 5)), key(planKicks(a, 1, o, take: 5)));
  });

  test('rolling 16ths: every 16th, accented, two notes per beat', () {
    final a = fake(bars);
    final o = ZaagOptions.fromJson(plain.toJson())
      ..pattern = KickPattern.roll
      ..variation = Variation.lively;
    final plan = planKicks(a, 1, o);
    final bar = inBar(plan, a, 10);
    expect(bar.length, 16);
    const accents = [1.0, 0.55, 0.8, 0.9];
    for (var i = 0; i < 16; i++) {
      expect(bar[i].gain, closeTo(accents[i % 4], 1e-9), reason: '16th $i');
    }
    for (var b = 0; b < 4; b++) {
      final r = [for (var i = 0; i < 4; i++) bar[b * 4 + i].rise];
      expect(r[0], r[1]);
      expect(r[2], r[3]);
      expect(r[0] != r[2], isTrue, reason: 'two notes per beat');
    }
    // The pair moves as the bars go (lively: a 4-bar cell).
    final pairs = {
      for (var b = 8; b < 24; b++)
        '${inBar(plan, a, b)[0].rise},${inBar(plan, a, b)[2].rise}',
    };
    expect(pairs.length, greaterThanOrEqualTo(2));
  });

  test('rolling: only 16ths inside a running roll lose the click', () {
    final a = fake(flat);
    final o = ZaagOptions.fromJson(plain.toJson())
      ..pattern = KickPattern.roll
      ..fills = Fills.lots
      ..variation = Variation.lively;
    final beat16 = a.beatSec / 4;
    for (var t = 1; t <= 8; t++) {
      final hits = planKicks(a, 1, o, take: t).hits;
      for (var i = 0; i < hits.length; i++) {
        final h = hits[i];
        final pos = (h.t / beat16).round();
        final afterGap =
            i == 0 || (hits[i - 1].t - (h.t - beat16)).abs() > 1e-6;
        if (pos % 4 == 0 || afterGap) {
          expect(h.skip, 0, reason: 'take $t, 16th $pos: whole kick');
          expect(h.duck, greaterThan(0));
        } else {
          expect(h.skip, greaterThan(0), reason: 'take $t, 16th $pos');
          expect(h.duck, 0);
        }
      }
    }
  });

  test('rolling: no fake drop (that is for uptempo kicks)', () {
    final a = fake(flat);
    final o = ZaagOptions();
    zaagPresets.firstWhere((p) => p.name == 'Terror').apply(o);
    expect(planKicks(a, 1, o).hits.every((h) => h.hp != 180), isTrue);
  });

  test('rolling notes, fills and dives stay in the song\'s key', () {
    for (final (root, minor, roots) in [
      (4, true, [4, 0, 7, 2]), // E minor: Em C G D
      (0, false, [0, 5, 7, 9]), // C major: C F G Am
      (0, false, [0, 5, 10, 7]), // C major with a borrowed Bb
      (9, true, [9, 5, 0, 7]), // A minor: Am F C G
      (3, true, [3, 11, 6, 1]), // Eb minor: Ebm B Gb Db (low tails)
      (2, false, [2, 7, 9, 2]), // D major: D G A D
    ]) {
      final n = 96;
      final beat = 60 / 160;
      final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
      final a = Analysis(
        bpm: 160,
        beats: beats,
        downbeat: 0,
        key: SongKey(root, minor, 0.8),
        barDb: List.filled(n, -12.0),
        duration: beats.last,
        barRoots: [for (var b = 0; b < n; b++) roots[(b ~/ 2) % 4]],
      );
      final scale = minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11];
      var seenMajorThird = false;
      for (final name in ['Terror', 'Switch-up']) {
        final o = ZaagOptions();
        zaagPresets.firstWhere((p) => p.name == name).apply(o);
        o.fills = Fills.lots;
        for (var t = 1; t <= 6; t++) {
          final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
          final plan = planKicks(a, 1, o, mix: mix, take: t);
          for (final h in plan.hits) {
            // The speeding-up roll builds climb in semitones on purpose (a
            // riser into the drop).
            if (plan.builds.any((b) => h.t >= b.start && h.t < b.end) &&
                h.rise < 0) {
              continue;
            }
            final why =
                '$name take $t at ${h.t.toStringAsFixed(2)}: '
                'step ${h.step} rise ${h.rise}';
            // Never under D1 (the tuning would clamp it onto D).
            var tail = ((root + h.step) % 12 + 12) % 12;
            if (tail < 2) tail += 12;
            expect(tail + h.rise, greaterThanOrEqualTo(2), reason: why);
            final r = (h.rise % 12 + 12) % 12;
            final chordInKey = scale.contains((h.step % 12 + 12) % 12);
            // A borrowed chord keeps its own root, fourth and fifth.
            if (!chordInKey) {
              expect(
                [0, 5, 7].contains(r) ||
                    scale.contains(((h.step + h.rise) % 12 + 12) % 12),
                isTrue,
                reason: why,
              );
              continue;
            }
            final pc = ((h.step + h.rise) % 12 + 12) % 12;
            expect(scale.contains(pc), isTrue, reason: why);
            // Over a major chord in a minor key the third is major, never
            // a whole step (the old A over G).
            if (minor && scale.contains((h.step + 4) % 12 + 0) && r == 4) {
              seenMajorThird = true;
            }
          }
        }
      }
      if (minor) expect(seenMajorThird, isTrue, reason: 'key $root minor');
    }
  });

  test('kick tone: the line\'s kicks get the low-pass', () {
    final a = fake(bars);
    for (final t in KickTone.values) {
      final o = ZaagOptions.fromJson(plain.toJson())..tone = t;
      final hits = planKicks(a, 1, o).hits;
      expect(hits, isNotEmpty);
      expect(hits.every((h) => h.lp == t.lowPassHz), isTrue, reason: t.name);
    }
  });

  test('chops: holes on beats 2-3, pickups into drops, hard cuts', () {
    final a = fake(flat);
    final o = ZaagOptions(targetBpm: 160, pauses: Pauses.chops);
    final plan = planKicks(a, 1, o);
    final beat = a.beatSec;
    expect(plan.dropTimes, isNotEmpty);
    for (final d in plan.dropTimes) {
      // Two 16th pickups on the last 8th before the drop; the gap ends
      // under the first.
      for (final p in [0.5, 0.25]) {
        expect(
          plan.hits.any((h) => (h.t - (d - p * beat)).abs() < 1e-6),
          isTrue,
          reason: 'pickup $p before $d',
        );
      }
      expect(
        plan.pauses.any(
          (g) => g.cutMusic && (g.end - (d - 0.5 * beat)).abs() < 1e-6,
        ),
        isTrue,
        reason: 'gap before $d',
      );
    }
    // Holes: beat 2 of a bar to beat 4 (the song plays on), on the 8th bar
    // of each 8 inside a drop.
    final holes = [
      for (final p in plan.pauses)
        if (!p.cutMusic &&
            (p.end - p.start - 2 * beat).abs() < 1e-6 &&
            ((p.start / beat) % 4 - 1).abs() < 1e-6)
          p,
    ];
    expect(holes.length, greaterThanOrEqualTo(3));
    for (final h in holes) {
      final s = plan.kickSections.firstWhere(
        (s) => h.start >= s.start && h.start < s.end,
      );
      final barInPart = ((h.start - s.start) / (4 * beat)).floor();
      expect((barInPart + 1) % 8, 0, reason: 'hole at bar $barInPart');
      expect(
        plan.hits.any((k) => k.t > h.start + 1e-3 && k.t < h.end - 1e-3),
        isFalse,
      );
    }
    // A drop that ends before the song does stops its kicks; the song
    // stops with them only where it lifts right after (a silence into a
    // quieter part leads nowhere).
    final s0 = plan.kickSections.first;
    final end = plan.pauses.where((p) => (p.end - s0.end).abs() < 1e-6);
    expect(end, isNotEmpty);
    expect(end.every((p) => p.cutKicks), isTrue);
  });

  test('chops: some takes dive into a drop by semitones', () {
    final a = fake(flat);
    final o = ZaagOptions(targetBpm: 160, pauses: Pauses.chops);
    var found = false;
    for (var t = 1; t <= 16 && !found; t++) {
      final plan = planKicks(a, 1, o, take: t);
      final rises = [for (final h in plan.hits) h.rise];
      final s = rises.join(',');
      // E minor: down the key from the fourth to under the root.
      if (s.contains('5,3,3,2,2,0,0,-2')) found = true;
    }
    expect(found, isTrue);
  });

  test('chops keep the fills (they come in after the hole)', () {
    final a = fake(flat);
    final o = ZaagOptions();
    zaagPresets.firstWhere((p) => p.name == 'Terror').apply(o);
    final none = ZaagOptions.fromJson(o.toJson())..fills = Fills.off;
    var differs = 0;
    for (var t = 1; t <= 6; t++) {
      if (key(planKicks(a, 1, o, take: t)) !=
          key(planKicks(a, 1, none, take: t))) {
        differs++;
      }
    }
    expect(differs, greaterThanOrEqualTo(4));
  });

  test('the last ringing kick keeps the kick tone', () {
    final a = fake(bars);
    final o = ZaagOptions.fromJson(plain.toJson())
      ..tone = KickTone.dark
      ..ending = Ending.lastKick;
    expect(planKicks(a, 1, o).hits.last.lp, KickTone.dark.lowPassHz);
  });

  test('pitched fills: semitone runs, trills and minor-third pickups', () {
    final a = fake(flat);
    final o = ZaagOptions.fromJson(plain.toJson())
      ..fills = Fills.lots
      ..variation = Variation.lively;
    final seen = <String>{};
    // (The minor-third pickups end on the next riff note: they show up in
    // about one take in four.)
    for (var t = 1; t <= 24; t++) {
      final s = [
        for (final h in planKicks(a, 1, o, take: t).hits) h.rise,
      ].join(',');
      if (s.contains('5,3,2,0')) seen.add('run');
      if (s.contains('3,5,3,5')) seen.add('trill');
      if (s.contains('3,3,3,0')) seen.add('minor third');
    }
    expect(seen, {'run', 'trill', 'minor third'});
  });

  test('switch-up: parts rotate; takes shuffle the order', () {
    final main = ZaagOptions();
    zaagPresets.firstWhere((p) => p.name == 'Switch-up').apply(main);
    expect(main.switchUp, isTrue);
    expect(main.pauses, Pauses.chops);
    final parts = switchUpStyles(main, 0);
    expect(
      [for (final p in parts) p.pattern],
      [KickPattern.roll, KickPattern.straight, KickPattern.straight],
    );
    expect(
      [for (final p in parts) p.tone],
      [KickTone.open, KickTone.muffled, KickTone.dark],
    );
    expect(parts.every((p) => !p.switchUp && p.targetBpm == 160), isTrue);
    final orders = {
      for (var t = 1; t <= 6; t++)
        [for (final p in switchUpStyles(main, t)) p.tone.name].join(','),
    };
    expect(orders.length, 6, reason: 'every order shows up');

    // In a plan: part 1 four on the floor, part 2 rolls (16 a bar) on the
    // same kicks, part 3 is muffled.
    final a = fake([
      ...bars,
      ...List.filled(8, -26.0),
      ...List.filled(16, -12.0),
    ]);
    final o = ZaagOptions.fromJson(main.toJson())
      ..structure = Structure.off
      ..pauses = Pauses.off
      ..builds = false
      ..fills = Fills.off;
    final plan = planKicks(
      a,
      1,
      o,
      mix: [for (final p in parts) p..fills = Fills.off],
      banks: 3,
    );
    expect(plan.kickSections.length, 3);
    expect(inBar(plan, a, 12).length, 4);
    final rollBar = inBar(plan, a, 36);
    expect(rollBar.length, 16);
    expect(rollBar.every((h) => h.bank < 3), isTrue, reason: 'same kicks');
    // Between the beats: the kick's tone without its click, darker, not
    // ducking the song.
    for (var i = 0; i < 16; i++) {
      final h = rollBar[i];
      expect(h.skip, i % 4 == 0 ? 0 : greaterThan(0), reason: '16th $i');
      expect(h.duck, i % 4 == 0 ? greaterThan(0) : 0, reason: '16th $i');
      if (i % 4 != 0) expect(h.lp, inInclusiveRange(1, 2000));
    }
    final muffled = inBar(plan, a, 60);
    expect(muffled.length, 4);
    expect(muffled.every((h) => h.lp == 450), isTrue);
  });

  test('presets: Terror rolls the deep kick, with chops', () {
    final o = ZaagOptions();
    zaagPresets.firstWhere((p) => p.name == 'Terror').apply(o);
    expect(o.pattern, KickPattern.roll);
    expect(o.kickKind, KickKind.zaag);
    expect(o.pauses, Pauses.chops);
    expect(o.targetBpm, 190);
    // Every preset sets the new options too (no leftovers).
    final dirty = ZaagOptions(tone: KickTone.muffled, switchUp: true);
    zaagPresets.firstWhere((p) => p.name == 'Uptempo').apply(dirty);
    expect(dirty.tone, KickTone.open);
    expect(dirty.switchUp, isFalse);
  });

  test('options keep tone and switch-up through JSON', () {
    final o = ZaagOptions(tone: KickTone.dark, switchUp: true);
    final b = ZaagOptions.fromJson(o.toJson());
    expect(b.tone, KickTone.dark);
    expect(b.switchUp, isTrue);
    final old = ZaagOptions.fromJson({'targetBpm': 200});
    expect(old.tone, KickTone.open);
    expect(old.switchUp, isFalse);
  });
}
