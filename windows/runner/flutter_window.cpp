#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <thread>

#include "ai_popup.h"
#include "capture_overlay.h"
#include "flutter/generated_plugin_registrant.h"
#include "keyboard_typer.h"
#include "utils.h"

namespace {

constexpr UINT kWmFallbackWakeTriggered = WM_APP + 20;
constexpr UINT kWmWinRtOcrDone = WM_APP + 21;
constexpr UINT kWmFallbackTypeTriggered = WM_APP + 22;
constexpr UINT kWmTypingDone = WM_APP + 23;
FlutterWindow* g_active_window = nullptr;

bool GetBoolArg(const flutter::EncodableMap* map, const char* key,
                bool fallback) {
  if (!map) return fallback;
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return fallback;
  if (const auto* val = std::get_if<bool>(&it->second)) {
    return *val;
  }
  return fallback;
}

int GetIntArg(const flutter::EncodableMap* map, const char* key,
              int fallback) {
  if (!map) return fallback;
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return fallback;
  if (const auto* val = std::get_if<int32_t>(&it->second)) {
    return *val;
  }
  if (const auto* val64 = std::get_if<int64_t>(&it->second)) {
    return static_cast<int>(*val64);
  }
  return fallback;
}

std::string GetStringArg(const flutter::EncodableMap* map, const char* key) {
  if (!map) return std::string();
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return std::string();
  if (const auto* val = std::get_if<std::string>(&it->second)) {
    return *val;
  }
  return std::string();
}

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int len = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(len), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                        static_cast<int>(utf8.size()), &out[0], len);
  return out;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden)
    : project_(project), start_hidden_(start_hidden) {
  SetStartHidden(start_hidden);
}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  HWND hwnd = GetHandle();
  ::SetPropW(hwnd, iris_wake::kAppWindowPropName,
             reinterpret_cast<HANDLE>(1));

  wm_wake_activate_ = ::RegisterWindowMessageW(iris_wake::kMsgWakeActivate);
  wm_show_main_ = ::RegisterWindowMessageW(iris_wake::kMsgShowMain);
  wm_focus_only_ = ::RegisterWindowMessageW(iris_wake::kMsgFocusOnly);
  wm_config_sync_ = ::RegisterWindowMessageW(iris_wake::kMsgSyncConfig);
  wm_sync_config_ = ::RegisterWindowMessageW(iris_wake::kMsgSyncConfig);
  wm_stop_wake_ = ::RegisterWindowMessageW(iris_wake::kMsgStopWake);
  wm_quit_all_ = ::RegisterWindowMessageW(iris_wake::kMsgQuitAll);
  wm_trigger_overlay_ = ::RegisterWindowMessageW(iris_wake::kMsgTriggerOverlay);
  wm_trigger_auto_type_ =
      ::RegisterWindowMessageW(iris_wake::kMsgTriggerAutoType);

  dpi_scale_ = iris_wake::QuerySystemDpiScale();
  g_active_window = this;

  std::wstring self_path = iris_wake::GetCurrentExecutablePath();
  if (!self_path.empty()) {
    iris_wake::WriteRegString(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                              iris_wake::kRegAppPath, self_path);
  }
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegCaptureActive, 0);
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegAutoTypeArmed, 0);

  SetupWakeChannel();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::SetupWakeChannel() {
  wake_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "com.irislink/wake",
      &flutter::StandardMethodCodec::GetInstance());

  wake_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* args_map =
            std::get_if<flutter::EncodableMap>(call.arguments());

        if (call.method_name() == "syncWakeConfig") {
          bool enabled = GetBoolArg(args_map, "enabled", true);
          bool auto_start = GetBoolArg(args_map, "autoStart", true);
          bool hide_on_close = GetBoolArg(args_map, "hideOnClose", true);
          bool require_ctrl = GetBoolArg(args_map, "requireCtrl", true);
          bool spotlight_mode = GetBoolArg(args_map, "spotlightMode", false);
          int sweep_seconds = GetIntArg(args_map, "sweepSeconds", 0);
          dart_ready_ = true;
          SyncWakeConfig(enabled, auto_start, hide_on_close, require_ctrl,
                         spotlight_mode, sweep_seconds);

          if (!queued_ingests_.empty()) {
            for (const auto& path : queued_ingests_) {
              flutter::EncodableMap payload;
              payload[flutter::EncodableValue("path")] =
                  flutter::EncodableValue(Utf8FromUtf16(path.c_str()));
              wake_channel_->InvokeMethod(
                  "onCaptureIngest",
                  std::make_unique<flutter::EncodableValue>(payload));
            }
            queued_ingests_.clear();
          }

          flutter::EncodableMap out;
          out[flutter::EncodableValue("agentRunning")] =
              flutter::EncodableValue(iris_wake::IsWakeAgentRunning());
          out[flutter::EncodableValue("hookActive")] = flutter::EncodableValue(
              iris_wake::IsWakeAgentRunning() ||
              fallback_mouse_hook_ != nullptr);
          result->Success(flutter::EncodableValue(out));
          return;
        }

        if (call.method_name() == "captureRegionNative") {
          int hover_delay_ms = GetIntArg(args_map, "hoverDelayMs", 0);
          bool hide_app = GetBoolArg(args_map, "hideWindow", true);
          std::wstring hint = Utf16FromUtf8(GetStringArg(args_map, "hintText"));

          HWND hwnd = GetHandle();
          bool was_visible = hwnd && ::IsWindowVisible(hwnd) != FALSE;

          capture_active_ = true;
          iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                   iris_wake::kRegCaptureActive, 1);

          if (hide_app && was_visible) {
            ::ShowWindow(hwnd, SW_HIDE);
            ::Sleep(80);
          }

          RECT rect = {};
          bool shift_held = false;
          const bool selected = iris_capture::SelectScreenBox(
              ::GetModuleHandleW(nullptr), &rect, &shift_held, hint);
          bool ok = false;
          std::wstring out_png;
          if (selected) {
            if (shift_held && hover_delay_ms == 0) {
              out_png = iris_capture::GenerateCapturePngPath(L"sweep_");
              ok = iris_capture::RunSpotlightSweepCapture(
                  ::GetModuleHandleW(nullptr), rect, sweep_seconds_ * 1000,
                  out_png);
            } else {
              if (hover_delay_ms > 0) {
                ::Sleep(static_cast<DWORD>(hover_delay_ms));
              }
              out_png = iris_capture::GenerateCapturePngPath(L"region_");
              ok = iris_capture::CaptureDesktopRectToPngFile(rect, out_png);
            }
          }

          iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                   iris_wake::kRegCaptureActive, 0);
          capture_active_ = false;
          fallback_detector_.Reset();

          if (hide_app && was_visible && hwnd) {
            iris_wake::BringAppWindowToFront(hwnd);
          }

          if (ok) {
            result->Success(
                flutter::EncodableValue(Utf8FromUtf16(out_png.c_str())));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (call.method_name() == "captureSpotlightNative") {
          int duration_ms = GetIntArg(args_map, "durationMs", 0);
          bool hide_app = GetBoolArg(args_map, "hideWindow", true);
          std::wstring hint = Utf16FromUtf8(GetStringArg(args_map, "hintText"));

          HWND hwnd = GetHandle();
          bool was_visible = hwnd && ::IsWindowVisible(hwnd) != FALSE;

          capture_active_ = true;
          iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                   iris_wake::kRegCaptureActive, 1);

          if (hide_app && was_visible) {
            ::ShowWindow(hwnd, SW_HIDE);
            ::Sleep(80);
          }

          RECT rect = {};
          bool selected = iris_capture::SelectScreenBox(
              ::GetModuleHandleW(nullptr), &rect, nullptr,
              hint.empty()
                  ? L"IRIS Link Spotlight Sweep  ·  Drag box over masked line, then sweep cursor across it"
                  : hint);

          bool ok = false;
          std::wstring out_png;
          if (selected) {
            out_png = iris_capture::GenerateCapturePngPath(L"sweep_");
            ok = iris_capture::RunSpotlightSweepCapture(
                ::GetModuleHandleW(nullptr), rect, duration_ms, out_png);
          }

          iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                   iris_wake::kRegCaptureActive, 0);
          capture_active_ = false;
          fallback_detector_.Reset();

          if (hide_app && was_visible && hwnd) {
            iris_wake::BringAppWindowToFront(hwnd);
          }

          if (ok) {
            result->Success(
                flutter::EncodableValue(Utf8FromUtf16(out_png.c_str())));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (call.method_name() == "preprocessImageNative") {
          std::wstring input_path =
              Utf16FromUtf8(GetStringArg(args_map, "inputPath"));
          std::wstring output_path =
              Utf16FromUtf8(GetStringArg(args_map, "outputPath"));
          if (output_path.empty()) {
            output_path = iris_capture::GenerateCapturePngPath(L"ocr_");
          }
          bool ok = !input_path.empty() &&
                    iris_capture::PreprocessImageGdiPlus(input_path, output_path);
          if (ok) {
            result->Success(
                flutter::EncodableValue(Utf8FromUtf16(output_path.c_str())));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (call.method_name() == "recognizeImageNative") {
          std::wstring image_path =
              Utf16FromUtf8(GetStringArg(args_map, "imagePath"));
          if (image_path.empty()) {
            flutter::EncodableMap err_out;
            err_out[flutter::EncodableValue("success")] =
                flutter::EncodableValue(false);
            err_out[flutter::EncodableValue("error")] =
                flutter::EncodableValue("Empty image path.");
            result->Success(flutter::EncodableValue(err_out));
            return;
          }

          UINT_PTR req_id = 0;
          {
            std::lock_guard<std::mutex> lock(ocr_mutex_);
            req_id = next_ocr_id_++;
            PendingOcrCompletion pending;
            pending.result = std::move(result);
            completed_ocr_[req_id] = std::move(pending);
          }

          HWND hwnd = GetHandle();
          std::thread([this, hwnd, req_id, image_path]() {
            iris_ocr::WinRtOcrOutput ocr_out =
                iris_ocr::RunWinRtOcrOnFile(image_path);
            {
              std::lock_guard<std::mutex> lock(ocr_mutex_);
              auto it = completed_ocr_.find(req_id);
              if (it != completed_ocr_.end()) {
                it->second.output = std::move(ocr_out);
              }
            }
            if (hwnd && ::IsWindow(hwnd)) {
              ::PostMessageW(hwnd, kWmWinRtOcrDone,
                             static_cast<WPARAM>(req_id), 0);
            }
          }).detach();
          return;
        }

        if (call.method_name() == "showCaptureToast") {
          std::wstring title = Utf16FromUtf8(GetStringArg(args_map, "title"));
          std::wstring sub = Utf16FromUtf8(GetStringArg(args_map, "subtitle"));
          bool accent = GetBoolArg(args_map, "isAccent", true);
          iris_capture::ShowFloatingCaptureToast(
              ::GetModuleHandleW(nullptr), title, sub, accent);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "showAiPopupCapture") {
          std::wstring png_path =
              Utf16FromUtf8(GetStringArg(args_map, "pngPath"));
          std::wstring ocr_text =
              Utf16FromUtf8(GetStringArg(args_map, "ocrText"));
          iris_ai::AiPopupConfig cfg;
          std::wstring url = Utf16FromUtf8(GetStringArg(args_map, "url"));
          if (!url.empty()) cfg.url = url;
          std::wstring prompt =
              Utf16FromUtf8(GetStringArg(args_map, "presetPrompt"));
          if (!prompt.empty()) cfg.preset_prompt = prompt;
          cfg.auto_submit = GetBoolArg(args_map, "autoSubmit", true);
          cfg.exclude_from_capture =
              GetBoolArg(args_map, "excludeFromCapture", true);
          cfg.dark_mode = GetBoolArg(args_map, "darkMode", true);
          cfg.persist_session = GetBoolArg(args_map, "persistSession", true);
          iris_ai::ShowWithCapture(::GetModuleHandleW(nullptr), png_path,
                                   ocr_text, cfg);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "openAiPopup") {
          iris_ai::AiPopupConfig cfg;
          std::wstring url = Utf16FromUtf8(GetStringArg(args_map, "url"));
          if (!url.empty()) cfg.url = url;
          std::wstring prompt =
              Utf16FromUtf8(GetStringArg(args_map, "presetPrompt"));
          if (!prompt.empty()) cfg.preset_prompt = prompt;
          cfg.auto_submit = GetBoolArg(args_map, "autoSubmit", true);
          cfg.exclude_from_capture =
              GetBoolArg(args_map, "excludeFromCapture", true);
          cfg.dark_mode = GetBoolArg(args_map, "darkMode", true);
          cfg.persist_session = GetBoolArg(args_map, "persistSession", true);
          iris_ai::OpenStandalone(::GetModuleHandleW(nullptr), cfg);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "applyAiPopupConfig") {
          iris_ai::AiPopupConfig cfg;
          std::wstring url = Utf16FromUtf8(GetStringArg(args_map, "url"));
          if (!url.empty()) cfg.url = url;
          std::wstring prompt =
              Utf16FromUtf8(GetStringArg(args_map, "presetPrompt"));
          if (!prompt.empty()) cfg.preset_prompt = prompt;
          cfg.auto_submit = GetBoolArg(args_map, "autoSubmit", true);
          cfg.exclude_from_capture =
              GetBoolArg(args_map, "excludeFromCapture", true);
          cfg.dark_mode = GetBoolArg(args_map, "darkMode", true);
          cfg.persist_session = GetBoolArg(args_map, "persistSession", true);
          iris_ai::ApplyConfig(cfg);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "hideAiPopup") {
          iris_ai::HidePopup();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "resetAiGuestSession") {
          iris_ai::ResetGuestSession();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "typeTextNative") {
          std::wstring text = Utf16FromUtf8(GetStringArg(args_map, "text"));
          int char_delay_ms = GetIntArg(args_map, "charDelayMs", 46);
          int initial_pause_ms = GetIntArg(args_map, "initialPauseMs", 160);
          if (text.empty()) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          HWND hwnd = GetHandle();
          iris_typer::StartTypingAsync(
              text, char_delay_ms, initial_pause_ms,
              [hwnd](int typed_chars, bool cancelled) {
                if (hwnd && ::IsWindow(hwnd)) {
                  ::PostMessageW(hwnd, kWmTypingDone,
                                 static_cast<WPARAM>(typed_chars),
                                 cancelled ? 1 : 0);
                }
              });
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "stopTypingNative") {
          iris_typer::StopTyping();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "setAutoTypeArmed") {
          auto_type_armed_ = GetBoolArg(args_map, "armed", false);
          fallback_type_detector_.Reset();
          iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                   iris_wake::kRegAutoTypeArmed,
                                   auto_type_armed_ ? 1 : 0);
          HWND wake_hwnd = iris_wake::FindWakeAgentWindow();
          if (wake_hwnd) {
            ::PostMessageW(wake_hwnd, wm_sync_config_, 0, 0);
          }
          UpdateFallbackHook();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "triggerGlowOverlay") {
          HWND wake_hwnd = iris_wake::FindWakeAgentWindow();
          if (wake_hwnd) {
            ::PostMessageW(wake_hwnd, wm_trigger_overlay_, 0, 0);
          }
          result->Success(flutter::EncodableValue(wake_hwnd != nullptr));
          return;
        }

        if (call.method_name() == "bringToFront") {
          iris_wake::BringAppWindowToFront(GetHandle());
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "hideToTray") {
          HWND hwnd = GetHandle();
          if (hwnd) {
            ::ShowWindow(hwnd, SW_HIDE);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "quitApp") {
          force_quit_ = true;
          bool stop_agent = GetBoolArg(args_map, "stopWakeAgent", false);
          if (stop_agent) {
            HWND wake_hwnd = iris_wake::FindWakeAgentWindow();
            if (wake_hwnd) {
              ::PostMessageW(wake_hwnd, wm_stop_wake_, 0, 0);
            }
          }
          HWND hwnd = GetHandle();
          if (hwnd) {
            ::DestroyWindow(hwnd);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "setCaptureInProgress") {
          capture_active_ = GetBoolArg(args_map, "active", false);
          iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                   iris_wake::kRegCaptureActive,
                                   capture_active_ ? 1 : 0);
          HWND wake_hwnd = iris_wake::FindWakeAgentWindow();
          if (wake_hwnd) {
            ::PostMessageW(wake_hwnd, wm_sync_config_, 0, 0);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (call.method_name() == "getWakeStatus") {
          flutter::EncodableMap out;
          out[flutter::EncodableValue("agentRunning")] =
              flutter::EncodableValue(iris_wake::IsWakeAgentRunning());
          out[flutter::EncodableValue("autoStartEnabled")] =
              flutter::EncodableValue(iris_wake::IsRunAutoStartConfigured());
          out[flutter::EncodableValue("startedHidden")] =
              flutter::EncodableValue(start_hidden_);
          result->Success(flutter::EncodableValue(out));
          return;
        }

        result->NotImplemented();
      });
}

bool FlutterWindow::EnsureWakeAgentRunning() {
  if (iris_wake::IsWakeAgentRunning()) {
    return true;
  }

  std::wstring dir = iris_wake::GetCurrentExecutableDir();
  if (dir.empty()) return false;

  std::wstring agent_path = dir + L"\\iris_link_wake.exe";
  DWORD attrs = ::GetFileAttributesW(agent_path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES ||
      (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return false;
  }

  std::wstring cmd_line = L"\"" + agent_path + L"\"";
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW | STARTF_FORCEOFFFEEDBACK;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi = {};

  if (!::CreateProcessW(agent_path.c_str(), &cmd_line[0], nullptr, nullptr,
                        FALSE, 0, nullptr, dir.c_str(), &si, &pi)) {
    return false;
  }

  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return true;
}

void FlutterWindow::SyncWakeConfig(bool enabled, bool auto_start,
                                   bool hide_on_close, bool require_ctrl,
                                   bool spotlight_mode, int sweep_seconds) {
  wake_enabled_ = enabled;
  auto_start_ = auto_start;
  hide_on_close_ = hide_on_close;
  require_ctrl_ = require_ctrl;
  sweep_seconds_ = sweep_seconds <= 0
                       ? 0
                       : (sweep_seconds < 2 ? 2
                                            : (sweep_seconds > 12 ? 12 : sweep_seconds));

  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegWakeEnabled, enabled ? 1 : 0);
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegAutoStart, auto_start ? 1 : 0);
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegHideOnClose, hide_on_close ? 1 : 0);
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegRequireCtrl, require_ctrl ? 1 : 0);
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegSpotlightMode,
                           spotlight_mode ? 1 : 0);
  iris_wake::WriteRegDword(
      HKEY_CURRENT_USER, iris_wake::kRegSubKey, iris_wake::kRegSweepSeconds,
      static_cast<DWORD>(sweep_seconds <= 0
                             ? 0
                             : (sweep_seconds < 2 ? 2
                                                  : (sweep_seconds > 12 ? 12 : sweep_seconds))));

  std::wstring dir = iris_wake::GetCurrentExecutableDir();
  std::wstring agent_path =
      dir.empty() ? L"" : (dir + L"\\iris_link_wake.exe");
  bool has_agent_binary =
      !agent_path.empty() &&
      ::GetFileAttributesW(agent_path.c_str()) != INVALID_FILE_ATTRIBUTES;

  iris_wake::SetRunAutoStart(enabled && auto_start && has_agent_binary,
                             agent_path);

  if (enabled) {
    EnsureWakeAgentRunning();
    HWND wake_hwnd = iris_wake::FindWakeAgentWindow();
    if (wake_hwnd) {
      ::PostMessageW(wake_hwnd, wm_sync_config_, 0, 0);
    }
  } else {
    HWND wake_hwnd = iris_wake::FindWakeAgentWindow();
    if (wake_hwnd) {
      ::PostMessageW(wake_hwnd, wm_stop_wake_, 0, 0);
    }
  }

  UpdateFallbackHook();
}

void FlutterWindow::DispatchOrQueueIngest(const std::wstring& png_path) {
  if (png_path.empty()) return;
  if (dart_ready_ && wake_channel_) {
    flutter::EncodableMap payload;
    payload[flutter::EncodableValue("path")] =
        flutter::EncodableValue(Utf8FromUtf16(png_path.c_str()));
    wake_channel_->InvokeMethod(
        "onCaptureIngest",
        std::make_unique<flutter::EncodableValue>(payload));
  } else {
    queued_ingests_.push_back(png_path);
  }
}

LRESULT CALLBACK FlutterWindow::FallbackMouseProc(int n_code, WPARAM wparam,
                                                    LPARAM lparam) {
  FlutterWindow* self = g_active_window;
  if (self && n_code == HC_ACTION && wparam == WM_MOUSEMOVE &&
      (self->wake_enabled_ || self->auto_type_armed_)) {
    const bool ctrl_held = (::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
    const auto* ms = reinterpret_cast<const MSLLHOOKSTRUCT*>(lparam);
    if (!ms) {
      return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
    }

    const ULONGLONG now = ::GetTickCount64();
    if (self->auto_type_armed_ && !self->capture_active_ &&
        (!self->require_ctrl_ || !ctrl_held)) {
      if (self->fallback_type_detector_.AddSample(ms->pt.x, ms->pt.y, now,
                                                  self->dpi_scale_)) {
        self->auto_type_armed_ = false;
        HWND hwnd = self->GetHandle();
        if (hwnd) {
          ::PostMessageW(hwnd, kWmFallbackTypeTriggered, 0, 0);
        }
      }
      return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
    }

    self->fallback_type_detector_.Reset();
    if (!self->wake_enabled_ || (self->require_ctrl_ && !ctrl_held)) {
      self->fallback_detector_.Reset();
      return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
    }
    if (self->fallback_detector_.AddSample(ms->pt.x, ms->pt.y, now,
                                           self->dpi_scale_)) {
      if (self->capture_active_) {
        iris_capture::CancelActiveCaptureOverlay();
      } else {
        HWND hwnd = self->GetHandle();
        if (hwnd) {
          ::PostMessageW(hwnd, kWmFallbackWakeTriggered, 0, 0);
        }
      }
    }
  }
  return ::CallNextHookEx(nullptr, n_code, wparam, lparam);
}

void FlutterWindow::UpdateFallbackHook() {
  bool need_fallback =
      (wake_enabled_ || auto_type_armed_) && !iris_wake::IsWakeAgentRunning();
  if (need_fallback && !fallback_mouse_hook_) {
    fallback_detector_.Reset();
    fallback_type_detector_.Reset();
    fallback_mouse_hook_ = ::SetWindowsHookExW(
        WH_MOUSE_LL, FallbackMouseProc, ::GetModuleHandleW(nullptr), 0);
  } else if (!need_fallback && fallback_mouse_hook_) {
    ::UnhookWindowsHookEx(fallback_mouse_hook_);
    fallback_mouse_hook_ = nullptr;
    fallback_detector_.Reset();
    fallback_type_detector_.Reset();
  }
}

void FlutterWindow::OnDestroy() {
  if (g_active_window == this) {
    g_active_window = nullptr;
  }
  if (fallback_mouse_hook_) {
    ::UnhookWindowsHookEx(fallback_mouse_hook_);
    fallback_mouse_hook_ = nullptr;
  }
  HWND hwnd = GetHandle();
  if (hwnd) {
    ::RemovePropW(hwnd, iris_wake::kAppWindowPropName);
  }
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegCaptureActive, 0);
  iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                           iris_wake::kRegAutoTypeArmed, 0);

  iris_typer::StopTyping();
  iris_ai::ShutdownPopup();
  if (wake_channel_) {
    wake_channel_->SetMethodCallHandler(nullptr);
    wake_channel_.reset();
  }

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message == WM_CLOSE && !force_quit_ && hide_on_close_ &&
      iris_wake::IsWakeAgentRunning()) {
    ::ShowWindow(hwnd, SW_HIDE);
    return 0;
  }

  if (wm_quit_all_ != 0 && message == wm_quit_all_) {
    force_quit_ = true;
    ::DestroyWindow(hwnd);
    return 0;
  }

  if (message == WM_COPYDATA) {
    const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
    if (cds && cds->dwData == iris_wake::kCopyDataIngestPng && cds->lpData &&
        cds->cbData >= sizeof(wchar_t)) {
      const auto* raw = reinterpret_cast<const wchar_t*>(cds->lpData);
      size_t max_chars = cds->cbData / sizeof(wchar_t);
      std::wstring path(raw, wcsnlen(raw, max_chars));
      DispatchOrQueueIngest(path);
      return TRUE;
    }
  }

  if (message == kWmWinRtOcrDone) {
    UINT_PTR req_id = static_cast<UINT_PTR>(wparam);
    PendingOcrCompletion item;
    bool found = false;
    {
      std::lock_guard<std::mutex> lock(ocr_mutex_);
      auto it = completed_ocr_.find(req_id);
      if (it != completed_ocr_.end()) {
        item = std::move(it->second);
        completed_ocr_.erase(it);
        found = true;
      }
    }
    if (found && item.result) {
      flutter::EncodableMap map;
      map[flutter::EncodableValue("success")] =
          flutter::EncodableValue(item.output.success);
      map[flutter::EncodableValue("error")] =
          flutter::EncodableValue(item.output.error);
      map[flutter::EncodableValue("languageTag")] =
          flutter::EncodableValue(item.output.language_tag);
      map[flutter::EncodableValue("fullText")] =
          flutter::EncodableValue(item.output.full_text);

      flutter::EncodableList lines_list;
      for (const auto& line : item.output.lines) {
        flutter::EncodableMap line_map;
        line_map[flutter::EncodableValue("text")] =
            flutter::EncodableValue(line.text);
        line_map[flutter::EncodableValue("left")] =
            flutter::EncodableValue(line.left);
        line_map[flutter::EncodableValue("top")] =
            flutter::EncodableValue(line.top);
        line_map[flutter::EncodableValue("height")] =
            flutter::EncodableValue(line.height);

        flutter::EncodableList words_list;
        for (const auto& w : line.words) {
          flutter::EncodableMap wm;
          wm[flutter::EncodableValue("text")] = flutter::EncodableValue(w.text);
          wm[flutter::EncodableValue("left")] = flutter::EncodableValue(w.left);
          wm[flutter::EncodableValue("top")] = flutter::EncodableValue(w.top);
          wm[flutter::EncodableValue("height")] =
              flutter::EncodableValue(w.height);
          words_list.push_back(flutter::EncodableValue(wm));
        }
        line_map[flutter::EncodableValue("words")] =
            flutter::EncodableValue(words_list);
        lines_list.push_back(flutter::EncodableValue(line_map));
      }
      map[flutter::EncodableValue("lines")] =
          flutter::EncodableValue(lines_list);
      item.result->Success(flutter::EncodableValue(map));
    }
    return 0;
  }

  // Fallback in-process wiggle when wake agent isn't present: show glow box
  // selector WITHOUT pulling main window to the front!
  if (message == kWmFallbackWakeTriggered) {
    if (!capture_active_) {
      capture_active_ = true;
      const std::wstring out_png =
          iris_capture::GenerateCapturePngPath(L"wiggle_");
      const bool ok = iris_capture::RunScreenEdgeBoxCapture(
          ::GetModuleHandleW(nullptr), out_png, 0,
          L"IRIS Link  ·  Drag box to OCR & send to mobile  ·  Esc / Right-Click to cancel");
      capture_active_ = false;
      fallback_detector_.Reset();
      if (ok) {
        iris_capture::ShowFloatingCaptureToast(
            ::GetModuleHandleW(nullptr), L"Region captured",
            L"Running OCR & syncing to mobile…", true);
        DispatchOrQueueIngest(out_png);
      }
    }
    return 0;
  }

  if ((wm_trigger_auto_type_ != 0 && message == wm_trigger_auto_type_) ||
      message == kWmFallbackTypeTriggered) {
    auto_type_armed_ = false;
    fallback_type_detector_.Reset();
    iris_wake::WriteRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                             iris_wake::kRegAutoTypeArmed, 0);
    UpdateFallbackHook();
    if (wake_channel_) {
      wake_channel_->InvokeMethod("onRemoteAutoTypeWiggle", nullptr);
    }
    return 0;
  }

  if (message == kWmTypingDone) {
    const int typed_chars = static_cast<int>(wparam);
    const bool cancelled = (lparam != 0);
    if (wake_channel_) {
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("typedChars")] =
          flutter::EncodableValue(typed_chars);
      payload[flutter::EncodableValue("cancelled")] =
          flutter::EncodableValue(cancelled);
      wake_channel_->InvokeMethod(
          "onTypingDone", std::make_unique<flutter::EncodableValue>(payload));
    }
    return 0;
  }

  if ((wm_show_main_ != 0 && message == wm_show_main_) ||
      (wm_wake_activate_ != 0 && message == wm_wake_activate_) ||
      (wm_focus_only_ != 0 && message == wm_focus_only_)) {
    iris_wake::BringAppWindowToFront(hwnd);
    if (flutter_controller_ && flutter_controller_->view()) {
      ::SetFocus(flutter_controller_->view()->GetNativeWindow());
    }
    if (wm_wake_activate_ != 0 && message == wm_wake_activate_ &&
        wake_channel_) {
      wake_channel_->InvokeMethod("onWakeTriggered", nullptr);
    }
    return 0;
  }

  if (wm_config_sync_ != 0 && message == wm_config_sync_) {
    bool reg_enabled =
        iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                iris_wake::kRegWakeEnabled, 1) != 0;
    bool reg_auto = iris_wake::IsRunAutoStartConfigured();
    bool reg_require_ctrl =
        iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                iris_wake::kRegRequireCtrl, 1) != 0;
    bool reg_spotlight =
        iris_wake::ReadRegDword(HKEY_CURRENT_USER, iris_wake::kRegSubKey,
                                iris_wake::kRegSpotlightMode, 0) != 0;
    wake_enabled_ = reg_enabled;
    auto_start_ = reg_auto;
    require_ctrl_ = reg_require_ctrl;
    UpdateFallbackHook();
    if (wake_channel_) {
      flutter::EncodableMap map;
      map[flutter::EncodableValue("enabled")] =
          flutter::EncodableValue(reg_enabled);
      map[flutter::EncodableValue("autoStart")] =
          flutter::EncodableValue(reg_auto);
      map[flutter::EncodableValue("requireCtrl")] =
          flutter::EncodableValue(reg_require_ctrl);
      map[flutter::EncodableValue("spotlightMode")] =
          flutter::EncodableValue(reg_spotlight);
      wake_channel_->InvokeMethod(
          "onExternalConfigChanged",
          std::make_unique<flutter::EncodableValue>(map));
    }
    return 0;
  }

  switch (message) {
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
      dpi_scale_ = iris_wake::QuerySystemDpiScale();
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
