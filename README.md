# IRIS Link — v0.5.0 (Windows Collector + Android Companion)

Standalone Windows + Android quiz/study collection companion (separate from IRIS Campus OS), built in Flutter with a ColorOS 17 Living Flow fluid & metaball physics UI.

## Corrected Device Responsibilities

### Windows — Primary Collector Application
- Runs alongside the quiz website on the Windows PC.
- Manages named **Collection Sessions** (`CollectionSession`) and session history.
- Captures **user-authorized visible content** via:
  - **Interactive Region Selection** (`.NET WinForms` crosshair overlay)
  - **Delayed Hover-Region Capture** (select rectangle, wait configurable 1–8s to hover over a legitimate visible tooltip/region, then snapshot)
  - **Clipboard Snip Grab** (`Win+Shift+S` image grab)
  - **Explicit Image File Picker**
- Applies optional **noise-aware image preprocessing** (`.NET System.Drawing` 2× bicubic upscale + grayscale contrast cleanup) while preserving the original screenshot untouched.
- Runs **layout-aware OCR** (`tesseract --oem 3 --psm 6 tsv`) to capture per-word bounding boxes and real OCR confidence scores.
- Parses **questions, MCQ options, and explicitly visible answers** (`QuestionExtractor`) with strict `AnswerProvenance` separation (`none`, `sourceVisible`, `userCorrected`, `aiSuggested`) — never assuming an option is correct just because options are visible.
- Streams structured `CollectedQuestion` packages (including original screenshot bytes) and `CollectionSession` updates live to Android over paired LAN WebSockets, with an offline transfer queue that flushes automatically upon reconnection.

### Android — Collection Companion
- **Does not** host the quiz website or enforce quiz full-screen mode.
- Pairs with Windows via QR code (or manual IP/port/token fallback).
- Displays connected Windows device, active collection session, captures received, questions recognized, sync status, incomplete/uncertain captures, and session history.
- Organizes incoming questions in a searchable, filterable, taggable **Collection Inbox** preserving original screenshots + extracted text, MCQ option cards, OCR confidence badges, and manual correction tools.
- Exports sessions or full collections as Markdown or structured JSON.

## Collection Pipeline
```
Windows visible content
→ User-authorized capture (region / hover-delay / clipboard / file)
→ Noise-aware image preprocessing (original preserved)
→ Layout-aware OCR (Tesseract TSV bounding boxes + confidence)
→ Question, MCQ option & visible-answer extraction (strict provenance)
→ Structured CollectedQuestion package + original image
→ Paired LAN WebSocket transfer + delivery ACK + offline queue
→ Android Collection Inbox + local persistence + manual corrections
```

## Validation Status & Honest Limitations
- **Validated in this environment:** `flutter analyze` (0 errors/warnings), `flutter test` (all 8 unit & widget tests passing), and Android release APK compilation (`com.irislink.iris_link`, `arm64-v8a` + `armeabi-v7a`, 37 MB).
- **Not yet validated in this environment:** Windows `.exe` compilation (requires a native Windows host or GitHub Actions `windows-latest` via `.github/workflows/build.yml`), Windows `.NET`/PowerShell region & wiggle-wake capture, Tesseract TSV execution, and live Windows ↔ Android LAN pairing on physical hardware.
- **Security note:** LAN WebSocket sync (`ws://` with rotatable session token) is for trusted private Wi-Fi networks only; add TLS certificate pinning before untrusted network use.
- **AI study assistance:** Intentionally omitted from this milestone and kept as a separate future optional feature (never ship shared API keys in the client).

## Build & Validate on Hardware
```bash
flutter create --platforms=windows,android .
flutter pub get
flutter analyze
flutter test
flutter run -d windows
flutter run -d <android-device-id>
```
