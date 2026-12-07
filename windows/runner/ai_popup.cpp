#include "ai_popup.h"

#include <dwmapi.h>
#include <gdiplus.h>
#include <objbase.h>
#include <shlobj.h>
#include <windowsx.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

#include "capture_overlay.h"
#include "resource.h"
#include "wake_common.h"
#include "webview2/WebView2.h"

namespace iris_ai {

namespace {

constexpr const wchar_t kPopupClassName[] = L"IRIS_LINK_AI_POPUP_WINDOW";
constexpr UINT kWmDeferredInject = WM_APP + 61;
constexpr UINT kWmPointerActivate = 0x024B;
constexpr LRESULT kPaNoActivate = 3;
constexpr DWORD kWdaNone = 0x00000000;
constexpr DWORD kWdaExcludeFromCapture = 0x00000011;
constexpr UINT_PTR kInjectRetryTimerId = 41;

enum class HeaderButtonId {
  kNone = 0,
  kProvider,
  kSessionMode,
  kPastePic,
  kPasteOcr,
  kAutoSend,
  kInteract,
  kStealth,
  kNewGuest,
  kClose,
};

struct HeaderButtonRect {
  HeaderButtonId id = HeaderButtonId::kNone;
  RECT rect = {};
  std::wstring label;
};

struct ProviderPreset {
  const wchar_t *short_name;
  const wchar_t *url;
};

constexpr ProviderPreset kProviders[] = {
    {L"ChatGPT", L"https://chatgpt.com/"},
    {L"Gemini", L"https://gemini.google.com/"},
    {L"Duck.ai", L"https://duck.ai/"},
    {L"Copilot", L"https://copilot.microsoft.com/"},
    {L"Perplexity", L"https://www.perplexity.ai/"},
};

using FnCreateCoreWebView2EnvironmentWithOptions = HRESULT(STDAPICALLTYPE *)(
    PCWSTR browserExecutableFolder, PCWSTR userDataFolder,
    ICoreWebView2EnvironmentOptions *environmentOptions,
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler
        *environmentCreatedHandler);

HINSTANCE g_instance = nullptr;
HMODULE g_loader_dll = nullptr;
FnCreateCoreWebView2EnvironmentWithOptions g_create_env_fn = nullptr;

HWND g_hwnd = nullptr;
bool g_class_registered = false;
double g_dpi_scale = 1.0;

ICoreWebView2Environment *g_env = nullptr;
ICoreWebView2Controller *g_controller = nullptr;
ICoreWebView2 *g_webview = nullptr;

AiPopupConfig g_config;
std::wstring g_loaded_url;
std::wstring g_last_png_path;
std::wstring g_last_ocr_text;
std::string g_last_png_base64;
std::wstring g_status_text = L"Guest session ready";

bool g_webview_initializing = false;
bool g_navigation_ready = false;
bool g_pending_inject = false;
bool g_pending_ocr_only = false;
bool g_active_profile_persistent = true;
bool g_session_dirty = false;
bool g_allow_interact = false;
int g_guest_gen = 1;
int g_provider_idx = 0;

std::vector<HeaderButtonRect> g_buttons;
HeaderButtonId g_hover_btn = HeaderButtonId::kNone;
bool g_tracking_mouse = false;
bool g_dragging = false;
POINT g_drag_offset = {};

template <typename T> void SafeRelease(T *&ptr) {
  if (ptr) {
    ptr->Release();
    ptr = nullptr;
  }
}

int ScalePx(int dp) {
  return static_cast<int>(std::lround(static_cast<double>(dp) * g_dpi_scale));
}

void RefreshDpiScale(HWND hwnd) {
  double s = iris_wake::QuerySystemDpiScale();
  HMONITOR mon =
      hwnd ? ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST) : nullptr;
  if (mon) {
    // Adjust if current monitor DPI differs from primary screen DPI.
    HMODULE shcore = ::GetModuleHandleW(L"shcore.dll");
    if (!shcore)
      shcore = ::LoadLibraryW(L"shcore.dll");
    if (shcore) {
      using FnGetDpiForMonitor =
          HRESULT(WINAPI *)(HMONITOR, int, UINT *, UINT *);
      auto fn = reinterpret_cast<FnGetDpiForMonitor>(
          ::GetProcAddress(shcore, "GetDpiForMonitor"));
      if (fn) {
        UINT dx = 96;
        UINT dy = 96;
        if (SUCCEEDED(fn(mon, 0, &dx, &dy)) && dx > 0) {
          s = static_cast<double>(dx) / 96.0;
        }
      }
    }
  }
  g_dpi_scale = (std::max)(1.0, (std::min)(s, 3.0));
}

std::wstring GetGuestUserDataDir() {
  wchar_t local_app[MAX_PATH] = {};
  if (SUCCEEDED(::SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr,
                                   SHGFP_TYPE_CURRENT, local_app))) {
    std::wstring dir = std::wstring(local_app) + L"\\iris_link";
    ::CreateDirectoryW(dir.c_str(), nullptr);
    dir += L"\\webview_guest";
    ::CreateDirectoryW(dir.c_str(), nullptr);
    return dir;
  }
  wchar_t temp[MAX_PATH] = {};
  DWORD len = ::GetTempPathW(MAX_PATH, temp);
  std::wstring dir(temp, len);
  if (!dir.empty() && dir.back() != L'\\')
    dir += L'\\';
  dir += L"iris_link_webview_guest";
  ::CreateDirectoryW(dir.c_str(), nullptr);
  return dir;
}

bool EnsureWebViewLoader() {
  if (g_create_env_fn)
    return true;
  if (!g_loader_dll) {
    std::wstring exe_dir = iris_wake::GetCurrentExecutableDir();
    if (!exe_dir.empty()) {
      std::wstring sibling = exe_dir + L"\\WebView2Loader.dll";
      g_loader_dll = ::LoadLibraryW(sibling.c_str());
    }
    if (!g_loader_dll) {
      g_loader_dll = ::LoadLibraryW(L"WebView2Loader.dll");
    }
  }
  if (!g_loader_dll)
    return false;
  g_create_env_fn =
      reinterpret_cast<FnCreateCoreWebView2EnvironmentWithOptions>(
          ::GetProcAddress(g_loader_dll,
                           "CreateCoreWebView2EnvironmentWithOptions"));
  return g_create_env_fn != nullptr;
}

std::string Utf8FromUtf16(const std::wstring &w) {
  if (w.empty())
    return std::string();
  int len =
      ::WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                            nullptr, 0, nullptr, nullptr);
  if (len <= 0)
    return std::string();
  std::string out(static_cast<size_t>(len), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                        &out[0], len, nullptr, nullptr);
  return out;
}

std::wstring Utf16FromUtf8(const std::string &utf8) {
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

std::string Base64Encode(const std::vector<uint8_t> &data) {
  static constexpr char kTable[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string out;
  out.reserve(((data.size() + 2) / 3) * 4);
  for (size_t i = 0; i < data.size(); i += 3) {
    uint32_t b0 = data[i];
    uint32_t b1 = (i + 1 < data.size()) ? data[i + 1] : 0;
    uint32_t b2 = (i + 2 < data.size()) ? data[i + 2] : 0;
    uint32_t triple = (b0 << 16) | (b1 << 8) | b2;
    out.push_back(kTable[(triple >> 18) & 0x3F]);
    out.push_back(kTable[(triple >> 12) & 0x3F]);
    out.push_back((i + 1 < data.size()) ? kTable[(triple >> 6) & 0x3F] : '=');
    out.push_back((i + 2 < data.size()) ? kTable[triple & 0x3F] : '=');
  }
  return out;
}

std::string ReadPngFileBase64(const std::wstring &path) {
  if (path.empty())
    return std::string();
  HANDLE h = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE)
    return std::string();

  LARGE_INTEGER size = {};
  if (!::GetFileSizeEx(h, &size) || size.QuadPart <= 0 ||
      size.QuadPart > 24LL * 1024LL * 1024LL) {
    ::CloseHandle(h);
    return std::string();
  }

  std::vector<uint8_t> bytes(static_cast<size_t>(size.QuadPart));
  DWORD total_read = 0;
  while (total_read < bytes.size()) {
    DWORD chunk = 0;
    if (!::ReadFile(h, bytes.data() + total_read,
                    static_cast<DWORD>(bytes.size() - total_read), &chunk,
                    nullptr) ||
        chunk == 0) {
      break;
    }
    total_read += chunk;
  }
  ::CloseHandle(h);
  if (total_read == 0)
    return std::string();
  bytes.resize(total_read);
  return Base64Encode(bytes);
}

void CopyPngFileToClipboard(const std::wstring &path) {
  if (path.empty())
    return;
  iris_capture::GdiplusScope gdip;

  std::vector<uint8_t> raw_png;
  HANDLE h = ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h != INVALID_HANDLE_VALUE) {
    LARGE_INTEGER sz = {};
    if (::GetFileSizeEx(h, &sz) && sz.QuadPart > 0 &&
        sz.QuadPart <= 24LL * 1024LL * 1024LL) {
      raw_png.resize(static_cast<size_t>(sz.QuadPart));
      DWORD rd = 0;
      if (!::ReadFile(h, raw_png.data(), static_cast<DWORD>(raw_png.size()),
                      &rd, nullptr) ||
          rd == 0) {
        raw_png.clear();
      } else {
        raw_png.resize(rd);
      }
    }
    ::CloseHandle(h);
  }

  HGLOBAL h_dib = nullptr;
  if (gdip.IsValid()) {
    Gdiplus::Bitmap *bmp = Gdiplus::Bitmap::FromFile(path.c_str(), FALSE);
    if (bmp && bmp->GetLastStatus() == Gdiplus::Ok) {
      const UINT bw = bmp->GetWidth();
      const UINT bh = bmp->GetHeight();
      if (bw > 0 && bh > 0 && bw <= 8192 && bh <= 8192) {
        Gdiplus::Rect lock_rc(0, 0, static_cast<INT>(bw), static_cast<INT>(bh));
        Gdiplus::BitmapData bd = {};
        if (bmp->LockBits(&lock_rc, Gdiplus::ImageLockModeRead,
                          PixelFormat24bppRGB, &bd) == Gdiplus::Ok) {
          const size_t dst_stride = ((static_cast<size_t>(bw) * 3 + 3) / 4) * 4;
          const size_t img_bytes = dst_stride * static_cast<size_t>(bh);
          const size_t total = sizeof(BITMAPINFOHEADER) + img_bytes;
          h_dib = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, total);
          if (h_dib) {
            BYTE *ptr = static_cast<BYTE *>(::GlobalLock(h_dib));
            if (ptr) {
              auto *bih = reinterpret_cast<BITMAPINFOHEADER *>(ptr);
              bih->biSize = sizeof(BITMAPINFOHEADER);
              bih->biWidth = static_cast<LONG>(bw);
              bih->biHeight = static_cast<LONG>(bh); // bottom-up
              bih->biPlanes = 1;
              bih->biBitCount = 24;
              bih->biCompression = BI_RGB;
              bih->biSizeImage = static_cast<DWORD>(img_bytes);

              BYTE *dst_pixels = ptr + sizeof(BITMAPINFOHEADER);
              const BYTE *src_base = static_cast<const BYTE *>(bd.Scan0);
              for (UINT y = 0; y < bh; ++y) {
                const BYTE *src_row =
                    src_base + static_cast<ptrdiff_t>(y) * bd.Stride;
                BYTE *dst_row =
                    dst_pixels + static_cast<size_t>(bh - 1 - y) * dst_stride;
                ::memcpy(dst_row, src_row, static_cast<size_t>(bw) * 3);
              }
              ::GlobalUnlock(h_dib);
            } else {
              ::GlobalFree(h_dib);
              h_dib = nullptr;
            }
          }
          bmp->UnlockBits(&bd);
        }
      }
    }
    delete bmp;
  }

  HGLOBAL h_png = nullptr;
  if (!raw_png.empty()) {
    h_png = ::GlobalAlloc(GMEM_MOVEABLE, raw_png.size());
    if (h_png) {
      void *p = ::GlobalLock(h_png);
      if (p) {
        ::memcpy(p, raw_png.data(), raw_png.size());
        ::GlobalUnlock(h_png);
      } else {
        ::GlobalFree(h_png);
        h_png = nullptr;
      }
    }
  }

  if (!h_dib && !h_png)
    return;

  if (::OpenClipboard(g_hwnd)) {
    ::EmptyClipboard();
    if (h_png) {
      const UINT png_fmt = ::RegisterClipboardFormatW(L"PNG");
      if (png_fmt == 0 || !::SetClipboardData(png_fmt, h_png)) {
        ::GlobalFree(h_png);
      }
    }
    if (h_dib) {
      if (!::SetClipboardData(CF_DIB, h_dib)) {
        ::GlobalFree(h_dib);
      }
    }
    ::CloseClipboard();
  } else {
    if (h_png)
      ::GlobalFree(h_png);
    if (h_dib)
      ::GlobalFree(h_dib);
  }
}

std::wstring EscapeForJsLiteral(const std::wstring &s) {
  std::wstring out;
  out.reserve(s.size() + 16);
  for (wchar_t ch : s) {
    switch (ch) {
    case L'\\':
      out += L"\\\\";
      break;
    case L'"':
      out += L"\\\"";
      break;
    case L'\'':
      out += L"\\'";
      break;
    case L'\n':
      out += L"\\n";
      break;
    case L'\r':
      out += L"\\r";
      break;
    case L'\t':
      out += L"\\t";
      break;
    case L'<':
      out += L"\\x3C";
      break;
    case L'>':
      out += L"\\x3E";
      break;
    default:
      if (ch < 0x20) {
        out.push_back(L' ');
      } else if (ch >= 0x80) {
        wchar_t buf[8] = {};
        ::swprintf_s(buf, L"\\u%04X", static_cast<unsigned int>(ch));
        out += buf;
      } else {
        out.push_back(ch);
      }
      break;
    }
  }
  return out;
}

int DetectProviderIndex(const std::wstring &url) {
  for (int i = 0; i < static_cast<int>(std::size(kProviders)); ++i) {
    if (url.find(L"gemini.google.com") != std::wstring::npos && i == 1)
      return 1;
    if (url.find(L"duck.ai") != std::wstring::npos && i == 2)
      return 2;
    if (url.find(L"copilot.microsoft.com") != std::wstring::npos && i == 3) {
      return 3;
    }
    if (url.find(L"perplexity.ai") != std::wstring::npos && i == 4)
      return 4;
    if (url.find(L"chatgpt.com") != std::wstring::npos && i == 0)
      return 0;
  }
  return g_provider_idx;
}

std::wstring ResolveEffectiveUrl(const std::wstring &raw_url,
                                 bool persist_session) {
  std::wstring url =
      raw_url.empty() ? std::wstring(kProviders[0].url) : raw_url;
  if (url.find(L"chatgpt.com") != std::wstring::npos) {
    return persist_session ? L"https://chatgpt.com/"
                           : L"https://chatgpt.com/?temporary-chat=true";
  }
  return url;
}

void SetWindowAllowActivate(bool allow) {
  g_allow_interact = allow;
  if (!g_hwnd || !::IsWindow(g_hwnd))
    return;
  LONG_PTR ex = ::GetWindowLongPtrW(g_hwnd, GWL_EXSTYLE);
  if (allow) {
    ex &= ~static_cast<LONG_PTR>(WS_EX_NOACTIVATE);
  } else {
    ex |= static_cast<LONG_PTR>(WS_EX_NOACTIVATE);
  }
  ::SetWindowLongPtrW(g_hwnd, GWL_EXSTYLE, ex);
  ::SetWindowPos(
      g_hwnd, HWND_TOPMOST, 0, 0, 0, 0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED |
          (allow ? 0 : SWP_NOACTIVATE));
  if (allow) {
    ::SetForegroundWindow(g_hwnd);
    if (g_controller) {
      g_controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    }
  }
  ::InvalidateRect(g_hwnd, nullptr, FALSE);
}

void ApplyDisplayAffinity() {
  if (!g_hwnd || !::IsWindow(g_hwnd))
    return;
  ::SetWindowDisplayAffinity(g_hwnd, g_config.exclude_from_capture
                                         ? kWdaExcludeFromCapture
                                         : kWdaNone);
}

void ApplyColorSchemeToWebView() {
  if (!g_webview)
    return;
  ICoreWebView2_13 *wv13 = nullptr;
  if (SUCCEEDED(g_webview->QueryInterface(__uuidof(ICoreWebView2_13),
                                          reinterpret_cast<void **>(&wv13))) &&
      wv13) {
    ICoreWebView2Profile *profile = nullptr;
    if (SUCCEEDED(wv13->get_Profile(&profile)) && profile) {
      profile->put_PreferredColorScheme(
          g_config.dark_mode ? COREWEBVIEW2_PREFERRED_COLOR_SCHEME_DARK
                             : COREWEBVIEW2_PREFERRED_COLOR_SCHEME_LIGHT);
      profile->Release();
    }
    wv13->Release();
  }
}

void UpdateWebViewBounds() {
  if (!g_hwnd || !g_controller)
    return;
  RECT rc = {};
  ::GetClientRect(g_hwnd, &rc);
  const int header_h = ScalePx(44);
  const int footer_h = ScalePx(24);
  RECT bounds = {
      1, header_h, (std::max)(2L, rc.right - 1),
      (std::max)(static_cast<LONG>(header_h + 2), rc.bottom - footer_h)};
  g_controller->put_Bounds(bounds);
}

void UpdateStatus(const std::wstring &status) {
  g_status_text = status;
  if (g_hwnd && ::IsWindow(g_hwnd)) {
    RECT rc = {};
    ::GetClientRect(g_hwnd, &rc);
    const int footer_h = ScalePx(24);
    RECT ftr = {0, (std::max)(0L, rc.bottom - footer_h - 2), rc.right,
                rc.bottom};
    ::InvalidateRect(g_hwnd, &ftr, FALSE);
    RECT hdr = {0, 0, rc.right, ScalePx(44)};
    ::InvalidateRect(g_hwnd, &hdr, FALSE);
  }
}

void AddRoundRectPath(Gdiplus::GraphicsPath &path, float x, float y, float w,
                      float h, float r) {
  const float d = r * 2.0f;
  path.Reset();
  path.AddArc(x, y, d, d, 180.0f, 90.0f);
  path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

void LayoutHeaderButtons(int width) {
  g_buttons.clear();
  const int h_total = ScalePx(44);
  const int btn_h = ScalePx(26);
  const int y = (h_total - btn_h) / 2;
  const int gap = ScalePx(5);
  int right_x = width - ScalePx(10);

  auto push_right = [&](HeaderButtonId id, const std::wstring &label,
                        int w_dp) {
    const int w = ScalePx(w_dp);
    right_x -= w;
    HeaderButtonRect item;
    item.id = id;
    item.label = label;
    item.rect = {right_x, y, right_x + w, y + btn_h};
    g_buttons.push_back(item);
    right_x -= gap;
  };

  push_right(HeaderButtonId::kClose, L"X", 26);
  push_right(HeaderButtonId::kNewGuest, L"New", 38);
  push_right(HeaderButtonId::kStealth,
             g_config.exclude_from_capture ? L"Stealth" : L"Visible", 52);
  push_right(HeaderButtonId::kInteract,
             g_allow_interact ? L"Lock" : L"SignIn", 48);
  push_right(HeaderButtonId::kAutoSend,
             g_config.auto_submit ? L"Auto" : L"Manual", 46);
  push_right(HeaderButtonId::kPasteOcr, L"OCR", 36);
  push_right(HeaderButtonId::kPastePic, L"Paste", 44);

  // Left-aligned provider + session mode capsules after IRIS aperture mark.
  const int p_idx =
      (std::max)(0, (std::min)(g_provider_idx,
                               static_cast<int>(std::size(kProviders)) - 1));
  int left_x = ScalePx(28);
  const int prov_w = ScalePx(76);
  if (left_x + prov_w < right_x - ScalePx(8)) {
    HeaderButtonRect prov;
    prov.id = HeaderButtonId::kProvider;
    prov.label = kProviders[p_idx].short_name;
    prov.rect = {left_x, y, left_x + prov_w, y + btn_h};
    g_buttons.push_back(prov);
    left_x += prov_w + gap;
  }

  const int mode_w = ScalePx(54);
  if (left_x + mode_w < right_x - ScalePx(8)) {
    HeaderButtonRect mode;
    mode.id = HeaderButtonId::kSessionMode;
    mode.label = g_config.persist_session ? L"Saved" : L"Reset";
    mode.rect = {left_x, y, left_x + mode_w, y + btn_h};
    g_buttons.push_back(mode);
  }
}

void PaintHeader(HWND hwnd, HDC hdc) {
  iris_capture::GdiplusScope gdip;
  RECT rc = {};
  ::GetClientRect(hwnd, &rc);
  const int w = rc.right - rc.left;
  const int h = rc.bottom - rc.top;
  const int hdr_h = ScalePx(44);
  if (w <= 0 || h <= 0)
    return;

  LayoutHeaderButtons(w);

  const COLORREF bg_ref =
      g_config.dark_mode ? RGB(22, 26, 36) : RGB(250, 251, 253);
  const COLORREF border_ref =
      g_config.dark_mode ? RGB(34, 40, 54) : RGB(231, 235, 242);

  HDC mem_dc = ::CreateCompatibleDC(hdc);
  HBITMAP mem_bmp = ::CreateCompatibleBitmap(hdc, w, h);
  if (!mem_dc || !mem_bmp) {
    if (mem_bmp)
      ::DeleteObject(mem_bmp);
    if (mem_dc)
      ::DeleteDC(mem_dc);
    return;
  }
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, mem_bmp);

  HBRUSH bg_brush = ::CreateSolidBrush(bg_ref);
  ::FillRect(mem_dc, &rc, bg_brush);
  ::DeleteObject(bg_brush);

  // Subtle 1px ColorOS border around frame and under header.
  HPEN border_pen = ::CreatePen(PS_SOLID, 1, border_ref);
  HGDIOBJ old_pen = ::SelectObject(mem_dc, border_pen);
  HGDIOBJ old_br = ::SelectObject(mem_dc, ::GetStockObject(NULL_BRUSH));
  ::Rectangle(mem_dc, 0, 0, w, h);
  ::MoveToEx(mem_dc, 0, hdr_h - 1, nullptr);
  ::LineTo(mem_dc, w, hdr_h - 1);
  ::SelectObject(mem_dc, old_br);
  ::SelectObject(mem_dc, old_pen);
  ::DeleteObject(border_pen);

  if (gdip.IsValid()) {
    Gdiplus::Graphics g(mem_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

    // IRIS aperture emblem on left.
    const float ring_d = static_cast<float>(ScalePx(12));
    const float ring_x = static_cast<float>(ScalePx(11));
    const float ring_y = (static_cast<float>(hdr_h) - ring_d) * 0.5f;
    Gdiplus::Pen ring_pen(Gdiplus::Color(255, 56, 189, 248),
                          static_cast<float>(ScalePx(2)));
    g.DrawEllipse(&ring_pen, ring_x, ring_y, ring_d, ring_d);
    const float core_d = static_cast<float>(ScalePx(5));
    Gdiplus::SolidBrush core_brush(Gdiplus::Color(255, 10, 89, 247));
    g.FillEllipse(&core_brush, ring_x + (ring_d - core_d) * 0.5f,
                  ring_y + (ring_d - core_d) * 0.5f, core_d, core_d);

    Gdiplus::FontFamily ff(L"Segoe UI");
    const float dpi_f = static_cast<float>(g_dpi_scale);
    Gdiplus::Font btn_font(&ff, 12.0f * dpi_f, Gdiplus::FontStyleBold,
                           Gdiplus::UnitPixel);
    Gdiplus::Font status_font(&ff, 11.0f * dpi_f, Gdiplus::FontStyleRegular,
                              Gdiplus::UnitPixel);
    Gdiplus::StringFormat sf;
    sf.SetAlignment(Gdiplus::StringAlignmentCenter);
    sf.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    sf.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    sf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    int prov_right = ScalePx(28);
    int left_most_right_btn = w - ScalePx(12);

    for (const auto &b : g_buttons) {
      if (b.id == HeaderButtonId::kProvider ||
          b.id == HeaderButtonId::kSessionMode) {
        prov_right = (std::max)(prov_right, static_cast<int>(b.rect.right));
      } else {
        left_most_right_btn =
            (std::min)(left_most_right_btn, static_cast<int>(b.rect.left));
      }

      const bool hovered = (b.id == g_hover_btn);
      const bool active_accent =
          (b.id == HeaderButtonId::kAutoSend && g_config.auto_submit) ||
          (b.id == HeaderButtonId::kStealth && g_config.exclude_from_capture) ||
          (b.id == HeaderButtonId::kSessionMode && g_config.persist_session) ||
          (b.id == HeaderButtonId::kInteract && g_allow_interact);

      Gdiplus::Color fill_col =
          g_config.dark_mode ? (hovered ? Gdiplus::Color(255, 39, 46, 62)
                                        : Gdiplus::Color(255, 29, 34, 48))
                             : (hovered ? Gdiplus::Color(255, 232, 237, 246)
                                        : Gdiplus::Color(255, 239, 242, 247));
      Gdiplus::Color stroke_col = g_config.dark_mode
                                      ? Gdiplus::Color(255, 42, 50, 68)
                                      : Gdiplus::Color(255, 221, 227, 237);
      Gdiplus::Color text_col = g_config.dark_mode
                                    ? Gdiplus::Color(255, 242, 245, 250)
                                    : Gdiplus::Color(255, 16, 21, 33);

      if (active_accent) {
        fill_col = hovered ? Gdiplus::Color(255, 56, 134, 255)
                           : Gdiplus::Color(255, 10, 89, 247);
        stroke_col = Gdiplus::Color(255, 47, 123, 255);
        text_col = Gdiplus::Color(255, 255, 255, 255);
      } else if (b.id == HeaderButtonId::kClose && hovered) {
        fill_col = Gdiplus::Color(255, 220, 38, 38);
        stroke_col = Gdiplus::Color(255, 220, 38, 38);
        text_col = Gdiplus::Color(255, 255, 255, 255);
      }

      Gdiplus::GraphicsPath p;
      const float pill_r = static_cast<float>(b.rect.bottom - b.rect.top) * 0.48f;
      AddRoundRectPath(p, static_cast<float>(b.rect.left),
                       static_cast<float>(b.rect.top),
                       static_cast<float>(b.rect.right - b.rect.left),
                       static_cast<float>(b.rect.bottom - b.rect.top),
                       pill_r);
      Gdiplus::SolidBrush fill(fill_col);
      Gdiplus::Pen stroke(stroke_col, 1.0f);
      g.FillPath(&fill, &p);
      g.DrawPath(&stroke, &p);

      Gdiplus::RectF tr(static_cast<float>(b.rect.left),
                        static_cast<float>(b.rect.top),
                        static_cast<float>(b.rect.right - b.rect.left),
                        static_cast<float>(b.rect.bottom - b.rect.top));
      Gdiplus::SolidBrush txt_b(text_col);
      g.DrawString(b.label.c_str(), -1, &btn_font, tr, &sf, &txt_b);
    }

    // Status text subtly between provider pill and right action group if space
    // fits.
    if (left_most_right_btn - prov_right > ScalePx(48) && !g_webview) {
      Gdiplus::RectF sr(
          static_cast<float>(prov_right + ScalePx(8)), 0.0f,
          static_cast<float>(left_most_right_btn - prov_right - ScalePx(12)),
          static_cast<float>(hdr_h));
      Gdiplus::StringFormat sf_left;
      sf_left.SetAlignment(Gdiplus::StringAlignmentNear);
      sf_left.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      sf_left.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
      sf_left.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
      Gdiplus::SolidBrush muted_b(g_config.dark_mode
                                      ? Gdiplus::Color(255, 139, 149, 170)
                                      : Gdiplus::Color(255, 93, 101, 117));
      g.DrawString(g_status_text.c_str(), -1, &status_font, sr, &sf_left,
                   &muted_b);
    }

    if (!g_webview) {
      // Loading / setup placeholder inside body area until WebView2 attaches.
      Gdiplus::Font body_font(&ff, 13.0f * dpi_f, Gdiplus::FontStyleRegular,
                              Gdiplus::UnitPixel);
      Gdiplus::RectF br(static_cast<float>(ScalePx(24)),
                        static_cast<float>(hdr_h + ScalePx(20)),
                        static_cast<float>(w - ScalePx(48)),
                        static_cast<float>(h - hdr_h - ScalePx(64)));
      Gdiplus::SolidBrush info_b(g_config.dark_mode
                                     ? Gdiplus::Color(255, 175, 185, 202)
                                     : Gdiplus::Color(255, 80, 90, 108));
      g.DrawString(g_status_text.c_str(), -1, &body_font, br, &sf, &info_b);
    }

    // Slim ColorOS footer strip showing attach/paste state & active preset
    // prompt.
    const int footer_h = ScalePx(24);
    const int fy = h - footer_h;
    if (fy > hdr_h) {
      Gdiplus::SolidBrush f_bg(g_config.dark_mode
                                   ? Gdiplus::Color(255, 16, 19, 26)
                                   : Gdiplus::Color(255, 244, 245, 248));
      g.FillRectangle(&f_bg, 1.0f, static_cast<float>(fy),
                      static_cast<float>(w - 2),
                      static_cast<float>(footer_h - 1));
      Gdiplus::Pen f_line(g_config.dark_mode
                              ? Gdiplus::Color(255, 35, 41, 56)
                              : Gdiplus::Color(255, 226, 230, 238),
                          1.0f);
      g.DrawLine(&f_line, 0.0f, static_cast<float>(fy), static_cast<float>(w),
                 static_cast<float>(fy));

      Gdiplus::StringFormat sf_left;
      sf_left.SetAlignment(Gdiplus::StringAlignmentNear);
      sf_left.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      sf_left.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
      sf_left.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

      Gdiplus::StringFormat sf_right;
      sf_right.SetAlignment(Gdiplus::StringAlignmentFar);
      sf_right.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      sf_right.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
      sf_right.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

      Gdiplus::SolidBrush muted_b(g_config.dark_mode
                                      ? Gdiplus::Color(255, 163, 173, 194)
                                      : Gdiplus::Color(255, 71, 80, 99));
      Gdiplus::SolidBrush preset_b(g_config.dark_mode
                                       ? Gdiplus::Color(255, 56, 189, 248)
                                       : Gdiplus::Color(255, 10, 89, 247));

      const float pad_x = static_cast<float>(ScalePx(10));
      const float right_w = static_cast<float>(ScalePx(165));
      Gdiplus::RectF status_rc(pad_x, static_cast<float>(fy),
                               static_cast<float>(w) - pad_x * 2.0f - right_w,
                               static_cast<float>(footer_h));
      Gdiplus::RectF preset_rc(static_cast<float>(w) - pad_x - right_w,
                               static_cast<float>(fy), right_w,
                               static_cast<float>(footer_h));
      g.DrawString(g_status_text.c_str(), -1, &status_font, status_rc, &sf_left,
                   &muted_b);
      std::wstring preset_lbl = L"Preset: " + g_config.preset_prompt;
      g.DrawString(preset_lbl.c_str(), -1, &status_font, preset_rc, &sf_right,
                   &preset_b);
    }
  }

  ::BitBlt(hdc, 0, 0, w, h, mem_dc, 0, 0, SRCCOPY);
  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(mem_bmp);
  ::DeleteDC(mem_dc);
}

class MsgReceivedHandler final
    : public ICoreWebView2WebMessageReceivedEventHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid == __uuidof(ICoreWebView2WebMessageReceivedEventHandler)) {
      *ppvObject =
          static_cast<ICoreWebView2WebMessageReceivedEventHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE
  Invoke(ICoreWebView2 *sender,
         ICoreWebView2WebMessageReceivedEventArgs *args) override {
    if (args) {
      LPWSTR raw = nullptr;
      if (SUCCEEDED(args->TryGetWebMessageAsString(&raw)) && raw) {
        std::wstring msg(raw);
        ::CoTaskMemFree(raw);
        static constexpr wchar_t kPrefix[] = L"IRIS_STATUS:";
        if (msg.rfind(kPrefix, 0) == 0) {
          UpdateStatus(msg.substr(wcslen(kPrefix)));
        }
      }
    }
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

bool ParseJsonIntField(const std::wstring &json, const std::wstring &key,
                       long *out_val) {
  std::wstring pat = L"\"" + key + L"\":";
  size_t pos = json.find(pat);
  if (pos == std::wstring::npos)
    return false;
  pos += pat.size();
  while (pos < json.size() && (json[pos] == L' ' || json[pos] == L'\t')) {
    ++pos;
  }
  if (pos >= json.size())
    return false;
  wchar_t *end_ptr = nullptr;
  long val = ::wcstol(json.c_str() + pos, &end_ptr, 10);
  if (end_ptr == json.c_str() + pos || val <= 0)
    return false;
  *out_val = val;
  return true;
}

std::vector<long> ParseJsonIntArray(const std::wstring &json,
                                    const std::wstring &key) {
  std::vector<long> ids;
  std::wstring pat = L"\"" + key + L"\":[";
  size_t pos = json.find(pat);
  if (pos == std::wstring::npos)
    return ids;
  pos += pat.size();
  const wchar_t *cur = json.c_str() + pos;
  while (*cur && *cur != L']' && ids.size() < 6) {
    while (*cur == L' ' || *cur == L',' || *cur == L'\t')
      ++cur;
    if (*cur == L']' || !*cur)
      break;
    wchar_t *end_ptr = nullptr;
    long val = ::wcstol(cur, &end_ptr, 10);
    if (end_ptr == cur)
      break;
    if (val > 0)
      ids.push_back(val);
    cur = end_ptr;
  }
  return ids;
}

class CdpNoOpHandler final
    : public ICoreWebView2CallDevToolsProtocolMethodCompletedHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid ==
            __uuidof(ICoreWebView2CallDevToolsProtocolMethodCompletedHandler)) {
      *ppvObject = static_cast<
          ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE Invoke(HRESULT errorCode,
                                   LPCWSTR returnObjectAsJson) override {
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

class CdpQueryInputsHandler final
    : public ICoreWebView2CallDevToolsProtocolMethodCompletedHandler {
public:
  explicit CdpQueryInputsHandler(std::wstring png_path)
      : png_path_(std::move(png_path)) {}
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid ==
            __uuidof(ICoreWebView2CallDevToolsProtocolMethodCompletedHandler)) {
      *ppvObject = static_cast<
          ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE Invoke(HRESULT errorCode,
                                   LPCWSTR returnObjectAsJson) override {
    if (SUCCEEDED(errorCode) && returnObjectAsJson && g_webview &&
        !png_path_.empty()) {
      std::vector<long> node_ids =
          ParseJsonIntArray(returnObjectAsJson, L"nodeIds");
      const std::wstring esc_path = EscapeForJsLiteral(png_path_);
      for (long nid : node_ids) {
        std::wstring params = L"{\"nodeId\":" + std::to_wstring(nid) +
                              L",\"files\":[\"" + esc_path + L"\"]}";
        auto *noop = new CdpNoOpHandler();
        g_webview->CallDevToolsProtocolMethod(L"DOM.setFileInputFiles",
                                              params.c_str(), noop);
        noop->Release();
      }
    }
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
  std::wstring png_path_;
};

class CdpGetDocHandler final
    : public ICoreWebView2CallDevToolsProtocolMethodCompletedHandler {
public:
  explicit CdpGetDocHandler(std::wstring png_path)
      : png_path_(std::move(png_path)) {}
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid ==
            __uuidof(ICoreWebView2CallDevToolsProtocolMethodCompletedHandler)) {
      *ppvObject = static_cast<
          ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE Invoke(HRESULT errorCode,
                                   LPCWSTR returnObjectAsJson) override {
    if (SUCCEEDED(errorCode) && returnObjectAsJson && g_webview) {
      long root_id = 0;
      if (ParseJsonIntField(returnObjectAsJson, L"nodeId", &root_id)) {
        std::wstring params = L"{\"nodeId\":" + std::to_wstring(root_id) +
                              L",\"selector\":\"input[type='file']\"}";
        auto *qh = new CdpQueryInputsHandler(png_path_);
        g_webview->CallDevToolsProtocolMethod(L"DOM.querySelectorAll",
                                              params.c_str(), qh);
        qh->Release();
      }
    }
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
  std::wstring png_path_;
};

void InjectImageViaCdp(const std::wstring &png_path) {
  if (!g_webview || png_path.empty())
    return;
  auto *doc_handler = new CdpGetDocHandler(png_path);
  g_webview->CallDevToolsProtocolMethod(
      L"DOM.getDocument", L"{\"depth\":1,\"pierce\":true}", doc_handler);
  doc_handler->Release();
}

class ExecScriptHandler final
    : public ICoreWebView2ExecuteScriptCompletedHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid == __uuidof(ICoreWebView2ExecuteScriptCompletedHandler)) {
      *ppvObject =
          static_cast<ICoreWebView2ExecuteScriptCompletedHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE Invoke(HRESULT errorCode,
                                   LPCWSTR resultObjectAsJson) override {
    if (SUCCEEDED(errorCode) && resultObjectAsJson) {
      std::wstring r(resultObjectAsJson);
      if (r.find(L"CHALLENGE") != std::wstring::npos) {
        UpdateStatus(L"Site verification required");
      } else if (r.find(L"PASTED_IMG") != std::wstring::npos) {
        UpdateStatus(L"Attaching capture + prompt...");
      } else if (r.find(L"PASTED_OCR") != std::wstring::npos) {
        UpdateStatus(L"Inserted prompt + OCR");
      }
    }
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

void RunAutoPasteScript(bool ocr_only_mode) {
  if (!g_webview)
    return;
  g_session_dirty = true;

  std::wstring b64_w = Utf16FromUtf8(g_last_png_base64);
  if (ocr_only_mode) {
    b64_w.clear();
  } else if (!g_last_png_path.empty()) {
    CopyPngFileToClipboard(g_last_png_path);
    InjectImageViaCdp(g_last_png_path);
  }
  const std::wstring js_b64 = EscapeForJsLiteral(b64_w);
  const std::wstring js_ocr = EscapeForJsLiteral(g_last_ocr_text);
  const std::wstring js_prompt = EscapeForJsLiteral(
      g_config.preset_prompt.empty() ? std::wstring(L"Answer only.")
                                     : g_config.preset_prompt);
  const wchar_t *js_auto_submit = g_config.auto_submit ? L"true" : L"false";

  const std::wstring script =
      L"(function(){\n"
      L"  function postStatus(msg) {\n"
      L"    try { window.chrome && window.chrome.webview && "
      L"window.chrome.webview.postMessage('IRIS_STATUS:' + msg); } catch (_) "
      L"{}\n"
      L"  }\n"
      L"  if "
      L"(document.querySelector('iframe[src*=\"challenges.cloudflare\"],iframe["
      L"src*=\"recaptcha\"],iframe[src*=\"hcaptcha\"],#challenge-running,.cf-"
      L"turnstile')) {\n"
      L"    postStatus('Site verification required');\n"
      L"    return 'CHALLENGE';\n"
      L"  }\n"
      L"  const B64 = '" +
      js_b64 +
      L"';\n"
      L"  const OCR = '" +
      js_ocr +
      L"';\n"
      L"  const PROMPT = '" +
      js_prompt +
      L"';\n"
      L"  const AUTO_SEND = " +
      std::wstring(js_auto_submit) +
      L";\n"
      L"  function findComposer() {\n"
      L"    return document.querySelector('#prompt-textarea') ||\n"
      L"           "
      L"document.querySelector('textarea[name=\"prompt-textarea\"]') ||\n"
      L"           "
      L"document.querySelector('div[contenteditable=\"true\"][role=\"textbox\"]"
      L"') ||\n"
      L"           "
      L"document.querySelector('textarea:not([readonly]):not([disabled])') ||\n"
      L"           document.querySelector('[contenteditable=\"true\"]');\n"
      L"  }\n"
      L"  function getComposerText(el) {\n"
      L"    if (!el) return '';\n"
      L"    return ((el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') ? "
      L"el.value : el.innerText || el.textContent || '').trim();\n"
      L"  }\n"
      L"  function setComposerText(el, txt) {\n"
      L"    if (!el || !txt) return;\n"
      L"    if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {\n"
      L"      const desc = "
      L"Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value') "
      L"||\n"
      L"                   "
      L"Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "
      L"'value');\n"
      L"      if (desc && desc.set) desc.set.call(el, txt); else el.value = "
      L"txt;\n"
      L"      el.dispatchEvent(new Event('input', { bubbles: true }));\n"
      L"      el.dispatchEvent(new Event('change', { bubbles: true }));\n"
      L"    } else {\n"
      L"      let pastedText = false;\n"
      L"      try {\n"
      L"        el.textContent = '';\n"
      L"        const tdt = new DataTransfer();\n"
      L"        tdt.setData('text/plain', txt);\n"
      L"        pastedText = el.dispatchEvent(new ClipboardEvent('paste', { "
      L"bubbles: true, cancelable: true, clipboardData: tdt }));\n"
      L"      } catch (_) {}\n"
      L"      if (!getComposerText(el) || !pastedText) {\n"
      L"        el.textContent = '';\n"
      L"        const p = document.createElement('p');\n"
      L"        p.textContent = txt;\n"
      L"        el.appendChild(p);\n"
      L"        el.dispatchEvent(new InputEvent('input', { bubbles: true, "
      L"inputType: 'insertText', data: txt }));\n"
      L"      }\n"
      L"    }\n"
      L"  }\n"
      L"  function hasAttachedPreview(comp) {\n"
      L"    if "
      L"(document.querySelector('img[src^=\"blob:\"],img[src^=\"data:image\"],["
      L"style*=\"blob:\"],[data-testid*=\"attachment\" "
      L"i],[data-testid*=\"thumbnail\" i],[class*=\"attachment-preview\" "
      L"i],button[aria-label*=\"Remove image\" i],button[aria-label*=\"Remove "
      L"file\" i],button[aria-label*=\"Remove attachment\" "
      L"i],button[aria-label*=\"Delete\" i]')) {\n"
      L"      return true;\n"
      L"    }\n"
      L"    const scope = (comp && (comp.closest('form') || "
      L"comp.parentElement)) || document;\n"
      L"    const imgs = scope.querySelectorAll('img');\n"
      L"    for (let i = 0; i < imgs.length; i++) {\n"
      L"      const im = imgs[i];\n"
      L"      if ((im.src && (im.src.indexOf('blob:') === 0 || "
      L"im.src.indexOf('data:image') === 0)) || im.naturalWidth >= 48) return "
      L"true;\n"
      L"    }\n"
      L"    return false;\n"
      L"  }\n"
      L"  function isUploadBusy(comp) {\n"
      L"    const scope = (comp && (comp.closest('form') || "
      L"comp.parentElement)) || document;\n"
      L"    return "
      L"!!scope.querySelector('[role=\"progressbar\"],[aria-busy=\"true\"],["
      L"data-testid*=\"uploading\" i]');\n"
      L"  }\n"
      L"  function clickSendButton() {\n"
      L"    const btn = "
      L"document.querySelector('button[data-testid=\"send-button\"]:not(["
      L"disabled]), button[aria-label*=\"Send prompt\" i]:not([disabled]), "
      L"button[aria-label*=\"Send\" i]:not([disabled]), "
      L"button[aria-label*=\"Submit\" i]:not([disabled]), form "
      L"button[type=\"submit\"]:not([disabled])');\n"
      L"    if (btn) { btn.click(); return true; }\n"
      L"    return false;\n"
      L"  }\n"
      L"  function buildPngFile() {\n"
      L"    if (!B64) return null;\n"
      L"    const bin = atob(B64);\n"
      L"    const arr = new Uint8Array(bin.length);\n"
      L"    for (let i = 0; i < bin.length; i++) arr[i] = bin.charCodeAt(i);\n"
      L"    return new File([arr], 'iris-capture.png', { type: 'image/png' "
      L"});\n"
      L"  }\n"
      L"  function dispatchPasteAndDrop(file, comp) {\n"
      L"    if (!file) return;\n"
      L"    const form = comp && comp.closest ? comp.closest('form') : null;\n"
      L"    const targets = [comp, form, document, window].filter(Boolean);\n"
      L"    for (let i = 0; i < targets.length; i++) {\n"
      L"      try {\n"
      L"        const dt = new DataTransfer();\n"
      L"        dt.items.add(file);\n"
      L"        targets[i].dispatchEvent(new ClipboardEvent('paste', { "
      L"bubbles: true, cancelable: true, clipboardData: dt }));\n"
      L"      } catch (_) {}\n"
      L"    }\n"
      L"    const dropTargets = [comp, form].filter(Boolean);\n"
      L"    for (let i = 0; i < dropTargets.length; i++) {\n"
      L"      try {\n"
      L"        const dtDrop = new DataTransfer();\n"
      L"        dtDrop.items.add(file);\n"
      L"        dropTargets[i].dispatchEvent(new DragEvent('dragenter', { "
      L"bubbles: true, cancelable: true, dataTransfer: dtDrop }));\n"
      L"        dropTargets[i].dispatchEvent(new DragEvent('dragover', { "
      L"bubbles: true, cancelable: true, dataTransfer: dtDrop }));\n"
      L"        dropTargets[i].dispatchEvent(new DragEvent('drop', { bubbles: "
      L"true, cancelable: true, dataTransfer: dtDrop }));\n"
      L"      } catch (_) {}\n"
      L"    }\n"
      L"    const inps = "
      L"document.querySelectorAll('input[type=\"file\"]:not([disabled])');\n"
      L"    for (let i = 0; i < inps.length; i++) {\n"
      L"      try {\n"
      L"        const dt2 = new DataTransfer();\n"
      L"        dt2.items.add(file);\n"
      L"        inps[i].files = dt2.files;\n"
      L"        inps[i].dispatchEvent(new Event('input', { bubbles: true }));\n"
      L"        inps[i].dispatchEvent(new Event('change', { bubbles: true "
      L"}));\n"
      L"      } catch (_) {}\n"
      L"    }\n"
      L"  }\n"
      L"  let tries = 0;\n"
      L"  function attempt() {\n"
      L"    if "
      L"(document.querySelector('iframe[src*=\"challenges.cloudflare\"],iframe["
      L"src*=\"recaptcha\"],iframe[src*=\"hcaptcha\"],#challenge-running')) {\n"
      L"      postStatus('Site verification required');\n"
      L"      return;\n"
      L"    }\n"
      L"    const comp = findComposer();\n"
      L"    if (!comp) {\n"
      L"      if (tries++ < 24) setTimeout(attempt, 280);\n"
      L"      return;\n"
      L"    }\n"
      L"    if (!getComposerText(comp)) {\n"
      L"      setComposerText(comp, B64 ? PROMPT : (OCR ? PROMPT + '\\n\\n' + "
      L"OCR : PROMPT));\n"
      L"    }\n"
      L"    const file = buildPngFile();\n"
      L"    if (!file) {\n"
      L"      if (AUTO_SEND && OCR) {\n"
      L"        setTimeout(clickSendButton, 350);\n"
      L"      }\n"
      L"      return;\n"
      L"    }\n"
      L"    let imgPolls = 0;\n"
      L"    function waitForImageAndSend() {\n"
      L"      const cNow = findComposer() || comp;\n"
      L"      const attached = hasAttachedPreview(cNow);\n"
      L"      const busy = isUploadBusy(cNow);\n"
      L"      if (attached) {\n"
      L"        if (!getComposerText(cNow)) setComposerText(cNow, PROMPT);\n"
      L"        if (busy || imgPolls < 2) {\n"
      L"          postStatus('Uploading picture...');\n"
      L"          if (imgPolls++ < 24) setTimeout(waitForImageAndSend, 320);\n"
      L"          return;\n"
      L"        }\n"
      L"        if (AUTO_SEND) {\n"
      L"          if (clickSendButton()) {\n"
      L"            postStatus('Sent picture + prompt');\n"
      L"            return;\n"
      L"          }\n"
      L"          if (imgPolls++ < 24) { setTimeout(waitForImageAndSend, 320); "
      L"return; }\n"
      L"          postStatus('Pic + prompt ready (click Send)');\n"
      L"        } else {\n"
      L"          postStatus('Pic + prompt attached');\n"
      L"        }\n"
      L"        return;\n"
      L"      }\n"
      L"      if (imgPolls === 1 || imgPolls === 5) {\n"
      L"        dispatchPasteAndDrop(file, cNow);\n"
      L"      }\n"
      L"      if (imgPolls++ < 20) {\n"
      L"        setTimeout(waitForImageAndSend, 300);\n"
      L"        return;\n"
      L"      }\n"
      L"      if (OCR) {\n"
      L"        setComposerText(cNow, PROMPT + '\\n\\n' + OCR);\n"
      L"        postStatus('Guest upload blocked — OCR pasted + pic on "
      L"clipboard');\n"
      L"      } else {\n"
      L"        postStatus('Pic copied to clipboard (Ctrl+V in box)');\n"
      L"      }\n"
      L"    }\n"
      L"    setTimeout(waitForImageAndSend, 360);\n"
      L"  }\n"
      L"  attempt();\n"
      L"  return B64 ? 'PASTED_IMG' : (OCR ? 'PASTED_OCR' : 'PROMPT_SET');\n"
      L"})();";

  auto *handler = new ExecScriptHandler();
  g_webview->ExecuteScript(script.c_str(), handler);
  handler->Release();
}

void StartNavigationOrInject() {
  if (!g_webview)
    return;
  const std::wstring target_url =
      ResolveEffectiveUrl(g_config.url, g_config.persist_session);

  if (g_loaded_url != target_url) {
    g_navigation_ready = false;
    g_loaded_url = target_url;
    UpdateStatus(g_config.persist_session
                     ? L"Loading signed-in AI session..."
                     : L"Loading fresh guest AI...");
    g_webview->Navigate(target_url.c_str());
    return;
  }

  if (g_pending_inject && g_navigation_ready) {
    const bool ocr_only = g_pending_ocr_only;
    g_pending_inject = false;
    g_pending_ocr_only = false;
    RunAutoPasteScript(ocr_only);
  }
}

class NewWindowHandler final
    : public ICoreWebView2NewWindowRequestedEventHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid == __uuidof(ICoreWebView2NewWindowRequestedEventHandler)) {
      *ppvObject =
          static_cast<ICoreWebView2NewWindowRequestedEventHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE
  Invoke(ICoreWebView2 *sender,
         ICoreWebView2NewWindowRequestedEventArgs *args) override {
    if (args) {
      LPWSTR uri = nullptr;
      if (SUCCEEDED(args->get_Uri(&uri)) && uri) {
        if (sender && *uri != L'\0') {
          sender->Navigate(uri);
        }
        ::CoTaskMemFree(uri);
      }
      args->put_Handled(TRUE);
    }
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

class NavCompletedHandler final
    : public ICoreWebView2NavigationCompletedEventHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid == __uuidof(ICoreWebView2NavigationCompletedEventHandler)) {
      *ppvObject =
          static_cast<ICoreWebView2NavigationCompletedEventHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE
  Invoke(ICoreWebView2 *sender,
         ICoreWebView2NavigationCompletedEventArgs *args) override {
    BOOL ok = FALSE;
    if (args)
      args->get_IsSuccess(&ok);
    g_navigation_ready = true;
    UpdateStatus(g_active_profile_persistent ? L"Signed-in session ready"
                                             : L"Fresh guest ready");
    if (g_pending_inject && g_hwnd) {
      ::PostMessageW(g_hwnd, kWmDeferredInject, 0, 0);
    }
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

class CtrlCompletedHandler final
    : public ICoreWebView2CreateCoreWebView2ControllerCompletedHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid ==
            __uuidof(
                ICoreWebView2CreateCoreWebView2ControllerCompletedHandler)) {
      *ppvObject = static_cast<
          ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE
  Invoke(HRESULT result, ICoreWebView2Controller *controller) override {
    g_webview_initializing = false;
    if (FAILED(result) || !controller || !g_hwnd || !::IsWindow(g_hwnd)) {
      UpdateStatus(L"WebView2 init failed");
      return S_OK;
    }

    SafeRelease(g_webview);
    SafeRelease(g_controller);

    g_controller = controller;
    g_controller->AddRef();
    g_controller->get_CoreWebView2(&g_webview);

    if (g_webview) {
      ICoreWebView2Settings *settings = nullptr;
      if (SUCCEEDED(g_webview->get_Settings(&settings)) && settings) {
        settings->put_IsScriptEnabled(TRUE);
        settings->put_IsWebMessageEnabled(TRUE);
        settings->put_IsStatusBarEnabled(FALSE);
        settings->put_AreDefaultContextMenusEnabled(TRUE);
        settings->put_AreDevToolsEnabled(FALSE);
        settings->put_IsZoomControlEnabled(TRUE);
        settings->Release();
      }
      ApplyColorSchemeToWebView();

      auto *nav_handler = new NavCompletedHandler();
      EventRegistrationToken nav_token = {};
      g_webview->add_NavigationCompleted(nav_handler, &nav_token);
      nav_handler->Release();

      auto *msg_handler = new MsgReceivedHandler();
      EventRegistrationToken msg_token = {};
      g_webview->add_WebMessageReceived(msg_handler, &msg_token);
      msg_handler->Release();

      auto *nw_handler = new NewWindowHandler();
      EventRegistrationToken nw_token = {};
      g_webview->add_NewWindowRequested(nw_handler, &nw_token);
      nw_handler->Release();
    }

    UpdateWebViewBounds();
    g_controller->put_IsVisible(TRUE);
    StartNavigationOrInject();
    if (g_hwnd)
      ::InvalidateRect(g_hwnd, nullptr, FALSE);
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

void CreateControllerWithCurrentGuestProfile() {
  if (!g_env || !g_hwnd || !::IsWindow(g_hwnd))
    return;
  g_webview_initializing = true;
  g_active_profile_persistent = g_config.persist_session;
  auto *ctrl_handler = new CtrlCompletedHandler();

  ICoreWebView2Environment10 *env10 = nullptr;
  if (SUCCEEDED(g_env->QueryInterface(__uuidof(ICoreWebView2Environment10),
                                      reinterpret_cast<void **>(&env10))) &&
      env10) {
    ICoreWebView2ControllerOptions *opts = nullptr;
    if (SUCCEEDED(env10->CreateCoreWebView2ControllerOptions(&opts)) && opts) {
      if (g_config.persist_session) {
        opts->put_ProfileName(L"IRISPersistent");
        opts->put_IsInPrivateModeEnabled(FALSE);
      } else {
        std::wstring prof = L"IRISGuest" + std::to_wstring(g_guest_gen);
        opts->put_ProfileName(prof.c_str());
        opts->put_IsInPrivateModeEnabled(TRUE);
      }
      env10->CreateCoreWebView2ControllerWithOptions(g_hwnd, opts,
                                                     ctrl_handler);
      opts->Release();
      env10->Release();
      ctrl_handler->Release();
      return;
    }
    env10->Release();
  }

  g_env->CreateCoreWebView2Controller(g_hwnd, ctrl_handler);
  ctrl_handler->Release();
}

class EnvCompletedHandler final
    : public ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler {
public:
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void **ppvObject) override {
    if (!ppvObject)
      return E_POINTER;
    if (riid == IID_IUnknown ||
        riid ==
            __uuidof(
                ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler)) {
      *ppvObject = static_cast<
          ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++ref_count_; }
  ULONG STDMETHODCALLTYPE Release() override {
    ULONG n = --ref_count_;
    if (n == 0)
      delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE Invoke(HRESULT result,
                                   ICoreWebView2Environment *env) override {
    if (FAILED(result) || !env || !g_hwnd || !::IsWindow(g_hwnd)) {
      g_webview_initializing = false;
      UpdateStatus(L"Edge WebView2 Runtime unavailable");
      return S_OK;
    }
    SafeRelease(g_env);
    g_env = env;
    g_env->AddRef();
    CreateControllerWithCurrentGuestProfile();
    return S_OK;
  }

private:
  std::atomic<ULONG> ref_count_{1};
};

void InitializeWebViewAsync() {
  if (g_webview_initializing)
    return;
  if (g_env) {
    CreateControllerWithCurrentGuestProfile();
    return;
  }
  if (!EnsureWebViewLoader()) {
    UpdateStatus(L"WebView2Loader.dll not found");
    return;
  }
  g_webview_initializing = true;
  UpdateStatus(g_config.persist_session ? L"Starting signed-in AI session..."
                                        : L"Starting clean guest AI...");
  std::wstring data_dir = GetGuestUserDataDir();
  auto *env_handler = new EnvCompletedHandler();
  HRESULT hr = g_create_env_fn(nullptr, data_dir.c_str(), nullptr, env_handler);
  env_handler->Release();
  if (FAILED(hr)) {
    g_webview_initializing = false;
    UpdateStatus(L"WebView2 setup error");
  }
}

HeaderButtonId HitTestButton(int x, int y) {
  POINT pt = {x, y};
  for (const auto &b : g_buttons) {
    if (::PtInRect(&b.rect, pt))
      return b.id;
  }
  return HeaderButtonId::kNone;
}

void HandleHeaderButtonClick(HeaderButtonId id) {
  switch (id) {
  case HeaderButtonId::kProvider: {
    g_provider_idx =
        (g_provider_idx + 1) % static_cast<int>(std::size(kProviders));
    g_config.url = kProviders[g_provider_idx].url;
    if (!g_last_png_base64.empty() || !g_last_ocr_text.empty()) {
      g_pending_inject = true;
      g_pending_ocr_only = false;
    }
    StartNavigationOrInject();
    if (g_hwnd)
      ::InvalidateRect(g_hwnd, nullptr, FALSE);
    break;
  }
  case HeaderButtonId::kSessionMode:
    g_config.persist_session = !g_config.persist_session;
    ResetGuestSession();
    break;
  case HeaderButtonId::kInteract:
    SetWindowAllowActivate(!g_allow_interact);
    UpdateStatus(g_allow_interact
                     ? L"Focus unlocked — sign in freely"
                     : L"Stealth non-focus mode active");
    break;
  case HeaderButtonId::kPastePic:
    if (!g_last_png_base64.empty() || !g_last_ocr_text.empty()) {
      g_pending_inject = true;
      g_pending_ocr_only = false;
      if (g_webview && g_navigation_ready) {
        g_pending_inject = false;
        RunAutoPasteScript(false);
      }
    }
    break;
  case HeaderButtonId::kPasteOcr:
    if (!g_last_ocr_text.empty() || !g_config.preset_prompt.empty()) {
      g_pending_inject = true;
      g_pending_ocr_only = true;
      if (g_webview && g_navigation_ready) {
        g_pending_inject = false;
        g_pending_ocr_only = false;
        RunAutoPasteScript(true);
      }
    }
    break;
  case HeaderButtonId::kAutoSend:
    g_config.auto_submit = !g_config.auto_submit;
    if (g_hwnd)
      ::InvalidateRect(g_hwnd, nullptr, FALSE);
    break;
  case HeaderButtonId::kStealth:
    g_config.exclude_from_capture = !g_config.exclude_from_capture;
    ApplyDisplayAffinity();
    if (g_hwnd)
      ::InvalidateRect(g_hwnd, nullptr, FALSE);
    break;
  case HeaderButtonId::kNewGuest:
    ResetGuestSession();
    break;
  case HeaderButtonId::kClose:
    HidePopup();
    break;
  case HeaderButtonId::kNone:
    break;
  }
}

LRESULT CALLBACK AiPopupWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                LPARAM lparam) {
  switch (msg) {
  case WM_MOUSEACTIVATE:
    return g_allow_interact ? MA_ACTIVATE : MA_NOACTIVATE;

  case kWmPointerActivate:
    return g_allow_interact ? 1 : kPaNoActivate;

  case WM_NCACTIVATE:
    return g_allow_interact ? ::DefWindowProcW(hwnd, msg, wparam, lparam)
                            : TRUE;

  case WM_ACTIVATE:
  case WM_SETFOCUS:
    return g_allow_interact ? ::DefWindowProcW(hwnd, msg, wparam, lparam) : 0;

  case WM_SIZE:
    UpdateWebViewBounds();
    ::InvalidateRect(hwnd, nullptr, FALSE);
    return 0;

  case WM_DPICHANGED: {
    RefreshDpiScale(hwnd);
    const RECT *suggested = reinterpret_cast<const RECT *>(lparam);
    if (suggested) {
      ::SetWindowPos(hwnd, HWND_TOPMOST, suggested->left, suggested->top,
                     suggested->right - suggested->left,
                     suggested->bottom - suggested->top,
                     SWP_NOACTIVATE | SWP_NOZORDER);
    }
    UpdateWebViewBounds();
    ::InvalidateRect(hwnd, nullptr, FALSE);
    return 0;
  }

  case WM_PAINT: {
    PAINTSTRUCT ps = {};
    HDC hdc = ::BeginPaint(hwnd, &ps);
    PaintHeader(hwnd, hdc);
    ::EndPaint(hwnd, &ps);
    return 0;
  }

  case WM_MOUSEMOVE: {
    int x = GET_X_LPARAM(lparam);
    int y = GET_Y_LPARAM(lparam);
    if (g_dragging) {
      POINT pt = {};
      ::GetCursorPos(&pt);
      ::SetWindowPos(hwnd, HWND_TOPMOST, pt.x - g_drag_offset.x,
                     pt.y - g_drag_offset.y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
      return 0;
    }
    if (!g_tracking_mouse) {
      TRACKMOUSEEVENT tme = {};
      tme.cbSize = sizeof(tme);
      tme.dwFlags = TME_LEAVE;
      tme.hwndTrack = hwnd;
      if (::TrackMouseEvent(&tme))
        g_tracking_mouse = true;
    }
    HeaderButtonId hit =
        (y <= ScalePx(44)) ? HitTestButton(x, y) : HeaderButtonId::kNone;
    if (hit != g_hover_btn) {
      g_hover_btn = hit;
      RECT hdr = {0, 0, 4096, ScalePx(44)};
      ::InvalidateRect(hwnd, &hdr, FALSE);
    }
    return 0;
  }

  case WM_MOUSELEAVE:
    g_tracking_mouse = false;
    if (g_hover_btn != HeaderButtonId::kNone) {
      g_hover_btn = HeaderButtonId::kNone;
      RECT hdr = {0, 0, 4096, ScalePx(44)};
      ::InvalidateRect(hwnd, &hdr, FALSE);
    }
    return 0;

  case WM_LBUTTONDOWN: {
    int x = GET_X_LPARAM(lparam);
    int y = GET_Y_LPARAM(lparam);
    if (y <= ScalePx(44)) {
      HeaderButtonId hit = HitTestButton(x, y);
      if (hit != HeaderButtonId::kNone) {
        HandleHeaderButtonClick(hit);
        return 0;
      }
      RECT wr = {};
      ::GetWindowRect(hwnd, &wr);
      POINT pt = {};
      ::GetCursorPos(&pt);
      g_dragging = true;
      g_drag_offset = {pt.x - wr.left, pt.y - wr.top};
      ::SetCapture(hwnd);
    }
    return 0;
  }

  case WM_LBUTTONUP:
    if (g_dragging) {
      g_dragging = false;
      if (::GetCapture() == hwnd)
        ::ReleaseCapture();
    }
    return 0;

  case WM_RBUTTONUP:
    if (GET_Y_LPARAM(lparam) <= ScalePx(44)) {
      HidePopup();
      return 0;
    }
    break;

  case WM_TIMER:
    if (wparam == kInjectRetryTimerId) {
      ::KillTimer(hwnd, kInjectRetryTimerId);
      if (g_pending_inject && g_webview && g_navigation_ready) {
        const bool ocr_only = g_pending_ocr_only;
        g_pending_inject = false;
        g_pending_ocr_only = false;
        RunAutoPasteScript(ocr_only);
      }
    }
    return 0;

  case kWmDeferredInject:
    ::SetTimer(hwnd, kInjectRetryTimerId, 320, nullptr);
    return 0;

  case WM_CLOSE:
    HidePopup();
    return 0;

  case WM_DESTROY:
    g_dragging = false;
    g_tracking_mouse = false;
    g_navigation_ready = false;
    g_webview_initializing = false;
    g_loaded_url.clear();
    SafeRelease(g_webview);
    if (g_controller) {
      g_controller->Close();
      SafeRelease(g_controller);
    }
    SafeRelease(g_env);
    g_hwnd = nullptr;
    return 0;

  default:
    break;
  }

  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

bool EnsurePopupWindowCreated(HINSTANCE instance) {
  if (instance)
    g_instance = instance;
  if (!g_instance)
    g_instance = ::GetModuleHandleW(nullptr);

  if (g_hwnd && ::IsWindow(g_hwnd))
    return true;

  RefreshDpiScale(nullptr);

  if (!g_class_registered) {
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = AiPopupWndProc;
    wc.hInstance = g_instance;
    wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
    wc.hIcon = static_cast<HICON>(
        ::LoadImageW(g_instance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                     ::GetSystemMetrics(SM_CXICON),
                     ::GetSystemMetrics(SM_CYICON), LR_DEFAULTCOLOR));
    wc.lpszClassName = kPopupClassName;
    if (::RegisterClassExW(&wc) ||
        ::GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
      g_class_registered = true;
    }
  }

  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int w = ScalePx(488);
  const int h = ScalePx(604);
  const int margin = ScalePx(16);
  const int x = (std::max)(static_cast<int>(work.left),
                           static_cast<int>(work.right) - w - margin);
  const int y = (std::max)(static_cast<int>(work.top),
                           static_cast<int>(work.bottom) - h - margin);

  g_hwnd = ::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kPopupClassName,
      L"IRIS Link AI", WS_POPUP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, x, y, w, h,
      nullptr, nullptr, g_instance, nullptr);

  if (!g_hwnd)
    return false;

  // Apply crisp Win11 rounded corners when supported.
  DWORD corner_pref = 2; // DWMWCP_ROUND
  ::DwmSetWindowAttribute(g_hwnd, static_cast<DWMWINDOWATTRIBUTE>(33),
                          &corner_pref, sizeof(corner_pref));

  ApplyDisplayAffinity();
  InitializeWebViewAsync();
  return true;
}

void RevealNoActivate() {
  if (!g_hwnd || !::IsWindow(g_hwnd))
    return;
  ApplyDisplayAffinity();
  ::SetWindowPos(g_hwnd, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
  if (g_controller) {
    g_controller->put_IsVisible(TRUE);
  }
  ::InvalidateRect(g_hwnd, nullptr, FALSE);
}

} // namespace

void ShowWithCapture(HINSTANCE instance, const std::wstring &png_path,
                     const std::wstring &ocr_text,
                     const AiPopupConfig &config) {
  ApplyConfig(config);
  SetWindowAllowActivate(false);
  g_last_png_path = png_path;
  g_last_ocr_text = ocr_text;
  g_last_png_base64 = ReadPngFileBase64(png_path);
  g_pending_inject = true;
  g_pending_ocr_only = false;

  if (!EnsurePopupWindowCreated(instance))
    return;
  if (!png_path.empty()) {
    CopyPngFileToClipboard(png_path);
  }
  RevealNoActivate();

  if (!g_config.persist_session && g_session_dirty && g_webview) {
    g_session_dirty = false;
    ResetGuestSession();
    return;
  }

  if (g_webview) {
    StartNavigationOrInject();
  }
}

void OpenStandalone(HINSTANCE instance, const AiPopupConfig &config) {
  ApplyConfig(config);
  if (!EnsurePopupWindowCreated(instance))
    return;
  RevealNoActivate();
  if (g_webview) {
    StartNavigationOrInject();
  }
}

void HidePopup() {
  if (g_controller) {
    g_controller->put_IsVisible(FALSE);
  }
  if (g_hwnd && ::IsWindow(g_hwnd)) {
    ::ShowWindow(g_hwnd, SW_HIDE);
  }
}

void ApplyConfig(const AiPopupConfig &config) {
  const bool persist_changed =
      (config.persist_session != g_config.persist_session);
  const bool url_changed = !config.url.empty() && config.url != g_config.url;
  g_config = config;
  if (g_config.url.empty()) {
    g_config.url = kProviders[0].url;
  }
  if (g_config.preset_prompt.empty()) {
    g_config.preset_prompt = L"Answer only";
  }
  g_provider_idx = DetectProviderIndex(g_config.url);
  ApplyDisplayAffinity();
  ApplyColorSchemeToWebView();
  if (persist_changed && (g_webview || g_controller)) {
    ResetGuestSession();
  } else if (url_changed && g_webview) {
    StartNavigationOrInject();
  } else if (g_hwnd && ::IsWindow(g_hwnd)) {
    ::InvalidateRect(g_hwnd, nullptr, FALSE);
  }
}

void ResetGuestSession() {
  g_guest_gen++;
  g_session_dirty = false;
  g_loaded_url.clear();
  g_navigation_ready = false;
  SafeRelease(g_webview);
  if (g_controller) {
    g_controller->Close();
    SafeRelease(g_controller);
  }
  UpdateStatus(g_config.persist_session
                   ? L"Reloading signed-in session..."
                   : L"Starting clean guest session...");
  if (g_hwnd && ::IsWindow(g_hwnd)) {
    InitializeWebViewAsync();
  }
}

void TriggerRepaste() {
  if (!g_webview)
    return;
  if (g_navigation_ready) {
    RunAutoPasteScript(false);
  } else {
    g_pending_inject = true;
    g_pending_ocr_only = false;
  }
}

bool IsVisible() {
  return g_hwnd && ::IsWindow(g_hwnd) && ::IsWindowVisible(g_hwnd) != FALSE;
}

void ShutdownPopup() {
  if (g_hwnd && ::IsWindow(g_hwnd)) {
    ::DestroyWindow(g_hwnd);
    g_hwnd = nullptr;
  }
  SafeRelease(g_webview);
  SafeRelease(g_controller);
  SafeRelease(g_env);
  if (g_loader_dll) {
    ::FreeLibrary(g_loader_dll);
    g_loader_dll = nullptr;
    g_create_env_fn = nullptr;
  }
}

} // namespace iris_ai
