// Where the sound FX go: the same inputs give the same places, nothing
// overlaps, pre-drop sounds end on the downbeat, drop hits land their
// transient on it, nothing plays past the end, in a cut gap (but the gap's
// own) or across a later drop, the amounts and presets hold.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_place.dart';

import 'zaag_plan_checks.dart';

const _hit = SfxSoundInfo(
  bodySec: 0.6,
  onsetSec: 0.005,
  peakSec: 0.05,
  shape: SfxShape.hit,
  loudEndSec: 0.45,
);
const _riser = SfxSoundInfo(
  bodySec: 3,
  onsetSec: 0.01,
  peakSec: 2.95,
  shape: SfxShape.riser,
);
const _phrase = SfxSoundInfo(
  bodySec: 2.2,
  onsetSec: 0.02,
  peakSec: 0.5,
  tailSec: 1.5,
  shape: SfxShape.phrase,
  loudEndSec: 2.1,
);

/// The analysis [planFor] plans on (output time).
Analysis _scaled(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}

/// A song with [drops] loud parts of 24 bars after 16 quiet ones.
Analysis _song(int drops, {double bpm = 128}) => steadySong(bpm, [
  for (var b = 0; b < 16; b++) -34.0,
  for (var d = 0; d < drops; d++) ...[
    for (var b = 0; b < 24; b++) -10.0,
    for (var b = 0; b < 12; b++) -30.0,
  ],
  for (var b = 0; b < 8; b++) -34.0,
]);

SfxPlaceSound _s(
  int i,
  SfxSoundInfo info, {
  SfxPlacementPreset p = SfxPlacementPreset.auto,
  SfxAmount n = SfxAmount.few,
}) => SfxPlaceSound(i, p, n, info);

/// Every rule a placement keeps, whatever the plan.
void _expectSane(
  ZaagPlan plan,
  Analysis a,
  ZaagOptions o,
  List<SfxPlaceSound> sounds,
  List<SfxPlacement> out,
  String why,
) {
  final info = {for (final s in sounds) s.index: s.info};
  final drops = sfxDrops(plan);
  final cap = sfxEndCap(plan, a, o);
  final starts = [for (final p in plan.kickSections) p.start];
  expect(out.length, lessThanOrEqualTo(kSfxMaxHits), reason: why);
  for (var i = 0; i < out.length; i++) {
    final p = out[i];
    final w = '$why: $p';
    final si = info[p.sound]!;
    if (i > 0) expect(p.start, greaterThanOrEqualTo(out[i - 1].start));
    // Within the edit.
    expect(p.start + p.headCut, greaterThanOrEqualTo(0), reason: w);
    expect(p.end, lessThanOrEqualTo(cap + 1e-6), reason: w);
    expect(p.end, greaterThanOrEqualTo(p.bodyEnd - 1e-9), reason: w);
    expect(p.bodyEnd, greaterThan(p.start + p.headCut), reason: w);
    switch (p.kind) {
      case SfxSlotKind.preDrop:
        expect(drops.any((d) => (d - p.end).abs() < 1e-3), isTrue, reason: w);
        expect((p.bodyEnd - p.end).abs(), lessThan(1e-3), reason: w);
        expect(p.endMode, isTrue, reason: w);
      case SfxSlotKind.onDrop:
        expect(
          (p.start + si.onsetSec - p.anchor).abs(),
          lessThan(1e-3),
          reason: w,
        );
        // An 8th after the downbeat (or between two kicks of a flavor),
        // nothing of it before.
        final at = [
          ...drops,
          for (final op in plan.openers) op.end,
        ].where((d) => (p.anchor - d - sfxDropLate(plan, d)).abs() < 1e-3);
        expect(at, isNotEmpty, reason: w);
        expect(p.start + p.headCut, greaterThanOrEqualTo(at.first - 1e-3));
      default:
        break;
    }
    // Never across a later drop.
    for (final d in starts) {
      if (d > p.anchor + 1e-3) {
        expect(p.end <= d + 1e-3 || p.start >= d - 1e-3, isTrue, reason: w);
      }
    }
    // Out of the cut gaps (but the gap's and pre-drop's own; a drop hit's
    // attack may start under the gap's last milliseconds).
    if (p.kind != SfxSlotKind.gap && p.kind != SfxSlotKind.preDrop) {
      final from = p.onsetAt(si);
      for (final q in plan.pauses) {
        if (!q.cutMusic) continue;
        expect(
          p.end <= q.start + 1e-6 || from >= q.end - 1e-6,
          isTrue,
          reason: '$w in cut ${q.start}-${q.end}',
        );
      }
    }
    // No overlaps (a pre-drop sound may meet a drop hit: its attack may
    // start under the riser's last milliseconds).
    for (var j = i + 1; j < out.length; j++) {
      final q = out[j];
      final meet =
          (p.kind == SfxSlotKind.preDrop || p.kind == SfxSlotKind.gap) &&
          q.kind == SfxSlotKind.onDrop &&
          q.drop == p.drop;
      final overlap = p.end - (q.start + q.headCut);
      expect(overlap, lessThanOrEqualTo(meet ? 0.03 : 0), reason: '$w / $q');
    }
  }
}

void main() {
  final songs = {
    '3 drops': _song(3),
    '4 drops': _song(4),
    '5 drops': _song(5, bpm: 150),
    'Rechnung': rechnungSong(),
  };
  final styles = <String, ZaagOptions Function()>{
    'Uptempo': () => preset('Uptempo'),
    'Hardstyle': () => preset('Hardstyle'),
    'Latin zaag': () => preset('Latin zaag'),
    'Drops only': () => preset('Drops only'),
    'Uptempo, fade': () => preset('Uptempo')..ending = Ending.fade,
    'Hardstyle, tape stop': () => preset('Hardstyle')..ending = Ending.tapeStop,
    'Uptempo, last kick': () => preset('Uptempo')..ending = Ending.lastKick,
    'Uptempo, structure off': () =>
        preset('Uptempo')..structure = Structure.off,
  };
  final sets = <String, List<SfxPlaceSound>>{
    'hit': [_s(0, _hit)],
    'riser': [_s(0, _riser)],
    'phrase': [_s(0, _phrase)],
    'all three': [_s(0, _hit), _s(1, _riser), _s(2, _phrase)],
    'pre-drop pair': [
      _s(0, _riser, p: SfxPlacementPreset.preDrop),
      _s(1, _hit, p: SfxPlacementPreset.dropTag),
    ],
    'signature': [_s(0, _phrase, p: SfxPlacementPreset.signature)],
    'sprinkle often': [
      _s(0, _hit, p: SfxPlacementPreset.sprinkle, n: SfxAmount.often),
    ],
    'lots of everything': [
      for (var i = 0; i < 4; i++)
        _s(
          i,
          [_hit, _riser, _phrase, _hit][i],
          p: SfxPlacementPreset
              .values[(i * 3) % SfxPlacementPreset.values.length],
          n: SfxAmount.lots,
        ),
    ],
  };

  test('every placement keeps the rules, on every song and style', () {
    for (final song in songs.entries) {
      for (final style in styles.entries) {
        final o = style.value();
        final a = _scaled(song.value, o);
        final plan = planFor(song.value, o);
        for (final set in sets.entries) {
          final why = '${song.key}, ${style.key}, ${set.key}';
          final out = placeSfx(plan, a, o, set.value, take: 0);
          _expectSane(plan, a, o, set.value, out, why);
          if (sfxDrops(plan).isNotEmpty) {
            expect(out, isNotEmpty, reason: why);
          }
        }
      }
    }
  });

  test('the same inputs give the same places; take 0 is as Randomize off', () {
    final song = songs['4 drops']!;
    final o = preset('Uptempo', randomize: Randomize.lots);
    final off = preset('Uptempo');
    final a = _scaled(song, o);
    final plan = planFor(song, o);
    for (final set in sets.values) {
      final x = placeSfx(plan, a, o, set, take: 3);
      final y = placeSfx(plan, a, o, set, take: 3);
      expect('$y', '$x');
      expect(
        '${placeSfx(plan, a, o, set, take: 0)}',
        '${placeSfx(plan, a, off, set, take: 5)}',
      );
    }
  });

  test('takes move Sprinkle and Auto places when the style randomizes', () {
    final song = songs['5 drops']!;
    for (final r in [Randomize.some, Randomize.lots]) {
      final o = preset('Uptempo', randomize: r);
      final a = _scaled(song, o);
      final plan = planFor(song, o);
      for (final set in [
        [_s(0, _hit, p: SfxPlacementPreset.sprinkle, n: SfxAmount.some)],
        [_s(0, _hit, n: SfxAmount.often)],
      ]) {
        final seen = {
          for (var t = 1; t <= 8; t++) '${placeSfx(plan, a, o, set, take: t)}',
        };
        expect(seen.length, greaterThanOrEqualTo(2), reason: '$r $set');
      }
    }
  });

  test('A few times plays 2 to 4 times on songs with 3 to 5 drops; '
      'Once once', () {
    for (final song in songs.entries) {
      for (final name in ['Uptempo', 'Hardstyle', 'Drops only']) {
        final o = preset(name);
        final a = _scaled(song.value, o);
        final plan = planFor(song.value, o);
        final d = sfxDrops(plan).length;
        if (d < 3 || d > 5) continue;
        for (final info in [_hit, _riser, _phrase]) {
          final few = placeSfx(plan, a, o, [_s(0, info)], take: 0);
          expect(
            few.length,
            inInclusiveRange(2, 4),
            reason: '${song.key} $name ${info.shape}: $few',
          );
          final once = placeSfx(plan, a, o, [
            _s(0, info, n: SfxAmount.once),
          ], take: 0);
          expect(once.length, 1, reason: '${song.key} $name ${info.shape}');
        }
      }
    }
  });

  test('each preset plays only in its places (or its fallbacks)', () {
    final song = songs['4 drops']!;
    for (final name in ['Uptempo', 'Latin zaag']) {
      final o = preset(name);
      final a = _scaled(song, o);
      final plan = planFor(song, o);
      for (final p in SfxPlacementPreset.values) {
        for (final info in [_hit, _riser, _phrase]) {
          for (final n in SfxAmount.values) {
            final out = placeSfx(plan, a, o, [
              _s(0, info, p: p, n: n),
            ], take: 0);
            final (kinds, fallback) = sfxKindsFor(p, info.shape);
            for (final h in out) {
              expect(
                kinds.contains(h.kind) || fallback.contains(h.kind),
                isTrue,
                reason: '$name $p ${info.shape} $n: $h',
              );
            }
          }
        }
      }
    }
  });

  test('risers end on the drop, hits land an 8th after it (Auto)', () {
    final song = songs['4 drops']!;
    final o = preset('Hardstyle');
    final a = _scaled(song, o);
    final plan = planFor(song, o);
    final drops = sfxDrops(plan);
    final r = placeSfx(plan, a, o, [_s(0, _riser)], take: 0);
    expect(r, isNotEmpty);
    for (final p in r) {
      expect(p.kind, SfxSlotKind.preDrop);
      expect(drops.any((d) => (d - p.end).abs() < 1e-3), isTrue);
      // Its peak on the downbeat (the rest of the body is cut).
      expect((p.start + _riser.peakSec - p.end).abs(), lessThan(1e-3));
    }
    final h = placeSfx(plan, a, o, [_s(0, _hit)], take: 0);
    expect(h.map((p) => p.kind).toSet(), {SfxSlotKind.onDrop});
    // Spread: the first and the last drop, an 8th after the downbeat.
    for (final d in [drops.first, drops.last]) {
      final at = d + sfxDropLate(plan, d);
      expect(h.any((p) => (p.anchor - at).abs() < 1e-3), isTrue);
    }
  });

  test('a drop hit lands between the kicks of a flavor\'s own rhythm', () {
    for (final own in ownKicks.values) {
      final o = preset(own.voice);
      for (final bpm in [o.targetBpm, o.targetBpm / 2]) {
        final song = _song(3, bpm: bpm), a = _scaled(song, o);
        final base = planFor(song, o);
        for (var i = 0; i < 24; i++) {
          final pick = own.plans.isEmpty
              ? own.flavors[i % own.flavors.length].id
              : own.plans[i % own.plans.length].id;
          final plan = planKicks(
            a,
            4 * a.beatSec / base.kickBeat / 4,
            o,
            take: i + 1,
            picks: {own.voice: FlavorPick(pick, groove: i ~/ 6)},
          );
          final out = placeSfx(plan, a, o, [
            _s(0, _hit, n: SfxAmount.lots),
          ], take: 0).where((p) => p.kind == SfxSlotKind.onDrop);
          expect(out, isNotEmpty, reason: pick);
          for (final p in out) {
            final near = [
              for (final k in plan.hits)
                if (plan.flavorOf(k) != null) (k.t - p.anchor).abs(),
            ].reduce(math.min);
            final why = '$pick, groove ${i ~/ 6}, $bpm BPM: $p';
            // (Half a 24th of a bar at the least: nothing rolls faster.)
            expect(near, greaterThan(0.07 * plan.kickBeat), reason: why);
            expect(
              sfxDrops(
                plan,
              ).any((d) => p.anchor > d && p.anchor < d + 1.5 * plan.kickBeat),
              isTrue,
              reason: why,
            );
          }
        }
      }
    }
  });

  test('at 8 kicks a bar (x2) a drop hit lands between the kicks, not on '
      'the drop\'s second one', () {
    // 75 BPM on Hardstyle: the kicks play twice per song beat.
    final song = _song(3, bpm: 75);
    final o = before44(preset('Hardstyle'));
    final plan = planFor(song, o);
    expect((plan.barSec / plan.kickBeat).round(), 8);
    final a = _scaled(song, o);
    final h = placeSfx(plan, a, o, [
      _s(0, _hit, n: SfxAmount.lots),
    ], take: 0).where((p) => p.kind == SfxSlotKind.onDrop).toList();
    expect(h, isNotEmpty);
    final starts = [...sfxDrops(plan), for (final op in plan.openers) op.end];
    for (final p in h) {
      expect(
        plan.hits.every((k) => (k.t - p.anchor).abs() >= 0.03),
        isTrue,
        reason: '$p',
      );
      // Half a kick beat after its downbeat.
      expect(
        starts.any((d) => (p.anchor - d - plan.kickBeat / 2).abs() < 1e-3),
        isTrue,
        reason: '$p',
      );
    }
  });

  test('a sound with an effect tail gets room for it, cut before the next '
      'event', () {
    final song = songs['3 drops']!;
    final o = preset('Uptempo');
    final a = _scaled(song, o);
    final plan = planFor(song, o);
    final out = placeSfx(plan, a, o, [
      _s(0, _phrase, p: SfxPlacementPreset.breakAccent, n: SfxAmount.some),
    ], take: 0);
    expect(out, isNotEmpty);
    for (final p in out) {
      expect(p.end - p.bodyEnd, lessThanOrEqualTo(_phrase.tailSec + 1e-9));
      if (!p.endMode) expect(p.end, greaterThan(p.bodyEnd));
    }
  });

  test('all sounds together stop at the hit cap', () {
    final a0 = _song(12, bpm: 150);
    final o = preset('Hardtekk');
    final a = _scaled(a0, o);
    final plan = planFor(a0, o);
    final out = placeSfx(plan, a, o, [
      for (var i = 0; i < 4; i++)
        _s(
          i,
          SfxSoundInfo(
            bodySec: 0.2,
            onsetSec: 0.002,
            peakSec: 0.02,
            shape: SfxShape.hit,
          ),
          p: SfxPlacementPreset.values[[0, 6, 8, 4][i]],
          n: SfxAmount.lots,
        ),
    ], take: 0);
    expect(out.length, lessThanOrEqualTo(kSfxMaxHits));
    expect(out.length, greaterThan(16));
    _expectSane(
      plan,
      a,
      o,
      [
        for (var i = 0; i < 4; i++)
          _s(
            i,
            const SfxSoundInfo(
              bodySec: 0.2,
              onsetSec: 0.002,
              peakSec: 0.02,
              shape: SfxShape.hit,
            ),
          ),
      ],
      out,
      'cap',
    );
  });

  test('no drops: no sound FX (and no crash)', () {
    final a = steadySong(128, [for (var b = 0; b < 32; b++) -10.0]);
    final o = preset('Uptempo');
    final sounds = [_s(0, _hit), _s(1, _phrase)];
    expect(
      placeSfx(const ZaagPlan([], [], [], 0.25), a, o, sounds, take: 0),
      isEmpty,
    );
    expect(
      placeSfx(
        const ZaagPlan([], [Section(0, 60)], [], 0.25),
        a,
        o,
        sounds,
        take: 0,
      ),
      isEmpty,
    );
    expect(
      placeSfx(planFor(a, o), _scaled(a, o), o, const [], take: 0),
      isEmpty,
    );
  });

  test('the amount rule', () {
    expect(sfxAmountRule(SfxAmount.few, 3).count, 3);
    expect(sfxAmountRule(SfxAmount.few, 1).count, 2);
    expect(sfxAmountRule(SfxAmount.few, 9).count, 4);
    expect(sfxAmountRule(SfxAmount.once, 9).count, 1);
    expect(sfxAmountRule(SfxAmount.lots, 9).count, 16);
  });

  test('Signature plays the intro (or the first pre-drop) when the song '
      'starts on its first downbeat', () {
    // 8 quiet bars from 0 s: the intro's first slot (bar 0) has no room for
    // any pre-roll.
    final song = steadySong(128, [
      for (var b = 0; b < 8; b++) -34.0,
      for (var d = 0; d < 3; d++) ...[
        for (var b = 0; b < 24; b++) -10.0,
        for (var b = 0; b < 12; b++) -30.0,
      ],
      for (var b = 0; b < 8; b++) -34.0,
    ]);
    for (final name in ['Hardstyle', 'Uptempo']) {
      final o = preset(name);
      final a = _scaled(song, o);
      final plan = planFor(song, o);
      final first = sfxDrops(plan).first;
      final set = [_s(0, _phrase, p: SfxPlacementPreset.signature)];
      final out = placeSfx(plan, a, o, set, take: 0);
      _expectSane(plan, a, o, set, out, name);
      expect(
        out.any(
          (p) =>
              p.kind == SfxSlotKind.intro ||
              (p.kind == SfxSlotKind.preDrop && p.drop == 1),
        ),
        isTrue,
        reason: '$name (first drop $first): $out',
      );
    }
  });

  test('a hit whose transient is up to 0.25 s in still fits the gap before '
      'the drop', () {
    const beat = 60 / 150, bar = 4 * beat;
    final song = steadySong(150, [
      for (var b = 0; b < 16; b++) -34.0,
      for (var b = 0; b < 32; b++) -10.0,
      for (var b = 0; b < 16; b++) -30.0,
      for (var b = 0; b < 32; b++) -10.0,
    ]);
    final o = preset('Uptempo');
    final a = _scaled(song, o);
    final d1 = 16 * bar, d2 = 64 * bar;
    final plan = ZaagPlan(
      const [],
      [Section(d1, 48 * bar), Section(d2, 96 * bar)],
      [d1, d2],
      beat,
      barSec: bar,
      pauses: [Pause(d2 - 2 * beat, d2)],
    );
    const soft = SfxSoundInfo(
      bodySec: 0.5,
      onsetSec: 0.15,
      peakSec: 0.2,
      shape: SfxShape.hit,
      loudEndSec: 0.4,
    );
    final set = [_s(0, soft, p: SfxPlacementPreset.buildPeak)];
    final out = placeSfx(plan, a, o, set, take: 0);
    _expectSane(plan, a, o, set, out, 'gap');
    final gap = out.where((p) => p.kind == SfxSlotKind.gap).toList();
    expect(gap, hasLength(1), reason: '$out');
    expect(gap.single.anchor, closeTo(d2 - 2 * beat, 1e-9));
    expect(gap.single.start, closeTo(d2 - 2 * beat - 0.15, 1e-9));
  });
}
