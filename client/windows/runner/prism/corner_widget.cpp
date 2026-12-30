#include "corner_widget.h"
#include "public_snapshot.h"
#include "single_instance.h"
#include <dwmapi.h>
#include <windowsx.h>
#include <wtsapi32.h>
#include <algorithm>
#include <sstream>
#include <vector>

namespace prism {
namespace {
constexpr UINT refresh = WM_APP + 101;
constexpr UINT session = WM_APP + 102;
constexpr UINT dismiss = WM_APP + 103;
constexpr int width = 316, height = 228;
std::wstring WindowClass(const Profile& profile) {
  auto key = profile.Name(L"corner");
  return L"Prism.Corner." + key.substr(key.find_last_of(L'\\') + 1);
}
HWND Find(const Profile& profile) { return FindWindowW(WindowClass(profile).c_str(), nullptr); }
bool Spawn(const Profile& profile, bool corner, bool capture) {
  fs::path path = Executable();
  std::wstring line = L"\"" + path.wstring() + L"\"";
  if (corner) line += L" --corner" + profile.ChildArgs();
  else {
    if (capture) line += L" --capture";
    if (!profile.qa.empty()) line += L" --qa " + profile.qa;
  }
  STARTUPINFOW start{};
  start.cb = sizeof(start);
  PROCESS_INFORMATION child{};
  if (!CreateProcessW(path.c_str(), line.data(), nullptr, nullptr, FALSE, 0, nullptr,
                      path.parent_path().c_str(), &start, &child)) return false;
  Handle process(child.hProcess);
  Handle thread(child.hThread);
  if (!corner) {
    AllowSetForegroundWindow(child.dwProcessId);
    return true;
  }
  // The bridge invokes corner lifecycle changes on its serial worker. Wait
  // there, never in the UI loop, until an immediately following off request
  // can see and dismiss the new window. Report a failed startup honestly.
  WaitForInputIdle(process.get(), 2500);
  return Find(profile) != nullptr;
}
class Card {
 public:
  explicit Card(const Profile& profile) : profile_(profile) {}
  ~Card() {
    for (const auto& path : fonts_) RemoveFontResourceExW(path.c_str(), FR_PRIVATE, nullptr);
  }
  bool Create() {
    auto cls = WindowClass(profile_);
    WNDCLASSW wc{};
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = cls.c_str();
    wc.lpfnWndProc = Dispatch;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    if (!RegisterClassW(&wc)) return false;
    // Per-process fonts, never registered with the OS font collection.
    const auto root = Executable().parent_path() / L"data/flutter_assets/assets/fonts";
    for (auto font : {L"Gelasio-Italic.ttf", L"NotoSansSC-Regular.ttf", L"NotoSerifSC-SemiBold.ttf"}) {
      const auto path = root / font;
      if (AddFontResourceExW(path.c_str(), FR_PRIVATE, nullptr)) fonts_.push_back(path);
    }
    POINT start{0, 0};
    auto saved = ReadFileBounded(profile_.root / L"corner.txt", 80);
    bool restored = false;
    if (saved) {
      int compact = 0;
      std::istringstream stream(*saved);
      restored = !!(stream >> start.x >> start.y >> compact) && MonitorFromPoint(start, MONITOR_DEFAULTTONULL);
      compact_ = compact == 1;
    }
    if (!restored) GetCursorPos(&start);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    GetMonitorInfoW(MonitorFromPoint(start, MONITOR_DEFAULTTONEAREST), &monitor);
    const auto area = monitor.rcWork;
    hwnd_ = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, cls.c_str(), L"Prism · 桌角小窗",
                            WS_POPUP, start.x, start.y, 1, 1, nullptr, nullptr, wc.hInstance, this);
    if (!hwnd_) return false;
    registered_ = WTSRegisterSessionNotification(hwnd_, NOTIFY_FOR_THIS_SESSION) != FALSE;
    const LONG x = area.right - Px(width), y = area.bottom - Px(Height());
    Position(restored ? std::clamp(start.x, area.left, std::max(area.left, x)) : x - Px(20),
             restored ? std::clamp(start.y, area.top, std::max(area.top, y)) : y - Px(20));
    Update();
    ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    return true;
  }

 private:
  const Profile& profile_;
  std::vector<fs::path> fonts_;
  HWND hwnd_ = nullptr;
  bool registered_ = false, compact_ = false, pressed_ = false, hover_ = false, closing_ = false;
  PublicSnapshot snapshot_;
  int Px(int v) const { return MulDiv(v, GetDpiForWindow(hwnd_), 96); }
  int Height() const { return compact_ ? 54 : height; }
  void Position(int x, int y) {
    int w = Px(width), h = Px(Height());
    SetWindowPos(hwnd_, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE);
    const DWORD round = 2;
    if (FAILED(DwmSetWindowAttribute(hwnd_, 33, &round, sizeof(round)))) {
      HRGN clip = CreateRoundRectRgn(0, 0, w + 1, h + 1, Px(28), Px(28));
      if (clip && !SetWindowRgn(hwnd_, clip, TRUE)) DeleteObject(clip);
    }
  }
  void Save() {
    RECT r{};
    GetWindowRect(hwnd_, &r);
    ReplaceFileAtomic(profile_.root / L"corner.txt", std::to_string(r.left) + " " +
                      std::to_string(r.top) + (compact_ ? " 1" : " 0"));
  }
  void Update() {
    snapshot_ = ReadSnapshot(profile_);
    SYSTEMTIME now{};
    GetLocalTime(&now);
    UINT delay = 60000u - now.wSecond * 1000u - now.wMilliseconds;
    if (snapshot_.next_change_ms) {
      const auto until = snapshot_.next_change_ms - NowMs();
      delay = static_cast<UINT>(std::clamp<int64_t>(until, 1, delay));
    }
    SetTimer(hwnd_, 1, delay, nullptr);
    BOOL dark = snapshot_.dark;
    DwmSetWindowAttribute(hwnd_, 20, &dark, sizeof(dark));
    InvalidateRect(hwnd_, nullptr, FALSE);
  }
  void Wake(bool capture) {
    if (!SingleInstance::Signal(profile_, capture)) Spawn(profile_, false, capture);
  }
  RECT Button() const {
    return compact_ ? RECT{Px(218), Px(10), Px(302), Px(44)}
                    : RECT{Px(16), Px(178), Px(300), Px(212)};
  }
  bool InButton(LPARAM l) const {
    POINT point{GET_X_LPARAM(l), GET_Y_LPARAM(l)};
    auto r = Button();
    return PtInRect(&r, point) != FALSE;
  }
  void Menu() {
    HMENU menu = CreatePopupMenu();
    if (!menu) return;
    AppendMenuW(menu, MF_STRING, 1, L"打开 Prism");
    AppendMenuW(menu, MF_STRING, 2, L"记一句");
    AppendMenuW(menu, MF_STRING, 3, compact_ ? L"展开" : L"收起");
    AppendMenuW(menu, MF_STRING, 4, L"隐藏小窗");
    POINT pt{};
    GetCursorPos(&pt);
    SetForegroundWindow(hwnd_);
    int action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd_, nullptr);
    DestroyMenu(menu);
    if (action == 1 || action == 2) Wake(action == 2);
    if (action == 3) {
      RECT r{};
      GetWindowRect(hwnd_, &r);
      compact_ = !compact_;
      MONITORINFO monitor{};
      monitor.cbSize = sizeof(monitor);
      GetMonitorInfoW(MonitorFromWindow(hwnd_, MONITOR_DEFAULTTONEAREST), &monitor);
      Position(r.left, std::clamp<LONG>(r.bottom - Px(Height()), monitor.rcWork.top,
               std::max(monitor.rcWork.top, monitor.rcWork.bottom - Px(Height()))));
      Save();
      InvalidateRect(hwnd_, nullptr, FALSE);
    }
    if (action == 4) PostMessageW(hwnd_, WM_CLOSE, 0, 0);
  }
  void Text(HDC dc, const std::wstring& str, RECT box, int size, COLORREF color,
            UINT align = DT_LEFT, const wchar_t* face = L"Noto Sans SC", int weight = FW_NORMAL,
            bool italic = false) const {
    HFONT font = CreateFontW(-Px(size), 0, 0, 0, weight, italic, FALSE, FALSE, DEFAULT_CHARSET,
                              0, 0, CLEARTYPE_QUALITY, 0, face);
    auto old = SelectObject(dc, font);
    SetTextColor(dc, color);
    DrawTextW(dc, str.c_str(), -1, &box, align | DT_NOPREFIX | DT_SINGLELINE | DT_VCENTER | DT_END_ELLIPSIS);
    SelectObject(dc, old);
    DeleteObject(font);
  }
  void Paint(HDC dc) const {
    const bool dark = snapshot_.dark;
    const auto paper = dark ? RGB(30,30,35) : RGB(255,255,255);
    const auto ink = dark ? RGB(242,242,240) : RGB(20,20,19);
    const auto secondary = dark ? RGB(161,161,168) : RGB(98,98,92);
    const auto line = dark ? RGB(55,55,60) : RGB(232,232,230);
    const auto primary = dark ? RGB(244,244,242) : RGB(23,23,22);
    const auto on = dark ? RGB(17,17,19) : RGB(250,250,250);
    auto box = [&](int x, int y, int right, int bottom) -> RECT {
      return {Px(x), Px(y), Px(right), Px(bottom)};
    };
    auto fill = [&](RECT r, COLORREF color) {
      SetDCBrushColor(dc, color);
      FillRect(dc, &r, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
    };
    RECT bounds = box(0, 0, width, Height());
    fill(bounds, paper);
    auto pen = SelectObject(dc, GetStockObject(DC_PEN));
    auto brush = SelectObject(dc, GetStockObject(DC_BRUSH));
    SetDCPenColor(dc, line);
    SetDCBrushColor(dc, paper);
    RoundRect(dc, 0, 0, bounds.right, bounds.bottom, Px(17), Px(17));
    SetBkMode(dc, TRANSPARENT);
    SYSTEMTIME now{};
    GetLocalTime(&now);
    const auto date = std::to_wstring(now.wMonth) + L" 月 " + std::to_wstring(now.wDay) + L" 日";
    Text(dc, L"Prism", box(16, compact_ ? 10 : 8, 101, compact_ ? 44 : 36),
         19, ink, DT_LEFT, L"Prism Book", FW_NORMAL, true);
    Text(dc, date, compact_ ? box(95,10,201,44) : box(112,9,300,36), 12, secondary, DT_RIGHT);
    if (!compact_) {
      const COLORREF bands[] = {RGB(96,112,168), RGB(229,169,148), RGB(230,208,132),
                                RGB(227,165,75), RGB(212,120,100), RGB(96,112,168)};
      const int n = Px(284);
      for (int x = 0; x < n; ++x) {
        int p = x * 5 / n, t = x * 5 % n;
        auto mix = [&](int shift) {
          return (((bands[p] >> shift) & 255) * (n - t) + ((bands[p + 1] >> shift) & 255) * t) / n;
        };
        fill({Px(16) + x, Px(43), Px(16) + x + 1, Px(46)}, RGB(mix(0), mix(8), mix(16)));
      }
      const int minute = now.wHour * 60 + now.wMinute;
      int cursor = Px(16) + n * minute / 1440;
      SetDCBrushColor(dc, ink);
      SetDCPenColor(dc, paper);
      Ellipse(dc, cursor - Px(4), Px(40), cursor + Px(5), Px(49));
      int y = 56;
      for (const auto& item : snapshot_.items) {
        const auto& time = item.time;
        const auto minutes = [](const std::wstring& value) {
          return ((value[0]-L'0') * 10 + value[1]-L'0') * 60 + (value[3]-L'0') * 10 + value[4]-L'0';
        };
        const int at = item.all_day ? minute : minutes(time);
        Text(dc, item.all_day ? L"全天" : item.ongoing ? L"进行中" : time, box(16,y,62,y+24), 12, secondary);
        fill(box(65,y+4,68,y+20), bands[at<300 || at>=1200 ? 0 : at<540 ? 1 : at<840 ? 2 : at<1080 ? 3 : 4]);
        Text(dc, item.title, box(78,y,300,y+24), 13, ink);
        y += 25;
      }
      if (y == 56) Text(dc, L"今天没有待显示的安排", box(16,56,300,103), 13, secondary);
      if (!snapshot_.direction.empty()) {
        fill({Px(16),Px(114),Px(300),Px(114)+1}, line);
        Text(dc, L"长期目标", box(16,120,300,139), 11, secondary);
        Text(dc, snapshot_.direction, box(16,139,300,164), 15, ink, DT_LEFT, L"Noto Serif SC SemiBold", FW_NORMAL);
      }
    }
    auto button = Button();
    auto tint = hover_ ? (dark ? RGB(222,222,220) : RGB(50,50,48)) : primary;
    SetDCBrushColor(dc, tint);
    SetDCPenColor(dc, tint);
    RoundRect(dc, button.left, button.top, button.right, button.bottom, Px(18), Px(18));
    Text(dc, L"记一句", button, 13, on, DT_CENTER);
    SelectObject(dc, brush);
    SelectObject(dc, pen);
  }
  static LRESULT CALLBACK Dispatch(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
    auto self = reinterpret_cast<Card*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (msg == WM_NCCREATE) {
      self = static_cast<Card*>(reinterpret_cast<CREATESTRUCTW*>(l)->lpCreateParams);
      self->hwnd_ = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    return self ? self->Message(msg, w, l) : DefWindowProcW(hwnd, msg, w, l);
  }
  LRESULT Message(UINT msg, WPARAM w, LPARAM l) {
    switch (msg) {
      case WM_PAINT: {
        PAINTSTRUCT paint{};
        HDC target = BeginPaint(hwnd_, &paint);
        HDC dc = CreateCompatibleDC(target);
        HBITMAP bmp = CreateCompatibleBitmap(target, Px(width), Px(Height()));
        if (dc && bmp) {
          auto old = SelectObject(dc, bmp);
          Paint(dc);
          BitBlt(target, 0, 0, Px(width), Px(Height()), dc, 0, 0, SRCCOPY);
          SelectObject(dc, old);
        }
        if (dc) DeleteDC(dc);
        if (bmp) DeleteObject(bmp);
        EndPaint(hwnd_, &paint);
        return 0;
      }
      case WM_DPICHANGED: {
        auto r = reinterpret_cast<RECT*>(l);
        Position(r->left, r->top);
        InvalidateRect(hwnd_, nullptr, FALSE);
        return 0;
      }
      case WM_MOUSEMOVE: {
        bool hover = InButton(l);
        if (hover != hover_) {
          hover_ = hover;
          TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, hwnd_, 0};
          TrackMouseEvent(&track);
          InvalidateRect(hwnd_, nullptr, FALSE);
        }
        if (hover) SetCursor(LoadCursorW(nullptr, IDC_HAND));
        return 0;
      }
      case WM_MOUSELEAVE: hover_ = false; InvalidateRect(hwnd_, nullptr, FALSE); return 0;
      case WM_LBUTTONDOWN:
        if (InButton(l)) { pressed_ = true; SetCapture(hwnd_); }
        else { ReleaseCapture(); SendMessageW(hwnd_, WM_NCLBUTTONDOWN, HTCAPTION, GetMessagePos()); }
        return 0;
      case WM_LBUTTONUP: {
        bool activate = pressed_ && InButton(l);
        ReleaseCapture();
        pressed_ = false;
        if (activate) Wake(true);
        return 0;
      }
      case WM_CAPTURECHANGED: pressed_ = false; return 0;
      case WM_CONTEXTMENU: Menu(); return 0;
      case WM_EXITSIZEMOVE: Save(); return 0;
      case WM_TIMER:
      case WM_TIMECHANGE:
      case refresh: Update(); return 0;
      case session:
      case WM_WTSSESSION_CHANGE:
        if (w == WTS_SESSION_LOCK) ShowWindow(hwnd_, SW_HIDE);
        if (w == WTS_SESSION_UNLOCK) { Update(); ShowWindow(hwnd_, SW_SHOWNOACTIVATE); }
        return 0;
      case WM_KEYDOWN:
        if (w == VK_ESCAPE) PostMessageW(hwnd_, WM_CLOSE, 0, 0);
        if (w == VK_RETURN) Wake(true);
        return 0;
      case dismiss: closing_ = true; DestroyWindow(hwnd_); return 0;
      case WM_DESTROY: {
        KillTimer(hwnd_, 1);
        if (registered_) WTSUnRegisterSessionNotification(hwnd_);
        if (!closing_) {
          const auto marker = profile_.Name(L"owner");
          EnumWindows([](HWND h, LPARAM key) -> BOOL {
            if (!GetPropW(h, reinterpret_cast<LPCWSTR>(key))) return TRUE;
            PostMessageW(h, kCornerHidden, 0, 0);
            return FALSE;
          }, reinterpret_cast<LPARAM>(marker.c_str()));
        }
        PostQuitMessage(0);
        return 0;
      }
    }
    return DefWindowProcW(hwnd_, msg, w, l);
  }
};
}
bool CornerProcess::Show(bool visible) {
  if (HWND hwnd = Find(profile_)) {
    if (visible) return PostMessageW(hwnd, refresh, 0, 0) != FALSE;
    DWORD id = 0;
    GetWindowThreadProcessId(hwnd, &id);
    Handle process(OpenProcess(SYNCHRONIZE, FALSE, id));
    if (!PostMessageW(hwnd, dismiss, 0, 0)) return !IsWindow(hwnd);
    // Do not start the next corner while the old instance still owns the
    // profile mutex, even if DestroyWindow already withdrew its HWND.
    if (process) WaitForSingleObject(process.get(), 2500);
    return !Find(profile_);
  }
  return !visible || Spawn(profile_, true, false);
}
bool CornerProcess::Visible() const { return Find(profile_) != nullptr; }
void CornerProcess::Session(bool locked) {
  if (HWND hwnd = Find(profile_)) PostMessageW(hwnd, session, locked ? WTS_SESSION_LOCK : WTS_SESSION_UNLOCK, 0);
}
void CornerProcess::Invalidate() {
  if (HWND hwnd = Find(profile_)) PostMessageW(hwnd, refresh, 0, 0);
}
int RunCorner(const Profile& profile) {
  Handle single(CreateMutexW(nullptr, FALSE, profile.Name(L"corner").c_str()));
  if (!single) return 1;
  if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;
  Card card(profile);
  if (!card.Create()) return 1;
  MSG msg{};
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  return 0;
}
}  // namespace prism
