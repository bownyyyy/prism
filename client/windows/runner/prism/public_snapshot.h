#pragma once
#include "native_support.h"
#include <vector>
namespace prism {
struct AgendaRow {
  std::wstring time, title, end;
  bool all_day = false;
};
struct PublicSnapshot {
  std::vector<AgendaRow> items;
  std::wstring direction;
  bool dark = false;
};
PublicSnapshot ReadSnapshot(const Profile& profile);
}  // namespace prism
