#include <windows.h>
#include <objbase.h>
#include <shellapi.h>

#include <string>

#include "capture_overlay.h"
#include "resource.h"
#include "wake_common.h"

namespace {

constexpr UINT kWmTrayCallback = WM_APP + 10;
constexpr UINT kWmTriggerOverlay = WM_APP + 11;
constexpr UINT kWmToggleCancelOverlay = WM_APP + 12;
constexpr UINT kWmTriggerAutoType = WM_APP + 13;
constexpr UINT kTrayIconId = 1;

constexpr UINT_PTR kTimerFallbackId = 1;
constexpr UINT kTimerIdleMs = 150;
constexpr UINT kTimerFastMs = 16;

constexpr UINT kCmdTrayOpen = 1001;
constexpr UINT kCmdTrayCaptureNow = 1002;
constexpr UINT kCmdTrayCaptureSpotlight = 1003;
constexpr UINT kCmdTrayToggleWake = 1004;
constexpr UINT kCmdTrayToggleRequireCtrl = 1005;
constexpr UINT kCmdTrayToggleSpotlight = 1006;
constexpr UINT kCmdTrayToggleAutoStart = 1007;
constexpr UINT kCmdTrayQuitAll = 1008;

HWND g_hwnd = nullptr;
HHOOK g_mouseHook = nullptr;
NOTIFYICONDATAW g_nid = {};
bool g_trayAdded = false;

UINT g_wmShowMain = 0;
UINT g_wmConfigSync = 0;
UINT g_wmSyncConfig = 0;
UINT g_wmStopWake = 0;
UINT g_wmQuitAll = 0;
UINT g_wmTriggerExternalOverlay = 0;
UINT g_wmTriggerAutoType = 0;
UINT g_wmTaskbarCreated = 0;

bool g_wakeEnabled = true;
bool g_requireCtrl = true;
bool g_spotlightDefault = false;
bool g_autoTypeArmed = false;
int g_sweepSeconds = 0;
bool g_captureActive = false;
bool g_overlayRunning = false;
double g_dpiScale = 1.0;

iris_wake::NativeWiggleDetector g_detector;
iris_wake::NativeWiggleDetector g_typeDetector;
ULONGLONG g_lastHookTick = 0;
ULONGLONG g_overlayTransitionTick = 0;

bool g_hasFallbackPt = false;
POINT g_lastFallbackPt = {};
ULONGLONG g_lastFallbackMoveTick = 0;
bool g_fastFallbackTimer = false;

std::wstring ResolveMainAppPath() {
  std::wstring dir = iris_wake::GetCurrentExecutableDir();
  if (!dir.empty()) {
    std::wstring sibling = dir + L"\\iris_link.exe";
    DWORD attrs = ::GetFileAttributesW(sibling.c_str());
    if (attrs != INVALID_FILE_ATTRIBUTES &&
        (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      return sibling;
    }
  }
  return iris_wake::ReadRegString(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                  iris_wake::kRegAppPath);
}

void UpdateTrayTooltip() {
  if (!g_trayAdded) return;
  const wchar_t* tip =
      g_autoTypeArmed
          ? L"IRIS Link - Auto-Type Armed (wiggle in box to type)"
          : !g_wakeEnabled
                ? L"IRIS Link - Wiggle Wake Paused"
                : g_requireCtrl
                      ? L"IRIS Link - Hold Ctrl + Wiggle/Swipe for glow capture"
                      : L"IRIS Link - Wiggle anywhere for glow capture";
  ::wcsncpy_s(g_nid.szTip, tip, _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &g_nid);
}

void AddTrayIcon(HWND hwnd) {
  HINSTANCE inst = ::GetModuleHandleW(nullptr);
  g_nid = {};
  g_nid.cbSize = sizeof(NOTIFYICONDATAW);
  g_nid.hWnd = hwnd;
  g_nid.uID = kTrayIconId;
  g_nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  g_nid.uCallbackMessage = kWmTrayCallback;
  g_nid.hIcon = ::LoadIconW(inst, MAKEINTRESOURCEW(IDI_APP_ICON));
  if (!g_nid.hIcon) {
    g_nid.hIcon = ::LoadIconW(nullptr, IDI_APPLICATION);
  }
  const wchar_t* tip = g_wakeEnabled
                           ? L"IRIS Link - Wiggle anywhere for glow capture"
                           : L"IRIS Link - Wiggle Wake Paused";
  ::wcsncpy_s(g_nid.szTip, tip, _TRUNCATE);
  if (::Shell_NotifyIconW(NIM_ADD, &g_nid)) {
    g_trayAdded = true;
  }
}

void RemoveTrayIcon() {
  if (g_trayAdded) {
    ::Shell_NotifyIconW(NIM_DELETE, &g_nid);
    g_trayAdded = false;
  }
  if (g_nid.hIcon) {
    ::DestroyIcon(g_nid.hIcon);
    g_nid.hIcon = nullptr;
  }
}

void SetFallbackTimerInterval(bool fast) {
  if (!g_hwnd || g_fastFallbackTimer == fast) return;
  g_fastFallbackTimer = fast;
  ::SetTimer(g_hwnd, kTimerFallbackId, fast ? kTimerFastMs : kTimerIdleMs,
             nullptr);
}

LRESULT CALLBACK LowLevelMouseProc(int n_code, WPARAM wparam, LPARAM lparam) {
  if (n_code == HC_ACTION && wparam == WM_MOUSEMOVE &&
      (g_wakeEnabled || g_autoTypeArmed) &&
      (!g_captureActive || g_overlayRunning)) {
    const bool ctrl_held = (::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
    const auto* ms = reinterpret_cast<const MSLLHOOKSTRUCT*>(lparam);
    if (!ms) {
      return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
    }

    const ULONGLONG now = ::GetTickCount64();
    g_lastHookTick = now;

    // Auto-Type wiggle route: triggers when Ctrl is NOT required for auto-type
    // (or takes precedence when user turned off Require Ctrl for capture).
    if (g_autoTypeArmed && !g_overlayRunning &&
        (!g_requireCtrl || !ctrl_held)) {
      if (g_requireCtrl && !ctrl_held) {
        g_detector.Reset();
      }
      if (now >= g_overlayTransitionTick + 450 &&
          g_typeDetector.AddSample(ms->pt.x, ms->pt.y, now, g_dpiScale) &&
          g_hwnd) {
        g_autoTypeArmed = false;
        ::PostMessageW(g_hwnd, kWmTriggerAutoType, 0, 0);
      }
      return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
    }

    g_typeDetector.Reset();
    if (!g_wakeEnabled || (g_requireCtrl && !ctrl_held)) {
      g_detector.Reset();
      return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
    }

    if (now >= g_overlayTransitionTick + 550 &&
        g_detector.AddSample(ms->pt.x, ms->pt.y, now, g_dpiScale) &&
        g_hwnd) {
      ::PostMessageW(
          g_hwnd, g_overlayRunning ? kWmToggleCancelOverlay : kWmTriggerOverlay,
          0, 0);
    }
  }
  return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
}

void SyncHookState() {
  const bool need_hook = g_wakeEnabled || g_autoTypeArmed;
  if (need_hook && !g_mouseHook) {
    g_detector.Reset();
    g_typeDetector.Reset();
    g_mouseHook = ::SetWindowsHookExW(WH_MOUSE_LL, LowLevelMouseProc,
                                      ::GetModuleHandleW(nullptr), 0);
  } else if (!need_hook && g_mouseHook) {
    ::UnhookWindowsHookEx(g_mouseHook);
    g_mouseHook = nullptr;
    g_detector.Reset();
    g_typeDetector.Reset();
  }
}

void LoadConfigFromRegistry() {
  g_wakeEnabled =
      iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegWakeEnabled, 1) != 0;
  g_requireCtrl =
      iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegRequireCtrl, 1) != 0;
  g_spotlightDefault =
      iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegSpotlightMode, 0) != 0;
  g_autoTypeArmed =
      iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegAutoTypeArmed, 0) != 0;
  int raw_sweep = static_cast<int>(
      iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegSweepSeconds, 0));
  g_sweepSeconds =
      raw_sweep <= 0 ? 0 : (raw_sweep < 2 ? 2 : (raw_sweep > 12 ? 12 : raw_sweep));
  g_captureActive =
      iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegCaptureActive, 0) != 0;
  SyncHookState();
  UpdateTrayTooltip();
}

void OpenMainDashboard() {
  HWND app_hwnd = iris_wake::FindIrisLinkAppWindow();
  if (app_hwnd) {
    DWORD pid = 0;
    ::GetWindowThreadProcessId(app_hwnd, &pid);
    if (pid != 0) {
      ::AllowSetForegroundWindow(pid);
    }
    ::PostMessageW(app_hwnd, g_wmShowMain, 0, 0);
    return;
  }

  std::wstring exe_path = ResolveMainAppPath();
  if (exe_path.empty()) return;

  std::wstring work_dir;
  size_t slash = exe_path.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    work_dir = exe_path.substr(0, slash);
  }

  std::wstring cmd_line = L"\"" + exe_path + L"\"";
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi = {};

  if (::CreateProcessW(
          exe_path.c_str(), &cmd_line[0], nullptr, nullptr, FALSE, 0, nullptr,
          work_dir.empty() ? nullptr : work_dir.c_str(), &si, &pi)) {
    ::AllowSetForegroundWindow(pi.dwProcessId);
    ::CloseHandle(pi.hThread);
    ::CloseHandle(pi.hProcess);
  }
}

void DispatchCapturedPngSilently(const std::wstring& png_path) {
  HWND app_hwnd = iris_wake::FindIrisLinkAppWindow();
  if (app_hwnd) {
    if (iris_wake::SendCapturePathCopyData(app_hwnd, png_path)) {
      return;
    }
  }

  // App is completely closed: launch hidden background collector host to
  // run OCR, save to session, and send/queue to paired Android without
  // pulling a window to the front.
  std::wstring exe_path = ResolveMainAppPath();
  if (exe_path.empty()) return;

  std::wstring work_dir;
  size_t slash = exe_path.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    work_dir = exe_path.substr(0, slash);
  }

  std::wstring cmd_line =
      L"\"" + exe_path + L"\" --background \"--ingest=" + png_path + L"\"";
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW | STARTF_FORCEOFFFEEDBACK;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi = {};

  if (::CreateProcessW(
          exe_path.c_str(), &cmd_line[0], nullptr, nullptr, FALSE,
          CREATE_NO_WINDOW, nullptr,
          work_dir.empty() ? nullptr : work_dir.c_str(), &si, &pi)) {
    ::CloseHandle(pi.hThread);
    ::CloseHandle(pi.hProcess);
  }
}

void TriggerGlowCaptureOverlay(bool bypass_wake_guard,
                               bool force_spotlight = false) {
  if (g_overlayRunning) return;
  if (!bypass_wake_guard && (!g_wakeEnabled || g_captureActive)) return;

  g_overlayRunning = true;
  g_overlayTransitionTick = ::GetTickCount64();
  g_detector.Reset();
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegCaptureActive, 1);

  RECT rect = {};
  bool shift_held = false;
  const bool use_spotlight_hint = g_spotlightDefault || force_spotlight;
  const std::wstring hint =
      use_spotlight_hint
          ? L"IRIS Link Sweep  ·  Drag box over Noise Shield or dark mask, then sweep cursor across it (Ctrl+Wiggle to close)"
          : L"IRIS Link  ·  Drag box to OCR  ·  Hold Shift+Drag for Noise Shield / Spotlight Sweep  ·  Ctrl+Wiggle or Esc to close";

  const bool selected = iris_capture::SelectScreenBox(
      ::GetModuleHandleW(nullptr), &rect, &shift_held, hint);

  bool captured = false;
  std::wstring out_png;
  if (selected) {
    const bool do_spotlight = force_spotlight || g_spotlightDefault || shift_held;
    out_png = iris_capture::GenerateCapturePngPath(
        do_spotlight ? L"sweep_" : L"wiggle_");
    if (do_spotlight) {
      captured = iris_capture::RunSpotlightSweepCapture(
          ::GetModuleHandleW(nullptr), rect, g_sweepSeconds * 1000, out_png);
    } else {
      captured = iris_capture::CaptureDesktopRectToPngFile(rect, out_png);
    }
  }

  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegCaptureActive, 0);
  g_overlayTransitionTick = ::GetTickCount64();
  g_detector.Reset();
  g_overlayRunning = false;

  if (captured) {
    iris_capture::ShowFloatingCaptureToast(
        ::GetModuleHandleW(nullptr), L"Region captured",
        L"Running OCR & syncing to mobile…", true);
    DispatchCapturedPngSilently(out_png);
  }
}

void NotifyAppOfExternalConfig() {
  HWND app_hwnd = iris_wake::FindIrisLinkAppWindow();
  if (app_hwnd) {
    ::PostMessageW(app_hwnd, g_wmConfigSync, 0, 0);
  }
}

void ShowTrayContextMenu(HWND hwnd) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  ::AppendMenuW(menu, MF_STRING, kCmdTrayOpen, L"Open IRIS Link");
  ::SetMenuDefaultItem(menu, kCmdTrayOpen, FALSE);
  ::AppendMenuW(menu, MF_STRING, kCmdTrayCaptureNow, L"Capture Screen Region");
  ::AppendMenuW(menu, MF_STRING, kCmdTrayCaptureSpotlight,
                L"Capture Spotlight Sweep Box");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(
      menu, MF_STRING | (g_wakeEnabled ? MF_CHECKED : MF_UNCHECKED),
      kCmdTrayToggleWake, L"Universal Wiggle Wake");
  ::AppendMenuW(
      menu, MF_STRING | (g_requireCtrl ? MF_CHECKED : MF_UNCHECKED),
      kCmdTrayToggleRequireCtrl, L"Require Ctrl + Wiggle/Swipe");
  ::AppendMenuW(
      menu, MF_STRING | (g_spotlightDefault ? MF_CHECKED : MF_UNCHECKED),
      kCmdTrayToggleSpotlight, L"Spotlight Sweep Default on Wiggle");
  ::AppendMenuW(
      menu,
      MF_STRING |
          (iris_wake::IsRunAutoStartConfigured() ? MF_CHECKED : MF_UNCHECKED),
      kCmdTrayToggleAutoStart, L"Start at Windows Login");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kCmdTrayQuitAll, L"Quit IRIS Link Completely");

  POINT pt = {};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  UINT cmd = static_cast<UINT>(::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, 0,
      hwnd, nullptr));
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  switch (cmd) {
    case kCmdTrayOpen:
      OpenMainDashboard();
      break;
    case kCmdTrayCaptureNow:
      TriggerGlowCaptureOverlay(true, false);
      break;
    case kCmdTrayCaptureSpotlight:
      TriggerGlowCaptureOverlay(true, true);
      break;
    case kCmdTrayToggleWake: {
      g_wakeEnabled = !g_wakeEnabled;
      iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                               iris_wake::kRegWakeEnabled,
                               g_wakeEnabled ? 1 : 0);
      SyncHookState();
      UpdateTrayTooltip();
      NotifyAppOfExternalConfig();
      break;
    }
    case kCmdTrayToggleRequireCtrl: {
      g_requireCtrl = !g_requireCtrl;
      iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                               iris_wake::kRegRequireCtrl,
                               g_requireCtrl ? 1 : 0);
      g_detector.Reset();
      UpdateTrayTooltip();
      NotifyAppOfExternalConfig();
      break;
    }
    case kCmdTrayToggleSpotlight: {
      g_spotlightDefault = !g_spotlightDefault;
      iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                               iris_wake::kRegSpotlightMode,
                               g_spotlightDefault ? 1 : 0);
      NotifyAppOfExternalConfig();
      break;
    }
    case kCmdTrayToggleAutoStart: {
      bool next_auto = !iris_wake::IsRunAutoStartConfigured();
      iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                               iris_wake::kRegAutoStart, next_auto ? 1 : 0);
      iris_wake::SetRunAutoStart(next_auto,
                                 iris_wake::GetCurrentExecutablePath());
      NotifyAppOfExternalConfig();
      break;
    }
    case kCmdTrayQuitAll: {
      HWND app_hwnd = iris_wake::FindIrisLinkAppWindow();
      if (app_hwnd) {
        ::PostMessageW(app_hwnd, g_wmQuitAll, 0, 0);
      }
      ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      break;
    }
    default:
      break;
  }
}

void HandleFallbackTimer() {
  if ((!g_wakeEnabled && !g_autoTypeArmed) ||
      (g_captureActive && !g_overlayRunning)) {
    SetFallbackTimerInterval(false);
    g_hasFallbackPt = false;
    return;
  }

  const bool ctrl_held = (::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
  const bool auto_type_mode =
      g_autoTypeArmed && !g_overlayRunning && (!g_requireCtrl || !ctrl_held);

  if (!auto_type_mode && (!g_wakeEnabled || (g_requireCtrl && !ctrl_held))) {
    g_detector.Reset();
    g_typeDetector.Reset();
    SetFallbackTimerInterval(false);
    g_hasFallbackPt = false;
    return;
  }

  const ULONGLONG now = ::GetTickCount64();
  if (g_lastHookTick != 0 && (now - g_lastHookTick) <= 100) {
    SetFallbackTimerInterval(false);
    g_hasFallbackPt = false;
    return;
  }

  POINT pt = {};
  if (!::GetCursorPos(&pt)) {
    return;
  }

  if (!g_hasFallbackPt) {
    g_lastFallbackPt = pt;
    g_hasFallbackPt = true;
    g_lastFallbackMoveTick = now;
    return;
  }

  if (pt.x != g_lastFallbackPt.x || pt.y != g_lastFallbackPt.y) {
    g_lastFallbackPt = pt;
    g_lastFallbackMoveTick = now;
    SetFallbackTimerInterval(true);
    if (auto_type_mode) {
      if (now >= g_overlayTransitionTick + 450 &&
          g_typeDetector.AddSample(pt.x, pt.y, now, g_dpiScale)) {
        g_autoTypeArmed = false;
        ::PostMessageW(g_hwnd, kWmTriggerAutoType, 0, 0);
      }
    } else if (now >= g_overlayTransitionTick + 550 &&
               g_detector.AddSample(pt.x, pt.y, now, g_dpiScale)) {
      if (g_overlayRunning) {
        g_overlayTransitionTick = now;
        g_detector.Reset();
        iris_capture::CancelActiveCaptureOverlay();
      } else {
        TriggerGlowCaptureOverlay(false);
      }
    }
  } else if (g_fastFallbackTimer && (now - g_lastFallbackMoveTick) > 300) {
    SetFallbackTimerInterval(false);
  }
}

LRESULT CALLBACK WakeWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                             LPARAM lparam) {
  if (msg == g_wmSyncConfig) {
    LoadConfigFromRegistry();
    return 0;
  }
  if (msg == g_wmStopWake) {
    ::DestroyWindow(hwnd);
    return 0;
  }
  if (msg == g_wmTriggerExternalOverlay) {
    TriggerGlowCaptureOverlay(true);
    return 0;
  }
  if (g_wmTaskbarCreated != 0 && msg == g_wmTaskbarCreated) {
    AddTrayIcon(hwnd);
    return 0;
  }

  switch (msg) {
    case WM_CREATE:
      AddTrayIcon(hwnd);
      ::SetTimer(hwnd, kTimerFallbackId, kTimerIdleMs, nullptr);
      return 0;

    case WM_TIMER:
      if (wparam == kTimerFallbackId) {
        HandleFallbackTimer();
      }
      return 0;

    case WM_DISPLAYCHANGE:
      g_dpiScale = iris_wake::QuerySystemDpiScale();
      return 0;

    case kWmTriggerOverlay:
      TriggerGlowCaptureOverlay(false);
      return 0;

    case kWmToggleCancelOverlay:
      if (g_overlayRunning) {
        g_overlayTransitionTick = ::GetTickCount64();
        g_detector.Reset();
        iris_capture::CancelActiveCaptureOverlay();
      }
      return 0;

    case kWmTriggerAutoType: {
      g_autoTypeArmed = false;
      iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                               iris_wake::kRegAutoTypeArmed, 0);
      g_typeDetector.Reset();
      SyncHookState();
      UpdateTrayTooltip();
      HWND app_hwnd = iris_wake::FindIrisLinkAppWindow();
      if (app_hwnd) {
        ::PostMessageW(app_hwnd, g_wmTriggerAutoType, 0, 0);
      }
      return 0;
    }

    case kWmTrayCallback:
      if (lparam == WM_LBUTTONDBLCLK) {
        OpenMainDashboard();
      } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
        ShowTrayContextMenu(hwnd);
      }
      return 0;

    case WM_CLOSE:
      ::DestroyWindow(hwnd);
      return 0;

    case WM_DESTROY:
      ::KillTimer(hwnd, kTimerFallbackId);
      if (g_mouseHook) {
        ::UnhookWindowsHookEx(g_mouseHook);
        g_mouseHook = nullptr;
      }
      RemoveTrayIcon();
      ::PostQuitMessage(0);
      return 0;

    default:
      break;
  }

  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  HANDLE mutex = ::CreateMutexW(nullptr, TRUE, iris_wake::kWakeAgentMutex);
  if (mutex && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(mutex);
    return EXIT_SUCCESS;
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  g_wmShowMain = ::RegisterWindowMessageW(iris_wake::kMsgShowMain);
  g_wmConfigSync = ::RegisterWindowMessageW(iris_wake::kMsgSyncConfig);
  g_wmSyncConfig = ::RegisterWindowMessageW(iris_wake::kMsgSyncConfig);
  g_wmStopWake = ::RegisterWindowMessageW(iris_wake::kMsgStopWake);
  g_wmQuitAll = ::RegisterWindowMessageW(iris_wake::kMsgQuitAll);
  g_wmTriggerExternalOverlay =
      ::RegisterWindowMessageW(iris_wake::kMsgTriggerOverlay);
  g_wmTriggerAutoType =
      ::RegisterWindowMessageW(iris_wake::kMsgTriggerAutoType);
  g_wmTaskbarCreated = ::RegisterWindowMessageW(L"TaskbarCreated");

  g_dpiScale = iris_wake::QuerySystemDpiScale();

  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = WakeWndProc;
  wc.hInstance = instance;
  wc.lpszClassName = iris_wake::kWakeAgentClassName;
  ::RegisterClassExW(&wc);

  g_hwnd = ::CreateWindowExW(
      WS_EX_TOOLWINDOW, iris_wake::kWakeAgentClassName,
      L"IRIS Link Wake Service", WS_OVERLAPPED, 0, 0, 0, 0, nullptr, nullptr,
      instance, nullptr);

  if (!g_hwnd) {
    ::CoUninitialize();
    if (mutex) ::CloseHandle(mutex);
    return EXIT_FAILURE;
  }

  LoadConfigFromRegistry();

  // If started at Windows login and main host isn't running yet, keep the
  // background sync host warmed up? No: launching main on wiggle keeps idle RAM ~2MB,
  // and once opened (or after first capture) it stays ready in tray!
  MSG msg = {};
  while (::GetMessageW(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessageW(&msg);
  }

  ::CoUninitialize();
  if (mutex) {
    ::CloseHandle(mutex);
  }
  return EXIT_SUCCESS;
}
