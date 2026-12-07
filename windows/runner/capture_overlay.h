#ifndef RUNNER_CAPTURE_OVERLAY_H_
#define RUNNER_CAPTURE_OVERLAY_H_

#include <windows.h>

#include <string>

namespace iris_capture {

// Initializes GDI+ for the lifetime of the scope.
class GdiplusScope {
 public:
  GdiplusScope();
  ~GdiplusScope();
  GdiplusScope(const GdiplusScope&) = delete;
  GdiplusScope& operator=(const GdiplusScope&) = delete;
  bool IsValid() const { return valid_; }

 private:
  ULONG_PTR token_ = 0;
  bool valid_ = false;
};

// Ensures %LOCALAPPDATA%\iris_link\captures exists and returns its path.
std::wstring GetCapturesDirectory();

// Generates a unique PNG file path inside the captures directory.
std::wstring GenerateCapturePngPath(const wchar_t* prefix = L"");

// Shows the glowing-edge box selector overlay and outputs the physical virtual
// screen rectangle without capturing yet. Sets |out_shift_held| if Shift was
// held while selecting.
bool SelectScreenBox(HINSTANCE instance,
                     RECT* out_rect,
                     bool* out_shift_held = nullptr,
                     const std::wstring& hint_text = L"");

// Captures a virtual screen rectangle directly to PNG via BitBlt.
bool CaptureDesktopRectToPngFile(const RECT& rect, const std::wstring& out_path);

// Shows a full-virtual-screen glowing-edge overlay with crosshair box selector
// and immediately captures the selected box (with optional hover delay) to PNG.
bool RunScreenEdgeBoxCapture(HINSTANCE instance,
                             const std::wstring& out_path,
                             int hover_delay_ms = 0,
                             const std::wstring& hint_text = L"");

// Keeps the selected box click-through while recording frames as the user sweeps
// their cursor across a spotlight-masked region, compositing revealed pixels in
// real time into a single complete image and saving to |out_path|.
bool RunSpotlightSweepCapture(HINSTANCE instance,
                              const RECT& rect,
                              int duration_ms,
                              const std::wstring& out_path);

// Applies noise-aware 2x bicubic upscale + grayscale contrast normalization
// directly in native GDI+ (~5ms, no PowerShell).
bool PreprocessImageGdiPlus(const std::wstring& input_path,
                            const std::wstring& output_path);

// Shows a sleek, non-focus-stealing bottom-right toast pill (auto-closes).
void ShowFloatingCaptureToast(HINSTANCE instance,
                              const std::wstring& title,
                              const std::wstring& subtitle,
                              bool is_accent = true);

// Cancels any open box-selector glow overlay or sweep window (non-blocking).
void CancelActiveCaptureOverlay();

}  // namespace iris_capture

#endif  // RUNNER_CAPTURE_OVERLAY_H_
