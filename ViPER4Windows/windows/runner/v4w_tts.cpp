// v4w-tts.exe: Windows text-to-speech helper for the app (2.10).
//
//   v4w-tts voices
//       One JSON object per line: {"id","name","lang","gender"}.
//   v4w-tts say <voice id> <rate -10..10> <out.raw>
//       Reads UTF-8 text from stdin and writes 48 kHz 16-bit mono PCM.
//
// A separate process so a slow voice never blocks the app's UI thread.
// Lists the classic SAPI voices and the newer "OneCore" ones (installed with
// Windows language packs), which SAPI can also drive.

#include <windows.h>
#include <sapi.h>
#include <sperror.h>

#include <cstdio>
#include <set>
#include <string>
#include <vector>

namespace {

const wchar_t *const kCategories[] = {
    L"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech_OneCore\\Voices",
    L"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech\\Voices",
};

std::string Utf8(const std::wstring &w) {
  if (w.empty()) return {};
  int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
  std::string s(n > 0 ? n - 1 : 0, '\0');
  if (n > 1) WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, s.data(), n, nullptr, nullptr);
  return s;
}

std::wstring Wide(const std::string &s) {
  if (s.empty()) return {};
  int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
  std::wstring w(n > 0 ? n - 1 : 0, L'\0');
  if (n > 1) MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, w.data(), n);
  return w;
}

std::string Json(const std::wstring &w) {
  std::string out = "\"";
  for (unsigned char c : Utf8(w)) {
    if (c == '"' || c == '\\') {
      out += '\\';
      out += static_cast<char>(c);
    } else if (c < 0x20) {
      char b[8];
      snprintf(b, sizeof b, "\\u%04x", c);
      out += b;
    } else {
      out += static_cast<char>(c);
    }
  }
  return out + "\"";
}

std::wstring Attr(ISpObjectToken *t, const wchar_t *name) {
  ISpDataKey *attrs = nullptr;
  std::wstring v;
  if (SUCCEEDED(t->OpenKey(L"Attributes", &attrs)) && attrs) {
    wchar_t *s = nullptr;
    if (SUCCEEDED(attrs->GetStringValue(name, &s)) && s) {
      v = s;
      CoTaskMemFree(s);
    }
    attrs->Release();
  }
  return v;
}

// Calls fn(token, id) for every voice, the OneCore copy first when a voice
// exists in both lists.
template <class F>
void ForEachVoice(F fn) {
  std::set<std::wstring> seen;
  for (auto *cat_id : kCategories) {
    ISpObjectTokenCategory *cat = nullptr;
    if (FAILED(CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_ALL,
                                IID_PPV_ARGS(&cat))))
      continue;
    IEnumSpObjectTokens *en = nullptr;
    if (SUCCEEDED(cat->SetId(cat_id, FALSE)) && SUCCEEDED(cat->EnumTokens(nullptr, nullptr, &en)) &&
        en) {
      ISpObjectToken *t = nullptr;
      while (en->Next(1, &t, nullptr) == S_OK) {
        wchar_t *id = nullptr;
        t->GetId(&id);
        const std::wstring name = Attr(t, L"Name");
        if (id && !name.empty() && seen.insert(name).second) fn(t, std::wstring(id), name);
        if (id) CoTaskMemFree(id);
        t->Release();
      }
      en->Release();
    }
    cat->Release();
  }
}

int ListVoices() {
  ForEachVoice([](ISpObjectToken *t, const std::wstring &id, const std::wstring &name) {
    std::wstring lang;
    const std::wstring lcid = Attr(t, L"Language");  // hex LCID, maybe "409;9"
    if (!lcid.empty()) {
      wchar_t buf[LOCALE_NAME_MAX_LENGTH] = {};
      const LCID l = static_cast<LCID>(wcstoul(lcid.c_str(), nullptr, 16));
      if (LCIDToLocaleName(l, buf, LOCALE_NAME_MAX_LENGTH, 0) > 0) lang = buf;
    }
    printf("{\"id\":%s,\"name\":%s,\"lang\":%s,\"gender\":%s}\n", Json(id).c_str(),
           Json(name).c_str(), Json(lang).c_str(), Json(Attr(t, L"Gender")).c_str());
  });
  return 0;
}

int Say(const std::wstring &voice_id, int rate, const std::wstring &out_path) {
  // Text from stdin (UTF-8).
  std::string text;
  char buf[4096];
  size_t r;
  while ((r = fread(buf, 1, sizeof buf, stdin)) > 0) text.append(buf, r);
  if (text.empty()) {
    fprintf(stderr, "no text\n");
    return 2;
  }

  ISpObjectToken *token = nullptr;
  ForEachVoice([&](ISpObjectToken *t, const std::wstring &id, const std::wstring &) {
    if (!token && _wcsicmp(id.c_str(), voice_id.c_str()) == 0) {
      token = t;
      token->AddRef();
    }
  });
  if (!token) {
    fprintf(stderr, "voice not found\n");
    return 3;
  }

  ISpVoice *voice = nullptr;
  HRESULT hr = CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&voice));
  if (FAILED(hr)) {
    fprintf(stderr, "SpVoice 0x%08lx\n", hr);
    return 4;
  }
  voice->SetVoice(token);
  voice->SetRate(rate < -10 ? -10 : rate > 10 ? 10 : rate);

  IStream *mem = nullptr;
  CreateStreamOnHGlobal(nullptr, TRUE, &mem);
  ISpStream *sp = nullptr;
  hr = CoCreateInstance(CLSID_SpStream, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&sp));
  WAVEFORMATEX wf = {};
  wf.wFormatTag = WAVE_FORMAT_PCM;
  wf.nChannels = 1;
  wf.nSamplesPerSec = 48000;
  wf.wBitsPerSample = 16;
  wf.nBlockAlign = 2;
  wf.nAvgBytesPerSec = 96000;
  if (SUCCEEDED(hr)) hr = sp->SetBaseStream(mem, SPDFID_WaveFormatEx, &wf);
  if (SUCCEEDED(hr)) hr = voice->SetOutput(sp, TRUE);
  if (SUCCEEDED(hr)) hr = voice->Speak(Wide(text).c_str(), SPF_IS_NOT_XML, nullptr);
  if (FAILED(hr)) {
    fprintf(stderr, "speak 0x%08lx\n", hr);
    return 5;
  }

  HGLOBAL hg = nullptr;
  GetHGlobalFromStream(mem, &hg);
  STATSTG st = {};
  mem->Stat(&st, STATFLAG_NONAME);
  const SIZE_T size = static_cast<SIZE_T>(st.cbSize.QuadPart);
  FILE *f = nullptr;
  if (_wfopen_s(&f, out_path.c_str(), L"wb") != 0 || !f) {
    fprintf(stderr, "cannot write output\n");
    return 6;
  }
  if (size) {
    void *p = GlobalLock(hg);
    fwrite(p, 1, size, f);
    GlobalUnlock(hg);
  }
  fclose(f);
  sp->Release();
  mem->Release();
  voice->Release();
  token->Release();
  return 0;
}

}  // namespace

int wmain(int argc, wchar_t **argv) {
  if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) return 1;
  int rc = 1;
  if (argc >= 2 && wcscmp(argv[1], L"voices") == 0) {
    rc = ListVoices();
  } else if (argc >= 5 && wcscmp(argv[1], L"say") == 0) {
    rc = Say(argv[2], _wtoi(argv[3]), argv[4]);
  } else {
    fprintf(stderr, "usage: v4w-tts voices | v4w-tts say <voice id> <rate> <out.raw>\n");
  }
  CoUninitialize();
  return rc;
}
