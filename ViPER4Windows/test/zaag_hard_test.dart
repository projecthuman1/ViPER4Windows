import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_hardstyle.dart';
import 'package:viper4windows/services/zaag/zaag_kick_swell.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

// The swelling kick of Hardstyle, its big leads, and the way back to before.

const _sr = 44100;

double _db(Float32List x, double from, double to) {
  var e = 0.0;
  final a = (from * _sr).round() * 2,
      b = math.min(x.length, (to * _sr).round() * 2);
  for (var i = a; i < b; i++) {
    e += x[i] * x[i];
  }
  return 10 * math.log(e / math.max(1, b - a) + 1e-12) / math.ln10;
}

Float32List _strike(int tone, {double sec = 0.4, bool held = false}) =>
    swellKick.strike(
      BeatStrike(
        homeHz: 46.25,
        beat: 0.4,
        sec: sec,
        variation: tone,
        held: held,
      ),
    );

Float32List _lead(RemixSound s, SynthTone tone, {double from = 0}) =>
    buildRemixTrack(
      RemixParts(
        [
          RemixHit(0.5, 1, RemixKind.lead, midi: 74, sound: s),
          RemixHit(1.5, 1, RemixKind.lead, midi: 78, sound: s),
        ],
        const [],
        0.2,
        0,
      ),
      4 * _sr,
      _sr,
      beat: 0.4,
      from: from,
      synth: tone,
      style: 'Hardstyle',
      seed: 3,
    );

void main() {
  test('the swelling kick: the same each time, and a long one is steady', () {
    for (var v = 0; v < swellKick.variations; v++) {
      final x = _strike(v);
      expect(x, _strike(v));
      final peak = x.fold(0.0, (m, s) => math.max(m, s.abs()));
      expect(peak, inInclusiveRange(0.5, 1.0));
      final l = _strike(v, sec: 2, held: true);
      final at = [for (var t = 0.4; t < 1.8; t += 0.1) _db(l, t, t + 0.1)];
      expect(at.reduce(math.max) - at.reduce(math.min), lessThan(1));
    }
  });

  test('the big leads sound under every synth, and never clip or stop', () {
    for (final s in kBigLeads) {
      expect(s.big, isTrue);
      for (final tone in SynthTone.values) {
        final x = _lead(s, tone);
        expect(x.every((v) => v.isFinite && v.abs() < 2), isTrue);
        expect(_db(x, 0.6, 2.4), greaterThan(-40), reason: '$s $tone');
        // (They are built the same whatever the synth is.)
        expect(x, _lead(s, SynthTone.classic));
      }
    }
    expect(
      RemixSound.values.where((s) => s.big),
      unorderedEquals([...kBigLeads, ...kUptempoLeads]),
    );
  });

  test('a lead of its own gets to the edit, one the user picked wins', () {
    const planned = [
      RemixHit(0, 1, RemixKind.lead, midi: 74, sound: RemixSound.festival),
    ];
    RemixSound sound(RemixSound base, [MelodyEdits m = MelodyEdits.none]) =>
        melodyNotes(planned, m, base, const [0]).single.hit.sound;
    expect(sound(RemixSound.auto), RemixSound.festival);
    expect(sound(RemixSound.bell), RemixSound.bell);
  });

  test('Hardstyle has them, and is as before where they are switched off', () {
    final o = ZaagOptions.fromJson(
      withV36(preset('Hardstyle').toJson()..remove('newHard')),
    );
    expect(o.newHard, isTrue);
    expect(o.ownKickOf(o)!.flavors, [...hardstyleFlavors, swellKick]);
    // (The kicks it had keep their places in front of it.)
    final now = o.ownKickOf(o)!.banks, before = hardstyleBefore.banks;
    expect(now.length, before.length + swellKick.variations);
    for (final (i, b) in before.indexed) {
      expect((now[i].flavor.id, now[i].variation), (b.flavor.id, b.variation));
    }
    o.newHard = false;
    expect(o.ownKickOf(o), same(hardstyleBefore));
    expect(o.styleKicks, contains(hardstyleBefore));
    expect(o.styleKicks.map((k) => k.voice), ownKicks.keys);
  });

  test('what was saved before keeps its sounds', () {
    final old = ZaagOptions().toJson()..remove('newHard');
    expect(ZaagOptions.fromJson(old).newHard, isFalse);
    expect(ZaagOptions.fromJson(withV36(old)).newHard, isTrue);
    final off = ZaagOptions().toJson()..['newHard'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).newHard, isFalse);
  });
}
