#include "native_bridge.h"
#include "dpapi_vault.h"
#include "task_reminders.h"
#include "updater.h"
#include <roapi.h>
#include <cstring>
#include <cwchar>
#include <iterator>

namespace prism {
namespace {
using V = flutter::EncodableValue;
using Map = flutter::EncodableMap;
using List = flutter::EncodableList;
std::string LocalTimeZone() {
  // ICU's process default can outlive WM_TIMECHANGE. Resolve the live
  // Windows key on every call, including on systems with older ICU builds.
  DYNAMIC_TIME_ZONE_INFORMATION info{};
  if (GetDynamicTimeZoneInformation(&info) == TIME_ZONE_ID_INVALID) return {};
  const auto key_length = wcsnlen(info.TimeZoneKeyName, std::size(info.TimeZoneKeyName));
  // System ICU is optional on older Windows installations. Its UChar
  // buffer contains UTF-16 code units, just like wchar_t on Windows.
  if (auto icu = LoadLibraryExW(L"icu.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32)) {
    using GetZone = int32_t(__cdecl*)(const wchar_t*, int32_t, const char*, wchar_t*, int32_t, int32_t*);
    const auto symbol = GetProcAddress(icu, "ucal_getTimeZoneIDForWindowsID");
    GetZone get_zone = nullptr;
    static_assert(sizeof(get_zone) == sizeof(symbol));
    std::memcpy(&get_zone, &symbol, sizeof(get_zone));
    wchar_t zone[128]{};
    int32_t status = 0;
    const auto length = get_zone ? get_zone(info.TimeZoneKeyName, static_cast<int32_t>(key_length),
                                            nullptr, zone, ARRAYSIZE(zone), &status) : 0;
    FreeLibrary(icu);
    if (status <= 0 && length > 0 && length < static_cast<int32_t>(ARRAYSIZE(zone))) {
      auto id = Utf8(std::wstring_view(zone, length));
      if (!id.empty() && id != "Etc/Unknown") return id;
    }
  }
  return Utf8(std::wstring_view(info.TimeZoneKeyName, key_length));
}
const V& Field(const V& arg, const char* key) {
  static const V empty;
  const auto map = std::get_if<Map>(&arg);
  if (!map) return empty;
  auto it = map->find(V(key));
  return it == map->end() ? empty : it->second;
}
std::wstring StringField(const V& arg, const char* key) {
  auto value = std::get_if<std::string>(&Field(arg, key));
  return value ? Wide(*value) : L"";
}
RECT Rect(const V& value) {
  auto list = std::get_if<List>(&value);
  if (!list || list->size() != 4) return {};
  LONG coords[4]{};
  for (size_t i = 0; i < 4; ++i) {
    auto n = (*list)[i].TryGetLongValue();
    if (!n || *n < 0 || *n > 100000) return {};
    coords[i] = static_cast<LONG>(*n);
  }
  return {coords[0], coords[1], coords[2], coords[3]};
}
void Clean(V& value) {
  if (auto bytes = std::get_if<Bytes>(&value)) Scrub(*bytes);
  if (auto map = std::get_if<Map>(&value)) for (auto& item : *map) Clean(item.second);
}
}
NativeBridge::NativeBridge(const Profile& profile, FramelessWindow& frame, HWND hwnd, HWND content,
                           flutter::BinaryMessenger* messenger)
    : profile_(profile), frame_(frame), hwnd_(hwnd), audio_(hwnd, messenger), corner_(profile),
      methods_(messenger, "app.prism.next/windows", &flutter::StandardMethodCodec::GetInstance()),
      events_(messenger, "app.prism.next/windows/events", &flutter::StandardMethodCodec::GetInstance()) {
  SetPropW(hwnd_, profile_.Name(L"owner").c_str(), reinterpret_cast<HANDLE>(1));
  privacy_.Attach(hwnd_, content, profile_);
  tray_.Attach(hwnd_);
  methods_.SetMethodCallHandler([this](const auto& call, Reply result) {
    Call(call, std::move(result));
  });
  events_.SetStreamHandler(std::make_unique<flutter::StreamHandlerFunctions<V>>(
      [this](const V*, std::unique_ptr<flutter::EventSink<V>>&& sink) {
        sink_ = std::move(sink);
        if (!pending_intent_.empty()) { Emit(pending_intent_); pending_intent_.clear(); }
        if (privacy_.locked()) Emit("lock");
        return std::unique_ptr<flutter::StreamHandlerError<V>>{};
      },
      [this](const V*) {
        sink_.reset();
        return std::unique_ptr<flutter::StreamHandlerError<V>>{};
      }));
  worker_ = std::thread([this] { Worker(); });
}
NativeBridge::~NativeBridge() {
  RemovePropW(hwnd_, profile_.Name(L"owner").c_str());
  events_.SetStreamHandler(nullptr);
  methods_.SetMethodCallHandler(nullptr);
  sink_.reset();
  {
    std::lock_guard<std::mutex> guard(mutex_);
    running_ = false;
  }
  wake_.notify_all();
  if (worker_.joinable()) worker_.join();
  Drain();
}
void NativeBridge::Emit(const std::string& event) {
  if (sink_) sink_->Success(V(event));
  else if (event == "capture" || event == "voice") pending_intent_ = event;
}
void NativeBridge::Activate(bool capture, bool voice) {
  if (privacy_.locked() || exit_requested_) return;
  Present(hwnd_);
  Emit(voice ? "voice" : capture ? "capture" : "open");
}
std::optional<LRESULT> NativeBridge::Message(UINT message, WPARAM w, LPARAM l) {
  if (audio_.Message(message, w, l)) return 0;
  if (message == WM_CLOSE || message == WM_QUERYENDSESSION ||
      (message == WM_SIZE && w == SIZE_MINIMIZED) ||
      (message == WM_POWERBROADCAST && w == PBT_APMSUSPEND)) audio_.Stop("interrupted");
  if (message == kNativeReply) { Drain(); return 0; }
  if (message == kCloseAfterFlush && exit_acknowledged_) {
    if (profile_.benchmark) SetPropW(hwnd_, L"Prism.Flushed", reinterpret_cast<HANDLE>(1));
    frame_.Save(hwnd_);
    // Exit the message pump first. The owner destroys us outside this callback.
    PostQuitMessage(0);
    return 0;
  }
  if (message == WM_CLOSE) {
    if (!sink_) { frame_.Save(hwnd_); PostQuitMessage(0); }
    else if (!exit_requested_) { exit_requested_ = true; Emit("exit"); }
    return 0;
  }
  if (message == WM_QUERYENDSESSION) { Emit("flush"); return TRUE; }
  if (message == WM_TIMECHANGE) { Emit("timeChange"); return 0; }
  if (profile_.benchmark && message == WM_WTSSESSION_CHANGE) {
    SetPropW(hwnd_, L"Prism.Session", reinterpret_cast<HANDLE>(w));
  }
  if (message == kCornerHidden) { Emit("cornerHidden"); return 0; }
  if (privacy_.Message(message, w, l, [this](bool locked) {
        locked_.store(locked);
        if (locked) audio_.Stop("interrupted");
        corner_.Session(locked);
        Emit(locked ? "lock" : "unlock");
      })) return 0;
  switch (tray_.Message(message, l, message == kTray && corner_.Visible())) {
    case Tray::Command::open: Activate(false); break;
    case Tray::Command::capture: Activate(true); break;
    case Tray::Command::corner:
      if (!privacy_.locked()) Emit(corner_.Visible() ? "cornerHidden" : "cornerShown");
      break;
    case Tray::Command::exit: PostMessageW(hwnd_, WM_CLOSE, 0, 0); break;
    default: return {};
  }
  return 0;
}
void NativeBridge::Call(const flutter::MethodCall<V>& call, Reply result) {
  const std::string& m = call.method_name();
  const V empty;
  const auto& arg = call.arguments() ? *call.arguments() : empty;
  const auto flag = std::get_if<bool>(&arg);
  bool ok = true;
  if (m == "window.minimize") PostMessageW(hwnd_, WM_SYSCOMMAND, SC_MINIMIZE, 0);
  else if (m == "window.toggleMaximize") FramelessWindow::Toggle(hwnd_);
  else if (m == "window.startDrag") FramelessWindow::StartDrag(hwnd_);
  else if (m == "window.requestClose") PostMessageW(hwnd_, WM_CLOSE, 0, 0);
  else if (m == "window.close") {
    if (update_reply_) {
      if (LaunchUpdate(profile_)) update_reply_->Success();
      else update_reply_->Error("update_launch");
      update_reply_.reset();
    }
    exit_requested_ = exit_acknowledged_ = true;
    PostMessageW(hwnd_, kCloseAfterFlush, 0, 0);
  } else if (m == "window.cancelExit") {
    exit_requested_ = false;
    if (update_reply_) {
      update_reply_->Error("draft_flush");
      update_reply_.reset();
    }
  }
  else if (m == "window.isMaximized") { result->Success(V(IsZoomed(hwnd_) != FALSE)); return; }
  else if (m == "window.setTitleBarRects")
    frame_.SetTitleBarRects(Rect(Field(arg, "maximize")), Rect(Field(arg, "drag")));
  else if (m == "window.setPrivacyPreview") ok = flag && privacy_.Set(*flag);
  else if (m == "window.setTrayEnabled") ok = flag && tray_.Enable(*flag);
  else if (m == "audio.start") {
    const auto error = privacy_.locked() || exit_requested_ || IsIconic(hwnd_)
        ? "interrupted" : audio_.Start();
    if (error) result->Error(error);
    else result->Success();
    return;
  } else if (m == "audio.stop") audio_.Stop();
  else if (m == "storage.privateDirectory") { result->Success(V(Utf8(profile_.root.wstring()))); return; }
  else if (m == "reminders.precision") {
    result->Success(V(profile_.qa.empty() || profile_.scheduler_test ? "exact" : "unavailable"));
    return;
  } else if (m == "qa.ready" && profile_.benchmark) {
    LARGE_INTEGER ticks{};
    QueryPerformanceCounter(&ticks);
    SetPropW(hwnd_, L"Prism.Built", reinterpret_cast<HANDLE>(ticks.QuadPart));
    const auto number = Field(arg, "frame").TryGetLongValue().value_or(-1);
    SetPropW(hwnd_, L"Prism.Frame", reinterpret_cast<HANDLE>(number + 1));
    const auto vsync = Field(arg, "vsync").TryGetLongValue().value_or(1);
    SetPropW(hwnd_, L"Prism.Interactive", reinterpret_cast<HANDLE>(vsync > 0 ? vsync : 1));
  } else if (m == "device.timeZone" || m == "update.capabilities" || m == "update.confirmHealthy" ||
             m == "update.applyDelta" || m == "update.launchInstaller" || m == "update.rollback" ||
             m == "widget.publish" || m == "widget.setCornerVisible" ||
             m == "dpapi.protect" || m == "dpapi.unprotect" ||
             m == "reminders.schedule" || m == "reminders.cancel" || m == "reminders.receipts") {
    if (m == "widget.publish") {
      const auto dark = std::get_if<bool>(&Field(arg, "dark"));
      if (dark) privacy_.SetDark(*dark);
    }
    {
      std::lock_guard<std::mutex> guard(mutex_);
      jobs_.push_back({m, arg, std::move(result), {}});
      // StandardMethodCodec owns the mutable decoded buffer for this call.
      // Scrub it immediately after transferring the independent worker copy.
      if (m == "dpapi.protect" || m == "dpapi.unprotect") Clean(const_cast<V&>(arg));
    }
    wake_.notify_one();
    return;
  } else { result->NotImplemented(); return; }
  if (ok) result->Success();
  else result->Error("unavailable");
}
std::optional<V> NativeBridge::Execute(Job& job) {
  auto& a = job.args;
  auto& method = job.method;
  if (method == "device.timeZone") return V(LocalTimeZone());
  if (method == "update.capabilities") {
    const auto info = UpdateCapabilities(profile_);
    return V(Map{
        {V("appDir"), V(Utf8(info.app_dir.wstring()))},
        {V("updatesDir"), V(Utf8((profile_.root / L"updates").wstring()))},
        {V("writable"), V(info.writable)}, {V("hasRollback"), V(info.rollback_build > 0)},
        {V("rollbackBuild"), V(info.rollback_build)}, {V("failedDeltaBuild"), V(info.failed_delta_build)},
        {V("lastRollbackEvent"), info.last_rollback.empty() ? V() : V(info.last_rollback)}});
  }
  if (method == "update.confirmHealthy") {
    if (!ConfirmHealthy(profile_)) return {};
    return V();
  }
  if (method == "update.applyDelta" || method == "update.launchInstaller" ||
      method == "update.rollback") {
    UpdateRequest update;
    update.action = method;
    update.package = StringField(a, method == "update.applyDelta" ? "zipPath" : "installerPath");
    update.hashes_json = StringField(a, "targetHashesJson");
    update.sha256 = StringField(a, "expectedSha256");
    update.size = Field(a, "expectedSize").TryGetLongValue().value_or(0);
    update.from_build = Field(a, "fromBuild").TryGetLongValue().value_or(0);
    update.to_build = Field(a, "toBuild").TryGetLongValue().value_or(0);
    if (!PrepareUpdate(profile_, update) || !corner_.Show(false)) return {};
    return V();
  }
  if (method == "widget.setCornerVisible") {
    const auto flag = std::get_if<bool>(&a);
    if (!flag || !corner_.Show(*flag)) return {};
    // The session may have locked before the new child registered with WTS.
    if (*flag && locked_.load()) corner_.Session(true);
    return V();
  }
  if (method == "widget.publish") {
    auto json = std::get_if<std::string>(&Field(a, "snapshot"));
    bool ok = json && PublishSnapshot(profile_, *json);
    corner_.Invalidate();
    return ok ? std::optional<V>(V()) : std::nullopt;
  }
  if (method == "dpapi.protect" || method == "dpapi.unprotect") {
    const bool open = method == "dpapi.unprotect";
    const auto bytes = std::get_if<Bytes>(&Field(a, open ? "payload" : "bytes"));
    const auto entropy = std::get_if<Bytes>(&Field(a, "entropy"));
    Bytes out;
    if (!bytes || !entropy || !Dpapi(open, *bytes, *entropy, &out)) return {};
    return V(std::move(out));
  }
  TaskReminders reminders(profile_);
  if (method == "reminders.receipts") {
    List list;
    for (const auto& row : reminders.Receipts()) {
      list.emplace_back(Map{{V("id"), V(Utf8(row.id))}, {V("token"), V(Utf8(row.token))},
                            {V("deliveredAt"), V(row.delivered_at)}, {V("status"), V(Utf8(row.status))}});
    }
    return V(std::move(list));
  }
  const auto id = StringField(a, "id");
  if (method == "reminders.cancel") {
    if (!reminders.Cancel(id)) return {};
    return V();
  }
  const auto at = Field(a, "epochMs").TryGetLongValue();
  const auto token = StringField(a, "token");
  if (!at || !reminders.Schedule(id, token, *at)) return V("unavailable");
  return V(profile_.qa.empty() || profile_.scheduler_test ? "exact" : "unavailable");
}
void NativeBridge::Worker() {
  const auto initialized = RoInitialize(RO_INIT_MULTITHREADED);
  for (;;) {
    std::unique_lock<std::mutex> guard(mutex_);
    wake_.wait(guard, [this] { return !running_ || !jobs_.empty(); });
    if (jobs_.empty()) break;
    Job job = std::move(jobs_.front());
    jobs_.pop_front();
    guard.unlock();
    try { job.answer = Execute(job); } catch (...) { job.answer.reset(); }
    Clean(job.args);
    guard.lock();
    done_.push_back(std::move(job));
    guard.unlock();
    PostMessageW(hwnd_, kNativeReply, 0, 0);
  }
  if (SUCCEEDED(initialized)) RoUninitialize();
}
void NativeBridge::Drain() {
  std::deque<Job> replies;
  {
    std::lock_guard<std::mutex> guard(mutex_);
    replies.swap(done_);
  }
  for (auto& job : replies) {
    if (!job.answer) job.result->Error("unavailable");
    else if (job.method == "update.applyDelta" || job.method == "update.launchInstaller" ||
             job.method == "update.rollback") {
      if (!sink_ || exit_requested_ || update_reply_) {
        job.result->Error("unavailable");
        continue;
      }
      // Flutter's normal exit observer awaits pending shares, flushes the
      // active editors and closes the database before calling window.close.
      update_reply_ = std::move(job.result);
      exit_requested_ = true;
      Emit("exit");
    }
    else {
      job.result->Success(*job.answer);
      Clean(*job.answer);
    }
  }
}
}  // namespace prism
