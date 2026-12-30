#include "public_snapshot.h"
#include "corner_widget.h"
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>
#include <algorithm>
#include <cmath>
#include <set>
#include <tuple>

namespace prism {
namespace {
using namespace winrt::Windows::Data::Json;
constexpr DWORD max_bytes = 24576;
constexpr int64_t epoch_ticks = 116444736000000000LL;
constexpr int max_interval_days = 366;
bool LocalAt(int64_t ms, const TIME_ZONE_INFORMATION* zone, SYSTEMTIME& local) {
  if (ms < 0 || ms > 4102444800000LL) return false;
  ULARGE_INTEGER ticks{};
  ticks.QuadPart = static_cast<ULONGLONG>(ms * 10000 + epoch_ticks);
  FILETIME stamp{ticks.LowPart, ticks.HighPart};
  SYSTEMTIME utc{};
  return FileTimeToSystemTime(&stamp, &utc) && SystemTimeToTzSpecificLocalTime(zone, &utc, &local);
}
std::wstring Minute(const SYSTEMTIME& time) {
  wchar_t minute[6]{};
  swprintf_s(minute, L"%02u:%02u", time.wHour, time.wMinute);
  return minute;
}
int64_t Epoch(const JsonObject& row, const wchar_t* key) {
  if (!row.HasKey(key) || row.Lookup(key).ValueType() != JsonValueType::Number) return 0;
  const double value = row.GetNamedNumber(key);
  return value >= 1000000000000.0 && value <= 4102444800000.0 && std::trunc(value) == value
      ? static_cast<int64_t>(value) : 0;
}
std::wstring Date(SYSTEMTIME now, int offset = 0) {
  // Advance the local calendar fields without applying a DST conversion.
  if (offset != 0) {
    FILETIME stamp{};
    if (!SystemTimeToFileTime(&now, &stamp)) return {};
    ULARGE_INTEGER ticks{};
    ticks.LowPart = stamp.dwLowDateTime;
    ticks.HighPart = stamp.dwHighDateTime;
    ticks.QuadPart += offset * 864000000000LL;
    stamp = {ticks.LowPart, ticks.HighPart};
    if (!FileTimeToSystemTime(&stamp, &now)) return {};
  }
  wchar_t date[16]{};
  swprintf_s(date, L"%04u-%02u-%02u", now.wYear, now.wMonth, now.wDay);
  return date;
}
bool ValidTime(std::wstring_view time) {
  return time.size() == 5 && time[2] == L':' && time[0] >= L'0' && time[0] <= L'2' &&
      time[1] >= L'0' && time[1] <= (time[0] == L'2' ? L'3' : L'9') &&
      time[3] >= L'0' && time[3] <= L'5' && time[4] >= L'0' && time[4] <= L'9';
}
std::wstring Label(const JsonObject& source, const wchar_t* key) {
  const std::wstring title(source.GetNamedString(key, L""));
  if (title.size() > 200 || std::any_of(title.begin(), title.end(),
      [](wchar_t ch) { return ch < L' ' || (ch >= 0x7f && ch <= 0x9f) ||
          (ch >= 0x202a && ch <= 0x202e) || (ch >= 0x2066 && ch <= 0x2069); })) return {};
  return title;
}
bool CanDisplay(const JsonObject& row) {
  return (!row.HasKey(L"widget") || row.GetNamedBoolean(L"widget", false)) &&
      !row.GetNamedBoolean(L"private", false) && !row.GetNamedBoolean(L"local", false) &&
      !row.GetNamedBoolean(L"deleted", false);
}
using Rows = std::vector<AgendaRow>;
bool Earlier(const AgendaRow& a, const AgendaRow& b) {
  return std::tie(a.all_day, a.start_ms, a.time, a.end_ms, a.end, a.title) <
         std::tie(b.all_day, b.start_ms, b.time, b.end_ms, b.end, b.title);
}
Rows ParseRows(const JsonArray& rows, size_t limit) {
  Rows result;
  for (const auto& value : rows) {
    if (value.ValueType() != JsonValueType::Object) continue;
    auto row = value.GetObject();
    if (!CanDisplay(row) || !row.HasKey(L"time") ||
        row.Lookup(L"time").ValueType() != JsonValueType::String) continue;
    const std::wstring time(row.GetNamedString(L"time"));
    auto title = Label(row, L"title");
    if (title.find_first_not_of(L' ') == std::wstring::npos) continue;
    const std::wstring end(row.GetNamedString(L"end", L""));
    const bool all_day = row.GetNamedBoolean(L"allDay", false);
    const auto start_ms = Epoch(row, L"startMs"), end_ms = Epoch(row, L"endMs");
    if ((row.HasKey(L"startMs") && !start_ms) ||
        (row.HasKey(L"endMs") && (!start_ms || end_ms <= start_ms ||
            end_ms - start_ms > max_interval_days * 86400000LL))) continue;
    if (row.HasKey(L"allDay")) {
      if (!all_day || !time.empty() || row.HasKey(L"end") || start_ms) continue;
    } else if (!ValidTime(time) || (row.HasKey(L"end") &&
        (!ValidTime(end) || (start_ms ? !end_ms : end <= time)))) {
      continue;
    }
    result.push_back({time, title, end, all_day, start_ms, end_ms});
  }
  std::sort(result.begin(), result.end(), Earlier);
  if (result.size() > limit) result.resize(limit);
  return result;
}
JsonArray EncodeRows(const Rows& rows) {
  JsonArray list;
  for (const auto& item : rows) {
    JsonObject row;
    row.SetNamedValue(L"time", JsonValue::CreateStringValue(item.time));
    row.SetNamedValue(L"title", JsonValue::CreateStringValue(item.title));
    if (!item.end.empty()) row.SetNamedValue(L"end", JsonValue::CreateStringValue(item.end));
    if (item.start_ms) row.SetNamedValue(L"startMs", JsonValue::CreateNumberValue(static_cast<double>(item.start_ms)));
    if (item.end_ms) row.SetNamedValue(L"endMs", JsonValue::CreateNumberValue(static_cast<double>(item.end_ms)));
    if (item.all_day) row.SetNamedValue(L"allDay", JsonValue::CreateBooleanValue(true));
    list.Append(row);
  }
  return list;
}
PublicSnapshot Decode(const std::string& json, int64_t now_ms, const TIME_ZONE_INFORMATION* zone,
                      JsonObject* publish_days, std::wstring* publish_date = nullptr) {
  PublicSnapshot snapshot;
  SYSTEMTIME now{};
  if (json.empty() || json.size() > max_bytes || !LocalAt(now_ms, zone, now)) return {};
  auto source = JsonObject::Parse(Wide(json));
  if (!CanDisplay(source)) return {};
  snapshot.dark = source.GetNamedBoolean(L"dark", false);
  snapshot.direction = Label(source, L"direction");
  const auto today = Date(now);
  const auto minute = Minute(now);
  Rows active;
  std::set<std::tuple<int64_t, int64_t, std::wstring>> seen;
  auto collect = [&](const Rows& rows, bool same_day) {
    for (auto item : rows) {
      if (item.start_ms) {
        SYSTEMTIME start{}, end{};
        // Comparing the projected start date to today is the exclusive
        // next-midnight check, without constructing an ambiguous wall time.
        if ((item.end_ms ? item.end_ms : item.start_ms) <= now_ms ||
            !LocalAt(item.start_ms, zone, start) || Date(start) > today ||
            !seen.emplace(item.start_ms, item.end_ms, item.title).second) continue;
        item.time = Minute(start);
        if (item.end_ms) {
          if (!LocalAt(item.end_ms, zone, end)) continue;
          item.end = Minute(end);
          item.ongoing = item.start_ms <= now_ms;
        }
        const auto boundary = item.ongoing ? item.end_ms : item.start_ms;
        if (!snapshot.next_change_ms || boundary < snapshot.next_change_ms)
          snapshot.next_change_ms = boundary;
      } else {
        if (!same_day || (!item.all_day && (item.end.empty() ? item.time : item.end) <= minute))
          continue;
        item.ongoing = !item.end.empty() && item.time <= minute;
      }
      active.push_back(std::move(item));
    }
  };
  if (source.HasKey(L"days")) {
    auto days = source.GetNamedObject(L"days");
    const std::wstring origin(source.GetNamedString(L"date", L""));
    // Allow a zone change between serialization and publication. On reads
    // the last bucket may still hold a live interval months after publication.
    int first = publish_days ? -2 : -(max_interval_days + 6 + 2);
    int last = 2;
    while (first < last) {
      const int mid = first + (last - first) / 2;
      if (Date(now, mid) < origin) first = mid + 1;
      else last = mid;
    }
    if (Date(now, first) != origin) {
      if (!publish_days) return snapshot;
      first = 0;
    }
    if (publish_date) *publish_date = Date(now, first);
    size_t remaining = 32;
    for (int day = first; day < first + 7; ++day) {
      const auto key = Date(now, day);
      if (!days.HasKey(key) || days.Lookup(key).ValueType() != JsonValueType::Array) continue;
      auto rows = ParseRows(days.GetNamedArray(key), std::min<size_t>(12, remaining));
      remaining -= rows.size();
      if (publish_days) publish_days->SetNamedValue(key, EncodeRows(rows));
      collect(rows, day == 0);
    }
  } else {
    const auto rows = ParseRows(source.GetNamedArray(L"items"), 2);
    if (publish_days) publish_days->SetNamedValue(today, EncodeRows(rows));
    collect(rows, publish_days || source.GetNamedString(L"date", L"") == today);
  }
  std::sort(active.begin(), active.end(), Earlier);
  if (active.size() > 2) active.resize(2);
  snapshot.items = std::move(active);
  return snapshot;
}
}
PublicSnapshot ProjectSnapshot(const std::string& json, int64_t now_ms,
                               const TIME_ZONE_INFORMATION* zone) {
  try { return Decode(json, now_ms, zone, nullptr); } catch (...) { return {}; }
}
bool PublishSnapshot(const Profile& profile, const std::string& json) {
  // Rebuild a closed-schema document instead of copying arbitrary channel bytes.
  SYSTEMTIME now{};
  const auto now_ms = NowMs();
  if (!LocalAt(now_ms, nullptr, now)) return false;
  auto date = Date(now);
  PublicSnapshot snapshot;
  JsonObject days, out;
  bool valid = true;
  try { snapshot = Decode(json, now_ms, nullptr, &days, &date); }
  catch (...) { valid = false; days = JsonObject(); }
  out.SetNamedValue(L"date", JsonValue::CreateStringValue(date));
  out.SetNamedValue(L"dark", JsonValue::CreateBooleanValue(snapshot.dark));
  out.SetNamedValue(L"direction", JsonValue::CreateStringValue(snapshot.direction));
  out.SetNamedValue(L"items", EncodeRows(snapshot.items));
  out.SetNamedValue(L"days", days);
  const auto path = profile.root / L"widget.json";
  const std::string content = Utf8(out.Stringify());
  if (ReadFileBounded(path, max_bytes) == content) return valid;
  if (content.empty() || content.size() > max_bytes || !ReplaceFileAtomic(path, content)) {
    DeleteFileW(path.c_str());  // Do not leave a revoked title in a stale snapshot.
    return false;
  }
  return valid;
}
PublicSnapshot ReadSnapshot(const Profile& profile) {
  try {
    auto bytes = ReadFileBounded(profile.root / L"widget.json", max_bytes);
    if (bytes) return ProjectSnapshot(*bytes, NowMs());
  } catch (...) { /* Corruption fails closed. */ }
  return {};
}
}  // namespace prism
