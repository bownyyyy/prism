#pragma once
#include "corner_widget.h"
#include "frameless_window.h"
#include "privacy_dwm.h"
#include "tray.h"
#include "audio_capture.h"
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <atomic>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>

namespace prism {
class NativeBridge {
 public:
  NativeBridge(const Profile& profile, FramelessWindow& frame, HWND hwnd, HWND content,
               flutter::BinaryMessenger* messenger);
  ~NativeBridge();
  std::optional<LRESULT> Message(UINT message, WPARAM w, LPARAM l);
  void Activate(bool capture, bool voice = false);

 private:
  using Value = flutter::EncodableValue;
  using Reply = std::unique_ptr<flutter::MethodResult<Value>>;
  struct Job {
    std::string method;
    Value args;
    Reply result;
    std::optional<Value> answer;
  };
  void Emit(const std::string& event);
  void Call(const flutter::MethodCall<Value>& call, Reply result);
  void Worker();
  void Drain();
  std::optional<Value> Execute(Job& job);
  const Profile& profile_;
  FramelessWindow& frame_;
  HWND hwnd_;
  PrivacyDwm privacy_;
  Tray tray_;
  AudioCapture audio_;
  CornerProcess corner_;
  flutter::MethodChannel<Value> methods_;
  flutter::EventChannel<Value> events_;
  std::unique_ptr<flutter::EventSink<Value>> sink_;
  Reply update_reply_;
  std::string pending_intent_;
  bool exit_requested_ = false, exit_acknowledged_ = false;
  std::mutex mutex_;
  std::condition_variable wake_;
  std::deque<Job> jobs_, done_;
  std::atomic<bool> locked_{false};
  bool running_ = true;
  std::thread worker_;
};
}  // namespace prism
