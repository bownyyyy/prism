#include "public_snapshot.h"
#include "corner_widget.h"
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>
#include <algorithm>

namespace prism {
namespace {
using namespace winrt::Windows::Data::Json;
std::wstring Date() {
  SYSTEMTIME now{};
  GetLocalTime(&now);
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
      [](wchar_t ch) { return ch < L' '; })) return {};
  return title;
}
PublicSnapshot Decode(const std::string& json, bool from_disk) {
  PublicSnapshot snapshot;
  if (json.empty() || json.size() > 8192) return {};
  auto source = JsonObject::Parse(Wide(json));
  snapshot.dark = source.GetNamedBoolean(L"dark", false);
  if (from_disk && source.GetNamedString(L"date", L"") != Date()) return snapshot;
  auto rows = source.GetNamedArray(L"items");
  for (uint32_t i = 0; i < std::min(rows.Size(), 2u); ++i) {
    auto row = rows.GetObjectAt(i);
    const std::wstring time(row.GetNamedString(L"time", L""));
    auto title = Label(row, L"title");
    if (!title.empty() && ValidTime(time)) snapshot.items.push_back({time, title});
  }
  snapshot.direction = Label(source, L"direction");
  return snapshot;
}
}
bool PublishSnapshot(const Profile& profile, const std::string& json) {
  // Rebuild a closed-schema document instead of copying arbitrary channel bytes.
  PublicSnapshot snapshot;
  bool valid = true;
  try { snapshot = Decode(json, false); } catch (...) { valid = false; }
  JsonObject out;
  JsonArray list;
  for (const auto& item : snapshot.items) {
    JsonObject row;
    row.SetNamedValue(L"time", JsonValue::CreateStringValue(item.time));
    row.SetNamedValue(L"title", JsonValue::CreateStringValue(item.title));
    list.Append(row);
  }
  out.SetNamedValue(L"date", JsonValue::CreateStringValue(Date()));
  out.SetNamedValue(L"dark", JsonValue::CreateBooleanValue(snapshot.dark));
  out.SetNamedValue(L"direction", JsonValue::CreateStringValue(snapshot.direction));
  out.SetNamedValue(L"items", list);
  const auto path = profile.root / L"widget.json";
  const std::string content = Utf8(out.Stringify());
  if (ReadFileBounded(path, 8192) == content) return valid;
  if (!ReplaceFileAtomic(path, content)) {
    DeleteFileW(path.c_str());  // Do not leave a revoked title in a stale snapshot.
    return false;
  }
  return valid;
}
PublicSnapshot ReadSnapshot(const Profile& profile) {
  try {
    auto bytes = ReadFileBounded(profile.root / L"widget.json", 8192);
    if (bytes) return Decode(*bytes, true);
  } catch (...) { /* Corruption fails closed. */ }
  return {};
}
}  // namespace prism
