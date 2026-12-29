// The mix heard twice. What the render does to the song is a chain of gains
// and filters, and how far each of them goes it reads off the song itself (how
// loud it is, where its drums hit). A song with its voice taken out would read
// another way, and all of it would move: the kicks, the breaks, the master.
//
// So with a mixer (see zaag_track_mix.dart) the edit is mixed plain first, and
// all that was read is kept here. Then the song goes through once more, its
// tracks turned as asked, and each thing read is what it was the first time: a
// fader moves its own track and nothing else.

import 'dart:typed_data';

/// What was read of a song in one pass, in order, for the next one.
class MixTape {
  final _said = <Object?>[];
  var _at = 0;

  /// The kicks as they are in the finished drops where they are pressed into
  /// one with the song (null: nothing is pressed): only the whole of the two
  /// can tell.
  Float32List? pressedKicks;

  static MixTape? _on;
  static var _again = false;

  /// The tape that is running, if any.
  static MixTape? get now => _on;

  /// Whether what runs is the second pass.
  static bool get replaying => _on != null && _again;

  /// Runs [pass] and keeps what it reads.
  T record<T>(T Function() pass) => _run(false, pass);

  /// Runs [pass] with what the first one read.
  T replay<T>(T Function() pass) {
    _at = 0;
    final out = _run(true, pass);
    if (_at != _said.length) throw StateError('The two passes differ.');
    return out;
  }

  T _run<T>(bool again, T Function() pass) {
    final was = (_on, _again);
    _on = this;
    _again = again;
    try {
      return pass();
    } finally {
      _on = was.$1;
      _again = was.$2;
    }
  }

  /// Runs [part] as if no tape did.
  static T aside<T>(T Function() part) {
    final was = _on;
    _on = null;
    try {
      return part();
    } finally {
      _on = was;
    }
  }
}

/// What [read] finds in the song: in the second pass, what it was in the first
/// ([read] is not even asked). What it gives is not to be changed afterwards.
T taped<T>(T Function() read) {
  final tape = MixTape._on;
  if (tape == null) return read();
  if (MixTape._again) return tape._said[tape._at++] as T;
  final x = MixTape.aside(read);
  tape._said.add(x);
  return x;
}
