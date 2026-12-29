#pragma once
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include "prism/native_bridge.h"
#include "win32_window.h"

class FlutterWindow : public Win32Window {
 public:
  FlutterWindow(const flutter::DartProject& project, const prism::Profile& profile);
  ~FlutterWindow() override;
  void Activate(bool capture, bool voice = false);

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM w, LPARAM l) noexcept override;

 private:
  flutter::DartProject project_;
  const prism::Profile& profile_;
  prism::FramelessWindow frame_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<prism::NativeBridge> bridge_;
};
