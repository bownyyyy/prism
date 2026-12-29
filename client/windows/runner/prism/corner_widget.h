#pragma once
#include "native_support.h"
namespace prism {
// This process consumes only the public document and its own geometry file.
bool PublishSnapshot(const Profile& profile, const std::string& public_json);
int RunCorner(const Profile& profile);
class CornerProcess {
 public:
  explicit CornerProcess(const Profile& profile) : profile_(profile) {}
  bool Show(bool visible);
  bool Visible() const;
  void Session(bool locked);
  void Invalidate();
 private:
  const Profile& profile_;
};
}  // namespace prism
