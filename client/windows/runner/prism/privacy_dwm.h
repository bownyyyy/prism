#pragma once
#include "native_support.h"
#include <functional>
namespace prism {
class PrivacyDwm {
 public:
  ~PrivacyDwm();
  void Attach(HWND hwnd, HWND content, const Profile& profile);
  bool Set(bool enabled);
  void SetDark(bool dark);
  bool Message(UINT msg, WPARAM w, LPARAM l, const std::function<void(bool)>& lock);
  bool locked() const { return locked_; }
  // The renderer operates exclusively on a freshly allocated, opaque DIB.
  static HBITMAP Mask(int width, int height, bool dark);
 private:
  fs::path evidence_;
  HWND hwnd_ = nullptr;
  HWND content_ = nullptr;
  bool locked_ = false, dark_ = false, enabled_ = true, registered_ = false;
};
}  // namespace prism
