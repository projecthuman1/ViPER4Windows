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
constexpr wchar_t kRestarted[] = L"--restarted";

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

// Registers the logon task, or with [once] a task without a trigger that
// starts the app's window right away.
bool CreateTask(const wchar_t* name = kTaskName, bool once = false) {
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
    if (!once) {
      if (FAILED(triggers->Create(TASK_TRIGGER_LOGON, &trigger))) return false;
      ComPtr<ILogonTrigger> logon;
      if (FAILED(trigger->QueryInterface(IID_ILogonTrigger,
                                         reinterpret_cast<void**>(&logon))))
        return false;
      logon->put_Id(Bstr(L"Logon"));
      if (!user.empty()) logon->put_UserId(Bstr(user));
      logon->put_Delay(Bstr(L"PT15S"));  // let the audio stack come up first
    }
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
    exec->put_Arguments(Bstr(once ? kRestarted : L"--autostart"));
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
      Bstr(name), def.p, TASK_CREATE_OR_UPDATE, userVar, emptyVar,
      TASK_LOGON_INTERACTIVE_TOKEN, sddl, &registered);
  VariantClear(&userVar);
  VariantClear(&sddl);
  if (FAILED(hr) || !once) return SUCCEEDED(hr);
  ComPtr<IRunningTask> running;
  hr = registered->Run(emptyVar, &running);
  // Started before its entry goes (taken away too early, it never starts).
  for (int i = 0; SUCCEEDED(hr) && running && i < 50; i++) {
    TASK_STATE state = TASK_STATE_UNKNOWN;
    running->Refresh();
    if (FAILED(running->get_State(&state)) || state == TASK_STATE_RUNNING) {
      break;
    }
    Sleep(100);
  }
  // Only the entry goes: what it started keeps running.
  root->DeleteTask(Bstr(name), 0);
  return SUCCEEDED(hr);
}

// Whether files in %APPDATA%\ViPER4Windows land in a packaged app's copy.
bool AppDataRedirected() {
  wchar_t appData[MAX_PATH];
  const DWORD n = GetEnvironmentVariableW(L"APPDATA", appData, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) return false;
  const std::wstring dir = std::wstring(appData) + L"\\ViPER4Windows";
  CreateDirectoryW(dir.c_str(), nullptr);
  const std::wstring probe =
      dir + L"\\.probe-" + std::to_wstring(GetCurrentProcessId());
  HANDLE f = CreateFileW(probe.c_str(), GENERIC_WRITE | DELETE, 0, nullptr,
                         CREATE_ALWAYS,
                         FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE,
                         nullptr);
  if (f == INVALID_HANDLE_VALUE) return false;
  std::wstring real(1024, L'\0');
  const DWORD len = GetFinalPathNameByHandleW(
      f, real.data(), static_cast<DWORD>(real.size()), FILE_NAME_NORMALIZED);
  CloseHandle(f);
  if (len == 0 || len >= real.size()) return false;
  real.resize(len);
  return real.find(L"\\Packages\\") != std::wstring::npos &&
         real.find(L"\\LocalCache\\Roaming\\") != std::wstring::npos;
}

}  // namespace

bool RestartOutsideRedirectedAppData() {
  // Once only: if it did not help, run as it is.
  if (wcsstr(GetCommandLineW(), kRestarted) != nullptr) return false;
  return AppDataRedirected() && CreateTask(L"ViPER4Windows Restart", true);
}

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
