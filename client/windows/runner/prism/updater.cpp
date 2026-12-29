#include "updater.h"

#include <bcrypt.h>
#include <share.h>
#include <chrono>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>
#include <miniz.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <map>
#include <memory>
#include <set>
#include <stdexcept>

namespace prism {
namespace {
using namespace winrt::Windows::Data::Json;
using Hashes = std::map<std::wstring, std::wstring>;
constexpr int kBuild = FLUTTER_VERSION_BUILD;
constexpr DWORD kMaxJson = 512 * 1024;
constexpr int64_t kMaxPackage = 512LL * 1024 * 1024;

void Require(bool condition) {
  if (!condition) throw std::runtime_error("Update validation failed");
}

fs::path Updates(const Profile& p) { return p.root / L"updates"; }
fs::path Pending(const Profile& p) { return Updates(p) / L"pending_update.json"; }
fs::path JobPath(const Profile& p) { return Updates(p) / L"apply.json"; }
fs::path Backup(const fs::path& app, int build) {
  return app / L".rollback" / std::to_wstring(build);
}

// Reject junctions as well as symlinks, including in existing parents. Missing
// descendants are allowed only for subsequent CREATE_NEW or rename operations.
void CheckPath(const fs::path& path) {
  Require(path.is_absolute() && path.lexically_normal() == path &&
          path.native().find(L'\0') == std::wstring::npos);
  fs::path current = path.root_path();
  for (const auto& part : path.relative_path()) {
    current /= part;
    const DWORD attributes = GetFileAttributesW(current.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) {
      const DWORD code = GetLastError();
      Require(code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND);
      break;
    }
    Require(!(attributes & FILE_ATTRIBUTE_REPARSE_POINT));
  }
}

void MakeDir(const fs::path& path) {
  CheckPath(path);
  fs::create_directories(path);
  CheckPath(path);
}

std::wstring Lower(std::wstring name) {
  for (auto& c : name) if (c >= L'A' && c <= L'Z') c = static_cast<wchar_t>(c + 32);
  return name;
}

void CheckApp(const Profile& p, const fs::path& app) {
  CheckPath(p.root);
  CheckPath(app);
  const auto profile = Lower(p.root.wstring() + L"\\");
  const auto dir = Lower(app.wstring() + L"\\");
  Require(profile.find(dir) != 0 && dir.find(profile) != 0 && app.has_filename() &&
          !fs::exists(app / L"prism_v2.sqlite") && !fs::exists(app / L"vault.dpapi"));
}

bool Digest(const std::wstring& value) {
  return value.size() == 64 && value.find_first_not_of(L"0123456789abcdef") == std::wstring::npos;
}

void CheckName(const std::wstring& name) {
  const auto lower = Lower(name);
  constexpr auto allowed = L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-/.";
  Require(!name.empty() && name.size() <= 240 && name.back() != L'/' &&
          name.find_first_not_of(allowed) == std::wstring::npos &&
          (name == L"prism_client.exe" || name.find(L"data/") == 0 ||
           (name.find(L'/') == std::wstring::npos && fs::path(lower).extension() == L".dll")) &&
          lower.find(L".sqlite") == std::wstring::npos && lower.find(L".dpapi") == std::wstring::npos &&
          lower.find(L".db") == std::wstring::npos && lower.find(L".key") == std::wstring::npos);
  for (size_t pos = 0; pos < lower.size();) {
    const auto end = lower.find(L'/', pos);
    const auto part = lower.substr(pos, end - pos);
    Require(!part.empty() && part.front() != L'.' && part.back() != L'.');
    const auto base = part.substr(0, part.find(L'.'));
    Require(base != L"con" && base != L"aux" && base != L"nul" && base != L"prn" &&
            !(base.size() == 4 && (base.find(L"com") == 0 || base.find(L"lpt") == 0) &&
              base[3] >= L'0' && base[3] <= L'9'));
    if (end == std::wstring::npos) break;
    pos = end + 1;
  }
}

JsonObject ReadJson(const fs::path& path) {
  CheckPath(path);
  const auto bytes = ReadFileBounded(path, kMaxJson);
  Require(bytes.has_value());
  return JsonObject::Parse(Wide(*bytes));
}

void WriteJson(const fs::path& path, const JsonObject& json) {
  CheckPath(path);
  const auto bytes = Utf8(json.Stringify());
  Require(!bytes.empty() && bytes.size() <= kMaxJson && ReplaceFileAtomic(path, bytes));
}

void Put(const JsonObject& object, const wchar_t* name, int64_t value) {
  object.SetNamedValue(name, JsonValue::CreateNumberValue(static_cast<double>(value)));
}
void Put(const JsonObject& object, const wchar_t* name, const std::wstring& value) {
  object.SetNamedValue(name, JsonValue::CreateStringValue(value));
}
int Number(const JsonObject& object, const wchar_t* name, int minimum = 1) {
  const double value = object.GetNamedNumber(name);
  Require(value >= minimum && value <= INT_MAX && value == static_cast<int>(value));
  return static_cast<int>(value);
}

Hashes ParseHashes(const JsonObject& object, bool originals = false) {
  Require(object.Size() && object.Size() <= 512);
  Hashes result;
  std::set<std::wstring> seen;
  for (const auto& item : object) {
    const std::wstring name(item.Key());
    const std::wstring digest(item.Value().GetString());
    CheckName(name);
    Require(seen.insert(Lower(name)).second && (Digest(digest) || (originals && digest.empty())));
    result.emplace(name, digest);
  }
  return result;
}

class Sha256 {
 public:
  ~Sha256() {
    if (hash_) BCryptDestroyHash(hash_);
    if (provider_) BCryptCloseAlgorithmProvider(provider_, 0);
  }
  std::wstring File(const fs::path& path, int64_t expected_size = 0) {
    CheckPath(path);
    Handle file(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                            FILE_FLAG_SEQUENTIAL_SCAN | FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
    BY_HANDLE_FILE_INFORMATION info{};
    LARGE_INTEGER size{};
    Require(file && GetFileInformationByHandle(file.get(), &info) && info.nNumberOfLinks == 1 &&
            !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
            GetFileSizeEx(file.get(), &size) && size.QuadPart <= kMaxPackage &&
            (!expected_size || size.QuadPart == expected_size));
    Require(BCryptOpenAlgorithmProvider(&provider_, BCRYPT_SHA256_ALGORITHM, nullptr, 0) >= 0 &&
            BCryptCreateHash(provider_, &hash_, nullptr, 0, nullptr, 0, 0) >= 0);
    std::array<BYTE, 65536> buffer;
    for (;;) {
      DWORD bytes = 0;
      Require(ReadFile(file.get(), buffer.data(), static_cast<DWORD>(buffer.size()), &bytes, nullptr) != 0);
      if (!bytes) break;
      Require(BCryptHashData(hash_, buffer.data(), bytes, 0) >= 0);
    }
    BYTE hash[32]{};
    Require(BCryptFinishHash(hash_, hash, sizeof(hash), 0) >= 0);
    const wchar_t hex[] = L"0123456789abcdef";
    std::wstring result;
    for (const auto byte : hash) {
      result += hex[byte >> 4];
      result += hex[byte & 15];
    }
    return result;
  }
 private:
  BCRYPT_ALG_HANDLE provider_ = nullptr;
  BCRYPT_HASH_HANDLE hash_ = nullptr;
};

bool Launch(const fs::path& exe, const std::wstring& args) {
  std::wstring command = L"\"" + exe.wstring() + L"\"" + args;
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION child{};
  if (!CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, FALSE,
                      DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP, nullptr,
                      exe.parent_path().c_str(), &startup, &child)) return false;
  CloseHandle(child.hProcess);
  CloseHandle(child.hThread);
  return true;
}

bool Restart(const Profile& p, const fs::path& app) {
  return Launch(app / L"prism_client.exe", p.ChildArgs());
}

void WaitForParent(DWORD pid) {
  Require(pid && pid != GetCurrentProcessId());
  Handle parent(OpenProcess(SYNCHRONIZE, FALSE, pid));
  if (!parent) {
    Require(GetLastError() == ERROR_INVALID_PARAMETER);
    return;
  }
  Require(WaitForSingleObject(parent.get(), 15000) == WAIT_OBJECT_0);
}

void Remove(const fs::path& path) {
  CheckPath(path);
  fs::remove(path);
}

struct TemporaryTree {
  fs::path root;
  explicit TemporaryTree(const fs::path& dir) : root(dir) {
    CheckPath(root);
    Require(CreateDirectoryW(root.c_str(), nullptr) != 0);
  }
  ~TemporaryTree() {
    std::error_code ec;
    fs::remove_all(root, ec);
  }
};

struct Archive {
  mz_zip_archive zip{};
  ~Archive() { if (zip.m_pState) mz_zip_reader_end(&zip); }
};

size_t WriteChunk(void* handle, mz_uint64, const void* data, size_t size) {
  DWORD count = 0;
  if (size > MAXDWORD || !WriteFile(handle, data, static_cast<DWORD>(size), &count, nullptr)) return 0;
  return count;
}

fs::path Package(const Profile& p, const JsonObject& job, bool delta, Handle& pin) {
  const fs::path path(std::wstring(job.GetNamedString(L"package")));
  CheckPath(path);
  const auto filename = delta
      ? L"Prism-Windows-x64-delta-from-" + std::to_wstring(kBuild) + L".zip"
      : std::wstring(L"Prism-Setup-x64.exe");
  Require(path == Updates(p) / L"staging" / filename);
  // Hold a deny-write/delete handle from digest verification until the ZIP
  // reader closes or CreateProcess has mapped the installer.
  pin.reset(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                        FILE_FLAG_OPEN_REPARSE_POINT, nullptr));
  Require(static_cast<bool>(pin));
  const std::wstring hash(job.GetNamedString(L"sha256"));
  Require(Digest(hash) && Sha256().File(path, Number(job, L"size")) == hash);
  return path;
}

// A central-directory name is never passed to the OS before matching it
// exactly to the separately supplied release manifest. No directory, link,
// device, duplicate, encrypted file or unbounded output is supported.
void Extract(const Profile& p, const JsonObject& job, const fs::path& root, const Hashes& expected) {
  Handle pin;
  const auto path = Package(p, job, true, pin);
  std::unique_ptr<FILE, decltype(&fclose)> file(_wfsopen(path.c_str(), L"rb", _SH_DENYWR), fclose);
  Archive archive;
  auto* zip = &archive.zip;
  Require(file && mz_zip_reader_init_cfile(zip, file.get(), 0, 0));
  const auto count = mz_zip_reader_get_num_files(zip);
  Require(count == expected.size() + 1 && mz_zip_validate_archive(zip, MZ_ZIP_FLAG_VALIDATE_HEADERS_ONLY));
  std::set<std::wstring> seen;
  uint64_t total = 0;
  for (mz_uint i = 0; i < count; ++i) {
    mz_zip_archive_file_stat stat{};
    Require(mz_zip_reader_file_stat(zip, i, &stat) != 0);
    const auto mode = (stat.m_external_attr >> 16) & 0170000;
    Require(!stat.m_is_directory && !stat.m_is_encrypted && stat.m_is_supported &&
            !(stat.m_external_attr & FILE_ATTRIBUTE_REPARSE_POINT) &&
            (!mode || mode == 0100000) && stat.m_uncomp_size <= kMaxPackage &&
            stat.m_uncomp_size + total <= kMaxPackage);
    total += stat.m_uncomp_size;
    const auto name = Wide(stat.m_filename);
    Require(!name.empty() && seen.insert(name).second &&
            mz_zip_reader_get_filename(zip, i, nullptr, 0) == strlen(stat.m_filename) + 1);
    if (name == L"delta-manifest.json") {
      Require(stat.m_uncomp_size && stat.m_uncomp_size <= kMaxJson);
      std::string metadata(static_cast<size_t>(stat.m_uncomp_size), '\0');
      Require(mz_zip_reader_extract_to_mem(zip, i, metadata.data(), metadata.size(), 0) != 0);
      const auto manifest = JsonObject::Parse(Wide(metadata));
      Require(Number(manifest, L"schema") == 1 && Number(manifest, L"fromBuild") == kBuild &&
              Number(manifest, L"toBuild") == Number(job, L"toBuild") &&
              ParseHashes(manifest.GetNamedObject(L"targetFiles")) == expected);
      continue;
    }
    const auto target = expected.find(name);
    Require(target != expected.end());
    const auto out = root / fs::path(name).make_preferred();
    MakeDir(out.parent_path());
    Handle dest(CreateFileW(out.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                            FILE_ATTRIBUTE_NORMAL, nullptr));
    Require(dest && mz_zip_reader_extract_to_callback(zip, i, WriteChunk, dest.get(), 0) &&
            FlushFileBuffers(dest.get()));
    dest.reset();
    Require(Sha256().File(out) == target->second);
  }
  Require(seen.count(L"delta-manifest.json") == 1);
}

JsonObject Marker(const fs::path& app, int from, int to) {
  JsonObject result;
  Put(result, L"appDir", app.wstring());
  Put(result, L"fromBuild", from);
  Put(result, L"toBuild", to);
  return result;
}

void ValidateMarker(const JsonObject& marker, const fs::path& app, int from, int to) {
  Require(marker.GetNamedString(L"appDir") == app.wstring() && from < to &&
          Number(marker, L"fromBuild") == from && Number(marker, L"toBuild") == to);
}

JsonObject Active(const fs::path& app) {
  const auto active = ReadJson(app / L".rollback" / L"active.json");
  const int from = Number(active, L"fromBuild");
  ValidateMarker(active, app, from, kBuild);
  const auto snapshot = ReadJson(Backup(app, from) / L"rollback.json");
  ValidateMarker(snapshot, app, from, kBuild);
  return active;
}

void CopyVerified(const fs::path& source, const fs::path& destination, const std::wstring& hash) {
  CheckPath(source);
  MakeDir(destination.parent_path());
  Require(CopyFileW(source.c_str(), destination.c_str(), TRUE) != 0);
  Require(Sha256().File(destination) == hash);
}

void Replace(const fs::path& source, const fs::path& dest) {
  CheckPath(source);
  CheckPath(dest);
  MakeDir(dest.parent_path());
  Require(MoveFileExW(source.c_str(), dest.c_str(),
                      MOVEFILE_WRITE_THROUGH | MOVEFILE_REPLACE_EXISTING) != 0);
}

std::wstring UniqueName(const wchar_t* prefix) {
  return std::wstring(prefix) + std::to_wstring(GetCurrentProcessId()) + L"-" +
         std::to_wstring(GetTickCount64());
}

// Never consume the only backup. A second recovery after power loss can
// safely repeat over any mix of restored and newly installed targets.
void Restore(const Profile& p, const fs::path& app, int from, int to, bool automatic) {
  const auto backup = Backup(app, from);
  const auto record = ReadJson(backup / L"rollback.json");
  ValidateMarker(record, app, from, to);
  const auto originals = ParseHashes(record.GetNamedObject(L"originals"), true);
  const auto targets = ParseHashes(record.GetNamedObject(L"targetFiles"));
  Require(originals.size() == targets.size());
  TemporaryTree temp(backup / UniqueName(L"restore-"));
  for (const auto& [name, hash] : originals) {
    const auto rel = fs::path(name).make_preferred();
    Require(targets.count(name) != 0);
    CheckPath(app / rel);
    if (!hash.empty()) {
      CopyVerified(backup / rel, temp.root / rel, hash);
    } else if (fs::exists(app / rel)) {
      Require(Sha256().File(app / rel) == targets.at(name));
    }
  }
  auto pending = Marker(app, from, to);
  Put(pending, L"attempts", 2);
  pending.SetNamedValue(L"restoring", JsonValue::CreateBooleanValue(true));
  WriteJson(Pending(p), pending);
  for (const auto& [name, hash] : originals) {
    const auto rel = fs::path(name).make_preferred();
    const auto current = app / rel;
    if (hash.empty()) {
      Remove(current);
    } else if (!fs::exists(current) || Sha256().File(current) != hash) {
      Replace(temp.root / rel, current);
    }
  }
  if (automatic) {
    Put(pending, L"at", NowMs());
    WriteJson(Updates(p) / L"last_rollback.json", pending);
    WriteJson(Updates(p) / L"delta_failed.json", pending);
  }
  Remove(app / L".rollback" / L"active.json");
  Remove(Pending(p));
}

void Apply(const Profile& p, const fs::path& app, const JsonObject& job) {
  const int from = Number(job, L"fromBuild"), to = Number(job, L"toBuild");
  Require(from == kBuild && to > from && !fs::exists(Pending(p)));
  const auto expected = ParseHashes(job.GetNamedObject(L"expectedTargetHashes"));
  TemporaryTree extracted(Updates(p) / UniqueName(L"unpack-"));
  Extract(p, job, extracted.root, expected);

  // No application files or rollback state are changed until every entry,
  // including the embedded manifest, has passed verification.
  const auto backup = Backup(app, from);
  MakeDir(backup.parent_path());
  CheckPath(backup);
  if (fs::exists(backup)) {
    const auto previous = ReadJson(backup / L"rollback.json");
    Require(Number(previous, L"fromBuild") == from &&
            previous.GetNamedString(L"appDir") == app.wstring());
    fs::remove_all(backup);
  }
  MakeDir(backup);
  auto record = Marker(app, from, to);
  JsonObject originals;
  try {
    TemporaryTree incoming(backup / UniqueName(L"incoming-"));
    for (const auto& [name, hash] : expected) {
      const auto rel = fs::path(name).make_preferred();
      const auto current = app / rel;
      CheckPath(current);
      CopyVerified(extracted.root / rel, incoming.root / rel, hash);
      std::wstring old;
      if (fs::exists(current)) {
        old = Sha256().File(current);
        CopyVerified(current, backup / rel, old);
      }
      Put(originals, name.c_str(), old);
    }
    record.SetNamedValue(L"originals", originals);
    record.SetNamedValue(L"targetFiles", job.GetNamedObject(L"expectedTargetHashes"));
    WriteJson(backup / L"rollback.json", record);
    auto pending = Marker(app, from, to);
    Put(pending, L"attempts", 0);
    pending.SetNamedValue(L"installing", JsonValue::CreateBooleanValue(true));
    WriteJson(Pending(p), pending);
    for (const auto& [name, hash] : expected) {
      const auto rel = fs::path(name).make_preferred();
      Replace(incoming.root / rel, app / rel);
      Require(Sha256().File(app / rel) == hash);
    }
    WriteJson(backup.parent_path() / L"active.json", Marker(app, from, to));
    pending.Remove(L"installing");
    WriteJson(Pending(p), pending);
    Remove(Updates(p) / L"last_rollback.json");
    Remove(Updates(p) / L"delta_failed.json");
    Require(Restart(p, app));
  } catch (...) {
    if (fs::exists(Pending(p))) Restore(p, app, from, to, false);
    std::error_code ec;
    fs::remove_all(backup, ec);
    throw;
  }
}

void PrepareJob(const Profile& p, const JsonObject& job, const std::wstring& action) {
  MakeDir(Updates(p));
  Put(job, L"appDir", Executable().parent_path().wstring());
  Put(job, L"parentPid", GetCurrentProcessId());
  Put(job, L"action", action);
  WriteJson(JobPath(p), job);
}

void Prune(const Profile& p, const fs::path& app) {
  const auto updates = Updates(p);
  const auto staging = updates / L"staging";
  if (fs::exists(staging)) {
    CheckPath(staging);
    for (const auto& item : fs::directory_iterator(staging)) {
      const auto file = item.path();
      if (file.filename().wstring().find(L"Prism-") != 0 || !item.is_regular_file()) continue;
      if (file.extension() == L".part" &&
          fs::file_time_type::clock::now() - item.last_write_time() < std::chrono::hours(168)) continue;
      Remove(file);
    }
  }
  for (const auto& item : fs::directory_iterator(updates)) {
    const auto name = item.path().filename().wstring();
    if (name.find(L"worker-") != 0 && name.find(L"unpack-") != 0) continue;
    CheckPath(item.path());
    std::error_code ec;
    fs::remove_all(item.path(), ec);
  }
  if (!fs::exists(app / L".rollback" / L"active.json")) return;
  const auto keep = Backup(app, Number(Active(app), L"fromBuild"));
  for (const auto& item : fs::directory_iterator(app / L".rollback")) {
    const auto dir = item.path();
    if (dir == keep || !item.is_directory() || !fs::exists(dir / L"rollback.json")) continue;
    const auto old = ReadJson(dir / L"rollback.json");
    if (dir == Backup(app, Number(old, L"fromBuild")) && old.GetNamedString(L"appDir") == app.wstring()) {
      fs::remove_all(dir);
    }
  }
}
}  // namespace

UpdateInfo UpdateCapabilities(const Profile& p) {
  UpdateInfo info;
  info.app_dir = Executable().parent_path();
  CheckApp(p, info.app_dir);
  MakeDir(Updates(p));
  Handle test(CreateFileW((info.app_dir / UniqueName(L".prism-probe-")).c_str(), GENERIC_WRITE,
                          0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE,
                          nullptr));
  info.writable = static_cast<bool>(test);
  try {
    info.rollback_build = Number(Active(info.app_dir), L"fromBuild");
  } catch (...) { /* No complete backup for this build. */ }
  const auto rollback = Updates(p) / L"last_rollback.json";
  const auto failed = Updates(p) / L"delta_failed.json";
  if (fs::exists(rollback)) {
    const auto marker = ReadJson(rollback);
    if (marker.GetNamedString(L"appDir") == info.app_dir.wstring() &&
        Number(marker, L"fromBuild") == kBuild) info.last_rollback = "automatic";
  }
  if (fs::exists(failed)) {
    const auto marker = ReadJson(failed);
    if (marker.GetNamedString(L"appDir") == info.app_dir.wstring() &&
        Number(marker, L"fromBuild") == kBuild) info.failed_delta_build = Number(marker, L"toBuild");
  }
  return info;
}

bool ConfirmHealthy(const Profile& p) {
  const auto app = Executable().parent_path();
  MakeDir(Updates(p));
  if (fs::exists(Pending(p))) {
    const auto pending = ReadJson(Pending(p));
    ValidateMarker(pending, app, Number(pending, L"fromBuild"), kBuild);
    Require(!pending.GetNamedBoolean(L"installing", false) &&
            !pending.GetNamedBoolean(L"restoring", false));
    Remove(Pending(p));
  }
  Prune(p, app);
  return true;
}

bool PrepareUpdate(const Profile& p, const UpdateRequest& request) {
  const auto app = Executable().parent_path();
  CheckApp(p, app);
  Require(!fs::exists(Pending(p)));
  if (request.action == "update.rollback") {
    PrepareJob(p, Active(app), L"rollback");
    return true;
  }
  const bool delta = request.action == "update.applyDelta";
  Require((delta || request.action == "update.launchInstaller") && request.to_build > kBuild &&
          request.to_build <= INT_MAX && request.size > 0 && request.size <= kMaxPackage);
  auto job = Marker(app, kBuild, static_cast<int>(request.to_build));
  Put(job, L"package", request.package.wstring());
  Put(job, L"size", request.size);
  Put(job, L"sha256", request.sha256);
  Handle pin;
  Package(p, job, delta, pin);
  if (delta) {
    Require(request.from_build == kBuild);
    const auto hashes = JsonObject::Parse(request.hashes_json);
    ParseHashes(hashes);
    job.SetNamedValue(L"expectedTargetHashes", hashes);
  }
  PrepareJob(p, job, delta ? L"delta" : L"installer");
  return true;
}

// Windows locks the loaded image and CRT. Run an identical detached copy
// from a fresh private directory, with no Flutter, SQLCipher or user data.
bool LaunchUpdate(const Profile& p) {
  try {
    const auto app = Executable().parent_path();
    const auto helper = Updates(p) / UniqueName(L"worker-");
    CheckPath(helper);
    Require(CreateDirectoryW(helper.c_str(), nullptr) != 0);
    for (const auto name : {L"prism_client.exe", L"msvcp140.dll", L"vcruntime140.dll",
                            L"vcruntime140_1.dll"}) {
      if (fs::exists(app / name)) CopyVerified(app / name, helper / name, Sha256().File(app / name));
    }
    return Launch(helper / L"prism_client.exe",
                  L" --apply-update \"" + JobPath(p).wstring() + L"\"" + p.ChildArgs());
  } catch (...) {
    return false;
  }
}

int RunUpdate(const Profile& p) {
  Require(p.update_job == JobPath(p));
  const auto job = ReadJson(p.update_job);
  const fs::path app(std::wstring(job.GetNamedString(L"appDir")));
  CheckApp(p, app);
  const auto self = Executable();
  const auto dir = self.parent_path();
  Require(dir == app || (dir.parent_path() == Updates(p) &&
          dir.filename().wstring().find(L"worker-") == 0 &&
          Sha256().File(self) == Sha256().File(app / L"prism_client.exe")));
  const auto action = job.GetNamedString(L"action");
  const auto from = Number(job, L"fromBuild"), to = Number(job, L"toBuild");
  ValidateMarker(job, app, from, to);
  WaitForParent(static_cast<DWORD>(Number(job, L"parentPid")));
  Handle lock(CreateMutexW(nullptr, TRUE, p.Name(L"update").c_str()));
  Require(lock && GetLastError() != ERROR_ALREADY_EXISTS);
  Remove(p.update_job);
  try {
    if (action == L"delta") {
      Apply(p, app, job);
    } else if (action == L"installer") {
      Handle pin;
      Require(from == kBuild && Launch(Package(p, job, false, pin),
              L" /VERYSILENT /SUPPRESSMSGBOXES /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS /NORESTART /PRISMUPDATE=1"));
    } else if (action == L"automatic" || action == L"rollback") {
      if (action == L"automatic") {
        ValidateMarker(ReadJson(Pending(p)), app, from, to);
      } else {
        ValidateMarker(Active(app), app, from, to);
      }
      Restore(p, app, from, to, action == L"automatic");
      Require(Restart(p, app));
    } else {
      return EXIT_FAILURE;
    }
    return EXIT_SUCCESS;
  } catch (...) {
    if (action == L"delta") {
      try {
        WriteJson(Updates(p) / L"delta_failed.json", Marker(app, from, to));
        Remove(Updates(p) / L"staging" /
               (L"Prism-Windows-x64-delta-from-" + std::to_wstring(kBuild) + L".zip"));
      } catch (...) { /* Still try to reopen the last good client. */ }
    }
    if (!fs::exists(Pending(p))) Restart(p, app);
    return EXIT_FAILURE;
  }
}

std::optional<int> CheckUpdateBoot(const Profile& p) {
  if (!fs::exists(Pending(p))) return {};
  auto pending = ReadJson(Pending(p));
  const auto app = Executable().parent_path();
  if (pending.GetNamedString(L"appDir") != app.wstring()) return {};
  const auto from = Number(pending, L"fromBuild"), to = Number(pending, L"toBuild");
  ValidateMarker(pending, app, from, to);
  const auto previous = Number(pending, L"attempts", 0);
  const auto attempts = previous >= 1 ? 2 : 1;
  Put(pending, L"attempts", attempts);
  WriteJson(Pending(p), pending);
  if (attempts < 2 && !pending.GetNamedBoolean(L"installing", false)) return {};
  PrepareJob(p, Marker(app, from, to), L"automatic");
  return LaunchUpdate(p) ? EXIT_SUCCESS : EXIT_FAILURE;
}
}  // namespace prism
