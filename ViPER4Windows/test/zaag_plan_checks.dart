// Checks on kick plans that several tests share: notes in the song's key,
// build kicks that don't rub against their bar, hits on the kick grid; the
// Rechnung regression song, plans as the app makes them, the golden plan
// key, and temp folders that clean up after themselves.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart' show KickEngine;
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

/// Options of preset [name], at [randomize] (Off by default, so a test's
/// structure stays fixed whatever the take).
ZaagOptions preset(String name, {Randomize randomize = Randomize.off}) {
  final o = ZaagOptions();
  zaagPresets.firstWhere((p) => p.name == name).apply(o);
  return o..randomize = randomize;
}

/// [o] with the kicks from before the flavors (P4.3): the styles that have
/// some ([ownKicks]) play the planner's patterns, riffs and fills then, which
/// is what a test of those is about.
ZaagOptions before44(ZaagOptions o) => o..kickEngine = KickEngine.p43;

/// [o] at the kick tempo of before the song sped up for the style: a test of
/// two kicks a beat on a 128 BPM song, or of plans recorded then.
ZaagOptions beforeFast(ZaagOptions o) {
  final (bpm, lo, hi) = switch (o.style) {
    'Uptempo' => (200.0, 190.0, 220.0),
    'Raw uptempo' => (205.0, 195.0, 225.0),
    'Frenchcore' => (200.0, 190.0, 215.0),
    _ => (o.targetBpm, o.minBpm, o.maxBpm),
  };
  if (bpm == o.targetBpm && lo == o.minBpm && hi == o.maxBpm) return o;
  return o
    ..targetBpm = bpm
    ..minBpm = lo
    ..maxBpm = hi
    ..feel = TempoFeel.auto;
}

/// A style on the Latin chops program, set as the spec's "Latin zaag"
/// preset will be (110 BPM straight slow kicks, Latin chops, the dembow
/// snare, subtle, a last-kick ending), at [randomize].
ZaagOptions latinChopsStyle({Randomize randomize = Randomize.off}) =>
    preset('Zaagahton', randomize: randomize)
      ..setKickTempo(110)
      ..minBpm = 100
      ..maxBpm = 120
      ..kicks = KickKind.slow
      ..pattern = KickPattern.straight
      ..fills = Fills.phrase
      ..perc = Percussion.dembow
      ..sidechain = 0.65
      ..variety = KickVariety.perDrop
      ..variation = Variation.subtle
      ..pauses = Pauses.some
      ..ending = Ending.lastKick
      ..structure = Structure.built;

/// The Rechnung regression song's block scores: 128.04 BPM, G major, 28
/// blocks (one long loud stretch from block 8, the song's own dip at 18-22).
const rechnungBlocks = <double>[
  -45, -45, -45, -45, -45, -45, -45, -45, //
  -25.8, -27.6, -27.2, -29.7, -26.4, -27.1, -26.0, -30.4, -30.7, -31.0, //
  -40, -53, -76, -69, -57, -27.8, -32.1, -27.1, -30.8, -60.9,
];

/// The Rechnung regression song: each bar's barDb and barLowDb are its
/// block's score / 2 (so [blockScores] gives [rechnungBlocks] back).
Analysis rechnungSong() {
  const bpm = 128.04;
  const beat = 60 / bpm;
  final bars = [for (final s in rechnungBlocks) ...List.filled(4, s / 2)];
  final beats = [for (var i = 0; i < bars.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(7, false, 0.6),
    barDb: bars,
    barLowDb: bars,
    duration: beats.last,
  );
}

/// planKicks as runZaagify calls it: the tempo plan, the analysis scaled
/// to it, switch-up parts, the style library and [take].
ZaagPlan planFor(
  Analysis a,
  ZaagOptions o, {
  int take = 0,
  TakeScript? script,
  ZaagEdits? edits,
}) {
  final tp = tempoPlanFor(a.bpm, o);
  final s = a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
  return planKicks(
    s,
    tp.kickRatio,
    o,
    mix: o.switchUp ? switchUpStyles(o, take) : const [],
    edits: edits,
    take: take,
    styleLib: presetLibrary(),
    script: script,
  );
}

/// The plan's structure as text: blocks, builds (kind:bars), openers,
/// stop bars per kick part, breakdowns and teases. [a]: the analysis the
/// plan was made on.
String structurePrint(ZaagPlan p, Analysis a) {
  String t(double x) => x.toStringAsFixed(2);
  String span(Section s) => '${t(s.start)}-${t(s.end)}';
  return [
    'blocks ${p.blockOn.map((x) => x ? '#' : '.').join()}',
    'builds ${[for (var i = 0; i < p.buildKinds.length; i++) '${p.buildKinds[i].name}:${i < p.buildBars.length ? p.buildBars[i] : '?'}'].join(' ')}',
    'openers ${[for (final o in p.openers) '${o.kind.name}@${t(o.start)}-${t(o.end)}'].join(' ')}',
    'stops ${[for (final s in p.kickSections) stopBarsIn(p, a, s).join(',')].join(' | ')}',
    'breakdowns ${p.breakdowns.map(span).join(' ')}',
    'teases ${p.teases.map(span).join(' ')}',
  ].join('\n');
}

/// A temp dir deleted when the test (or, called from setUpAll, the group)
/// ends.
Directory zaagTempDir(String prefix) {
  final d = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (d.existsSync()) d.deleteSync(recursive: true);
  });
  return d;
}

/// The plan as text: every hit and every section, pause, filter and level.
/// Numbers are rounded to whole units of a fixed step, so tiny float noise
/// from a refactor doesn't move a hash.
String planKey(ZaagPlan p) {
  String r(double x, double step) => '${(x / step).round()}';
  String sec(Section s) => '${r(s.start, 1e-4)}-${r(s.end, 1e-4)}';
  final b = StringBuffer();
  for (final h in p.hits) {
    b
      ..write(r(h.t, 1e-4))
      ..write('|${r(h.gain, 0.01)}')
      ..write('|${r(h.maxLen, 0.001)}')
      ..write('|${r(h.duck, 0.01)}')
      ..write('|${h.bank}|${h.step}|${h.rise}')
      ..write('|${r(h.hp, 1)}|${r(h.lp, 1)}')
      ..write('|${r(h.skip, 0.001)}|${h.shift}');
    // The Latin chops program's fades (only where a plan has them, so the
    // keys of every other plan stay as they were).
    if (h.gateFade != kChokeFade) b.write('|f${r(h.gateFade, 1e-4)}');
    // (And so with the phrases around the high long kicks.)
    if (h.low) b.write('|low');
    final hold = h.hold;
    if (hold != null && hold.high != HighTone.none) {
      b.write('|${hold.high.name}${r(hold.at, 0.01)}');
    }
    b.write('\n');
  }
  b.write('pauses');
  for (final s in p.pauses) {
    b.write(' ${sec(s)}:${s.cutKicks}:${s.cutMusic}');
  }
  b.write('\nmutes');
  for (final s in p.muteSpans) {
    b.write(' ${sec(s)}');
  }
  b.write('\ndrops');
  for (final t in p.dropTimes) {
    b.write(' ${r(t, 1e-4)}');
  }
  b.write('\nfilters');
  for (final f in p.filters) {
    b.write(
      ' ${sec(f)}:${f.lowPass}:${r(f.fromHz, 1)}:${r(f.toHz, 1)}:'
      '${r(f.curve, 0.01)}',
    );
  }
  b.write('\nlevels');
  for (final l in p.levels) {
    b.write(' ${sec(l)}:${r(l.fromDb, 0.01)}:${r(l.toDb, 0.01)}');
  }
  b.write('\nsections');
  for (final s in p.kickSections) {
    b.write(' ${sec(s)}');
  }
  b.write('\nbuilds');
  for (final s in p.builds) {
    b.write(' ${sec(s)}');
  }
  b
    ..write('\nblocks ${p.blockOn.map((x) => x ? '#' : '.').join()}')
    ..write('\nend ${p.endTime == null ? '-' : r(p.endTime!, 1e-4)}')
    ..write(' fake ${p.fakeEnd == null ? '-' : r(p.fakeEnd!, 1e-4)}')
    ..write(' banks ${p.banks}');
  // The percussion layer only when there is one (plans without it keep
  // their keys).
  if (p.perc.isNotEmpty) {
    b.write('\nperc');
    for (final h in p.perc) {
      b.write(
        ' ${r(h.t, 1e-4)}|${h.voice.index}|${r(h.gain, 0.01)}|${h.variant}'
        '|${r(h.pitchHz, 0.1)}|${r(h.maxLen, 0.001)}',
      );
    }
  }
  // Newer fields, only when set (older keys stay as they were).
  if (p.throughDrops.isNotEmpty) {
    b.write('\nthrough ${p.throughDrops.map((t) => r(t, 1e-4)).join(' ')}');
  }
  if (p.ownBass.isNotEmpty) {
    b.write('\nownBass ${p.ownBass.map(sec).join(' ')}');
  }
  String span(Section s) =>
      '${r(s.start, 1e-4)}-${s.end.isFinite ? r(s.end, 1e-4) : 'end'}';
  if (p.subSpans.isNotEmpty) {
    b.write('\nsub ${p.subSpans.map(span).join(' ')}');
  }
  if (p.holdSpans.isNotEmpty) {
    b.write('\nhold ${p.holdSpans.map(span).join(' ')}');
  }
  return b.toString();
}

/// The percussion layer's invariants: sorted and finite; never within
/// 20 ms of a kick; nothing in a silent gap (a pause that cuts the music, a
/// breath) or after the end; in the kick parts, or a snare-only lead-in of
/// at most [maxLeadBars] bars (the intro, a break tease) that stays out of
/// the bar right before the drop's lead-in. Returns how many hits it
/// checked.
int expectPercSane(ZaagPlan p, String why, {int maxLeadBars = 8}) {
  final hits = p.perc;
  for (var i = 0; i < hits.length; i++) {
    final h = hits[i];
    final at = '$why: ${h.voice.name} at ${h.t.toStringAsFixed(3)}';
    expect(
      h.t.isFinite && h.gain.isFinite && h.maxLen.isFinite,
      isTrue,
      reason: at,
    );
    expect(h.gain, greaterThan(0), reason: at);
    expect(h.maxLen, inInclusiveRange(0, 0.25), reason: at);
    if (i > 0) expect(h.t, greaterThanOrEqualTo(hits[i - 1].t), reason: at);
    for (final k in p.hits) {
      expect((k.t - h.t).abs(), greaterThanOrEqualTo(0.02), reason: at);
    }
    for (final s in p.pauses) {
      if (!s.cutMusic) continue;
      expect(
        h.t >= s.start - 0.002 && h.t < s.end - 0.002,
        isFalse,
        reason: '$at in a silent gap',
      );
    }
    for (final m in p.muteSpans) {
      expect(h.t >= m.start && h.t < m.end, isFalse, reason: '$at in a breath');
    }
    if (p.endTime != null) expect(h.t, lessThan(p.endTime!), reason: at);
    final inPart = p.kickSections.any((s) => h.t >= s.start && h.t < s.end);
    if (inPart) continue;
    // A lead-in: snares only, before a drop, out of the bar right before
    // the drop's own lead-in (its build, silent gap or pickups), at most
    // [maxLeadBars] bars ahead of that.
    expect(h.voice, PercVoice.snare, reason: '$at outside the kick parts');
    final next = p.kickSections
        .where((s) => s.start > h.t)
        .map((s) => s.start)
        .fold(double.infinity, math.min);
    expect(next.isFinite, isTrue, reason: '$at after the last kick part');
    // The silent bar: the one before the lead-in, or with a lead-in of a
    // bar or less the drop's last.
    final lead = _leadIn(p, next);
    final silent = (next - lead <= p.barSec + 1e-3 ? next : lead) - p.barSec;
    expect(
      h.t,
      lessThan(silent + 1e-3),
      reason: '$at in the silent bar before ${lead.toStringAsFixed(3)}',
    );
    expect(lead - h.t, lessThan(p.barSec * (maxLeadBars + 1)), reason: at);
  }
  return hits.length;
}

/// Where the lead-in into the kick part starting at [start] begins: its
/// build or sweep, a silent gap before it, or the first kick after the
/// part before it that is not a tease ([start] when there is none).
double _leadIn(ZaagPlan p, double start) {
  final prevEnd = p.kickSections
      .where((s) => s.end <= start + 1e-3 && s.start < start - 1e-3)
      .map((s) => s.end)
      .fold(0.0, math.max);
  var lead = start;
  for (final b in [...p.builds, ...p.sweeps]) {
    if ((b.end - start).abs() < 0.05 && b.start > prevEnd) {
      lead = math.min(lead, b.start);
    }
  }
  for (final s in p.pauses) {
    if (s.cutMusic && s.start > prevEnd && s.end <= start + 1e-3) {
      lead = math.min(lead, s.start);
    }
  }
  for (final k in p.hits) {
    if (k.t > prevEnd + 1e-3 &&
        k.t < lead &&
        !p.teases.any((s) => k.t >= s.start - 1e-3 && k.t < s.end)) {
      lead = k.t;
    }
  }
  return lead;
}

/// FNV-1a, 64 bit, over the UTF-16 code units, as 16 hex digits.
String fnv64(String s) {
  const prime = 0x100000001b3;
  var h = -3750763034362895579; // 0xcbf29ce484222325
  for (final c in s.codeUnits) {
    h ^= c;
    h *= prime;
  }
  // Dart ints are signed: print the two 32-bit halves.
  String hex(int x) => x.toRadixString(16).padLeft(8, '0');
  return hex(h >>> 32) + hex(h & 0xffffffff);
}

/// The loose-bass test's passing notes: rises (semitones mod 12) a fill
/// over an unclear bass must not play.
const passingRises = {1, 2, 6, 8, 9, 10, 11};

/// The loose-bass test's per-plan reading: the rises (mod 12) of the hits
/// outside the build-ups (dives and build rolls walk through the key on
/// purpose).
List<int> risesOutsideBuilds(ZaagPlan plan) => [
  for (final h in plan.hits)
    if (!plan.builds.any((b) => h.t >= b.start && h.t < b.end))
      (h.rise % 12 + 12) % 12,
];

/// A copy of [o].
ZaagOptions copyOf(ZaagOptions o) => ZaagOptions.fromJson(o.toJson());

/// A song with a steady beat at [bpm], bars as loud as [barDb].
Analysis steadySong(
  double bpm,
  List<double> barDb, {
  SongKey key = const SongKey(4, true, 0.8),
  List<int> barRoots = const [],
}) {
  final beat = 60 / bpm;
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: key,
    barDb: barDb,
    barRoots: barRoots,
    duration: beats.last,
  );
}

bool inBuild(ZaagPlan p, double t) =>
    p.builds.any((b) => t >= b.start - 1e-6 && t < b.end);

/// The terror test's key check: every note outside the falling build
/// rolls sits in the song's key (a borrowed chord keeps its own root,
/// fourth and fifth), never under D1.
void expectInKey(ZaagPlan plan, Analysis a, String why) {
  final root = a.key.root;
  final scale = a.key.minor
      ? const [0, 2, 3, 5, 7, 8, 10]
      : const [0, 2, 4, 5, 7, 9, 11];
  for (final h in plan.hits) {
    // The speeding-up roll builds climb in semitones on purpose.
    if (inBuild(plan, h.t) && h.rise < 0) continue;
    final at =
        '$why at ${h.t.toStringAsFixed(3)}: step ${h.step} '
        'rise ${h.rise}';
    var tail = ((root + h.step) % 12 + 12) % 12;
    if (tail < 2) tail += 12;
    expect(tail + h.rise, greaterThanOrEqualTo(2), reason: at);
    final r = (h.rise % 12 + 12) % 12;
    final pc = ((h.step + h.rise) % 12 + 12) % 12;
    if (!scale.contains((h.step % 12 + 12) % 12)) {
      expect([0, 5, 7].contains(r) || scale.contains(pc), isTrue, reason: at);
      continue;
    }
    expect(scale.contains(pc), isTrue, reason: at);
  }
}

/// The chord of bar [bar] in semitones from the song's root.
int barChord(Analysis a, int bar) {
  if (a.barRoots.isEmpty) return 0;
  final r = a.barRoots[bar.clamp(0, a.barRoots.length - 1)];
  return ((r - a.key.root + 6) % 12 + 12) % 12 - 6;
}

/// The build-chord test: a build kick never plays a semitone, tritone or
/// major 7th against the bar it sounds in (the last kick beat before the
/// drop leads into the drop's note). Returns how many kicks it checked.
int expectNoRub(ZaagPlan plan, Analysis a, String why) {
  var checked = 0;
  for (final b in plan.builds) {
    for (final h in plan.hits) {
      if (h.t < b.start || h.t >= b.end - plan.kickBeat - 1e-6) continue;
      // A hit on a downbeat belongs to that bar (float noise aside).
      final bar = ((h.t - a.beats.first) / a.beatSec / 4 + 1e-6).floor();
      final d = ((h.step - barChord(a, bar)) % 12 + 12) % 12;
      expect(
        [1, 6, 11].contains(d),
        isFalse,
        reason: '$why at ${h.t.toStringAsFixed(3)}: step ${h.step}',
      );
      checked++;
    }
  }
  return checked;
}

/// Whether [t] is on the grid of [div] kick beats from [from] (beats of
/// [kb] seconds).
bool onKickGrid(double t, double from, double kb, {int div = 4}) {
  final x = (t - from) / (kb / div);
  return (x - x.round()).abs() * kb / div < 1e-6;
}
