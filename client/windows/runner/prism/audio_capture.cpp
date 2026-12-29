#include "audio_capture.h"
#include <flutter/event_stream_handler_functions.h>
#include <cmath>

namespace prism {
namespace {
constexpr DWORD kBytes = 1280;
constexpr UINT_PTR kMicWatch = 0x50a6;
using V = flutter::EncodableValue;
using StreamError = std::unique_ptr<flutter::StreamHandlerError<V>>;
}  // namespace

AudioCapture::AudioCapture(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window), events_(messenger, "app.prism.next/windows/audio",
                              &flutter::StandardMethodCodec::GetInstance()) {
  events_.SetStreamHandler(std::make_unique<flutter::StreamHandlerFunctions<V>>(
      [this](const V*, std::unique_ptr<flutter::EventSink<V>>&& sink) {
        Stop();
        sink_ = std::move(sink);
        return StreamError{};
      },
      [this](const V*) {
        Stop();
        sink_.reset();
        return StreamError{};
      }));
}

AudioCapture::~AudioCapture() {
  Stop();
  events_.SetStreamHandler(nullptr);
}

const char* AudioCapture::Start() {
  if (!sink_) return "cancelled";
  if (device_) return "device_busy";
  if (!waveInGetNumDevs()) return "no_device";
  WAVEFORMATEX format{WAVE_FORMAT_PCM, 1, 16000, 32000, 2, 16, 0};
  HWAVEIN opened = nullptr;
  const auto status = waveInOpen(&opened, WAVE_MAPPER, &format,
                                 reinterpret_cast<DWORD_PTR>(window_), 0, CALLBACK_WINDOW);
  if (status != MMSYSERR_NOERROR) {
    if (status == MMSYSERR_ALLOCATED) return "device_busy";
    if (status == MMSYSERR_NOTENABLED) return "permission_denied";
    return "no_device";
  }
  device_ = opened;
  for (auto& buffer : buffers_) {
    auto& h = buffer.header;
    h = {};
    h.lpData = reinterpret_cast<LPSTR>(buffer.samples.data());
    h.dwBufferLength = kBytes;
    if (waveInPrepareHeader(device_, &h, sizeof(h)) != MMSYSERR_NOERROR ||
        waveInAddBuffer(device_, &h, sizeof(h)) != MMSYSERR_NOERROR) {
      Stop();
      return "device_busy";
    }
  }
  if (waveInStart(device_) != MMSYSERR_NOERROR) {
    Stop();
    return "device_busy";
  }
  last_frame_ = GetTickCount64();
  SetTimer(window_, kMicWatch, 500, nullptr);
  return nullptr;
}

void AudioCapture::Stop(const char* error) {
  if (!device_) return;
  const auto closing = device_;
  device_ = nullptr;
  KillTimer(window_, kMicWatch);
  // Reset returns all buffers, including a partial last one. Queued window
  // messages are harmless: never dereference a pointer from a stale message.
  waveInReset(closing);
  for (auto& buffer : buffers_) {
    auto& h = buffer.header;
    if (h.dwFlags & WHDR_PREPARED) waveInUnprepareHeader(closing, &h, sizeof(h));
    SecureZeroMemory(buffer.samples.data(), kBytes);
  }
  waveInClose(closing);
  if (error && sink_) sink_->Error(error);
}

bool AudioCapture::Message(UINT message, WPARAM w, LPARAM l) {
  if (message == WM_TIMER && w == kMicWatch) {
    if (device_ && GetTickCount64() - last_frame_ >= 1500) Stop("no_device");
    return true;
  }
  if (message != MM_WIM_DATA && message != MM_WIM_CLOSE && message != MM_WIM_OPEN) return false;
  if (!device_ || reinterpret_cast<HWAVEIN>(w) != device_ || message != MM_WIM_DATA) return true;
  for (auto& buffer : buffers_) {
    auto& h = buffer.header;
    if (l != reinterpret_cast<LPARAM>(&h) || !(h.dwFlags & WHDR_DONE) ||
        (h.dwFlags & WHDR_INQUEUE)) continue;
    if (h.dwBytesRecorded != kBytes) {
      Stop("no_device");
      break;
    }
    double sum = 0;
    for (const double sample : buffer.samples) sum += sample * sample;
    const double db = sum == 0 ? -120.0 :
        10.0 * std::log10(sum / (640.0 * 32768.0 * 32768.0));
    const auto p = reinterpret_cast<const uint8_t*>(buffer.samples.data());
    flutter::EncodableMap frame;
    frame.emplace(V("pcm"), V(std::vector<uint8_t>(p, p + kBytes)));
    frame.emplace(V("decibels"), V(db));
    sink_->Success(V(std::move(frame)));
    h.dwBytesRecorded = 0;
    if (waveInAddBuffer(device_, &h, sizeof(h)) != MMSYSERR_NOERROR) Stop("no_device");
    else last_frame_ = GetTickCount64();
    break;
  }
  return true;
}
}  // namespace prism
