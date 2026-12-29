#pragma once
#include "native_support.h"
#include <vector>

namespace prism {
struct Receipt {
  std::wstring id, token, status;
  int64_t delivered_at;
};
class TaskReminders {
 public:
  explicit TaskReminders(const Profile& profile) : profile_(profile) {}
  bool Schedule(const std::wstring& id, const std::wstring& token, int64_t at);
  bool Cancel(const std::wstring& id);
  std::vector<Receipt> Receipts();
  int Deliver();
 private:
  const Profile& profile_;
};
}  // namespace prism
