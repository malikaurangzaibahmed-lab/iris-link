#include "keyboard_typer.h"

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <thread>

namespace iris_typer {

namespace {

std::atomic<bool> g_is_typing{false};
std::atomic<bool> g_cancel_requested{false};
std::atomic<uint64_t> g_job_epoch{0};

void SendVirtualKeyTap(WORD vk, int hold_ms) {
  INPUT inputs[2] = {};
  const UINT scan = ::MapVirtualKeyW(vk, MAPVK_VK_TO_VSC);
  inputs[0].type = INPUT_KEYBOARD;
  inputs[0].ki.wVk = vk;
  inputs[0].ki.wScan = static_cast<WORD>(scan);
  inputs[0].ki.dwFlags = 0;

  inputs[1].type = INPUT_KEYBOARD;
  inputs[1].ki.wVk = vk;
  inputs[1].ki.wScan = static_cast<WORD>(scan);
  inputs[1].ki.dwFlags = KEYEVENTF_KEYUP;

  ::SendInput(1, &inputs[0], sizeof(INPUT));
  if (hold_ms > 0) ::Sleep(static_cast<DWORD>(hold_ms));
  ::SendInput(1, &inputs[1], sizeof(INPUT));
}

void SendUnicodeCodeUnit(wchar_t ch, int hold_ms) {
  INPUT down = {};
  down.type = INPUT_KEYBOARD;
  down.ki.wScan = static_cast<WORD>(ch);
  down.ki.dwFlags = KEYEVENTF_UNICODE;
  ::SendInput(1, &down, sizeof(INPUT));

  if (hold_ms > 0) ::Sleep(static_cast<DWORD>(hold_ms));

  INPUT up = {};
  up.type = INPUT_KEYBOARD;
  up.ki.wScan = static_cast<WORD>(ch);
  up.ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
  ::SendInput(1, &up, sizeof(INPUT));
}

void SendUnicodeSurrogatePair(wchar_t high, wchar_t low, int hold_ms) {
  INPUT down[2] = {};
  down[0].type = INPUT_KEYBOARD;
  down[0].ki.wScan = static_cast<WORD>(high);
  down[0].ki.dwFlags = KEYEVENTF_UNICODE;
  down[1].type = INPUT_KEYBOARD;
  down[1].ki.wScan = static_cast<WORD>(low);
  down[1].ki.dwFlags = KEYEVENTF_UNICODE;
  ::SendInput(2, down, sizeof(INPUT));

  if (hold_ms > 0) ::Sleep(static_cast<DWORD>(hold_ms));

  INPUT up[2] = {};
  up[0].type = INPUT_KEYBOARD;
  up[0].ki.wScan = static_cast<WORD>(high);
  up[0].ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
  up[1].type = INPUT_KEYBOARD;
  up[1].ki.wScan = static_cast<WORD>(low);
  up[1].ki.dwFlags = KEYEVENTF_UNICODE | KEYEVENTF_KEYUP;
  ::SendInput(2, up, sizeof(INPUT));
}

uint32_t NextPseudoRand(uint32_t& state) {
  state = state * 1664525u + 1013904223u;
  return state;
}

bool IsUserCancelling(uint64_t epoch) {
  if (g_cancel_requested.load() || g_job_epoch.load() != epoch) {
    return true;
  }
  if ((::GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0) {
    return true;
  }
  return false;
}

}  // namespace

void StartTypingAsync(
    const std::wstring& text, int base_delay_ms, int initial_pause_ms,
    std::function<void(int typed_chars, bool cancelled)> on_done) {
  const uint64_t epoch = ++g_job_epoch;
  g_cancel_requested.store(false);
  g_is_typing.store(true);

  const int clamped_delay = (std::max)(8, (std::min)(base_delay_ms, 260));
  const int start_pause = (std::max)(0, (std::min)(initial_pause_ms, 1500));

  std::thread([text, clamped_delay, start_pause, epoch, on_done]() {
    if (start_pause > 0) {
      for (int elapsed = 0; elapsed < start_pause; elapsed += 25) {
        if (IsUserCancelling(epoch)) break;
        ::Sleep(25);
      }
    }

    // Release Ctrl/Alt/Shift modifiers briefly if held right after wiggle so
    // character keystrokes don't collide with Ctrl+character shortcuts.
    for (int wait_mod = 0; wait_mod < 20; ++wait_mod) {
      if (IsUserCancelling(epoch)) break;
      const bool ctrl = (::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
      const bool alt = (::GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
      if (!ctrl && !alt) break;
      ::Sleep(20);
    }

    uint32_t rng = static_cast<uint32_t>(::GetTickCount64() & 0xFFFFFFFFu) ^
                   static_cast<uint32_t>(text.size() * 2654435761u);
    int typed = 0;
    bool cancelled = false;

    const size_t n = text.size();
    for (size_t i = 0; i < n; ++i) {
      if (IsUserCancelling(epoch)) {
        cancelled = true;
        break;
      }

      const wchar_t ch = text[i];
      if (ch == L'\r') {
        if (i + 1 < n && text[i + 1] == L'\n') {
          ++i;
        }
        SendVirtualKeyTap(VK_RETURN, 10);
      } else if (ch == L'\n') {
        SendVirtualKeyTap(VK_RETURN, 10);
      } else if (ch == L'\t') {
        SendVirtualKeyTap(VK_TAB, 8);
      } else if (ch >= 0xD800 && ch <= 0xDBFF && i + 1 < n &&
                 text[i + 1] >= 0xDC00 && text[i + 1] <= 0xDFFF) {
        const wchar_t low = text[++i];
        SendUnicodeSurrogatePair(ch, low, 8);
      } else {
        const int key_hold = (clamped_delay >= 35) ? 8 : 4;
        SendUnicodeCodeUnit(ch, key_hold);
      }
      ++typed;

      if (i + 1 >= n) break;

      // Natural letter-by-letter cadence with organic jitter.
      int wait_ms = clamped_delay;
      const uint32_t r = NextPseudoRand(rng);
      const int spread = (std::max)(4, (clamped_delay * 35) / 100);
      const int delta = static_cast<int>(r % static_cast<uint32_t>(spread * 2 + 1)) - spread;
      wait_ms = (std::max)(6, wait_ms + delta);

      if (ch == L' ' || ch == L',' || ch == L';') {
        wait_ms += clamped_delay / 3;
      } else if (ch == L'.' || ch == L'?' || ch == L'!' || ch == L'\n') {
        wait_ms += clamped_delay;
      }

      for (int slept = 0; slept < wait_ms;) {
        if (IsUserCancelling(epoch)) {
          cancelled = true;
          break;
        }
        const int step = (std::min)(18, wait_ms - slept);
        ::Sleep(static_cast<DWORD>(step));
        slept += step;
      }
      if (cancelled) break;
    }

    if (g_job_epoch.load() == epoch) {
      g_is_typing.store(false);
    }
    if (on_done) {
      on_done(typed, cancelled);
    }
  }).detach();
}

void StopTyping() {
  g_cancel_requested.store(true);
  ++g_job_epoch;
  g_is_typing.store(false);
}

bool IsTyping() { return g_is_typing.load(); }

}  // namespace iris_typer
