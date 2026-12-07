cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Native Windows 10/11 WinRT OCR static library (compiled with exceptions
# enabled for C++/WinRT, isolated from _HAS_EXCEPTIONS=0).
add_library(iris_win_ocr STATIC
  "winrt_ocr.cpp"
  "winrt_ocr.h"
)
target_compile_features(iris_win_ocr PUBLIC cxx_std_20)
target_compile_options(iris_win_ocr PRIVATE /W4 /WX /wd"4100" /EHsc)
target_compile_definitions(iris_win_ocr PRIVATE UNICODE _UNICODE NOMINMAX)
target_link_libraries(iris_win_ocr PRIVATE "windowsapp.lib")

# Main IRIS Link Flutter desktop application.
add_executable(${BINARY_NAME} WIN32
  "ai_popup.cpp"
  "flutter_window.cpp"
  "capture_overlay.cpp"
  "keyboard_typer.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

apply_standard_settings(${BINARY_NAME})

target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

target_link_libraries(${BINARY_NAME} PRIVATE
  flutter
  flutter_wrapper_app
  iris_win_ocr
  "dwmapi.lib"
  "gdiplus.lib"
  "ole32.lib"
)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

add_dependencies(${BINARY_NAME} flutter_assemble)

# Lightweight native Win32 background tray & universal glow-capture agent.
set(WAKE_AGENT_NAME "iris_link_wake")
add_executable(${WAKE_AGENT_NAME} WIN32
  "wake_agent.cpp"
  "capture_overlay.cpp"
  "WakeAgent.rc"
  "runner.exe.manifest"
)
apply_standard_settings(${WAKE_AGENT_NAME})
target_compile_definitions(${WAKE_AGENT_NAME} PRIVATE "NOMINMAX")
target_link_libraries(${WAKE_AGENT_NAME} PRIVATE
  "user32.lib"
  "shell32.lib"
  "advapi32.lib"
  "gdiplus.lib"
  "dwmapi.lib"
  "ole32.lib"
)
add_dependencies(${BINARY_NAME} ${WAKE_AGENT_NAME})
