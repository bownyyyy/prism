#pragma once
#include "native_support.h"
namespace prism {
// Wait on the UI thread alongside the message queue. No callbacks survive
// HWND destruction and events can be signalled while Flutter boots.
class SingleInstance {
 public:
  enum class Result { primary, notified, failure };
  explicit SingleInstance(const Profile& profile) : profile_(profile) {}
  Result Start();
  static bool Signal(const Profile& profile, bool capture);
  DWORD Wait() const;
 private:
  const Profile& profile_;
  Handle instance_, open_, capture_, voice_;
};
}  // namespace prism
