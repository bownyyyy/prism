#pragma once
#include "native_support.h"
namespace prism {
class FramelessWindow {
 public:
  explicit FramelessWindow(const Profile& profile) : path_(profile.root / L"window.txt"), ime_(profile.ime) {}
  ~FramelessWindow();
  void Restore(HWND window);
  void AttachChild(HWND child);
  void Save(HWND window);
  void SetTitleBarRects(RECT maximize, RECT drag) { maximize_ = maximize; drag_ = drag; }
  static void Toggle(HWND window);
  static void StartDrag(HWND window);
  std::optional<LRESULT> Message(HWND hwnd, UINT msg, WPARAM w, LPARAM l);
 private:
  static LRESULT CALLBACK ChildProc(HWND, UINT, WPARAM, LPARAM, UINT_PTR, DWORD_PTR);
  LRESULT Hit(HWND hwnd, LPARAM screen) const;
  fs::path path_;
  int ime_ = 0;
  HWND child_ = nullptr;
  RECT maximize_{}, drag_{}, normal_{};
  bool maximized_ = false;
};
}  // namespace prism
