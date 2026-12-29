// Compile against the production capture and Flutter codec. Each synthetic
// WinMM device owns a real kernel event, so missed closes are observable.
// This executable never opens a physical microphone or writes sample bytes.
#include "../../windows/runner/prism/audio_capture.h"
#include <flutter/method_result_functions.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

namespace driver {
void Check(bool value) {
  if (!value) {
    std::fputs("Capture lifetime check failed.\n", stderr);
    std::exit(1);
  }
}

enum class Failure { none, missing, busy, prepare, enqueue, start, disconnect };
Failure failure;
HWAVEIN opened;
std::vector<WAVEHDR*> prepared;
int opens, resets, closes, packets, errors;

UINT Count() { return failure == Failure::missing ? 0 : 1; }
MMRESULT Open(HWAVEIN* handle, UINT, WAVEFORMATEX* fmt, DWORD_PTR window,
              DWORD_PTR, DWORD mode) {
  Check(!opened && window && mode == CALLBACK_WINDOW);
  Check(fmt->wFormatTag == WAVE_FORMAT_PCM && fmt->nChannels == 1 &&
        fmt->nSamplesPerSec == 16000 && fmt->wBitsPerSample == 16 &&
        fmt->nBlockAlign == 2 && fmt->nAvgBytesPerSec == 32000);
  if (failure == Failure::busy) return MMSYSERR_ALLOCATED;
  *handle = opened = reinterpret_cast<HWAVEIN>(CreateEventW(nullptr, FALSE, FALSE, nullptr));
  Check(opened != nullptr);
  ++opens;
  return 0;
}
MMRESULT Prepare(HWAVEIN device, WAVEHDR* h, UINT) {
  Check(device == opened && h->dwBufferLength == 1280 && !h->dwFlags);
  if (failure == Failure::prepare && prepared.size() == 4) return MMSYSERR_ERROR;
  prepared.push_back(h);
  h->dwFlags = WHDR_PREPARED;
  return 0;
}
MMRESULT Enqueue(HWAVEIN device, WAVEHDR* h, UINT) {
  Check(device == opened && (h->dwFlags & WHDR_PREPARED));
  if ((failure == Failure::enqueue && prepared.size() == 5) ||
      failure == Failure::disconnect) return MMSYSERR_ERROR;
  h->dwFlags = WHDR_PREPARED | WHDR_INQUEUE;
  return 0;
}
MMRESULT Start(HWAVEIN device) {
  Check(device == opened && prepared.size() == 8);
  return failure == Failure::start ? MMSYSERR_ERROR : 0;
}
MMRESULT Reset(HWAVEIN device) {
  Check(device == opened && resets == closes);
  for (auto h : prepared) h->dwFlags = WHDR_PREPARED | WHDR_DONE;
  ++resets;
  return 0;
}
MMRESULT Unprepare(HWAVEIN device, WAVEHDR* h, UINT) {
  Check(device == opened && resets == closes + 1 &&
        (h->dwFlags & WHDR_PREPARED) && !(h->dwFlags & WHDR_INQUEUE));
  h->dwFlags = 0;
  return 0;
}
MMRESULT Close(HWAVEIN device) {
  Check(device == opened && resets == closes + 1);
  for (auto h : prepared) Check(h->dwFlags == 0);
  prepared.clear();
  Check(CloseHandle(opened) != 0);
  opened = nullptr;
  ++closes;
  return 0;
}

class Messenger final : public flutter::BinaryMessenger {
 public:
  void SetMessageHandler(const std::string& name, flutter::BinaryMessageHandler fn) override {
    Check(name == "app.prism.next/windows/audio");
    handler = std::move(fn);
  }
  void Send(const std::string& name, const uint8_t* bytes, size_t size,
            flutter::BinaryReply) const override {
    using V = flutter::EncodableValue;
    Check(name == "app.prism.next/windows/audio");
    flutter::MethodResultFunctions<V> result([](const V* payload) {
      const auto& frame = std::get<flutter::EncodableMap>(*payload);
      Check(frame.size() == 2 &&
            std::get<std::vector<uint8_t>>(frame.at(V("pcm"))).size() == 1280);
      Check(std::abs(std::get<double>(frame.at(V("decibels"))) + 6.020599913) < .000001);
      ++packets;
    }, [](const std::string& code, const std::string&, const V*) {
      Check(code == "no_device" || code == "interrupted");
      ++errors;
    }, [] { Check(false); });
    Check(flutter::StandardMethodCodec::GetInstance().DecodeAndProcessResponseEnvelope(
        bytes, size, &result));
  }
  void Call(const char* operation) {
    flutter::MethodCall<flutter::EncodableValue> call(operation, nullptr);
    auto data = flutter::StandardMethodCodec::GetInstance().EncodeMethodCall(call);
    handler(data->data(), data->size(), [](const uint8_t* bytes, size_t size) {
      Check(size > 0 && bytes[0] == 0);
    });
  }
  flutter::BinaryMessageHandler handler;
};
}  // namespace driver

// Substitute the host API only in this test translation unit.
#define waveInGetNumDevs driver::Count
#define waveInOpen driver::Open
#define waveInPrepareHeader driver::Prepare
#define waveInAddBuffer driver::Enqueue
#define waveInStart driver::Start
#define waveInReset driver::Reset
#define waveInUnprepareHeader driver::Unprepare
#define waveInClose driver::Close
#include "../../windows/runner/prism/audio_capture.cpp"

int main() {
  using namespace driver;
  const auto window = CreateWindowW(L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                    nullptr, nullptr, nullptr);
  Check(window != nullptr);
  Messenger bus;
  DWORD before = 0, after = 0;
  for (int cycle = 0; cycle <= 200; ++cycle) {
    if (cycle == 1) Check(GetProcessHandleCount(GetCurrentProcess(), &before));
    prism::AudioCapture mic(window, &bus);
    bus.Call("listen");
    for (auto mode : {Failure::missing, Failure::busy, Failure::prepare,
                      Failure::enqueue, Failure::start}) {
      failure = mode;
      Check(mic.Start() != nullptr && opened == nullptr && prepared.empty());
    }
    failure = Failure::none;
    Check(!mic.Start());
    Check(std::string(mic.Start()) == "device_busy");
    auto h = prepared[0];
    const auto id = reinterpret_cast<WPARAM>(opened);
    const auto address = reinterpret_cast<LPARAM>(h);
    auto data = reinterpret_cast<int16_t*>(h->lpData);
    for (int i = 0; i < 640; ++i) data[i] = i % 2 ? 16384 : -16384;
    h->dwFlags = WHDR_PREPARED | WHDR_DONE;
    h->dwBytesRecorded = 1280;
    if (cycle % 4 == 0) failure = Failure::disconnect;
    Check(mic.Message(MM_WIM_DATA, id, address));
    if (cycle % 4 == 1) mic.Stop("interrupted");
    if (cycle % 4 == 2) bus.Call("cancel");
    // The fourth path is object destruction while recording.
    if (cycle % 4 != 3) {
      mic.Stop();
      Check(!opened);
      Check(mic.Message(MM_WIM_DATA, id, address));
    }
  }
  Check(GetProcessHandleCount(GetCurrentProcess(), &after));
  Check(opens == closes && resets == closes && packets == 201 && errors == 101);
  Check(!opened && prepared.empty() && !bus.handler && before == after);
  DestroyWindow(window);
  std::printf("PASS cycles=200 warmup=1 frames=%d opens=%d resets=%d closes=%d handle_delta=0\n",
              packets, opens, resets, closes);
}
