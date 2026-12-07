#ifndef RUNNER_AI_POPUP_H_
#define RUNNER_AI_POPUP_H_

#include <windows.h>

#include <string>

namespace iris_ai {

struct AiPopupConfig {
  std::wstring url = L"https://chatgpt.com/";
  std::wstring preset_prompt = L"Answer only";
  bool auto_submit = true;
  bool exclude_from_capture = true;
  bool dark_mode = true;
  bool persist_session = true;
};

// Shows the non-focus-stealing WebView2 AI popup near the bottom-right corner
// with an isolated InPrivate guest session, auto-pastes |png_path| (or falls
// back to |ocr_text| if uploads are unavailable on the provider), inserts
// |config.preset_prompt|, and optionally submits cleanly.
void ShowWithCapture(HINSTANCE instance,
                     const std::wstring& png_path,
                     const std::wstring& ocr_text,
                     const AiPopupConfig& config);

// Opens (or brings into view without stealing focus) the isolated guest popup.
void OpenStandalone(HINSTANCE instance, const AiPopupConfig& config);

// Hides the popup without closing the warmed WebView2 guest instance.
void HidePopup();

// Updates appearance / URL / auto-submit config if open or queued.
void ApplyConfig(const AiPopupConfig& config);

// Recreates the WebView2 controller with a fresh InPrivate profile name so any
// temporary session state is wiped immediately.
void ResetGuestSession();

// Re-attempts pasting the latest captured image + preset prompt.
void TriggerRepaste();

// Returns true if the popup window currently exists and is visible.
bool IsVisible();

// Releases WebView2 controller, environment, and popup window on app exit.
void ShutdownPopup();

}  // namespace iris_ai

#endif  // RUNNER_AI_POPUP_H_
