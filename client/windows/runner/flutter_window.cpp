#include "flutter_window.h"
#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project, const prism::Profile& profile)
    : project_(project), profile_(profile), frame_(profile) {}
FlutterWindow::~FlutterWindow() { OnDestroy(); }

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  frame_.Restore(GetHandle());
  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(frame.right, frame.bottom, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) return false;
  HWND content = flutter_controller_->view()->GetNativeWindow();
  auto engine = flutter_controller_->engine();
  bridge_ = std::make_unique<prism::NativeBridge>(profile_, frame_, GetHandle(), content, engine->messenger());
  RegisterPlugins(engine);
  SetChildContent(content);
  frame_.AttachChild(content);
  engine->SetNextFrameCallback([this] {
    if (GetHandle() && !IsZoomed(GetHandle())) Show();
  });
  flutter_controller_->ForceRedraw();
  return true;
}
void FlutterWindow::OnDestroy() {
  bridge_.reset();
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}
void FlutterWindow::Activate(bool capture, bool voice) {
  if (bridge_) bridge_->Activate(capture, voice);
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT message, WPARAM w, LPARAM l) noexcept {
  if (auto hit = frame_.Message(hwnd, message, w, l)) return *hit;
  if (bridge_) {
    if (auto reply = bridge_->Message(message, w, l)) return *reply;
  }
  if (flutter_controller_) {
    if (auto result = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, w, l)) return *result;
    if (message == WM_FONTCHANGE) flutter_controller_->engine()->ReloadSystemFonts();
  }
  return Win32Window::MessageHandler(hwnd, message, w, l);
}
