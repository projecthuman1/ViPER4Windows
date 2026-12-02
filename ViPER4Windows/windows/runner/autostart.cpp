#include "autostart.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <taskschd.h>

#include <memory>
#include <string>
#include <vector>

namespace {

constexpr wchar_t kTaskName[] = L"ViPER4Windows";

// Releases a COM pointer when it goes out of scope.
template <typename T>
struct ComPtr {
  T* p = nullptr;
  ~ComPtr() {
    if (p) p->Release();
  }
  T** operator&() { return &p; }
  T* operator->() const { return p; }
  explicit operator bool() const { return p != nullptr; }
};

struct Bstr {
  BSTR s;
  explicit Bstr(const std::wstring& v) : s(SysAllocString(v.c_str())) {}
  ~Bstr() { SysFreeString(s); }
  operator BSTR() const { return s; }
};

struct ComScope {
  bool uninit;
  ComScope() {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    uninit = SUCCEEDED(hr);
  }
  ~ComScope() {
    if (uninit) CoUninitialize();
  }
};

// DOMAIN\user of the logged-on user owning this process.
std::wstring CurrentUser() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return L"";
  DWORD len = 0;
  GetTokenInformation(token, TokenUser, nullptr, 0, &len);
  std::vector<BYTE> buf(len);
  std::wstring out;
  if (len && GetTokenInformation(token, TokenUser, buf.data(), len, &len)) {
    auto* tu = reinterpret_cast<TOKEN_USER*>(buf.data());
    wchar_t name[256], domain[256];
    DWORD n = 256, d = 256;
    SID_NAME_USE use;
    if (LookupAccountSidW(nullptr, tu->User.Sid, name, &n, domain, &d, &use)) {
      out = std::wstring(domain) + L"\\" + name;
    }
  }
  CloseHandle(token);
  return out;
}

std::wstring ExePath() {
  wchar_t path[MAX_PATH * 2];
  DWORD n = GetModuleFileNameW(nullptr, path, MAX_PATH * 2);
  return std::wstring(path, n);
}

bool GetRootFolder(ComPtr<ITaskService>& svc, ComPtr<ITaskFolder>& root) {
  if (FAILED(CoCreateInstance(CLSID_TaskScheduler, nullptr,
                              CLSCTX_INPROC_SERVER, IID_ITaskService,
                              reinterpret_cast<void**>(&svc))))
    return false;
  VARIANT empty;
  VariantInit(&empty);
  if (FAILED(svc->Connect(empty, empty, empty, empty))) return false;
  return SUCCEEDED(svc->GetFolder(Bstr(L"\\"), &root));
}

bool TaskExists() {
  ComScope com;
  ComPtr<ITaskService> svc;
  ComPtr<ITaskFolder> root;
  if (!GetRootFolder(svc, root)) return false;
  ComPtr<IRegisteredTask> task;
  return SUCCEEDED(root->GetTask(Bstr(kTaskName), &task)) && task;
}

bool DeleteTask() {
  ComScope com;
  ComPtr<ITaskService> svc;
  ComPtr<ITaskFolder> root;
  if (!GetRootFolder(svc, root)) return false;
  HRESULT hr = root->DeleteTask(Bstr(kTaskName), 0);
  return SUCCEEDED(hr) || hr == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
}

bool CreateTask() {
  ComScope com;
  ComPtr<ITaskService> svc;
  ComPtr<ITaskFolder> root;
  if (!GetRootFolder(svc, root)) return false;

  const std::wstring user = CurrentUser();
  const std::wstring exe = ExePath();
  const std::wstring dir = exe.substr(0, exe.find_last_of(L'\\'));

  ComPtr<ITaskDefinition> def;
  if (FAILED(svc->NewTask(0, &def))) return false;

  {
    ComPtr<IRegistrationInfo> info;
    if (SUCCEEDED(def->get_RegistrationInfo(&info))) {
      info->put_Author(Bstr(L"ViPER4Windows"));
      info->put_Description(
          Bstr(L"Starts ViPER4Windows in the tray when you sign in."));
    }
  }
  {
    ComPtr<IPrincipal> principal;
    if (FAILED(def->get_Principal(&principal))) return false;
    if (!user.empty()) principal->put_UserId(Bstr(user));
    principal->put_LogonType(TASK_LOGON_INTERACTIVE_TOKEN);
    // The app needs administrator rights (audio registry); a task with
    // highest privileges starts it without a UAC prompt at sign-in.
    principal->put_RunLevel(TASK_RUNLEVEL_HIGHEST);
  }
  {
    ComPtr<ITaskSettings> settings;
    if (SUCCEEDED(def->get_Settings(&settings))) {
      settings->put_StartWhenAvailable(VARIANT_TRUE);
      settings->put_DisallowStartIfOnBatteries(VARIANT_FALSE);
      settings->put_StopIfGoingOnBatteries(VARIANT_FALSE);
      settings->put_ExecutionTimeLimit(Bstr(L"PT0S"));  // no time limit
      settings->put_MultipleInstances(TASK_INSTANCES_IGNORE_NEW);
    }
  }
  {
    ComPtr<ITriggerCollection> triggers;
    if (FAILED(def->get_Triggers(&triggers))) return false;
    ComPtr<ITrigger> trigger;
    if (FAILED(triggers->Create(TASK_TRIGGER_LOGON, &trigger))) return false;
    ComPtr<ILogonTrigger> logon;
    if (FAILED(trigger->QueryInterface(IID_ILogonTrigger,
                                       reinterpret_cast<void**>(&logon))))
      return false;
    logon->put_Id(Bstr(L"Logon"));
    if (!user.empty()) logon->put_UserId(Bstr(user));
    logon->put_Delay(Bstr(L"PT15S"));  // let the audio stack come up first
  }
  {
    ComPtr<IActionCollection> actions;
    if (FAILED(def->get_Actions(&actions))) return false;
    ComPtr<IAction> action;
    if (FAILED(actions->Create(TASK_ACTION_EXEC, &action))) return false;
    ComPtr<IExecAction> exec;
    if (FAILED(action->QueryInterface(IID_IExecAction,
                                      reinterpret_cast<void**>(&exec))))
      return false;
    exec->put_Path(Bstr(exe));
    exec->put_Arguments(Bstr(L"--autostart"));
    exec->put_WorkingDirectory(Bstr(dir));
  }

  VARIANT userVar, emptyVar;
  VariantInit(&emptyVar);
  VariantInit(&userVar);
  if (!user.empty()) {
    userVar.vt = VT_BSTR;
    userVar.bstrVal = SysAllocString(user.c_str());
  }
  VARIANT sddl;
  VariantInit(&sddl);
  sddl.vt = VT_BSTR;
  sddl.bstrVal = SysAllocString(L"");
  ComPtr<IRegisteredTask> registered;
  HRESULT hr = root->RegisterTaskDefinition(
      Bstr(kTaskName), def.p, TASK_CREATE_OR_UPDATE, userVar, emptyVar,
      TASK_LOGON_INTERACTIVE_TOKEN, sddl, &registered);
  VariantClear(&userVar);
  VariantClear(&sddl);
  return SUCCEEDED(hr);
}

}  // namespace

void RegisterAutostartChannel(flutter::BinaryMessenger* messenger) {
  static std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      channel;
  channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "v4w/autostart",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const auto& m = call.method_name();
        if (m == "isEnabled") {
          result->Success(flutter::EncodableValue(TaskExists()));
        } else if (m == "setEnabled") {
          bool enable = false;
          if (const auto* args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("enabled"));
            if (it != args->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) enable = *b;
            }
          }
          result->Success(
              flutter::EncodableValue(enable ? CreateTask() : DeleteTask()));
        } else {
          result->NotImplemented();
        }
      });
}
