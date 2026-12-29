#include "privacy_dwm.h"
#include <dwmapi.h>
#include <wtsapi32.h>
#include <algorithm>

namespace prism {
PrivacyDwm::~PrivacyDwm() {
  if (registered_) WTSUnRegisterSessionNotification(hwnd_);
}
void PrivacyDwm::Attach(HWND hwnd, HWND content, const Profile& profile) {
  if (!profile.qa.empty() && profile.benchmark) evidence_ = profile.root;
  hwnd_ = hwnd;
  content_ = content;
  registered_ = WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION) != FALSE;
  Set(true);  // Safe during vault opening, before restoring the user's preference.
}
bool PrivacyDwm::Set(bool enabled) {
  enabled_ = enabled;
  const BOOL active = enabled || locked_;
  const auto a = DwmSetWindowAttribute(hwnd_, 7, &active, sizeof(active));
  const auto b = DwmSetWindowAttribute(hwnd_, 10, &active, sizeof(active));
  DwmInvalidateIconicBitmaps(hwnd_);
  return SUCCEEDED(a) && SUCCEEDED(b);
}
void PrivacyDwm::SetDark(bool dark) {
  if (dark_ == dark) return;
  dark_ = dark;
  BOOL use_dark = dark;
  DwmSetWindowAttribute(hwnd_, 20, &use_dark, sizeof(use_dark));
  DwmInvalidateIconicBitmaps(hwnd_);
}
HBITMAP PrivacyDwm::Mask(int width, int height, bool dark) {
  if (width <= 0 || height <= 0 || width > 8192 || height > 8192) return nullptr;
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  HDC dc = CreateCompatibleDC(nullptr);
  if (!dc) return nullptr;
  void* data = nullptr;
  HBITMAP mask = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &data, nullptr, 0);
  if (mask) {
    HGDIOBJ previous = SelectObject(dc, mask);
    RECT box{0, 0, width, height};
    const int em = std::clamp(std::min(width / 5, height / 4), 8, 54);
    HBRUSH paper = CreateSolidBrush(dark ? RGB(19, 19, 22) : RGB(247, 247, 245));
    FillRect(dc, &box, paper);
    DeleteObject(paper);
    HFONT mark = CreateFontW(-em, 0, 0, 0, FW_NORMAL, TRUE, FALSE, FALSE, DEFAULT_CHARSET,
                             0, 0, ANTIALIASED_QUALITY, 0, L"Prism Book");
    HGDIOBJ old = SelectObject(dc, mark);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, dark ? RGB(242, 242, 240) : RGB(20, 20, 19));
    DrawTextW(dc, L"Prism", -1, &box, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    SelectObject(dc, old);
    DeleteObject(mark);
    SelectObject(dc, previous);
    GdiFlush();
    auto pixels = static_cast<DWORD*>(data);
    for (int i = 0; i < width * height; ++i) pixels[i] |= 0xff000000u;
  }
  DeleteDC(dc);
  return mask;
}
bool PrivacyDwm::Message(UINT msg, WPARAM w, LPARAM l, const std::function<void(bool)>& lock) {
  if (msg == WM_WTSSESSION_CHANGE && (w == WTS_SESSION_LOCK || w == WTS_SESSION_UNLOCK)) {
    locked_ = w == WTS_SESSION_LOCK;
    Set(enabled_);
    ShowWindow(content_, locked_ ? SW_HIDE : SW_SHOWNA);
    RedrawWindow(hwnd_, nullptr, nullptr, RDW_INVALIDATE | RDW_UPDATENOW);
    lock(locked_);
    return true;
  }
  if (locked_ && msg == WM_PAINT) {
    PAINTSTRUCT paint{};
    HDC dc = BeginPaint(hwnd_, &paint);
    FillRect(dc, &paint.rcPaint, GetSysColorBrush(COLOR_WINDOW));
    EndPaint(hwnd_, &paint);
    return true;
  }
  if (msg != WM_DWMSENDICONICTHUMBNAIL && msg != WM_DWMSENDICONICLIVEPREVIEWBITMAP) return false;
  RECT r{};
  GetClientRect(hwnd_, &r);
  bool thumb = msg == WM_DWMSENDICONICTHUMBNAIL;
  int width = thumb ? HIWORD(l) : r.right, height = thumb ? LOWORD(l) : r.bottom;
  if (thumb && r.right && r.bottom) {
    width = std::min(width, MulDiv(height, r.right, r.bottom));
    height = std::min(height, MulDiv(width, r.bottom, r.right));
  }
  HBITMAP mask = nullptr;
  HRESULT hr = E_INVALIDARG;
  // An in-flight request can outlive a monitor-scale or shell thumbnail
  // limit change. DWM accepts any smaller bitmap with the same aspect ratio.
  // Retry only size rejection, always with a freshly rendered opaque DIB.
  for (int attempt = 0; attempt < 5; ++attempt) {
    mask = Mask(width, height, dark_);
    if (!mask) return true;
    hr = thumb ? DwmSetIconicThumbnail(hwnd_, mask, 0)
               : DwmSetIconicLivePreviewBitmap(hwnd_, mask, nullptr, 0);
    if (!thumb || hr != E_INVALIDARG || attempt == 4 || width < 64 || height < 48) break;
    DeleteObject(mask);
    mask = nullptr;
    width = MulDiv(width, 3, 4);
    height = MulDiv(height, 3, 4);
  }
  if (mask) {
    struct BitmapGuard {
      HBITMAP value;
      ~BitmapGuard() { DeleteObject(value); }
    } guard{mask};
    if (!evidence_.empty()) {
      // Save the exact generated DIB handed to DWM, never screen pixels.
      DIBSECTION dib{};
      if (GetObjectW(mask, sizeof(dib), &dib) && dib.dsBm.bmBits) {
        BITMAPFILEHEADER header{};
        header.bfType = 0x4d42;
        header.bfOffBits = sizeof(header) + sizeof(BITMAPINFOHEADER);
        header.bfSize = header.bfOffBits + width * height * 4;
        auto info = dib.dsBmih;
        info.biHeight = -height;
        std::string bytes(reinterpret_cast<const char*>(&header), sizeof(header));
        bytes.append(reinterpret_cast<const char*>(&info), sizeof(info));
        bytes.append(static_cast<const char*>(dib.dsBm.bmBits), width * height * 4);
        const auto name = thumb ? L"qa-thumbnail" : L"qa-live-preview";
        ReplaceFileAtomic(evidence_ / (std::wstring(name) + L".bmp"), bytes);
        ReplaceFileAtomic(evidence_ / (std::wstring(name) + L".txt"), std::to_string(hr));
      }
    }
  }
  return true;
}
}  // namespace prism
