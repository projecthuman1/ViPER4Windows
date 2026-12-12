// Zaagifies real songs and measures the result. Runs only when ZAAG_SONGS
// (paths separated by |), ZAAG_KICKS (a kick folder) and ZAAG_OUT (an output
// folder) are set, e.g. from a shell:
//   ZAAG_SONGS="a.mp3|b.ogg" ZAAG_KICKS="D:\sound" ZAAG_OUT="C:\tmp" flutter test test/zaag_real_test.dart
// Optional: ZAAG_MODE = drops | auto | whole, ZAAG_FEEL = auto | full | half | keep.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';

/// Low (kick drum) and high (hi-hat) band onset strength, 64-sample hop,
/// timed like the analysis.
(Float64List, Float64List) _bandOnsets(Float32List x) {
  const win = 1024, hop = 64;
  final fft = Fft(win);
  final re = Float64List(win), im = Float64List(win);
  final n = math.max(0, (x.length - win) ~/ hop);
  final lo = Float64List(n), hi = Float64List(n);
  final pl = Float64List(8), ph = Float64List(512);
  for (var f = 0; f < n; f++) {
    for (var i = 0; i < win; i++) {
      re[i] = x[f * hop + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / win));
      im[i] = 0;
    }
    fft.run(re, im);
    var l = 0.0, h = 0.0;
    for (var b = 1; b < 512; b++) {
      final m = math.log(1 + 100 * math.sqrt(re[b] * re[b] + im[b] * im[b]));
      if (b < 8) {
        l += math.max(0, m - pl[b]);
        pl[b] = m;
      }
      if (b > 232) {
        h += math.max(0, m - ph[b]);
        ph[b] = m;
      }
    }
    lo[f] = l;
    hi[f] = h;
  }
  return (lo, hi);
}

/// Folds [on] around the kicks: 48 bins from half a kick gap before each
/// kick to half a gap after. Returns the bins and the peak offset in ms.
(Float64List, double) _fold(Float64List on, List<double> kicks) {
  const bins = 48;
  final out = Float64List(bins);
  final gapMs = <double>[];
  for (var f = 0; f < on.length; f++) {
    final t = (f * 64 + 512 + 220) / 22050;
    var lo = 0, hi = kicks.length - 1;
    if (hi < 1 || t < kicks.first || t > kicks.last) continue;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (kicks[mid] <= t) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final gap = kicks[hi] - kicks[lo];
    if (gap <= 0 || gap > 0.5) continue; // skip breaks between sections
    var ph = (t - kicks[lo]) / gap;
    if (ph >= 0.5) ph -= 1;
    out[((ph + 0.5) * bins).floor().clamp(0, bins - 1)] += on[f];
    gapMs.add(gap * 1000);
  }
  var pk = 0;
  for (var b = 0; b < bins; b++) {
    if (out[b] > out[pk]) pk = b;
  }
  final gap = gapMs.isEmpty
      ? 0.0
      : gapMs.reduce((a, b) => a + b) / gapMs.length;
  return (out, ((pk + 0.5) / bins - 0.5) * gap);
}

String _bar(Float64List v) {
  final mx = v.reduce(math.max);
  if (mx <= 0) return '';
  return [for (final e in v) ' ▁▂▃▄▅▆▇█'[(8 * e / mx).round()]].join();
}

void main() {
  final songs = Platform.environment['ZAAG_SONGS'];
  final kickDir = Platform.environment['ZAAG_KICKS'];
  final outDir = Platform.environment['ZAAG_OUT'];
  final skip = songs == null || kickDir == null || outDir == null;

  test(
    'zaagify real songs',
    () async {
      final kicks = <ZaagKick>[];
      for (final f in Directory(kickDir!).listSync(recursive: true)) {
        final name = f.uri.pathSegments.last;
        if (f is File && name.toLowerCase().endsWith('.wav')) {
          final base = Uri.decodeComponent(name).replaceAll('.wav', '');
          final k = ZaagKick(f.path, base, keyFromName(base));
          if (k.looksLikeKick) kicks.add(k);
        }
      }
      final mode = Platform.environment['ZAAG_MODE'] ?? 'auto';
      final feel = Platform.environment['ZAAG_FEEL'] ?? 'auto';
      for (final song in songs!.split('|')) {
        final name = song.split(RegExp(r'[\\/]')).last;
        // Optional: ZAAG_TAKE (the take, as "Generate again" counts them)
        // and ZAAG_RANDOMIZE (a Randomize name), both in the file name.
        final take = int.tryParse(Platform.environment['ZAAG_TAKE'] ?? '') ?? 0;
        final rnd = Platform.environment['ZAAG_RANDOMIZE'];
        final out =
            '$outDir\\${name.replaceAll(RegExp(r'\.[^.]+$'), '')} (${Platform.environment['ZAAG_PRESET'] ?? '$mode, $feel'}${Platform.environment['ZAAG_GROOVE'] == null ? '' : ', ${Platform.environment['ZAAG_GROOVE']}'}${Platform.environment['ZAAG_RATIO'] == null ? '' : ', ${Platform.environment['ZAAG_RATIO']}'}${rnd == null ? '' : ', $rnd'}${take == 0 ? '' : ', take $take'}).mp3';
        final o = ZaagOptions(
          amount: KickAmount.values.firstWhere((a) => a.name == mode),
          feel: TempoFeel.values.firstWhere((f) => f.name == feel),
        );
        final preset = Platform.environment['ZAAG_PRESET'];
        if (preset != null) {
          zaagPresets.firstWhere((p) => p.name == preset).apply(o);
        }
        final vocals = Platform.environment['ZAAG_VOCALS'];
        if (vocals != null) o.vocalDb = double.parse(vocals);
        // Optional: ZAAG_GROOVE (a Groove name), ZAAG_RATIO (a TempoRatio
        // name), applied after the preset.
        final groove = Platform.environment['ZAAG_GROOVE'];
        if (groove != null) {
          o.groove = Groove.values.firstWhere((g) => g.name == groove);
        }
        final ratio = Platform.environment['ZAAG_RATIO'];
        if (ratio != null) {
          o.ratio = TempoRatio.values.firstWhere((t) => t.name == ratio);
        }
        if (rnd != null) {
          o.randomize = Randomize.values.firstWhere((x) => x.name == rnd);
        }
        if (Platform.environment['ZAAG_PLAIN'] == '1') {
          o
            ..variety = KickVariety.one
            ..fills = Fills.off
            ..followChords = false;
        }
        final r = await runZaagify(
          ffmpeg: _ffmpeg,
          input: song,
          output: out,
          kicks: kicks,
          o: o,
          mix: [
            for (final name in (Platform.environment['ZAAG_MIX'] ?? '').split(
              ',',
            ))
              if (name.isNotEmpty) _styleOptions(name),
          ],
          adaptiveMix: Platform.environment['ZAAG_ADAPT'] != '0',
          take: take,
        );
        // ignore: avoid_print
        print(r.notes.map((n) => '  note: $n').join('\n'));
        // Optional: ZAAG_DUMP=1 writes the plan next to the edit
        // ("<edit>.plan.json": kicks, parts, Latin bars, percussion, bar
        // lines and pauses) for measuring the result.
        if (Platform.environment['ZAAG_DUMP'] == '1') _dumpPlan(r, out);

        // The song's own hits around each kick (from the stretched original,
        // without our kicks): a sharp peak at 0 ms = kicks on the beat.
        // (Decoded as the render does: decodeSong, at 44.1 kHz stereo,
        // here averaged down to 22.05 kHz mono.)
        final song44 = await decodeSong(
          _ffmpeg,
          song,
          speed: r.speed,
          semitones: r.songSemitones,
        );
        final orig = Float32List(song44.length ~/ 4);
        for (var i = 0; i < orig.length; i++) {
          orig[i] =
              (song44[4 * i] +
                  song44[4 * i + 1] +
                  song44[4 * i + 2] +
                  song44[4 * i + 3]) /
              4;
        }
        final (lo, hi) = _bandOnsets(orig);
        final (fl, lowPeak) = _fold(lo, r.kickTimes);
        final (fh, _) = _fold(hi, r.kickTimes);

        final lr = await Process.run(_ffmpeg, [
          '-hide_banner',
          '-nostats',
          '-i',
          out,
          '-af',
          'ebur128=peak=true',
          '-f',
          'null',
          '-',
        ]);
        final txt = lr.stderr.toString();
        final lufs = RegExp(
          r'I:\s+(-?[\d.]+) LUFS',
        ).allMatches(txt).last.group(1);
        final tp = RegExp(
          r'Peak:\s+(-?[\d.]+) dBFS',
        ).allMatches(txt).last.group(1);

        final s = r.stats;
        String f(double v, [int d = 2]) => v.toStringAsFixed(d);
        // The balance as heard (see RenderStats) and what the adaptive mix
        // rules did; ZAAG_ADAPT=0 renders without them.
        final balance =
            '  mix: master ${f(s.masterGainDb, 3)} dB (trim '
            '${f(s.masterTrimDb)}), kick track ${f(s.kickTrackDb)} dB, '
            '${s.hits} hits measured\n'
            '  hit vs music K ${f(s.kickHitVsMusicK)} dB (raw ${f(s.rawHitK)}, '
            'corr ${f(s.kickCorrDb)}), on-hit voice ${f(s.onHitVoiceDb)} dB '
            '(raw ${f(s.rawVoiceDb)}, carve ${f(s.carveDb)}), on-hit bass '
            '${f(s.onHitBassDb)} dB\n'
            '  HP ${s.hpHz.toStringAsFixed(0)} Hz (residue '
            '${f(s.bassResidueDb)} dB, at 150 Hz ${f(s.rawResidueDb)}; body '
            '${f(s.bodyLossDb)} dB), '
            'limiter on hits ${f(s.limOnHitDb)} dB, punch ${f(s.punchDb)} dB, '
            'rest gap ${f(s.restGapLu)} LU (raw ${f(s.rawRestGapLu)}, corr '
            '${f(s.restCorrDb)}), voice vs kick ${f(s.vocalVsKickDb)} dB';
        // ignore: avoid_print
        print(
          '$name\n'
          '  song ${r.songBpm.toStringAsFixed(2)} BPM, key ${r.key}, '
          '${r.steadyTempo ? 'steady' : 'drifting'} tempo -> kicks '
          '${r.kickBpm.toStringAsFixed(1)} BPM (speed ${r.speed.toStringAsFixed(3)}, '
          'atempo ${r.atempo.toStringAsFixed(3)}, ${r.songSemitones.toStringAsFixed(1)} st, '
          '${r.ratioLabel}, stretch fix ${r.alignShiftMs.toStringAsFixed(0)} ms)\n'
          '  kick "${r.kickName}" ${r.kickSemitones >= 0 ? '+' : ''}'
          '${r.kickSemitones.toStringAsFixed(1)} st, ${r.kickTimes.length} kicks, '
          '${r.sections} kick sections, ${r.drops} drops, kicks: ${r.kickName}, '
          '${r.kickNotes} notes, voice vs kick ${r.stats.vocalVsKickDb.toStringAsFixed(1)} dB\n'
          '  song hits around the kicks (kick at centre), low peak at '
          '${lowPeak.toStringAsFixed(0)} ms:\n'
          '    low  |${_bar(fl)}|\n'
          '    high |${_bar(fh)}|\n'
          '  music ${r.stats.musicGainDb.toStringAsFixed(1)} dB, master '
          '${r.stats.masterGainDb.toStringAsFixed(1)} dB, limiter max '
          '${r.stats.maxReductionDb.toStringAsFixed(1)} dB\n'
          '  output $lufs LUFS, true peak $tp dBFS, '
          '${r.seconds.toStringAsFixed(1)} s to make\n'
          '$balance',
        );
        expect(File(out).existsSync(), isTrue);
        expect(double.parse(tp!), lessThan(0.0));
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}

/// The plan of [r] again (as the editor makes it), as JSON at
/// "[out].plan.json".
void _dumpPlan(ZaagResult r, String out) {
  final a = Analysis.fromJson(r.analysis!);
  final plan = planKicks(
    a,
    r.kickRatio,
    ZaagOptions.fromJson(r.options!),
    banks: r.banks,
    mix: [for (final m in r.mix) ZaagOptions.fromJson(m)],
    otherBanks: {
      for (final e in r.otherBanks.entries)
        KickKind.values.byName(e.key): e.value,
    },
    take: r.take,
    styleLib: presetLibrary(),
  );
  List<double> sec(Section s) => [s.start, s.end];
  File('$out.plan.json').writeAsStringSync(
    jsonEncode({
      'barSec': plan.barSec,
      'bars': [for (var b = 0; b < a.bars; b++) a.barStart(b)],
      'hits': [
        for (final h in plan.hits)
          [h.t, h.gain, h.gate, h.maxLen, h.skip, h.duck],
      ],
      'sections': [for (final s in plan.kickSections) sec(s)],
      'latinBars': [
        for (final b in plan.latinBars) [b.start, b.end, b.kind.name],
      ],
      'perc': [
        for (final p in plan.perc) [p.t, p.voice.name, p.gain],
      ],
      'pauses': [
        for (final p in plan.pauses) [p.start, p.end, p.cutMusic],
      ],
      'kickFree': [for (final s in plan.kickFree) sec(s)],
      'breakdowns': [for (final s in plan.breakdowns) sec(s)],
      'endTime': plan.endTime,
    }),
  );
}

ZaagOptions _styleOptions(String preset) {
  final o = ZaagOptions();
  zaagPresets.firstWhere((p) => p.name == preset).apply(o);
  return o;
}
