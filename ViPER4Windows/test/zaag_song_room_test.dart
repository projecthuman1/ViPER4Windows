// The song under the KRACH kicks: it makes room for them at one level for as
// long as a drop lasts, over the kicks and between them, and is pressed into one
// with them. And the rhythms of the style: two bars that come round, one call a
// drop with the song alone.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_song_room.dart';
import 'package:viper4windows/services/zaag/zaag_voice.dart';

import 'zaag_flavor_test.dart' show fresh, hitsOf, planOf;

const _sr = 44100;
const _beat = 0.35;

double _db(double p) => 10 * math.log(p + 1e-12) / math.ln10;

/// The level of [x] (interleaved) from [a] to [b] seconds, dB.
double _level(Float32List x, double a, double b) {
  var s = 0.0;
  final i0 = (a * _sr).round(), i1 = (b * _sr).round();
  for (var i = 2 * i0; i < 2 * i1; i++) {
    s += x[i] * x[i];
  }
  return _db(s / (2 * (i1 - i0)));
}

Float32List _tone(double sec, double hz, double amp) {
  final x = Float32List(2 * (sec * _sr).round());
  for (var i = 0; i < x.length ~/ 2; i++) {
    x[2 * i] = x[2 * i + 1] = amp * math.sin(2 * math.pi * hz * i / _sr);
  }
  return x;
}

/// A voice at 600 Hz from [a] to [b] seconds of [sec].
SongVoice _voice(double sec, double a, double b, double amp) {
  const rate = _sr / SongVoice.down;
  final line = Float32List((sec * rate).round());
  final sung = Float32List(line.length ~/ VoiceFrames.hop);
  bool on(double t) => t >= a && t < b;
  for (var i = 0; i < line.length; i++) {
    if (on(i / rate)) line[i] = amp * math.sin(2 * math.pi * 600 * i / rate);
  }
  for (var k = 0; k < sung.length; k++) {
    if (on((k + 1) * VoiceFrames.hop / rate)) sung[k] = 1;
  }
  return SongVoice(line, sung);
}

const _rule = KickMixRule(songDownDb: 4.5, songHpHz: 300, sideDb: 4);

Analysis _song([List<int> drops = const [16, 24, 32]]) {
  const bpm = 170.0;
  final barDb = [
    ...List.filled(8, -30.0),
    for (final n in drops) ...[
      ...List.filled(n, -11.0),
      ...List.filled(8, -28.0),
    ],
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: List.filled(barDb.length, 9),
    duration: beats.last,
  );
}

ZaagPlan _plan(String id, int take) => planOf(
  fresh(kKrachStyle)
    ..kickFlavor = id
    ..highZaag = HighZaag.off
    ..landing = Landing.off,
  take: take,
  on: _song(),
);

/// Where the kicks of each bar of [s] start, sixteenths.
List<List<double>> _bars(ZaagPlan p, Section s) {
  final bar = 4 * p.kickBeat;
  final out = [
    for (var b = 0; b < ((s.end - s.start) / bar).round(); b++) <double>[],
  ];
  for (final h in hitsOf(p, s)) {
    final at = (h.t - s.start) / bar + 1e-3;
    if (at.floor() < out.length) out[at.floor()].add((at % 1) * 16);
  }
  return out;
}

void main() {
  test('only the KRACH kicks ask for it', () {
    const plain = KickMixRule();
    expect(plain.shapesSong, isFalse);
    expect(plain.pressK, isNull);
    for (final own in ownKicks.values) {
      for (final f in own.flavors) {
        final krach = own.voice == kKrachStyle;
        expect(f.mix.shapesSong, krach, reason: f.id);
        expect(f.mix.pressK != null, krach, reason: f.id);
      }
    }
  });

  group('room for the kicks', () {
    const sec = 16 * _beat * 4;
    const drop = [DropSpan(4 * _beat, 60 * _beat)];

    test('the song stays as it is around a drop', () {
      final x = _tone(sec, 1000, 0.2), was = Float32List.fromList(x);
      makeSongRoom(x, _sr, drop, _rule, voice: _voice(sec, 0, 0, 0));
      final a = 2 * (4 * _beat * _sr).round() - 128;
      final b = 2 * ((60 * _beat + 0.03) * _sr).round() + 128;
      expect(x.sublist(0, a), was.sublist(0, a));
      expect(x.sublist(b), was.sublist(b));
      expect(x.every((v) => v.isFinite), isTrue);
    });

    test('it has one level from the first kick to the last', () {
      final x = _tone(sec, 1000, 0.2);
      makeSongRoom(
        x,
        _sr,
        drop,
        _rule,
        stops: const [(20 * _beat, 23 * _beat)],
        voice: _voice(sec, 0, 0, 0),
      );
      final all = [
        for (var t = 4.2 * _beat; t < 59.8 * _beat; t += 0.02)
          _level(x, t, t + 0.02),
      ];
      expect(all.reduce(math.max) - all.reduce(math.min), lessThan(0.8));
      expect(all.first, lessThan(_level(x, 0, _beat) - 4));
    });

    test('its low middle is there again where the kicks stop for longer', () {
      final x = _tone(sec, 160, 0.2);
      makeSongRoom(
        x,
        _sr,
        drop,
        _rule,
        stops: const [(20 * _beat, 23 * _beat)],
        voice: _voice(sec, 0, 0, 0),
      );
      double at(double beat) => _level(x, beat * _beat, (beat + 1) * _beat);
      expect(at(21), greaterThan(at(18) + 6));
      expect(at(24), closeTo(at(18), 0.3));
    });

    test('it comes back little by little with a kick that rings on', () {
      final x = _tone(sec, 1000, 0.2);
      makeSongRoom(x, _sr, const [
        DropSpan(4 * _beat, 40 * _beat, 48 * _beat),
      ], _rule);
      final all = [
        for (var b = 38.0; b < 50; b += 0.25)
          _level(x, b * _beat, (b + 0.25) * _beat),
      ];
      for (var i = 1; i < all.length; i++) {
        expect(all[i] - all[i - 1], inInclusiveRange(-0.1, 0.8));
      }
      expect(all.last - all.first, greaterThan(3));
    });

    test('where the music itself stops its echo is not held back', () {
      // (Half a beat before a last kick; the song is 20 dB down in it.)
      const quiet = [(39.5 * _beat, 40 * _beat)];
      const ends = [DropSpan(4 * _beat, 40 * _beat, 48 * _beat)];
      final x = _tone(sec, 160, 0.02), was = Float32List.fromList(x);
      makeSongRoom(x, _sr, ends, _rule, quiet: quiet);
      const a = 39.5 * _beat + 0.02, b = 40 * _beat - 0.02;
      expect(_level(x, a, b), closeTo(_level(was, a, b), 0.3));
      expect(
        _level(x, 30 * _beat, 39 * _beat),
        lessThan(_level(was, 30 * _beat, 39 * _beat) - 6),
      );
      final p = DropPress(
        was.length ~/ 2,
        _sr,
        ends,
        master: 1,
        ceiling: 0.815,
        kicks: const [(4 * _beat, 39.5 * _beat), (40 * _beat, 48 * _beat)],
        quiet: quiet,
      );
      expect(
        _level(p.of(was, 9, song: was), a, b),
        closeTo(_level(was, a, b) + 9, 0.3),
      );
    });

    test('singing is not cut, and stays as loud as it was', () {
      // (All of the song is the voice; its line holds .6 of it.)
      final x = _tone(sec, 600, 0.2), was = Float32List.fromList(x);
      final frames = x.length ~/ 2;
      final sung = Float32List(frames);
      makeSongRoom(
        x,
        _sr,
        drop,
        const KickMixRule(songDownDb: 4.5),
        voice: _voice(sec, 0, sec, 0.12),
        voiceOn: Float32List(frames)..fillRange(0, frames, 1),
        sung: sung,
      );
      for (var i = 0; i < frames; i++) {
        x[2 * i] += sung[i];
        x[2 * i + 1] += sung[i];
      }
      for (var t = 5 * _beat; t < 58 * _beat; t += 0.06) {
        expect(
          _level(x, t, t + 0.05) - _level(was, t, t + 0.05),
          closeTo(0, 0.6),
          reason: '$t',
        );
      }
    });

    test('a song nobody found a voice in is held back less', () {
      final known = _tone(sec, 1000, 0.2), unsure = _tone(sec, 1000, 0.2);
      makeSongRoom(known, _sr, drop, _rule, voice: _voice(sec, 0, 0, 0));
      makeSongRoom(unsure, _sr, drop, _rule);
      expect(
        _level(unsure, 5 * _beat, 40 * _beat),
        greaterThan(_level(known, 5 * _beat, 40 * _beat) + 1),
      );
    });
  });

  group('the press', () {
    const ceiling = 0.841;
    DropPress press(Float32List x, {Float32List? sung}) => DropPress(
      x.length ~/ 2,
      _sr,
      const [DropSpan(1, 3)],
      master: 1,
      ceiling: ceiling,
      sung: sung,
      kicks: const [(1, 2), (2, 3)],
    );

    test('makes the drops loud and leaves the rest alone', () {
      final x = _tone(4, 50, 0.5);
      final y = press(x).of(x, 6);
      expect(y.sublist(0, 2 * _sr - 200), x.sublist(0, 2 * _sr - 200));
      expect(y.sublist(7 * _sr), x.sublist(7 * _sr));
      expect(_level(y, 1.2, 2.8), greaterThan(_level(x, 1.2, 2.8) + 4));
      final peak = y.fold(0.0, (m, v) => math.max(m, v.abs()));
      expect(peak, lessThan(ceiling * 1.03));
    });

    test('a quiet drop only gets louder', () {
      final x = _tone(4, 200, 0.1);
      final y = press(x).of(x, 6);
      for (var i = 3 * _sr; i < 5 * _sr; i++) {
        expect(y[i], closeTo(x[i] * 1.99526, 1e-4));
      }
    });

    test('a held kick does not heave with the words over it', () {
      final x = _tone(4, 50, 1);
      final sung = Float32List(4 * _sr);
      // Words of a fifth of a second.
      for (var i = 0; i < sung.length; i++) {
        final on = (i / _sr * 5).floor().isEven;
        if (on) sung[i] = 0.35 * math.sin(2 * math.pi * 900 * i / _sr);
      }
      final p = press(x, sung: sung);
      final y = p.of(x, 3);
      // (The kick alone: what the words leave of it.)
      for (var i = 0; i < y.length ~/ 2; i++) {
        final v = 0.5 * (y[2 * i] + y[2 * i + 1]);
        y[2 * i] = y[2 * i + 1] = v;
      }
      double low(double t) {
        var c = 0.0, s = 0.0;
        const n = _sr ~/ 10;
        for (var i = 0; i < n; i++) {
          final j = (t * _sr).round() + i;
          c += y[2 * j] * math.cos(2 * math.pi * 50 * j / _sr);
          s += y[2 * j] * math.sin(2 * math.pi * 50 * j / _sr);
        }
        return _db((c * c + s * s) / n / n);
      }

      for (final from in const [1.05, 2.05]) {
        final all = [for (var t = from; t < from + 0.8; t += 0.05) low(t)];
        expect(
          all.reduce(math.max) - all.reduce(math.min),
          lessThan(0.5),
          reason: '$from',
        );
      }
    });

    test('song and singing are as loud between the kicks as under them', () {
      // A held kick and two short ones, round and round.
      const len = 9.0, from = 1.0, to = 7.4;
      final kick = _tone(len, 47, 0.9), song = _tone(len, 1000, 0.05);
      final spans = <(double, double)>[
        for (var t = from; t < to - 0.1; t += 1.6) ...[
          (t, t + 0.6),
          (t + 0.8, t + 0.95),
          (t + 1.15, t + 1.4),
        ],
      ];
      final both = Float32List(kick.length);
      final sung = Float32List(both.length ~/ 2);
      for (var i = 0; i < both.length; i++) {
        final t = (i ~/ 2) / _sr;
        final on = spans.any((s) => t >= s.$1 && t < s.$2);
        both[i] = song[i] + (on ? kick[i] : 0);
        sung[i ~/ 2] = 0.1 * math.sin(2 * math.pi * 600 * t);
      }
      final p = DropPress(
        both.length ~/ 2,
        _sr,
        const [DropSpan(from, to)],
        master: 1,
        ceiling: ceiling,
        sung: sung,
        kicks: spans,
      );
      // How loud the tone at [hz] is: between the kicks against under them.
      (double, double) jumps(Float32List y) {
        double tone(double hz, bool gaps) {
          var p = 0.0;
          var n = 0;
          for (final (i, s) in spans.indexed) {
            if (i + 1 == spans.length) break;
            final a = (gaps ? s.$2 : s.$1) + 0.02;
            // (Whole waves of all three tones, 20 ms at a time.)
            final b = (gaps ? spans[i + 1].$1 : s.$2) - 0.01;
            for (var t = a; t + 0.02 <= b; t += 0.02) {
              var c = 0.0, d = 0.0;
              final at = (t * _sr).round(), m = (0.02 * _sr).round();
              for (var i = at; i < at + m; i++) {
                final v = y[2 * i] + y[2 * i + 1];
                final w = 1 - math.cos(2 * math.pi * (i - at) / m);
                c += w * v * math.cos(2 * math.pi * hz * i / _sr);
                d += w * v * math.sin(2 * math.pi * hz * i / _sr);
              }
              p += c * c + d * d;
              n++;
            }
          }
          return _db(p / n);
        }

        return (
          tone(1000, true) - tone(1000, false),
          tone(600, true) - tone(600, false),
        );
      }

      // (Without telling song and kick apart it jumps up in every gap.)
      expect(jumps(p.of(both, 9)).$1, greaterThan(5));
      final (music, voice) = jumps(p.of(both, 9, song: song));
      expect(music, inInclusiveRange(-5.0, 0.0));
      expect(voice, inInclusiveRange(-5.0, 0.0));
      final (alone, _) = jumps(p.partOf(song, both, 9));
      expect(alone, inInclusiveRange(-5.0, 0.5));
    });

    test('the song is heard over a kick that holds, sung or not', () {
      // The level of [hz] over the held kick, and of all of it; with somebody
      // singing up to 2 s or nobody, the kicks turned up by [db].
      (double, double, double) heard(
        double hz, {
        bool words = false,
        double db = 0,
      }) {
        final song = _tone(4, hz, 0.12), kick = _tone(4, 47, 0.9);
        final x = Float32List(song.length), sung = Float32List(4 * _sr);
        for (var i = 0; i < x.length; i++) {
          final t = (i ~/ 2) / _sr;
          x[i] = song[i] + (t >= 1 && t < 2.6 ? kick[i] : 0);
        }
        if (words) {
          for (var i = 0; i < 2 * _sr; i++) {
            sung[i] = 0.4 * math.sin(2 * math.pi * 700 * i / _sr);
          }
        }
        final p = DropPress(
          x.length ~/ 2,
          _sr,
          const [DropSpan(1, 3)],
          master: 1,
          ceiling: ceiling,
          kickDb: db,
          sung: sung,
          kicks: const [(1, 2.6)],
        );
        final y = p.of(x, 9, song: song);
        double tone(double from, double to) {
          var c = 0.0, s = 0.0;
          final a = (from * _sr).round(), b = (to * _sr).round();
          for (var i = a; i < b; i++) {
            c += y[2 * i] * math.cos(2 * math.pi * hz * i / _sr);
            s += y[2 * i] * math.sin(2 * math.pi * hz * i / _sr);
          }
          return _db((c * c + s * s) / (b - a) / (b - a));
        }

        return (tone(1.2, 1.6), tone(2.2, 2.5), tone(2.7, 2.95));
      }

      final (over, _, between) = heard(1000);
      // (Its middle and its highs: the low end is the kick's.)
      expect(over, greaterThan(heard(110).$1 + 8));
      expect(over, closeTo(heard(400).$1, 4));
      expect(over, closeTo(heard(7000).$1, 5));
      expect(between, closeTo(over - 2, 2));
      // Under the words as well as after them.
      final (under, after, _) = heard(1000, words: true);
      expect(under, closeTo(over, 2.5));
      expect(after, closeTo(under, 2));
      // Kicks that are turned up take some of it.
      expect(heard(1000, db: 6).$1, lessThan(over - 1));
    });

    test('a quiet word next to loud ones stays the quieter one', () {
      final sung = Float32List(4 * _sr);
      for (var i = 0; i < sung.length; i++) {
        final t = i / _sr;
        final amp = t >= 1.8 && t < 2.1 ? 0.05 : 0.2;
        sung[i] = amp * math.sin(2 * math.pi * 700 * i / _sr);
      }
      final y = press(
        Float32List(8 * _sr),
        sung: sung,
      ).of(Float32List(8 * _sr), 6);
      expect(
        _level(y, 1.4, 1.7) - _level(y, 1.85, 2.05),
        closeTo(20 * math.log(4) / math.ln10, 1.5),
      );
    });

    test('neither the song nor the middle of a held kick moves with the words '
        'over it', () {
      const len = 7.0;
      // (A held kick with something in its middle, and a song.)
      final low = _tone(len, 50, 0.7), roar = _tone(len, 1300, 0.12);
      final song = _tone(len, 1000, 0.1), both = Float32List(low.length);
      final sung = Float32List(both.length ~/ 2);
      for (var i = 0; i < both.length; i++) {
        final t = (i ~/ 2) / _sr;
        both[i] = song[i] + (t >= 1 && t < 6 ? low[i] + roar[i] : 0);
        // Words of a quarter of a second, half a second apart, for a line of
        // three seconds; before and after it nobody sings.
        final word = t >= 2 && t < 5 && (t * 4).floor() % 3 == 0;
        if (i.isEven && word) {
          sung[i ~/ 2] = 0.3 * math.sin(2 * math.pi * 700 * t);
        }
      }
      final y = DropPress(
        both.length ~/ 2,
        _sr,
        const [DropSpan(1, 6)],
        master: 1,
        ceiling: ceiling,
        sung: sung,
        kicks: const [(1, 6)],
      ).of(both, 9, song: song);
      double tone(double hz, double t) {
        var c = 0.0, s = 0.0;
        const n = _sr ~/ 25;
        for (var i = 0; i < n; i++) {
          final j = (t * _sr).round() + i;
          final w = 1 - math.cos(2 * math.pi * i / n);
          c += w * y[2 * j] * math.cos(2 * math.pi * hz * j / _sr);
          s += w * y[2 * j] * math.sin(2 * math.pi * hz * j / _sr);
        }
        return _db((c * c + s * s) / n / n);
      }

      for (final hz in const [1000.0, 1300.0]) {
        final all = [for (var t = 1.1; t < 5.8; t += 0.04) tone(hz, t)];
        // Not with a word: no leap within a tenth of a second...
        for (var i = 3; i < all.length; i++) {
          expect(
            (all[i] - all[i - 3]).abs(),
            lessThan(2),
            reason: '$hz ${1.1 + i * 0.04}',
          );
        }
        // ...and one level all through the line.
        final line = all.sublist(24, 94);
        expect(
          line.reduce(math.max) - line.reduce(math.min),
          lessThan(2),
          reason: '$hz',
        );
      }
    });

    test('a stop is not left as good as empty, and no louder for it', () {
      const len = 6.0, from = 1.0, to = 5.0;
      const spans = [(1.0, 2.6), (3.1, 3.4), (3.55, 5.0)];
      final kick = _tone(len, 47, 0.9);
      for (final (hz, amp, more) in const [
        (150.0, 0.02, true),
        (1000.0, 0.02, false),
        (1000.0, 0.25, false),
      ]) {
        final song = _tone(len, hz, amp);
        final both = Float32List(kick.length);
        for (var i = 0; i < both.length; i++) {
          final t = (i ~/ 2) / _sr;
          final on = spans.any((s) => t >= s.$1 && t < s.$2);
          both[i] = song[i] + (on ? kick[i] : 0);
        }
        final p = DropPress(
          both.length ~/ 2,
          _sr,
          const [DropSpan(from, to)],
          master: 1,
          ceiling: ceiling,
          kicks: spans,
        );
        final y = p.of(both, 9, song: song);
        final stop = _level(y, 2.7, 3.0), gap = _level(y, 3.43, 3.52);
        final under = _level(y, 1.2, 2.4);
        // (Only the stop, not the short gap between two kicks.)
        expect(stop - gap, more ? greaterThan(3) : closeTo(0, 1));
        expect(stop, lessThan(under - 6));
        // (What plays on top of the press is loud enough by itself.)
        expect(
          stop,
          greaterThan(_db(ceiling * ceiling) - kStillDb - (more ? 20 : 3)),
        );
        if (more) expect(stop, lessThan(_db(ceiling * ceiling) - kStillDb + 1));
      }
    });

    test(
      'a kick that rings on after a drop starts a little under how it ends',
      () {
        const beat = 0.35, end = 1 + 16 * beat;
        for (final amp in const [0.2, 0.5]) {
          final song = _tone(12, 1000, 0.03), x = Float32List.fromList(song);
          final loud = _tone(12, 47, 0.5), last = _tone(12, 47, amp);
          for (var i = 2 * _sr; i < x.length; i++) {
            final t = (i ~/ 2) / _sr;
            if (t < end) {
              x[i] += loud[i];
            } else if (t < end + 3) {
              x[i] += last[i] * math.exp(-(t - end) / 1.5);
            }
          }
          final d = [const DropSpan(1, end, end + 3)];
          final p = DropPress(
            x.length ~/ 2,
            _sr,
            d,
            master: 1,
            ceiling: ceiling,
            kicks: [
              for (var b = 0; b < 16; b++) (1 + b * beat, 1 + (b + 1) * beat),
              (end, end + 3),
            ],
          );
          final g = p.landings(p.of(x, 6, song: song), x, song, 6, beat).single;
          expect(g, amp < 0.4 ? greaterThan(1.5) : lessThan(1.5));
          for (var i = 2 * (end * _sr).round(); i < x.length; i++) {
            x[i] = song[i] + (x[i] - song[i]) * g;
          }
          final y = p.of(x, 6, song: song);
          expect(
            _level(y, end + 0.01, end + 2 * beat) -
                _level(y, end - 8 * beat, end),
            closeTo(-kLandUnderDb, 0.7),
            reason: '$amp',
          );
        }
      },
    );

    test('the song alone is as loud as it is in the whole', () {
      final kick = _tone(4, 50, 1), song = _tone(4, 1000, 0.2);
      final both = Float32List(kick.length);
      for (var i = 0; i < both.length; i++) {
        both[i] = kick[i] + song[i];
      }
      final p = press(both);
      final alone = p.partOf(song, both, 3);
      expect(alone.sublist(0, 2 * _sr - 200), song.sublist(0, 2 * _sr - 200));
      // The song's own tone in each, without the kick's overtones.
      final whole = p.of(both, 3, song: song);
      double tone(Float32List x) {
        var c = 0.0, s = 0.0;
        for (var i = (1.2 * _sr).round(); i < (2.8 * _sr).round(); i++) {
          c += x[2 * i] * math.cos(2 * math.pi * 1000 * i / _sr);
          s += x[2 * i] * math.sin(2 * math.pi * 1000 * i / _sr);
        }
        return _db(c * c + s * s);
      }

      expect(tone(alone), closeTo(tone(whole), 1));
    });
  });

  test('a KRACH edit: loud drops, and its song alone for the editor sounds '
      'as it does in it', () {
    final a = _song();
    final o = fresh(kKrachStyle)..kickFlavor = 'krach_wall_first';
    final p = planOf(o, take: 1, on: a);
    final n = (a.duration * _sr).round();
    final r = math.Random(3);
    final song = Float32List(2 * n);
    for (var i = 0; i < song.length; i++) {
      song[i] = 0.1 * (2 * r.nextDouble() - 1);
    }
    final kick = _tone(0.5, 52, 0.89);
    Float32List render({bool bed = false}) {
      final x = Float32List.fromList(song);
      final stats = renderZaag(x, _sr, p, (_) => kick, o, bed: bed);
      expect(stats.pressDb, greaterThan(0));
      return x;
    }

    final full = render(), bed = render(bed: true);
    final peak = full.fold(0.0, (m, v) => math.max(m, v.abs()));
    expect(peak, lessThan(0.861));
    // How much of the song there is from [t] on, dB.
    double of(Float32List x, double t) {
      var xy = 0.0, yy = 0.0;
      final from = 2 * (t * _sr).round();
      for (var i = from; i < from + _sr ~/ 2; i++) {
        xy += x[i] * song[i];
        yy += song[i] * song[i];
      }
      return 20 * math.log(xy / yy) / math.ln10;
    }

    final s = p.kickSections[1];
    var far = 0.0;
    var k = 0;
    for (var t = s.start + 0.1; t < s.end - 0.5; t += 0.25) {
      far += (of(full, t) - of(bed, t)).abs();
      k++;
    }
    expect(far / k, lessThan(1.5));
    final rest = p.kickSections.first.start / 2;
    expect(of(full, rest), closeTo(of(bed, rest), 0.1));
    // Loud, and the parts around the drops far under them.
    expect(_level(full, s.start, s.end), greaterThan(-9));
    expect(
      _level(full, s.start, s.end) - _level(full, rest - 1, rest + 1),
      greaterThan(5),
    );
  });

  test('a KRACH edit: the song does not jump up where a kick stops', () {
    final a = _song(const [16, 24]);
    final sec = a.duration;
    final n = (sec * _sr).round();
    final r = math.Random(5);
    // (Somebody sings all the time.)
    final voice = _voice(sec, 0, sec, 0.1);
    final noise = Float32List(2 * n), song = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      final v = voice.at(i);
      for (var c = 0; c < 2; c++) {
        noise[2 * i + c] = 0.06 * (2 * r.nextDouble() - 1);
        song[2 * i + c] = noise[2 * i + c] + v;
      }
    }
    final kick = _tone(1.5, 52, 0.89);
    // (The slow ride of the volume may add a little of its own.)
    for (final (id, smooth) in const [
      ('krach_wall_first', false),
      ('krach_all', false),
      ('krach_wall_first', true),
      ('krach_all', true),
    ]) {
      final more = smooth ? 0.5 : 0.0;
      final x = Float32List.fromList(song);
      final p = planOf(fresh(kKrachStyle)..kickFlavor = id, take: 1, on: a);
      final o = fresh(kKrachStyle)
        ..kickFlavor = id
        ..smoothVolume = smooth;
      renderZaag(x, _sr, p, (_) => kick, o, voice: voice);
      // How much of [y] there is from [t] to [u], as a level.
      double of(double Function(int i, int c) y, double t, double u) {
        var xy = 0.0, yy = 0.0;
        for (var i = (t * _sr).round(); i < (u * _sr).round(); i++) {
          for (var c = 0; c < 2; c++) {
            final v = y(i, c);
            xy += x[2 * i + c] * v;
            yy += v * v;
          }
        }
        return xy / yy;
      }

      for (final s in p.kickSections) {
        final hits = [
          for (final h in hitsOf(p, s))
            if (h.maxLen > 0.02) h,
        ];
        var under = 0.0, between = 0.0, u = 0.0, b = 0.0;
        var vu = 0.0, vb = 0.0, nu = 0.0, nb = 0.0;
        for (var i = 0; i + 1 < hits.length; i++) {
          final end = math.min(hits[i].t + hits[i].maxLen, hits[i + 1].t);
          for (final (t0, t1, gap) in [
            (hits[i].t + 0.02, end - 0.01, false),
            (end + 0.015, hits[i + 1].t - 0.01, true),
          ]) {
            if (t1 - t0 < 0.05) continue;
            final w = t1 - t0;
            final g = of((i, c) => noise[2 * i + c], t0, t1) * w;
            final v = of((i, _) => voice.at(i), t0, t1) * w;
            if (gap) {
              between += g;
              b += w;
              (vb, nb) = (vb + v, nb + w);
            } else {
              under += g;
              u += w;
              (vu, nu) = (vu + v, nu + w);
            }
          }
        }
        expect(b, greaterThan(0.25));
        double jump(double b, double u) => 20 * math.log(b / u) / math.ln10;
        // (A longer stop that would be as good as empty may take a little more.)
        expect(
          jump(between / b, under / u),
          inInclusiveRange(-5.0, kStillUpDb - kBetweenDb + 0.5 + more),
          reason: '$id ${s.start} song, smooth $smooth',
        );
        expect(
          jump(vb / nb, vu / nu),
          inInclusiveRange(-5.0, 0.5 + more),
          reason: '$id ${s.start} voice, smooth $smooth',
        );
      }
    }
  });

  test(
    'a KRACH edit: in the drops the song leaves the low end to the kicks',
    () {
      final a = _song(const [16]);
      final sec = a.duration;
      final n = (sec * _sr).round();
      final r = math.Random(5);
      // Words of a quarter of a second, a good second apart.
      const rate = _sr / SongVoice.down;
      final line = Float32List((sec * rate).round());
      final sings = Float32List(line.length ~/ VoiceFrames.hop);
      bool word(double t) => (t * 4).floor() % 6 == 0;
      for (var i = 0; i < line.length; i++) {
        if (!word(i / rate)) continue;
        line[i] = 0.2 * math.sin(2 * math.pi * 600 * i / rate);
      }
      for (var k = 0; k < sings.length; k++) {
        if (word((k + 1) * VoiceFrames.hop / rate)) sings[k] = 1;
      }
      final voice = SongVoice(line, sings);
      // A song of two tones, its low end and its middle (on no overtone of the
      // kick).
      const deep = 160.0, middle = 1480.0;
      final song = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final w = 2 * math.pi * i / _sr;
        final v = 0.05 * (math.sin(deep * w) + math.sin(middle * w));
        for (var c = 0; c < 2; c++) {
          song[2 * i + c] = 0.01 * (2 * r.nextDouble() - 1) + v + voice.at(i);
        }
      }
      final o = fresh(kKrachStyle)..kickFlavor = 'krach_wall_first';
      final p = planOf(o, take: 1, on: a);
      final kick = _tone(1.5, 52, 0.89), x = Float32List.fromList(song);
      renderZaag(x, _sr, p, (_) => kick, o, voice: voice);
      // How loud the tone at [hz] is from [t] on, dB.
      double tone(double hz, double t, double sec) {
        var c = 0.0, s = 0.0;
        final from = (t * _sr).round(), m = (sec * _sr).round();
        for (var i = from; i < from + m; i++) {
          final v =
              (x[2 * i] + x[2 * i + 1]) * math.sin(math.pi * (i - from) / m);
          c += v * math.cos(2 * math.pi * hz * i / _sr);
          s += v * math.sin(2 * math.pi * hz * i / _sr);
        }
        return _db((c * c + s * s) / m / m);
      }

      final s = p.kickSections.single;
      final under = tone(deep, s.start + 1, 8) - tone(middle, s.start + 1, 8);
      final before = tone(deep, 2, 4) - tone(middle, 2, 4);
      expect(under, lessThan(before - 26));
    },
  );

  test('what the user turns works on a KRACH edit: Music in the drops, Vocals, '
      'one kick', () {
    final a = _song(const [16]);
    final sec = a.duration;
    final n = (sec * _sr).round();
    final r = math.Random(3);
    // A quiet song, and somebody singing over the second half of its drop.
    final from = 16 * 240 / a.bpm, to = 24 * 240 / a.bpm;
    final voice = _voice(sec, from, to, 0.1);
    final noise = Float32List(2 * n), song = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      final v = voice.at(i);
      for (var c = 0; c < 2; c++) {
        noise[2 * i + c] = 0.06 * (2 * r.nextDouble() - 1);
        song[2 * i + c] = noise[2 * i + c] + v;
      }
    }
    final kick = _tone(0.5, 52, 0.89);
    // How much of the song before anybody sings, and of the singing, is in the
    // drop, dB.
    (double, double) play(void Function(ZaagOptions o) set) {
      final o = fresh(kKrachStyle)..kickFlavor = 'krach_wall_first';
      set(o);
      final x = Float32List.fromList(song);
      final p = planOf(o, take: 1, on: a);
      final stats = renderZaag(x, _sr, p, (_) => kick, o, voice: voice);
      expect(stats.pressDb, greaterThan(0));
      expect(x.fold(0.0, (m, v) => math.max(m, v.abs())), lessThan(1));
      var xn = 0.0, nn = 0.0, xv = 0.0, vv = 0.0;
      final early = 10 * 240 / a.bpm;
      for (var i = (early * _sr).round(); i < (from - 0.5) * _sr; i++) {
        for (var c = 0; c < 2; c++) {
          xn += x[2 * i + c] * noise[2 * i + c];
          nn += noise[2 * i + c] * noise[2 * i + c];
        }
      }
      for (var i = ((from + 0.5) * _sr).round(); i < (to - 0.5) * _sr; i++) {
        final v = voice.at(i);
        for (var c = 0; c < 2; c++) {
          xv += x[2 * i + c] * v;
          vv += v * v;
        }
      }
      return (_db(xn * xn / nn / nn), _db(xv * xv / vv / vv));
    }

    final clear = play((o) {});
    final behind = play((o) => o.songPlace = SongPlace.behind);
    final front = play((o) => o.songPlace = SongPlace.front);
    expect(clear.$1, greaterThan(behind.$1 + 1.8));
    expect(front.$1, greaterThan(clear.$1 + 0.3));
    final loud = play((o) => o.vocalDb += 4);
    final ahead = play((o) => o.vocalAhead += 3);
    expect(ahead.$2, greaterThan(clear.$2 + 0.3));
    final off = play((o) => o.vocalDb = 0);
    expect(off.$2, lessThan(clear.$2 - 2));
    expect(loud.$2, greaterThan(clear.$2 + 0.3));
    final one = play((o) => o.kickFlavor = 'krach_wall');
    expect(one.$2, closeTo(clear.$2, 4));
  });

  group('the rhythms of KRACH', () {
    final own = ownKicks[kKrachStyle]!;

    test('the low goes on under almost every beat of a drop', () {
      for (final plan in own.plans) {
        for (var take = 1; take <= 4; take++) {
          final p = _plan(plan.id, take);
          for (final s in p.kickSections) {
            // A kick struck on it, or held over it.
            final hits = hitsOf(p, s), k = p.kickBeat;
            final beats = ((s.end - s.start) / k).round();
            var on = 0;
            for (var b = 0; b < beats; b++) {
              final t = s.start + b * k;
              if (hits.any(
                (h) => h.t < t + 0.08 * k && h.t + h.maxLen > t + 0.4 * k,
              )) {
                on++;
              }
            }
            expect(
              on / beats,
              greaterThan(0.7),
              reason: '${plan.id} $take ${s.start}',
            );
          }
        }
      }
    });

    test('a bar is mostly the one two bars before it', () {
      for (final plan in own.plans) {
        var same = 0, of = 0;
        for (var take = 1; take <= 4; take++) {
          final p = _plan(plan.id, take);
          for (final s in p.kickSections) {
            final bars = _bars(p, s);
            for (var b = 2; b < bars.length; b++) {
              if (b % 8 < 2) continue;
              for (final (x, y) in [
                (bars[b], bars[b - 2]),
                (bars[b - 2], bars[b]),
              ]) {
                of += x.length;
                same += x
                    .where((at) => y.any((a) => (a - at).abs() < 0.3))
                    .length;
              }
            }
          }
        }
        expect(same / of, greaterThan(0.6), reason: plan.id);
      }
    });

    test(
      'the song is alone for a moment before a call, once in a long drop',
      () {
        for (final plan in own.plans) {
          for (var take = 1; take <= 4; take++) {
            final p = _plan(plan.id, take);
            for (final s in p.kickSections) {
              final hits = hitsOf(p, s);
              final long = (s.end - s.start) / (4 * p.kickBeat) > 15.5;
              var alone = 0;
              for (var i = 1; i < hits.length; i++) {
                final from = hits[i - 1].t + hits[i - 1].maxLen;
                if (hits[i].t - from > 0.9 * p.kickBeat) alone++;
              }
              expect(
                alone,
                long ? 1 : 0,
                reason: '${plan.id} $take ${s.start}',
              );
            }
          }
        }
      },
    );

    test('one run over the chord in a drop at the most', () {
      for (final plan in own.plans) {
        for (var take = 1; take <= 8; take++) {
          final p = _plan(plan.id, take);
          for (final s in p.kickSections) {
            final rises = <int, Set<int>>{};
            for (final h in hitsOf(p, s)) {
              final bar = ((h.t - s.start) / (4 * p.kickBeat) + 1e-3).floor();
              (rises[bar] ??= {}).add(h.rise);
            }
            expect(
              rises.values.where((r) => r.length > 2).length,
              lessThan(2),
              reason: '${plan.id} $take',
            );
          }
        }
      }
    });
  });
}
