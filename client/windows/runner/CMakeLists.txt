cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Read ZIP entries without invoking a shell, installing a helper or adding a
# runtime DLL. Keep the upstream license in the executable's resources.
include(FetchContent)
if(POLICY CMP0135)
  cmake_policy(SET CMP0135 NEW)
endif()
FetchContent_Declare(miniz
  URL https://codeload.github.com/richgel999/miniz/zip/refs/tags/3.1.2
  URL_HASH SHA256=e7a0334927a069dc5aeb69616d371542a4376e1569290d7102b88c6f3992d6cb)
FetchContent_MakeAvailable(miniz)
target_compile_definitions(miniz PUBLIC MINIZ_NO_ARCHIVE_WRITING_APIS MINIZ_NO_ZLIB_COMPATIBLE_NAMES)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/miniz_notice.rc"
  "MINIZ_LICENSE RCDATA \"${miniz_SOURCE_DIR}/LICENSE\"\n")

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "main.cpp"
  "prism/native_support.cpp"
  "prism/updater.cpp"
  "${CMAKE_CURRENT_BINARY_DIR}/miniz_notice.rc"
  "prism/qa_ime.cpp"
  "prism/native_bridge.cpp"
  "prism/frameless_window.cpp"
  "prism/single_instance.cpp"
  "prism/dpapi_vault.cpp"
  "prism/privacy_dwm.cpp"
  "prism/public_snapshot.cpp"
  "prism/corner_widget.cpp"
  "prism/tray.cpp"
  "prism/audio_capture.cpp"
  "prism/task_reminders.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")
# C++/WinRT headers still include <experimental/coroutine> under C++17,
# which MSVC 14.52+ (VS 18) rejects unless explicitly silenced.
target_compile_definitions(${BINARY_NAME} PRIVATE "_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_compile_options(${BINARY_NAME} PRIVATE /utf-8 /U_HAS_EXCEPTIONS)
target_link_libraries(${BINARY_NAME} PRIVATE winmm dwmapi crypt32 wtsapi32 comctl32 taskschd
  ole32 oleaut32 windowsapp runtimeobject delayimp imm32 uuid shcore bcrypt miniz)
# Keep --alarm, --corner and second-instance signals independent of the engine.
target_link_options(${BINARY_NAME} PRIVATE
  /DELAYLOAD:flutter_windows.dll /DELAYLOAD:desktop_drop_plugin.dll
  /DELAYLOAD:url_launcher_windows_plugin.dll)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
