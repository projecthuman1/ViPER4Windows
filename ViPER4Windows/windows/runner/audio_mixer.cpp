#include "audio_mixer.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <audiopolicy.h>
#include <endpointvolume.h>
#include <inspectable.h>
#include <propsys.h>
#include <mmdeviceapi.h>
#include <roapi.h>
#include <shellapi.h>
#include <winstring.h>
#include <wrl/client.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "runtimeobject.lib")
#pragma comment(lib, "version.lib")
#pragma comment(lib, "shell32.lib")

using Microsoft::WRL::ComPtr;
using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

// PKEY_Device_FriendlyName (defined locally to avoid the devpkey header's
// DEFINE_PROPERTYKEY / initguid ordering requirements).
constexpr PROPERTYKEY kPkeyDeviceFriendlyName = {
    {0xa45c254e, 0xdf1c, 0x4efd, {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}}, 14};

// ---------------------------------------------------------------------------
// Undocumented per-app default endpoint API (Windows 10 1803+). Same interface
// EarTrumpet uses; layout below matches Windows 10 21H2+ / Windows 11.
// ---------------------------------------------------------------------------
MIDL_INTERFACE("ab3d4648-e242-459f-b02f-541c70306324")
IAudioPolicyConfigFactory : public IInspectable {
 public:
  virtual HRESULT STDMETHODCALLTYPE __incomplete__add_CtxVolumeChange() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__remove_CtxVolumeChanged() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__add_RingerVibrateStateChanged() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__remove_RingerVibrateStateChange() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__SetVolumeGroupGainForId() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetVolumeGroupGainForId() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetActiveVolumeGroupForEndpointId() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetVolumeGroupsForEndpoint() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetCurrentVolumeContext() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__SetVolumeGroupMuteForId() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetVolumeGroupMuteForId() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__SetRingerVibrateState() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetRingerVibrateState() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__SetPreferredChatApplication() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__ResetPreferredChatApplication() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetPreferredChatApplication() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__GetCurrentChatApplications() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__add_ChatContextChanged() = 0;
  virtual HRESULT STDMETHODCALLTYPE __incomplete__remove_ChatContextChanged() = 0;
  virtual HRESULT STDMETHODCALLTYPE SetPersistedDefaultAudioEndpoint(
      UINT processId, EDataFlow flow, ERole role, HSTRING deviceId) = 0;
  virtual HRESULT STDMETHODCALLTYPE GetPersistedDefaultAudioEndpoint(
      UINT processId, EDataFlow flow, int role, HSTRING *deviceId) = 0;
  virtual HRESULT STDMETHODCALLTYPE ClearAllPersistedApplicationDefaultEndpoints() = 0;
};

constexpr GUID kIidPolicyFactory21H2 = {
    0xab3d4648, 0xe242, 0x459f, {0xb0, 0x2f, 0x54, 0x1c, 0x70, 0x30, 0x63, 0x24}};
constexpr GUID kIidPolicyFactoryOld = {
    0x2a59116d, 0x6c4f, 0x45e0, {0xa7, 0x4f, 0x70, 0x7e, 0x3f, 0xef, 0x92, 0x58}};

constexpr wchar_t kMmDevApiPrefix[] = L"\\\\?\\SWD#MMDEVAPI#";
constexpr wchar_t kRenderInterface[] = L"#{e6327cad-dcec-4949-ae8a-991e976a79d2}";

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

ComPtr<IMMDeviceEnumerator> Enumerator() {
  ComPtr<IMMDeviceEnumerator> e;
  CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                   IID_PPV_ARGS(&e));
  return e;
}

std::wstring DeviceName(IMMDevice *dev) {
  ComPtr<IPropertyStore> store;
  std::wstring name;
  if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &store))) {
    PROPVARIANT v;
    PropVariantInit(&v);
    if (SUCCEEDED(store->GetValue(kPkeyDeviceFriendlyName, &v)) &&
        v.vt == VT_LPWSTR && v.pwszVal) {
      name = v.pwszVal;
    }
    PropVariantClear(&v);
  }
  return name;
}

std::wstring DeviceId(IMMDevice *dev) {
  LPWSTR id = nullptr;
  std::wstring out;
  if (SUCCEEDED(dev->GetId(&id)) && id) {
    out = id;
    CoTaskMemFree(id);
  }
  return out;
}

std::wstring ProcessPath(DWORD pid) {
  std::wstring out;
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!h) return out;
  wchar_t buf[MAX_PATH * 2];
  DWORD len = static_cast<DWORD>(std::size(buf));
  if (QueryFullProcessImageNameW(h, 0, buf, &len)) out.assign(buf, len);
  CloseHandle(h);
  return out;
}

std::wstring FileDescription(const std::wstring &path) {
  DWORD dummy = 0;
  DWORD size = GetFileVersionInfoSizeW(path.c_str(), &dummy);
  if (!size) return {};
  std::vector<BYTE> data(size);
  if (!GetFileVersionInfoW(path.c_str(), 0, size, data.data())) return {};
  struct LangCp { WORD lang; WORD cp; } *tr = nullptr;
  UINT trLen = 0;
  if (!VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation",
                      reinterpret_cast<void **>(&tr), &trLen) ||
      trLen < sizeof(LangCp)) {
    return {};
  }
  wchar_t sub[64];
  swprintf_s(sub, L"\\StringFileInfo\\%04x%04x\\FileDescription", tr[0].lang,
             tr[0].cp);
  wchar_t *desc = nullptr;
  UINT descLen = 0;
  if (VerQueryValueW(data.data(), sub, reinterpret_cast<void **>(&desc), &descLen) &&
      desc && descLen > 1) {
    return std::wstring(desc);
  }
  return {};
}

// 32x32 BGRA icon pixels for an executable (cached).
std::map<std::wstring, std::vector<uint8_t>> g_icon_cache;

const std::vector<uint8_t> &IconPixels(const std::wstring &path) {
  auto it = g_icon_cache.find(path);
  if (it != g_icon_cache.end()) return it->second;
  std::vector<uint8_t> px;
  SHFILEINFOW sfi = {};
  if (!path.empty() &&
      SHGetFileInfoW(path.c_str(), 0, &sfi, sizeof(sfi), SHGFI_ICON | SHGFI_LARGEICON) &&
      sfi.hIcon) {
    const int sz = 32;
    HDC screen = GetDC(nullptr);
    HDC mem = CreateCompatibleDC(screen);
    BITMAPINFO bi = {};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = sz;
    bi.bmiHeader.biHeight = -sz;  // top-down
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    HBITMAP dib = CreateDIBSection(mem, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (dib && bits) {
      HGDIOBJ old = SelectObject(mem, dib);
      memset(bits, 0, sz * sz * 4);
      DrawIconEx(mem, 0, 0, sfi.hIcon, sz, sz, 0, nullptr, DI_NORMAL);
      SelectObject(mem, old);
      px.assign(static_cast<uint8_t *>(bits), static_cast<uint8_t *>(bits) + sz * sz * 4);
      // Icons without alpha channel: make drawn pixels opaque.
      bool any_alpha = false;
      for (size_t i = 3; i < px.size(); i += 4) {
        if (px[i]) { any_alpha = true; break; }
      }
      if (!any_alpha) {
        for (size_t i = 0; i < px.size(); i += 4) {
          if (px[i] || px[i + 1] || px[i + 2]) px[i + 3] = 255;
        }
      }
      DeleteObject(dib);
    }
    DeleteDC(mem);
    ReleaseDC(nullptr, screen);
    DestroyIcon(sfi.hIcon);
  }
  return g_icon_cache.emplace(path, std::move(px)).first->second;
}

std::vector<ComPtr<IMMDevice>> ActiveRenderDevices() {
  std::vector<ComPtr<IMMDevice>> out;
  auto e = Enumerator();
  if (!e) return out;
  ComPtr<IMMDeviceCollection> col;
  if (FAILED(e->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &col))) return out;
  UINT n = 0;
  col->GetCount(&n);
  for (UINT i = 0; i < n; ++i) {
    ComPtr<IMMDevice> d;
    if (SUCCEEDED(col->Item(i, &d))) out.push_back(d);
  }
  return out;
}

EncodableValue ListCaptureDevices() {
  EncodableList list;
  auto e = Enumerator();
  if (!e) return EncodableValue(list);
  std::wstring def_id;
  ComPtr<IMMDevice> def;
  if (SUCCEEDED(e->GetDefaultAudioEndpoint(eCapture, eConsole, &def))) def_id = DeviceId(def.Get());
  std::wstring comm_id;
  ComPtr<IMMDevice> comm;
  if (SUCCEEDED(e->GetDefaultAudioEndpoint(eCapture, eCommunications, &comm))) comm_id = DeviceId(comm.Get());
  ComPtr<IMMDeviceCollection> col;
  if (FAILED(e->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, &col))) return EncodableValue(list);
  UINT n = 0;
  col->GetCount(&n);
  for (UINT i = 0; i < n; ++i) {
    ComPtr<IMMDevice> d;
    if (FAILED(col->Item(i, &d))) continue;
    auto id = DeviceId(d.Get());
    EncodableMap m;
    m[EncodableValue("id")] = EncodableValue(Narrow(id));
    m[EncodableValue("name")] = EncodableValue(Narrow(DeviceName(d.Get())));
    m[EncodableValue("isDefault")] = EncodableValue(id == def_id);
    m[EncodableValue("isDefaultComms")] = EncodableValue(id == comm_id);
    list.emplace_back(m);
  }
  return EncodableValue(list);
}

EncodableValue ListDevices() {
  EncodableList list;
  auto e = Enumerator();
  std::wstring def_id;
  if (e) {
    ComPtr<IMMDevice> def;
    if (SUCCEEDED(e->GetDefaultAudioEndpoint(eRender, eMultimedia, &def))) {
      def_id = DeviceId(def.Get());
    }
  }
  for (auto &d : ActiveRenderDevices()) {
    auto id = DeviceId(d.Get());
    EncodableMap m;
    m[EncodableValue("id")] = EncodableValue(Narrow(id));
    m[EncodableValue("name")] = EncodableValue(Narrow(DeviceName(d.Get())));
    m[EncodableValue("isDefault")] = EncodableValue(id == def_id);
    list.emplace_back(m);
  }
  return EncodableValue(list);
}

struct SessionInfo {
  DWORD pid = 0;
  bool system = false;
  bool active = false;
  float volume = 1.0f;
  bool muted = false;
  std::vector<std::wstring> devices;
};

template <typename Fn>
void ForEachSession(Fn fn) {
  for (auto &d : ActiveRenderDevices()) {
    auto dev_id = DeviceId(d.Get());
    ComPtr<IAudioSessionManager2> mgr;
    if (FAILED(d->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                           reinterpret_cast<void **>(mgr.GetAddressOf())))) {
      continue;
    }
    ComPtr<IAudioSessionEnumerator> en;
    if (FAILED(mgr->GetSessionEnumerator(&en))) continue;
    int count = 0;
    en->GetCount(&count);
    for (int i = 0; i < count; ++i) {
      ComPtr<IAudioSessionControl> ctl;
      if (FAILED(en->GetSession(i, &ctl))) continue;
      ComPtr<IAudioSessionControl2> ctl2;
      if (FAILED(ctl.As(&ctl2))) continue;
      AudioSessionState st;
      if (FAILED(ctl2->GetState(&st)) || st == AudioSessionStateExpired) continue;
      fn(dev_id, ctl2.Get(), st);
    }
  }
}

EncodableValue ListSessions() {
  std::map<DWORD, SessionInfo> by_pid;
  ForEachSession([&](const std::wstring &dev_id, IAudioSessionControl2 *ctl,
                     AudioSessionState st) {
    DWORD pid = 0;
    ctl->GetProcessId(&pid);
    auto &s = by_pid[pid];
    s.pid = pid;
    s.system = ctl->IsSystemSoundsSession() == S_OK;
    s.active = s.active || st == AudioSessionStateActive;
    s.devices.push_back(dev_id);
    ComPtr<ISimpleAudioVolume> vol;
    if (SUCCEEDED(ctl->QueryInterface(IID_PPV_ARGS(&vol)))) {
      float v = 1.0f;
      BOOL m = FALSE;
      vol->GetMasterVolume(&v);
      vol->GetMute(&m);
      s.volume = v;
      s.muted = m != FALSE;
    }
  });

  EncodableList list;
  for (auto &[pid, s] : by_pid) {
    std::wstring path = s.system ? L"" : ProcessPath(pid);
    if (!s.system && path.empty()) continue;  // process already gone
    std::wstring exe = path.substr(path.find_last_of(L"\\/") + 1);
    std::wstring name = s.system ? L"System sounds" : FileDescription(path);
    if (name.empty()) name = exe;
    EncodableMap m;
    m[EncodableValue("pid")] = EncodableValue(static_cast<int64_t>(pid));
    m[EncodableValue("exe")] = EncodableValue(s.system ? std::string("__system__")
                                                        : Narrow(exe));
    m[EncodableValue("path")] = EncodableValue(Narrow(path));
    m[EncodableValue("name")] = EncodableValue(Narrow(name));
    m[EncodableValue("active")] = EncodableValue(s.active);
    m[EncodableValue("volume")] = EncodableValue(static_cast<double>(s.volume));
    m[EncodableValue("muted")] = EncodableValue(s.muted);
    EncodableList devs;
    for (auto &d : s.devices) devs.emplace_back(Narrow(d));
    m[EncodableValue("devices")] = EncodableValue(devs);
    const auto &icon = IconPixels(path);
    if (!icon.empty()) m[EncodableValue("icon")] = EncodableValue(icon);
    list.emplace_back(m);
  }
  return EncodableValue(list);
}

int SetVolume(const std::vector<int64_t> &pids, double volume, bool muted) {
  int changed = 0;
  ForEachSession([&](const std::wstring &, IAudioSessionControl2 *ctl,
                     AudioSessionState) {
    DWORD pid = 0;
    ctl->GetProcessId(&pid);
    bool match = false;
    for (auto p : pids) {
      if (static_cast<DWORD>(p) == pid) { match = true; break; }
    }
    if (!match) return;
    ComPtr<ISimpleAudioVolume> vol;
    if (SUCCEEDED(ctl->QueryInterface(IID_PPV_ARGS(&vol)))) {
      float v = static_cast<float>(volume < 0 ? 0 : (volume > 1 ? 1 : volume));
      vol->SetMasterVolume(v, nullptr);
      vol->SetMute(muted ? TRUE : FALSE, nullptr);
      ++changed;
    }
  });
  return changed;
}

// Loudest current peak (0..1) of the sessions of the given processes.
double PeakOf(const std::vector<int64_t> &pids) {
  float best = 0;
  ForEachSession([&](const std::wstring &, IAudioSessionControl2 *ctl,
                     AudioSessionState st) {
    if (st != AudioSessionStateActive) return;
    DWORD pid = 0;
    ctl->GetProcessId(&pid);
    bool match = false;
    for (auto p : pids) {
      if (static_cast<DWORD>(p) == pid) { match = true; break; }
    }
    if (!match) return;
    ComPtr<IAudioMeterInformation> meter;
    float v = 0;
    if (SUCCEEDED(ctl->QueryInterface(IID_PPV_ARGS(&meter))) &&
        SUCCEEDED(meter->GetPeakValue(&v)) && v > best) {
      best = v;
    }
  });
  return best;
}

ComPtr<IAudioPolicyConfigFactory> PolicyFactory() {
  static ComPtr<IAudioPolicyConfigFactory> cached;
  if (cached) return cached;
  HSTRING cls = nullptr;
  const wchar_t kName[] = L"Windows.Media.Internal.AudioPolicyConfig";
  if (FAILED(WindowsCreateString(kName, static_cast<UINT32>(wcslen(kName)), &cls))) {
    return nullptr;
  }
  ComPtr<IAudioPolicyConfigFactory> f;
  HRESULT hr = RoGetActivationFactory(cls, kIidPolicyFactory21H2,
                                      reinterpret_cast<void **>(f.GetAddressOf()));
  if (FAILED(hr)) {
    hr = RoGetActivationFactory(cls, kIidPolicyFactoryOld,
                                reinterpret_cast<void **>(f.GetAddressOf()));
  }
  WindowsDeleteString(cls);
  if (SUCCEEDED(hr)) cached = f;
  return cached;
}

// device_id: MMDevice id ("{0.0.0.00000000}.{guid}") or empty = system default.
HRESULT RouteProcess(DWORD pid, const std::wstring &device_id) {
  auto f = PolicyFactory();
  if (!f) return E_NOINTERFACE;
  HSTRING hs = nullptr;
  if (!device_id.empty()) {
    std::wstring full = std::wstring(kMmDevApiPrefix) + device_id + kRenderInterface;
    HRESULT hr = WindowsCreateString(full.c_str(), static_cast<UINT32>(full.size()), &hs);
    if (FAILED(hr)) return hr;
  }
  HRESULT hr1 = f->SetPersistedDefaultAudioEndpoint(pid, eRender, eMultimedia, hs);
  HRESULT hr2 = f->SetPersistedDefaultAudioEndpoint(pid, eRender, eConsole, hs);
  if (hs) WindowsDeleteString(hs);
  return FAILED(hr1) ? hr1 : hr2;
}

std::wstring GetRoute(DWORD pid) {
  auto f = PolicyFactory();
  if (!f) return {};
  HSTRING hs = nullptr;
  std::wstring out;
  if (SUCCEEDED(f->GetPersistedDefaultAudioEndpoint(pid, eRender, eMultimedia, &hs)) &&
      hs) {
    UINT32 len = 0;
    const wchar_t *raw = WindowsGetStringRawBuffer(hs, &len);
    out.assign(raw, len);
    WindowsDeleteString(hs);
    // Strip "\\?\SWD#MMDEVAPI#" prefix and "#{interface}" suffix.
    const std::wstring prefix = kMmDevApiPrefix;
    if (out.rfind(prefix, 0) == 0) out = out.substr(prefix.size());
    auto hash = out.find(L'#');
    if (hash != std::wstring::npos) out = out.substr(0, hash);
  }
  return out;
}

std::vector<int64_t> PidList(const EncodableMap &args) {
  std::vector<int64_t> out;
  auto it = args.find(EncodableValue("pids"));
  if (it == args.end()) return out;
  if (auto *l = std::get_if<EncodableList>(&it->second)) {
    for (auto &v : *l) {
      if (auto *i = std::get_if<int32_t>(&v)) out.push_back(*i);
      else if (auto *j = std::get_if<int64_t>(&v)) out.push_back(*j);
    }
  }
  return out;
}

void HandleMethodCall(const flutter::MethodCall<EncodableValue> &call,
                      std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto &method = call.method_name();
  const auto *args = std::get_if<EncodableMap>(call.arguments());

  if (method == "listDevices") {
    result->Success(ListDevices());
    return;
  }
  if (method == "listCaptureDevices") {
    result->Success(ListCaptureDevices());
    return;
  }
  if (method == "listSessions") {
    result->Success(ListSessions());
    return;
  }
  if (!args) {
    result->Error("ArgError", "expected map arguments");
    return;
  }
  if (method == "peak") {
    result->Success(EncodableValue(PeakOf(PidList(*args))));
    return;
  }
  if (method == "setVolume") {
    double vol = 1.0;
    bool muted = false;
    auto v = args->find(EncodableValue("volume"));
    if (v != args->end()) {
      if (auto *d = std::get_if<double>(&v->second)) vol = *d;
    }
    auto m = args->find(EncodableValue("muted"));
    if (m != args->end()) {
      if (auto *b = std::get_if<bool>(&m->second)) muted = *b;
    }
    int n = SetVolume(PidList(*args), vol, muted);
    result->Success(EncodableValue(n));
    return;
  }
  if (method == "route") {
    std::wstring dev;
    auto d = args->find(EncodableValue("deviceId"));
    if (d != args->end()) {
      if (auto *s = std::get_if<std::string>(&d->second)) dev = Widen(*s);
    }
    HRESULT last = S_OK;
    int ok = 0;
    for (auto pid : PidList(*args)) {
      HRESULT hr = RouteProcess(static_cast<DWORD>(pid), dev);
      if (SUCCEEDED(hr)) ++ok; else last = hr;
    }
    if (ok == 0 && FAILED(last)) {
      char buf[64];
      sprintf_s(buf, "route failed hr=0x%08X", static_cast<unsigned>(last));
      result->Error("RouteError", buf);
      return;
    }
    result->Success(EncodableValue(ok));
    return;
  }
  if (method == "getRoute") {
    auto pids = PidList(*args);
    std::wstring r = pids.empty() ? L"" : GetRoute(static_cast<DWORD>(pids[0]));
    result->Success(EncodableValue(Narrow(r)));
    return;
  }
  result->NotImplemented();
}

}  // namespace

void RegisterAudioMixerChannel(flutter::BinaryMessenger *messenger) {
  static std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "v4w/mixer", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}
