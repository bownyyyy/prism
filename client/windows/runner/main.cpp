#include <windows.h>
#include <roapi.h>
#include "flutter_window.h"
#include "prism/corner_widget.h"
#include "prism/single_instance.h"
#include "prism/task_reminders.h"
#include "prism/updater.h"
#include "utils.h"

namespace {
int RunClient(const prism::Profile& profile, const prism::SingleInstance& instance) {
  if (!AttachConsole(ATTACH_PARENT_PROCESS) && IsDebuggerPresent()) CreateAndAttachConsole();
  // Dart AOT resolves the short native asset name. Pin the packaged SQLCipher
  // by absolute path so its exports never depend on the caller's working dir.
  const auto cipher_path = prism::Executable().parent_path() / L"sqlcipher.dll";
  std::unique_ptr<std::remove_pointer_t<HMODULE>, decltype(&FreeLibrary)> cipher(
      LoadLibraryExW(cipher_path.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                                                   LOAD_LIBRARY_SEARCH_SYSTEM32), FreeLibrary);
  if (!cipher || !GetProcAddress(cipher.get(), "sqlite3_key")) return EXIT_FAILURE;
  const auto fonts = prism::Executable().parent_path() / L"data/flutter_assets/assets/fonts/Gelasio-Italic.ttf";
  struct PrivateFont {
    const std::filesystem::path& path;
    bool loaded;
    ~PrivateFont() { if (loaded) RemoveFontResourceExW(path.c_str(), FR_PRIVATE, nullptr); }
  } mark{fonts, AddFontResourceExW(fonts.c_str(), FR_PRIVATE, nullptr) > 0};
  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(GetCommandLineArguments());
  FlutterWindow window(project, profile);
  if (!window.Create(L"Prism 2.0", Win32Window::Point(10, 10), Win32Window::Size(1220, 800)))
    return EXIT_FAILURE;
  window.SetQuitOnClose(true);
  bool running = true;
  while (running) {
    DWORD event = instance.Wait();
    if (event == WAIT_FAILED) return EXIT_FAILURE;
    if (event <= WAIT_OBJECT_0 + 2)
      window.Activate(event != WAIT_OBJECT_0, event == WAIT_OBJECT_0 + 2);
    MSG msg{};
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      if (msg.message == WM_QUIT) { running = false; break; }
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
  }
  window.Destroy();
  return EXIT_SUCCESS;
}
int Run() {
  auto profile = prism::Profile::Parse();
  if (!profile) return 2;
  if (profile->dpi96) SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_UNAWARE);
  // All engine and plugin imports are delay-loaded. No headless branch
  // constructs DartProject, loads flutter_windows.dll or opens the SQLCipher DB.
  if (!profile->update_job.empty()) return prism::RunUpdate(*profile);
  if (!profile->alarm.empty()) return prism::TaskReminders(*profile).Deliver();
  if (profile->corner) return prism::RunCorner(*profile);
  prism::SingleInstance instance(*profile);
  auto status = instance.Start();
  if (status == prism::SingleInstance::Result::notified) return EXIT_SUCCESS;
  if (status != prism::SingleInstance::Result::primary) return EXIT_FAILURE;
  std::error_code error;
  std::filesystem::create_directories(profile->root, error);
  if (error) return EXIT_FAILURE;
  if (auto result = prism::CheckUpdateBoot(*profile)) return *result;
  return RunClient(*profile, instance);
}
}
int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  HRESULT initialized = RoInitialize(RO_INIT_SINGLETHREADED);
  if (FAILED(initialized)) return 1;
  int result = 1;
  try { result = Run(); } catch (...) { /* Never log arguments or credentials. */ }
  RoUninitialize();
  return result;
}
