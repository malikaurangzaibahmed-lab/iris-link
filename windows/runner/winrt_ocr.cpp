#include "winrt_ocr.h"

#include <windows.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>

#include <algorithm>
#include <cmath>

namespace iris_ocr {

namespace {

std::string HStringToUtf8(winrt::hstring const& hstr) {
  if (hstr.empty()) return std::string();
  int len = ::WideCharToMultiByte(CP_UTF8, 0, hstr.c_str(),
                                  static_cast<int>(hstr.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (len <= 0) return std::string();
  std::string out(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, hstr.c_str(),
                        static_cast<int>(hstr.size()), out.data(), len,
                        nullptr, nullptr);
  return out;
}

}  // namespace

WinRtOcrOutput RunWinRtOcrOnFile(const std::wstring& file_path) {
  WinRtOcrOutput result;

  bool initialized_com = false;
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    initialized_com = true;
  } catch (winrt::hresult_error const& err) {
    // RPC_E_CHANGED_MODE means apartment is already initialized on this thread.
    if (err.code() != HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS) &&
        err.code() != RPC_E_CHANGED_MODE) {
      result.error = HStringToUtf8(err.message());
      return result;
    }
  } catch (...) {
    result.error = "Failed to initialize Windows Runtime OCR apartment.";
    return result;
  }

  try {
    using namespace winrt::Windows::Globalization;
    using namespace winrt::Windows::Graphics::Imaging;
    using namespace winrt::Windows::Media::Ocr;
    using namespace winrt::Windows::Storage;
    using namespace winrt::Windows::Storage::Streams;

    auto file = StorageFile::GetFileFromPathAsync(file_path).get();
    auto stream = file.OpenAsync(FileAccessMode::Read).get();
    auto decoder = BitmapDecoder::CreateAsync(stream).get();

    const uint32_t orig_w = decoder.PixelWidth();
    const uint32_t orig_h = decoder.PixelHeight();

    SoftwareBitmap bitmap{nullptr};
    if (orig_w > 0 && orig_h > 0 && (orig_w < 160 || orig_h < 80)) {
      BitmapTransform transform;
      uint32_t scale = (std::max)(2u, (std::min)(4u, 320u / (std::max)(orig_w, 1u)));
      transform.ScaledWidth(orig_w * scale);
      transform.ScaledHeight(orig_h * scale);
      transform.InterpolationMode(BitmapInterpolationMode::Fant);
      bitmap = decoder
                   .GetSoftwareBitmapAsync(
                       BitmapPixelFormat::Bgra8,
                       BitmapAlphaMode::Premultiplied, transform,
                       ExifOrientationMode::RespectExifOrientation,
                       ColorManagementMode::DoNotColorManage)
                   .get();
    } else {
      bitmap = decoder
                   .GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
                                           BitmapAlphaMode::Premultiplied)
                   .get();
    }

    OcrEngine engine = OcrEngine::TryCreateFromUserProfileLanguages();
    if (!engine) {
      Language en_us(L"en-US");
      if (OcrEngine::IsLanguageSupported(en_us)) {
        engine = OcrEngine::TryCreateFromLanguage(en_us);
      }
    }
    if (!engine) {
      auto langs = OcrEngine::AvailableRecognizerLanguages();
      if (langs.Size() > 0) {
        engine = OcrEngine::TryCreateFromLanguage(langs.GetAt(0));
      }
    }
    if (!engine) {
      result.error =
          "No Windows OCR language pack is installed on this system.";
      if (initialized_com) winrt::uninit_apartment();
      return result;
    }

    result.language_tag = HStringToUtf8(engine.RecognizerLanguage().LanguageTag());

    auto ocr_result = engine.RecognizeAsync(bitmap).get();
    for (auto const& line : ocr_result.Lines()) {
      WinRtOcrLine out_line;
      out_line.text = HStringToUtf8(line.Text());

      int min_left = 0;
      int min_top = 0;
      int max_height = 0;
      bool first = true;

      for (auto const& word : line.Words()) {
        auto rect = word.BoundingRect();
        WinRtOcrWord w;
        w.text = HStringToUtf8(word.Text());
        w.left = static_cast<int>(std::lround(rect.X));
        w.top = static_cast<int>(std::lround(rect.Y));
        w.height = static_cast<int>(std::lround(rect.Height));
        if (first) {
          min_left = w.left;
          min_top = w.top;
          max_height = w.height;
          first = false;
        } else {
          min_left = (std::min)(min_left, w.left);
          min_top = (std::min)(min_top, w.top);
          max_height = (std::max)(max_height, w.height);
        }
        out_line.words.push_back(std::move(w));
      }

      out_line.left = min_left;
      out_line.top = min_top;
      out_line.height = max_height > 0 ? max_height : 18;
      if (!out_line.text.empty()) {
        result.lines.push_back(std::move(out_line));
      }
    }

    std::sort(result.lines.begin(), result.lines.end(),
              [](WinRtOcrLine const& a, WinRtOcrLine const& b) {
                if (std::abs(a.top - b.top) <= 10) {
                  return a.left < b.left;
                }
                return a.top < b.top;
              });

    std::string combined;
    for (size_t i = 0; i < result.lines.size(); ++i) {
      if (i > 0) {
        auto const& prev = result.lines[i - 1];
        int gap = result.lines[i].top - (prev.top + prev.height);
        combined += (gap > static_cast<int>(prev.height * 0.9)) ? "\n\n" : "\n";
      }
      combined += result.lines[i].text;
    }

    result.full_text = std::move(combined);
    result.success = true;
  } catch (winrt::hresult_error const& err) {
    result.error = HStringToUtf8(err.message());
    result.success = false;
  } catch (...) {
    result.error = "Unexpected Windows OCR error.";
    result.success = false;
  }

  if (initialized_com) {
    winrt::uninit_apartment();
  }
  return result;
}

}  // namespace iris_ocr
