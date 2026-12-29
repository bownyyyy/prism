#include "qa_ime.h"
#include <msctf.h>
#include <imm.h>
#include <wrl/client.h>

namespace prism {
namespace {
void Count(HWND child, const wchar_t* key) {
  const auto old = reinterpret_cast<ULONG_PTR>(GetPropW(child, key));
  SetPropW(child, key, reinterpret_cast<HANDLE>(old + 1));
}
}
void SelectQaIme(HWND child, int type) {
  if (type != 1 && type != 2) return;
  SetActiveWindow(GetParent(child));
  SetFocus(child);
  Microsoft::WRL::ComPtr<ITfInputProcessorProfileMgr> manager;
  if (FAILED(CoCreateInstance(CLSID_TF_InputProcessorProfiles, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(manager.GetAddressOf())))) return;
  CLSID cls{};
  GUID profile{};
  if (FAILED(CLSIDFromString(type == 1 ? L"{81D4E9C9-1D3B-41BC-9E6C-4B40BF79E35E}"
                                      : L"{86598FB9-66A2-463E-B9C2-AEB906D477AD}", &cls)) ||
      FAILED(CLSIDFromString(type == 1 ? L"{FA550B04-5AD7-411F-A5AC-CA038EC515D7}"
                                      : L"{607FDF85-FCC8-4DBD-A365-41296F980C9C}", &profile))) return;
  // Restrict activation to this short-lived QA process. Do not enable,
  // disable or register any profile.
  auto status = manager->ActivateProfile(TF_PROFILETYPE_INPUTPROCESSOR, 0x0804, cls, profile, nullptr,
      TF_IPPMF_FORPROCESS | TF_IPPMF_DONTCARECURRENTINPUTLANGUAGE);
  if (FAILED(status)) return;
  TF_INPUTPROCESSORPROFILE current{};
  if (SUCCEEDED(manager->GetActiveProfile(GUID_TFCAT_TIP_KEYBOARD, &current)) &&
      IsEqualGUID(current.guidProfile, profile)) {
    SetPropW(child, L"Prism.Ime.Active", reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(type)));
  }
  if (HIMC context = ImmGetContext(child)) {
    ImmSetOpenStatus(context, TRUE);
    DWORD conversion = 0, sentence = 0;
    if (ImmGetConversionStatus(context, &conversion, &sentence))
      ImmSetConversionStatus(context, conversion | IME_CMODE_NATIVE, sentence);
    ImmReleaseContext(child, context);
  }
}
void ObserveQaIme(HWND child, UINT message, LPARAM data) {
  if (message == WM_IME_STARTCOMPOSITION) Count(child, L"Prism.Ime.Start");
  if (message == WM_IME_ENDCOMPOSITION) Count(child, L"Prism.Ime.End");
  if (message == WM_IME_COMPOSITION && (data & GCS_COMPSTR)) {
    Count(child, L"Prism.Ime.Compose");
    if (HIMC context = ImmGetContext(child)) {
      CANDIDATEFORM position{};
      if (ImmGetCandidateWindow(context, 0, &position)) {
        SetPropW(child, L"Prism.Ime.Position", reinterpret_cast<HANDLE>(
            static_cast<ULONG_PTR>(MAKELONG(position.ptCurrentPos.x, position.ptCurrentPos.y))));
      }
      ImmReleaseContext(child, context);
    }
  }
  if (message == WM_IME_COMPOSITION && (data & GCS_RESULTSTR)) Count(child, L"Prism.Ime.Commit");
}
}  // namespace prism
