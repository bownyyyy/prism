#pragma once
#include <windows.h>
#include <mmsystem.h>
#include <array>
#include <cstdint>
#include <flutter/event_channel.h>
#include <flutter/standard_method_codec.h>

namespace prism {
// CALLBACK_WINDOW delivers buffer ownership to the platform thread. All
// WinMM operations and Flutter messages therefore share one lifetime.
class AudioCapture {
 public:
  AudioCapture(HWND window, flutter::BinaryMessenger* messenger);
  ~AudioCapture();
  AudioCapture(const AudioCapture&) = delete;
  AudioCapture& operator=(const AudioCapture&) = delete;
  const char* Start();
  void Stop(const char* error = nullptr);
  bool Message(UINT message, WPARAM w, LPARAM l);

 private:
  using Value = flutter::EncodableValue;
  struct Buffer {
    WAVEHDR header{};
    std::array<int16_t, 640> samples{};
  };
  HWND window_;
  HWAVEIN device_ = nullptr;
  ULONGLONG last_frame_ = 0;
  std::array<Buffer, 8> buffers_{};
  flutter::EventChannel<Value> events_;
  std::unique_ptr<flutter::EventSink<Value>> sink_;
};
}  // namespace prism
