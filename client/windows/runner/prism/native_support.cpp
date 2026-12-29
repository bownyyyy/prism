#include "native_support.h"
#include <shellapi.h>
#include <shlobj.h>
#include <algorithm>
#include <chrono>
#include <memory>

namespace prism {
std::wstring Wide(std::string_view s) {
  if (s.empty() || s.size() > INT_MAX) return {};
  int n = static_cast<int>(s.size());
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), n, nullptr, 0);
  std::wstring out(size, L'\0');
  if (size) MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), n, out.data(), size);
  return out;
}
std::string Utf8(std::wstring_view s) {
  if (s.empty() || s.size() > INT_MAX) return {};
  int n = static_cast<int>(s.size());
  int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, s.data(), n, nullptr, 0, nullptr, nullptr);
  std::string out(size, '\0');
  if (size) WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, s.data(), n, out.data(), size, nullptr, nullptr);
  return out;
}
fs::path Executable() {
  wchar_t path[32768]{};
  DWORD count = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
  return count && count < ARRAYSIZE(path) ? fs::path(path) : fs::path();
}
bool SafeId(std::wstring_view s, bool token) {
  return !s.empty() && s.size() <= (token ? 96u : 256u) &&
      std::all_of(s.begin(), s.end(), [=](wchar_t c) {
        return (c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z') ||
               (c >= L'0' && c <= L'9') || c == L'_' || c == L'-' ||
               (!token && (c == L':' || c == L'.'));
      });
}
std::wstring Profile::Name(const wchar_t* kind) const {
  std::wstring profile = qa.empty() ? L"default" : L"qa-" + qa;
  // Windows profile paths are case-insensitive, named kernel objects are
  // not. Different spellings of the same vault must share one writer.
  for (auto& c : profile) if (c >= L'A' && c <= L'Z') c = static_cast<wchar_t>(c - L'A' + L'a');
  return L"Local\\Prism.Generation.1." + profile + L"." + kind;
}
std::wstring Profile::ChildArgs() const {
  return L" --profile \"" + root.wstring() + L"\"" + (qa.empty() ? L"" : L" --qa " + qa);
}
std::optional<Profile> Profile::Parse() {
  int count = 0;
  auto argv = CommandLineToArgvW(GetCommandLineW(), &count);
  if (!argv) return {};
  std::unique_ptr<void, decltype(&LocalFree)> memory(argv, LocalFree);
  Profile out;
  fs::path requested;
  bool legacy = false;
  for (int i = 1; i < count; ++i) {
    std::wstring a(argv[i]);
    if (a == L"--apply-update") {
      if (++i >= count || !out.update_job.empty() || !fs::path(argv[i]).is_absolute()) return {};
      out.update_job = argv[i];
    } else if (a == L"--qa" || a == L"--profile" || a == L"--alarm" || a == L"--legacy-vault") {
      if (++i >= count || !*argv[i] || wcsncmp(argv[i], L"--", 2) == 0) return {};
      if (a == L"--qa") {
        if (!out.qa.empty() || !SafeId(argv[i], true)) return {};
        out.qa = argv[i];
      } else if (a == L"--alarm") {
        if (!out.alarm.empty() || !SafeId(argv[i], true)) return {};
        out.alarm = argv[i];
      } else if (a == L"--legacy-vault") {
        if (legacy || !fs::path(argv[i]).is_absolute()) return {};
        legacy = true;
      } else {
        if (!requested.empty()) return {};
        requested = argv[i];
      }
    } else if (a == L"--voice" || a == L"--capture") {
      out.capture = true;
      if (a == L"--voice") out.voice = true;
    } else if (a == L"--corner") {
      out.corner = true;
    } else if (a == L"--qa-scheduler") {
      out.scheduler_test = true;
    } else if (a == L"--qa-ime-pinyin" || a == L"--qa-ime-wetype") {
      out.ime = a == L"--qa-ime-pinyin" ? 1 : 2;
    } else if (a == L"--qa-96dpi") {
      out.dpi96 = true;
    } else if (a == L"--benchmark") {
      out.benchmark = true;
    } else if (_wcsnicmp(a.c_str(), L"--apply", 7) == 0 ||
               _wcsnicmp(a.c_str(), L"--qa", 4) == 0 ||
               _wcsnicmp(a.c_str(), L"--legacy", 8) == 0 ||
               _wcsnicmp(a.c_str(), L"--alarm", 7) == 0 ||
               _wcsnicmp(a.c_str(), L"--profile", 9) == 0 ||
               _wcsnicmp(a.c_str(), L"--corner", 8) == 0) {
      // A misspelled isolation or headless flag must never fall through to
      // a production UI launch. Flutter-specific flags remain supported.
      return {};
    }
  }
  if ((legacy || out.scheduler_test || out.benchmark || out.dpi96 || out.ime) && out.qa.empty()) return {};
  if (out.corner && !out.alarm.empty()) return {};
  if (!out.update_job.empty() && (out.corner || !out.alarm.empty() || out.capture || legacy)) return {};
  if (!out.qa.empty()) {
    wchar_t temp[32768]{};
    auto length = GetTempPathW(ARRAYSIZE(temp), temp);
    if (!length || length >= ARRAYSIZE(temp)) return {};
    out.root = fs::path(temp) / L"PrismNext-QA" / out.qa;
  } else {
    PWSTR local = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local))) return {};
    out.root = fs::path(local) / L"PrismNext" / L"v2";
    CoTaskMemFree(local);
  }
  // Child processes (especially Task Scheduler) can have a different TEMP.
  // Reject arguments that could mix the production and QA vaults.
  if (!requested.empty()) {
    if (!requested.is_absolute() || requested.native().find(L'"') != std::wstring::npos ||
        requested.lexically_normal() != requested) return {};
    if (!out.qa.empty() && requested != out.root) {
      if ((!out.corner && out.alarm.empty()) || requested.filename() != out.qa ||
          requested.parent_path().filename() != L"PrismNext-QA") return {};
    }
    if ((out.qa.empty() || (!out.corner && out.alarm.empty())) && requested != out.root) return {};
    out.root = requested;
  }
  return out;
}
std::optional<std::string> ReadFileBounded(const fs::path& path, DWORD limit) {
  Handle f(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE,
                       nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
  LARGE_INTEGER size{};
  if (!f || !GetFileSizeEx(f.get(), &size) || size.QuadPart < 0 || size.QuadPart > limit) return {};
  std::string body(static_cast<size_t>(size.QuadPart), '\0');
  DWORD n = 0;
  if (!ReadFile(f.get(), body.data(), static_cast<DWORD>(body.size()), &n, nullptr) ||
      n != body.size()) return {};
  return body;
}
bool ReplaceFileAtomic(const fs::path& path, std::string_view body) {
  if (body.size() > MAXDWORD) return false;
  const auto temp = path.wstring() + L"." + std::to_wstring(GetCurrentProcessId()) + L".tmp";
  Handle file(CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                          FILE_ATTRIBUTE_NORMAL, nullptr));
  if (!file) return false;
  DWORD n = 0;
  bool ok = WriteFile(file.get(), body.data(), static_cast<DWORD>(body.size()), &n, nullptr) &&
            n == body.size() && FlushFileBuffers(file.get());
  file.reset();
  if (ok && MoveFileExW(temp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
    return true;
  DeleteFileW(temp.c_str());
  return false;
}
int64_t NowMs() {
  using namespace std::chrono;
  return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}
void Present(HWND hwnd) {
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
  BringWindowToTop(hwnd);
  if (HWND child = GetWindow(hwnd, GW_CHILD)) SetFocus(child);
}
}  // namespace prism
