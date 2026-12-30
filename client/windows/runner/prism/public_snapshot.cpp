#include "public_snapshot.h"
#include "corner_widget.h"
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>
#include <algorithm>
#include <tuple>

namespace prism {
namespace {
using namespace winrt::Windows::Data::Json;
constexpr DWORD max_bytes = 24576;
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
    if (row.HasKey(L"allDay")) {
      if (!all_day || !time.empty() || row.HasKey(L"end")) continue;
    } else if (!ValidTime(time) || (row.HasKey(L"end") && (!ValidTime(end) || end <= time))) {
      continue;
    }
    result.push_back({time, title, end, all_day});
  }
  std::sort(result.begin(), result.end(), [](const AgendaRow& a, const AgendaRow& b) {
    return std::tie(a.all_day, a.time, a.end, a.title) < std::tie(b.all_day, b.time, b.end, b.title);
  });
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
    if (item.all_day) row.SetNamedValue(L"allDay", JsonValue::CreateBooleanValue(true));
    list.Append(row);
  }
  return list;
}
PublicSnapshot Decode(const std::string& json, const SYSTEMTIME& now, JsonObject* publish_days) {
  PublicSnapshot snapshot;
  if (json.empty() || json.size() > max_bytes) return {};
  auto source = JsonObject::Parse(Wide(json));
  if (!CanDisplay(source)) return {};
  snapshot.dark = source.GetNamedBoolean(L"dark", false);
  snapshot.direction = Label(source, L"direction");
  const auto today = Date(now);
  Rows active;
  if (source.HasKey(L"days")) {
    auto days = source.GetNamedObject(L"days");
    int first = 0;
    if (!publish_days) {
      const std::wstring origin(source.GetNamedString(L"date", L""));
      while (first > -7 && Date(now, first) != origin) --first;
      if (first == -7) return snapshot;
    }
    size_t remaining = 32;
    for (int day = first; day < first + 7; ++day) {
      const auto key = Date(now, day);
      if (!days.HasKey(key) || days.Lookup(key).ValueType() != JsonValueType::Array) continue;
      auto rows = ParseRows(days.GetNamedArray(key), std::min<size_t>(12, remaining));
      remaining -= rows.size();
      if (publish_days) publish_days->SetNamedValue(key, EncodeRows(rows));
      if (day == 0) {
        active = std::move(rows);
        if (!publish_days) break;
      }
    }
  } else if (publish_days || source.GetNamedString(L"date", L"") == today) {
    active = ParseRows(source.GetNamedArray(L"items"), 2);
    if (publish_days) publish_days->SetNamedValue(today, EncodeRows(active));
  }
  wchar_t minute[6]{};
  swprintf_s(minute, L"%02u:%02u", now.wHour, now.wMinute);
  for (const auto& item : active) {
    if (item.all_day || (item.end.empty() ? item.time : item.end) > minute) {
      snapshot.items.push_back(item);
      if (snapshot.items.size() == 2) break;
    }
  }
  return snapshot;
}
}
bool PublishSnapshot(const Profile& profile, const std::string& json) {
  // Rebuild a closed-schema document instead of copying arbitrary channel bytes.
  SYSTEMTIME now{};
  GetLocalTime(&now);
  PublicSnapshot snapshot;
  JsonObject days, out;
  bool valid = true;
  try { snapshot = Decode(json, now, &days); } catch (...) { valid = false; days = JsonObject(); }
  out.SetNamedValue(L"date", JsonValue::CreateStringValue(Date(now)));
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
    SYSTEMTIME now{};
    GetLocalTime(&now);
    if (bytes) return Decode(*bytes, now, nullptr);
  } catch (...) { /* Corruption fails closed. */ }
  return {};
}
}  // namespace prism
