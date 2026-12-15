// v4w-stems.exe: runs Cleanify's stem model (Demucs htdemucs, ONNX) for
// the app, one segment at a time, with ONNX Runtime (onnxruntime.dll next
// to this exe, loaded from there by its full path: Windows ships its own
// onnxruntime.dll in System32, of another version).
//
//   v4w-stems info <model.onnx>
//       One JSON object per line for each input and output:
//       {"io":"in"|"out","name":...,"type":<ONNX element type>,
//        "shape":[...]} (-1: a free dimension).
//   v4w-stems serve <model.onnx> [threads]
//       Loads the model, then writes one text line to stdout:
//       "ready <segment> <channels> <sources> <threads>". After that it
//       reads segments from stdin, each channels x segment float32
//       (planar, little-endian), and writes each one's stems back:
//       sources x channels x segment float32. Ends at end of input.
//
// A separate process (not the app's own): ONNX Runtime takes a lot of
// memory while it runs (all of it is given back when the process ends), a
// crash inside it can't take the app down, and cancelling is ending the
// process. Errors go to stderr (no paths), with exit code 2 or more.

#include <windows.h>
#include <psapi.h>
#include <fcntl.h>
#include <io.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "onnxruntime/include/onnxruntime_c_api.h"

namespace {

const OrtApi *g_ort = nullptr;

void Fail(const char *what, int code = 3) {
  fprintf(stderr, "v4w-stems: %s\n", what);
  fflush(stderr);
  ExitProcess(static_cast<UINT>(code));
}

void Check(OrtStatus *s, const char *what) {
  if (s == nullptr) return;
  std::string m = std::string(what) + ": " + g_ort->GetErrorMessage(s);
  g_ort->ReleaseStatus(s);
  Fail(m.c_str(), 4);
}

std::wstring ExeDir() {
  wchar_t buf[MAX_PATH * 4];
  DWORD n = GetModuleFileNameW(nullptr, buf, static_cast<DWORD>(std::size(buf)));
  std::wstring p(buf, n);
  size_t slash = p.find_last_of(L"\\/");
  return slash == std::wstring::npos ? L"." : p.substr(0, slash);
}

void LoadOrt() {
  std::wstring dll = ExeDir() + L"\\onnxruntime.dll";
  HMODULE h = LoadLibraryExW(dll.c_str(), nullptr,
                             LOAD_WITH_ALTERED_SEARCH_PATH);
  if (h == nullptr) Fail("onnxruntime.dll is missing next to v4w-stems.exe", 2);
  using GetBase = const OrtApiBase *(ORT_API_CALL *)();
  auto get = reinterpret_cast<GetBase>(GetProcAddress(h, "OrtGetApiBase"));
  if (get == nullptr) Fail("onnxruntime.dll has no OrtGetApiBase", 2);
  g_ort = get()->GetApi(ORT_API_VERSION);
  if (g_ort == nullptr) Fail("onnxruntime.dll is too old for this helper", 2);
}

// Physical cores (hyper-threads share their core's floating point units:
// more threads than cores makes the model slower, not faster).
int PhysicalCores() {
  DWORD len = 0;
  GetLogicalProcessorInformationEx(RelationProcessorCore, nullptr, &len);
  if (len == 0) return 4;
  std::vector<char> buf(len);
  auto *info =
      reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(buf.data());
  if (!GetLogicalProcessorInformationEx(RelationProcessorCore, info, &len)) {
    return 4;
  }
  int cores = 0;
  for (DWORD off = 0; off < len;) {
    auto *p = reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(
        buf.data() + off);
    if (p->Relationship == RelationProcessorCore) cores++;
    off += p->Size;
  }
  return cores > 0 ? cores : 4;
}

struct Model {
  OrtEnv *env = nullptr;
  OrtSession *session = nullptr;
  OrtAllocator *alloc = nullptr;
  std::vector<std::string> inNames, outNames;
  std::vector<std::vector<int64_t>> inShapes, outShapes;
  std::vector<int> inTypes, outTypes;
};

std::vector<int64_t> ShapeOf(OrtTypeInfo *ti, int *type) {
  const OrtTensorTypeAndShapeInfo *t = nullptr;
  Check(g_ort->CastTypeInfoToTensorInfo(ti, &t), "tensor info");
  std::vector<int64_t> dims;
  *type = 0;
  if (t == nullptr) return dims;
  ONNXTensorElementDataType et;
  Check(g_ort->GetTensorElementType(t, &et), "element type");
  *type = static_cast<int>(et);
  size_t n = 0;
  Check(g_ort->GetDimensionsCount(t, &n), "dimensions");
  dims.resize(n);
  if (n > 0) Check(g_ort->GetDimensions(t, dims.data(), n), "dimensions");
  return dims;
}

void Open(Model &m, const wchar_t *path, int threads) {
  Check(g_ort->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "v4w-stems", &m.env), "env");
  OrtSessionOptions *so = nullptr;
  Check(g_ort->CreateSessionOptions(&so), "options");
  if (threads > 0) {
    Check(g_ort->SetIntraOpNumThreads(so, threads), "threads");
    Check(g_ort->SetInterOpNumThreads(so, 1), "threads");
    Check(g_ort->SetSessionExecutionMode(so, ORT_SEQUENTIAL), "mode");
    Check(g_ort->SetSessionGraphOptimizationLevel(so, ORT_ENABLE_ALL),
          "optimization");
    // Threads sleep between segments instead of spinning (the app works on
    // the audio meanwhile).
    Check(g_ort->AddSessionConfigEntry(so, "session.intra_op.allow_spinning",
                                       "0"),
          "spinning");
  }
  Check(g_ort->CreateSession(m.env, path, so, &m.session), "load model");
  g_ort->ReleaseSessionOptions(so);
  Check(g_ort->GetAllocatorWithDefaultOptions(&m.alloc), "allocator");
  size_t ni = 0, no = 0;
  Check(g_ort->SessionGetInputCount(m.session, &ni), "inputs");
  Check(g_ort->SessionGetOutputCount(m.session, &no), "outputs");
  for (size_t i = 0; i < ni; i++) {
    char *name = nullptr;
    Check(g_ort->SessionGetInputName(m.session, i, m.alloc, &name), "name");
    m.inNames.emplace_back(name);
    Check(g_ort->AllocatorFree(m.alloc, name), "free");
    OrtTypeInfo *ti = nullptr;
    Check(g_ort->SessionGetInputTypeInfo(m.session, i, &ti), "type");
    int type = 0;
    m.inShapes.push_back(ShapeOf(ti, &type));
    m.inTypes.push_back(type);
    g_ort->ReleaseTypeInfo(ti);
  }
  for (size_t i = 0; i < no; i++) {
    char *name = nullptr;
    Check(g_ort->SessionGetOutputName(m.session, i, m.alloc, &name), "name");
    m.outNames.emplace_back(name);
    Check(g_ort->AllocatorFree(m.alloc, name), "free");
    OrtTypeInfo *ti = nullptr;
    Check(g_ort->SessionGetOutputTypeInfo(m.session, i, &ti), "type");
    int type = 0;
    m.outShapes.push_back(ShapeOf(ti, &type));
    m.outTypes.push_back(type);
    g_ort->ReleaseTypeInfo(ti);
  }
}

std::string Json(const std::string &s) {
  std::string out = "\"";
  for (char c : s) {
    if (c == '"' || c == '\\') out += '\\';
    if (static_cast<unsigned char>(c) >= 0x20) out += c;
  }
  return out + "\"";
}

void PrintIo(const char *io, const std::string &name, int type,
             const std::vector<int64_t> &shape) {
  std::string s = "{\"io\":\"" + std::string(io) + "\",\"name\":" + Json(name) +
                  ",\"type\":" + std::to_string(type) + ",\"shape\":[";
  for (size_t i = 0; i < shape.size(); i++) {
    if (i > 0) s += ",";
    s += std::to_string(shape[i]);
  }
  s += "]}\n";
  fputs(s.c_str(), stdout);
}

bool ReadAll(void *dst, size_t bytes) {
  char *p = static_cast<char *>(dst);
  while (bytes > 0) {
    size_t got = fread(p, 1, bytes, stdin);
    if (got == 0) return false;
    p += got;
    bytes -= got;
  }
  return true;
}

int Serve(Model &m, int threads) {
  // One float input (1, channels, segment); one float output (1, sources,
  // channels, segment). Anything else is not the model this is for.
  if (m.inNames.size() != 1 || m.outNames.size() < 1) {
    Fail("the model has an unexpected layout", 5);
  }
  const auto &is = m.inShapes[0];
  const auto &os = m.outShapes[0];
  if (is.size() != 3 || os.size() != 4 ||
      m.inTypes[0] != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ||
      m.outTypes[0] != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) {
    Fail("the model has an unexpected layout", 5);
  }
  const int64_t channels = is[1], segment = is[2], sources = os[1];
  if (channels <= 0 || segment <= 0 || sources <= 0 || os[2] != channels ||
      (os[3] > 0 && os[3] != segment)) {
    Fail("the model has an unexpected layout", 5);
  }
  printf("ready %lld %lld %lld %d\n", static_cast<long long>(segment),
         static_cast<long long>(channels), static_cast<long long>(sources),
         threads);
  fflush(stdout);
  OrtMemoryInfo *mem = nullptr;
  Check(g_ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &mem),
        "memory");
  const size_t inCount = static_cast<size_t>(channels * segment);
  const size_t outCount = static_cast<size_t>(sources) * inCount;
  std::vector<float> in(inCount);
  const int64_t shape[3] = {1, channels, segment};
  const char *inName = m.inNames[0].c_str();
  const char *outName = m.outNames[0].c_str();
  while (ReadAll(in.data(), inCount * sizeof(float))) {
    OrtValue *x = nullptr;
    Check(g_ort->CreateTensorWithDataAsOrtValue(
              mem, in.data(), inCount * sizeof(float), shape, 3,
              ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &x),
          "input");
    OrtValue *y = nullptr;
    Check(g_ort->Run(m.session, nullptr, &inName, &x, 1, &outName, 1, &y),
          "run");
    OrtTensorTypeAndShapeInfo *ti = nullptr;
    Check(g_ort->GetTensorTypeAndShape(y, &ti), "output");
    size_t n = 0;
    Check(g_ort->GetTensorShapeElementCount(ti, &n), "output");
    g_ort->ReleaseTensorTypeAndShapeInfo(ti);
    if (n != outCount) Fail("the model gave an unexpected output", 5);
    float *data = nullptr;
    Check(g_ort->GetTensorMutableData(y, reinterpret_cast<void **>(&data)),
          "output");
    if (fwrite(data, sizeof(float), outCount, stdout) != outCount) {
      return 0;  // the app went away
    }
    fflush(stdout);
    g_ort->ReleaseValue(y);
    g_ort->ReleaseValue(x);
  }
  g_ort->ReleaseMemoryInfo(mem);
  // For the app's log: how much memory the model took at most.
  PROCESS_MEMORY_COUNTERS pmc;
  if (GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof pmc)) {
    fprintf(stderr, "peak %llu MB\n",
            static_cast<unsigned long long>(pmc.PeakWorkingSetSize >> 20));
  }
  return 0;
}

}  // namespace

int wmain(int argc, wchar_t **argv) {
  if (argc < 3) {
    fputs("usage: v4w-stems info|serve <model.onnx> [threads]\n", stderr);
    return 1;
  }
  _setmode(_fileno(stdin), _O_BINARY);
  _setmode(_fileno(stdout), _O_BINARY);
  if (GetFileAttributesW(argv[2]) == INVALID_FILE_ATTRIBUTES) {
    Fail("the model file is missing", 2);
  }
  LoadOrt();
  const bool serve = wcscmp(argv[1], L"serve") == 0;
  if (!serve && wcscmp(argv[1], L"info") != 0) {
    fputs("usage: v4w-stems info|serve <model.onnx> [threads]\n", stderr);
    return 1;
  }
  int threads = serve ? PhysicalCores() : 1;
  if (argc >= 4) {
    int t = _wtoi(argv[3]);
    if (t > 0 && t <= 256) threads = t;
  }
  Model m;
  Open(m, argv[2], threads);
  if (!serve) {
    for (size_t i = 0; i < m.inNames.size(); i++) {
      PrintIo("in", m.inNames[i], m.inTypes[i], m.inShapes[i]);
    }
    for (size_t i = 0; i < m.outNames.size(); i++) {
      PrintIo("out", m.outNames[i], m.outTypes[i], m.outShapes[i]);
    }
    return 0;
  }
  return Serve(m, threads);
}
