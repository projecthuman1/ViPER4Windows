// v4w-render: offline "remaster" of an audio file with the current
// ViPER4Windows settings.
//
//   v4w-render --in <file> --out <file> [--format wav|mp3|ogg]
//              [--ffmpeg <ffmpeg.exe>] [--bitrate 320k] [--quality 8]
//
// Reads the live parameter snapshot (and DDC / convolver data) that the
// ViPER4Windows app publishes in shared memory, decodes the input with ffmpeg
// to 48 kHz stereo float, runs it through the ViPER DSP engine and encodes the
// result with ffmpeg. Progress is printed as "progress <0..1>" lines.

#include <windows.h>

#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "../ViPER4WindowsAPO/ParametricEQ.h"
#include "../ViPER4WindowsAPO/SharedParams.h"
#include "ViPER.h"

namespace {

constexpr uint32_t kRate = 48000;
constexpr uint32_t kChannels = 2;
constexpr uint32_t kChunkFrames = 4096;

void Fail(const char *msg) {
  fprintf(stdout, "error %s\n", msg);
  fflush(stdout);
}

std::wstring ExeDir() {
  wchar_t buf[MAX_PATH];
  DWORD n = GetModuleFileNameW(nullptr, buf, MAX_PATH);
  std::wstring p(buf, n);
  return p.substr(0, p.find_last_of(L"\\/"));
}

std::wstring Lower(std::wstring s) {
  for (auto &c : s) c = static_cast<wchar_t>(towlower(c));
  return s;
}

struct Child {
  PROCESS_INFORMATION pi{};
  HANDLE pipe = nullptr;  // our end: stdout of decoder / stdin of encoder
};

// Starts `cmd`. If read_stdout: we read its stdout, else we write its stdin.
bool Spawn(const std::wstring &cmd, bool read_stdout, HANDLE err_file, Child *out) {
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
  HANDLE rd = nullptr, wr = nullptr;
  if (!CreatePipe(&rd, &wr, &sa, 1 << 20)) return false;
  HANDLE ours = read_stdout ? rd : wr;
  HANDLE theirs = read_stdout ? wr : rd;
  SetHandleInformation(ours, HANDLE_FLAG_INHERIT, 0);

  HANDLE nul = CreateFileW(L"NUL", GENERIC_READ | GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0,
                           nullptr);
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = read_stdout ? nul : theirs;
  si.hStdOutput = read_stdout ? theirs : nul;
  si.hStdError = err_file ? err_file : nul;

  std::vector<wchar_t> line(cmd.begin(), cmd.end());
  line.push_back(L'\0');
  BOOL ok = CreateProcessW(nullptr, line.data(), nullptr, nullptr, TRUE,
                           CREATE_NO_WINDOW, nullptr, nullptr, &si, &out->pi);
  CloseHandle(theirs);
  CloseHandle(nul);
  if (!ok) {
    CloseHandle(ours);
    return false;
  }
  out->pipe = ours;
  return true;
}

DWORD WaitChild(Child &c) {
  WaitForSingleObject(c.pi.hProcess, INFINITE);
  DWORD code = 1;
  GetExitCodeProcess(c.pi.hProcess, &code);
  CloseHandle(c.pi.hProcess);
  CloseHandle(c.pi.hThread);
  return code;
}

std::string RunCapture(const std::wstring &cmd) {
  Child c;
  if (!Spawn(cmd, true, nullptr, &c)) return {};
  std::string out;
  char buf[512];
  DWORD n = 0;
  while (ReadFile(c.pipe, buf, sizeof(buf), &n, nullptr) && n > 0) out.append(buf, n);
  CloseHandle(c.pipe);
  WaitChild(c);
  return out;
}

bool ReadExact(HANDLE h, void *dst, DWORD want, DWORD *got) {
  auto *p = static_cast<uint8_t *>(dst);
  *got = 0;
  while (*got < want) {
    DWORD n = 0;
    if (!ReadFile(h, p + *got, want - *got, &n, nullptr) || n == 0) break;
    *got += n;
  }
  return *got > 0;
}

bool WriteAll(HANDLE h, const void *src, DWORD size) {
  auto *p = static_cast<const uint8_t *>(src);
  while (size) {
    DWORD n = 0;
    if (!WriteFile(h, p, size, &n, nullptr) || n == 0) return false;
    p += n;
    size -= n;
  }
  return true;
}

// Load params + bulk data the app published.
bool LoadSettings(ViPER &engine, ParametricEQ &peq, bool *master_on) {
  HANDLE map = OpenFileMappingW(FILE_MAP_READ, FALSE, VIPER_PARAMS_SHM_NAME);
  if (!map) return false;
  auto *base =
      static_cast<uint8_t *>(MapViewOfFile(map, FILE_MAP_READ, 0, 0, VIPER_PARAMS_SHM_SIZE));
  if (!base) {
    CloseHandle(map);
    return false;
  }
  auto *hdr = reinterpret_cast<const V4WHeader *>(base);
  if (hdr->magic != VIPER_SHM_MAGIC || hdr->version != VIPER_FORMAT_VERSION) {
    UnmapViewOfFile(base);
    CloseHandle(map);
    return false;
  }
  V4WParamsSlot slot;
  uint32_t off = hdr->active_index == 0 ? kV4WSlotAOffset : kV4WSlotBOffset;
  memcpy(&slot, base + off, sizeof(slot));
  *master_on = hdr->master_enabled != 0;
  UnmapViewOfFile(base);
  CloseHandle(map);

  engine.ApplyParams(slot.viper);
  peq.ApplyFrom(slot.peq);

  HANDLE bmap = OpenFileMappingW(FILE_MAP_READ, FALSE, VIPER_BULK_SHM_NAME);
  if (bmap) {
    auto *bulk =
        static_cast<const uint8_t *>(MapViewOfFile(bmap, FILE_MAP_READ, 0, 0, VIPER_BULK_SHM_SIZE));
    if (bulk) {
      for (uint32_t region : {kBulkDdcBase, kBulkConvolverBase}) {
        ViPERBulkHeader h;
        memcpy(&h, bulk + region, sizeof(h));
        if (h.magic != VIPER_SHM_MAGIC || h.version != VIPER_FORMAT_VERSION ||
            h.seq == 0 || h.data_size > kBulkDdcMaxPayload) {
          continue;
        }
        const uint8_t *payload = bulk + region + sizeof(ViPERBulkHeader);
        if (h.command == VIPER_BULK_CMD_DDC) {
          uint32_t sc = h.arg1;
          if (h.data_size == sc * sizeof(viper::BiquadSection) * 2) {
            auto *s44 = reinterpret_cast<const viper::BiquadSection *>(payload);
            engine.LoadDdcCoefficients(s44, s44 + sc, sc);
          }
        } else if (h.command == VIPER_BULK_CMD_CONVOLVER_KERNEL && h.arg1 > 0 &&
                   h.data_size == h.arg1 * h.arg2 * sizeof(float)) {
          engine.LoadConvolverKernel(reinterpret_cast<const float *>(payload), h.arg1,
                                     h.arg2, h.arg3);
        }
      }
      UnmapViewOfFile(bulk);
    }
    CloseHandle(bmap);
  }
  // Re-apply so effects that depend on loaded kernels pick them up.
  engine.ApplyParams(slot.viper);
  return true;
}

}  // namespace

int wmain(int argc, wchar_t **argv) {
  std::wstring in, out, format, ffmpeg, bitrate = L"320k", quality = L"8";
  for (int i = 1; i + 1 < argc; i += 2) {
    std::wstring k = argv[i], v = argv[i + 1];
    if (k == L"--in") in = v;
    else if (k == L"--out") out = v;
    else if (k == L"--format") format = Lower(v);
    else if (k == L"--ffmpeg") ffmpeg = v;
    else if (k == L"--bitrate") bitrate = v;
    else if (k == L"--quality") quality = v;
  }
  if (in.empty() || out.empty()) {
    fprintf(stderr, "usage: v4w-render --in <file> --out <file> [--format wav|mp3|ogg]\n");
    return 2;
  }
  if (format.empty()) {
    auto dot = out.find_last_of(L'.');
    format = dot == std::wstring::npos ? L"wav" : Lower(out.substr(dot + 1));
  }
  if (ffmpeg.empty()) ffmpeg = ExeDir() + L"\\ffmpeg\\ffmpeg.exe";
  if (GetFileAttributesW(ffmpeg.c_str()) == INVALID_FILE_ATTRIBUTES) {
    Fail("ffmpeg.exe not found next to v4w-render.exe");
    return 3;
  }
  std::wstring ffprobe = ffmpeg.substr(0, ffmpeg.find_last_of(L"\\/")) + L"\\ffprobe.exe";

  auto engine = std::make_unique<ViPER>();
  engine->SetSamplingRate(kRate);
  engine->ResetAllEffects();
  ParametricEQ peq;
  peq.SetSamplingRate(kRate);
  bool master_on = true;
  if (!LoadSettings(*engine, peq, &master_on)) {
    Fail("ViPER4Windows is not running (no settings in shared memory)");
    return 4;
  }
  if (!master_on) {
    fprintf(stdout, "warning master switch is off; using the saved effect settings anyway\n");
  }

  // Duration for progress (seconds).
  double duration = 0;
  if (GetFileAttributesW(ffprobe.c_str()) != INVALID_FILE_ATTRIBUTES) {
    auto s = RunCapture(L"\"" + ffprobe +
                        L"\" -v error -show_entries format=duration -of csv=p=0 \"" + in +
                        L"\"");
    duration = atof(s.c_str());
  }
  const double total_frames = duration > 0 ? duration * kRate : 0;

  wchar_t tmp[MAX_PATH];
  GetTempPathW(MAX_PATH, tmp);
  std::wstring err_path = std::wstring(tmp) + L"v4w-render-ffmpeg.log";
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
  HANDLE err_file = CreateFileW(err_path.c_str(), GENERIC_WRITE, FILE_SHARE_READ, &sa,
                                CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);

  Child dec, enc;
  std::wstring dec_cmd = L"\"" + ffmpeg + L"\" -hide_banner -v error -i \"" + in +
                         L"\" -vn -f f32le -acodec pcm_f32le -ac 2 -ar 48000 -";
  std::wstring codec;
  if (format == L"mp3") {
    codec = L"-c:a libmp3lame -b:a " + bitrate + L" -id3v2_version 3";
  } else if (format == L"ogg") {
    codec = L"-c:a libvorbis -q:a " + quality;
  } else {
    format = L"wav";
    codec = L"-c:a pcm_s24le";
  }
  std::wstring enc_cmd = L"\"" + ffmpeg +
                         L"\" -hide_banner -v error -y -f f32le -ar 48000 -ac 2 -i - -i \"" +
                         in + L"\" -map 0:a -map_metadata 1 " + codec + L" -f " +
                         format + L" \"" + out + L"\"";

  if (!Spawn(dec_cmd, true, err_file, &dec)) {
    Fail("could not start ffmpeg (decoder)");
    return 5;
  }
  if (!Spawn(enc_cmd, false, err_file, &enc)) {
    Fail("could not start ffmpeg (encoder)");
    return 5;
  }

  std::vector<float> buf(kChunkFrames * kChannels);
  uint64_t done = 0;
  double last_report = -1;
  bool write_failed = false;
  while (true) {
    DWORD got = 0;
    if (!ReadExact(dec.pipe, buf.data(), static_cast<DWORD>(buf.size() * sizeof(float)), &got)) {
      break;
    }
    uint32_t frames = got / (sizeof(float) * kChannels);
    if (frames == 0) break;
    std::vector<float> work(buf.begin(), buf.begin() + frames * kChannels);
    peq.Process(work.data(), frames, kChannels);
    engine->Process(work, frames);
    if (!WriteAll(enc.pipe, work.data(), frames * kChannels * sizeof(float))) {
      write_failed = true;
      break;
    }
    done += frames;
    if (total_frames > 0) {
      double p = done / total_frames;
      if (p > 1) p = 1;
      if (p - last_report >= 0.005) {
        fprintf(stdout, "progress %.4f\n", p);
        fflush(stdout);
        last_report = p;
      }
    }
  }
  CloseHandle(dec.pipe);
  CloseHandle(enc.pipe);
  DWORD dcode = WaitChild(dec);
  DWORD ecode = WaitChild(enc);
  if (err_file) CloseHandle(err_file);

  if (done == 0 || dcode != 0) {
    Fail("could not decode the input file (see %TEMP%\\v4w-render-ffmpeg.log)");
    return 6;
  }
  if (write_failed || ecode != 0) {
    Fail("could not encode the output file (see %TEMP%\\v4w-render-ffmpeg.log)");
    return 7;
  }
  fprintf(stdout, "progress 1\ndone %.2f\n", done / static_cast<double>(kRate));
  fflush(stdout);
  return 0;
}
