#include "task_reminders.h"
#include "../resource.h"
#include <shellapi.h>
#include <sddl.h>
#include <taskschd.h>
#include <wrl/client.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>
#include <algorithm>
#include <chrono>
#include <memory>

namespace prism {
namespace {
using namespace winrt::Windows::Data::Json;
using Microsoft::WRL::ComPtr;
constexpr int64_t grace = 10 * 60 * 1000;

struct Lock {
  explicit Lock(const Profile& profile)
      : mutex(CreateMutexW(nullptr, FALSE, profile.Name(L"alarms").c_str())) {
    if (!mutex) return;
    auto status = WaitForSingleObject(mutex.get(), 10000);
    acquired = status == WAIT_OBJECT_0 || status == WAIT_ABANDONED;
  }
  ~Lock() { if (acquired) ReleaseMutex(mutex.get()); }
  Handle mutex;
  bool acquired = false;
};
struct StringArg {
  explicit StringArg(const std::wstring& text) : value(SysAllocString(text.c_str())) {}
  ~StringArg() { SysFreeString(value); }
  StringArg(const StringArg&) = delete;
  operator BSTR() const { return value; }
  BSTR value;
};
std::wstring Sid() {
  HANDLE raw = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &raw)) return {};
  Handle handle(raw);
  DWORD size = 0;
  GetTokenInformation(handle.get(), TokenUser, nullptr, 0, &size);
  if (!size) return {};
  std::vector<BYTE> bytes(size);
  if (!GetTokenInformation(handle.get(), TokenUser, bytes.data(), size, &size)) return {};
  LPWSTR text = nullptr;
  if (!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(bytes.data())->User.Sid, &text)) return {};
  std::wstring value(text);
  LocalFree(text);
  return value;
}
std::wstring Utc(int64_t stamp) {
  // Task Scheduler boundaries are specified to the second. Round up so a
  // fractional timestamp never becomes an early delivery. Both boundaries
  // use the same rule and retain their ten-minute distance.
  stamp = (stamp + 999) / 1000 * 1000;
  ULARGE_INTEGER ticks{};
  ticks.QuadPart = (static_cast<ULONGLONG>(stamp) + 11644473600000ull) * 10000ull;
  FILETIME file{ticks.LowPart, ticks.HighPart};
  SYSTEMTIME utc{};
  if (!FileTimeToSystemTime(&file, &utc)) return {};
  wchar_t text[32]{};
  swprintf_s(text, L"%04u-%02u-%02uT%02u:%02u:%02uZ", utc.wYear, utc.wMonth, utc.wDay,
             utc.wHour, utc.wMinute, utc.wSecond);
  return text;
}
// A 1.3 alarm may still have a registered one-shot task. Only an exact
// SID, generation, action and executable match is eligible for handover.
// Disable that one registration after installing its replacement. The
// original 1.3 database and program are never edited or opened here.
bool RetireLegacy(ITaskFolder* folder, const Profile& profile, const std::wstring& sid,
                  const std::wstring& token) {
  const bool test = !profile.qa.empty();
  if (test && (!profile.scheduler_test || token.rfind(L"qa-", 0) != 0)) return true;
  if (!test && (token.size() != 32 || token.find_first_not_of(L"0123456789abcdef") != std::wstring::npos))
    return true;
  ComPtr<IRegisteredTask> legacy;
  HRESULT status = folder->GetTask(StringArg(L"Prism-G1-" + sid + L"-" + token), &legacy);
  if (status == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) ||
      status == HRESULT_FROM_WIN32(ERROR_PATH_NOT_FOUND)) return true;
  if (FAILED(status)) return false;
  ComPtr<ITaskDefinition> definition;
  ComPtr<IActionCollection> actions;
  ComPtr<IAction> action;
  ComPtr<IExecAction> exec;
  LONG count = 0;
  if (FAILED(legacy->get_Definition(&definition)) || FAILED(definition->get_Actions(&actions)) ||
      FAILED(actions->get_Count(&count)) || count != 1 || FAILED(actions->get_Item(1, &action)) ||
      FAILED(action.As(&exec))) return false;
  BSTR path = nullptr;
  BSTR args = nullptr;
  const HRESULT path_result = exec->get_Path(&path);
  std::unique_ptr<OLECHAR, decltype(&SysFreeString)> free_path(path, SysFreeString);
  const HRESULT args_result = exec->get_Arguments(&args);
  std::unique_ptr<OLECHAR, decltype(&SysFreeString)> free_args(args, SysFreeString);
  if (FAILED(path_result) || FAILED(args_result) || !path || !args) return false;
  const std::wstring expected = L"--alarm " + token + (test ? L" --qa " + profile.qa : L"");
  if (expected != args || (test ? fs::path(path) != Executable()
                                : _wcsicmp(fs::path(path).filename().c_str(), L"Prism.exe") != 0))
    return false;
  VARIANT_BOOL enabled = VARIANT_FALSE;
  return SUCCEEDED(legacy->get_Enabled(&enabled)) &&
         (enabled == VARIANT_FALSE || SUCCEEDED(legacy->put_Enabled(VARIANT_FALSE)));
}
// Use Schedule.Service via the typed COM interfaces. Only an opaque generation
// token and this profile's absolute directory appear in Task Scheduler.
bool Task(const Profile& p, const std::wstring& token, int64_t at) {
  if (!SafeId(token, true)) return false;
  if (!p.qa.empty() && !p.scheduler_test) return true;  // Local QA delivery harness.
  std::wstring sid = Sid();
  if (sid.empty()) return false;
  if (!p.qa.empty() && token.rfind(L"qa-", 0) != 0) return false;
  const StringArg name(L"Prism-G2-" + sid + L"-" + token);
  ComPtr<ITaskService> service;
  ComPtr<ITaskFolder> root;
  VARIANT none{};
  if (FAILED(CoCreateInstance(CLSID_TaskScheduler, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(service.GetAddressOf()))) ||
      FAILED(service->Connect(none, none, none, none)) ||
      FAILED(service->GetFolder(StringArg(L"\\"), &root))) return false;
  if (!at) {
    HRESULT status = root->DeleteTask(name, 0);
    return SUCCEEDED(status) || status == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
  }
  ComPtr<ITaskDefinition> def;
  ComPtr<ITaskSettings> settings;
  ComPtr<ITriggerCollection> triggers;
  ComPtr<ITrigger> trigger;
  ComPtr<IActionCollection> actions;
  ComPtr<IAction> action;
  ComPtr<IExecAction> exec;
  if (FAILED(service->NewTask(0, &def)) ||
      FAILED(def->get_Settings(&settings)) ||
      FAILED(settings->put_DisallowStartIfOnBatteries(VARIANT_FALSE)) ||
      FAILED(settings->put_StopIfGoingOnBatteries(VARIANT_FALSE)) ||
      FAILED(settings->put_WakeToRun(VARIANT_FALSE)) ||
      FAILED(settings->put_StartWhenAvailable(VARIANT_TRUE)) ||
      FAILED(settings->put_MultipleInstances(TASK_INSTANCES_IGNORE_NEW)) ||
      FAILED(settings->put_DeleteExpiredTaskAfter(StringArg(L"PT1H"))) ||
      FAILED(settings->put_ExecutionTimeLimit(StringArg(L"PT1M"))) ||
      FAILED(def->get_Triggers(&triggers)) ||
      FAILED(triggers->Create(TASK_TRIGGER_TIME, &trigger)) ||
      FAILED(trigger->put_StartBoundary(StringArg(Utc(at)))) ||
      FAILED(trigger->put_EndBoundary(StringArg(Utc(at + grace)))) ||
      FAILED(def->get_Actions(&actions)) ||
      FAILED(actions->Create(TASK_ACTION_EXEC, &action)) ||
      FAILED(action.As(&exec)) ||
      FAILED(exec->put_Path(StringArg(Executable().wstring()))) ||
      FAILED(exec->put_Arguments(StringArg(L"--alarm " + token + p.ChildArgs())))) return false;
  StringArg account(sid);
  VARIANT user{};
  user.vt = VT_BSTR;
  user.bstrVal = account;
  ComPtr<IRegisteredTask> installed;
  if (FAILED(root->RegisterTaskDefinition(name, def.Get(), TASK_CREATE_OR_UPDATE, user, none,
                                           TASK_LOGON_INTERACTIVE_TOKEN, none, &installed))) return false;
  if (RetireLegacy(root.Get(), p, sid, token)) return true;
  root->DeleteTask(name, 0);
  return false;
}
JsonObject Load(const Profile& profile) {
  const auto file = profile.root / L"reminders.json";
  auto content = ReadFileBounded(file, 4 * 1024 * 1024);
  if (!content) {
    std::error_code error;
    if (fs::exists(file, error) || error) throw winrt::hresult_error(E_FAIL);
    JsonObject empty;
    empty.SetNamedValue(L"pending", JsonObject());
    empty.SetNamedValue(L"receipts", JsonArray());
    return empty;
  }
  return JsonObject::Parse(Wide(*content));
}
bool Save(const Profile& p, const JsonObject& data) {
  auto bytes = Utf8(data.Stringify());
  return !bytes.empty() && bytes.size() <= 4 * 1024 * 1024 &&
         ReplaceFileAtomic(p.root / L"reminders.json", bytes);
}
bool Balloon() {
  HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", L"Prism", WS_POPUP,
                                0, 0, 0, 0, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  if (!window) return false;
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = 2;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  icon.uFlags = NIF_ICON | NIF_TIP;
  wcscpy_s(icon.szTip, L"Prism");
  bool added = Shell_NotifyIconW(NIM_ADD, &icon) != FALSE;
  bool shown = false;
  if (added) {
    icon.uFlags = NIF_INFO;
    icon.dwInfoFlags = NIIF_NONE | NIIF_NOSOUND | NIIF_RESPECT_QUIET_TIME;
    wcscpy_s(icon.szInfoTitle, L"Prism");
    wcscpy_s(icon.szInfo, L"到了你约好的时间");
    shown = Shell_NotifyIconW(NIM_MODIFY, &icon) != FALSE;
    // Keep the owner alive while Explorer obtains the balloon, without an
    // engine, a visible application window, or an additional runtime.
    const ULONGLONG until = GetTickCount64() + 1500;
    while (shown && GetTickCount64() < until) {
      MsgWaitForMultipleObjects(0, nullptr, FALSE, 100, QS_ALLINPUT);
      MSG msg{};
      while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
    }
    Shell_NotifyIconW(NIM_DELETE, &icon);
  }
  DestroyWindow(window);
  return shown;
}
}
bool TaskReminders::Schedule(const std::wstring& id, const std::wstring& token, int64_t at) {
  if (!SafeId(id) || !SafeId(token, true) || at <= NowMs() || at >= 253402300799000LL) return false;
  Lock lock(profile_);
  if (!lock.acquired) return false;
  JsonObject data = Load(profile_);
  auto pending = data.GetNamedObject(L"pending");
  auto receipts = data.GetNamedArray(L"receipts");
  for (const auto& entry : receipts)
    if (entry.GetObject().GetNamedString(L"token") == token) return false;
  for (auto entry : pending)
    if (entry.Key() != id && entry.Value().GetObject().GetNamedString(L"token") == token) return false;
  std::wstring old;
  if (pending.HasKey(id)) old = pending.GetNamedObject(id).GetNamedString(L"token");
  JsonObject value;
  value.SetNamedValue(L"token", JsonValue::CreateStringValue(token));
  value.SetNamedValue(L"epochMs", JsonValue::CreateNumberValue(static_cast<double>(at)));
  pending.SetNamedValue(id, value);
  // Retire the stale token durably *before* talking to the scheduler.
  // If registration fails, a late old task can only exit without delivery.
  if (!Save(profile_, data)) return false;
  if (!old.empty() && old != token) Task(profile_, old, 0);
  return Task(profile_, token, at);
}
bool TaskReminders::Cancel(const std::wstring& id) {
  if (!SafeId(id)) return false;
  Lock lock(profile_);
  if (!lock.acquired) return false;
  auto data = Load(profile_);
  auto pending = data.GetNamedObject(L"pending");
  if (!pending.HasKey(id)) return true;
  std::wstring token(pending.GetNamedObject(id).GetNamedString(L"token"));
  pending.Remove(id);
  if (!Save(profile_, data)) return false;
  return Task(profile_, token, 0);
}
std::vector<Receipt> TaskReminders::Receipts() {
  Lock lock(profile_);
  if (!lock.acquired) throw winrt::hresult_error(E_FAIL);
  auto data = Load(profile_);
  auto list = data.GetNamedArray(L"receipts");
  std::vector<Receipt> rows;
  for (auto item : list) {
    auto row = item.GetObject();
    rows.push_back({std::wstring(row.GetNamedString(L"id")), std::wstring(row.GetNamedString(L"token")),
                    std::wstring(row.GetNamedString(L"status")),
                    static_cast<int64_t>(row.GetNamedNumber(L"deliveredAt"))});
  }
  return rows;
}
int TaskReminders::Deliver() {
  // Do not hold the cross-process lock during the Explorer round-trip.
  const auto& token = profile_.alarm;
  {
    Lock lock(profile_);
    if (!lock.acquired) return 1;
    const int64_t now = NowMs();
    auto data = Load(profile_);
    auto pending = data.GetNamedObject(L"pending");
    std::wstring id;
    int64_t due = 0;
    for (auto entry : pending) {
      auto row = entry.Value().GetObject();
      if (row.GetNamedString(L"token") != token) continue;
      id = entry.Key();
      due = static_cast<int64_t>(row.GetNamedNumber(L"epochMs"));
      break;
    }
    if (id.empty() || now < due) return 0;
    bool expired = now - due >= grace;
    JsonObject claim;
    claim.SetNamedValue(L"id", JsonValue::CreateStringValue(id));
    claim.SetNamedValue(L"token", JsonValue::CreateStringValue(token));
    claim.SetNamedValue(L"deliveredAt", JsonValue::CreateNumberValue(static_cast<double>(now)));
    claim.SetNamedValue(L"status", JsonValue::CreateStringValue(expired ? L"expired" : L"unknown"));
    auto receipts = data.GetNamedArray(L"receipts");
    receipts.Append(claim);
    while (receipts.Size() > 4096) receipts.RemoveAt(0);
    pending.Remove(id);  // Atomic claim precedes delivery. Never replay after a crash.
    if (!Save(profile_, data)) return 1;
    if (expired) return 0;
  }
  const bool posted = Balloon();
  Lock lock(profile_);
  if (!lock.acquired) return 1;
  auto data = Load(profile_);
  for (auto entry : data.GetNamedArray(L"receipts")) {
    auto row = entry.GetObject();
    if (row.GetNamedString(L"token") == token) {
      row.SetNamedValue(L"status", JsonValue::CreateStringValue(posted ? L"delivered" : L"failed"));
      return Save(profile_, data) && posted ? 0 : 1;
    }
  }
  return 1;
}
}  // namespace prism
