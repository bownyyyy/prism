#include "dpapi_vault.h"
#include <windows.h>
#include <wincrypt.h>

namespace prism {
void Scrub(Bytes& bytes) {
  if (!bytes.empty()) SecureZeroMemory(bytes.data(), bytes.size());
}
bool Dpapi(bool open, const Bytes& input, const Bytes& entropy, Bytes* result) {
  if (input.empty() || input.size() > MAXDWORD || entropy.empty() || entropy.size() > MAXDWORD)
    return false;
  DATA_BLOB source{static_cast<DWORD>(input.size()), const_cast<BYTE*>(input.data())};
  DATA_BLOB salt{static_cast<DWORD>(entropy.size()), const_cast<BYTE*>(entropy.data())};
  DATA_BLOB output{};
  const BOOL ok = open
      ? CryptUnprotectData(&source, nullptr, &salt, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output)
      : CryptProtectData(&source, nullptr, &salt, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &output);
  struct Clean {
    DATA_BLOB& blob;
    ~Clean() {
      if (blob.pbData) {
        SecureZeroMemory(blob.pbData, blob.cbData);
        LocalFree(blob.pbData);
      }
    }
  } cleanup{output};
  if (!ok || !output.pbData || !output.cbData) return false;
  result->assign(output.pbData, output.pbData + output.cbData);
  return true;
}
}  // namespace prism
