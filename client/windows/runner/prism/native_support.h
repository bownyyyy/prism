#pragma once
#include <windows.h>
#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>

namespace prism {
namespace fs = std::filesystem;

class Handle {
 public:
  explicit Handle(HANDLE value = nullptr) noexcept : value_(value) {}
  ~Handle() { reset(); }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  HANDLE get() const { return value_; }
  explicit operator bool() const { return value_ && value_ != INVALID_HANDLE_VALUE; }
  void reset(HANDLE next = nullptr) {
    if (*this) CloseHandle(value_);
    value_ = next;
  }
 private:
  HANDLE value_;
};

struct Profile {
  std::wstring qa;
  fs::path root;
  fs::path update_job;
  std::wstring alarm;
  bool corner = false;
  bool capture = false;
  bool voice = false;
  bool scheduler_test = false;
  bool benchmark = false;
  bool dpi96 = false;
  int ime = 0;
  std::wstring Name(const wchar_t* kind) const;
  std::wstring ChildArgs() const;
  static std::optional<Profile> Parse();
};

std::wstring Wide(std::string_view s);
std::string Utf8(std::wstring_view s);
fs::path Executable();
bool SafeId(std::wstring_view s, bool token = false);
std::optional<std::string> ReadFileBounded(const fs::path& path, DWORD limit);
bool ReplaceFileAtomic(const fs::path& path, std::string_view content);
int64_t NowMs();
void Present(HWND hwnd);
constexpr UINT kCloseAfterFlush = WM_APP + 10;
constexpr UINT kCornerHidden = WM_APP + 11;
constexpr UINT kNativeReply = WM_APP + 12;
constexpr UINT kTray = WM_APP + 13;
}  // namespace prism
