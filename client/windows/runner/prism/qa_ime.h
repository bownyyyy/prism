#pragma once
#include "native_support.h"
namespace prism {
// Explicit, isolated Release acceptance only. Does not install a keyboard,
// modify the system default or obtain candidate/composition text.
void SelectQaIme(HWND child, int type);
void ObserveQaIme(HWND child, UINT message, LPARAM data);
}  // namespace prism
