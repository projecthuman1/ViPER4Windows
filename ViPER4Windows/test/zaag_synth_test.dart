// The Synth sound setting (zaag_synth.dart): Classic is the sound the remix
// parts always had, sample for sample; Richer and Deep stay in tune with
// no slides, keep the low end mono, stay mono-safe, play at Classic's
// level, drive cleanly and render the same twice.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _sr = 44100;

/// A test phrase for one part (and sound): five notes of different
/// lengths, one in a half-open build.
List<RemixHit> _phrase(RemixKind k, RemixSound s) => [
  RemixHit(0.10, 0.25, k, midi: 57, sound: s),
  RemixHit(0.45, 0.50, k, midi: 60, sound: s, tone: 0.3),
  RemixHit(1.05, 1.00, k, midi: 64, sound: s),
  RemixHit(2.20, 0.12, k, midi: 69, sound: s, gain: 0.7),
  RemixHit(2.50, 0.40, k, midi: 76, sound: s),
];

String _fp(Float32List x) {
  var h = 0xcbf29ce484222325;
  final b = Uint32List.view(x.buffer, x.offsetInBytes, x.length);
  for (final v in b) {
    h = ((h ^ v) * 0x100000001b3) & 0xffffffffffffffff;
  }
  return h.toUnsigned(64).toRadixString(16);
}

Float32List _classic(RemixKind k, RemixSound s, {bool clean = false}) =>
    buildRemixTrack(
      RemixParts(_phrase(k, s), const [], 0.1, 7),
      4 * _sr,
      _sr,
      clean: clean,
      drops: const [1.0],
      beat: 0.4,
    );

/// What each part and sound sounded like before the setting existed.
const _before = <String, String>{
  'lead': '232d081474f1e51a',
  'lead clean': '-2ff7e17ac6f2976d',
  'arp': '-6c5b8ee50ce0daf9',
  'arp clean': '-6c5b8ee50ce0daf9',
  'stab': '-6b1bd1c153f5a7c1',
  'stab clean': '-6b1bd1c153f5a7c1',
  'dembow': '-1a62bd5bac7f9769',
  'dembow clean': '-1a62bd5bac7f9769',
  'pad': '4eadcb61c1c8c2d8',
  'pad clean': '2c65d286fddcc8c0',
  'bass': '-3f8f2f69a12ab1e3',
  'bass clean': '-3f8f2f69a12ab1e3',
  'lead marimba': '1244944f755bc0e3',
  'lead steel': '-796f41b7f9ba5c8d',
  'lead pluck': '79458d1ae97d5863',
  'lead bell': '5e33e6512fb9d195',
  'lead supersaw': '-3037d6178a7a4af0',
  'lead square': '-4969880bbf378b61',
  'lead screech': '-717208fdefb23b01',
  'lead stab': '4b144aa67ff90bc5',
  'lead organ': '1a814a894bec01f7',
  'lead brass': '4961e1ef68f1c2ad',
  'lead soft': '-7e255f8c1cce296e',
  'lead kalimba': '-657f94b1377088bd',
  'lead vibraphone': '-2c37bc786babf909',
  'lead xylophone': '-59fc811d9bd063fb',
  'lead glockenspiel': '-241474f260b13337',
  'lead logDrum': '10a682feb5d09c1d',
  'lead balafon': '-525aeb85b54dab87',
  'lead musicBox': '-5dbe444ed57cfedd',
  'lead tongueDrum': '42af8e357e22bb15',
  'lead celesta': '-33aa2b8d32dfbd91',
  'lead softPluck': '19c80c3eb2068323',
  'lead brightPluck': '-1972dbd2176245c7',
  'lead squarePluck': '3638a02cfc9846d7',
  'lead pulsePluck': '6e620e646b940329',
  'lead widePluck': '993e03a5a59fe9d',
  'lead trancePluck': '-53838c3970282b9d',
  'lead deepPluck': '588d906120d8deb5',
  'lead nylon': '-4cffbf7652defa1f',
  'lead harp': '-660cabd3bee68f3',
  'lead koto': '2298f7222e4b59c9',
  'lead banjo': '-cd8e27d2c58e7f7',
  'lead guitar': '6e923187dca3b039',
  'lead clav': '10802e7f38b270f',
  'lead pizzicato': '-2b3d221d7a285bd4',
  'lead resoPluck': '72019cc8df59afe3',
  'lead fmBell': '-31d801a0b2dbbdd3',
  'lead glass': '33ddcdb405212bf9',
  'lead tubular': '1004c7a72105aecc',
  'lead chime': '-2c325c18f15de682',
  'lead crystal': '-750a2984883d7200',
  'lead churchBell': '-5a06ade4a037cd80',
  'lead gamelan': '47586daadf5eb3c9',
  'lead softBell': '763428a4733561f3',
  'lead electricPiano': '1de5ce52fb301ce9',
  'lead brightPiano': '205d09baeb3b14d3',
  'lead softPiano': '4eabd6d625fc2c4b',
  'lead housePiano': '-64ce2b59bb510cbd',
  'lead toyPiano': '1c70e37fd0c40a87',
  'lead harpsichord': '-16a84b01625c30e7',
  'lead fmKeys': '-704a0bcbf53ad163',
  'lead dreamKeys': '18b709fcb495d321',
  'lead sawLead': '1ab31368591a184f',
  'lead duoSaw': '22160dfa66516517',
  'lead trioSaw': '44bfa972da65dcf7',
  'lead wideSaw': '-4ef6f6c85dca07a3',
  'lead hyperSaw': '-4e04ad41c99129fb',
  'lead octaveLead': '-10c5e735b3bf787b',
  'lead pulseLead': '-6d65c676f03617a7',
  'lead triangleLead': '-3bcc35aba65b8ad9',
  'lead sineLead': '-5e6a50dfbdff036b',
  'lead tranceLead': '4ac31e01e1f492d9',
  'lead dreamLead': '-95e605d819d46e1',
  'lead softSaw': '192c31d1f7aed5c7',
  'lead acidLead': '-797e1a85211773bb',
  'lead resoLead': '206798669313e947',
  'lead whistle': '-bd16ee090dc796',
  'lead flute': '-412b31b994c5bb6b',
  'lead ocarina': '-5804544ee06e440f',
  'lead fmLead': '541b06c08837a431',
  'lead subLead': '1a4030a952883b5b',
  'lead hardSaw': '158ad6287f3a3a0b',
  'lead rawLead': '-78b516563e2d67b3',
  'lead scream': '-351d82b290a77fcb',
  'lead buzz': '4ad2ecdad30664b7',
  'lead gritLead': '7a18726cd2e1fd71',
  'lead hardcoreLead': '-2bcce3a08bb51016',
  'lead nasal': '-348d04b458c063fb',
  'lead metal': '4854473ffe8ab285',
  'lead fuzzOrgan': '-3fd4d40dba4d2c19',
  'lead rawPulse': '-113c5bf36cce2e4b',
  'lead hardSquare': '-5abd907990590487',
  'lead sawStab': '1c713aeacde204ab',
  'lead tranceStab': '6e04c04cf163db42',
  'lead wideStab': '-d08480144628863',
  'lead squareStab': '69ca2563d2af1331',
  'lead hardStab': '-23e3e8811983aaf9',
  'lead donk': '-501635e99096c721',
  'lead hardDonk': '13e99b3d0c8eab8f',
  'lead organStab': '-677299605c969aef',
  'lead brassStab': '-466da25006cdaeb9',
  'lead pianoStab': '-3c0fb675d4c9f86f',
  'lead softOrgan': '598faf62dcab153',
  'lead fullOrgan': '-3de3c1ecf11e1951',
  'lead rockOrgan': '-1f8fb1f60f46476f',
  'lead churchOrgan': '-5080f3b42005ff0d',
  'lead percOrgan': '4b51d0a90a4b0b09',
  'lead houseOrgan': '31c3bb33ff61279d',
  'lead reedOrgan': '-1b8fa922ee255319',
  'lead softBrass': '-4ddd2c16d994ce93',
  'lead trumpet': '4c1c510168798867',
  'lead trombone': '6b49a93220d50c73',
  'lead synthBrass': '7a12d1ac871572df',
  'lead fanfare': '65d77b6cf119761f',
  'lead horn': '7b4ea4d116122c39',
  'lead warmPad': '6e706f71e349f818',
  'lead strings': '60c797774fb9f6cc',
  'lead slowStrings': '-46d969d235637904',
  'lead vox': '3625f2f98aad48ff',
  'lead hollow': '-1b11c189fb1e52a3',
  'lead air': 'edda9fa3d544523',
  'lead glassPad': '5b9281981947cb18',
  'lead panFlute': '-39547a3f0e49c5a',
  'lead chipSquare': '556f2822d90830b9',
  'lead chipPulse': '-4b6d9f5fed0407cd',
  'lead chipTriangle': '4ec5fbedbaaf22b3',
  'lead chipPluck': '5ec9c49b6c60064d',
  'lead chipBell': '-418e58eea64a05f9',
  'lead chipArp': '3360c144fb536251',
};

/// A phrase where [k] plays: its pitches, its note lengths, chords for the
/// parts that play chords.
List<RemixHit> _partPhrase(RemixKind k, RemixSound s) {
  final (lo, chord, len) = switch (k) {
    RemixKind.bass => (52, false, 0.2),
    RemixKind.pad => (48, true, 1.6),
    RemixKind.stab => (57, true, 0.2),
    RemixKind.arp => (60, false, 0.1),
    _ => (64, false, 0.2),
  };
  final hits = <RemixHit>[];
  const prog = [0, 5, -4, 3];
  for (var b = 0; b < 4; b++) {
    final root = lo + prog[b];
    if (chord) {
      final step = k == RemixKind.pad ? 1.6 : 0.4;
      for (var t = 0.0; t < 1.6 - 1e-9; t += step) {
        for (final iv in const [0, 4, 7]) {
          hits.add(
            RemixHit(0.05 + b * 1.6 + t, len, k, midi: root + iv, sound: s),
          );
        }
      }
    } else {
      for (var i = 0; i < 1.6 / (2 * len); i++) {
        hits.add(
          RemixHit(
            0.05 + b * 1.6 + i * 2 * len,
            len,
            k,
            midi: root + const [0, 4, 7, 12][i % 4],
            sound: s,
          ),
        );
      }
    }
  }
  return hits;
}

Float32List _track(
  RemixKind k,
  RemixSound s,
  SynthTone t,
  String style, {
  int seed = 3,
}) => buildRemixTrack(
  RemixParts(_partPhrase(k, s), const [], 0.1, 0),
  8 * _sr,
  _sr,
  synth: t,
  style: style,
  seed: seed,
  beat: 0.4,
);

/// The style's own parts, one style each.
const _parts = <(RemixKind, String)>[
  (RemixKind.lead, 'Euphoric hardstyle'),
  (RemixKind.lead, 'Zaagphoric'),
  (RemixKind.pad, 'Euphoric hardstyle'),
  (RemixKind.pad, 'Downtempo'),
  (RemixKind.arp, 'Hardstyle'),
  (RemixKind.bass, 'Hardstyle'),
  (RemixKind.bass, 'Hardtekk'),
  (RemixKind.stab, 'Frenchcore'),
  (RemixKind.stab, 'Oldschool hardcore'),
  (RemixKind.stab, 'Happy hardcore'),
  (RemixKind.dembow, 'Zaagahton'),
];

double _midDb(Float32List x) {
  var e = 0.0;
  for (var i = 0; i + 1 < x.length; i += 2) {
    final m = 0.5 * (x[i] + x[i + 1]);
    e += m * m;
  }
  return 10 * math.log(e / (x.length / 2) + 1e-20) / math.ln10;
}

/// The Mid or the Side of [x] under 200 Hz (8th-order low-pass), its
/// level in dB.
double _under200Db(Float32List x, {required bool mid}) {
  final n = x.length ~/ 2;
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    y[i] = 0.5 * (x[2 * i] + (mid ? 1 : -1) * x[2 * i + 1]);
  }
  final w = 2 * math.pi * 200 / _sr, c = math.cos(w);
  final al = math.sin(w) / (2 * 0.707), a0 = 1 + al;
  final b0 = (1 - c) / 2 / a0, b1 = (1 - c) / a0;
  final a1 = -2 * c / a0, a2 = (1 - al) / a0;
  for (var p = 0; p < 4; p++) {
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
    for (var i = 0; i < n; i++) {
      final v = b0 * y[i] + b1 * x1 + b0 * x2 - a1 * y1 - a2 * y2;
      x2 = x1;
      x1 = y[i];
      y2 = y1;
      y1 = v;
      y[i] = v;
    }
  }
  var e = 0.0;
  for (final v in y) {
    e += v * v;
  }
  return 10 * math.log(e / n + 1e-30) / math.ln10;
}

/// The pitch (Hz) of [x] over [a, a + w) near [f0]: autocorrelation, its
/// peak refined on a parabola.
double _pitch(Float32List x, int a, int w, double f0) {
  final lo = (_sr / (f0 * 1.25)).floor(), hi = (_sr / (f0 / 1.25)).ceil();
  final cs = Float64List(hi + 2);
  for (var lag = lo - 1; lag <= hi + 1; lag++) {
    var s = 0.0, e1 = 0.0, e2 = 0.0;
    for (var i = a; i < a + w; i++) {
      s += x[i] * x[i + lag];
      e1 += x[i] * x[i];
      e2 += x[i + lag] * x[i + lag];
    }
    cs[lag] = s / math.sqrt(e1 * e2 + 1e-30);
  }
  var bl = lo;
  for (var lag = lo; lag <= hi; lag++) {
    if (cs[lag] > cs[bl]) bl = lag;
  }
  final y0 = cs[bl - 1], y1 = cs[bl], y2 = cs[bl + 1];
  return _sr / (bl + 0.5 * (y0 - y2) / (y0 - 2 * y1 + y2));
}

/// The pitch of a [len] s note of [m] (mono) on [f0] in 46 ms windows from
/// 20 ms on, while it is within 30 dB of its peak: cents off [f0].
List<double> _cents(Float32List m, double f0, double len) {
  var pk = 0.0;
  for (final v in m) {
    pk = math.max(pk, v.abs());
  }
  final out = <double>[];
  final end = math.min(m.length, (len * _sr).round());
  for (var a = (0.02 * _sr).round(); a + 2048 + 600 < end; a += 512) {
    var p = 0.0;
    for (var i = a; i < a + 2048; i++) {
      p = math.max(p, m[i].abs());
    }
    if (p < 0.03 * pk) break;
    out.add(1200 * math.log(_pitch(m, a, 2048, f0) / f0) / math.ln2);
  }
  return out;
}

void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * math.pi / len, wr = math.cos(ang), wi = math.sin(ang);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var j = 0; j < len ~/ 2; j++) {
        final k = i + j + len ~/ 2;
        final vr = re[k] * cr - im[k] * ci, vi = re[k] * ci + im[k] * cr;
        re[k] = re[i + j] - vr;
        im[k] = im[i + j] - vi;
        re[i + j] += vr;
        im[i + j] += vi;
        final t = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = t;
      }
    }
  }
}

void main() {
  test('Classic sounds as it did before the setting, sample for sample', () {
    final now = <String, String>{};
    for (final k in RemixKind.values.where((k) => k.synth)) {
      now[k.name] = _fp(_classic(k, RemixSound.auto));
      now['${k.name} clean'] = _fp(_classic(k, RemixSound.auto, clean: true));
    }
    // (The big leads came later: they have no before.)
    for (final s in RemixSound.values.skip(1).where((s) => !s.big)) {
      now['lead ${s.name}'] = _fp(_classic(RemixKind.lead, s));
    }
    expect(now, _before);
  });

  test('the setting: Classic by default and in old saves', () {
    expect(ZaagOptions().synthTone, SynthTone.classic);
    expect(ZaagOptions().toJson().containsKey('synthTone'), isFalse);
    expect(ZaagOptions.fromJson(const {}).synthTone, SynthTone.classic);
    final o = ZaagOptions()..synthTone = SynthTone.deep;
    expect(ZaagOptions.fromJson(o.toJson()).synthTone, SynthTone.deep);
    expect(SynthTone.named('nonsense'), SynthTone.classic);
  });

  test('Richer and Deep notes stay on their pitch: no slides', () {
    final notes = <(RemixKind, RemixSound, String, double, double)>[
      (RemixKind.lead, RemixSound.auto, 'Euphoric hardstyle', 440, 5),
      (RemixKind.pad, RemixSound.auto, 'Euphoric hardstyle', 220, 5),
      (RemixKind.bass, RemixSound.auto, 'Hardstyle', 196, 5),
      (RemixKind.bass, RemixSound.auto, 'Hardstyle', 165, 5),
      (RemixKind.bass, RemixSound.auto, 'Hardtekk', 196, 5),
      (RemixKind.stab, RemixSound.auto, 'Frenchcore', 262, 5),
      (RemixKind.stab, RemixSound.auto, 'Happy hardcore', 262, 5),
      (RemixKind.arp, RemixSound.auto, 'Hardstyle', 262, 5),
      // (The melody list. Its hard-driven stacks of detuned voices beat,
      // which reads as a wobble of a few cents around the note; the bells
      // and struck bars ring partials off the harmonic row, which a pitch
      // reader cannot follow, so they are left out.)
      for (final s in RemixSound.values.skip(1))
        if (s.group != 'Chip' &&
            s.group != 'Bells' &&
            s != RemixSound.steel &&
            s != RemixSound.marimba)
          (RemixKind.lead, s, '', 392, 8),
    ];
    for (final (k, s, style, f0, steady) in notes) {
      for (final t in [SynthTone.richer, SynthTone.deep]) {
        final (l, r) = synthNote(k, s, t, style, f0, 0.6, seed: 7);
        final m = Float32List(l.length);
        for (var i = 0; i < m.length; i++) {
          m[i] = 0.5 * (l[i] + r[i]);
        }
        final c = _cents(m, f0, 0.6);
        if (c.length < 3) continue;
        final avg = c.reduce((a, b) => a + b) / c.length;
        final what = '${k.name} ${s.name} $style ${t.name}';
        expect(avg.abs(), lessThan(15), reason: '$what: ${c.join(' ')}');
        for (final x in c) {
          expect((x - avg).abs(), lessThan(steady), reason: '$what: $c');
        }
      }
    }
  });

  test('Deep keeps the low end mono and stays mono-safe', () {
    final runs = [
      for (final (k, style) in _parts) (k, RemixSound.auto, style),
      for (final g in RemixSound.groups)
        (RemixKind.lead, RemixSound.inGroup(g).first, ''),
    ];
    for (final (k, s, style) in runs) {
      final x = _track(k, s, SynthTone.deep, style);
      final what = '${k.name} ${s.name} $style';
      expect(
        _under200Db(x, mid: false) - _under200Db(x, mid: true),
        lessThan(-30),
        reason: '$what: the Side under 200 Hz',
      );
      // Every second loud enough to hear: left and right alike enough,
      // and summing to mono loses at most 3 dB.
      final secs = x.length ~/ (2 * _sr);
      var loudest = 0.0;
      final e = List<double>.filled(secs, 0);
      for (var s = 0; s < secs; s++) {
        for (var i = 2 * s * _sr; i < 2 * (s + 1) * _sr; i++) {
          e[s] += x[i] * x[i];
        }
        loudest = math.max(loudest, e[s]);
      }
      for (var s = 0; s < secs; s++) {
        if (e[s] < 1e-3 * loudest) continue;
        var lr = 0.0, ll = 0.0, rr = 0.0;
        for (var i = 2 * s * _sr; i < 2 * (s + 1) * _sr; i += 2) {
          lr += x[i] * x[i + 1];
          ll += x[i] * x[i];
          rr += x[i + 1] * x[i + 1];
        }
        final corr = lr / math.sqrt(ll * rr);
        expect(corr, greaterThan(0.3), reason: '$what, second $s');
        final mono =
            10 * math.log((ll + rr + 2 * lr) / 2 / (ll + rr)) / math.ln10;
        expect(mono, greaterThan(-3), reason: '$what, second $s');
      }
    }
    // The basses: no Side at all.
    for (final style in const ['Hardstyle', 'Hardtekk']) {
      final x = _track(RemixKind.bass, RemixSound.auto, SynthTone.deep, style);
      for (var i = 0; i < x.length; i += 2) {
        expect((x[i] - x[i + 1]).abs(), lessThan(1e-6));
      }
    }
  });

  test('Richer and Deep play at Classic\'s level', () {
    // (Measured on the whole track, its new chorus, echoes and room
    // included.) Every melody sound within 1.5 dB, and the style's parts,
    // but where a part changes on purpose: Richer's pad (its new room is
    // high-passed at 350 Hz, so the pad's low tail no longer fills it) and
    // Deep's stabs (an octave on top of each chord).
    for (final s in RemixSound.values.skip(1)) {
      final c = _midDb(_track(RemixKind.lead, s, SynthTone.classic, ''));
      for (final t in [SynthTone.richer, SynthTone.deep]) {
        final d = _midDb(_track(RemixKind.lead, s, t, '')) - c;
        expect(d.abs(), lessThan(1.5), reason: '${s.name} ${t.name}: $d dB');
      }
    }
    for (final (k, style) in _parts) {
      final c = _midDb(_track(k, RemixSound.auto, SynthTone.classic, style));
      for (final t in [SynthTone.richer, SynthTone.deep]) {
        final d = _midDb(_track(k, RemixSound.auto, t, style)) - c;
        final range = switch ((k, t)) {
          (RemixKind.pad, SynthTone.richer) => (-3.0, 1.5),
          (RemixKind.stab, SynthTone.deep) => (-1.5, 2.5),
          _ => (-1.5, 1.5),
        };
        expect(
          d,
          inInclusiveRange(range.$1, range.$2),
          reason: '${k.name} $style ${t.name}: $d dB',
        );
      }
    }
  });

  test('the drive folds back nothing: A6 at 4x', () {
    const n = 32768;
    final k0 = (1760.0 * n / _sr).round();
    final f = k0 * _sr / n;
    final x = Float32List(n);
    for (var h = 1; h * f < _sr / 2; h++) {
      for (var i = 0; i < n; i++) {
        x[i] += (0.6 / h) * math.sin(2 * math.pi * h * f * i / _sr);
      }
    }
    for (final k in const [1.2, 2.0, 3.0]) {
      final y = Float32List.fromList(x);
      synthDrive(y, k);
      final re = Float64List(n), im = Float64List(n);
      for (var i = 0; i < n; i++) {
        re[i] = y[i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)));
      }
      _fft(re, im);
      var on = 0.0, off = 0.0;
      for (var b = 1; b < n ~/ 2; b++) {
        final p = re[b] * re[b] + im[b] * im[b];
        final r = b % k0;
        if (r <= 3 || k0 - r <= 3) {
          on += p;
        } else {
          off += p;
        }
      }
      expect(10 * math.log(off / on) / math.ln10, lessThan(-50));
    }
  });

  test('Deep renders the same twice, and every sound renders', () {
    final a = _track(
      RemixKind.lead,
      RemixSound.auto,
      SynthTone.deep,
      'Euphoric hardstyle',
    );
    final b = _track(
      RemixKind.lead,
      RemixSound.auto,
      SynthTone.deep,
      'Euphoric hardstyle',
    );
    expect(_fp(a), _fp(b));
    // (Another seed: other phases.)
    final c = _track(
      RemixKind.lead,
      RemixSound.auto,
      SynthTone.deep,
      'Euphoric hardstyle',
      seed: 4,
    );
    expect(_fp(c), isNot(_fp(a)));
    for (final s in RemixSound.values) {
      for (final t in [SynthTone.richer, SynthTone.deep]) {
        final x = buildRemixTrack(
          RemixParts(_phrase(RemixKind.lead, s), const [], 0.1, 7),
          4 * _sr,
          _sr,
          synth: t,
          beat: 0.4,
        );
        var pk = 0.0;
        for (final v in x) {
          expect(v.isFinite, isTrue);
          pk = math.max(pk, v.abs());
        }
        expect(pk, inExclusiveRange(1e-4, 1.5), reason: '${s.name} ${t.name}');
      }
    }
  });
}
