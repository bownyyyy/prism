#include "tray.h"
#include "../resource.h"

namespace prism {
void Tray::Attach(HWND window) {
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  icon_.cbSize = sizeof(icon_);
  icon_.hWnd = window;
  icon_.uID = 1;
  icon_.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  icon_.uCallbackMessage = kTray;
  icon_.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon_.szTip, L"Prism");
}
bool Tray::Enable(bool enabled) {
  if (enabled == active_) return true;
  if (!enabled) {
    Shell_NotifyIconW(NIM_DELETE, &icon_);
    active_ = false;
    return true;
  }
  active_ = Shell_NotifyIconW(NIM_ADD, &icon_) != FALSE;
  return active_;
}
Tray::Command Tray::Message(UINT msg, LPARAM l, bool corner) {
  if (active_ && msg == taskbar_created_) {
    active_ = false;
    Enable(true);
  }
  if (!active_ || msg != kTray) return Command::none;
  if (l == WM_LBUTTONUP) return Command::open;
  if (l != WM_RBUTTONUP && l != WM_CONTEXTMENU) return Command::none;
  HMENU menu = CreatePopupMenu();
  if (!menu) return Command::none;
  AppendMenuW(menu, MF_STRING, 1, L"打开 Prism");
  AppendMenuW(menu, MF_STRING, 2, L"记一句");
  AppendMenuW(menu, MF_STRING | (corner ? MF_CHECKED : 0), 3, L"桌角小窗");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 4, L"退出");
  POINT point{};
  GetCursorPos(&point);
  SetForegroundWindow(icon_.hWnd);
  int selection = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0,
                                 icon_.hWnd, nullptr);
  DestroyMenu(menu);
  PostMessageW(icon_.hWnd, WM_NULL, 0, 0);
  return static_cast<Command>(selection);
}
}  // namespace prism
