#include "note_engine.h"

#include "note_core.h"
#include "stream_engine.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>
#include <vector>

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

// Never freed: its thread may outlive the window's statics when the process
// ends without closing the window.
NoteEngine &Notes() {
  static auto *e = new NoteEngine();
  return *e;
}

const EncodableValue *Arg(const EncodableMap *args, const char *key) {
  if (!args) return nullptr;
  auto it = args->find(EncodableValue(key));
  return it == args->end() || it->second.IsNull() ? nullptr : &it->second;
}

int IntArg(const EncodableMap *args, const char *key, int or_else) {
  const auto *v = Arg(args, key);
  if (!v) return or_else;
  if (auto *i = std::get_if<int32_t>(v)) return *i;
  if (auto *j = std::get_if<int64_t>(v)) return static_cast<int>(*j);
  return or_else;
}

double DoubleArg(const EncodableMap *args, const char *key, double or_else) {
  const auto *v = Arg(args, key);
  const auto *d = v ? std::get_if<double>(v) : nullptr;
  return d ? *d : or_else;
}

// The seconds heard of the Zaagify editor's song now (null: not playing).
EncodableValue SongHeard() {
  double sec = 0;
  return ClipHeardSeconds("zaag", &sec) ? EncodableValue(sec) : EncodableValue();
}

void HandleMethodCall(const flutter::MethodCall<EncodableValue> &call,
                      std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto &method = call.method_name();
  const auto *args = std::get_if<EncodableMap>(call.arguments());
  auto &engine = Notes();
  auto &mixer = engine.mixer();
  if (method == "on") {
    // { key: int, id: int, gain?: double = 1, minMs?: int = 0,
    //   tapId?: int, tapMs?: int, solo?: bool = false } -> the song's heard
    // seconds at this moment (see NoteStart).
    const auto heard = SongHeard();
    NoteStart n;
    n.key = IntArg(args, "key", 0);
    n.id = IntArg(args, "id", -1);
    n.gain = static_cast<float>(DoubleArg(args, "gain", 1.0));
    n.min_ms = IntArg(args, "minMs", 0);
    n.tap_id = IntArg(args, "tapId", -1);
    n.tap_ms = IntArg(args, "tapMs", 0);
    const auto *solo = Arg(args, "solo");
    if (const auto *b = solo ? std::get_if<bool>(solo) : nullptr) n.solo = *b;
    if (engine.IsOpen()) mixer.On(n);
    result->Success(heard);
    return;
  }
  if (method == "off") {
    // { key: int, fadeMs?: int = 12 } -> the song's heard seconds.
    const auto heard = SongHeard();
    if (engine.IsOpen()) mixer.Off(IntArg(args, "key", 0), IntArg(args, "fadeMs", 12));
    result->Success(heard);
    return;
  }
  if (method == "allOff") {
    if (engine.IsOpen()) mixer.AllOff(IntArg(args, "fadeMs", 12));
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "load") {
    // { id: int, pcm: Float32List (48 kHz stereo) }
    const auto *v = Arg(args, "pcm");
    const auto *pcm = v ? std::get_if<std::vector<float>>(v) : nullptr;
    if (!pcm) {
      result->Error("ArgError", "pcm required");
      return;
    }
    mixer.Load(IntArg(args, "id", 0), *pcm);
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "unload") {
    // { id: int }, or nothing: all of them. Notes that still play go on.
    if (Arg(args, "id")) mixer.Unload(IntArg(args, "id", 0));
    else mixer.UnloadAll();
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "setGain") {
    const double g = DoubleArg(args, "gain", 1.0);
    mixer.SetGain(static_cast<float>(g < 0 ? 0.0 : g > 4 ? 4.0 : g));
    result->Success(EncodableValue(true));
    return;
  }
  if (method == "open") {
    // -> { ok: bool, latencyMs: double (how far ahead it is written) }
    EncodableMap out;
    out[EncodableValue("ok")] = EncodableValue(engine.Open());
    out[EncodableValue("latencyMs")] = EncodableValue(engine.LatencyMs());
    result->Success(EncodableValue(out));
    return;
  }
  if (method == "close") {
    engine.Close();
    result->Success(EncodableValue(true));
    return;
  }
  result->NotImplemented();
}

}  // namespace

void RegisterNoteEngineChannel(flutter::BinaryMessenger *messenger) {
  static std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
  channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "v4w/notes", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}

void ShutdownNoteEngine() {
  Notes().Close();
  Notes().mixer().UnloadAll();
}
