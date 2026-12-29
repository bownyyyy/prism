#include "single_instance.h"
namespace prism {
SingleInstance::Result SingleInstance::Start() {
  open_.reset(CreateEventW(nullptr, FALSE, FALSE, profile_.Name(L"open").c_str()));
  capture_.reset(CreateEventW(nullptr, FALSE, FALSE, profile_.Name(L"capture").c_str()));
  voice_.reset(CreateEventW(nullptr, FALSE, FALSE, profile_.Name(L"voice").c_str()));
  if (!open_ || !capture_ || !voice_) return Result::failure;
  instance_.reset(CreateMutexW(nullptr, FALSE, profile_.Name(L"instance").c_str()));
  const DWORD last = GetLastError();
  if (!instance_) return Result::failure;
  if (last != ERROR_ALREADY_EXISTS) return Result::primary;
  return Signal(profile_, profile_.capture) ? Result::notified : Result::failure;
}
bool SingleInstance::Signal(const Profile& profile, bool capture) {
  Handle event(OpenEventW(EVENT_MODIFY_STATE, FALSE, profile.Name(profile.voice ? L"voice" : capture ? L"capture" : L"open").c_str()));
  if (!event) return false;
  const auto marker = profile.Name(L"owner");
  EnumWindows([](HWND hwnd, LPARAM key) -> BOOL {
    if (!GetPropW(hwnd, reinterpret_cast<LPCWSTR>(key))) return TRUE;
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid) AllowSetForegroundWindow(pid);
    return FALSE;
  }, reinterpret_cast<LPARAM>(marker.c_str()));
  return SetEvent(event.get()) != FALSE;
}
DWORD SingleInstance::Wait() const {
  const HANDLE events[] = {open_.get(), capture_.get(), voice_.get()};
  return MsgWaitForMultipleObjectsEx(3, events, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
}
}  // namespace prism
