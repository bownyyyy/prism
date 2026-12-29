#pragma once
#include "native_support.h"
#include <vector>
namespace prism {
struct AgendaRow { std::wstring time, title; };
struct PublicSnapshot {
  std::vector<AgendaRow> items;
  std::wstring direction;
  bool dark = false;
};
PublicSnapshot ReadSnapshot(const Profile& profile);
}  // namespace prism
