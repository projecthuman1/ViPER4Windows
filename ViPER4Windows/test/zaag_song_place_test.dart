// Where the song stands while the kicks play ([SongPlace]): it comes up
// behind kicks that bury it, its low end stays theirs.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_voice.dart';

const _sr = 48000;
const _bars = 24;
const _beat = 0.4;

final _a = Analysis(
  bpm: 150,
  beats: [for (var i = 0; i < _bars * 4 + 1; i++) i * _beat],
  downbeat: 0,
  key: const SongKey(9, true, 0.8),
  barDb: [...List.filled(8, -30.0), ...List.filled(_bars - 8, -12.0)],
  duration: _bars * 4 * _beat,
);

/// A song of two notes: 110 Hz and 1 kHz.
Float32List _music() {
  final n = (_a.duration * _sr).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = 2 * math.pi * i / _sr;
    x[2 * i] = x[2 * i + 1] =
        0.12 * math.sin(110 * t) + 0.06 * math.sin(1000 * t);
  }
  return x;
}

/// A kick whose growl comes after the hit it is set by, all the way to the
/// next one ([grit]: how loud).
Float32List _kick(double grit) {
  final r = math.Random(3);
  final k = Float32List(_sr);
  for (var i = 0; i < _sr ~/ 2; i++) {
    final t = i / _sr;
    k[2 * i] = k[2 * i + 1] =
        0.5 * math.exp(-6 * t) * math.sin(2 * math.pi * 55 * t) +
        (t < 0.07 ? 0 : grit) * (r.nextDouble() * 2 - 1);
  }
  return k;
}

ZaagOptions _plain(SongPlace place) => ZaagOptions(
  fills: Fills.off,
  builds: false,
  structure: Structure.off,
  pauses: Pauses.off,
  songPlace: place,
);

(Float32List, RenderStats) _run(
  ZaagOptions o, {
  double grit = 0.4,
  SongVoice? voice,
  SongLift? lift,
}) {
  final x = _music(), kick = _kick(grit);
  final s = renderZaag(
    x,
    _sr,
    planKicks(_a, 1, o),
    (_) => kick,
    o,
    voice: voice,
    songLift: lift,
  );
  return (x, s);
}

/// The level of [hz] in [x] over bars [from] to [to].
double _at(Float32List x, double hz, int from, int to) {
  var c = 0.0, s = 0.0;
  final a = (_a.barStart(from) * _sr).round();
  final b = (_a.barStart(to) * _sr).round();
  for (var i = a; i < b; i++) {
    c += x[2 * i] * math.cos(2 * math.pi * hz * i / _sr);
    s += x[2 * i] * math.sin(2 * math.pi * hz * i / _sr);
  }
  return 2 * math.sqrt(c * c + s * s) / (b - a);
}

double _db(double x) => 20 * math.log(x) / math.ln10;

void main() {
  test('a buried song comes up, the further the more, its bass does not', () {
    final (was, s0) = _run(_plain(SongPlace.behind));
    final (clear, s1) = _run(_plain(SongPlace.clear));
    final (front, s2) = _run(_plain(SongPlace.front));
    expect((s0.songUpDb, s0.voiceUpDb), (0, 0));
    expect(s1.songUpDb, inInclusiveRange(1, kSongUpMax));
    expect(s2.songUpDb, closeTo(s1.songUpDb + 2, 0.01));
    // The kicks were set the same way: only the song moved.
    expect(s1.kickCorrDb, closeTo(s0.kickCorrDb, 1e-9));
    expect(s1.carveDb, closeTo(s0.carveDb, 1e-9));
    // Its note against its own bass, in the finished edit.
    double over(Float32List x) =>
        _db(_at(x, 1000, 12, 20) / _at(x, 110, 12, 20));
    expect(over(clear) - over(was), closeTo(s1.songUpDb, 1));
    expect(over(front) - over(was), closeTo(s2.songUpDb, 1));
    expect(_db(_at(front, 110, 12, 20) / _at(was, 110, 12, 20)), lessThan(0.5));
  });

  test('a song that is not buried stays as it is', () {
    final (was, _) = _run(_plain(SongPlace.behind), grit: 0);
    final (now, s) = _run(_plain(SongPlace.clear), grit: 0);
    expect(s.songUpDb, 0);
    expect(now, was);
  });

  test('louder kicks still come out louder over it', () {
    final o = _plain(SongPlace.clear), more = _plain(SongPlace.clear);
    more.kickDb = o.kickDb + 4;
    final a = _run(o).$2, b = _run(more).$2;
    // (The kicks go up by 4 and the song does not follow them.)
    expect(b.songUpDb, closeTo(a.songUpDb, 0.6));
  });

  test('the Vocals slider moves the voice, all the way up', () {
    double over(double db, SongPlace place) {
      final o = _plain(place)..vocalDb = db;
      final (x, _) = _run(o);
      return _db(_at(x, 1000, 12, 20) / _at(x, 55, 12, 20));
    }

    // (The kick's own note is the measure.)
    for (final place in const [SongPlace.behind, SongPlace.clear]) {
      final at = [
        for (final v in const [4.0, 9.0]) over(v, place),
      ];
      expect(at[1] - at[0], greaterThan(3), reason: place.name);
    }
  });

  test('a voice still further back comes up over the song', () {
    final n = (_a.duration * _sr).round() ~/ SongVoice.down;
    SongVoice voice(double amp) => SongVoice(
      Float32List.fromList([
        for (var i = 0; i < n; i++)
          amp * math.sin(2 * math.pi * 700 * i * SongVoice.down / _sr),
      ]),
      Float32List(n ~/ VoiceFrames.hop)..fillRange(0, n ~/ VoiceFrames.hop, 1),
    );
    final quiet = _run(_plain(SongPlace.clear), voice: voice(0.01)).$2;
    final loud = _run(_plain(SongPlace.clear), voice: voice(0.5)).$2;
    expect(quiet.voiceUpDb, kVoiceUpMax);
    expect(loud.voiceUpDb, 0);
    // One that stands [kVoiceNearer] over the song's place needs nothing, one
    // a little under that just the rest.
    final at = [
      for (final amp in const [0.03, 0.04, 0.16])
        _run(_plain(SongPlace.clear), voice: voice(amp)).$2.voiceUpDb,
    ];
    expect(at[1], inExclusiveRange(0, kVoiceUpMax));
    expect(at[0] - at[1], closeTo(20 * math.log(4 / 3) / math.ln10, 0.1));
    expect(at[2], 0);
    final off = _plain(SongPlace.clear)..vocalAhead = 0;
    expect(_run(off, voice: voice(0.01)).$2.voiceUpDb, 0);
    final behind = _run(_plain(SongPlace.behind), voice: voice(0.01)).$2;
    expect(behind.voiceUpDb, 0);
  });

  test('under long kicks the song stays about where it is next to them', () {
    ZaagOptions long(SongPlace p) => _plain(p)..longKicks = LongKicks.always;
    final plan = planKicks(_a, 1, long(SongPlace.front));
    final held = [
      for (final h in plan.hits)
        if (h.hold != null && h.maxLen > 0.6) h,
    ];
    expect(held, isNotEmpty);
    final (was, _) = _run(long(SongPlace.behind));
    final (now, s) = _run(long(SongPlace.front));
    expect(s.songUpDb, greaterThan(1));
    // How far the song came up over time, 50 ms at a time.
    double level(Float32List x, double t) {
      var c = 0.0, q = 0.0;
      final a = (t * _sr).round();
      for (var i = a; i < a + 2400; i++) {
        c += x[2 * i] * math.cos(2 * math.pi * 1000 * i / _sr);
        q += x[2 * i] * math.sin(2 * math.pi * 1000 * i / _sr);
      }
      return _db(2 * math.sqrt(c * c + q * q) / 2400 + 1e-6);
    }

    double up(double t) => level(now, t) - level(was, t);
    final part = plan.kickSections.first;
    final all = [
      for (var t = part.start + 0.05; t < part.end - 0.1; t += 0.05) up(t),
    ]..sort();
    // (The kick's growl is noise at that note too: not the last few.)
    final lo = all[all.length ~/ 10], hi = all[all.length * 9 ~/ 10];
    expect(hi - lo, lessThan(5));
  });

  test('half a dB of voice boost is no leap', () {
    double level(double ahead, double vocals) {
      final o = _plain(SongPlace.clear)
        ..vocalPump = VocalPump.off
        ..vocalAhead = ahead
        ..vocalDb = vocals;
      return _db(VoiceLift.of(planKicks(_a, 1, o), o, more: 6)!.levelAt(20, 1));
    }

    expect(level(0.5, 4), closeTo(1.5, 1e-9));
    expect(level(3, 4), closeTo(9, 1e-9));
    expect(level(3, 0.5), closeTo(4, 1e-9));
  });

  test('a part of long kicks only goes by those', () {
    final o = _plain(SongPlace.clear)..longKicks = LongKicks.always;
    final plan = planKicks(_a, 1, o);
    final long = [
      for (final h in plan.hits)
        if (h.hold != null) h,
    ];
    expect(long, isNotEmpty);
    final only = ZaagPlan(
      [
        // (One every two beats, for enough of them.)
        for (var b = 8 * 4; b < _bars * 4; b += 2)
          KickHit(b * _beat, 1, 2 * _beat, o.sidechain, hold: long.first.hold),
      ],
      plan.kickSections,
      plan.dropTimes,
      plan.kickBeat,
      barSec: plan.barSec,
      holdSpans: plan.holdSpans,
    );
    final x = _music(), kick = _kick(0.4);
    final s = renderZaag(x, _sr, only, (_) => kick, o);
    expect(s.songLift!.plain, s.songLift!.held);
  });

  test('a render takes the lift another one found', () {
    final (a, sa) = _run(_plain(SongPlace.clear));
    final (b, sb) = _run(_plain(SongPlace.clear), lift: sa.songLift);
    expect(sa.songLift, isNotNull);
    expect(b, a);
    expect(sb.songUps, sa.songUps);
    // Not what it would find itself.
    final more = SongLift(
      sa.songLift!.all,
      [for (final v in sa.songLift!.plain) v + 1],
      sa.songLift!.held,
      0,
    );
    final (_, sc) = _run(_plain(SongPlace.clear), lift: more);
    expect(sc.songUps.first.db, closeTo(sa.songUps.first.db + 1, 1e-9));
  });

  test('two parts that touch: no hole between them', () {
    double hole(SongPlace place) {
      final o = _plain(place);
      final at = _a.barStart(16);
      final plan = ZaagPlan(
        [
          for (var b = 8 * 4; b < _bars * 4; b++)
            KickHit(b * _beat, 1, _beat, o.sidechain),
        ],
        [Section(_a.barStart(8), at), Section(at, _a.duration)],
        [_a.barStart(8)],
        _beat,
        barSec: 4 * _beat,
      );
      final x = _music(), kick = _kick(0.4);
      final s = renderZaag(x, _sr, plan, (_) => kick, o);
      if (place != SongPlace.behind) expect(s.songUpDb, greaterThan(1));
      double level(double t) {
        var c = 0.0, q = 0.0;
        final a = (t * _sr).round();
        for (var i = a; i < a + 480; i++) {
          c += x[2 * i] * math.cos(2 * math.pi * 1000 * i / _sr);
          q += x[2 * i] * math.sin(2 * math.pi * 1000 * i / _sr);
        }
        return 2 * math.sqrt(c * c + q * q) / 480;
      }

      // (Against the same place around the kick before.)
      return _db(level(at - 0.01) / level(at - 0.01 - _beat));
    }

    expect(hole(SongPlace.front), closeTo(hole(SongPlace.behind), 1.5));
  });

  test('what plays along follows each part', () {
    final o = _plain(SongPlace.front);
    final plan = planKicks(_a, 1, o);
    final s = plan.kickSections.first;
    final mid = _a.barStart(16);
    ({double start, double end, double db}) x(double a, double b, double d) =>
        (start: a, end: b, db: d);
    final st = _run(o).$2;
    expect(st.songUps.first.start, closeTo(s.start, 1e-9));
    expect(mid, greaterThan(s.start));
    // What plays along follows its part: louder where the song came up more.
    final two = RenderStats(
      0,
      0,
      0,
      0,
      0,
      songUps: [x(0, 10, 0), x(10, 20, 6)],
    );
    expect(
      two.songUpAt(15) / two.songUpAt(5),
      closeTo(math.pow(10, 0.3), 1e-9),
    );
    expect(two.songUpAt(30), closeTo(two.songUpAt(5), 1e-9));
    expect(st.songUpAt(s.start + 1), closeTo(1, 1e-9));
  });

  test('kept with the settings, a style brings its own, older ones: Clear', () {
    final o = ZaagOptions(songPlace: SongPlace.front);
    final json = jsonDecode(jsonEncode(o.toJson())) as Map<String, dynamic>;
    expect(ZaagOptions.fromJson(json).songPlace, SongPlace.front);
    expect(
      ZaagOptions.fromJson({...json}..remove('songPlace')).songPlace,
      SongPlace.clear,
    );
    presetNamed('Terror')!.apply(o);
    expect(o.songPlace, SongPlace.clear);
  });
}
