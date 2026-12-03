# RNNoise 0.1.1 (vendored)

Source: https://github.com/xiph/rnnoise, tag v0.1.1. BSD 3-clause license, see COPYING.

Used by the Mic Mix APO for microphone noise suppression.

Local changes (to build with MSVC, which has no C99 variable-length arrays):
- `src/celt_lpc.c`, `src/pitch.c`: the four variable-length arrays are allocated with `_alloca` instead.

Not included: `rnn_reader.c` (loading models from files), training scripts.
