#pragma once

// The live notes of the Zaagify editor's keyboard: sounds loaded in advance,
// started and stopped by key, in an output stream of their own that is much
// closer to the speaker than the clips' (stream_engine.cpp). No Flutter in
// here, so it can be tested on its own; the channel is in note_engine.cpp.

#include <windows.h>

#include <array>
#include <atomic>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

// A loaded sound, 48 kHz stereo float. `uses`: the voices (and commands on
// their way) that still read it; it is only freed at 0, never on the audio
// thread.
struct NoteSample {
  std::vector<float> data;
  size_t frames = 0;
  std::atomic<int> uses{0};
};

struct NoteStart {
  int key = 0;
  int id = 0;
  float gain = 1.0f;
  int min_ms = 0;     // let go sooner, it still rings this long
  int tap_id = -1;    // let go within tap_ms: it goes over into this sound
  int tap_ms = 0;     //   (at the same place) and plays that to its end
  bool solo = false;  // one at a time: it ends the other solo notes
};

// Mixes the notes. Load, Unload, On, Off, AllOff and SetGain: one thread (the
// window's). Render and Discard: one other (the audio thread), which never
// waits, allocates or frees.
class NoteMixer {
 public:
  static constexpr int kRate = 48000;
  static constexpr int kMaxVoices = 32;  // heard at once
  static constexpr int kSlots = 48;      // with the ones just fading out

  NoteMixer();

  void Load(int id, std::vector<float> pcm);
  void Unload(int id);
  void UnloadAll();
  // Frees the unloaded sounds that no note plays any more.
  void Sweep();

  bool On(const NoteStart &n);
  void Off(int key, int fade_ms);
  void AllOff(int fade_ms);
  void SetGain(float gain) { gain_target_.store(gain); }

  // Fills `out` (stereo) with the next n frames. `now`: the QPC time;
  // `lead`: seconds until this block's first frame is heard (for Latency).
  void Render(float *out, uint32_t n, int64_t now = 0, double lead = 0);

  // Ends every note at once and forgets the commands (nothing is heard: no
  // device, or the stream is closed).
  void Discard();

  int Voices() const { return voices_now_.load(); }
  size_t Samples() const { return samples_.size() + dying_.size(); }

  // From On() to the note's first frame at the speaker, ms.
  double LastLatencyMs() const { return latency_ms_.load(); }
  int64_t Started() const { return started_.load(); }

 private:
  struct Command {
    enum Type { kOn, kOff, kAllOff } type = kOn;
    int key = 0;
    NoteSample *sample = nullptr;
    NoteSample *tap = nullptr;
    float gain = 1.0f;
    int64_t min_frames = 0;
    double tap_sec = 0;
    int fade = 0;  // frames
    bool solo = false;
    int64_t time = 0;  // QPC
  };
  struct Voice {
    NoteSample *sample = nullptr;  // null: a free slot
    NoteSample *tap = nullptr;
    int key = 0;
    int64_t pos = 0;
    float gain = 1.0f;
    int64_t min_frames = 0;
    double tap_sec = 0;
    bool solo = false;
    bool released = false;
    int64_t time = 0;   // when its key went down (QPC)
    uint64_t order = 0;
    int64_t fade_at = -1;  // the place its fade out starts (-1: none)
    int fade_len = 0;
    int fade_pos = -1;     // frames into the fade (-1: not started)
    float fade_from = 1.0f;
    int over = -1;  // frames into going over to `tap` (-1: it doesn't)
  };

  bool Push(const Command &c);
  void Run(const Command &c, int64_t now, double lead);
  void Start(const Command &c);
  void Fade(Voice &v, int frames, int64_t at);
  void End(Voice &v);
  bool Mix(Voice &v, float *out, uint32_t n);

  // Window thread.
  std::map<int, std::unique_ptr<NoteSample>> samples_;
  std::vector<std::unique_ptr<NoteSample>> dying_;

  // Between them: one writer, one reader.
  static constexpr uint32_t kQueue = 1024;
  std::array<Command, kQueue> queue_;
  std::atomic<uint32_t> head_{0}, tail_{0};
  std::atomic<float> gain_target_{1.0f};
  std::atomic<int> voices_now_{0};
  std::atomic<double> latency_ms_{0};
  std::atomic<int64_t> started_{0};

  // Audio thread.
  std::array<Voice, kSlots> voices_;
  uint64_t order_ = 0;
  float gain_ = -1.0f;
  float limit_ = 1.0f;
  double qpc_sec_ = 0;  // seconds per QPC tick
};

// The output stream: event-driven, one device period (10 ms) ahead, on the
// default playback device; opened again when that changes or is unplugged.
class NoteEngine {
 public:
  NoteEngine();
  ~NoteEngine();

  // Starts the stream and keeps it running (silent without notes). False:
  // no output device now (it keeps trying until Close).
  bool Open();
  void Close();
  bool IsOpen() const { return thread_.joinable() && run_.load(); }

  // How far ahead of the speaker the stream is written, ms (0: not open; it
  // settles in the first tenth of a second).
  double LatencyMs() const { return lead_ms_.load(); }
  int64_t Late() const { return late_.load(); }      // blocks that came late
  int64_t Opened() const { return opened_n_.load(); }  // times it was opened

  // As if the default device had changed (tests).
  void Reopen();

  NoteMixer &mixer() { return mixer_; }

 private:
  void Run();
  bool Play();  // one stream, until it breaks: false when it never started

  NoteMixer mixer_;
  std::thread thread_;
  std::atomic<bool> run_{false}, changed_{false}, ok_{false};
  std::atomic<double> lead_ms_{0};
  std::atomic<int64_t> late_{0}, opened_n_{0};
  HANDLE wake_ = nullptr, opened_ = nullptr, done_ = nullptr;
};
