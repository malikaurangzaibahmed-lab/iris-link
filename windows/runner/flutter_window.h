#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#include "wake_common.h"
#include "win32_window.h"
#include "winrt_ocr.h"

// A window that hosts the Flutter view and bridges universal Windows capture,
// native WinRT OCR, system tray hide-on-close, and background wake IPC.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_hidden = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  struct PendingOcrCompletion {
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
    iris_ocr::WinRtOcrOutput output;
  };

  void SetupWakeChannel();
  void SyncWakeConfig(bool enabled, bool auto_start, bool hide_on_close,
                      bool require_ctrl, bool spotlight_mode, int sweep_seconds);
  bool EnsureWakeAgentRunning();
  void UpdateFallbackHook();
  void DispatchOrQueueIngest(const std::wstring& png_path);

  static LRESULT CALLBACK FallbackMouseProc(int n_code, WPARAM wparam,
                                            LPARAM lparam);

  flutter::DartProject project_;
  bool start_hidden_ = false;
  bool dart_ready_ = false;
  bool force_quit_ = false;

  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      wake_channel_;

  UINT wm_wake_activate_ = 0;
  UINT wm_show_main_ = 0;
  UINT wm_focus_only_ = 0;
  UINT wm_config_sync_ = 0;
  UINT wm_sync_config_ = 0;
  UINT wm_stop_wake_ = 0;
  UINT wm_quit_all_ = 0;
  UINT wm_trigger_overlay_ = 0;
  UINT wm_trigger_auto_type_ = 0;

  bool wake_enabled_ = true;
  bool auto_start_ = true;
  bool hide_on_close_ = true;
  bool require_ctrl_ = true;
  bool auto_type_armed_ = false;
  int sweep_seconds_ = 0;
  bool capture_active_ = false;

  HHOOK fallback_mouse_hook_ = nullptr;
  iris_wake::NativeWiggleDetector fallback_detector_;
  iris_wake::NativeWiggleDetector fallback_type_detector_;
  double dpi_scale_ = 1.0;

  std::vector<std::wstring> queued_ingests_;
  std::mutex ocr_mutex_;
  UINT_PTR next_ocr_id_ = 1;
  std::unordered_map<UINT_PTR, PendingOcrCompletion> completed_ocr_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
