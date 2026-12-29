#pragma once
#include "native_support.h"

namespace prism {
struct UpdateInfo {
  fs::path app_dir;
  bool writable = false;
  int rollback_build = 0;
  int failed_delta_build = 0;
  std::string last_rollback;
};

struct UpdateRequest {
  std::string action;
  fs::path package;
  std::wstring sha256;
  int64_t size = 0;
  int64_t from_build = 0;
  int64_t to_build = 0;
  std::wstring hashes_json;
};

UpdateInfo UpdateCapabilities(const Profile& profile);
bool ConfirmHealthy(const Profile& profile);
// Validate on the serial worker. Only launch after Flutter acknowledges the
// standard draft flush and DB close, never on the initial method call.
bool PrepareUpdate(const Profile& profile, const UpdateRequest& request);
bool LaunchUpdate(const Profile& profile);
int RunUpdate(const Profile& profile);
std::optional<int> CheckUpdateBoot(const Profile& profile);
}  // namespace prism
