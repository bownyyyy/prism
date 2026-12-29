#pragma once
#include "native_support.h"
#include <shellapi.h>
namespace prism {
class Tray {
 public:
  enum class Command { none, open, capture, corner, exit };
  ~Tray() { Enable(false); }
  void Attach(HWND window);
  bool Enable(bool enabled);
  Command Message(UINT msg, LPARAM l, bool corner);
 private:
  NOTIFYICONDATAW icon_{};
  UINT taskbar_created_ = 0;
  bool active_ = false;
};
}  // namespace prism
