#include "note_core.h"

#include <audioclient.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <wrl/client.h>
#include <wrl/implements.h>

#include <algorithm>
#include <cmath>

using Microsoft::WRL::ComPtr;

namespace {

constexpr int kChannels = 2;
constexpr float kPi = 3.14159265f;
constexpr int kStealFade = NoteMixer::kRate * 2 / 1000;   // a voice given away
constexpr int kSoloFade = NoteMixer::kRate * 8 / 1000;    // cut by the next kick
constexpr int kAgainFade = NoteMixer::kRate * 30 / 1000;  // the same key again
constexpr int kOverFade = NoteMixer::kRate * 15 / 1000;   // held sound -> tap
constexpr int kEndFade = NoteMixer::kRate * 2 / 1000;     // the end of a sound
constexpr float kCeiling = 0.9f;

int64_t Now() {
  LARGE_INTEGER t;
  QueryPerformanceCounter(&t);
  return t.QuadPart;
}

double SecondsPerTick() {
  LARGE_INTEGER f;
  QueryPerformanceFrequency(&f);
  return 1.0 / static_cast<double>(f.QuadPart);
}

int Frames(int ms) { return std::max(0, ms) * (NoteMixer::kRate / 1000); }

}  // namespace

// ---------------------------------------------------------------------------
// The mixer: the window's side.
// ---------------------------------------------------------------------------
NoteMixer::NoteMixer() : qpc_sec_(SecondsPerTick()) {}

void NoteMixer::Load(int id, std::vector<float> pcm) {
  auto s = std::make_unique<NoteSample>();
  s->data = std::move(pcm);
  s->frames = s->data.size() / kChannels;
  Unload(id);
  samples_[id] = std::move(s);
}

void NoteMixer::Unload(int id) {
  auto it = samples_.find(id);
  if (it != samples_.end()) {
    dying_.push_back(std::move(it->second));
    samples_.erase(it);
  }
  Sweep();
}

void NoteMixer::UnloadAll() {
  for (auto &[id, s] : samples_) dying_.push_back(std::move(s));
  samples_.clear();
  Sweep();
}

void NoteMixer::Sweep() {
  dying_.erase(std::remove_if(dying_.begin(), dying_.end(),
                              [](const std::unique_ptr<NoteSample> &s) {
                                return s->uses.load(std::memory_order_acquire) == 0;
                              }),
               dying_.end());
}

bool NoteMixer::Push(const Command &c) {
  const uint32_t tail = tail_.load(std::memory_order_relaxed);
  if (tail - head_.load(std::memory_order_acquire) >= kQueue) return false;
  queue_[tail % kQueue] = c;
  tail_.store(tail + 1, std::memory_order_release);
  return true;
}

bool NoteMixer::On(const NoteStart &n) {
  const auto it = samples_.find(n.id);
  if (it == samples_.end() || it->second->frames == 0) return false;
  Command c;
  c.type = Command::kOn;
  c.key = n.key;
  c.sample = it->second.get();
  const auto tap = samples_.find(n.tap_id);
  if (tap != samples_.end() && n.tap_ms > 0) {
    c.tap = tap->second.get();
    c.tap_sec = n.tap_ms / 1000.0;
  }
  c.gain = std::clamp(n.gain, 0.0f, 4.0f);
  c.min_frames = Frames(n.min_ms);
  c.solo = n.solo;
  c.time = Now();
  c.sample->uses.fetch_add(1);
  if (c.tap) c.tap->uses.fetch_add(1);
  if (Push(c)) return true;
  c.sample->uses.fetch_sub(1);
  if (c.tap) c.tap->uses.fetch_sub(1);
  return false;
}

void NoteMixer::Off(int key, int fade_ms) {
  Command c;
  c.type = Command::kOff;
  c.key = key;
  c.fade = std::max(kStealFade, Frames(fade_ms));
  c.time = Now();
  Push(c);
}

void NoteMixer::AllOff(int fade_ms) {
  Command c;
  c.type = Command::kAllOff;
  c.fade = std::max(kStealFade, Frames(fade_ms));
  Push(c);
}

// ---------------------------------------------------------------------------
// The mixer: the audio thread's side.
// ---------------------------------------------------------------------------
void NoteMixer::End(Voice &v) {
  if (v.sample) v.sample->uses.fetch_sub(1, std::memory_order_release);
  if (v.tap) v.tap->uses.fetch_sub(1, std::memory_order_release);
  v = Voice();
}

// `v` fades out over `frames` from its place `at` on (never slower or later
// than it already does), from the level it has there.
void NoteMixer::Fade(Voice &v, int frames, int64_t at) {
  if (v.fade_pos >= 0) {
    if (v.fade_len - v.fade_pos <= frames) return;
    v.fade_from *= 0.5f + 0.5f * std::cos(kPi * v.fade_pos / v.fade_len);
    v.fade_pos = 0;
    v.fade_len = frames;
    return;
  }
  if (v.fade_at >= 0) at = std::min(at, v.fade_at);
  v.fade_at = std::max(at, v.pos);
  v.fade_len = frames;
}

void NoteMixer::Start(const Command &c) {
  int live = 0;
  Voice *slot = nullptr, *oldest = nullptr;
  for (auto &v : voices_) {
    if (!v.sample) {
      if (!slot) slot = &v;
      continue;
    }
    if (c.solo && v.solo) Fade(v, kSoloFade, v.pos);
    else if (v.key == c.key) Fade(v, kAgainFade, v.pos);
    if (v.fade_pos >= 0 || v.fade_at == v.pos) continue;  // already going
    ++live;
    // The first to go: one whose key is up, then the oldest.
    if (!oldest || v.released > oldest->released ||
        (v.released == oldest->released && v.order < oldest->order)) {
      oldest = &v;
    }
  }
  if (live >= kMaxVoices && oldest) Fade(*oldest, kStealFade, oldest->pos);
  if (!slot) {
    // (All of them, the fading ones too: the oldest stops here.)
    slot = &*std::min_element(voices_.begin(), voices_.end(),
                              [](const Voice &a, const Voice &b) { return a.order < b.order; });
    End(*slot);
  }
  Voice v;
  v.sample = c.sample;
  v.tap = c.tap;
  v.key = c.key;
  v.gain = c.gain;
  v.min_frames = c.min_frames;
  v.tap_sec = c.tap_sec;
  v.solo = c.solo;
  v.time = c.time;
  v.order = ++order_;
  *slot = v;
}

void NoteMixer::Run(const Command &c, int64_t now, double lead) {
  switch (c.type) {
    case Command::kOn:
      Start(c);
      if (now) latency_ms_.store(1000 * ((now - c.time) * qpc_sec_ + lead));
      started_.fetch_add(1);
      break;
    case Command::kOff: {
      // The newest note of that key still held.
      Voice *v = nullptr;
      for (auto &x : voices_) {
        if (x.sample && x.key == c.key && !x.released && (!v || x.order > v->order)) v = &x;
      }
      if (!v) break;
      v->released = true;
      if (v->tap && (c.time - v->time) * qpc_sec_ < v->tap_sec) v->over = 0;
      else Fade(*v, c.fade, v->min_frames);
      break;
    }
    case Command::kAllOff:
      for (auto &x : voices_) {
        if (!x.sample) continue;
        x.released = true;
        Fade(x, c.fade, x.pos);
      }
      break;
  }
}

// Adds the next n frames of `v`; false once it is over.
bool NoteMixer::Mix(Voice &v, float *out, uint32_t n) {
  // A sound's value at the voice's place, its last 2 ms faded: one that is
  // cut off still never clicks.
  const auto at = [&v](const NoteSample *s, float *l, float *r) {
    const int64_t left = static_cast<int64_t>(s->frames) - v.pos;
    if (left <= 0) {
      *l = *r = 0;
      return;
    }
    const float g = left < kEndFade ? static_cast<float>(left) / kEndFade : 1.0f;
    *l = s->data[2 * static_cast<size_t>(v.pos)] * g;
    *r = s->data[2 * static_cast<size_t>(v.pos) + 1] * g;
  };
  for (uint32_t f = 0; f < n; ++f) {
    const bool over = v.over >= kOverFade;
    if (v.pos >= static_cast<int64_t>((over ? v.tap : v.sample)->frames) &&
        (over || v.over < 0)) {
      return false;
    }
    float l, r;
    if (over) {
      at(v.tap, &l, &r);
    } else {
      at(v.sample, &l, &r);
      if (v.over >= 0) {
        float tl, tr;
        at(v.tap, &tl, &tr);
        const float x = static_cast<float>(v.over) / kOverFade;
        const float w = x * x * (3 - 2 * x);
        l += (tl - l) * w;
        r += (tr - r) * w;
        ++v.over;
      }
    }
    float g = v.gain;
    if (v.fade_pos < 0 && v.fade_at >= 0 && v.pos >= v.fade_at) v.fade_pos = 0;
    if (v.fade_pos >= 0) {
      if (v.fade_pos >= v.fade_len) return false;
      g *= v.fade_from * (0.5f + 0.5f * std::cos(kPi * v.fade_pos / v.fade_len));
      ++v.fade_pos;
    }
    out[2 * f] += l * g;
    out[2 * f + 1] += r * g;
    ++v.pos;
  }
  return true;
}

void NoteMixer::Render(float *out, uint32_t n, int64_t now, double lead) {
  uint32_t head = head_.load(std::memory_order_relaxed);
  const uint32_t tail = tail_.load(std::memory_order_acquire);
  for (; head != tail; ++head) {
    Run(queue_[head % kQueue], now, lead);
    head_.store(head + 1, std::memory_order_release);
  }
  std::fill(out, out + static_cast<size_t>(n) * kChannels, 0.0f);
  int live = 0;
  for (auto &v : voices_) {
    if (!v.sample) continue;
    if (Mix(v, out, n)) ++live;
    else End(v);
  }
  voices_now_.store(live);
  // The level glides (about 10 ms), then a limiter as the clips have it: it
  // never goes over its ceiling, and lets go over 100 ms.
  const float target = gain_target_.load();
  if (gain_ < 0) gain_ = target;
  constexpr float kRelease = 1.0f / (0.1f * kRate);
  for (uint32_t f = 0; f < n; ++f) {
    gain_ += (target - gain_) * 0.002f;
    float &l = out[2 * f], &r = out[2 * f + 1];
    l *= gain_;
    r *= gain_;
    const float peak = std::max(std::fabs(l), std::fabs(r));
    if (peak * limit_ > kCeiling) limit_ = kCeiling / peak;
    else limit_ += (1.0f - limit_) * kRelease;
    l *= limit_;
    r *= limit_;
  }
}

void NoteMixer::Discard() {
  uint32_t head = head_.load(std::memory_order_relaxed);
  const uint32_t tail = tail_.load(std::memory_order_acquire);
  for (; head != tail; ++head) {
    const Command &c = queue_[head % kQueue];
    if (c.sample) c.sample->uses.fetch_sub(1, std::memory_order_release);
    if (c.tap) c.tap->uses.fetch_sub(1, std::memory_order_release);
    head_.store(head + 1, std::memory_order_release);
  }
  for (auto &v : voices_) {
    if (v.sample) End(v);
  }
  voices_now_.store(0);
}

// ---------------------------------------------------------------------------
// The output stream.
// ---------------------------------------------------------------------------
namespace {

// Tells the audio thread that the default playback device changed.
class DefaultWatch
    : public Microsoft::WRL::RuntimeClass<
          Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, IMMNotificationClient> {
 public:
  DefaultWatch(std::atomic<bool> *changed, HANDLE wake) : changed_(changed), wake_(wake) {}

  STDMETHOD(OnDefaultDeviceChanged)(EDataFlow flow, ERole role, LPCWSTR) override {
    if (flow == eRender && role == eConsole) {
      changed_->store(true);
      SetEvent(wake_);
    }
    return S_OK;
  }
  STDMETHOD(OnDeviceStateChanged)(LPCWSTR, DWORD) override { return S_OK; }
  STDMETHOD(OnDeviceAdded)(LPCWSTR) override { return S_OK; }
  STDMETHOD(OnDeviceRemoved)(LPCWSTR) override { return S_OK; }
  STDMETHOD(OnPropertyValueChanged)(LPCWSTR, const PROPERTYKEY) override { return S_OK; }

 private:
  std::atomic<bool> *changed_;
  HANDLE wake_;
};

// avrt.dll loaded dynamically to keep the runner's link line unchanged.
HANDLE ProAudio() {
  using Fn = HANDLE(WINAPI *)(LPCWSTR, LPDWORD);
  static Fn fn = reinterpret_cast<Fn>(
      GetProcAddress(LoadLibraryW(L"avrt.dll"), "AvSetMmThreadCharacteristicsW"));
  DWORD idx = 0;
  return fn ? fn(L"Pro Audio", &idx) : nullptr;
}
void EndProAudio(HANDLE h) {
  using Fn = BOOL(WINAPI *)(HANDLE);
  static Fn fn = reinterpret_cast<Fn>(
      GetProcAddress(LoadLibraryW(L"avrt.dll"), "AvRevertMmThreadCharacteristics"));
  if (fn && h) fn(h);
}

struct EventHandle {
  HANDLE h = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  ~EventHandle() {
    if (h) CloseHandle(h);
  }
};

}  // namespace

NoteEngine::NoteEngine() {
  wake_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  opened_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  done_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
}

NoteEngine::~NoteEngine() {
  Close();
  if (thread_.joinable()) thread_.join();
  CloseHandle(wake_);
  CloseHandle(opened_);
  CloseHandle(done_);
}

bool NoteEngine::Open() {
  if (thread_.joinable()) {
    if (run_.load()) return ok_.load();
    // (Closed while its device hung: only again once that thread is gone.)
    if (WaitForSingleObject(done_, 0) != WAIT_OBJECT_0) return false;
    thread_.join();
    mixer_.Discard();
  }
  ResetEvent(opened_);
  ResetEvent(done_);
  run_.store(true);
  ok_.store(true);
  thread_ = std::thread([this] { Run(); });
  // Opening takes about 35 ms. A device that is slower (Bluetooth waking
  // up) goes on opening after this.
  WaitForSingleObject(opened_, 250);
  return ok_.load();
}

void NoteEngine::Close() {
  if (!thread_.joinable()) return;
  mixer_.AllOff(8);
  run_.store(false);
  SetEvent(wake_);
  // (A device that hangs doesn't take the window with it.)
  if (WaitForSingleObject(done_, 1000) != WAIT_OBJECT_0) return;
  thread_.join();
  mixer_.Discard();
  mixer_.Sweep();
}

void NoteEngine::Reopen() {
  changed_.store(true);
  SetEvent(wake_);
}

void NoteEngine::Run() {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HANDLE task = ProAudio();
  while (run_.load()) {
    if (Play()) continue;
    // No device: nothing can be heard. Try again in a moment.
    ok_.store(false);
    lead_ms_.store(0);
    SetEvent(opened_);
    mixer_.Discard();
    if (run_.load()) WaitForSingleObject(wake_, 500);
  }
  lead_ms_.store(0);
  EndProAudio(task);
  if (SUCCEEDED(com)) CoUninitialize();
  SetEvent(done_);
}

bool NoteEngine::Play() {
  changed_.store(false);
  ComPtr<IMMDeviceEnumerator> en;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&en)))) {
    return false;
  }
  // (From before the device is looked up: a change in between counts.)
  auto watch = Microsoft::WRL::Make<DefaultWatch>(&changed_, wake_);
  struct Watching {
    IMMDeviceEnumerator *en;
    IMMNotificationClient *w;
    ~Watching() { en->UnregisterEndpointNotificationCallback(w); }
  };
  en->RegisterEndpointNotificationCallback(watch.Get());
  Watching watching{en.Get(), watch.Get()};

  ComPtr<IMMDevice> dev;
  ComPtr<IAudioClient> client;
  if (FAILED(en->GetDefaultAudioEndpoint(eRender, eConsole, &dev)) ||
      FAILED(dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                           reinterpret_cast<void **>(client.GetAddressOf())))) {
    return false;
  }
  WAVEFORMATEXTENSIBLE fmt = {};
  fmt.Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
  fmt.Format.nChannels = kChannels;
  fmt.Format.nSamplesPerSec = NoteMixer::kRate;
  fmt.Format.wBitsPerSample = 32;
  fmt.Format.nBlockAlign = kChannels * 4;
  fmt.Format.nAvgBytesPerSec = NoteMixer::kRate * fmt.Format.nBlockAlign;
  fmt.Format.cbSize = sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX);
  fmt.Samples.wValidBitsPerSample = 32;
  fmt.dwChannelMask = SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT;
  fmt.SubFormat = KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
  EventHandle tick;
  ComPtr<IAudioRenderClient> render;
  ComPtr<IAudioClock> clock;
  UINT32 buffer = 0;
  UINT64 clock_hz = 0;
  if (FAILED(client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                                AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                                    AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                    AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                                200000 /* 20 ms */, 0, &fmt.Format, nullptr)) ||
      FAILED(client->SetEventHandle(tick.h)) || FAILED(client->GetBufferSize(&buffer)) ||
      FAILED(client->GetService(IID_PPV_ARGS(&render))) ||
      FAILED(client->GetService(IID_PPV_ARGS(&clock))) ||
      FAILED(clock->GetFrequency(&clock_hz)) || clock_hz == 0) {
    return false;
  }
  REFERENCE_TIME period_time = 0;
  client->GetDevicePeriod(&period_time, nullptr);
  if (period_time <= 0) period_time = 100000;
  const UINT32 period = std::clamp<UINT32>(
      static_cast<UINT32>((period_time * NoteMixer::kRate + 9999999) / 10000000), 48, buffer);
  // One period ahead of the device; two on a PC that can't keep that up.
  UINT32 target = period;

  BYTE *data = nullptr;
  int64_t written = 0;
  if (SUCCEEDED(render->GetBuffer(target, &data))) {
    render->ReleaseBuffer(target, AUDCLNT_BUFFERFLAGS_SILENT);
    written = target;
  }
  if (FAILED(client->Start())) return false;
  struct Stopping {
    IAudioClient *c;
    ~Stopping() { c->Stop(); }
  } stopping{client.Get()};

  const double tick_sec = SecondsPerTick();
  const HANDLE events[2] = {tick.h, wake_};
  int silent = 0, late = 0;
  int64_t last = Now(), late_from = last;
  opened_n_.fetch_add(1);
  ok_.store(true);
  bool closing = false;
  int last_blocks = 0;
  while (true) {
    const DWORD w = WaitForMultipleObjects(2, events, FALSE, 200);
    if (changed_.load()) return true;
    if (!run_.load() && !closing) closing = true;
    if (w == WAIT_TIMEOUT) {
      // (The device stopped asking: open it again.)
      if (closing || ++silent >= 5) return true;
      continue;
    }
    if (w != WAIT_OBJECT_0) continue;
    silent = 0;
    UINT32 pad = 0;
    if (FAILED(client->GetCurrentPadding(&pad))) return true;
    const int64_t now = Now();
    if (!closing && pad == 0 && (now - last) * tick_sec * NoteMixer::kRate > 1.7 * period) {
      late_.fetch_add(1);
      if ((now - late_from) * tick_sec > 10) {
        late = 0;
        late_from = now;
      }
      if (++late >= 3) target = std::min(buffer, 2 * period);
    }
    last = now;
    if (pad >= target) continue;
    const UINT32 n = target - pad;
    // Where the speaker is: how long until this block is heard.
    UINT64 pos = 0, at = 0;
    double lead = 0;
    if (SUCCEEDED(clock->GetPosition(&pos, &at))) {
      const double heard = static_cast<double>(pos) / clock_hz +
                           (now * tick_sec - static_cast<double>(at) * 1e-7);
      lead = static_cast<double>(written) / NoteMixer::kRate - heard;
      const double was = lead_ms_.load();
      lead_ms_.store(was > 0 ? was + (1000 * lead - was) * 0.05 : 1000 * lead);
    }
    if (FAILED(render->GetBuffer(n, &data))) return true;
    mixer_.Render(reinterpret_cast<float *>(data), n, now, lead);
    render->ReleaseBuffer(n, 0);
    written += n;
    SetEvent(opened_);
    // (A device with a short period takes more than one block for the fade.)
    if (closing && (mixer_.Voices() == 0 || ++last_blocks > 20)) {
      // The notes have faded out; the last block is heard before the stop.
      Sleep(static_cast<DWORD>(std::clamp(1000 * lead, 0.0, 60.0)) + 1000 * n / NoteMixer::kRate + 1);
      return true;
    }
  }
}
