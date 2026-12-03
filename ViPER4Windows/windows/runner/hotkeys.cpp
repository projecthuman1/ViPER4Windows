#include "hotkeys.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <set>

namespace {

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> g_channel;
HWND g_window = nullptr;
std::set<int> g_registered;

int GetInt(const flutter::EncodableMap& m, const char* key) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return 0;
  if (const auto* v = std::get_if<int32_t>(&it->second)) return *v;
  if (const auto* v = std::get_if<int64_t>(&it->second))
    return static_cast<int>(*v);
  return 0;
}

void UnregisterAll() {
  for (int id : g_registered) UnregisterHotKey(g_window, id);
  g_registered.clear();
}

}  // namespace

void RegisterHotkeysChannel(flutter::BinaryMessenger* messenger, HWND window) {
  g_window = window;
  g_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "v4w/hotkeys", &flutter::StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const auto& m = call.method_name();
        if (m == "register") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args || !g_window) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          const int id = GetInt(*args, "id");
          const UINT mods = static_cast<UINT>(GetInt(*args, "mods"));
          const UINT vk = static_cast<UINT>(GetInt(*args, "vk"));
          if (g_registered.count(id)) {
            UnregisterHotKey(g_window, id);
            g_registered.erase(id);
          }
          // MOD_NOREPEAT: holding the keys fires once.
          const bool ok = RegisterHotKey(g_window, id, mods | MOD_NOREPEAT, vk);
          if (ok) g_registered.insert(id);
          result->Success(flutter::EncodableValue(ok != FALSE));
        } else if (m == "unregisterAll") {
          UnregisterAll();
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}

void HotkeysOnMessage(WPARAM id) {
  if (!g_channel) return;
  g_channel->InvokeMethod(
      "pressed", std::make_unique<flutter::EncodableValue>(
                     static_cast<int32_t>(id)));
}
