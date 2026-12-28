// The editor's preview of single kicks where kicks of the user's play: those
// are struck in an isolate of their own, which stays for as long as the editor
// is open and keeps what it made. Everything else is made as before.

import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:viper4windows/services/file_logger.dart';

import 'zaag_analysis.dart';
import 'zaag_design.dart';
import 'zaag_design_registry.dart';
import 'zaag_hit_preview.dart';
import 'zaag_render.dart';
import 'zaag_service.dart';

enum _What { hit, kicks, layer }

class EditorPreview extends ZaagHitPreview {
  EditorPreview(super.service);

  static final _log = AppLogger('ZaagStrikes');

  Isolate? _isolate;
  Future<SendPort?>? _starting;
  final _waiting = ListQueue<_Job>();
  bool _busy = false, _closed = false;

  // What the isolate has already.
  Object? _sentResult, _sentSong;
  final _known = <String>{};

  static bool _far(KickHit h) => h.own != null || h.move != null;

  @override
  Future<Float32List?> hit(
    ZaagResult r,
    Analysis a,
    KickHit h, {
    bool sub = false,
    double maxSec = 1.2,
  }) async {
    if (_far(h)) {
      // (Only the last kick that was clicked matters.)
      for (final j in _waiting.where((j) => j.what == _What.hit).toList()) {
        _waiting.remove(j);
        j.dropped = true;
        j.done.complete(null);
      }
      final job = _Job(_What.hit, r, a, [h], 0, 0, const [], sub, maxSec);
      _waiting.addFirst(job);
      if (await _run(job) case final pcm?) return pcm;
      if (_closed || job.dropped) return null;
    }
    return super.hit(r, a, h, sub: sub, maxSec: maxSec);
  }

  @override
  Future<Float32List?> kicks(
    ZaagResult r,
    Analysis a,
    List<KickHit> hits,
    double from,
    double to, {
    List<Section> subSpans = const [],
  }) async {
    final near = _near(hits, from, to);
    if (near.any(_far)) {
      final job = _Job(_What.kicks, r, a, near, from, to, subSpans);
      _waiting.add(job);
      if (await _run(job) case final pcm?) return pcm;
      if (_closed) return null;
    }
    return super.kicks(r, a, hits, from, to, subSpans: subSpans);
  }

  @override
  Future<Float32List?> layer(
    ZaagResult r,
    Analysis a,
    List<KickHit> hits,
    double from,
    double to, {
    List<Section> subSpans = const [],
  }) async {
    final near = _near(hits, from, to);
    if (near.any(_far)) {
      final job = _Job(_What.layer, r, a, hits, from, to, subSpans);
      _waiting.add(job);
      if (await _run(job) case final pcm?) return pcm;
      if (_closed) return null;
    }
    return super.layer(r, a, hits, from, to, subSpans: subSpans);
  }

  /// Those of [hits] that may sound from [from] to [to] seconds.
  static List<KickHit> _near(List<KickHit> hits, double from, double to) => [
    for (final h in hits)
      if (h.t < to && h.t + (h.hold?.len ?? 0) + 4 > from) h,
  ];

  Future<Float32List?> _run(_Job job) {
    _next();
    return job.done.future;
  }

  Future<void> _next() async {
    if (_busy) return;
    _busy = true;
    try {
      while (_waiting.isNotEmpty && !_closed) {
        final job = _waiting.removeFirst();
        Float32List? pcm;
        try {
          final port = await (_starting ??= _start());
          if (port != null && !_closed) pcm = await _ask(port, job);
        } catch (e) {
          _log.warning('a kick could not be made: $e');
        }
        if (!job.done.isCompleted) job.done.complete(pcm);
      }
    } finally {
      _busy = false;
    }
  }

  Future<SendPort?> _start() async {
    final from = ReceivePort();
    try {
      final i = await Isolate.spawn(
        _work,
        from.sendPort,
        debugName: 'zaag editor kicks',
      );
      if (_closed) {
        i.kill();
        return null;
      }
      _isolate = i;
      return await from.first as SendPort;
    } finally {
      from.close();
    }
  }

  Future<Float32List?> _ask(SendPort port, _Job job) async {
    final names = {
      ...job.r.bankNames,
      for (final h in job.hits) ?h.own,
    }.difference(_known);
    final result = identical(_sentResult, job.r) ? null : _slim(job.r);
    final song = identical(_sentSong, job.a) ? null : job.a;
    final back = ReceivePort();
    _answer = back;
    port.send(
      _Ask(
        back.sendPort,
        job.what,
        result,
        song,
        DesignRegistry.copies(names),
        job.hits,
        job.from,
        job.to,
        job.subSpans,
        job.sub,
        job.maxSec,
      ),
    );
    _sentResult = job.r;
    _sentSong = job.a;
    _known.addAll(names);
    // (Closed in the middle of it: no answer comes, and the port is shut.)
    Object? got;
    await for (final x in back) {
      got = x;
      back.close();
    }
    _answer = null;
    return got is TransferableTypedData
        ? got.materialize().asFloat32List()
        : null;
  }

  ReceivePort? _answer;

  /// Ends the isolate; what still waits gets nothing.
  void close() {
    _closed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _answer?.close();
    for (final j in _waiting) {
      j.done.complete(null);
    }
    _waiting.clear();
  }

  static Future<void> _work(SendPort to) async {
    final asks = ReceivePort();
    to.send(asks.sendPort);
    // (A recorded kick can't be read in here: null, and it is made outside.)
    final preview = ZaagHitPreview.apart(const [], (_) => throw StateError(''));
    late ZaagResult r;
    late Analysis a;
    await for (final x in asks) {
      final q = x as _Ask;
      Float32List? pcm;
      try {
        r = q.r ?? r;
        a = q.a ?? a;
        DesignRegistry.use(q.own);
        pcm = await switch (q.what) {
          _What.hit => preview.hit(
            r,
            a,
            q.hits.first,
            sub: q.sub,
            maxSec: q.maxSec,
          ),
          _What.kicks => preview.kicks(
            r,
            a,
            q.hits,
            q.from,
            q.to,
            subSpans: q.subSpans,
          ),
          _What.layer => preview.layer(
            r,
            a,
            q.hits,
            q.from,
            q.to,
            subSpans: q.subSpans,
          ),
        };
      } catch (_) {
        pcm = null;
      }
      q.back.send(pcm == null ? null : TransferableTypedData.fromList([pcm]));
    }
  }
}

class _Job {
  final _What what;
  final ZaagResult r;
  final Analysis a;
  final List<KickHit> hits;
  final double from, to;
  final List<Section> subSpans;
  final bool sub;
  final double maxSec;
  final done = Completer<Float32List?>();
  bool dropped = false;
  _Job(
    this.what,
    this.r,
    this.a,
    this.hits,
    this.from,
    this.to,
    this.subSpans, [
    this.sub = false,
    this.maxSec = 1.2,
  ]);
}

/// A [_Job] as the isolate gets it: only plain values, and the result and the
/// song only when they are not those of the one before.
class _Ask {
  final SendPort back;
  final _What what;
  final ZaagResult? r;
  final Analysis? a;
  final DesignUse? own;
  final List<KickHit> hits;
  final double from, to;
  final List<Section> subSpans;
  final bool sub;
  final double maxSec;
  _Ask(
    this.back,
    this.what,
    this.r,
    this.a,
    this.own,
    this.hits,
    this.from,
    this.to,
    this.subSpans,
    this.sub,
    this.maxSec,
  );
}

/// What of [r] the sound of a kick depends on: the rest is a whole song's.
ZaagResult _slim(ZaagResult r) => ZaagResult(
  output: '',
  songBpm: r.songBpm,
  kickBpm: r.kickBpm,
  speed: r.speed,
  songSemitones: r.songSemitones,
  kicksPerBeat: r.kicksPerBeat,
  key: r.key,
  kickName: r.kickName,
  kickSemitones: r.kickSemitones,
  sections: 0,
  drops: 0,
  seconds: 0,
  stats: const RenderStats(0, 0, 0, 0, 0),
  options: r.options,
  bankNames: r.bankNames,
  perBar: r.perBar,
  kickCents: r.kickCents,
);
