// Compile with public_snapshot.cpp and native_support.cpp, link windowsapp,
// shell32, ole32 and user32. All calendar checks use explicit test zones.
#include "runner/prism/public_snapshot.h"
#include "runner/prism/corner_widget.h"
#include <winrt/base.h>
#include <cassert>
#include <iostream>

namespace {
int64_t Utc(WORD month, WORD day, WORD hour, WORD minute, WORD year = 2026) {
  SYSTEMTIME time{year, month, 0, day, hour, minute, 0, 0};
  FILETIME file{};
  if (!SystemTimeToFileTime(&time, &file)) std::terminate();
  ULARGE_INTEGER ticks{};
  ticks.LowPart = file.dwLowDateTime;
  ticks.HighPart = file.dwHighDateTime;
  return static_cast<int64_t>(ticks.QuadPart / 10000) - 11644473600000LL;
}

std::string Item(int64_t start, int64_t end = 0) {
  return R"({"title":"日程","time":"09:00","id":"private","startMs":)" +
      std::to_string(start) + (end ? R"(,"end":"09:30","endMs":)" + std::to_string(end) : "") + "}";
}

std::string Days(const std::string& date, const std::string& rows) {
  return R"({"date":")" + date + R"(","days":{")" + date + R"(":[)" + rows + "]}}";
}

void CheckLongInterval(const std::string& date, int64_t start, int64_t end,
                       const TIME_ZONE_INFORMATION& zone) {
  const auto doc = Days(date, Item(start, end));
  constexpr int64_t day = 86400000LL;
  for (const auto at : {start, start + day, start + 6 * day, end - 1}) {
    const auto live = prism::ProjectSnapshot(doc, at, &zone);
    assert(live.items.size() == 1 && live.items[0].ongoing);
    assert(live.items[0].time == L"09:00" && live.items[0].end == L"09:00");
    assert(live.items[0].start_ms == start && live.items[0].end_ms == end);
    assert(live.next_change_ms == end);
  }
  assert(prism::ProjectSnapshot(doc, end, &zone).items.empty());
}
}  // namespace

int main() {
  winrt::init_apartment();
  TIME_ZONE_INFORMATION utc{}, east{}, ny{};
  east.Bias = -480;
  ny.Bias = 300;
  ny.DaylightBias = -60;
  ny.DaylightDate = {0, 3, 0, 2, 2, 0, 0, 0};
  ny.StandardDate = {0, 11, 0, 1, 2, 0, 0, 0};
  using prism::ProjectSnapshot;
  const std::string date = "2026-12-30";
  const auto overnight = Days(date, Item(Utc(12,30,22,0), Utc(12,31,1,0)) + "," +
      Item(Utc(12,30,23,0), Utc(12,31,0,0)));
  for (WORD minute : {WORD{58}, WORD{59}}) {
    const auto late = ProjectSnapshot(overnight, Utc(12,30,23,minute), &utc);
    assert(late.items.size() == 2 && late.items[0].ongoing && late.items[1].ongoing);
    assert(late.next_change_ms == Utc(12,31,0,0));
  }
  const auto midnight = ProjectSnapshot(overnight, Utc(12,31,0,0), &utc);
  assert(midnight.items.size() == 1 && midnight.items[0].ongoing);
  assert(ProjectSnapshot(overnight, Utc(12,31,1,0), &utc).items.empty());
  const auto last = Days(date, Item(Utc(12,30,23,59)) + "," +
      Item(Utc(12,30,23,10), Utc(12,30,23,59)));
  assert(ProjectSnapshot(last, Utc(12,30,23,58), &utc).items.size() == 2);
  assert(ProjectSnapshot(last, Utc(12,30,23,59), &utc).items.empty());

  const auto dst = Days("2026-11-01", Item(Utc(11,1,5,45), Utc(11,1,6,15)));
  for (const auto at : {Utc(11,1,5,50), Utc(11,1,6,5)}) {
    const auto live = ProjectSnapshot(dst, at, &ny);
    assert(live.items.size() == 1 && live.items[0].ongoing);
    assert(live.items[0].time == L"01:45" && live.items[0].end == L"01:15");
    assert(live.next_change_ms == Utc(11,1,6,15));
  }
  assert(ProjectSnapshot(dst, Utc(11,1,6,15), &ny).items.empty());
  CheckLongInterval("2026-12-29", Utc(12,29,9,0), Utc(1,6,9,0,2027), utc);
  CheckLongInterval("2026-10-29", Utc(10,29,13,0), Utc(11,5,14,0), ny);
  CheckLongInterval("2026-01-01", Utc(1,1,9,0), Utc(1,2,9,0,2027), utc);
  const auto start = Utc(12,30,8,0);
  const auto too_long = Days(date, Item(start, start + 366LL * 86400000LL + 1));
  assert(ProjectSnapshot(too_long, Utc(12,30,8,30), &utc).items.empty());
  const auto shifted = Days(date, Item(Utc(12,30,9,0)) + "," + Item(Utc(12,30,20,0)) +
      R"(,{"title":"deadline","time":"","allDay":true})");
  const auto today = ProjectSnapshot(shifted, Utc(12,30,8,30), &east);
  assert(today.items.size() == 2 && today.items[0].time == L"17:00" && today.items[1].all_day);
  const auto next = ProjectSnapshot(shifted, Utc(12,30,16,30), &east);
  assert(next.items.size() == 1 && next.items[0].time == L"04:00");
  const auto bad = Days(date, R"({"time":"10:00","title":"bad","startMs":"1800000000000"},
      {"time":"10:00","title":"bad","endMs":1800000000000},
      {"time":"10:00","title":"bad","startMs":1800000000000.25},
      {"time":"10:00","title":"bad","private":true},
      {"time":"10:00","title":"legacy"})");
  const auto legacy = ProjectSnapshot(bad, Utc(12,30,8,30), &utc);
  assert(legacy.items.size() == 1 && legacy.items[0].title == L"legacy");

  prism::Profile profile;
  profile.root = prism::fs::path(L"build") / (L"widget-smoke-" + std::to_wstring(GetCurrentProcessId()));
  if (!prism::fs::create_directory(profile.root)) return 2;
  const auto now = prism::NowMs();
  const auto data = R"({"note":{"snippet":"private"},"items":[)" + Item(now-60000, now+60000) + "]}";
  assert(prism::PublishSnapshot(profile, data));
  const auto file = profile.root / L"widget.json";
  const auto saved = prism::ReadFileBounded(file, 24576);
  assert(saved && saved->find("private") == std::string::npos);
  const auto reread = prism::ReadSnapshot(profile);
  assert(reread.items.size() == 1 && reread.items[0].ongoing);
  assert(reread.items[0].start_ms == now-60000 && reread.items[0].end_ms == now+60000);
  assert(!prism::PublishSnapshot(profile, data + "trailing"));
  assert(prism::ReadSnapshot(profile).items.empty());
  prism::fs::remove(file);
  prism::fs::remove(profile.root);
  std::cout << "PASS midnight, repeated hour, long intervals, zone rollover, schema and public file round-trip\n";
}
