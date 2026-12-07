#ifndef RUNNER_WAKE_COMMON_H_
#define RUNNER_WAKE_COMMON_H_

#include <windows.h>

#include <cmath>
#include <string>

namespace iris_wake {

constexpr const wchar_t kWakeAgentClassName[] = L"IRIS_LINK_WAKE_WINDOW";
constexpr const wchar_t kAppWindowPropName[] = L"IRIS_LINK_APP_WINDOW";
constexpr const wchar_t kMainInstanceMutex[] = L"Local\\IRISLinkMainInstanceMutex";
constexpr const wchar_t kWakeAgentMutex[] = L"Local\\IRISLinkWakeAgentMutex";

constexpr const wchar_t kRegSubKey[] = L"Software\\IRISLink";
constexpr const wchar_t kRegWakeEnabled[] = L"WakeEnabled";
constexpr const wchar_t kRegAutoStart[] = L"WakeAutoStart";
constexpr const wchar_t kRegHideOnClose[] = L"HideOnClose";
constexpr const wchar_t kRegRequireCtrl[] = L"RequireCtrlForWake";
constexpr const wchar_t kRegSpotlightMode[] = L"SpotlightWiggleMode";
constexpr const wchar_t kRegSweepSeconds[] = L"SpotlightSweepSeconds";
constexpr const wchar_t kRegCaptureActive[] = L"CaptureActive";
constexpr const wchar_t kRegAutoTypeArmed[] = L"AutoTypeArmed";
constexpr const wchar_t kRegAppPath[] = L"AppPath";

constexpr const wchar_t kRunSubKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunValueName[] = L"IRISLinkWake";

constexpr const wchar_t kMsgWakeActivate[] = L"IRIS_LINK_WM_WAKE_ACTIVATE";
constexpr const wchar_t kMsgShowMain[] = L"IRIS_LINK_WM_SHOW_MAIN";
constexpr const wchar_t kMsgFocusOnly[] = L"IRIS_LINK_WM_FOCUS_ONLY";
constexpr const wchar_t kMsgSyncConfig[] = L"IRIS_LINK_WM_SYNC_CONFIG";
constexpr const wchar_t kMsgStopWake[] = L"IRIS_LINK_WM_STOP_WAKE";
constexpr const wchar_t kMsgQuitAll[] = L"IRIS_LINK_WM_QUIT_ALL";
constexpr const wchar_t kMsgTriggerOverlay[] = L"IRIS_LINK_WM_TRIGGER_OVERLAY";
constexpr const wchar_t kMsgTriggerAutoType[] = L"IRIS_LINK_WM_TRIGGER_AUTO_TYPE";

constexpr ULONG_PTR kCopyDataIngestPng = 0x49524953;

// Shared 2D vector reversal + peak-tracking cursor-wiggle detector.
// Detects rapid back-and-forth reversals in any orientation (horizontal,
// vertical, diagonal) while rejecting smooth curves and linear motion.
class NativeWiggleDetector {
 public:
  explicit NativeWiggleDetector(int required_reversals = 4,
                                double base_segment_dp = 16.0,
                                ULONGLONG window_ms = 900,
                                ULONGLONG cooldown_ms = 1600,
                                ULONGLONG idle_reset_ms = 420)
      : required_reversals_(required_reversals),
        base_segment_dp_(base_segment_dp),
        window_ms_(window_ms),
        cooldown_ms_(cooldown_ms),
        idle_reset_ms_(idle_reset_ms) {}

  void Reset() {
    has_anchor_ = false;
    has_dir_ = false;
    reversal_count_ = 0;
    last_sample_ms_ = 0;
  }

  bool AddSample(int x, int y, ULONGLONG now_ms, double dpi_scale) {
    if (cooldown_until_ms_ != 0 && now_ms < cooldown_until_ms_) {
      anchor_x_ = static_cast<double>(x);
      anchor_y_ = static_cast<double>(y);
      has_anchor_ = true;
      has_dir_ = false;
      reversal_count_ = 0;
      last_sample_ms_ = now_ms;
      return false;
    }

    if (!has_anchor_ || (last_sample_ms_ != 0 && now_ms > last_sample_ms_ &&
                         (now_ms - last_sample_ms_) > idle_reset_ms_)) {
      anchor_x_ = static_cast<double>(x);
      anchor_y_ = static_cast<double>(y);
      has_anchor_ = true;
      has_dir_ = false;
      reversal_count_ = 0;
      last_sample_ms_ = now_ms;
      return false;
    }
    last_sample_ms_ = now_ms;

    // Prune stale reversals outside the sliding window.
    int write_idx = 0;
    for (int i = 0; i < reversal_count_; ++i) {
      if (now_ms >= reversals_[i] && (now_ms - reversals_[i]) <= window_ms_) {
        reversals_[write_idx++] = reversals_[i];
      }
    }
    reversal_count_ = write_idx;

    const double clamped_scale = dpi_scale < 1.0 ? 1.0 : dpi_scale;
    const double min_seg = base_segment_dp_ * clamped_scale;
    const double dx = static_cast<double>(x) - anchor_x_;
    const double dy = static_cast<double>(y) - anchor_y_;
    const double dist = std::hypot(dx, dy);
    if (dist < 1.0) {
      return false;
    }

    const double ux = dx / dist;
    const double uy = dy / dist;

    if (!has_dir_) {
      if (dist >= min_seg) {
        dir_x_ = ux;
        dir_y_ = uy;
        has_dir_ = true;
        anchor_x_ = static_cast<double>(x);
        anchor_y_ = static_cast<double>(y);
      }
      return false;
    }

    const double dot = ux * dir_x_ + uy * dir_y_;

    if (dist >= min_seg && dot <= -0.15) {
      dir_x_ = ux;
      dir_y_ = uy;
      anchor_x_ = static_cast<double>(x);
      anchor_y_ = static_cast<double>(y);
      if (reversal_count_ < kMaxReversals) {
        reversals_[reversal_count_++] = now_ms;
      }
      if (reversal_count_ >= required_reversals_) {
        cooldown_until_ms_ = now_ms + cooldown_ms_;
        Reset();
        return true;
      }
      return false;
    }

    if (dist >= min_seg) {
      dir_x_ = ux;
      dir_y_ = uy;
      anchor_x_ = static_cast<double>(x);
      anchor_y_ = static_cast<double>(y);
      return false;
    }

    if (dot >= 0.55) {
      anchor_x_ = static_cast<double>(x);
      anchor_y_ = static_cast<double>(y);
    }

    return false;
  }

 private:
  static constexpr int kMaxReversals = 16;

  int required_reversals_;
  double base_segment_dp_;
  ULONGLONG window_ms_;
  ULONGLONG cooldown_ms_;
  ULONGLONG idle_reset_ms_;

  bool has_anchor_ = false;
  bool has_dir_ = false;
  double anchor_x_ = 0.0;
  double anchor_y_ = 0.0;
  double dir_x_ = 0.0;
  double dir_y_ = 0.0;
  ULONGLONG last_sample_ms_ = 0;
  ULONGLONG cooldown_until_ms_ = 0;
  ULONGLONG reversals_[kMaxReversals] = {};
  int reversal_count_ = 0;
};

inline double QuerySystemDpiScale() {
  HDC hdc = ::GetDC(nullptr);
  if (!hdc) return 1.0;
  int dpi = ::GetDeviceCaps(hdc, LOGPIXELSX);
  ::ReleaseDC(nullptr, hdc);
  if (dpi <= 0) return 1.0;
  return static_cast<double>(dpi) / 96.0;
}

inline std::wstring GetCurrentExecutableDir() {
  wchar_t buf[MAX_PATH] = {};
  DWORD len = ::GetModuleFileNameW(nullptr, buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return L"";
  }
  std::wstring path(buf, len);
  size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return L"";
  }
  return path.substr(0, slash);
}

inline std::wstring GetCurrentExecutablePath() {
  wchar_t buf[MAX_PATH] = {};
  DWORD len = ::GetModuleFileNameW(nullptr, buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return L"";
  }
  return std::wstring(buf, len);
}

inline DWORD ReadRegDword(HKEY root, const wchar_t* subkey,
                          const wchar_t* value_name, DWORD default_value) {
  DWORD value = default_value;
  DWORD size = sizeof(value);
  LSTATUS status = ::RegGetValueW(root, subkey, value_name, RRF_RT_REG_DWORD,
                                  nullptr, &value, &size);
  if (status != ERROR_SUCCESS) {
    return default_value;
  }
  return value;
}

inline bool WriteRegDword(HKEY root, const wchar_t* subkey,
                          const wchar_t* value_name, DWORD value) {
  HKEY key = nullptr;
  LSTATUS status = ::RegCreateKeyExW(
      root, subkey, 0, nullptr, REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr,
      &key, nullptr);
  if (status != ERROR_SUCCESS) {
    return false;
  }
  status = ::RegSetValueExW(key, value_name, 0, REG_DWORD,
                            reinterpret_cast<const BYTE*>(&value),
                            sizeof(value));
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

inline std::wstring ReadRegString(HKEY root, const wchar_t* subkey,
                                  const wchar_t* value_name) {
  DWORD size = 0;
  LSTATUS status = ::RegGetValueW(root, subkey, value_name, RRF_RT_REG_SZ,
                                  nullptr, nullptr, &size);
  if (status != ERROR_SUCCESS || size <= sizeof(wchar_t)) {
    return L"";
  }
  std::wstring out(size / sizeof(wchar_t), L'\0');
  status = ::RegGetValueW(root, subkey, value_name, RRF_RT_REG_SZ, nullptr,
                          &out[0], &size);
  if (status != ERROR_SUCCESS) {
    return L"";
  }
  while (!out.empty() && out.back() == L'\0') {
    out.pop_back();
  }
  return out;
}

inline bool WriteRegString(HKEY root, const wchar_t* subkey,
                           const wchar_t* value_name,
                           const std::wstring& value) {
  HKEY key = nullptr;
  LSTATUS status = ::RegCreateKeyExW(
      root, subkey, 0, nullptr, REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr,
      &key, nullptr);
  if (status != ERROR_SUCCESS) {
    return false;
  }
  const DWORD bytes =
      static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  status = ::RegSetValueExW(key, value_name, 0, REG_SZ,
                            reinterpret_cast<const BYTE*>(value.c_str()),
                            bytes);
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

inline bool DeleteRegValue(HKEY root, const wchar_t* subkey,
                           const wchar_t* value_name) {
  HKEY key = nullptr;
  LSTATUS status =
      ::RegOpenKeyExW(root, subkey, 0, KEY_SET_VALUE, &key);
  if (status != ERROR_SUCCESS) {
    return false;
  }
  status = ::RegDeleteValueW(key, value_name);
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND;
}

inline bool IsRunAutoStartConfigured() {
  return !ReadRegString(HKEY_CURRENT_USER, kRunSubKey, kRunValueName).empty();
}

inline void SetRunAutoStart(bool enabled, const std::wstring& wake_exe_path) {
  if (enabled && !wake_exe_path.empty()) {
    std::wstring quoted = L"\"" + wake_exe_path + L"\"";
    WriteRegString(HKEY_CURRENT_USER, kRunSubKey, kRunValueName, quoted);
  } else {
    DeleteRegValue(HKEY_CURRENT_USER, kRunSubKey, kRunValueName);
  }
}

struct EnumAppWindowCtx {
  HWND found = nullptr;
};

inline BOOL CALLBACK EnumIrisAppWindowProc(HWND hwnd, LPARAM lparam) {
  if (!::IsWindow(hwnd)) return TRUE;
  if (::GetPropW(hwnd, kAppWindowPropName) != nullptr) {
    auto* ctx = reinterpret_cast<EnumAppWindowCtx*>(lparam);
    ctx->found = hwnd;
    return FALSE;
  }
  return TRUE;
}

inline HWND FindIrisLinkAppWindow() {
  EnumAppWindowCtx ctx;
  ::EnumWindows(EnumIrisAppWindowProc, reinterpret_cast<LPARAM>(&ctx));
  return ctx.found;
}

inline HWND FindWakeAgentWindow() {
  return ::FindWindowW(kWakeAgentClassName, nullptr);
}

inline bool IsWakeAgentRunning() {
  HANDLE mutex = ::OpenMutexW(SYNCHRONIZE, FALSE, kWakeAgentMutex);
  if (mutex != nullptr) {
    ::CloseHandle(mutex);
    return true;
  }
  return FindWakeAgentWindow() != nullptr;
}

inline void BringAppWindowToFront(HWND hwnd) {
  if (!hwnd || !::IsWindow(hwnd)) return;

  LONG_PTR ex_style = ::GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
  if ((ex_style & WS_EX_NOACTIVATE) != 0) {
    ::SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex_style & ~WS_EX_NOACTIVATE);
  }

  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else if (!::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOW);
  } else {
    ::ShowWindow(hwnd, SW_SHOWNORMAL);
  }

  HWND fg = ::GetForegroundWindow();
  if (fg != hwnd) {
    DWORD fg_tid = fg ? ::GetWindowThreadProcessId(fg, nullptr) : 0;
    DWORD cur_tid = ::GetCurrentThreadId();
    bool attached = false;
    if (fg_tid != 0 && fg_tid != cur_tid) {
      attached = ::AttachThreadInput(cur_tid, fg_tid, TRUE) != FALSE;
    }

    ::BringWindowToTop(hwnd);
    ::SetForegroundWindow(hwnd);
    ::SetActiveWindow(hwnd);

    if (attached) {
      ::AttachThreadInput(cur_tid, fg_tid, FALSE);
    }
  }

  if (::GetForegroundWindow() != hwnd) {
    ::SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    ::SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    ::BringWindowToTop(hwnd);
    ::SetForegroundWindow(hwnd);
  }
}

inline bool SendCapturePathCopyData(HWND target_hwnd,
                                    const std::wstring& png_path) {
  if (!target_hwnd || !::IsWindow(target_hwnd) || png_path.empty()) {
    return false;
  }
  COPYDATASTRUCT cds = {};
  cds.dwData = kCopyDataIngestPng;
  cds.cbData = static_cast<DWORD>((png_path.size() + 1) * sizeof(wchar_t));
  cds.lpData = const_cast<wchar_t*>(png_path.c_str());

  DWORD_PTR res = 0;
  return ::SendMessageTimeoutW(target_hwnd, WM_COPYDATA, 0,
                               reinterpret_cast<LPARAM>(&cds), SMTO_ABORTIFHUNG,
                               4000, &res) != 0;
}

}  // namespace iris_wake

#endif  // RUNNER_WAKE_COMMON_H_
