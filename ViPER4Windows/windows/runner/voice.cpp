#include "voice.h"

#include "../../../ViPER4WindowsAPO/SharedParams.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <audioclient.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include <mmreg.h>
#include <sddl.h>
#include <wrl/client.h>

#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#pragma comment(lib, "ole32.lib")

using Microsoft::WRL::ComPtr;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

HANDLE g_map = nullptr;
uint8_t *g_base = nullptr;
std::string g_error;

V4WVoiceHeader *Hdr() { return reinterpret_cast<V4WVoiceHeader *>(g_base); }

std::wstring Widen(const std::string &s) {
  if (s.empty()) return {};
  int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

bool OpenShm() {
  if (g_base) return true;
  // Everyone + LocalService (audiodg) need access; low integrity label so
  // the audio engine can open it.
  PSECURITY_DESCRIPTOR sd = nullptr;
  ConvertStringSecurityDescriptorToSecurityDescriptorW(
      L"D:(A;;GA;;;WD)(A;;GA;;;BA)(A;;GA;;;SY)(A;;GA;;;LS)S:(ML;;NW;;;LW)", SDDL_REVISION_1,
      &sd, nullptr);
  SECURITY_ATTRIBUTES sa{sizeof(sa), sd, FALSE};
  g_map = CreateFileMappingW(INVALID_HANDLE_VALUE, sd ? &sa : nullptr, PAGE_READWRITE, 0,
                             kVoiceShmSize, VIPER_VOICE_SHM_NAME);
  const DWORD err = GetLastError();
  if (sd) LocalFree(sd);
  if (!g_map) {
    g_error = "CreateFileMapping failed: " + std::to_string(err);
    return false;
  }
  const bool existed = err == ERROR_ALREADY_EXISTS;
  g_base = static_cast<uint8_t *>(MapViewOfFile(g_map, FILE_MAP_ALL_ACCESS, 0, 0, kVoiceShmSize));
  if (!g_base) {
    g_error = "MapViewOfFile failed: " + std::to_string(GetLastError());
    CloseHandle(g_map);
    g_map = nullptr;
    return false;
  }
  auto *h = Hdr();
  if (!existed || h->magic != VIPER_SHM_MAGIC || h->version != kVoiceVersion) {
    // Fresh: everything off until the app sends its settings.
    memset(g_base, 0, kVoiceHeaderSize);
    h->ns_amount = 1.0f;
    h->comp_ratio = 3.0f;
    h->mon_capacity = kVoiceMonitorCapacity;
    h->magic = VIPER_SHM_MAGIC;
    h->version = kVoiceVersion;
  }
  return true;
}

double Num(const EncodableMap &m, const char *k, double def) {
  auto it = m.find(EncodableValue(k));
  if (it == m.end()) return def;
  if (auto *d = std::get_if<double>(&it->second)) return *d;
  if (auto *i = std::get_if<int32_t>(&it->second)) return *i;
  if (auto *l = std::get_if<int64_t>(&it->second)) return static_cast<double>(*l);
  return def;
}

bool Flag(const EncodableMap &m, const char *k, bool def) {
  auto it = m.find(EncodableValue(k));
  if (it == m.end()) return def;
  if (auto *b = std::get_if<bool>(&it->second)) return *b;
  return def;
}

std::string Str(const EncodableMap &m, const char *k) {
  auto it = m.find(EncodableValue(k));
  if (it == m.end()) return {};
  if (auto *s = std::get_if<std::string>(&it->second)) return *s;
  return {};
}

// ---------------------------------------------------------------- monitor

class Monitor {
 public:
  ~Monitor() { Stop(); }

  void Start(const std::wstring &device_id, const std::wstring &mic_id, float gain) {
    gain_.store(gain);
    if (thread_.joinable() && device_id == device_id_ && mic_id == mic_id_) return;
    Stop();
    device_id_ = device_id;
    mic_id_ = mic_id;
    run_.store(true);
    thread_ = std::thread([this] { Loop(); });
  }

  void Stop() {
    run_.store(false);
    if (thread_.joinable()) thread_.join();
    running_.store(false);
  }

  void SetGain(float g) { gain_.store(g); }
  bool Running() const { return running_.load(); }
  std::string Error() {
    std::lock_guard<std::mutex> l(mu_);
    return error_;
  }

 private:
  void SetError(const std::string &e) {
    std::lock_guard<std::mutex> l(mu_);
    error_ = e;
  }

  void Loop() {
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    while (run_.load()) {
      if (!RunOnce()) {
        running_.store(false);
        for (int i = 0; i < 10 && run_.load(); ++i) Sleep(100);  // retry in 1 s
      }
    }
    CoUninitialize();
  }

  // Plays until stopped or something fails (device gone, rate changed).
  bool RunOnce() {
    auto *h = Hdr();
    if (!h) return false;
    const UINT32 rate = h->mon_rate ? h->mon_rate : (h->apo_rate ? h->apo_rate : 48000);

    ComPtr<IMMDeviceEnumerator> en;
    if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                                IID_PPV_ARGS(&en)))) {
      SetError("No audio device enumerator");
      return false;
    }
    ComPtr<IMMDevice> dev;
    HRESULT hr = device_id_.empty() ? en->GetDefaultAudioEndpoint(eRender, eConsole, &dev)
                                    : en->GetDevice(device_id_.c_str(), &dev);
    if (FAILED(hr)) {
      SetError("Output device not found");
      return false;
    }
    ComPtr<IAudioClient> client;
    if (FAILED(dev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                             reinterpret_cast<void **>(client.GetAddressOf())))) {
      SetError("Can't open the output device");
      return false;
    }
    WAVEFORMATEXTENSIBLE fmt{};
    fmt.Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
    fmt.Format.nChannels = 2;
    fmt.Format.nSamplesPerSec = rate;
    fmt.Format.wBitsPerSample = 32;
    fmt.Format.nBlockAlign = 8;
    fmt.Format.nAvgBytesPerSec = rate * 8;
    fmt.Format.cbSize = sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX);
    fmt.Samples.wValidBitsPerSample = 32;
    fmt.dwChannelMask = SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT;
    fmt.SubFormat = KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
                            AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM |
                                AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                            200000, 0, &fmt.Format, nullptr);
    if (FAILED(hr)) {
      SetError("Output device refused the stream");
      return false;
    }
    HANDLE ev = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    client->SetEventHandle(ev);
    ComPtr<IAudioRenderClient> render;
    UINT32 buf_frames = 0;
    client->GetBufferSize(&buf_frames);
    if (FAILED(client->GetService(IID_PPV_ARGS(&render))) || FAILED(client->Start())) {
      CloseHandle(ev);
      SetError("Output device refused the stream");
      return false;
    }
    SetError("");
    running_.store(true);

    // Keep the microphone open (data is discarded): the ViPER Mic driver only
    // runs while something records, and it is what fills the monitor ring.
    ComPtr<IMMDevice> mic;
    ComPtr<IAudioClient> mic_client;
    ComPtr<IAudioCaptureClient> mic_capture;
    if (SUCCEEDED(mic_id_.empty() ? en->GetDefaultAudioEndpoint(eCapture, eConsole, &mic)
                                  : en->GetDevice(mic_id_.c_str(), &mic)) &&
        SUCCEEDED(mic->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                                reinterpret_cast<void **>(mic_client.GetAddressOf())))) {
      WAVEFORMATEX *mix = nullptr;
      if (SUCCEEDED(mic_client->GetMixFormat(&mix)) &&
          SUCCEEDED(mic_client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 200000, 0, mix, nullptr)) &&
          SUCCEEDED(mic_client->GetService(IID_PPV_ARGS(&mic_capture)))) {
        mic_client->Start();
      } else {
        mic_capture.Reset();
      }
      if (mix) CoTaskMemFree(mix);
    }
    if (!mic_capture) SetError("Can't open the microphone (Windows privacy settings?)");

    const auto *ring = reinterpret_cast<const float *>(g_base + kVoiceHeaderSize);
    const uint32_t cap = kVoiceMonitorCapacity;
    const int64_t target = rate * 30 / 1000;   // ~30 ms behind the APO
    const int64_t too_far = rate * 200 / 1000;
    int64_t read = -1;
    bool ok = true;
    while (run_.load()) {
      WaitForSingleObject(ev, 200);
      if (h->mon_rate && h->mon_rate != rate) break;  // microphone rate changed
      if (mic_capture) {
        UINT32 packet = 0;
        while (SUCCEEDED(mic_capture->GetNextPacketSize(&packet)) && packet > 0) {
          BYTE *d = nullptr;
          UINT32 got = 0;
          DWORD flags = 0;
          if (FAILED(mic_capture->GetBuffer(&d, &got, &flags, nullptr, nullptr))) break;
          mic_capture->ReleaseBuffer(got);
        }
      }
      UINT32 pad = 0;
      if (FAILED(client->GetCurrentPadding(&pad))) {
        ok = false;
        break;
      }
      const UINT32 n = buf_frames - pad;
      if (n == 0) continue;
      BYTE *data = nullptr;
      if (FAILED(render->GetBuffer(n, &data))) {
        ok = false;
        break;
      }
      auto *out = reinterpret_cast<float *>(data);
      const int64_t w = h->mon_write_pos;
      const bool fresh = GetTickCount64() - h->apo_heartbeat < 500;
      if (read < 0 || w - read < n || w - read > too_far) read = w - target - n;
      const float g = gain_.load();
      for (UINT32 f = 0; f < n; ++f) {
        float s = 0;
        if (fresh && read >= 0 && read < w) s = ring[read % cap] * g;
        if (read >= 0) ++read;
        out[2 * f] = s;
        out[2 * f + 1] = s;
      }
      render->ReleaseBuffer(n, 0);
    }
    client->Stop();
    if (mic_client) mic_client->Stop();
    CloseHandle(ev);
    running_.store(false);
    if (!ok) SetError("The output device stopped");
    return ok;
  }

  std::thread thread_;
  std::atomic<bool> run_{false};
  std::atomic<bool> running_{false};
  std::atomic<float> gain_{1.0f};
  std::wstring device_id_;
  std::wstring mic_id_;  // kept open so the Mic driver runs; empty = default
  std::mutex mu_;
  std::string error_;
};

Monitor g_monitor;

void HandleMethodCall(const flutter::MethodCall<EncodableValue> &call,
                      std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto &method = call.method_name();
  const auto *args = std::get_if<EncodableMap>(call.arguments());

  if (!OpenShm()) {
    result->Error("Voice", g_error);
    return;
  }
  auto *h = Hdr();

  if (method == "status") {
    const ULONGLONG now = GetTickCount64();
    EncodableMap m;
    m[EncodableValue("apoActive")] = EncodableValue(h->apo_heartbeat != 0 &&
                                                    now - h->apo_heartbeat < 1500);
    m[EncodableValue("rate")] = EncodableValue(static_cast<int32_t>(h->apo_rate));
    m[EncodableValue("channels")] = EncodableValue(static_cast<int32_t>(h->apo_channels));
    m[EncodableValue("inPeak")] = EncodableValue(static_cast<double>(h->in_peak));
    m[EncodableValue("outPeak")] = EncodableValue(static_cast<double>(h->out_peak));
    m[EncodableValue("vad")] = EncodableValue(static_cast<double>(h->vad));
    m[EncodableValue("gateGain")] = EncodableValue(static_cast<double>(h->gate_gain));
    m[EncodableValue("compGr")] = EncodableValue(static_cast<double>(h->comp_gr_db));
    m[EncodableValue("nsActive")] = EncodableValue(h->ns_active != 0);
    m[EncodableValue("talking")] = EncodableValue(h->talking != 0);
    m[EncodableValue("monitorRunning")] = EncodableValue(g_monitor.Running());
    m[EncodableValue("monitorError")] = EncodableValue(g_monitor.Error());
    result->Success(EncodableValue(m));
    return;
  }
  if (!args) {
    result->Error("ArgError", "expected map arguments");
    return;
  }
  if (method == "setParams") {
    h->enabled = Flag(*args, "enabled", false) ? 1 : 0;
    h->ns_enabled = Flag(*args, "ns", false) ? 1 : 0;
    h->ns_amount = static_cast<float>(Num(*args, "nsAmount", 1.0));
    h->ns_isolate = Flag(*args, "nsIsolate", true) ? 1 : 0;
    h->gate_enabled = Flag(*args, "gate", false) ? 1 : 0;
    h->gate_threshold_db = static_cast<float>(Num(*args, "gateThreshold", -45));
    h->comp_enabled = Flag(*args, "comp", false) ? 1 : 0;
    h->comp_threshold_db = static_cast<float>(Num(*args, "compThreshold", -20));
    h->comp_ratio = static_cast<float>(Num(*args, "compRatio", 3));
    h->comp_makeup_db = static_cast<float>(Num(*args, "compMakeup", 6));
    h->eq_enabled = Flag(*args, "eq", false) ? 1 : 0;
    h->eq_lowcut_hz = static_cast<float>(Num(*args, "lowCut", 80));
    h->eq_bass_db = static_cast<float>(Num(*args, "bass", 0));
    h->eq_presence_db = static_cast<float>(Num(*args, "presence", 0));
    h->eq_air_db = static_cast<float>(Num(*args, "air", 0));
    h->out_gain_db = static_cast<float>(Num(*args, "outGain", 0));
    // 2.10 voice changer
    h->fx_enabled = Flag(*args, "fxOn", false) ? 1 : 0;
    h->fx_pitch = static_cast<float>(Num(*args, "fxPitch", 0));
    h->fx_ring_hz = static_cast<float>(Num(*args, "fxRingHz", 0));
    h->fx_ring_mix = static_cast<float>(Num(*args, "fxRingMix", 1));
    h->fx_wobble = static_cast<float>(Num(*args, "fxWobble", 0));
    h->fx_crush = static_cast<float>(Num(*args, "fxCrush", 0));
    h->fx_band = static_cast<uint32_t>(Num(*args, "fxBand", 0));
    h->fx_drive = static_cast<float>(Num(*args, "fxDrive", 0));
    h->fx_echo_ms = static_cast<float>(Num(*args, "fxEchoMs", 0));
    h->fx_echo_fb = static_cast<float>(Num(*args, "fxEchoFb", 0.3));
    h->fx_echo_mix = static_cast<float>(Num(*args, "fxEchoMix", 0.4));
    h->fx_reverb = static_cast<float>(Num(*args, "fxReverb", 0));
    h->fx_dry = static_cast<float>(Num(*args, "fxDry", 0));
    h->fx_gain_db = static_cast<float>(Num(*args, "fxGain", 0));
    MemoryBarrier();
    h->params_seq = h->params_seq + 1;
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "setMonitor") {
    const bool on = Flag(*args, "enabled", false);
    const float gain = static_cast<float>(Num(*args, "volume", 1.0));
    h->monitor_enabled = on ? 1 : 0;
    if (on) {
      g_monitor.Start(Widen(Str(*args, "deviceId")), Widen(Str(*args, "micId")), gain);
    } else {
      g_monitor.Stop();
    }
    result->Success(EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

}  // namespace

void RegisterVoiceChannel(flutter::BinaryMessenger *messenger) {
  static std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "v4w/voice", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}
