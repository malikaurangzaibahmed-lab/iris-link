#ifndef RUNNER_KEYBOARD_TYPER_H_
#define RUNNER_KEYBOARD_TYPER_H_

#include <windows.h>

#include <functional>
#include <string>

namespace iris_typer {

// Starts letter-by-letter keyboard keystroke simulation into the currently
// focused Windows input via SendInput (never uses clipboard paste).
// Invokes |on_done|(completed_chars, cancelled) when finished (may run on a
// worker thread).
void StartTypingAsync(
    const std::wstring& text,
    int base_delay_ms,
    int initial_pause_ms,
    std::function<void(int typed_chars, bool cancelled)> on_done = nullptr);

// Cancels any active typing run immediately.
void StopTyping();

// Returns true while letter-by-letter keystrokes are actively being emitted.
bool IsTyping();

}  // namespace iris_typer

#endif  // RUNNER_KEYBOARD_TYPER_H_
