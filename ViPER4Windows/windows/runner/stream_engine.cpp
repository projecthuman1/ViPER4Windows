#include "stream_engine.h"

#include "../../../ViPER4WindowsAPO/SharedParams.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <ksmedia.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <sddl.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#pragma comment(lib, "mmdevapi.lib")
#pragma comment(lib, "ole32.lib")

using Microsoft::WRL::ComPtr;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

constexpr UINT32 kRate = 48000;
constexpr UINT32 kChannels = 2;
constexpr UINT32 kTargetFrames = kRate * 40 / 1000;   // render-side latency
constexpr size_t kPrimeFrames = kRate * 20 / 1000;    // jitter buffer per source
constexpr size_t kMaxFifoFrames = kRate * 200 / 1000; // drop beyond this

std::string Narrow(const std::wstring &w) {
  if (w.empty()) return {};
  int sz = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                               nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(sz), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), out.data(),
                      sz, nullptr, nullptr);
  return out;
}

std::wstring Widen(const std::string &s) {
  if (s.empty()) return {};
  int sz = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                               nullptr, 0);
  std::wstring out(static_cast<size_t>(sz), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), out.data(),
                      sz);
  return out;
}

std::string HrText(const char *what, HRESULT hr) {
  char buf[96];
  sprintf_s(buf, "%s failed (0x%08X)", what, static_cast<unsigned>(hr));
  return buf;
}

// ---------------------------------------------------------------------------
// ActivateAudioInterfaceAsync completion handler (must be agile).
// ---------------------------------------------------------------------------
class ActivationHandler
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
          Microsoft::WRL::FtmBase, IActivateAudioInterfaceCompletionHandler> {
 public:
  ActivationHandler() { done_ = CreateEventW(nullptr, TRUE, FALSE, nullptr); }
  ~ActivationHandler() override {
    if (done_) CloseHandle(done_);
  }

  STDMETHOD(ActivateCompleted)(IActivateAudioInterfaceAsyncOperation *op) override {
    HRESULT act = E_FAIL;
    ComPtr<IUnknown> unk;
    HRESULT hr = op->GetActivateResult(&act, &unk);
    if (SUCCEEDED(hr) && SUCCEEDED(act) && unk) {
      result_ = unk.As(&client_);
    } else {
      result_ = FAILED(hr) ? hr : act;
    }
    SetEvent(done_);
    return S_OK;
  }

  HANDLE done_ = nullptr;
  HRESULT result_ = E_PENDING;
  ComPtr<IAudioClient> client_;
};

// ---------------------------------------------------------------------------
// One captured process (tree) feeding one output.
// ---------------------------------------------------------------------------
struct Source {
  DWORD pid = 0;
  float gain = 1.0f;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioCaptureClient> capture;
  HANDLE event = nullptr;
  std::vector<float> fifo;  // interleaved stereo
  bool primed = false;
  std::string error;

  // Non-empty: capture this input device (microphone) instead of a process.
  std::wstring capture_device;

  ~Source() {
    if (client) client->Stop();
    if (event) CloseHandle(event);
  }

  // Shared-mode capture of an input endpoint, converted by Windows to
  // 48 kHz stereo float (mono mics are duplicated to both channels).
  bool StartCaptureDevice() {
    ComPtr<IMMDeviceEnumerator> en;
    HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                  IID_PPV_ARGS(&en));
    if (FAILED(hr)) {
      error = HrText("MMDeviceEnumerator", hr);
      return false;
    }
    ComPtr<IMMDevice> dev;
    hr = en->GetDevice(capture_device.c_str(), &dev);
    if (FAILED(hr)) {
      error = "microphone not found (disconnected?)";
      return false;
    }
    hr = dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                       reinterpret_cast<void **>(client.GetAddressOf()));
    if (FAILED(hr)) {
      error = HrText("microphone Activate", hr);
      return false;
    }
    WAVEFORMATEX fmt = {};
    fmt.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
    fmt.nChannels = kChannels;
    fmt.nSamplesPerSec = kRate;
    fmt.wBitsPerSample = 32;
    fmt.nBlockAlign = fmt.nChannels * fmt.wBitsPerSample / 8;
    fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;
    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                            AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                            2000000 /* 200 ms */, 0, &fmt, nullptr);
    if (FAILED(hr)) {
      error = HrText("microphone Initialize", hr);
      return false;
    }
    event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    client->SetEventHandle(event);
    hr = client->GetService(IID_PPV_ARGS(&capture));
    if (FAILED(hr)) {
      error = HrText("microphone GetService", hr);
      return false;
    }
    hr = client->Start();
    if (FAILED(hr)) {
      error = HrText("microphone Start", hr);
      return false;
    }
    return true;
  }

  bool Start() {
    if (!capture_device.empty()) return StartCaptureDevice();
    AUDIOCLIENT_ACTIVATION_PARAMS ap = {};
    ap.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
    ap.ProcessLoopbackParams.TargetProcessId = pid;
    ap.ProcessLoopbackParams.ProcessLoopbackMode =
        PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
    PROPVARIANT pv = {};
    pv.vt = VT_BLOB;
    pv.blob.cbSize = sizeof(ap);
    pv.blob.pBlobData = reinterpret_cast<BYTE *>(&ap);

    auto handler = Microsoft::WRL::Make<ActivationHandler>();
    ComPtr<IActivateAudioInterfaceAsyncOperation> op;
    HRESULT hr = ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK,
                                             __uuidof(IAudioClient), &pv,
                                             handler.Get(), &op);
    if (FAILED(hr)) {
      error = HrText("ActivateAudioInterfaceAsync", hr);
      return false;
    }
    if (WaitForSingleObject(handler->done_, 5000) != WAIT_OBJECT_0) {
      error = "process capture activation timed out";
      return false;
    }
    if (FAILED(handler->result_)) {
      error = HrText("process capture activation", handler->result_);
      return false;
    }
    client = handler->client_;

    WAVEFORMATEX fmt = {};
    // 32-bit float: the capture is taken after the app's session volume, and
    // the mixer compensates for the listener's volume (down to -80 dB), so
    // the samples must keep full resolution.
    fmt.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
    fmt.nChannels = kChannels;
    fmt.nSamplesPerSec = kRate;
    fmt.wBitsPerSample = 32;
    fmt.nBlockAlign = fmt.nChannels * fmt.wBitsPerSample / 8;
    fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;

    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                            AUDCLNT_STREAMFLAGS_LOOPBACK |
                                AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM,
                            2000000 /* 200 ms */, 0, &fmt, nullptr);
    if (FAILED(hr)) {
      error = HrText("capture Initialize", hr);
      return false;
    }
    event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    client->SetEventHandle(event);
    hr = client->GetService(IID_PPV_ARGS(&capture));
    if (FAILED(hr)) {
      error = HrText("capture GetService", hr);
      return false;
    }
    hr = client->Start();
    if (FAILED(hr)) {
      error = HrText("capture Start", hr);
      return false;
    }
    return true;
  }

  void Drain() {
    if (!capture) return;
    UINT32 packet = 0;
    while (SUCCEEDED(capture->GetNextPacketSize(&packet)) && packet > 0) {
      BYTE *data = nullptr;
      UINT32 frames = 0;
      DWORD flags = 0;
      if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr))) break;
      const size_t old = fifo.size();
      fifo.resize(old + static_cast<size_t>(frames) * kChannels);
      if ((flags & AUDCLNT_BUFFERFLAGS_SILENT) || !data) {
        std::fill(fifo.begin() + old, fifo.end(), 0.0f);
      } else {
        memcpy(fifo.data() + old, data, static_cast<size_t>(frames) * kChannels * sizeof(float));
      }
      capture->ReleaseBuffer(frames);
    }
    const size_t max = kMaxFifoFrames * kChannels;
    if (fifo.size() > max) fifo.erase(fifo.begin(), fifo.end() - max);
  }
};

// ---------------------------------------------------------------------------
// One output: a playback device (stream mix) or, for the special id
// kMicSinkId, the Mic Mix ring buffer that the microphone APO reads.
// ---------------------------------------------------------------------------
constexpr wchar_t kMicSinkId[] = L"mic:";
// "default:" plays to the current default playback device.
constexpr wchar_t kDefaultSinkId[] = L"default:";
std::atomic<float> g_mic_voice_gain{1.0f};
std::atomic<bool> g_mic_level{true};

// Brings app audio going into the microphone (music, game sound) up to about
// voice loudness. Voice chat apps (Discord's voice activity gate in
// particular) treat quiet music as background and cut it, so it never got
// through. Slow automatic gain (up to +18 dB, never boosting near-silence)
// followed by a peak limiter so it cannot clip.
struct MicLeveler {
  static constexpr float kTarget = 0.18f;    // RMS, about -15 dBFS
  static constexpr float kMaxGain = 8.0f;    // +18 dB
  static constexpr float kMinGain = 0.5f;    // -6 dB
  static constexpr float kSilence = 0.003f;  // -50 dBFS: hold, don't boost
  static constexpr float kCeiling = 0.9f;
  float env = 0.0f;   // mean square
  float gain = 1.0f;
  float lim = 1.0f;

  void Process(float *x, UINT32 n, bool agc = true) {
    constexpr float kEnv = 1.0f / (0.3f * 48000.0f);     // 300 ms window
    constexpr float kDown = 1.0f / (0.05f * 48000.0f);   // 50 ms
    constexpr float kUp = 1.0f / (2.0f * 48000.0f);      // 2 s
    constexpr float kLimRel = 1.0f / (0.1f * 48000.0f);  // 100 ms
    for (UINT32 f = 0; f < n; ++f) {
      float &l = x[f * 2];
      float &r = x[f * 2 + 1];
      if (agc) {
        env += ((l * l + r * r) * 0.5f - env) * kEnv;
        const float rms = std::sqrt(env);
        if (rms > kSilence) {
          float want = kTarget / rms;
          want = want > kMaxGain ? kMaxGain : (want < kMinGain ? kMinGain : want);
          gain += (want - gain) * (want < gain ? kDown : kUp);
        }
        l *= gain;
        r *= gain;
      }
      const float peak = std::max(std::fabs(l), std::fabs(r));
      if (peak * lim > kCeiling) lim = kCeiling / peak;
      else lim += (1.0f - lim) * kLimRel;
      l *= lim;
      r *= lim;
    }
  }
};

// ---------------------------------------------------------------------------
// Clips: finished audio mixed per output on top of the app streams, 48 kHz
// stereo float. Text to speech (2.10), the Zaagify player and the
// soundboard each tag their clips, so stopping one leaves the others
// playing. Each sink plays several voices at once; an untagged clip queues
// after the previous untagged one, as before tags existed.
// ---------------------------------------------------------------------------
enum class ClipMode {
  Queue,    // append to the newest voice with this tag (or start one)
  Replace,  // stop this tag's voices on the sink, then start a new one
  Layer,    // always start a new voice
};

class ClipStore {
 public:
  // Voices per sink. When full, a new clip pushes out the oldest voice of
  // its own feature (same tag up to the first ':', e.g. "sb:"), never
  // another feature's (soundboard sounds don't cut off text to speech);
  // with none of its own to drop, the new clip is not played.
  static constexpr size_t kMaxVoices = 16;

  // The feature part of a tag: up to and with the first ':', or all of it.
  static std::string Feature(const std::string &tag) {
    const auto colon = tag.find(':');
    return colon == std::string::npos ? tag : tag.substr(0, colon + 1);
  }

  void Add(const std::wstring &sink, const std::string &tag, const float *pcm,
           size_t frames, float gain, ClipMode mode, bool limit) {
    std::lock_guard<std::mutex> g(lock_);
    auto &s = sinks_[sink];
    ClipVoice *v = nullptr;
    if (mode == ClipMode::Queue) {
      for (auto it = s.voices.rbegin(); it != s.voices.rend(); ++it) {
        if (it->tag == tag && it->limit == limit) {
          v = &*it;
          break;
        }
      }
    } else if (mode == ClipMode::Replace) {
      s.voices.erase(std::remove_if(s.voices.begin(), s.voices.end(),
                                    [&](const ClipVoice &c) { return c.tag == tag; }),
                     s.voices.end());
    }
    if (!v) {
      if (s.voices.size() >= kMaxVoices) {
        const std::string mine = Feature(tag);
        auto old = std::find_if(s.voices.begin(), s.voices.end(),
                                [&](const ClipVoice &c) { return Feature(c.tag) == mine; });
        if (old == s.voices.end()) return;
        s.voices.erase(old);
      }
      s.voices.emplace_back();
      v = &s.voices.back();
      v->tag = tag;
      v->limit = limit;
    } else if (v->pos > 0) {
      // Drop what was already played, so a re-queued loop doesn't grow.
      v->data.erase(v->data.begin(), v->data.begin() + v->pos);
      v->pos = 0;
    }
    const size_t at = v->data.size();
    v->data.resize(at + frames * kChannels);
    for (size_t i = 0; i < frames * kChannels; ++i) v->data[at + i] = pcm[i] * gain;
  }

  // A level for every voice with this tag, now and later (the Zaagify
  // editor's volume): applied while mixing, glided over about 10 ms so a
  // change never clicks. 1 = as sent.
  void SetTagGain(const std::string &tag, float gain) {
    std::lock_guard<std::mutex> g(lock_);
    tag_gain_[tag] = gain;
  }

  // Everything (the untagged stopClips call).
  void Clear() {
    std::lock_guard<std::mutex> g(lock_);
    sinks_.clear();
  }

  void ClearTag(const std::string &tag) {
    RemoveIf([&](const ClipVoice &c) { return c.tag == tag; });
  }

  void ClearPrefix(const std::string &prefix) {
    RemoveIf([&](const ClipVoice &c) { return c.tag.rfind(prefix, 0) == 0; });
  }

  // Adds up to n frames of `sink`'s clips into mix. Voices played with
  // `limit` are summed apart and go through one limiter (ceiling 0.9), so
  // overlapping sounds never clip; the others add straight in.
  // `at`: how many frames the output had before these (-1: it has no clock),
  // for Heard.
  void MixInto(const std::wstring &sink, std::vector<float> &mix, UINT32 n, int64_t at) {
    std::lock_guard<std::mutex> g(lock_);
    auto it = sinks_.find(sink);
    if (it == sinks_.end()) return;
    auto &s = it->second;
    bool limited = false;
    for (auto &v : s.voices) {
      if (v.limit && !limited) {
        s.scratch.assign(static_cast<size_t>(n) * kChannels, 0.0f);
        limited = true;
      }
      auto &dst = v.limit ? s.scratch : mix;
      const size_t have = (v.data.size() - v.pos) / kChannels;
      const size_t take = std::min<size_t>(n, have);
      const auto tg = tag_gain_.find(v.tag);
      const float target = tg == tag_gain_.end() ? 1.0f : tg->second;
      if (v.level < 0.0f) v.level = target;
      if (v.level == target && target == 1.0f) {
        for (size_t i = 0; i < take * kChannels; ++i) dst[i] += v.data[v.pos + i];
      } else {
        for (size_t f = 0; f < take; ++f) {
          v.level += (target - v.level) * 0.002f;
          for (size_t c = 0; c < kChannels; ++c) {
            dst[f * kChannels + c] += v.data[v.pos + f * kChannels + c] * v.level;
          }
        }
      }
      v.pos += take * kChannels;
      v.zero = at < 0 ? -1 : at - v.played;
      v.played += static_cast<int64_t>(take);
    }
    if (limited) {
      s.limiter.Process(s.scratch.data(), n, /*agc=*/false);
      for (size_t i = 0; i < static_cast<size_t>(n) * kChannels; ++i) mix[i] += s.scratch[i];
    }
    s.voices.erase(std::remove_if(s.voices.begin(), s.voices.end(),
                                  [](const ClipVoice &c) { return c.pos >= c.data.size(); }),
                   s.voices.end());
    if (s.voices.empty()) sinks_.erase(it);
  }

  // Sinks with a voice playing.
  std::vector<std::wstring> Pending() {
    std::lock_guard<std::mutex> g(lock_);
    std::vector<std::wstring> v;
    for (auto &[k, s] : sinks_) v.push_back(k);
    return v;
  }

  void Drop(const std::wstring &sink) {
    std::lock_guard<std::mutex> g(lock_);
    sinks_.erase(sink);
  }

  bool Has(const std::wstring &sink) {
    std::lock_guard<std::mutex> g(lock_);
    return sinks_.count(sink) != 0;
  }

  // Seconds left in the longest voice (with this tag / tag prefix if given).
  double Remaining(const std::string *tag, const std::string *prefix) {
    std::lock_guard<std::mutex> g(lock_);
    size_t m = 0;
    for (auto &[k, s] : sinks_) {
      for (auto &v : s.voices) {
        if (tag && v.tag != *tag) continue;
        if (prefix && v.tag.rfind(*prefix, 0) != 0) continue;
        m = std::max(m, (v.data.size() - v.pos) / kChannels);
      }
    }
    return static_cast<double>(m) / kRate;
  }

  // Where the output of `sink` was at the QPC time `qpc`: `frames` of what
  // it was given had been heard.
  void Stamp(const std::wstring &sink, double frames, LONGLONG qpc) {
    std::lock_guard<std::mutex> g(lock_);
    auto it = sinks_.find(sink);
    if (it == sinks_.end()) return;
    it->second.heard = frames;
    it->second.heard_at = qpc;
  }

  // The seconds of the clip with this tag that have been heard at this
  // moment (its newest voice that plays to a device; a queued clip counts on
  // from the one before it). Under 0: it is on its way to the speaker.
  // False: unknown.
  bool Heard(const std::string &tag, double *seconds) {
    LARGE_INTEGER now, freq;
    QueryPerformanceCounter(&now);
    QueryPerformanceFrequency(&freq);
    std::lock_guard<std::mutex> g(lock_);
    for (auto &[k, s] : sinks_) {
      if (s.heard_at == 0) continue;
      const double since =
          static_cast<double>(now.QuadPart - s.heard_at) / static_cast<double>(freq.QuadPart);
      // (Stamped every 10 ms or so: an old stamp is of an output that hangs.)
      if (since > 0.5) continue;
      for (auto v = s.voices.rbegin(); v != s.voices.rend(); ++v) {
        if (v->tag != tag || v->played == 0 || v->zero < 0) continue;
        const double at = s.heard + since * kRate - static_cast<double>(v->zero);
        *seconds = std::min(at, static_cast<double>(v->played)) / kRate;
        return true;
      }
    }
    return false;
  }

  // Tag -> seconds left, for the tags starting with `prefix`.
  std::map<std::string, double> Status(const std::string &prefix) {
    std::lock_guard<std::mutex> g(lock_);
    std::map<std::string, double> out;
    for (auto &[k, s] : sinks_) {
      for (auto &v : s.voices) {
        if (v.tag.rfind(prefix, 0) != 0) continue;
        const double left =
            static_cast<double>((v.data.size() - v.pos) / kChannels) / kRate;
        auto &o = out[v.tag];
        o = std::max(o, left);
      }
    }
    return out;
  }

 private:
  struct ClipVoice {
    std::string tag;
    std::vector<float> data;
    size_t pos = 0;
    bool limit = false;
    float level = -1.0f;  // the tag's level as it glides (-1: not yet set)
    int64_t played = 0;   // frames mixed since it started (erased ones too)
    int64_t zero = -1;    // the output's frame its first one is (-1: unknown)
  };
  struct SinkClips {
    std::vector<ClipVoice> voices;
    MicLeveler limiter;
    std::vector<float> scratch;
    double heard = 0;       // the output's frames heard at `heard_at` (see Stamp)
    LONGLONG heard_at = 0;  // (0: not known yet)
  };

  template <typename Pred>
  void RemoveIf(Pred pred) {
    std::lock_guard<std::mutex> g(lock_);
    for (auto it = sinks_.begin(); it != sinks_.end();) {
      auto &v = it->second.voices;
      v.erase(std::remove_if(v.begin(), v.end(), pred), v.end());
      it = v.empty() ? sinks_.erase(it) : std::next(it);
    }
  }

  std::mutex lock_;
  std::map<std::wstring, SinkClips> sinks_;
  std::map<std::string, float> tag_gain_;
};
ClipStore g_clips;

struct Output {
  std::wstring device_id;
  bool started = false;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioRenderClient> render;
  ComPtr<IAudioClock> clock;  // may be missing: the clips then have no clock
  UINT64 clock_hz = 0;
  int64_t written = 0;  // frames given to the device
  UINT32 buffer_frames = 0;
  std::map<DWORD, std::unique_ptr<Source>> sources;
  std::string error;
  std::vector<float> mix;

  // Mic Mix sink
  bool is_mic = false;
  MicLeveler level;                       // limiter on the whole mix
  std::map<DWORD, MicLeveler> src_level;  // auto level per app
  HANDLE mic_map = nullptr;
  uint8_t *mic_base = nullptr;
  LARGE_INTEGER mic_t0{}, mic_freq{};
  int64_t mic_written = 0;

  ~Output() {
    if (client) client->Stop();
    if (mic_base) {
      auto *hdr = reinterpret_cast<V4WMicMixHeader *>(mic_base);
      hdr->enabled = 0;
      hdr->voice_gain = 1.0f;
      UnmapViewOfFile(mic_base);
    }
    if (mic_map) CloseHandle(mic_map);
  }

  bool Start() {
    started = is_mic ? StartMic() : StartDevice();
    return started;
  }

  void Pump() {
    if (!started) return;
    if (is_mic) PumpMic();
    else PumpDevice();
  }

  // Mixes up to n frames from every primed source into `mix`.
  void MixInto(UINT32 n) {
    mix.assign(static_cast<size_t>(n) * kChannels, 0.0f);
    const bool leveled = is_mic && g_mic_level.load();
    for (auto &[pid, s] : sources) {
      const size_t have = s->fifo.size() / kChannels;
      if (!s->primed && have >= kPrimeFrames) s->primed = true;
      if (!s->primed) continue;
      const size_t take = std::min<size_t>(n, have);
      // Level each app on its own BEFORE its volume, so the channel's
      // slider still sets how loud it is in the mic.
      if (leveled) src_level[pid].Process(s->fifo.data(), static_cast<UINT32>(take));
      const float g = s->gain;
      for (size_t i = 0; i < take * kChannels; ++i) mix[i] += s->fifo[i] * g;
      s->fifo.erase(s->fifo.begin(), s->fifo.begin() + take * kChannels);
      if (take < n) s->primed = false;  // ran dry: rebuffer
    }
    if (leveled) {
      for (auto it = src_level.begin(); it != src_level.end();) {
        it = sources.count(it->first) ? std::next(it) : src_level.erase(it);
      }
      level.Process(mix.data(), n, /*agc=*/false);  // limiter only
    }
    g_clips.MixInto(device_id, mix, n, clock_hz ? written : -1);
    for (auto &v : mix) v = std::clamp(v, -1.0f, 1.0f);
  }

  // ---- playback device ----------------------------------------------------
  bool StartDevice() {
    ComPtr<IMMDeviceEnumerator> en;
    HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                  IID_PPV_ARGS(&en));
    if (FAILED(hr)) {
      error = HrText("MMDeviceEnumerator", hr);
      return false;
    }
    ComPtr<IMMDevice> dev;
    hr = device_id == kDefaultSinkId ? en->GetDefaultAudioEndpoint(eRender, eConsole, &dev)
                                     : en->GetDevice(device_id.c_str(), &dev);
    if (FAILED(hr)) {
      error = "output device not found (disconnected?)";
      return false;
    }
    hr = dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                       reinterpret_cast<void **>(client.GetAddressOf()));
    if (FAILED(hr)) {
      error = HrText("output Activate", hr);
      return false;
    }
    WAVEFORMATEXTENSIBLE fmt = {};
    fmt.Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
    fmt.Format.nChannels = kChannels;
    fmt.Format.nSamplesPerSec = kRate;
    fmt.Format.wBitsPerSample = 32;
    fmt.Format.nBlockAlign = kChannels * 4;
    fmt.Format.nAvgBytesPerSec = kRate * fmt.Format.nBlockAlign;
    fmt.Format.cbSize = sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX);
    fmt.Samples.wValidBitsPerSample = 32;
    fmt.dwChannelMask = SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT;
    fmt.SubFormat = KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                            AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                            1000000 /* 100 ms */, 0,
                            reinterpret_cast<WAVEFORMATEX *>(&fmt), nullptr);
    if (FAILED(hr)) {
      error = HrText("output Initialize", hr);
      return false;
    }
    client->GetBufferSize(&buffer_frames);
    hr = client->GetService(IID_PPV_ARGS(&render));
    if (FAILED(hr)) {
      error = HrText("output GetService", hr);
      return false;
    }
    BYTE *buf = nullptr;
    if (SUCCEEDED(render->GetBuffer(kTargetFrames, &buf))) {
      render->ReleaseBuffer(kTargetFrames, AUDCLNT_BUFFERFLAGS_SILENT);
      written = kTargetFrames;
    }
    if (FAILED(client->GetService(IID_PPV_ARGS(&clock))) || FAILED(clock->GetFrequency(&clock_hz))) {
      clock_hz = 0;
    }
    hr = client->Start();
    if (FAILED(hr)) {
      error = HrText("output Start", hr);
      return false;
    }
    return true;
  }

  void PumpDevice() {
    if (!client || !render) return;
    for (auto &[pid, s] : sources) s->Drain();
    UINT32 pad = 0;
    if (FAILED(client->GetCurrentPadding(&pad))) return;
    const UINT32 target = std::min(kTargetFrames, buffer_frames);
    if (pad >= target) return;
    const UINT32 n = target - pad;
    MixInto(n);
    BYTE *out = nullptr;
    if (SUCCEEDED(render->GetBuffer(n, &out))) {
      memcpy(out, mix.data(), mix.size() * sizeof(float));
      render->ReleaseBuffer(n, 0);
      written += n;
    }
    UINT64 pos = 0, at = 0;
    if (clock_hz && SUCCEEDED(clock->GetPosition(&pos, &at))) {
      LARGE_INTEGER freq;
      QueryPerformanceFrequency(&freq);
      // (GetPosition gives the QPC time in 100 ns.)
      g_clips.Stamp(device_id, static_cast<double>(pos) / static_cast<double>(clock_hz) * kRate,
                    static_cast<LONGLONG>(static_cast<double>(at) * 1e-7 *
                                          static_cast<double>(freq.QuadPart)));
    }
  }

  // ---- Mic Mix ring (read by the microphone APO in audiodg) ---------------
  bool StartMic() {
    // Everyone + LocalService (audiodg) need access; low integrity label so
    // the audio engine can open it.
    PSECURITY_DESCRIPTOR sd = nullptr;
    ConvertStringSecurityDescriptorToSecurityDescriptorW(
        L"D:(A;;GA;;;WD)(A;;GA;;;BA)(A;;GA;;;SY)(A;;GA;;;LS)S:(ML;;NW;;;LW)",
        SDDL_REVISION_1, &sd, nullptr);
    SECURITY_ATTRIBUTES sa{sizeof(sa), sd, FALSE};
    mic_map = CreateFileMappingW(INVALID_HANDLE_VALUE, sd ? &sa : nullptr, PAGE_READWRITE, 0,
                                 kMicMixShmSize, VIPER_MICMIX_SHM_NAME);
    if (sd) LocalFree(sd);
    if (!mic_map) {
      error = HrText("CreateFileMapping (mic mix)", HRESULT_FROM_WIN32(GetLastError()));
      return false;
    }
    mic_base = static_cast<uint8_t *>(
        MapViewOfFile(mic_map, FILE_MAP_ALL_ACCESS, 0, 0, kMicMixShmSize));
    if (!mic_base) {
      error = HrText("MapViewOfFile (mic mix)", HRESULT_FROM_WIN32(GetLastError()));
      return false;
    }
    auto *hdr = reinterpret_cast<V4WMicMixHeader *>(mic_base);
    hdr->magic = VIPER_SHM_MAGIC;
    hdr->version = VIPER_FORMAT_VERSION;
    hdr->capacity = kMicMixCapacityFrames;
    hdr->music_gain = 1.0f;
    hdr->voice_gain = g_mic_voice_gain.load();
    QueryPerformanceFrequency(&mic_freq);
    QueryPerformanceCounter(&mic_t0);
    mic_written = 0;
    // Continue from the existing write position (an APO may still hold it).
    mic_t0.QuadPart -= static_cast<LONGLONG>(
        static_cast<double>(hdr->write_pos) * mic_freq.QuadPart / kRate);
    mic_written = hdr->write_pos;
    hdr->enabled = 1;
    return true;
  }

  void PumpMic() {
    auto *hdr = reinterpret_cast<V4WMicMixHeader *>(mic_base);
    hdr->voice_gain = g_mic_voice_gain.load();
    for (auto &[pid, s] : sources) s->Drain();
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    const int64_t due_total = static_cast<int64_t>(
        static_cast<double>(now.QuadPart - mic_t0.QuadPart) * kRate / mic_freq.QuadPart);
    int64_t due = due_total - mic_written;
    if (due > static_cast<int64_t>(kRate / 10)) {
      // We stalled (e.g. while activating a capture): don't burst, resync.
      mic_written = due_total - kRate / 100;
      due = kRate / 100;
    }
    if (due <= 0) return;
    MixInto(static_cast<UINT32>(due));
    auto *ring = reinterpret_cast<float *>(mic_base + kMicMixHeaderSize);
    const int64_t wp = hdr->write_pos;
    for (int64_t f = 0; f < due; ++f) {
      const size_t idx = static_cast<size_t>((wp + f) % kMicMixCapacityFrames) * kChannels;
      ring[idx] = mix[static_cast<size_t>(f) * kChannels];
      ring[idx + 1] = mix[static_cast<size_t>(f) * kChannels + 1];
    }
    MemoryBarrier();
    InterlockedExchange64(const_cast<int64_t *>(&hdr->write_pos), wp + due);
    mic_written += due;
    hdr->enabled = 1;
  }

  bool MicApoActive(uint32_t *rate) const {
    if (!mic_base) return false;
    auto *hdr = reinterpret_cast<const V4WMicMixHeader *>(mic_base);
    const uint64_t hb = hdr->apo_heartbeat;
    if (rate) *rate = hdr->apo_rate;
    return hb != 0 && GetTickCount64() - hb < 2000;
  }
};

// ---------------------------------------------------------------------------
// Engine: desired config from the UI thread, applied on the audio thread.
// ---------------------------------------------------------------------------
struct DesiredSource {
  DWORD pid;
  float gain;
  std::wstring capture_device;  // set for microphone sources
};

// Microphone sources use synthetic keys in the per-output source map.
constexpr DWORD kMicSourceKey = 0xF0000001;
using DesiredConfig = std::map<std::wstring, std::vector<DesiredSource>>;

class Engine {
 public:
  static Engine &Get() {
    static Engine e;
    return e;
  }

  void SetConfig(DesiredConfig cfg) {
    {
      std::lock_guard<std::mutex> g(lock_);
      desired_ = std::move(cfg);
      dirty_ = true;
    }
    EnsureThread();
    SetEvent(wake_);
  }

  EncodableValue Status() {
    std::lock_guard<std::mutex> g(lock_);
    return status_;
  }

  // Wakes the audio thread after clips were queued.
  void Kick() {
    EnsureThread();
    SetEvent(wake_);
  }

 private:
  Engine() { wake_ = CreateEventW(nullptr, FALSE, FALSE, nullptr); }

  void EnsureThread() {
    if (running_.exchange(true)) return;
    std::thread([this] { Run(); }).detach();
  }

  void Run() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    HANDLE task = nullptr;
    std::map<std::wstring, std::unique_ptr<Output>> outputs;
    ULONGLONG last_retry = 0;

    while (true) {
      bool apply = false;
      DesiredConfig want;
      {
        std::lock_guard<std::mutex> g(lock_);
        if (dirty_) {
          want = desired_;
          dirty_ = false;
          apply = true;
        }
      }
      // Retry failed sources/outputs every 3 s (process may have restarted).
      if (!apply && GetTickCount64() - last_retry > 3000) {
        bool any_failed = false;
        for (auto &[id, o] : outputs) {
          if (!o->started) any_failed = true;
          for (auto &[pid, s] : o->sources) {
            if (!s->capture) any_failed = true;
          }
        }
        if (any_failed) {
          std::lock_guard<std::mutex> g(lock_);
          want = desired_;
          apply = true;
          for (auto &[id, o] : outputs) {
            if (!o->started) o.reset();
          }
          for (auto it = outputs.begin(); it != outputs.end();) {
            if (!it->second) {
              it = outputs.erase(it);
              continue;
            }
            for (auto s = it->second->sources.begin(); s != it->second->sources.end();) {
              if (!s->second->capture) s = it->second->sources.erase(s);
              else ++s;
            }
            ++it;
          }
        }
        last_retry = GetTickCount64();
      }
      if (apply) Reconcile(outputs, want);

      // Clips: open an output for each one that is playing, close outputs
      // that only existed for a clip once it has finished.
      for (auto &sink : g_clips.Pending()) {
        auto &o = outputs[sink];
        if (!o) {
          o = std::make_unique<Output>();
          o->device_id = sink;
          o->is_mic = (sink == kMicSinkId);
          if (!o->Start()) g_clips.Drop(sink);
        }
      }
      for (auto it = outputs.begin(); it != outputs.end();) {
        if (!wanted_.count(it->first) && !g_clips.Has(it->first)) it = outputs.erase(it);
        else ++it;
      }

      if (outputs.empty()) {
        if (task) {
          AvRevertMmThreadCharacteristicsStub(task);
          task = nullptr;
        }
        WaitForSingleObject(wake_, INFINITE);
        continue;
      }
      if (!task) task = AvSetMmThreadCharacteristicsStub();

      for (auto &[id, o] : outputs) o->Pump();
      WaitForSingleObject(wake_, 5);
    }
  }

  // avrt.dll loaded dynamically to keep the runner's link line unchanged.
  static HANDLE AvSetMmThreadCharacteristicsStub() {
    using Fn = HANDLE(WINAPI *)(LPCWSTR, LPDWORD);
    static Fn fn = reinterpret_cast<Fn>(
        GetProcAddress(LoadLibraryW(L"avrt.dll"), "AvSetMmThreadCharacteristicsW"));
    DWORD idx = 0;
    return fn ? fn(L"Audio", &idx) : nullptr;
  }
  static void AvRevertMmThreadCharacteristicsStub(HANDLE h) {
    using Fn = BOOL(WINAPI *)(HANDLE);
    static Fn fn = reinterpret_cast<Fn>(
        GetProcAddress(LoadLibraryW(L"avrt.dll"), "AvRevertMmThreadCharacteristics"));
    if (fn) fn(h);
  }

  void Reconcile(std::map<std::wstring, std::unique_ptr<Output>> &outputs,
                 const DesiredConfig &want) {
    // Remove outputs no longer wanted (unless a clip still plays there).
    wanted_.clear();
    for (auto &[dev, s] : want) wanted_.insert(dev);
    for (auto it = outputs.begin(); it != outputs.end();) {
      if (want.find(it->first) == want.end() && !g_clips.Has(it->first)) it = outputs.erase(it);
      else ++it;
    }
    for (auto &[dev, sources] : want) {
      auto &o = outputs[dev];
      if (!o) {
        o = std::make_unique<Output>();
        o->device_id = dev;
        o->is_mic = (dev == kMicSinkId);
        o->Start();
      }
      // Remove sources no longer wanted, update gains, add new ones.
      for (auto it = o->sources.begin(); it != o->sources.end();) {
        bool keep = std::any_of(sources.begin(), sources.end(),
                                [&](const DesiredSource &d) { return d.pid == it->first; });
        if (!keep) it = o->sources.erase(it);
        else ++it;
      }
      for (auto &d : sources) {
        auto &s = o->sources[d.pid];
        if (s && s->capture_device != d.capture_device) s.reset();  // mic changed
        if (!s) {
          s = std::make_unique<Source>();
          s->pid = d.pid;
          s->capture_device = d.capture_device;
          if (!s->Start()) s->capture.Reset();
        }
        s->gain = d.gain;
      }
    }
    PublishStatus(outputs);
  }

  void PublishStatus(const std::map<std::wstring, std::unique_ptr<Output>> &outputs) {
    EncodableList list;
    for (auto &[id, o] : outputs) {
      EncodableMap m;
      m[EncodableValue("deviceId")] = EncodableValue(Narrow(id));
      m[EncodableValue("ok")] = EncodableValue(o->started);
      uint32_t apo_rate = 0;
      m[EncodableValue("micApoActive")] = EncodableValue(o->is_mic && o->MicApoActive(&apo_rate));
      m[EncodableValue("micApoRate")] = EncodableValue(static_cast<int32_t>(apo_rate));
      m[EncodableValue("error")] = EncodableValue(o->error);
      int ok = 0, failed = 0;
      std::string first_err;
      for (auto &[pid, s] : o->sources) {
        if (s->capture) ++ok;
        else {
          ++failed;
          if (first_err.empty()) first_err = s->error;
        }
      }
      m[EncodableValue("sources")] = EncodableValue(ok);
      m[EncodableValue("failedSources")] = EncodableValue(failed);
      m[EncodableValue("sourceError")] = EncodableValue(first_err);
      list.emplace_back(m);
    }
    std::lock_guard<std::mutex> g(lock_);
    status_ = EncodableValue(list);
  }

  std::set<std::wstring> wanted_;  // audio thread only: outputs from the config
  std::mutex lock_;
  DesiredConfig desired_;
  bool dirty_ = false;
  HANDLE wake_ = nullptr;
  std::atomic<bool> running_{false};
  EncodableValue status_ = EncodableValue(EncodableList{});
};

// A string argument of a method call's map, or null.
const std::string *StringArg(const EncodableMap *args, const char *key) {
  if (!args) return nullptr;
  auto it = args->find(EncodableValue(key));
  return it == args->end() ? nullptr : std::get_if<std::string>(&it->second);
}

void HandleMethodCall(const flutter::MethodCall<EncodableValue> &call,
                      std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto &method = call.method_name();
  if (method == "status") {
    result->Success(Engine::Get().Status());
    return;
  }
  if (method == "playClip") {
    // { pcm: Float32List (48 kHz stereo), sinks: ["mic:", "default:"|id],
    //   gains: [double per sink], tag?: str = "",
    //   mode?: "queue"|"replace"|"layer" = "queue", limit?: bool = false }
    const auto *args = std::get_if<EncodableMap>(call.arguments());
    const std::vector<float> *pcm = nullptr;
    const EncodableList *sinks = nullptr, *gains = nullptr;
    bool limit = false;
    if (args) {
      auto p = args->find(EncodableValue("pcm"));
      if (p != args->end()) pcm = std::get_if<std::vector<float>>(&p->second);
      auto s = args->find(EncodableValue("sinks"));
      if (s != args->end()) sinks = std::get_if<EncodableList>(&s->second);
      auto g = args->find(EncodableValue("gains"));
      if (g != args->end()) gains = std::get_if<EncodableList>(&g->second);
      auto l = args->find(EncodableValue("limit"));
      if (l != args->end()) {
        if (auto *b = std::get_if<bool>(&l->second)) limit = *b;
      }
    }
    if (!pcm || !sinks) {
      result->Error("ArgError", "pcm and sinks required");
      return;
    }
    const auto *tag_arg = StringArg(args, "tag");
    const std::string tag = tag_arg ? *tag_arg : std::string();
    ClipMode mode = ClipMode::Queue;
    if (const auto *m = StringArg(args, "mode")) {
      if (*m == "replace") mode = ClipMode::Replace;
      else if (*m == "layer") mode = ClipMode::Layer;
    }
    const size_t frames = pcm->size() / kChannels;
    for (size_t i = 0; i < sinks->size(); ++i) {
      auto *id = std::get_if<std::string>(&(*sinks)[i]);
      if (!id || id->empty()) continue;
      float gain = 1.0f;
      if (gains && i < gains->size()) {
        if (auto *d = std::get_if<double>(&(*gains)[i])) gain = static_cast<float>(*d);
      }
      g_clips.Add(Widen(*id), tag, pcm->data(), frames, gain, mode, limit);
    }
    Engine::Get().Kick();
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "stopClips") {
    // No arguments: everything. { tag } or { prefix }: only those clips.
    const auto *args = std::get_if<EncodableMap>(call.arguments());
    if (const auto *tag = StringArg(args, "tag")) g_clips.ClearTag(*tag);
    else if (const auto *prefix = StringArg(args, "prefix")) g_clips.ClearPrefix(*prefix);
    else g_clips.Clear();
    Engine::Get().Kick();
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "setClipGain") {
    // { tag: str, gain: double }: the level of that tag's clips, playing
    // and to come (see ClipStore::SetTagGain).
    const auto *args = std::get_if<EncodableMap>(call.arguments());
    const auto *tag = StringArg(args, "tag");
    double gain = 1.0;
    if (args) {
      auto g = args->find(EncodableValue("gain"));
      if (g != args->end()) {
        if (auto *d = std::get_if<double>(&g->second)) gain = *d;
      }
    }
    if (!tag) {
      result->Error("ArgError", "tag required");
      return;
    }
    g_clips.SetTagGain(*tag, static_cast<float>(std::clamp(gain, 0.0, 4.0)));
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "clipRemaining") {
    // Seconds left in the longest clip; { tag } or { prefix } narrows it.
    const auto *args = std::get_if<EncodableMap>(call.arguments());
    result->Success(EncodableValue(
        g_clips.Remaining(StringArg(args, "tag"), StringArg(args, "prefix"))));
    return;
  }
  if (method == "clipClock") {
    // { tag } -> the seconds of that clip heard at this moment (see
    // ClipStore::Heard), null when unknown.
    const auto *tag = StringArg(std::get_if<EncodableMap>(call.arguments()), "tag");
    double sec = 0;
    result->Success(tag && g_clips.Heard(*tag, &sec) ? EncodableValue(sec) : EncodableValue());
    return;
  }
  if (method == "clipStatus") {
    // { prefix } -> { tag: seconds left } of the clips playing.
    const auto *args = std::get_if<EncodableMap>(call.arguments());
    const auto *prefix = StringArg(args, "prefix");
    EncodableMap out;
    for (auto &[tag, left] : g_clips.Status(prefix ? *prefix : std::string())) {
      out[EncodableValue(tag)] = EncodableValue(left);
    }
    result->Success(EncodableValue(out));
    return;
  }
  if (method == "setConfig") {
    // { outputs: [ { deviceId: str, sources: [ { pid: int, gain: double } ] } ] }
    DesiredConfig cfg;
    const auto *args = std::get_if<EncodableMap>(call.arguments());
    if (args) {
      auto vg = args->find(EncodableValue("micVoiceGain"));
      if (vg != args->end()) {
        if (auto *d = std::get_if<double>(&vg->second)) {
          g_mic_voice_gain.store(static_cast<float>(*d));
        }
      }
      auto ml = args->find(EncodableValue("micLevel"));
      if (ml != args->end()) {
        if (auto *b = std::get_if<bool>(&ml->second)) g_mic_level.store(*b);
      }
      auto it = args->find(EncodableValue("outputs"));
      if (it != args->end()) {
        if (auto *outs = std::get_if<EncodableList>(&it->second)) {
          for (auto &ov : *outs) {
            auto *om = std::get_if<EncodableMap>(&ov);
            if (!om) continue;
            auto di = om->find(EncodableValue("deviceId"));
            if (di == om->end()) continue;
            auto *ds = std::get_if<std::string>(&di->second);
            if (!ds || ds->empty()) continue;
            auto &vec = cfg[Widen(*ds)];
            auto si = om->find(EncodableValue("sources"));
            if (si == om->end()) continue;
            if (auto *sl = std::get_if<EncodableList>(&si->second)) {
              for (auto &sv : *sl) {
                auto *sm = std::get_if<EncodableMap>(&sv);
                if (!sm) continue;
                DesiredSource d{0, 1.0f, L""};
                auto cd = sm->find(EncodableValue("captureDeviceId"));
                if (cd != sm->end()) {
                  if (auto *cs = std::get_if<std::string>(&cd->second)) {
                    if (!cs->empty()) {
                      d.capture_device = Widen(*cs);
                      d.pid = kMicSourceKey;
                    }
                  }
                }
                auto p = sm->find(EncodableValue("pid"));
                if (p != sm->end() && d.capture_device.empty()) {
                  if (auto *i = std::get_if<int32_t>(&p->second)) d.pid = *i;
                  else if (auto *j = std::get_if<int64_t>(&p->second))
                    d.pid = static_cast<DWORD>(*j);
                }
                auto gn = sm->find(EncodableValue("gain"));
                if (gn != sm->end()) {
                  if (auto *g = std::get_if<double>(&gn->second))
                    d.gain = static_cast<float>(*g);
                }
                if (d.pid != 0) vec.push_back(d);
              }
            }
          }
        }
      }
    }
    Engine::Get().SetConfig(std::move(cfg));
    result->Success(EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

}  // namespace

bool ClipHeardSeconds(const std::string &tag, double *seconds) {
  return g_clips.Heard(tag, seconds);
}

void RegisterStreamEngineChannel(flutter::BinaryMessenger *messenger) {
  static std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "v4w/stream", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}
