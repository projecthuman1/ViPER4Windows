#include "apo_registry.h"

#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <aclapi.h>
#include <sddl.h>
#include <windows.h>

#include <algorithm>
#include <cwctype>
#include <sstream>
#include <string>
#include <thread>

namespace {

constexpr wchar_t kRenderRoot[] =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render";

constexpr wchar_t kViperClsid[] = L"{B5A2C3D4-E6F7-4A8B-9C0D-1E2F3A4B5C6D}";

// Modes property value used by AudioEndpointBuilder when the endpoint has no
// custom mode list. {C18E2F7E-...} is the inert "raw" mode.
constexpr wchar_t kDefaultMode[] = L"{C18E2F7E-933D-4965-B7D1-1EEF228D2AF3}";

// PKEY_FX (d04e05a6) effect CLSID slots:
//   ,5 PKEY_FX_StreamEffectClsid     REG_SZ
//   ,6 PKEY_FX_ModeEffectClsid       REG_SZ
//   ,7 PKEY_FX_EndpointEffectClsid   REG_SZ
//   ,13 PKEY_CompositeFX_StreamEffectClsid     REG_MULTI_SZ (effect chain)
//   ,14 PKEY_CompositeFX_ModeEffectClsid       REG_MULTI_SZ
//   ,15 PKEY_CompositeFX_EndpointEffectClsid   REG_MULTI_SZ
// PKEY_FX_PROCESSINGMODES (d3993a3f) modes slots hold REG_MULTI_SZ mode-id
// GUIDs, not CLSIDs.
constexpr wchar_t kClsidSfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5";
constexpr wchar_t kClsidMfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},6";
constexpr wchar_t kClsidCompositeSfx[] =
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13";
constexpr wchar_t kClsidCompositeMfx[] =
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},14";
constexpr wchar_t kModesSfx[] = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},5";
constexpr wchar_t kModesMfx[] = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},6";
constexpr wchar_t kPkeyEfxStream[] =
    L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5";

std::wstring FormatHr(LSTATUS rc) {
  wchar_t buf[256];
  DWORD n = FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM, nullptr,
                           static_cast<DWORD>(rc), 0, buf,
                           sizeof(buf) / sizeof(buf[0]), nullptr);
  std::wstring text;
  if (n > 0) {
    text.assign(buf, n);
    while (!text.empty() && (text.back() == L'\r' || text.back() == L'\n')) {
      text.pop_back();
    }
  }
  std::wostringstream os;
  os << L"0x" << std::hex << static_cast<unsigned long>(rc);
  if (!text.empty())
    os << L" (" << text << L")";
  return os.str();
}

std::string Narrow(const std::wstring &w) {
  if (w.empty())
    return {};
  int sz = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                               nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(sz), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                      out.data(), sz, nullptr, nullptr);
  return out;
}

std::wstring Widen(const std::string &s) {
  if (s.empty())
    return {};
  int sz = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                               nullptr, 0);
  std::wstring out(static_cast<size_t>(sz), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), sz);
  return out;
}

// Enable SeTakeOwnership, SeRestore, SeBackup on the current process token.
bool EnableTakeOwnershipPrivileges(std::wstring *err) {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(),
                        TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
    if (err)
      *err = L"OpenProcessToken: " + FormatHr(GetLastError());
    return false;
  }
  struct {
    DWORD count;
    LUID_AND_ATTRIBUTES privs[3];
  } tp{};
  tp.count = 3;
  const wchar_t *names[3] = {SE_TAKE_OWNERSHIP_NAME, SE_RESTORE_NAME,
                             SE_BACKUP_NAME};
  for (int i = 0; i < 3; ++i) {
    if (!LookupPrivilegeValueW(nullptr, names[i], &tp.privs[i].Luid)) {
      if (err)
        *err = L"LookupPrivilegeValue: " + FormatHr(GetLastError());
      CloseHandle(token);
      return false;
    }
    tp.privs[i].Attributes = SE_PRIVILEGE_ENABLED;
  }
  AdjustTokenPrivileges(token, FALSE, reinterpret_cast<PTOKEN_PRIVILEGES>(&tp),
                        sizeof(tp), nullptr, nullptr);
  DWORD rc = GetLastError();
  CloseHandle(token);
  if (rc == ERROR_NOT_ALL_ASSIGNED) {
    if (err)
      *err = L"AdjustTokenPrivileges: ERROR_NOT_ALL_ASSIGNED (some "
             L"privileges are missing from the process token)";
    return false;
  }
  if (rc != ERROR_SUCCESS) {
    if (err)
      *err = L"AdjustTokenPrivileges: " + FormatHr(rc);
    return false;
  }
  return true;
}

// Take ownership and grant Admin+SYSTEM FullControl on the FxProperties key.
LSTATUS RewriteFxPropertiesAcl(const std::wstring &fx_path,
                               std::wstring *diag) {
  HKEY key = nullptr;
  LSTATUS rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                             WRITE_OWNER | KEY_WOW64_64KEY, &key);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"open WRITE_OWNER: " + FormatHr(rc);
    return rc;
  }
  PSID admin_sid = nullptr;
  ConvertStringSidToSidW(L"S-1-5-32-544", &admin_sid);
  rc = SetSecurityInfo(key, SE_REGISTRY_KEY, OWNER_SECURITY_INFORMATION,
                       admin_sid, nullptr, nullptr, nullptr);
  RegCloseKey(key);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"SetSecurityInfo OWNER: " + FormatHr(rc);
    LocalFree(admin_sid);
    return rc;
  }

  rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                     WRITE_DAC | KEY_WOW64_64KEY, &key);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"open WRITE_DAC: " + FormatHr(rc);
    LocalFree(admin_sid);
    return rc;
  }
  PSID system_sid = nullptr;
  ConvertStringSidToSidW(L"S-1-5-18", &system_sid);
  EXPLICIT_ACCESS_W ea[2] = {};
  ea[0].grfAccessPermissions = KEY_ALL_ACCESS;
  ea[0].grfAccessMode = SET_ACCESS;
  ea[0].grfInheritance = SUB_CONTAINERS_AND_OBJECTS_INHERIT;
  ea[0].Trustee.TrusteeForm = TRUSTEE_IS_SID;
  ea[0].Trustee.TrusteeType = TRUSTEE_IS_GROUP;
  ea[0].Trustee.ptstrName = static_cast<LPWCH>(admin_sid);
  ea[1] = ea[0];
  ea[1].Trustee.ptstrName = static_cast<LPWCH>(system_sid);
  ea[1].Trustee.TrusteeType = TRUSTEE_IS_USER;
  PACL acl = nullptr;
  rc = SetEntriesInAclW(2, ea, nullptr, &acl);
  if (rc != ERROR_SUCCESS) {
    if (diag)
      *diag = L"SetEntriesInAcl: " + FormatHr(rc);
  } else {
    rc = SetSecurityInfo(key, SE_REGISTRY_KEY,
                         DACL_SECURITY_INFORMATION |
                             PROTECTED_DACL_SECURITY_INFORMATION,
                         nullptr, nullptr, acl, nullptr);
    if (rc != ERROR_SUCCESS && diag) {
      *diag = L"SetSecurityInfo DACL: " + FormatHr(rc);
    }
  }
  if (acl)
    LocalFree(acl);
  RegCloseKey(key);
  LocalFree(admin_sid);
  LocalFree(system_sid);
  return rc;
}

LSTATUS WriteSz(HKEY key, const wchar_t *name, const wchar_t *value) {
  return RegSetValueExW(
      key, name, 0, REG_SZ, reinterpret_cast<const BYTE *>(value),
      static_cast<DWORD>((wcslen(value) + 1) * sizeof(wchar_t)));
}

LSTATUS WriteMultiSzSingle(HKEY key, const wchar_t *name,
                           const wchar_t *value) {
  // REG_MULTI_SZ: <value>\0\0
  size_t vlen = wcslen(value);
  std::vector<wchar_t> buf(vlen + 2, L'\0');
  memcpy(buf.data(), value, vlen * sizeof(wchar_t));
  return RegSetValueExW(key, name, 0, REG_MULTI_SZ,
                        reinterpret_cast<const BYTE *>(buf.data()),
                        static_cast<DWORD>(buf.size() * sizeof(wchar_t)));
}

LSTATUS OpenOrCreateFxKey(const std::wstring &fx_path, REGSAM access,
                          HKEY *out_key) {
  LSTATUS rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                             access | KEY_WOW64_64KEY, out_key);
  if (rc == ERROR_FILE_NOT_FOUND) {
    DWORD dispo = 0;
    rc = RegCreateKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0, nullptr,
                         REG_OPTION_NON_VOLATILE, access | KEY_WOW64_64KEY,
                         nullptr, out_key, &dispo);
    if (rc == ERROR_ACCESS_DENIED) {
      // Some devices (e.g. USB wireless headset dongles) come without an
      // FxProperties key, and the endpoint key above it is owned by the
      // system, so admins may not add one. SeRestorePrivilege (enabled by
      // EnableTakeOwnershipPrivileges) lets a backup/restore create bypass
      // that check, the way Equalizer APO adds the key. The handle has full
      // access; later opens fix the new key's ACL if they need to.
      rc = RegCreateKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0, nullptr,
                           REG_OPTION_BACKUP_RESTORE, KEY_ALL_ACCESS | KEY_WOW64_64KEY,
                           nullptr, out_key, &dispo);
    }
  }
  return rc;
}

bool RegisterEndpoint(const std::wstring &endpoint_id, std::wstring *err) {
  std::wstring fx_path =
      std::wstring(kRenderRoot) + L"\\" + endpoint_id + L"\\FxProperties";

  HKEY key = nullptr;
  LSTATUS rc = OpenOrCreateFxKey(fx_path, KEY_SET_VALUE, &key);
  if (rc == ERROR_ACCESS_DENIED) {
    std::wstring acl_diag;
    LSTATUS acl_rc = RewriteFxPropertiesAcl(fx_path, &acl_diag);
    if (acl_rc != ERROR_SUCCESS) {
      if (err)
        *err = L"ACL rewrite failed: " + acl_diag;
      return false;
    }
    rc = OpenOrCreateFxKey(fx_path, KEY_SET_VALUE, &key);
  }
  if (rc != ERROR_SUCCESS) {
    if (err)
      *err = L"open FxProperties for write: " + FormatHr(rc);
    return false;
  }

  auto remove_if_multi_sz_clsid = [&](const wchar_t *name) {
    DWORD type = 0;
    DWORD bsz = 0;
    if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &bsz) !=
            ERROR_SUCCESS ||
        type != REG_MULTI_SZ || bsz == 0) {
      return;
    }
    std::vector<wchar_t> buf(bsz / sizeof(wchar_t) + 1, L'\0');
    if (RegQueryValueExW(key, name, nullptr, &type,
                         reinterpret_cast<BYTE *>(buf.data()),
                         &bsz) != ERROR_SUCCESS) {
      return;
    }
    if (_wcsicmp(buf.data(), kViperClsid) == 0) {
      RegDeleteValueW(key, name);
    }
  };
  remove_if_multi_sz_clsid(kModesMfx);
  remove_if_multi_sz_clsid(L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},7");

  WriteSz(key, kClsidSfx, kViperClsid);
  WriteSz(key, kClsidMfx, kViperClsid);
  WriteMultiSzSingle(key, kClsidCompositeSfx, kViperClsid);
  WriteMultiSzSingle(key, kClsidCompositeMfx, kViperClsid);

  DWORD type = 0, sz = 0;
  if (RegQueryValueExW(key, kModesSfx, nullptr, &type, nullptr, &sz) ==
      ERROR_FILE_NOT_FOUND) {
    WriteMultiSzSingle(key, kModesSfx, kDefaultMode);
  }
  if (RegQueryValueExW(key, kModesMfx, nullptr, &type, nullptr, &sz) ==
      ERROR_FILE_NOT_FOUND) {
    WriteMultiSzSingle(key, kModesMfx, kDefaultMode);
  }
  RegDeleteValueW(key, kPkeyEfxStream);

  RegCloseKey(key);
  return true;
}

bool ClsidRegistered(const wchar_t *clsid) {
  std::wstring path = std::wstring(L"SOFTWARE\\Classes\\CLSID\\") + clsid +
                      L"\\InprocServer32";
  HKEY k = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, path.c_str(), 0,
                    KEY_READ | KEY_WOW64_64KEY, &k) == ERROR_SUCCESS) {
    RegCloseKey(k);
    return true;
  }
  return false;
}

// Windows 11 fix: removes effect slots that reference COM classes which are
// not installed (the audio engine then drops the endpoint's whole effect
// chain, so ViPER never loads), rewrites missing/empty processing-mode lists
// and then performs a normal registration.
void WriteApoMetadata();

bool RepairEndpoint(const std::wstring &endpoint_id, std::wstring *err) {
  std::wstring fx_path =
      std::wstring(kRenderRoot) + L"\\" + endpoint_id + L"\\FxProperties";
  HKEY key = nullptr;
  LSTATUS rc = OpenOrCreateFxKey(fx_path, KEY_SET_VALUE | KEY_QUERY_VALUE, &key);
  if (rc == ERROR_ACCESS_DENIED) {
    std::wstring acl_diag;
    if (RewriteFxPropertiesAcl(fx_path, &acl_diag) != ERROR_SUCCESS) {
      if (err) *err = L"ACL rewrite failed: " + acl_diag;
      return false;
    }
    rc = OpenOrCreateFxKey(fx_path, KEY_SET_VALUE | KEY_QUERY_VALUE, &key);
  }
  if (rc != ERROR_SUCCESS) {
    if (err) *err = L"open FxProperties: " + FormatHr(rc);
    return false;
  }

  const wchar_t *slots[] = {
      L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},1",
      L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},2",
      L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},7",
      L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},15",
  };
  for (auto *name : slots) {
    DWORD type = 0, bsz = 0;
    if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &bsz) != ERROR_SUCCESS ||
        bsz == 0 || (type != REG_SZ && type != REG_MULTI_SZ)) {
      continue;
    }
    std::vector<wchar_t> buf(bsz / sizeof(wchar_t) + 2, L'\0');
    if (RegQueryValueExW(key, name, nullptr, &type,
                         reinterpret_cast<BYTE *>(buf.data()), &bsz) != ERROR_SUCCESS) {
      continue;
    }
    if (buf[0] == L'{' && !ClsidRegistered(buf.data())) {
      RegDeleteValueW(key, name);
    }
  }

  // Missing, empty or corrupted (CLSID instead of mode GUID) mode lists.
  for (auto *name : {kModesSfx, kModesMfx}) {
    DWORD type = 0, bsz = 0;
    bool rewrite = true;
    if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &bsz) == ERROR_SUCCESS &&
        type == REG_MULTI_SZ && bsz > 2 * sizeof(wchar_t)) {
      std::vector<wchar_t> buf(bsz / sizeof(wchar_t) + 2, L'\0');
      if (RegQueryValueExW(key, name, nullptr, &type,
                           reinterpret_cast<BYTE *>(buf.data()), &bsz) == ERROR_SUCCESS &&
          buf[0] == L'{' && _wcsicmp(buf.data(), kViperClsid) != 0) {
        rewrite = false;
      }
    }
    if (rewrite) WriteMultiSzSingle(key, name, kDefaultMode);
  }
  RegCloseKey(key);

  WriteApoMetadata();
  return RegisterEndpoint(endpoint_id, err);
}

// Global APO metadata (the audio engine looks the CLSID up here).
void WriteApoMetadata() {
  HKEY own = nullptr;
  if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\ViPER4Windows", 0, nullptr,
                      REG_OPTION_NON_VOLATILE, KEY_SET_VALUE | KEY_WOW64_64KEY,
                      nullptr, &own, nullptr) == ERROR_SUCCESS) {
    RegCloseKey(own);
  }
  HKEY apo = nullptr;
  std::wstring apo_path =
      std::wstring(L"SOFTWARE\\Classes\\AudioEngine\\AudioProcessingObjects\\") +
      kViperClsid;
  if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, apo_path.c_str(), 0, nullptr,
                      REG_OPTION_NON_VOLATILE, KEY_SET_VALUE | KEY_WOW64_64KEY,
                      nullptr, &apo, nullptr) == ERROR_SUCCESS) {
    WriteSz(apo, L"FriendlyName", L"ViPER4Windows Audio Effect");
    WriteSz(apo, L"Copyright", L"ViPER4Windows");
    WriteSz(apo, L"APOInterface0", L"{FD7F2B29-24D0-4B5C-B177-592C39F9CA10}");
    const std::pair<const wchar_t *, DWORD> dwords[] = {
        {L"MajorVersion", 1},         {L"MinorVersion", 0},
        {L"Flags", 15},               {L"MinInputConnections", 1},
        {L"MaxInputConnections", 1},  {L"MinOutputConnections", 1},
        {L"MaxOutputConnections", 1}, {L"MaxInstances", 0xFFFFFFFF},
        {L"NumAPOInterfaces", 1},
    };
    for (auto &[n, v] : dwords) {
      RegSetValueExW(apo, n, 0, REG_DWORD, reinterpret_cast<const BYTE *>(&v),
                     sizeof(DWORD));
    }
    RegCloseKey(apo);
  }
}

// Reads a string / multi-string registry value as raw UTF-16 text.
std::wstring ReadText(HKEY k, const wchar_t *name) {
  DWORD type = 0, size = 0;
  if (RegQueryValueExW(k, name, nullptr, &type, nullptr, &size) != ERROR_SUCCESS ||
      (type != REG_SZ && type != REG_MULTI_SZ && type != REG_EXPAND_SZ) || size == 0) {
    return L"";
  }
  std::wstring buf(size / sizeof(wchar_t) + 1, L'\0');
  if (RegQueryValueExW(k, name, nullptr, &type, reinterpret_cast<BYTE *>(buf.data()),
                       &size) != ERROR_SUCCESS) {
    return L"";
  }
  for (auto &c : buf) if (c == L'\0') c = L'\n';  // multi-sz -> lines
  while (!buf.empty() && buf.back() == L'\n') buf.pop_back();
  return buf;
}

bool ContainsNoCase(std::wstring hay, std::wstring needle) {
  for (auto &c : hay) c = towlower(c);
  for (auto &c : needle) c = towlower(c);
  return hay.find(needle) != std::wstring::npos;
}

// Active render endpoints with their name and whether ViPER is in any
// SFX/MFX slot. Native replacement for a PowerShell enumeration.
flutter::EncodableList ListRenderEndpoints() {
  flutter::EncodableList out;
  const wchar_t *root =
      L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Render";
  HKEY render = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, root, 0, KEY_READ | KEY_WOW64_64KEY,
                    &render) != ERROR_SUCCESS) {
    return out;
  }
  const wchar_t *fx_prefix = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},";
  for (DWORD i = 0;; ++i) {
    wchar_t sub[128];
    DWORD sub_len = 128;
    if (RegEnumKeyExW(render, i, sub, &sub_len, nullptr, nullptr, nullptr, nullptr) !=
        ERROR_SUCCESS) {
      break;
    }
    HKEY ep = nullptr;
    if (RegOpenKeyExW(render, sub, 0, KEY_READ | KEY_WOW64_64KEY, &ep) != ERROR_SUCCESS) {
      continue;
    }
    DWORD state = 0, sz = sizeof(state);
    const bool active =
        RegGetValueW(ep, nullptr, L"DeviceState", RRF_RT_REG_DWORD, nullptr, &state,
                     &sz) == ERROR_SUCCESS &&
        state == 1;
    if (!active) {
      RegCloseKey(ep);
      continue;
    }
    std::wstring name;
    HKEY props = nullptr;
    if (RegOpenKeyExW(ep, L"Properties", 0, KEY_READ | KEY_WOW64_64KEY, &props) ==
        ERROR_SUCCESS) {
      name = ReadText(props, L"{b3f8fa53-0004-438e-9003-51a46e139bfc},6");
      if (name.empty()) name = ReadText(props, L"{a45c254e-df1c-4efd-8020-67d146a850e0},2");
      RegCloseKey(props);
    }
    if (name.empty()) name = L"Unknown";
    bool registered = false;
    bool enhancements_off = false;
    HKEY fx = nullptr;
    if (RegOpenKeyExW(ep, L"FxProperties", 0, KEY_READ | KEY_WOW64_64KEY, &fx) ==
        ERROR_SUCCESS) {
      // Windows "Audio enhancements: Off" disables all effects incl. ViPER.
      DWORD off = 0, off_sz = sizeof(off);
      if (RegGetValueW(fx, nullptr, L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5",
                       RRF_RT_REG_DWORD, nullptr, &off, &off_sz) == ERROR_SUCCESS) {
        enhancements_off = off != 0;
      }
      for (const wchar_t *slot : {L"5", L"6", L"13", L"14"}) {
        if (ContainsNoCase(ReadText(fx, (std::wstring(fx_prefix) + slot).c_str()),
                           kViperClsid)) {
          registered = true;
        }
      }
      RegCloseKey(fx);
    }
    RegCloseKey(ep);
    out.push_back(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("id"), flutter::EncodableValue(Narrow(sub))},
        {flutter::EncodableValue("name"), flutter::EncodableValue(Narrow(name))},
        {flutter::EncodableValue("registered"), flutter::EncodableValue(registered)},
        {flutter::EncodableValue("enhancementsOff"), flutter::EncodableValue(enhancements_off)},
    }));
  }
  RegCloseKey(render);
  return out;
}

bool UnregisterEndpoint(const std::wstring &endpoint_id, std::wstring *err) {
  std::wstring fx_path =
      std::wstring(kRenderRoot) + L"\\" + endpoint_id + L"\\FxProperties";

  HKEY key = nullptr;
  LSTATUS rc =
      RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                    KEY_SET_VALUE | KEY_QUERY_VALUE | KEY_WOW64_64KEY, &key);
  if (rc == ERROR_FILE_NOT_FOUND) {
    return true;
  }
  if (rc == ERROR_ACCESS_DENIED) {
    std::wstring acl_diag;
    LSTATUS acl_rc = RewriteFxPropertiesAcl(fx_path, &acl_diag);
    if (acl_rc != ERROR_SUCCESS) {
      if (err)
        *err = L"ACL rewrite failed: " + acl_diag;
      return false;
    }
    rc = RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0,
                       KEY_SET_VALUE | KEY_QUERY_VALUE | KEY_WOW64_64KEY, &key);
  }
  if (rc != ERROR_SUCCESS) {
    if (err)
      *err = L"open FxProperties: " + FormatHr(rc);
    return false;
  }

  auto clear_if_viper_only = [&](const wchar_t *name) {
    DWORD type = 0;
    DWORD bsz = 0;
    if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &bsz) !=
            ERROR_SUCCESS ||
        bsz == 0) {
      return;
    }
    std::vector<wchar_t> buf(bsz / sizeof(wchar_t) + 1, L'\0');
    if (RegQueryValueExW(key, name, nullptr, &type,
                         reinterpret_cast<BYTE *>(buf.data()),
                         &bsz) != ERROR_SUCCESS) {
      return;
    }
    if (type == REG_SZ && _wcsicmp(buf.data(), kViperClsid) == 0) {
      RegDeleteValueW(key, name);
    } else if (type == REG_MULTI_SZ && _wcsicmp(buf.data(), kViperClsid) == 0 &&
               buf[wcslen(buf.data()) + 1] == L'\0') {
      RegDeleteValueW(key, name);
    }
  };
  clear_if_viper_only(kClsidSfx);
  clear_if_viper_only(kClsidMfx);
  clear_if_viper_only(kClsidCompositeSfx);
  clear_if_viper_only(kClsidCompositeMfx);

  RegCloseKey(key);
  return true;
}

// ---------------------------------------------------------------------------
// Mic Mix: capture-side APO (separate COM class in the same DLL) that mixes
// the app's MIC channels into a microphone.
// ---------------------------------------------------------------------------
constexpr wchar_t kCaptureRoot[] =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\MMDevices\\Audio\\Capture";
constexpr wchar_t kMicMixClsid[] = L"{6F1E4B2A-9C3D-4E5F-8A7B-0C1D2E3F4A5B}";
constexpr wchar_t kDisableSysFx[] = L"{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5";
// Windows 11 effect packs (e.g. Microsoft "Voice Clarity") are attached to an
// endpoint with this value; while it is set, Windows loads the pack's effects
// and ignores the endpoint's own SFX entry, so the Mic Mix APO never runs.
constexpr wchar_t kEffectPack[] = L"{9e6136e0-57ab-4949-b57a-3627be142855},100";
constexpr wchar_t kMicBackupRoot[] = L"SOFTWARE\\ViPER4Windows\\MicMixBackup\\";

std::wstring BareEndpointGuid(const std::wstring &id) {
  // Accepts "{0.0.1.00000000}.{guid}", "{guid}" or "guid".
  auto pos = id.rfind(L'{');
  std::wstring g = pos == std::wstring::npos ? L"{" + id + L"}" : id.substr(pos);
  for (auto &c : g) c = static_cast<wchar_t>(towlower(c));
  return g;
}

bool EnsureMicMixComRegistered(std::wstring *err) {
  // Same DLL as the main ViPER APO.
  wchar_t dll[MAX_PATH] = {};
  DWORD sz = sizeof(dll);
  std::wstring main_inproc =
      std::wstring(L"SOFTWARE\\Classes\\CLSID\\") + kViperClsid + L"\\InprocServer32";
  if (RegGetValueW(HKEY_LOCAL_MACHINE, main_inproc.c_str(), nullptr,
                   RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY, nullptr, dll, &sz) != ERROR_SUCCESS ||
      dll[0] == 0) {
    if (err) *err = L"ViPER4WindowsAPO.dll is not registered (reinstall ViPER4Windows)";
    return false;
  }
  HKEY k = nullptr;
  std::wstring cls = std::wstring(L"SOFTWARE\\Classes\\CLSID\\") + kMicMixClsid;
  if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, cls.c_str(), 0, nullptr, 0,
                      KEY_SET_VALUE | KEY_WOW64_64KEY, nullptr, &k, nullptr) != ERROR_SUCCESS) {
    if (err) *err = L"cannot write COM registration";
    return false;
  }
  WriteSz(k, nullptr, L"ViPER4Windows Mic Mix");
  RegCloseKey(k);
  if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, (cls + L"\\InprocServer32").c_str(), 0, nullptr, 0,
                      KEY_SET_VALUE | KEY_WOW64_64KEY, nullptr, &k, nullptr) != ERROR_SUCCESS) {
    if (err) *err = L"cannot write COM registration";
    return false;
  }
  WriteSz(k, nullptr, dll);
  WriteSz(k, L"ThreadingModel", L"Both");
  RegCloseKey(k);

  std::wstring apo = std::wstring(L"SOFTWARE\\Classes\\AudioEngine\\AudioProcessingObjects\\") +
                     kMicMixClsid;
  if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, apo.c_str(), 0, nullptr, 0,
                      KEY_SET_VALUE | KEY_WOW64_64KEY, nullptr, &k, nullptr) == ERROR_SUCCESS) {
    WriteSz(k, L"FriendlyName", L"ViPER4Windows Mic Mix");
    WriteSz(k, L"Copyright", L"ViPER4Windows");
    WriteSz(k, L"APOInterface0", L"{FD7F2B29-24D0-4B5C-B177-592C39F9CA10}");
    const std::pair<const wchar_t *, DWORD> dwords[] = {
        {L"MajorVersion", 1},         {L"MinorVersion", 0},
        {L"Flags", 15},               {L"MinInputConnections", 1},
        {L"MaxInputConnections", 1},  {L"MinOutputConnections", 1},
        {L"MaxOutputConnections", 1}, {L"MaxInstances", 0xFFFFFFFF},
        {L"NumAPOInterfaces", 1},
    };
    for (auto &[n, v] : dwords) {
      RegSetValueExW(k, n, 0, REG_DWORD, reinterpret_cast<const BYTE *>(&v), sizeof(DWORD));
    }
    RegCloseKey(k);
  }
  return true;
}

LSTATUS OpenMicFx(const std::wstring &guid, HKEY *key, std::wstring *err) {
  std::wstring fx_path = std::wstring(kCaptureRoot) + L"\\" + guid + L"\\FxProperties";
  LSTATUS rc = OpenOrCreateFxKey(fx_path, KEY_SET_VALUE | KEY_QUERY_VALUE, key);
  if (rc == ERROR_ACCESS_DENIED) {
    std::wstring diag;
    LSTATUS acl_rc = RewriteFxPropertiesAcl(fx_path, &diag);
    if (acl_rc == ERROR_FILE_NOT_FOUND) {
      if (err)
        *err = L"this microphone has no effects key (FxProperties) and Windows "
               L"refused to create one (access denied)";
      return ERROR_ACCESS_DENIED;
    }
    if (acl_rc != ERROR_SUCCESS) {
      if (err) *err = L"ACL rewrite failed: " + diag;
      return ERROR_ACCESS_DENIED;
    }
    rc = OpenOrCreateFxKey(fx_path, KEY_SET_VALUE | KEY_QUERY_VALUE, key);
  }
  if (rc != ERROR_SUCCESS && err) {
    *err = L"open mic FxProperties: " + FormatHr(rc);
    HKEY probe = nullptr;
    if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0, KEY_READ | KEY_WOW64_64KEY,
                      &probe) == ERROR_FILE_NOT_FOUND) {
      *err = L"this microphone has no effects key (FxProperties) and Windows "
             L"refused to create one: " + FormatHr(rc);
    } else if (probe) {
      RegCloseKey(probe);
    }
  }
  return rc;
}

bool ReadRaw(HKEY k, const wchar_t *name, DWORD *type, std::vector<BYTE> *data) {
  DWORD sz = 0;
  if (RegQueryValueExW(k, name, nullptr, type, nullptr, &sz) != ERROR_SUCCESS) return false;
  data->resize(sz);
  return RegQueryValueExW(k, name, nullptr, type, data->data(), &sz) == ERROR_SUCCESS;
}

// 2.10: the mic effect is an endpoint effect (EFX). Windows runs EFX on every
// stream of the microphone, also "raw" ones (e.g. Discord's "Bypass System
// Audio Input Processing"), which skip stream effects (SFX).
constexpr wchar_t kClsidEfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},7";
constexpr wchar_t kClsidCompositeEfx[] = L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},15";
constexpr wchar_t kModesEfx[] = L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},7";

const wchar_t *const kMicTouched[] = {
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},5",
    L"{d04e05a6-594b-4fb6-a80d-01af5eed7d1d},13",
    L"{d3993a3f-99c2-4402-b5ec-a92a0367664b},5",
    kDisableSysFx,
    kEffectPack,
    kClsidEfx,
    kClsidCompositeEfx,
    kModesEfx,
};

std::vector<std::wstring> ReadMultiSz(HKEY k, const wchar_t *name) {
  std::vector<std::wstring> out;
  DWORD type = 0;
  std::vector<BYTE> data;
  if (!ReadRaw(k, name, &type, &data) || data.empty()) return out;
  const wchar_t *p = reinterpret_cast<const wchar_t *>(data.data());
  const wchar_t *end = p + data.size() / sizeof(wchar_t);
  if (type == REG_SZ) {
    if (*p) out.emplace_back(p, wcsnlen(p, end - p));
    return out;
  }
  if (type != REG_MULTI_SZ) return out;
  while (p < end && *p) {
    size_t n = wcsnlen(p, end - p);
    out.emplace_back(p, n);
    p += n + 1;
  }
  return out;
}

LSTATUS WriteMultiSz(HKEY k, const wchar_t *name, const std::vector<std::wstring> &v) {
  std::wstring buf;
  for (auto &s : v) {
    buf += s;
    buf.push_back(L'\0');
  }
  buf.push_back(L'\0');
  return RegSetValueExW(k, name, 0, REG_MULTI_SZ, reinterpret_cast<const BYTE *>(buf.data()),
                        static_cast<DWORD>(buf.size() * sizeof(wchar_t)));
}

bool HasClsid(const std::vector<std::wstring> &v, const wchar_t *clsid) {
  for (auto &s : v)
    if (_wcsicmp(s.c_str(), clsid) == 0) return true;
  return false;
}

std::vector<std::wstring> ReadAbsent(HKEY bk) {
  return ReadMultiSz(bk, L"__absent");
}

// Puts back the original value of `name` from the backup (or removes it if
// it did not exist before Set up).
void RestoreMicValue(HKEY fx, HKEY bk, const wchar_t *name) {
  DWORD type = 0;
  std::vector<BYTE> data;
  if (bk && ReadRaw(bk, name, &type, &data)) {
    RegSetValueExW(fx, name, 0, type, data.data(), static_cast<DWORD>(data.size()));
  } else {
    RegDeleteValueW(fx, name);
  }
}

bool IsMicMixInstalled(const std::wstring &endpoint) {
  std::wstring fx_path =
      std::wstring(kCaptureRoot) + L"\\" + BareEndpointGuid(endpoint) + L"\\FxProperties";
  HKEY fx = nullptr;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, fx_path.c_str(), 0, KEY_QUERY_VALUE | KEY_WOW64_64KEY,
                    &fx) != ERROR_SUCCESS) {
    return false;
  }
  const bool efx = HasClsid(ReadMultiSz(fx, kClsidCompositeEfx), kMicMixClsid) ||
                   HasClsid(ReadMultiSz(fx, kClsidEfx), kMicMixClsid);
  RegCloseKey(fx);
  // A 2.9 install (stream effect only) counts as "not set up": Set up again
  // moves it to the endpoint slot.
  if (!efx) return false;
  // An effect pack (re)attached by Windows overrides our entry: not working.
  DWORD pack_sz = 0;
  return RegGetValueW(HKEY_LOCAL_MACHINE, fx_path.c_str(), kEffectPack,
                      RRF_RT_ANY | RRF_SUBKEY_WOW6464KEY, nullptr, nullptr, &pack_sz) !=
         ERROR_SUCCESS;
}

bool InstallMicMix(const std::wstring &endpoint, std::wstring *err) {
  if (!EnsureMicMixComRegistered(err)) return false;
  const std::wstring guid = BareEndpointGuid(endpoint);
  HKEY fx = nullptr;
  if (OpenMicFx(guid, &fx, err) != ERROR_SUCCESS) return false;

  // Back up the values we change, once (a re-install keeps the first backup).
  HKEY bk = nullptr;
  DWORD dispo = 0;
  std::wstring bk_path = std::wstring(kMicBackupRoot) + guid;
  if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, bk_path.c_str(), 0, nullptr, 0,
                      KEY_SET_VALUE | KEY_QUERY_VALUE | KEY_WOW64_64KEY, nullptr, &bk,
                      &dispo) == ERROR_SUCCESS) {
    if (dispo == REG_CREATED_NEW_KEY) {
      std::wstring absent;
      for (auto *name : kMicTouched) {
        DWORD type = 0;
        std::vector<BYTE> data;
        if (ReadRaw(fx, name, &type, &data)) {
          RegSetValueExW(bk, name, 0, type, data.data(), static_cast<DWORD>(data.size()));
        } else {
          absent.append(name);
          absent.push_back(L'\0');
        }
      }
      absent.push_back(L'\0');
      RegSetValueExW(bk, L"__absent", 0, REG_MULTI_SZ,
                     reinterpret_cast<const BYTE *>(absent.data()),
                     static_cast<DWORD>(absent.size() * sizeof(wchar_t)));
    } else {
      // Backup made by an older version: add the effect pack value once.
      DWORD type = 0;
      std::vector<BYTE> data, have;
      if (ReadRaw(fx, kEffectPack, &type, &data) && !ReadRaw(bk, kEffectPack, &type, &have)) {
        RegSetValueExW(bk, kEffectPack, 0, type, data.data(), static_cast<DWORD>(data.size()));
      }
      // ...and the endpoint effect values (2.10), which older versions
      // never changed, so the current ones are the originals.
      auto absent = ReadAbsent(bk);
      bool absent_changed = false;
      for (auto *name : {kClsidEfx, kClsidCompositeEfx, kModesEfx}) {
        if (ReadRaw(bk, name, &type, &have) || HasClsid(absent, name)) continue;
        if (ReadRaw(fx, name, &type, &data)) {
          RegSetValueExW(bk, name, 0, type, data.data(), static_cast<DWORD>(data.size()));
        } else {
          absent.emplace_back(name);
          absent_changed = true;
        }
      }
      if (absent_changed) WriteMultiSz(bk, L"__absent", absent);
    }
    RegCloseKey(bk);
  }

  // Endpoint effect: keep any effect the device already has, ours last.
  auto chain = ReadMultiSz(fx, kClsidCompositeEfx);
  if (chain.empty()) chain = ReadMultiSz(fx, kClsidEfx);
  chain.erase(std::remove_if(chain.begin(), chain.end(),
                             [](const std::wstring &s) {
                               return _wcsicmp(s.c_str(), kMicMixClsid) == 0;
                             }),
              chain.end());
  chain.emplace_back(kMicMixClsid);
  WriteMultiSz(fx, kClsidCompositeEfx, chain);
  if (ReadMultiSz(fx, kClsidEfx).empty()) WriteSz(fx, kClsidEfx, kMicMixClsid);
  DWORD type = 0, sz = 0;
  if (RegQueryValueExW(fx, kModesEfx, nullptr, &type, nullptr, &sz) != ERROR_SUCCESS) {
    WriteMultiSzSingle(fx, kModesEfx, kDefaultMode);
  }

  // Not a stream effect any more (2.9 installed it there): it would run twice.
  HKEY bk_read = nullptr;
  RegOpenKeyExW(HKEY_LOCAL_MACHINE, bk_path.c_str(), 0, KEY_QUERY_VALUE | KEY_WOW64_64KEY,
                &bk_read);
  if (HasClsid(ReadMultiSz(fx, kClsidSfx), kMicMixClsid)) RestoreMicValue(fx, bk_read, kClsidSfx);
  if (HasClsid(ReadMultiSz(fx, kClsidCompositeSfx), kMicMixClsid))
    RestoreMicValue(fx, bk_read, kClsidCompositeSfx);
  if (bk_read) RegCloseKey(bk_read);

  RegDeleteValueW(fx, kEffectPack);  // an effect pack would replace our entry
  RegDeleteValueW(fx, kDisableSysFx);  // "audio enhancements" must be on
  RegCloseKey(fx);
  return true;
}

bool UninstallMicMix(const std::wstring &endpoint, std::wstring *err) {
  const std::wstring guid = BareEndpointGuid(endpoint);
  HKEY fx = nullptr;
  if (OpenMicFx(guid, &fx, err) != ERROR_SUCCESS) return false;
  HKEY bk = nullptr;
  std::wstring bk_path = std::wstring(kMicBackupRoot) + guid;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, bk_path.c_str(), 0, KEY_QUERY_VALUE | KEY_WOW64_64KEY,
                    &bk) == ERROR_SUCCESS) {
    DWORD type = 0;
    std::vector<BYTE> absent_raw;
    ReadRaw(bk, L"__absent", &type, &absent_raw);
    std::vector<std::wstring> absent;
    if (!absent_raw.empty()) {
      const wchar_t *p = reinterpret_cast<const wchar_t *>(absent_raw.data());
      const wchar_t *end = p + absent_raw.size() / sizeof(wchar_t);
      while (p < end && *p) {
        absent.emplace_back(p);
        p += wcslen(p) + 1;
      }
    }
    for (auto *name : kMicTouched) {
      std::vector<BYTE> data;
      if (ReadRaw(bk, name, &type, &data)) {
        RegSetValueExW(fx, name, 0, type, data.data(), static_cast<DWORD>(data.size()));
      } else if (std::find(absent.begin(), absent.end(), name) != absent.end()) {
        RegDeleteValueW(fx, name);
      }
    }
    RegCloseKey(bk);
    RegDeleteTreeW(HKEY_LOCAL_MACHINE, bk_path.c_str());
  }
  {
    // Whatever the backup said, none of our entries may stay behind.
    for (auto *name : {kClsidSfx, kClsidCompositeSfx, kClsidEfx}) {
      if (HasClsid(ReadMultiSz(fx, name), kMicMixClsid)) RegDeleteValueW(fx, name);
    }
    auto chain = ReadMultiSz(fx, kClsidCompositeEfx);
    if (HasClsid(chain, kMicMixClsid)) {
      chain.erase(std::remove_if(chain.begin(), chain.end(),
                                 [](const std::wstring &s) {
                                   return _wcsicmp(s.c_str(), kMicMixClsid) == 0;
                                 }),
                  chain.end());
      if (chain.empty()) RegDeleteValueW(fx, kClsidCompositeEfx);
      else WriteMultiSz(fx, kClsidCompositeEfx, chain);
    }
  }
  RegCloseKey(fx);
  return true;
}

void HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue> &call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto &method = call.method_name();
  const auto *args = std::get_if<flutter::EncodableMap>(call.arguments());

  std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(
      std::move(result));

  auto fail = [shared](const std::string &code, const std::wstring &msg) {
    shared->Error(code, Narrow(msg));
  };

  // Unsigned APOs only load when protected audiodg is off. Done natively
  // (was a dropped .ps1 run with -ExecutionPolicy Bypass on every start,
  // which behavior-based antivirus flags).
  if (method == "listRenderEndpoints") {
    shared->Success(flutter::EncodableValue(ListRenderEndpoints()));
    return;
  }
  if (method == "registerApoMetadata") {
    WriteApoMetadata();
    shared->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "ensureProtectedAudioDGDisabled") {
    const wchar_t *key = L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Audio";
    DWORD val = 0, sz = sizeof(val);
    LSTATUS rc = RegGetValueW(HKEY_LOCAL_MACHINE, key, L"DisableProtectedAudioDG",
                              RRF_RT_REG_DWORD | RRF_SUBKEY_WOW6464KEY, nullptr,
                              &val, &sz);
    if (rc == ERROR_SUCCESS && val == 1) {
      shared->Success(flutter::EncodableValue(std::string("OK")));
      return;
    }
    HKEY k = nullptr;
    if (RegCreateKeyExW(HKEY_LOCAL_MACHINE, key, 0, nullptr, 0,
                        KEY_SET_VALUE | KEY_WOW64_64KEY, nullptr, &k,
                        nullptr) != ERROR_SUCCESS) {
      fail("RegError", L"cannot open the Audio key");
      return;
    }
    val = 1;
    rc = RegSetValueExW(k, L"DisableProtectedAudioDG", 0, REG_DWORD,
                        reinterpret_cast<const BYTE *>(&val), sizeof(val));
    RegCloseKey(k);
    if (rc != ERROR_SUCCESS) {
      fail("RegError", L"cannot write DisableProtectedAudioDG");
      return;
    }
    shared->Success(flutter::EncodableValue(std::string("FIXED")));
    return;
  }

  if (method == "enablePrivileges") {
    std::thread([shared, fail]() {
      std::wstring err;
      bool ok = EnableTakeOwnershipPrivileges(&err);
      if (ok)
        shared->Success(flutter::EncodableValue(true));
      else
        fail("PrivilegeError", err);
    }).detach();
    return;
  }

  if (method == "micMixInstalled") {
    std::string id;
    if (args) {
      auto it = args->find(flutter::EncodableValue("endpoint_id"));
      if (it != args->end()) {
        if (auto *s = std::get_if<std::string>(&it->second)) id = *s;
      }
    }
    shared->Success(flutter::EncodableValue(!id.empty() && IsMicMixInstalled(Widen(id))));
    return;
  }

  if (method == "installMicMix" || method == "uninstallMicMix") {
    std::string id;
    if (args) {
      auto it = args->find(flutter::EncodableValue("endpoint_id"));
      if (it != args->end()) {
        if (auto *s = std::get_if<std::string>(&it->second)) id = *s;
      }
    }
    if (id.empty()) {
      shared->Error("ArgError", "missing endpoint_id");
      return;
    }
    const bool install = method == "installMicMix";
    std::thread([shared, id, install]() {
      std::wstring priv_err;
      if (!EnableTakeOwnershipPrivileges(&priv_err)) {
        shared->Error("PrivilegeError", Narrow(priv_err));
        return;
      }
      std::wstring err;
      bool ok = install ? InstallMicMix(Widen(id), &err) : UninstallMicMix(Widen(id), &err);
      if (ok) shared->Success(flutter::EncodableValue(true));
      else shared->Error("RegError", Narrow(err));
    }).detach();
    return;
  }

  if (method == "registerEndpoint" || method == "unregisterEndpoint" ||
      method == "repairEndpoint") {
    if (!args) {
      shared->Error("ArgError", "expected map arguments");
      return;
    }
    auto it = args->find(flutter::EncodableValue("endpoint_id"));
    if (it == args->end() || !std::holds_alternative<std::string>(it->second)) {
      shared->Error("ArgError", "missing endpoint_id");
      return;
    }
    std::string endpoint_id_narrow = std::get<std::string>(it->second);
    std::wstring endpoint_id = Widen(endpoint_id_narrow);
    const int op = method == "registerEndpoint" ? 0
                   : method == "repairEndpoint" ? 2
                                                : 1;
    std::thread([shared, endpoint_id, op]() {
      std::wstring priv_err;
      if (!EnableTakeOwnershipPrivileges(&priv_err)) {
        shared->Error("PrivilegeError", Narrow(priv_err));
        return;
      }
      std::wstring err;
      bool ok = op == 0   ? RegisterEndpoint(endpoint_id, &err)
                : op == 2 ? RepairEndpoint(endpoint_id, &err)
                          : UnregisterEndpoint(endpoint_id, &err);
      if (ok)
        shared->Success(flutter::EncodableValue(true));
      else
        shared->Error("RegError", Narrow(err));
    }).detach();
    return;
  }

  shared->NotImplemented();
}

} // namespace

void RegisterApoRegistryChannel(flutter::BinaryMessenger *messenger) {
  static std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      channel;
  channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "v4w/apo_registry",
      &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) { HandleMethodCall(call, std::move(result)); });
}
