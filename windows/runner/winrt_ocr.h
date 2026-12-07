#ifndef RUNNER_WINRT_OCR_H_
#define RUNNER_WINRT_OCR_H_

#include <string>
#include <vector>

namespace iris_ocr {

struct WinRtOcrWord {
  std::string text;
  int left = 0;
  int top = 0;
  int height = 0;
};

struct WinRtOcrLine {
  std::string text;
  int left = 0;
  int top = 0;
  int height = 0;
  std::vector<WinRtOcrWord> words;
};

struct WinRtOcrOutput {
  bool success = false;
  std::string error;
  std::string language_tag;
  std::string full_text;
  std::vector<WinRtOcrLine> lines;
};

// Runs built-in Windows 10/11 WinRT OCR on an image file.
// Safe to invoke from a background worker thread (initializes MTA if needed).
WinRtOcrOutput RunWinRtOcrOnFile(const std::wstring& file_path);

}  // namespace iris_ocr

#endif  // RUNNER_WINRT_OCR_H_
