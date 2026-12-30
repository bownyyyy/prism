#pragma once
#include "native_support.h"
#include <vector>
namespace prism {
struct AgendaRow {
  std::wstring time, title, end;
  bool all_day = false;
  int64_t start_ms = 0, end_ms = 0;
  bool ongoing = false;
};
struct PublicSnapshot {
  std::vector<AgendaRow> items;
  std::wstring direction;
  bool dark = false;
  int64_t next_change_ms = 0;
};
PublicSnapshot ProjectSnapshot(const std::string& json, int64_t now_ms,
                               const TIME_ZONE_INFORMATION* zone = nullptr);
PublicSnapshot ReadSnapshot(const Profile& profile);
}  // namespace prism
