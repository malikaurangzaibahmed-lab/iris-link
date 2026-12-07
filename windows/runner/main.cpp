#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include "wake_common.h"

namespace {

std::wstring Utf16FromUtf8Arg(const std::string &utf8) {
  if (utf8.empty())
    return std::wstring();
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0)
    return std::wstring();
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        &out[0], len);
  return out;
}

} // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  bool start_hidden = false;
  std::wstring ingest_path;
  for (const auto &arg : command_line_arguments) {
    if (arg == "--background") {
      start_hidden = true;
    } else if (arg.rfind("--ingest=", 0) == 0) {
      ingest_path = Utf16FromUtf8Arg(arg.substr(9));
    }
  }

  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, TRUE, iris_wake::kMainInstanceMutex);
  if (instance_mutex && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = iris_wake::FindIrisLinkAppWindow();
    if (existing) {
      if (!ingest_path.empty()) {
        iris_wake::SendCapturePathCopyData(existing, ingest_path);
      } else if (!start_hidden) {
        DWORD pid = 0;
        ::GetWindowThreadProcessId(existing, &pid);
        if (pid != 0) {
          ::AllowSetForegroundWindow(pid);
        }
        UINT msg = ::RegisterWindowMessageW(iris_wake::kMsgShowMain);
        ::PostMessageW(existing, msg, 0, 0);
      }
    }
    ::CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, start_hidden);
  Win32Window::Point origin(48, 40);
  Win32Window::Size size(1320, 820);
  if (!window.Create(L"IRIS Link", origin, size)) {
    if (instance_mutex)
      ::CloseHandle(instance_mutex);
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (instance_mutex) {
    ::CloseHandle(instance_mutex);
  }
  return EXIT_SUCCESS;
}
