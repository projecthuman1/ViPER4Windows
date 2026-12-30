// How the user's own kicks are struck, measured: a design without changes is
// its base to the last sample; every ball and gallop leaves the low steady and
// adds no clicks; a shorter strike is the start of a longer one; and the
// favourite gallop is the one it was read off.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/services/zaag/zaag_move_fit.dart';

import '../tool/kick_measure.dart';

const _home = 46.25, _beat = 60 / 170;

/// What the stage reads ahead, in beats.
const _ahead = kShapeAhead / _beat;

/// Every tone of every kick there is.
final _tones = [
  for (final b in baseKicks)
    for (var t = 0; t < b.tones; t++) b.base.withTone(t),
];

KickBase _named(String kick, [int tone = 0]) => baseKicks
    .firstWhere(
      (b) => b.base.ofStyle ? b.base.style == kick : b.base.kick == kick,
    )
    .base
    .withTone(tone);

/// A few of all kinds, for what is too much to do with every one.
final _some = [
  _named('krach_dark'),
  _named('krach_wall', 2),
  _named('terror_drive'),
  _named('uptempo_drop', 2),
  _named('industrial_anvil'),
  _named('hardstyle_falling_punch'),
  _named('mixup_sweep'),
  _named('Long zaag'),
  _named('Hardtekk'),
];

final _favourite = [BeatMove(Gallop.favourite)];

KickDesign _kick(
  KickBase base, {
  double hitDb = 0,
  double lowDb = 0,
  double fall = 0,
  double fallMs = 60,
  double metalDb = 0,
  double bright = 0,
  double dirt = 0,
  List<BeatMove> move = const [],
}) => KickDesign(
  id: 'k_1',
  base: base,
  beats: 8,
  hitDb: hitDb,
  lowDb: lowDb,
  fall: fall,
  fallMs: fallMs,
  metalDb: metalDb,
  bright: bright,
  dirt: dirt,
  move: move,
);

BeatStrike _held(
  double beats, {
  double beat = _beat,
  double hz = _home,
  int sr = 44100,
  int take = 0,
}) => BeatStrike(
  homeHz: hz,
  beat: beat,
  sec: beats * beat,
  sr: sr,
  take: take,
  cut: KickCut.double,
  held: true,
);

/// How far [a] and [b] are apart at the most, up to frame [frames].
double _apart(Float32List a, Float32List b, int frames) {
  var most = 0.0;
  for (var i = 0; i < 2 * frames; i++) {
    most = math.max(most, (a[i] - b[i]).abs());
  }
  return most;
}

/// What is wrong with [d] beside the kick it comes from; null: nothing.
String? _wrong(KickDesign d, BeatStrike s, Float32List from) {
  final x = strikeDesign(d, s);
  final hz = baseNoteHz(d.base, s.homeHz);
  double low(Float32List y) =>
      swingOf(lowSteps(y, s.beat, hz, beats: 2, sr: s.sr));
  if (x.any((v) => !v.isFinite)) return 'not a number';
  final peak = peakOf(x), was = peakOf(from);
  // (A strike is made a little longer than it is given: its base is not quite
  // the same one.)
  if (peak > was * 1.002) return 'peak $peak over $was';
  final swing = low(x), swung = low(from);
  if (swing > math.max(1.5, swung + 0.1)) return 'low swings $swing ($swung)';
  return null;
}

void main() {
  group('a design without changes', () {
    test('is its base at any tempo, note, rate and take', () {
      var n = 0;
      for (final base in _tones) {
        // (Another corner for each of them, all of them for a few.)
        final all = _some.contains(base) ? 4 : 1;
        for (var c = 0; c < all; c++, n++) {
          final beat = 60 / const [140, 230, 185, 155][n % 4];
          final hz = const [37.0, 62.0, 51.9, 41.2][(n ~/ 4 + n) % 4];
          final sr = n.isEven ? 48000 : 44100;
          final f = flavorOfBase(base);
          for (final held in [false, true]) {
            final s = BeatStrike(
              homeHz: hz,
              beat: beat,
              sec: held ? 2 * beat : beat,
              sr: sr,
              take: n % 4,
              variation: base.tone,
              cut: held ? KickCut.double : KickCut.whole,
              held: held,
            );
            final got = strikeDesign(_kick(base), s);
            expect(got.length, 2 * s.frames);
            expect(_apart(got, strikeBase(base, s), s.frames), 0);
            if (f == null) continue;
            // The very samples of the flavor, at its level.
            final want = f.strike(s), g = math.pow(10, f.gainDb / 20);
            for (var i = 0; i < want.length; i++) {
              if ((want[i] * g - got[i]).abs() > 1e-7) {
                fail('$base differs at $i: ${want[i] * g} ${got[i]}');
              }
            }
          }
        }
      }
    }, timeout: const Timeout(Duration(minutes: 10)));

    test('has its row in the table', () {
      for (final base in _tones) {
        final fit = kickFitOf(base);
        expect(fit.own, hasLength(kMoveSteps), reason: '$base');
        expect(fit.evening, hasLength(kMoveSteps), reason: '$base');
        expect(fit.ear, inInclusiveRange(4, 14), reason: '$base');
        expect(
          KickFit.ofRow(fit.toRow(), base.style).toRow(),
          fit.toRow(),
          reason: '$base',
        );
      }
    });
  });

  group('the stage', () {
    test('keeps the low of every tone steady and adds no clicks', () {
      final wrong = <String>[];
      for (final base in _tones) {
        final s = _held(3.2), from = strikeBase(base, s);
        for (final (name, d) in [
          ('favourite', _kick(base, move: _favourite)),
          (
            'two and quick',
            _kick(
              base,
              move: [BeatMove(Gallop.twoSteps), BeatMove(Gallop.quick)],
            ),
          ),
          ('hit, low', _kick(base, hitDb: 6, lowDb: 4)),
          (
            'all',
            _kick(
              base,
              hitDb: 3,
              lowDb: 2,
              fall: 6,
              metalDb: 2,
              bright: 0.3,
              dirt: 0.5,
              move: _favourite,
            ),
          ),
        ]) {
          final w = _wrong(d, s, from);
          if (w != null) wrong.add('$base $name: $w');
        }
        double click(Float32List x) => sharpest(x, 0.4 * _beat, 3 * _beat);
        final x = strikeDesign(_kick(base, move: _favourite), s);
        // (Where its own way has no metal the still one says what is in it.)
        final still = _kick(base, move: [BeatMove(Gallop.still)]);
        final added =
            click(x) - math.max(click(from), click(strikeDesign(still, s)));
        // (Rolling metal has a few sparks of its own just where this one is
        // open, and a calm bark by itself has less of them.)
        final most = switch (base.kick) {
          'krach_roll' => 1.7,
          'krach_bark' => 1.2,
          _ => 1,
        };
        if (added > most) wrong.add('$base favourite: clicks $added dB');
      }
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 15)));

    test('does so at both ends of every ball', () {
      final wrong = <String>[];
      for (final base in _some) {
        final s = _held(3.2), from = strikeBase(base, s);
        for (final (name, d) in [
          ('hit -', _kick(base, hitDb: -6)),
          ('fall short', _kick(base, fall: 14, fallMs: 20)),
          ('fall long', _kick(base, fall: 14, fallMs: 120)),
          ('low -', _kick(base, lowDb: -2)),
          ('metal -', _kick(base, metalDb: -12)),
          ('metal +', _kick(base, metalDb: 6)),
          ('dark', _kick(base, bright: -1)),
          ('bright', _kick(base, bright: 1)),
          ('dirt', _kick(base, dirt: 1)),
        ]) {
          final w = _wrong(d, s, from);
          if (w != null) wrong.add('$base $name: $w');
        }
      }
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('does so with every gallop, tempo, note and rate', () {
      final wrong = <String>[];
      var n = 0;
      final drawn = BeatMove.drawn([
        for (var i = 0; i < kMoveSteps; i++) i % 6 < 3 ? 0 : 30,
      ]);
      for (final base in _some) {
        for (final move in [
          for (final g in Gallop.values) BeatMove(g),
          drawn,
        ]) {
          final s = _held(
            3.2,
            beat: 60 / const [140, 230, 170, 200][n % 4],
            hz: const [37.0, 62.0, 46.25][n % 3],
            sr: n % 5 < 2 ? 48000 : 44100,
          );
          n++;
          final w = _wrong(_kick(base, move: [move]), s, strikeBase(base, s));
          if (w != null) {
            wrong.add('$base ${move.key} ${60 / s.beat} ${s.homeHz}: $w');
          }
        }
      }
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 10)));

    test('gives a shorter strike the same start', () {
      final wrong = <String>[];
      for (final base in _tones) {
        final d = _kick(
          base,
          hitDb: 4,
          lowDb: 2,
          fall: 7,
          metalDb: 2,
          bright: 0.4,
          dirt: 0.4,
          move: _favourite,
        );
        final long = _held(4), short = _held(2.5);
        // (All but the last 20 ms, where it ends.)
        final n = short.frames - 882;
        final raw = _apart(
          strikeRaw(d, _held(4 + _ahead)),
          strikeRaw(d, _held(2.5 + _ahead)),
          n,
        );
        final got = _apart(strikeDesign(d, long), strikeDesign(d, short), n);
        // (Pulled up by all the balls: what differs already is louder too, and
        // the edge of a stroke may lie a few hundredths of a ms elsewhere.)
        if (got > 0.03 + 10 * raw) wrong.add('$base: $got (raw $raw)');
      }
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 10)));

    test('leaves the air of a short kick alone', () {
      for (final base in _some) {
        const s = BeatStrike(
          homeHz: _home,
          beat: _beat,
          sec: _beat,
          cut: KickCut.half,
        );
        final from = strikeBase(base, s);
        final x = strikeDesign(
          _kick(base, hitDb: 6, lowDb: 4, dirt: 1, metalDb: 6, fall: 7),
          s,
        );
        double end(Float32List y) => levelOf(middleOf(y), 0.6 * _beat, 0.1);
        expect(
          end(x),
          lessThan(math.max(-60, end(from) + 12)),
          reason: '$base',
        );
      }
    });
  });

  group('the favourite gallop', () {
    List<double> metal(Float32List x) =>
        stepsOf(passed(middleOf(x), 700, high: true), _beat);

    test('is the kick it was read off', () {
      final base = _named('krach_dark'), s = _held(8);
      for (var t = 0; t < 3; t++) {
        // Through the recipe: to the last sample what it is today.
        final tone = base.withTone(t);
        final x = strikeRaw(_kick(tone, move: _favourite), s.electric);
        expect(
          _apart(x, strikeBase(tone, s.electric), s.frames),
          0,
          reason: '$t',
        );
      }
    });

    test('moves the metal of every kick in the same way', () {
      final s = _held(5.2);
      final like = metal(strikeBase(_named('krach_dark'), s.electric));
      // Kicks with next to nothing but low after the hit, and two whose metal
      // must not go down as far: near it, not the same.
      const near = {'Hardtekk', 'Tekk bounce', 'terror_fall', 'terror_pulse'};
      final wrong = <String>[];
      for (final base in _tones) {
        final x = strikeDesign(_kick(base, move: _favourite), s);
        final c = alike(metal(x), like);
        final other =
            near.contains(base.kick) ||
            base.ofStyle && near.contains(base.style);
        // (The metal of this one is a hum on the low note, and falls less far.)
        final hums = base.kick == 'krach_tone';
        final least = hums ? 0.74 : (other ? 0.86 : 0.93);
        if (c < least) wrong.add('$base: $c');
      }
      expect(wrong, isEmpty, reason: wrong.join('\n'));
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('starts again on the half of every sixth beat', () {
      for (final id in ['krach_dark', 'krach_wall', 'terror_drive']) {
        final x = strikeDesign(_kick(_named(id), move: _favourite), _held(8));
        final m = passed(middleOf(x), 700, high: true);
        // Against the beat before: gone again after the half.
        double after(int k) =>
            levelOf(m, (k + 0.76) * _beat, 0.1 * _beat) -
            levelOf(m, (k + 0.08) * _beat, 0.1 * _beat);
        expect(after(5), lessThan(after(4) - 6), reason: id);
        expect(after(6), greaterThan(after(5) + 6), reason: id);
      }
    });
  });
}
