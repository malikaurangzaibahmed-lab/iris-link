#include "capture_overlay.h"

#include <dwmapi.h>
#include <objbase.h>
#include <objidl.h>
#include <gdiplus.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace iris_capture {

namespace {

constexpr const wchar_t kOverlayClassName[] = L"IRIS_LINK_GLOW_OVERLAY";
constexpr const wchar_t kSweepFrameClassName[] = L"IRIS_LINK_SWEEP_FRAME";
constexpr const wchar_t kSweepPreviewClassName[] = L"IRIS_LINK_SWEEP_PREVIEW";
constexpr const wchar_t kToastClassName[] = L"IRIS_LINK_STATUS_TOAST";
constexpr UINT_PTR kOverlayAnimTimerId = 101;
constexpr UINT_PTR kSweepTimerId = 102;
constexpr UINT_PTR kToastCloseTimerId = 201;
constexpr UINT kWmCancelOverlay = WM_APP + 77;
std::atomic<HWND> g_active_capture_hwnd{nullptr};

bool GetPngEncoderClsid(CLSID* out_clsid) {
  UINT num = 0;
  UINT size = 0;
  Gdiplus::GetImageEncodersSize(&num, &size);
  if (size == 0) return false;

  std::vector<BYTE> buffer(size);
  auto* encoders = reinterpret_cast<Gdiplus::ImageCodecInfo*>(buffer.data());
  if (Gdiplus::GetImageEncoders(num, size, encoders) != Gdiplus::Ok) {
    return false;
  }

  for (UINT i = 0; i < num; ++i) {
    if (::wcscmp(encoders[i].MimeType, L"image/png") == 0) {
      *out_clsid = encoders[i].Clsid;
      return true;
    }
  }
  return false;
}

std::wstring CreateGuidString() {
  GUID guid = {};
  if (FAILED(::CoCreateGuid(&guid))) {
    wchar_t fallback[64] = {};
    ::swprintf_s(fallback, L"cap_%llu", ::GetTickCount64());
    return fallback;
  }
  wchar_t buf[64] = {};
  ::swprintf_s(
      buf,
      L"%08lx-%04x-%04x-%02x%02x-%02x%02x%02x%02x%02x%02x",
      guid.Data1, guid.Data2, guid.Data3, guid.Data4[0], guid.Data4[1],
      guid.Data4[2], guid.Data4[3], guid.Data4[4], guid.Data4[5], guid.Data4[6],
      guid.Data4[7]);
  return buf;
}

void AddRoundedRectPath(Gdiplus::GraphicsPath& path,
                        const Gdiplus::RectF& rect,
                        float radius) {
  const float d = radius * 2.0f;
  path.AddArc(rect.X, rect.Y, d, d, 180.0f, 90.0f);
  path.AddArc(rect.GetRight() - d, rect.Y, d, d, 270.0f, 90.0f);
  path.AddArc(rect.GetRight() - d, rect.GetBottom() - d, d, d, 0.0f, 90.0f);
  path.AddArc(rect.X, rect.GetBottom() - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

struct MonitorListCtx {
  std::vector<RECT> rects;
};

BOOL CALLBACK EnumMonitorProc(HMONITOR /*mon*/,
                              HDC /*dc*/,
                              LPRECT rect,
                              LPARAM lparam) {
  if (rect) {
    auto* ctx = reinterpret_cast<MonitorListCtx*>(lparam);
    ctx->rects.push_back(*rect);
  }
  return TRUE;
}

struct OverlayState {
  int vs_x = 0;
  int vs_y = 0;
  int vs_w = 0;
  int vs_h = 0;
  std::vector<RECT> monitors;
  std::wstring hint_text;

  bool dragging = false;
  bool right_cancelling = false;
  bool confirmed = false;
  bool shift_held = false;
  bool done = false;
  POINT start_pt = {};
  POINT end_pt = {};
  ULONGLONG start_tick = 0;

  HDC mem_dc = nullptr;
  HBITMAP dib_bmp = nullptr;
  HBITMAP old_bmp = nullptr;
};

void RenderOverlay(HWND hwnd, OverlayState* state) {
  if (!state || !state->mem_dc || state->vs_w <= 0 || state->vs_h <= 0) {
    return;
  }

  Gdiplus::Graphics g(state->mem_dc);
  g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
  g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

  g.Clear(Gdiplus::Color(2, 10, 16, 28));

  const ULONGLONG elapsed = ::GetTickCount64() - state->start_tick;
  const double pulse =
      0.80 + 0.20 * std::sin(static_cast<double>(elapsed) * 0.0055);
  const BYTE edge_alpha = static_cast<BYTE>(std::lround(195.0 * pulse));
  const BYTE rim_alpha = static_cast<BYTE>(std::lround(235.0 * pulse));

  int sel_x = 0;
  int sel_y = 0;
  int sel_w = 0;
  int sel_h = 0;
  if (state->dragging) {
    sel_x = (std::min)(state->start_pt.x, state->end_pt.x);
    sel_y = (std::min)(state->start_pt.y, state->end_pt.y);
    sel_w = std::abs(state->end_pt.x - state->start_pt.x);
    sel_h = std::abs(state->end_pt.y - state->start_pt.y);

    if (sel_w > 2 && sel_h > 2) {
      Gdiplus::Region clip_region(
          Gdiplus::Rect(0, 0, state->vs_w, state->vs_h));
      clip_region.Exclude(Gdiplus::Rect(sel_x, sel_y, sel_w, sel_h));
      g.SetClip(&clip_region, Gdiplus::CombineModeReplace);
      Gdiplus::SolidBrush scrim_brush(Gdiplus::Color(94, 8, 11, 18));
      g.FillRectangle(&scrim_brush, 0, 0, state->vs_w, state->vs_h);
      g.ResetClip();
    }
  }

  const Gdiplus::Color glow_blue(edge_alpha, 47, 123, 255);
  const Gdiplus::Color glow_aqua(edge_alpha, 50, 197, 255);
  const Gdiplus::Color glow_teal(static_cast<BYTE>(edge_alpha * 3 / 4), 45, 212,
                                 191);
  const Gdiplus::Color glow_clear(0, 47, 123, 255);
  constexpr float kGlowThickness = 46.0f;

  for (const auto& mon : state->monitors) {
    const float mx = static_cast<float>(mon.left - state->vs_x);
    const float my = static_cast<float>(mon.top - state->vs_y);
    const float mw = static_cast<float>(mon.right - mon.left);
    const float mh = static_cast<float>(mon.bottom - mon.top);
    if (mw <= 0 || mh <= 0) continue;

    {
      Gdiplus::LinearGradientBrush brush(
          Gdiplus::PointF(mx, my),
          Gdiplus::PointF(mx, my + kGlowThickness), glow_aqua, glow_clear);
      Gdiplus::Color cols[3] = {glow_aqua, glow_teal, glow_clear};
      Gdiplus::REAL pos[3] = {0.0f, 0.36f, 1.0f};
      brush.SetInterpolationColors(cols, pos, 3);
      g.FillRectangle(&brush, mx, my, mw, kGlowThickness);
    }
    {
      Gdiplus::LinearGradientBrush brush(
          Gdiplus::PointF(mx, my + mh),
          Gdiplus::PointF(mx, my + mh - kGlowThickness), glow_blue, glow_clear);
      Gdiplus::Color cols[3] = {glow_blue, glow_aqua, glow_clear};
      Gdiplus::REAL pos[3] = {0.0f, 0.36f, 1.0f};
      brush.SetInterpolationColors(cols, pos, 3);
      g.FillRectangle(&brush, mx, my + mh - kGlowThickness, mw, kGlowThickness);
    }
    {
      Gdiplus::LinearGradientBrush brush(
          Gdiplus::PointF(mx, my),
          Gdiplus::PointF(mx + kGlowThickness, my), glow_blue, glow_clear);
      Gdiplus::Color cols[3] = {glow_blue, glow_aqua, glow_clear};
      Gdiplus::REAL pos[3] = {0.0f, 0.36f, 1.0f};
      brush.SetInterpolationColors(cols, pos, 3);
      g.FillRectangle(&brush, mx, my, kGlowThickness, mh);
    }
    {
      Gdiplus::LinearGradientBrush brush(
          Gdiplus::PointF(mx + mw, my),
          Gdiplus::PointF(mx + mw - kGlowThickness, my), glow_aqua, glow_clear);
      Gdiplus::Color cols[3] = {glow_aqua, glow_blue, glow_clear};
      Gdiplus::REAL pos[3] = {0.0f, 0.36f, 1.0f};
      brush.SetInterpolationColors(cols, pos, 3);
      g.FillRectangle(&brush, mx + mw - kGlowThickness, my, kGlowThickness, mh);
    }

    Gdiplus::GraphicsPath rim_path;
    AddRoundedRectPath(
        rim_path,
        Gdiplus::RectF(mx + 1.5f, my + 1.5f, mw - 3.0f, mh - 3.0f), 14.0f);
    Gdiplus::LinearGradientBrush rim_brush(
        Gdiplus::PointF(mx, my), Gdiplus::PointF(mx + mw, my + mh),
        Gdiplus::Color(rim_alpha, 50, 197, 255),
        Gdiplus::Color(rim_alpha, 47, 123, 255));
    Gdiplus::Pen rim_pen(&rim_brush, 2.2f);
    g.DrawPath(&rim_pen, &rim_path);
  }

  if (!state->dragging) {
    POINT cur = {};
    ::GetCursorPos(&cur);
    RECT active_mon = state->monitors.empty()
                          ? RECT{state->vs_x, state->vs_y,
                                 state->vs_x + state->vs_w,
                                 state->vs_y + state->vs_h}
                          : state->monitors.front();
    for (const auto& mon : state->monitors) {
      if (::PtInRect(&mon, cur)) {
        active_mon = mon;
        break;
      }
    }

    const float mon_center_x = static_cast<float>(
        (active_mon.left + active_mon.right) / 2 - state->vs_x);
    const float mon_top_y =
        static_cast<float>(active_mon.top - state->vs_y) + 22.0f;

    Gdiplus::FontFamily var_ff(L"Segoe UI Variable Text");
    Gdiplus::FontFamily reg_ff(L"Segoe UI");
    Gdiplus::Font font(
        var_ff.GetLastStatus() == Gdiplus::Ok ? &var_ff : &reg_ff, 12.5f,
        Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    const std::wstring& msg =
        state->hint_text.empty()
            ? L"IRIS Link  ·  Drag region to OCR  ·  Shift+Drag Spotlight Sweep  ·  Esc cancel"
            : state->hint_text;

    Gdiplus::RectF layout_box(0, 0, 1080.0f, 40.0f);
    Gdiplus::RectF text_bounds;
    g.MeasureString(msg.c_str(), -1, &font, layout_box, &text_bounds);

    const float pill_w = text_bounds.Width + 52.0f;
    const float pill_h = 38.0f;
    const Gdiplus::RectF pill_rect(mon_center_x - pill_w / 2.0f, mon_top_y,
                                   pill_w, pill_h);

    Gdiplus::GraphicsPath pill_path;
    AddRoundedRectPath(pill_path, pill_rect, 19.0f);

    Gdiplus::SolidBrush pill_bg(Gdiplus::Color(246, 20, 24, 34));
    g.FillPath(&pill_bg, &pill_path);
    Gdiplus::LinearGradientBrush pill_rim_brush(
        Gdiplus::PointF(pill_rect.X, pill_rect.Y),
        Gdiplus::PointF(pill_rect.GetRight(), pill_rect.GetBottom()),
        Gdiplus::Color(215, 50, 197, 255),
        Gdiplus::Color(215, 47, 123, 255));
    Gdiplus::Pen pill_border(&pill_rim_brush, 1.3f);
    g.DrawPath(&pill_border, &pill_path);

    // Vector IRIS aperture emblem inside Fluid Cloud pill
    const float ring_s = 12.0f;
    const float ring_x = pill_rect.X + 15.0f;
    const float ring_y = pill_rect.Y + (pill_h - ring_s) * 0.5f;
    Gdiplus::Pen ring_pen(Gdiplus::Color(255, 50, 197, 255), 2.0f);
    g.DrawEllipse(&ring_pen, ring_x, ring_y, ring_s, ring_s);
    Gdiplus::SolidBrush core_brush(Gdiplus::Color(255, 10, 89, 247));
    g.FillEllipse(&core_brush, ring_x + 3.5f, ring_y + 3.5f, 5.0f, 5.0f);

    Gdiplus::SolidBrush text_brush(Gdiplus::Color(255, 242, 245, 250));
    g.DrawString(msg.c_str(), -1, &font,
                 Gdiplus::PointF(pill_rect.X + 34.0f, pill_rect.Y + 11.0f),
                 &text_brush);
  }

  if (state->dragging && sel_w > 2 && sel_h > 2) {
    const bool shift_down = (::GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
    const float fx = static_cast<float>(sel_x);
    const float fy = static_cast<float>(sel_y);
    const float fw = static_cast<float>(sel_w);
    const float fh = static_cast<float>(sel_h);

    Gdiplus::Pen sel_pen(
        shift_down ? Gdiplus::Color(255, 52, 211, 153)
                   : Gdiplus::Color(255, 50, 197, 255),
        2.0f);
    g.DrawRectangle(&sel_pen, fx, fy, fw, fh);

    Gdiplus::Pen corner_pen(Gdiplus::Color(255, 255, 255, 255), 3.0f);
    corner_pen.SetStartCap(Gdiplus::LineCapRound);
    corner_pen.SetEndCap(Gdiplus::LineCapRound);
    const float c = (std::min)(16.0f, (std::min)(fw, fh) * 0.4f);
    g.DrawLine(&corner_pen, fx, fy, fx + c, fy);
    g.DrawLine(&corner_pen, fx, fy, fx, fy + c);
    g.DrawLine(&corner_pen, fx + fw - c, fy, fx + fw, fy);
    g.DrawLine(&corner_pen, fx + fw, fy, fx + fw, fy + c);
    g.DrawLine(&corner_pen, fx, fy + fh, fx + c, fy + fh);
    g.DrawLine(&corner_pen, fx, fy + fh - c, fx, fy + fh);
    g.DrawLine(&corner_pen, fx + fw - c, fy + fh, fx + fw, fy + fh);
    g.DrawLine(&corner_pen, fx + fw, fy + fh - c, fx + fw, fy + fh);

    wchar_t dim_buf[72] = {};
    if (shift_down) {
      ::swprintf_s(dim_buf, L"%d × %d  ·  Spotlight", sel_w, sel_h);
    } else {
      ::swprintf_s(dim_buf, L"%d × %d", sel_w, sel_h);
    }
    Gdiplus::FontFamily ff(L"Segoe UI");
    Gdiplus::Font dim_font(&ff, 12.0f, Gdiplus::FontStyleBold,
                           Gdiplus::UnitPixel);
    Gdiplus::RectF dim_bounds;
    g.MeasureString(dim_buf, -1, &dim_font, Gdiplus::PointF(0, 0), &dim_bounds);

    const float badge_w = dim_bounds.Width + 22.0f;
    const float badge_h = 26.0f;
    const float badge_x =
        (std::min)(fx, static_cast<float>(state->vs_w) - badge_w - 8.0f);
    const float badge_y = (fy >= badge_h + 10.0f) ? (fy - badge_h - 6.0f)
                                                  : (fy + fh + 6.0f);

    Gdiplus::GraphicsPath badge_path;
    AddRoundedRectPath(badge_path,
                       Gdiplus::RectF(badge_x, badge_y, badge_w, badge_h),
                       13.0f);
    Gdiplus::SolidBrush badge_bg(Gdiplus::Color(246, 20, 24, 34));
    g.FillPath(&badge_bg, &badge_path);
    Gdiplus::Pen badge_border(
        shift_down ? Gdiplus::Color(220, 52, 211, 153)
                   : Gdiplus::Color(220, 50, 197, 255),
        1.2f);
    g.DrawPath(&badge_border, &badge_path);
    Gdiplus::SolidBrush badge_fg(Gdiplus::Color(255, 242, 245, 250));
    g.DrawString(dim_buf, -1, &dim_font,
                 Gdiplus::PointF(badge_x + 11.0f, badge_y + 5.0f), &badge_fg);
  }

  POINT src_pt = {0, 0};
  POINT dst_pt = {state->vs_x, state->vs_y};
  SIZE win_size = {state->vs_w, state->vs_h};
  BLENDFUNCTION blend = {};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;

  ::UpdateLayeredWindow(hwnd, nullptr, &dst_pt, &win_size, state->mem_dc,
                        &src_pt, 0, &blend, ULW_ALPHA);
}

LRESULT CALLBACK OverlayWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                  LPARAM lparam) {
  auto* state =
      reinterpret_cast<OverlayState*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));

  switch (msg) {
    case WM_NCCREATE: {
      auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                          reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
      return TRUE;
    }

    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case 0x024B:  // WM_POINTERACTIVATE
      return 3;   // PA_NOACTIVATE

    case WM_NCACTIVATE:
      return TRUE;

    case WM_ACTIVATE:
    case WM_SETFOCUS:
      return 0;

    case WM_SETCURSOR:
      ::SetCursor(::LoadCursorW(nullptr, IDC_CROSS));
      return TRUE;

    case WM_KEYDOWN:
      if (wparam == VK_ESCAPE && state) {
        state->confirmed = false;
        state->done = true;
        ::DestroyWindow(hwnd);
        return 0;
      }
      break;

    case WM_RBUTTONDOWN:
      if (state) {
        state->right_cancelling = true;
        return 0;
      }
      break;

    case WM_RBUTTONUP:
      if (state) {
        state->right_cancelling = false;
        state->confirmed = false;
        state->done = true;
        ::DestroyWindow(hwnd);
        return 0;
      }
      break;

    case WM_LBUTTONDOWN:
      if (state) {
        ::SetCapture(hwnd);
        state->dragging = true;
        state->shift_held = (::GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
        state->start_pt.x = static_cast<short>(LOWORD(lparam));
        state->start_pt.y = static_cast<short>(HIWORD(lparam));
        state->end_pt = state->start_pt;
        RenderOverlay(hwnd, state);
        return 0;
      }
      break;

    case WM_MOUSEMOVE:
      if (state && state->dragging) {
        state->end_pt.x = static_cast<short>(LOWORD(lparam));
        state->end_pt.y = static_cast<short>(HIWORD(lparam));
        if ((::GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0) {
          state->shift_held = true;
        }
        RenderOverlay(hwnd, state);
        return 0;
      }
      break;

    case WM_LBUTTONUP:
      if (state && state->dragging) {
        ::ReleaseCapture();
        state->dragging = false;
        state->end_pt.x = static_cast<short>(LOWORD(lparam));
        state->end_pt.y = static_cast<short>(HIWORD(lparam));
        if ((::GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0) {
          state->shift_held = true;
        }
        const int rw = std::abs(state->end_pt.x - state->start_pt.x);
        const int rh = std::abs(state->end_pt.y - state->start_pt.y);
        if (rw >= 12 && rh >= 12) {
          state->confirmed = true;
          state->done = true;
          ::DestroyWindow(hwnd);
        } else {
          // Tiny tap/click without dragging should NOT auto-close the glow overlay.
          RenderOverlay(hwnd, state);
        }
        return 0;
      }
      break;

    case kWmCancelOverlay:
      if (state) {
        if (state->dragging) {
          ::ReleaseCapture();
          state->dragging = false;
        }
        state->confirmed = false;
        state->done = true;
        ::DestroyWindow(hwnd);
        return 0;
      }
      break;

    case WM_TIMER:
      if (wparam == kOverlayAnimTimerId && state && !state->done) {
        if ((::GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0) {
          state->confirmed = false;
          state->done = true;
          ::DestroyWindow(hwnd);
          return 0;
        }
        RenderOverlay(hwnd, state);
        return 0;
      }
      break;

    case WM_DESTROY:
      ::KillTimer(hwnd, kOverlayAnimTimerId);
      if (state) {
        state->done = true;
      }
      return 0;

    default:
      break;
  }

  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

// ============================================================================
// Spotlight Sweep Live Compositor (reveals whole line as cursor sweeps)
// ============================================================================

struct SweepState {
  RECT capture_rect = {};
  int rw = 0;
  int rh = 0;
  int duration_ms = 4000;
  float dpi_scale = 1.0f;
  ULONGLONG start_tick = 0;

  bool done = false;
  bool confirmed = false;
  bool baseline_seeded = false;
  float last_clear_radius = 50.0f;

  HDC screen_dc = nullptr;
  HDC src_dc = nullptr;
  HBITMAP src_bmp = nullptr;
  HBITMAP old_src_bmp = nullptr;
  uint32_t* src_bits = nullptr;

  uint32_t* comp_bits = nullptr;
  std::vector<uint32_t> comp_storage;
  std::vector<float> best_dist;
  std::vector<uint8_t> revealed;
  int revealed_pixels = 0;

  HWND frame_hwnd = nullptr;
  HWND preview_hwnd = nullptr;
  int preview_x = 0;
  int preview_y = 0;
  int preview_w = 0;
  int preview_h = 0;
  int img_x = 12;
  int img_y = 42;
  int img_w = 0;
  int img_h = 0;
  Gdiplus::RectF done_btn_rect;
  Gdiplus::RectF cancel_btn_rect;

  HDC preview_dc = nullptr;
  HBITMAP preview_bmp = nullptr;
  HBITMAP old_preview_bmp = nullptr;
};

void RenderSweepFrameBorder(HWND hwnd, int rw, int rh) {
  const int fw = rw + 8;
  const int fh = rh + 8;

  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = fw;
  bmi.bmiHeader.biHeight = -fh;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP bmp =
      ::CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (bmp) {
    HGDIOBJ old = ::SelectObject(mem_dc, bmp);
    {
      Gdiplus::Graphics g(mem_dc);
      g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
      g.Clear(Gdiplus::Color(0, 0, 0, 0));

      Gdiplus::GraphicsPath frame_path;
      AddRoundedRectPath(
          frame_path,
          Gdiplus::RectF(1.5f, 1.5f, static_cast<float>(fw - 3),
                         static_cast<float>(fh - 3)),
          8.0f);
      Gdiplus::Pen glow_pen(Gdiplus::Color(230, 52, 211, 153), 2.4f);
      g.DrawPath(&glow_pen, &frame_path);
    }

    RECT wr = {};
    ::GetWindowRect(hwnd, &wr);
    POINT src_pt = {0, 0};
    POINT dst_pt = {wr.left, wr.top};
    SIZE sz = {fw, fh};
    BLENDFUNCTION blend = {};
    blend.BlendOp = AC_SRC_OVER;
    blend.SourceConstantAlpha = 255;
    blend.AlphaFormat = AC_SRC_ALPHA;
    ::UpdateLayeredWindow(hwnd, screen_dc, &dst_pt, &sz, mem_dc, &src_pt, 0,
                          &blend, ULW_ALPHA);
    ::SelectObject(mem_dc, old);
    ::DeleteObject(bmp);
  }
  ::DeleteDC(mem_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

void RenderSweepPreview(SweepState* s) {
  if (!s || !s->preview_hwnd || !s->preview_dc) return;

  {
    Gdiplus::Graphics g(s->preview_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    Gdiplus::RectF card(1.0f, 1.0f, static_cast<float>(s->preview_w - 2),
                        static_cast<float>(s->preview_h - 2));
    Gdiplus::GraphicsPath bg_path;
    AddRoundedRectPath(bg_path, card, 18.0f);

    Gdiplus::SolidBrush bg(Gdiplus::Color(248, 20, 24, 34));
    g.FillPath(&bg, &bg_path);
    Gdiplus::LinearGradientBrush border_grad(
        Gdiplus::PointF(0, 0), Gdiplus::PointF(card.Width, card.Height),
        Gdiplus::Color(215, 50, 197, 255), Gdiplus::Color(215, 47, 123, 255));
    Gdiplus::Pen border(&border_grad, 1.25f);
    g.DrawPath(&border, &bg_path);

    // Vector IRIS aperture emblem
    Gdiplus::Pen ring_p(Gdiplus::Color(255, 50, 197, 255), 1.8f);
    g.DrawEllipse(&ring_p, 13.0f, 14.0f, 10.0f, 10.0f);
    Gdiplus::SolidBrush dot(Gdiplus::Color(255, 10, 89, 247));
    g.FillEllipse(&dot, 16.0f, 17.0f, 4.0f, 4.0f);

    const ULONGLONG elapsed = ::GetTickCount64() - s->start_tick;
    const int total_px = (std::max)(1, s->rw * s->rh);
    const int pct = (std::min)(
        100, static_cast<int>((static_cast<long long>(s->revealed_pixels) *
                               100LL) /
                              static_cast<long long>(total_px)));

    wchar_t hdr[128] = {};
    if (s->duration_ms > 0) {
      const int rem_ms =
          (std::max)(0, s->duration_ms - static_cast<int>(elapsed));
      const double rem_sec = static_cast<double>(rem_ms) / 1000.0;
      ::swprintf_s(hdr,
                   L"Noise Shield / Spotlight Sweep (%.1fs)  ·  %d%% swept",
                   rem_sec, pct);
    } else {
      const double el_sec = static_cast<double>(elapsed) / 1000.0;
      ::swprintf_s(hdr,
                   L"Sweep Cutout (%.1fs)  ·  %d%% clear  ·  Ctrl+Wiggle or Right-Click sends",
                   el_sec, pct);
    }

    Gdiplus::FontFamily ff(L"Segoe UI");
    Gdiplus::Font hdr_font(&ff, 12.5f, Gdiplus::FontStyleBold,
                           Gdiplus::UnitPixel);
    Gdiplus::SolidBrush fg(Gdiplus::Color(255, 241, 245, 249));
    g.DrawString(hdr, -1, &hdr_font, Gdiplus::PointF(28.0f, 12.0f), &fg);

    // Action buttons: Done & Send / Cancel
    Gdiplus::Font btn_font(&ff, 11.5f, Gdiplus::FontStyleBold,
                           Gdiplus::UnitPixel);

    s->cancel_btn_rect =
        Gdiplus::RectF(static_cast<float>(s->preview_w - 74), 8.0f, 62.0f, 24.0f);
    Gdiplus::GraphicsPath cancel_path;
    AddRoundedRectPath(cancel_path, s->cancel_btn_rect, 12.0f);
    Gdiplus::SolidBrush cancel_bg(Gdiplus::Color(240, 29, 34, 48));
    g.FillPath(&cancel_bg, &cancel_path);
    Gdiplus::Pen cancel_rim(Gdiplus::Color(200, 42, 50, 68), 1.0f);
    g.DrawPath(&cancel_rim, &cancel_path);
    g.DrawString(L"Cancel", -1, &btn_font,
                 Gdiplus::PointF(s->cancel_btn_rect.X + 12.0f,
                                 s->cancel_btn_rect.Y + 4.5f),
                 &fg);

    s->done_btn_rect = Gdiplus::RectF(static_cast<float>(s->preview_w - 172),
                                      8.0f, 90.0f, 24.0f);
    Gdiplus::GraphicsPath done_path;
    AddRoundedRectPath(done_path, s->done_btn_rect, 12.0f);
    Gdiplus::SolidBrush done_bg(Gdiplus::Color(250, 10, 89, 247));
    g.FillPath(&done_bg, &done_path);
    g.DrawString(L"Done & Send", -1, &btn_font,
                 Gdiplus::PointF(s->done_btn_rect.X + 10.0f,
                                 s->done_btn_rect.Y + 4.5f),
                 &fg);

    // Composite bitmap preview frame
    Gdiplus::RectF img_box(static_cast<float>(s->img_x),
                           static_cast<float>(s->img_y),
                           static_cast<float>(s->img_w),
                           static_cast<float>(s->img_h));
    Gdiplus::SolidBrush img_back(Gdiplus::Color(255, 11, 13, 18));
    g.FillRectangle(&img_back, img_box);

    Gdiplus::Bitmap live_bmp(
        s->rw, s->rh, s->rw * 4, PixelFormat32bppARGB,
        reinterpret_cast<BYTE*>(s->comp_bits));
    g.DrawImage(&live_bmp, img_box);

    Gdiplus::Pen img_rim(Gdiplus::Color(180, 35, 41, 56), 1.0f);
    g.DrawRectangle(&img_rim, img_box);
  }

  POINT src_pt = {0, 0};
  POINT dst_pt = {s->preview_x, s->preview_y};
  SIZE sz = {s->preview_w, s->preview_h};
  BLENDFUNCTION blend = {};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;
  ::UpdateLayeredWindow(s->preview_hwnd, nullptr, &dst_pt, &sz, s->preview_dc,
                        &src_pt, 0, &blend, ULW_ALPHA);
}

inline int PixelLuma(uint32_t px) {
  const int b = static_cast<int>(px & 0xFFu);
  const int g = static_cast<int>((px >> 8) & 0xFFu);
  const int r = static_cast<int>((px >> 16) & 0xFFu);
  return (r * 77 + g * 150 + b * 29) >> 8;
}

int PatchStaticEnergy(const uint32_t* bits, int rw, int rh, int cx, int cy,
                      int* out_mean_luma) {
  if (!bits || cx < 2 || cy < 2 || cx >= rw - 2 || cy >= rh - 2) {
    if (out_mean_luma) *out_mean_luma = 128;
    return 0;
  }
  int lumas[5][5] = {};
  int luma_sum = 0;
  for (int dy = -2; dy <= 2; ++dy) {
    const uint32_t* row = bits + static_cast<size_t>(cy + dy) * rw;
    for (int dx = -2; dx <= 2; ++dx) {
      const int l = PixelLuma(row[cx + dx]);
      lumas[dy + 2][dx + 2] = l;
      luma_sum += l;
    }
  }
  if (out_mean_luma) {
    *out_mean_luma = luma_sum / 25;
  }
  int high_freq_edges = 0;
  for (int y = 0; y < 5; ++y) {
    for (int x = 0; x < 5; ++x) {
      if (x + 1 < 5 && std::abs(lumas[y][x] - lumas[y][x + 1]) > 34) {
        ++high_freq_edges;
      }
      if (y + 1 < 5 && std::abs(lumas[y][x] - lumas[y + 1][x]) > 34) {
        ++high_freq_edges;
      }
    }
  }
  return high_freq_edges;
}

float EstimateClearCutoutRadius(const SweepState* s, float cx, float cy) {
  const float dpi = s->dpi_scale;
  const float fallback_r = 46.0f * dpi;
  const int icx = static_cast<int>(std::lround(cx));
  const int icy = static_cast<int>(std::lround(cy));
  if (icx < 4 || icy < 4 || icx >= s->rw - 4 || icy >= s->rh - 4) {
    return fallback_r;
  }

  int center_luma = 200;
  const int center_energy =
      PatchStaticEnergy(s->src_bits, s->rw, s->rh, icx, icy, &center_luma);
  // If cursor itself is not currently inside a clean hole (or moved over static),
  // avoid shrinking dynamically from noise.
  if (center_energy >= 18) {
    return fallback_r;
  }

  static constexpr float kDirs[8][2] = {
      {1.0f, 0.0f},   {-1.0f, 0.0f},   {0.0f, 1.0f},   {0.0f, -1.0f},
      {0.966f, 0.259f}, {-0.966f, 0.259f}, {0.966f, -0.259f}, {-0.966f, -0.259f},
  };

  float found_radii[8] = {};
  int found_count = 0;
  const float max_r = 150.0f * dpi;
  const float step = 5.0f * dpi;

  for (int d = 0; d < 8; ++d) {
    const float vx = kDirs[d][0];
    const float vy = kDirs[d][1];
    bool prev_wall = false;
    float prev_r = 0.0f;

    for (float r = 16.0f * dpi; r <= max_r; r += step) {
      const int px = static_cast<int>(std::lround(cx + vx * r));
      const int py = static_cast<int>(std::lround(cy + vy * r));
      if (px < 3 || py < 3 || px >= s->rw - 3 || py >= s->rh - 3) {
        break;
      }

      int mean_luma = 128;
      const int energy =
          PatchStaticEnergy(s->src_bits, s->rw, s->rh, px, py, &mean_luma);
      const bool is_static_wall = (energy >= 14);
      const bool is_dark_mask_wall = (center_luma > 85 && mean_luma < 24);
      const bool is_wall = is_static_wall || is_dark_mask_wall;

      if (is_wall && prev_wall) {
        found_radii[found_count++] = prev_r;
        break;
      }
      prev_wall = is_wall;
      prev_r = r;
    }
  }

  if (found_count > 0) {
    std::sort(found_radii, found_radii + found_count);
    const float raw_r = found_radii[found_count / 2] - 4.0f * dpi;
    return (std::max)(26.0f * dpi, (std::min)(raw_r, 128.0f * dpi));
  }
  return fallback_r;
}

void SampleAndCompositeFrame(SweepState* s) {
  if (!s || !s->src_dc || !s->screen_dc || !s->src_bits || !s->comp_bits) {
    return;
  }

  if (!::BitBlt(s->src_dc, 0, 0, s->rw, s->rh, s->screen_dc,
                s->capture_rect.left, s->capture_rect.top,
                SRCCOPY | CAPTUREBLT)) {
    return;
  }

  const size_t total = static_cast<size_t>(s->rw) * static_cast<size_t>(s->rh);
  if (!s->baseline_seeded) {
    for (size_t i = 0; i < total; ++i) {
      s->comp_bits[i] = (s->src_bits[i] & 0x00FFFFFFu) | 0xFF000000u;
    }
    s->baseline_seeded = true;
  }

  POINT cur = {};
  ::GetCursorPos(&cur);
  const float cx = static_cast<float>(cur.x - s->capture_rect.left);
  const float cy = static_cast<float>(cur.y - s->capture_rect.top);

  const float r_clear = EstimateClearCutoutRadius(s, cx, cy);
  s->last_clear_radius = r_clear;

  if (cx < -r_clear || cy < -r_clear || cx > static_cast<float>(s->rw) + r_clear ||
      cy > static_cast<float>(s->rh) + r_clear) {
    return;
  }

  const int min_x = (std::max)(0, static_cast<int>(std::floor(cx - r_clear)));
  const int max_x =
      (std::min)(s->rw - 1, static_cast<int>(std::ceil(cx + r_clear)));
  const int min_y = (std::max)(0, static_cast<int>(std::floor(cy - r_clear)));
  const int max_y =
      (std::min)(s->rh - 1, static_cast<int>(std::ceil(cy + r_clear)));
  const float r_sq = r_clear * r_clear;

  for (int y = min_y; y <= max_y; ++y) {
    const float dy = static_cast<float>(y) - cy;
    const size_t row_off = static_cast<size_t>(y) * static_cast<size_t>(s->rw);
    for (int x = min_x; x <= max_x; ++x) {
      const float dx = static_cast<float>(x) - cx;
      const float d2 = dx * dx + dy * dy;
      if (d2 > r_sq) continue;

      const size_t idx = row_off + static_cast<size_t>(x);
      if (d2 < s->best_dist[idx]) {
        s->best_dist[idx] = d2;
        s->comp_bits[idx] = (s->src_bits[idx] & 0x00FFFFFFu) | 0xFF000000u;
        if (s->revealed[idx] == 0) {
          s->revealed[idx] = 1;
          ++s->revealed_pixels;
        }
      }
    }
  }
}

LRESULT CALLBACK SweepFrameWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                     LPARAM lparam) {
  if (msg == WM_NCHITTEST) return HTTRANSPARENT;
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

LRESULT CALLBACK SweepPreviewWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                       LPARAM lparam) {
  auto* state =
      reinterpret_cast<SweepState*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));

  switch (msg) {
    case WM_NCCREATE: {
      auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                          reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
      return TRUE;
    }

    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case 0x024B:  // WM_POINTERACTIVATE
      return 3;   // PA_NOACTIVATE

    case WM_NCACTIVATE:
      return TRUE;

    case WM_ACTIVATE:
    case WM_SETFOCUS:
      return 0;

    case WM_LBUTTONUP:
      if (state) {
        const float px = static_cast<float>(static_cast<short>(LOWORD(lparam)));
        const float py = static_cast<float>(static_cast<short>(HIWORD(lparam)));
        if (state->done_btn_rect.Contains(px, py)) {
          state->confirmed = true;
          state->done = true;
          return 0;
        }
        if (state->cancel_btn_rect.Contains(px, py)) {
          state->confirmed = false;
          state->done = true;
          return 0;
        }
      }
      break;

    case kWmCancelOverlay:
    case WM_RBUTTONUP:
    case WM_CLOSE:
      if (state && !state->done) {
        SampleAndCompositeFrame(state);
        state->confirmed = true;
        state->done = true;
      }
      return 0;

    case WM_TIMER:
      if (wparam == kSweepTimerId && state && !state->done) {
        if ((::GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0) {
          state->confirmed = false;
          state->done = true;
          return 0;
        }
        if ((::GetAsyncKeyState(VK_RETURN) & 0x8000) != 0) {
          SampleAndCompositeFrame(state);
          state->confirmed = true;
          state->done = true;
          return 0;
        }
        SampleAndCompositeFrame(state);
        RenderSweepPreview(state);

        if (state->duration_ms > 0) {
          const ULONGLONG elapsed = ::GetTickCount64() - state->start_tick;
          if (elapsed >= static_cast<ULONGLONG>(state->duration_ms)) {
            state->confirmed = true;
            state->done = true;
          }
        }
        return 0;
      }
      break;

    default:
      break;
  }

  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

struct ToastState {
  std::wstring title;
  std::wstring subtitle;
  bool is_accent = true;
};

void RenderToast(HWND hwnd, const ToastState* toast, int width, int height) {
  if (!toast) return;
  HDC screen_dc = ::GetDC(nullptr);
  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width;
  bmi.bmiHeader.biHeight = -height;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP bmp =
      ::CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!bmp) {
    ::DeleteDC(mem_dc);
    ::ReleaseDC(nullptr, screen_dc);
    return;
  }
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, bmp);

  {
    Gdiplus::Graphics g(mem_dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));

    Gdiplus::RectF card(2.0f, 2.0f, static_cast<float>(width - 4),
                        static_cast<float>(height - 4));
    Gdiplus::GraphicsPath path;
    AddRoundedRectPath(path, card, 18.0f);

    Gdiplus::SolidBrush bg(Gdiplus::Color(248, 20, 24, 34));
    g.FillPath(&bg, &path);

    Gdiplus::Color border_col = toast->is_accent
                                    ? Gdiplus::Color(210, 47, 123, 255)
                                    : Gdiplus::Color(210, 251, 191, 36);
    Gdiplus::Pen clean_border(border_col, 1.25f);
    g.DrawPath(&clean_border, &path);

    Gdiplus::Pen t_ring(toast->is_accent
                            ? Gdiplus::Color(255, 50, 197, 255)
                            : Gdiplus::Color(255, 251, 191, 36),
                        1.8f);
    g.DrawEllipse(&t_ring, 14.0f, 20.0f, 11.0f, 11.0f);
    Gdiplus::SolidBrush dot(toast->is_accent
                                ? Gdiplus::Color(255, 10, 89, 247)
                                : Gdiplus::Color(255, 251, 191, 36));
    g.FillEllipse(&dot, 17.5f, 23.5f, 4.0f, 4.0f);

    Gdiplus::FontFamily ff(L"Segoe UI");
    Gdiplus::Font title_font(&ff, 13.5f, Gdiplus::FontStyleBold,
                             Gdiplus::UnitPixel);
    Gdiplus::Font sub_font(&ff, 12.0f, Gdiplus::FontStyleRegular,
                           Gdiplus::UnitPixel);
    Gdiplus::SolidBrush fg(Gdiplus::Color(255, 241, 245, 249));
    Gdiplus::SolidBrush muted(Gdiplus::Color(255, 163, 173, 194));

    g.DrawString(toast->title.c_str(), -1, &title_font,
                 Gdiplus::PointF(34.0f, 13.0f), &fg);
    g.DrawString(toast->subtitle.c_str(), -1, &sub_font,
                 Gdiplus::PointF(34.0f, 33.0f), &muted);
  }

  RECT wr = {};
  ::GetWindowRect(hwnd, &wr);
  POINT src_pt = {0, 0};
  POINT dst_pt = {wr.left, wr.top};
  SIZE sz = {width, height};
  BLENDFUNCTION blend = {};
  blend.BlendOp = AC_SRC_OVER;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;
  ::UpdateLayeredWindow(hwnd, screen_dc, &dst_pt, &sz, mem_dc, &src_pt, 0,
                        &blend, ULW_ALPHA);

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(bmp);
  ::DeleteDC(mem_dc);
  ::ReleaseDC(nullptr, screen_dc);
}

LRESULT CALLBACK ToastWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                LPARAM lparam) {
  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case 0x024B:  // WM_POINTERACTIVATE
      return 3;   // PA_NOACTIVATE

    case WM_NCACTIVATE:
      return TRUE;

    case WM_ACTIVATE:
    case WM_SETFOCUS:
      return 0;

    case WM_TIMER:
      if (wparam == kToastCloseTimerId) {
        ::KillTimer(hwnd, kToastCloseTimerId);
        ::DestroyWindow(hwnd);
        return 0;
      }
      break;
    default:
      break;
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

}  // namespace

GdiplusScope::GdiplusScope() {
  Gdiplus::GdiplusStartupInput input;
  valid_ = (Gdiplus::GdiplusStartup(&token_, &input, nullptr) == Gdiplus::Ok);
}

GdiplusScope::~GdiplusScope() {
  if (valid_) {
    Gdiplus::GdiplusShutdown(token_);
    valid_ = false;
  }
}

std::wstring GetCapturesDirectory() {
  wchar_t local_app[MAX_PATH] = {};
  DWORD len = ::GetEnvironmentVariableW(L"LOCALAPPDATA", local_app, MAX_PATH);
  std::wstring base;
  if (len > 0 && len < MAX_PATH) {
    base = local_app;
  } else {
    wchar_t tmp[MAX_PATH] = {};
    ::GetTempPathW(MAX_PATH, tmp);
    base = tmp;
  }
  while (!base.empty() && (base.back() == L'\\' || base.back() == L'/')) {
    base.pop_back();
  }

  std::wstring dir1 = base + L"\\iris_link";
  ::CreateDirectoryW(dir1.c_str(), nullptr);
  std::wstring dir2 = dir1 + L"\\captures";
  ::CreateDirectoryW(dir2.c_str(), nullptr);
  return dir2;
}

std::wstring GenerateCapturePngPath(const wchar_t* prefix) {
  std::wstring dir = GetCapturesDirectory();
  std::wstring p = prefix ? prefix : L"";
  return dir + L"\\" + p + CreateGuidString() + L".png";
}

bool SelectScreenBox(HINSTANCE instance,
                     RECT* out_rect,
                     bool* out_shift_held,
                     const std::wstring& hint_text) {
  if (!out_rect) return false;

  GdiplusScope gdip;
  if (!gdip.IsValid()) return false;

  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = OverlayWndProc;
  wc.hInstance = instance;
  wc.hCursor = ::LoadCursorW(nullptr, IDC_CROSS);
  wc.lpszClassName = kOverlayClassName;
  ::RegisterClassExW(&wc);

  OverlayState state;
  state.vs_x = ::GetSystemMetrics(SM_XVIRTUALSCREEN);
  state.vs_y = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
  state.vs_w = ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
  state.vs_h = ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
  state.hint_text = hint_text;
  state.start_tick = ::GetTickCount64();

  if (state.vs_w <= 0 || state.vs_h <= 0) {
    return false;
  }

  MonitorListCtx mon_ctx;
  ::EnumDisplayMonitors(nullptr, nullptr, EnumMonitorProc,
                        reinterpret_cast<LPARAM>(&mon_ctx));
  state.monitors = std::move(mon_ctx.rects);

  HDC screen_dc = ::GetDC(nullptr);
  state.mem_dc = ::CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = state.vs_w;
  bmi.bmiHeader.biHeight = -state.vs_h;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  state.dib_bmp = ::CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits,
                                     nullptr, 0);
  ::ReleaseDC(nullptr, screen_dc);
  if (!state.mem_dc || !state.dib_bmp) {
    if (state.dib_bmp) ::DeleteObject(state.dib_bmp);
    if (state.mem_dc) ::DeleteDC(state.mem_dc);
    return false;
  }
  state.old_bmp =
      static_cast<HBITMAP>(::SelectObject(state.mem_dc, state.dib_bmp));

  HWND hwnd = ::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE,
      kOverlayClassName, L"IRIS Link Capture", WS_POPUP, state.vs_x, state.vs_y,
      state.vs_w, state.vs_h, nullptr, nullptr, instance, &state);
  if (!hwnd) {
    ::SelectObject(state.mem_dc, state.old_bmp);
    ::DeleteObject(state.dib_bmp);
    ::DeleteDC(state.mem_dc);
    return false;
  }

  g_active_capture_hwnd.store(hwnd);
  RenderOverlay(hwnd, &state);
  ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  ::SetTimer(hwnd, kOverlayAnimTimerId, 33, nullptr);

  MSG msg = {};
  while (!state.done && ::GetMessageW(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  if (g_active_capture_hwnd.load() == hwnd) {
    g_active_capture_hwnd.store(nullptr);
  }

  ::SelectObject(state.mem_dc, state.old_bmp);
  ::DeleteObject(state.dib_bmp);
  ::DeleteDC(state.mem_dc);

  if (!state.confirmed) {
    return false;
  }

  ::DwmFlush();
  ::Sleep(35);

  const int rx = (std::min)(state.start_pt.x, state.end_pt.x) + state.vs_x;
  const int ry = (std::min)(state.start_pt.y, state.end_pt.y) + state.vs_y;
  const int rw = std::abs(state.end_pt.x - state.start_pt.x);
  const int rh = std::abs(state.end_pt.y - state.start_pt.y);

  out_rect->left = rx;
  out_rect->top = ry;
  out_rect->right = rx + rw;
  out_rect->bottom = ry + rh;
  if (out_shift_held) {
    *out_shift_held = state.shift_held;
  }
  return true;
}

bool CaptureDesktopRectToPngFile(const RECT& rect,
                                 const std::wstring& out_path) {
  GdiplusScope gdip;
  if (!gdip.IsValid()) return false;

  const int rw = rect.right - rect.left;
  const int rh = rect.bottom - rect.top;
  if (rw <= 0 || rh <= 0 || out_path.empty()) return false;

  HDC screen_dc = ::GetDC(nullptr);
  if (!screen_dc) return false;

  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  HBITMAP bmp = ::CreateCompatibleBitmap(screen_dc, rw, rh);
  if (!mem_dc || !bmp) {
    if (bmp) ::DeleteObject(bmp);
    if (mem_dc) ::DeleteDC(mem_dc);
    ::ReleaseDC(nullptr, screen_dc);
    return false;
  }

  HGDIOBJ old_obj = ::SelectObject(mem_dc, bmp);
  BOOL copied = ::BitBlt(mem_dc, 0, 0, rw, rh, screen_dc, rect.left, rect.top,
                         SRCCOPY | CAPTUREBLT);
  ::SelectObject(mem_dc, old_obj);
  ::ReleaseDC(nullptr, screen_dc);

  bool saved = false;
  if (copied) {
    CLSID png_clsid = {};
    if (GetPngEncoderClsid(&png_clsid)) {
      Gdiplus::Bitmap gdip_bmp(bmp, nullptr);
      saved = gdip_bmp.Save(out_path.c_str(), &png_clsid, nullptr) == Gdiplus::Ok;
    }
  }

  ::DeleteObject(bmp);
  ::DeleteDC(mem_dc);
  return saved;
}

bool RunScreenEdgeBoxCapture(HINSTANCE instance,
                             const std::wstring& out_path,
                             int hover_delay_ms,
                             const std::wstring& hint_text) {
  RECT rect = {};
  if (!SelectScreenBox(instance, &rect, nullptr, hint_text)) {
    return false;
  }
  if (hover_delay_ms > 0) {
    ::Sleep(static_cast<DWORD>(hover_delay_ms));
  }
  return CaptureDesktopRectToPngFile(rect, out_path);
}

bool RunSpotlightSweepCapture(HINSTANCE instance,
                              const RECT& rect,
                              int duration_ms,
                              const std::wstring& out_path) {
  GdiplusScope gdip;
  if (!gdip.IsValid()) return false;

  const int rw = rect.right - rect.left;
  const int rh = rect.bottom - rect.top;
  if (rw < 12 || rh < 12 || out_path.empty()) return false;

  WNDCLASSEXW fwc = {};
  fwc.cbSize = sizeof(fwc);
  fwc.lpfnWndProc = SweepFrameWndProc;
  fwc.hInstance = instance;
  fwc.lpszClassName = kSweepFrameClassName;
  ::RegisterClassExW(&fwc);

  WNDCLASSEXW pwc = {};
  pwc.cbSize = sizeof(pwc);
  pwc.lpfnWndProc = SweepPreviewWndProc;
  pwc.hInstance = instance;
  pwc.hCursor = ::LoadCursorW(nullptr, IDC_HAND);
  pwc.lpszClassName = kSweepPreviewClassName;
  ::RegisterClassExW(&pwc);

  SweepState state;
  state.capture_rect = rect;
  state.rw = rw;
  state.rh = rh;
  state.duration_ms =
      duration_ms <= 0 ? 0 : (std::max)(1500, (std::min)(duration_ms, 15000));
  state.start_tick = ::GetTickCount64();

  HDC dpi_dc = ::GetDC(nullptr);
  const int dpi_x = dpi_dc ? ::GetDeviceCaps(dpi_dc, LOGPIXELSX) : 96;
  if (dpi_dc) ::ReleaseDC(nullptr, dpi_dc);
  state.dpi_scale = (std::max)(1.0f, static_cast<float>(dpi_x) / 96.0f);

  const size_t pixel_count =
      static_cast<size_t>(rw) * static_cast<size_t>(rh);
  state.comp_storage.assign(pixel_count, 0xFF000000u);
  state.comp_bits = state.comp_storage.data();
  state.best_dist.assign(pixel_count, 1e12f);
  state.revealed.assign(pixel_count, 0);

  state.screen_dc = ::GetDC(nullptr);
  state.src_dc = ::CreateCompatibleDC(state.screen_dc);
  BITMAPINFO sbmi = {};
  sbmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  sbmi.bmiHeader.biWidth = rw;
  sbmi.bmiHeader.biHeight = -rh;
  sbmi.bmiHeader.biPlanes = 1;
  sbmi.bmiHeader.biBitCount = 32;
  sbmi.bmiHeader.biCompression = BI_RGB;

  void* raw_src = nullptr;
  state.src_bmp = ::CreateDIBSection(state.screen_dc, &sbmi, DIB_RGB_COLORS,
                                     &raw_src, nullptr, 0);
  if (!state.src_dc || !state.src_bmp || !raw_src) {
    if (state.src_bmp) ::DeleteObject(state.src_bmp);
    if (state.src_dc) ::DeleteDC(state.src_dc);
    ::ReleaseDC(nullptr, state.screen_dc);
    return false;
  }
  state.src_bits = reinterpret_cast<uint32_t*>(raw_src);
  state.old_src_bmp =
      static_cast<HBITMAP>(::SelectObject(state.src_dc, state.src_bmp));

  // Position live preview strip outside the target box (above, or below if near top).
  HMONITOR mon = ::MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {};
  mi.cbSize = sizeof(mi);
  ::GetMonitorInfoW(mon, &mi);
  const RECT work = mi.rcWork;

  state.preview_w = (std::max)(440, (std::min)(rw + 24, 780));
  const int max_img_w = state.preview_w - 24;
  const double scale =
      (std::min)(static_cast<double>(max_img_w) / static_cast<double>(rw),
                 210.0 / static_cast<double>(rh));
  state.img_w = (std::max)(44, static_cast<int>(std::lround(rw * scale)));
  state.img_h = (std::max)(44, static_cast<int>(std::lround(rh * scale)));
  state.img_x = (state.preview_w - state.img_w) / 2;
  state.img_y = 40;
  state.preview_h = state.img_y + state.img_h + 12;

  const int ideal_x = (rect.left + rect.right - state.preview_w) / 2;
  state.preview_x = (std::max)(
      static_cast<int>(work.left + 8),
      (std::min)(ideal_x, static_cast<int>(work.right - state.preview_w - 8)));
  if (rect.top - state.preview_h - 12 >= work.top) {
    state.preview_y = rect.top - state.preview_h - 12;
  } else {
    state.preview_y = (std::min)(
        static_cast<int>(work.bottom - state.preview_h - 8),
        static_cast<int>(rect.bottom + 12));
  }

  state.preview_dc = ::CreateCompatibleDC(state.screen_dc);
  BITMAPINFO pbmi = {};
  pbmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  pbmi.bmiHeader.biWidth = state.preview_w;
  pbmi.bmiHeader.biHeight = -state.preview_h;
  pbmi.bmiHeader.biPlanes = 1;
  pbmi.bmiHeader.biBitCount = 32;
  pbmi.bmiHeader.biCompression = BI_RGB;
  void* pbits = nullptr;
  state.preview_bmp = ::CreateDIBSection(state.screen_dc, &pbmi, DIB_RGB_COLORS,
                                         &pbits, nullptr, 0);
  state.old_preview_bmp =
      static_cast<HBITMAP>(::SelectObject(state.preview_dc, state.preview_bmp));

  // Take first sample immediately before showing overlays.
  SampleAndCompositeFrame(&state);

  state.frame_hwnd = ::CreateWindowExW(
      WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED |
          WS_EX_NOACTIVATE,
      kSweepFrameClassName, L"IRIS Sweep Frame", WS_POPUP, rect.left - 4,
      rect.top - 4, rw + 8, rh + 8, nullptr, nullptr, instance, nullptr);
  if (state.frame_hwnd) {
    RenderSweepFrameBorder(state.frame_hwnd, rw, rh);
    ::ShowWindow(state.frame_hwnd, SW_SHOWNOACTIVATE);
  }

  state.preview_hwnd = ::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE,
      kSweepPreviewClassName, L"IRIS Live Line Preview", WS_POPUP,
      state.preview_x, state.preview_y, state.preview_w, state.preview_h,
      nullptr, nullptr, instance, &state);
  if (state.preview_hwnd) {
    g_active_capture_hwnd.store(state.preview_hwnd);
    RenderSweepPreview(&state);
    ::ShowWindow(state.preview_hwnd, SW_SHOWNOACTIVATE);
    ::SetTimer(state.preview_hwnd, kSweepTimerId, 16, nullptr);
  }

  MSG msg = {};
  while (!state.done && ::GetMessageW(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (state.preview_hwnd) {
    if (g_active_capture_hwnd.load() == state.preview_hwnd) {
      g_active_capture_hwnd.store(nullptr);
    }
    ::KillTimer(state.preview_hwnd, kSweepTimerId);
    ::DestroyWindow(state.preview_hwnd);
  }
  if (state.frame_hwnd) {
    ::DestroyWindow(state.frame_hwnd);
  }

  ::SelectObject(state.preview_dc, state.old_preview_bmp);
  ::DeleteObject(state.preview_bmp);
  ::DeleteDC(state.preview_dc);

  ::SelectObject(state.src_dc, state.old_src_bmp);
  ::DeleteObject(state.src_bmp);
  ::DeleteDC(state.src_dc);
  ::ReleaseDC(nullptr, state.screen_dc);

  if (!state.confirmed) return false;

  CLSID png_clsid = {};
  if (!GetPngEncoderClsid(&png_clsid)) return false;

  Gdiplus::Bitmap out_bmp(
      rw, rh, rw * 4, PixelFormat32bppARGB,
      reinterpret_cast<BYTE*>(state.comp_bits));
  return out_bmp.Save(out_path.c_str(), &png_clsid, nullptr) == Gdiplus::Ok;
}

bool PreprocessImageGdiPlus(const std::wstring& input_path,
                            const std::wstring& output_path) {
  GdiplusScope gdip;
  if (!gdip.IsValid()) return false;

  Gdiplus::Bitmap src(input_path.c_str());
  if (src.GetLastStatus() != Gdiplus::Ok || src.GetWidth() == 0 ||
      src.GetHeight() == 0) {
    return false;
  }

  const UINT scale = (src.GetWidth() < 1400) ? 2 : 1;
  const UINT nw = src.GetWidth() * scale;
  const UINT nh = src.GetHeight() * scale;

  Gdiplus::Bitmap dst(static_cast<INT>(nw), static_cast<INT>(nh),
                      PixelFormat32bppARGB);
  if (dst.GetLastStatus() != Gdiplus::Ok) return false;

  Gdiplus::Graphics g(&dst);
  g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
  g.SetSmoothingMode(Gdiplus::SmoothingModeHighQuality);

  Gdiplus::ColorMatrix cm = {
      {{0.45f, 0.45f, 0.45f, 0.0f, 0.0f},
       {0.88f, 0.88f, 0.88f, 0.0f, 0.0f},
       {0.17f, 0.17f, 0.17f, 0.0f, 0.0f},
       {0.0f, 0.0f, 0.0f, 1.0f, 0.0f},
       {-0.22f, -0.22f, -0.22f, 0.0f, 1.0f}},
  };
  Gdiplus::ImageAttributes attrs;
  attrs.SetColorMatrix(&cm);

  Gdiplus::Rect dst_rect(0, 0, static_cast<INT>(nw), static_cast<INT>(nh));
  g.DrawImage(&src, dst_rect, 0, 0, static_cast<INT>(src.GetWidth()),
              static_cast<INT>(src.GetHeight()), Gdiplus::UnitPixel, &attrs);

  CLSID png_clsid = {};
  if (!GetPngEncoderClsid(&png_clsid)) return false;
  return dst.Save(output_path.c_str(), &png_clsid, nullptr) == Gdiplus::Ok;
}

void ShowFloatingCaptureToast(HINSTANCE instance,
                              const std::wstring& title,
                              const std::wstring& subtitle,
                              bool is_accent) {
  GdiplusScope gdip;
  if (!gdip.IsValid()) return;

  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = ToastWndProc;
  wc.hInstance = instance;
  wc.lpszClassName = kToastClassName;
  ::RegisterClassExW(&wc);

  HWND old_toast = ::FindWindowW(kToastClassName, nullptr);
  if (old_toast) {
    ::DestroyWindow(old_toast);
  }

  constexpr int kWidth = 360;
  constexpr int kHeight = 64;
  RECT work = {};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
  const int x = work.right - kWidth - 20;
  const int y = work.bottom - kHeight - 20;

  HWND hwnd = ::CreateWindowExW(
      WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED,
      kToastClassName, L"IRIS Link Notice", WS_POPUP, x, y, kWidth, kHeight,
      nullptr, nullptr, instance, nullptr);
  if (!hwnd) return;

  ToastState toast;
  toast.title = title;
  toast.subtitle = subtitle;
  toast.is_accent = is_accent;
  RenderToast(hwnd, &toast, kWidth, kHeight);

  ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  ::SetTimer(hwnd, kToastCloseTimerId, 3400, nullptr);
}

void CancelActiveCaptureOverlay() {
  HWND hwnd = g_active_capture_hwnd.load();
  if (hwnd && ::IsWindow(hwnd)) {
    ::PostMessageW(hwnd, kWmCancelOverlay, 0, 0);
  }
}

}  // namespace iris_capture
