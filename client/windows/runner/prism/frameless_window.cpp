#include "frameless_window.h"
#include "qa_ime.h"
#include <windowsx.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <shellscalingapi.h>
#include <algorithm>
#include <sstream>

namespace prism {
namespace {
int Scale(int n, HWND window) { return MulDiv(n, GetDpiForWindow(window), 96); }
RECT WorkArea(HWND window) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &info);
  return info.rcWork;
}
}
FramelessWindow::~FramelessWindow() {
  if (child_ && IsWindow(child_)) RemoveWindowSubclass(child_, ChildProc, 1);
}
void FramelessWindow::Restore(HWND window) {
  const DWORD round = 2;
  DwmSetWindowAttribute(window, 33, &round, sizeof(round));
  RECT r{};
  int maximized = 0;
  if (auto file = ReadFileBounded(path_, 128)) {
    std::istringstream stream(*file);
    if (stream >> r.left >> r.top >> r.right >> r.bottom >> maximized &&
        r.left > -100000 && r.top > -100000 && r.right < 100000 && r.bottom < 100000 &&
        r.left < r.right && r.top < r.bottom &&
        r.right - r.left >= 470 && r.bottom - r.top >= 445 &&
        MonitorFromRect(&r, MONITOR_DEFAULTTONULL)) {
      MONITORINFO mi{};
      mi.cbSize = sizeof(mi);
      GetMonitorInfoW(MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST), &mi);
      const RECT a = mi.rcWork;
      // Clamp a saved geometry again after the monitor or scale changed.
      const auto monitor = MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST);
      UINT dpi_x = 96, dpi_y = 96;
      if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y)))
        dpi_x = dpi_y = GetDpiForWindow(window);
      const LONG min_width = MulDiv(470, dpi_x, 96), min_height = MulDiv(445, dpi_y, 96);
      LONG width = std::min(std::max(r.right - r.left, min_width), a.right - a.left);
      LONG height = std::min(std::max(r.bottom - r.top, min_height), a.bottom - a.top);
      SetWindowPos(window, nullptr, std::clamp(r.left, a.left, a.right - width),
                   std::clamp(r.top, a.top, a.bottom - height), width, height,
                   SWP_NOACTIVATE | SWP_NOZORDER | SWP_FRAMECHANGED);
      GetWindowRect(window, &normal_);
      maximized_ = maximized == 1;
      if (maximized_) SendMessageW(window, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
      return;
    }
  }
  RECT a = WorkArea(window);
  int width = std::min(Scale(1220, window), MulDiv(a.right - a.left, 94, 100));
  int height = std::min(Scale(800, window), MulDiv(a.bottom - a.top, 94, 100));
  SetWindowPos(window, nullptr, (a.left + a.right - width) / 2, (a.top + a.bottom - height) / 2,
               width, height, SWP_NOACTIVATE | SWP_NOZORDER | SWP_FRAMECHANGED);
  GetWindowRect(window, &normal_);
}
void FramelessWindow::Save(HWND window) {
  if (!IsZoomed(window) && !IsIconic(window)) GetWindowRect(window, &normal_);
  std::ostringstream saved;
  saved << normal_.left << ' ' << normal_.top << ' ' << normal_.right << ' '
        << normal_.bottom << ' ' << (maximized_ ? 1 : 0);
  ReplaceFileAtomic(path_, saved.str());
}
void FramelessWindow::AttachChild(HWND child) {
  if (SetWindowSubclass(child, ChildProc, 1, reinterpret_cast<DWORD_PTR>(this))) child_ = child;
}
LRESULT CALLBACK FramelessWindow::ChildProc(HWND child, UINT msg, WPARAM w, LPARAM l,
                                           UINT_PTR id, DWORD_PTR ptr) {
  auto self = reinterpret_cast<FramelessWindow*>(ptr);
  // Native non-client hits must fall through the engine's child HWND. All
  // interactive Flutter content, including narrow-pane controls, stays HTCLIENT.
  if (self->ime_) {
    if (msg == WM_APP + 317) { SelectQaIme(child, self->ime_); return 0; }
    ObserveQaIme(child, msg, l);
  }
  if (msg == WM_NCHITTEST && self->Hit(GetParent(child), l) != HTCLIENT) return HTTRANSPARENT;
  if (msg == WM_NCDESTROY) {
    RemoveWindowSubclass(child, ChildProc, id);
    self->child_ = nullptr;
  }
  return DefSubclassProc(child, msg, w, l);
}
LRESULT FramelessWindow::Hit(HWND hwnd, LPARAM screen) const {
  POINT p{GET_X_LPARAM(screen), GET_Y_LPARAM(screen)};
  ScreenToClient(hwnd, &p);
  RECT r{};
  GetClientRect(hwnd, &r);
  if (!IsZoomed(hwnd)) {
    int edge = Scale(5, hwnd), corner = Scale(12, hwnd);
    if (p.y < Scale(4, hwnd))
      return p.x < corner ? HTTOPLEFT : p.x >= r.right - corner ? HTTOPRIGHT : HTTOP;
    if (p.y >= r.bottom - edge)
      return p.x < corner ? HTBOTTOMLEFT : p.x >= r.right - corner ? HTBOTTOMRIGHT : HTBOTTOM;
    if (p.x < edge) return HTLEFT;
    if (p.x >= r.right - edge) return HTRIGHT;
  }
  if (PtInRect(&maximize_, p)) return HTMAXBUTTON;
  if (PtInRect(&drag_, p) || p.y < Scale(7, hwnd)) return HTCAPTION;
  return HTCLIENT;
}
void FramelessWindow::Toggle(HWND window) {
  PostMessageW(window, WM_SYSCOMMAND, IsZoomed(window) ? SC_RESTORE : SC_MAXIMIZE, 0);
}
void FramelessWindow::StartDrag(HWND window) {
  ReleaseCapture();
  PostMessageW(window, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos());
}
std::optional<LRESULT> FramelessWindow::Message(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  switch (msg) {
    case WM_NCCALCSIZE:
      if (IsZoomed(hwnd)) *reinterpret_cast<RECT*>(l) = WorkArea(hwnd);
      return 0;
    case WM_NCHITTEST: return Hit(hwnd, l);
    case WM_NCLBUTTONDOWN:
      if (w == HTMAXBUTTON) { Toggle(hwnd); return 0; }
      break;
    case WM_NCLBUTTONUP:
      if (w == HTMAXBUTTON) return 0;
      break;
    case WM_NCLBUTTONDBLCLK:
      if (w == HTCAPTION) { Toggle(hwnd); return 0; }
      break;
    case WM_SIZE:
      if (w != SIZE_MINIMIZED) {
        maximized_ = w == SIZE_MAXIMIZED;
        if (!maximized_) GetWindowRect(hwnd, &normal_);
      }
      break;
    case WM_MOVE:
      if (!IsIconic(hwnd) && !IsZoomed(hwnd)) GetWindowRect(hwnd, &normal_);
      break;
    case WM_EXITSIZEMOVE: Save(hwnd); break;
    case WM_GETMINMAXINFO: {
      auto limits = reinterpret_cast<MINMAXINFO*>(l);
      limits->ptMinTrackSize = {Scale(470, hwnd), Scale(445, hwnd)};
      return 0;
    }
  }
  return {};
}
}  // namespace prism
