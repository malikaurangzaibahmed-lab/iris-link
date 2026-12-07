import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'wake_gesture_service.dart';

class CapturedImageAsset {
  const CapturedImageAsset({
    required this.originalPath,
    required this.ocrInputPath,
    required this.captureMethod,
    required this.preprocessed,
    this.originalBase64,
  });

  final String originalPath;
  final String ocrInputPath;
  final String
      captureMethod; // 'region' | 'hover-region' | 'wiggle-region' | 'clipboard' | 'file'
  final bool preprocessed;
  final String? originalBase64;
}

/// Windows-primary user-authorized capture and noise-aware image preprocessing.
/// Uses native Win32 glowing-edge overlay + GDI+ BitBlt / preprocessing directly
/// via the native runner, with PowerShell fallbacks where needed.
class WindowsCaptureService {
  static Future<Directory> capturesDirectory() async {
    final String base;
    if (Platform.isWindows) {
      base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    } else if (Platform.isLinux) {
      final xdg = Platform.environment['XDG_DATA_HOME'];
      final home = Platform.environment['HOME'];
      if (xdg != null && xdg.trim().isNotEmpty) {
        base = xdg.trim();
      } else if (home != null && home.trim().isNotEmpty) {
        base = '$home/.local/share';
      } else {
        base = Directory.systemTemp.path;
      }
    } else {
      base = Directory.systemTemp.path;
    }
    final dir = Directory(
      '$base${Platform.pathSeparator}iris_link${Platform.pathSeparator}captures',
    );
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<bool> _hasBinary(String name) async {
    try {
      final res = await Process.run('which', [name]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _firstExistingBinary(List<String> names) async {
    for (final name in names) {
      if (await _hasBinary(name)) return name;
    }
    return null;
  }

  /// Opens the native region selector on Windows (PerMonitorV2 Win32 overlay)
  /// or Linux (Wayland slurp+grim / gnome-screenshot / spectacle / scrot / import).
  /// If [hoverDelaySeconds] > 0, waits [hoverDelaySeconds] before snapshot/hinting.
  Future<CapturedImageAsset?> captureRegionInteractive({
    int hoverDelaySeconds = 0,
    bool preprocessForNoise = true,
    bool hideWindowDuringSelect = true,
  }) async {
    if (kIsWeb || (!Platform.isWindows && !Platform.isLinux)) {
      throw UnsupportedError(
        'Interactive region capture is available on Windows and Linux desktop.',
      );
    }

    if (Platform.isLinux) {
      final linuxPath = await _captureRegionLinux(
        hoverDelaySeconds: hoverDelaySeconds,
      );
      if (linuxPath != null && File(linuxPath).existsSync()) {
        return _finalizeAsset(
          originalPath: linuxPath,
          captureMethod: hoverDelaySeconds > 0 ? 'hover-region' : 'region',
          preprocessForNoise: preprocessForNoise,
        );
      }
      return null;
    }

    final delayMs = (hoverDelaySeconds.clamp(0, 10)) * 1000;
    final hintText = delayMs > 0
        ? 'IRIS Link  ·  Drag region, then hover (${hoverDelaySeconds}s)  ·  Esc to cancel'
        : 'IRIS Link  ·  Drag a box to OCR & send to mobile  ·  Esc to cancel';

    final nativePath = await WindowsWakeMonitor.instance.captureRegionNative(
      hoverDelayMs: delayMs,
      hideWindow: hideWindowDuringSelect,
      hintText: hintText,
    );

    if (nativePath != null && File(nativePath).existsSync()) {
      return _finalizeAsset(
        originalPath: nativePath,
        captureMethod: hoverDelaySeconds > 0 ? 'hover-region' : 'region',
        preprocessForNoise: preprocessForNoise,
      );
    }

    // User cancelled native selection (or native channel unavailable outside runner).
    return null;
  }

  Future<String?> _captureRegionLinux({int hoverDelaySeconds = 0}) async {
    if (hoverDelaySeconds > 0) {
      await Future<void>.delayed(
        Duration(seconds: hoverDelaySeconds.clamp(1, 10)),
      );
    }
    final dir = await capturesDirectory();
    final outPath = '${dir.path}${Platform.pathSeparator}${const Uuid().v4()}.png';

    final isWayland = (Platform.environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty ||
        Platform.environment['XDG_SESSION_TYPE'] == 'wayland';
    if (isWayland && await _hasBinary('slurp') && await _hasBinary('grim')) {
      return _captureWithSlurpGrim(outPath);
    }

    final candidates = <(String, List<String>)>[
      ('gnome-screenshot', ['-a', '-f', outPath]),
      ('spectacle', ['-b', '-n', '-r', '-o', outPath]),
      ('xfce4-screenshooter', ['-r', '-s', outPath]),
      ('scrot', ['-s', outPath]),
      ('import', [outPath]),
    ];

    for (final (bin, args) in candidates) {
      if (!await _hasBinary(bin)) continue;
      final res = await Process.run(bin, args);
      if (res.exitCode == 0 &&
          File(outPath).existsSync() &&
          File(outPath).lengthSync() > 0) {
        return outPath;
      }
      // User cancelled interactive crop cleanly.
      return null;
    }

    if (await _hasBinary('slurp') && await _hasBinary('grim')) {
      return _captureWithSlurpGrim(outPath);
    }

    throw StateError(
      'No Linux region capture tool found. Install gnome-screenshot, spectacle, scrot, or grim+slurp — or use Pick Image.',
    );
  }

  Future<String?> _captureWithSlurpGrim(String outPath) async {
    final slurp = await Process.run('slurp', []);
    final geom = slurp.stdout.toString().trim();
    if (slurp.exitCode != 0 || geom.isEmpty) {
      return null;
    }
    final grim = await Process.run('grim', ['-g', geom, outPath]);
    if (grim.exitCode == 0 &&
        File(outPath).existsSync() &&
        File(outPath).lengthSync() > 0) {
      return outPath;
    }
    return null;
  }

  /// Opens the glowing-edge box selector, then keeps the selected box interactive
  /// underneath while compositing revealed fragments as the user sweeps their
  /// cursor across a spotlight-masked line or region.
  Future<CapturedImageAsset?> captureSpotlightSweep({
    int durationSeconds = 0,
    bool preprocessForNoise = true,
    bool hideWindowDuringSelect = true,
  }) async {
    if (kIsWeb || !Platform.isWindows) {
      throw UnsupportedError(
        'Spotlight sweep capture is available on Windows.',
      );
    }

    final durationMs =
        durationSeconds <= 0 ? 0 : (durationSeconds.clamp(2, 12)) * 1000;
    final nativePath = await WindowsWakeMonitor.instance.captureSpotlightNative(
      durationMs: durationMs,
      hideWindow: hideWindowDuringSelect,
      hintText:
          'IRIS Link Spotlight Sweep  ·  Drag box over black mask, then sweep cursor across it',
    );

    if (nativePath != null && File(nativePath).existsSync()) {
      return _finalizeAsset(
        originalPath: nativePath,
        captureMethod: 'spotlight-sweep',
        preprocessForNoise: preprocessForNoise,
      );
    }
    return null;
  }

  /// Wraps an already-captured PNG file (for example from universal wiggle
  /// glow-edge selection) into a preprocessed [CapturedImageAsset].
  Future<CapturedImageAsset?> ingestExistingImageFile(
    String path, {
    String captureMethod = 'wiggle-region',
    bool preprocessForNoise = true,
  }) async {
    final file = File(path);
    if (!file.existsSync()) return null;
    return _finalizeAsset(
      originalPath: path,
      captureMethod: captureMethod,
      preprocessForNoise: preprocessForNoise,
    );
  }

  /// Captures an image directly from the desktop clipboard (Windows or Linux).
  Future<CapturedImageAsset?> captureClipboardImage({
    bool preprocessForNoise = true,
  }) async {
    if (kIsWeb || (!Platform.isWindows && !Platform.isLinux)) {
      throw UnsupportedError(
          'Clipboard image capture is available on Windows and Linux.');
    }

    final dir = await capturesDirectory();
    final id = const Uuid().v4();
    final rawPath = '${dir.path}${Platform.pathSeparator}$id.png';

    if (Platform.isLinux) {
      final clipboardOk = await _readLinuxClipboardPng(rawPath);
      if (!clipboardOk) return null;
      return _finalizeAsset(
        originalPath: rawPath,
        captureMethod: 'clipboard',
        preprocessForNoise: preprocessForNoise,
      );
    }

    final escapedPath = rawPath.replaceAll("'", "''");

    final psScript = '''
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not [System.Windows.Forms.Clipboard]::ContainsImage()) {
  Write-Output 'NO_IMAGE'
  exit 0
}
\$img = [System.Windows.Forms.Clipboard]::GetImage()
\$img.Save('$escapedPath', [System.Drawing.Imaging.ImageFormat]::Png)
\$img.Dispose()
Write-Output 'OK'
''';

    final encoded = base64Encode(_utf16LeBytes(psScript));
    final result = await Process.run(
      'powershell',
      [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-STA',
        '-EncodedCommand',
        encoded
      ],
    );

    if (result.exitCode != 0) {
      throw StateError(
        'Clipboard image read failed: ${result.stderr.toString().trim()}',
      );
    }
    if (result.stdout.toString().contains('NO_IMAGE') ||
        !File(rawPath).existsSync()) {
      return null;
    }

    return _finalizeAsset(
      originalPath: rawPath,
      captureMethod: 'clipboard',
      preprocessForNoise: preprocessForNoise,
    );
  }

  /// Allows the user to explicitly select an existing screenshot or photo file.
  Future<CapturedImageAsset?> pickImageFile({
    bool preprocessForNoise = true,
  }) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
      withData: false,
    );
    final path = picked?.files.single.path;
    if (path == null) return null;

    return _finalizeAsset(
      originalPath: path,
      captureMethod: 'file',
      preprocessForNoise: preprocessForNoise,
    );
  }

  Future<bool> _readLinuxClipboardPng(String outPath) async {
    final isWayland = (Platform.environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty ||
        Platform.environment['XDG_SESSION_TYPE'] == 'wayland';
    final tools = <(String, List<String>)>[
      if (isWayland) ('wl-paste', ['--no-newline', '--type', 'image/png']),
      ('xclip', ['-selection', 'clipboard', '-t', 'image/png', '-o']),
      if (!isWayland) ('wl-paste', ['--no-newline', '--type', 'image/png']),
    ];

    var foundTool = false;
    for (final (bin, args) in tools) {
      if (!await _hasBinary(bin)) continue;
      foundTool = true;
      final result = await Process.run(bin, args, stdoutEncoding: null);
      if (result.exitCode == 0 && result.stdout is List<int>) {
        final bytes = result.stdout as List<int>;
        if (bytes.isNotEmpty) {
          await File(outPath).writeAsBytes(bytes, flush: true);
          return true;
        }
      }
      return false;
    }

    if (!foundTool) {
      throw StateError(
        'Install xclip (X11) or wl-clipboard (Wayland) to read clipboard screenshots on Linux.',
      );
    }
    return false;
  }

  /// Noise-aware image preprocessing for visually noisy quiz/web captures:
  /// 2x bicubic upscaling + luminance grayscale + high-contrast normalization.
  Future<String> preprocessForOcr(String inputPath) async {
    if (kIsWeb) return inputPath;

    final dir = await capturesDirectory();
    final outPath =
        '${dir.path}${Platform.pathSeparator}ocr_${const Uuid().v4()}.png';

    if (Platform.isLinux || Platform.isMacOS) {
      final magick = await _firstExistingBinary(['magick', 'convert']);
      if (magick != null) {
        final result = await Process.run(magick, [
          inputPath,
          '-filter',
          'Mitchell',
          '-resize',
          '200%',
          '-colorspace',
          'Gray',
          '-contrast-stretch',
          '2%x1%',
          outPath,
        ]);
        if (result.exitCode == 0 && File(outPath).existsSync()) {
          return outPath;
        }
      }
      return inputPath;
    }

    if (!Platform.isWindows) return inputPath;

    final nativePreprocessed =
        await WindowsWakeMonitor.instance.preprocessImageNative(
      inputPath: inputPath,
      outputPath: outPath,
    );
    if (nativePreprocessed != null && File(nativePreprocessed).existsSync()) {
      return nativePreprocessed;
    }

    // PowerShell System.Drawing fallback if native runner channel is absent.
    final inEsc = inputPath.replaceAll("'", "''");
    final outEsc = outPath.replaceAll("'", "''");
    final psScript = '''
Add-Type -AssemblyName System.Drawing
\$src = New-Object System.Drawing.Bitmap('$inEsc')
\$scale = if (\$src.Width -lt 1400) { 2 } else { 1 }
\$nw = \$src.Width * \$scale
\$nh = \$src.Height * \$scale
\$dst = New-Object System.Drawing.Bitmap(\$nw, \$nh)
\$g = [System.Drawing.Graphics]::FromImage(\$dst)
\$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
\$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality

\$cm = New-Object System.Drawing.Imaging.ColorMatrix -ArgumentList @(, @(
  [float[]]@(0.45, 0.45, 0.45, 0, 0),
  [float[]]@(0.88, 0.88, 0.88, 0, 0),
  [float[]]@(0.17, 0.17, 0.17, 0, 0),
  [float[]]@(0,    0,    0,    1, 0),
  [float[]]@(-0.22, -0.22, -0.22, 0, 1)
))
\$attrs = New-Object System.Drawing.Imaging.ImageAttributes
\$attrs.SetColorMatrix(\$cm)
\$rect = New-Object System.Drawing.Rectangle(0, 0, \$nw, \$nh)
\$g.DrawImage(\$src, \$rect, 0, 0, \$src.Width, \$src.Height, [System.Drawing.GraphicsUnit]::Pixel, \$attrs)
\$dst.Save('$outEsc', [System.Drawing.Imaging.ImageFormat]::Png)
\$attrs.Dispose()
\$g.Dispose()
\$dst.Dispose()
\$src.Dispose()
''';

    final encoded = base64Encode(_utf16LeBytes(psScript));
    final result = await Process.run(
      'powershell',
      ['-NoProfile', '-WindowStyle', 'Hidden', '-EncodedCommand', encoded],
    );
    if (result.exitCode == 0 && File(outPath).existsSync()) {
      return outPath;
    }
    return inputPath;
  }

  Future<CapturedImageAsset> _finalizeAsset({
    required String originalPath,
    required String captureMethod,
    required bool preprocessForNoise,
  }) async {
    var ocrPath = originalPath;
    var didPreprocess = false;
    if (preprocessForNoise &&
        !kIsWeb &&
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      ocrPath = await preprocessForOcr(originalPath);
      didPreprocess = ocrPath != originalPath;
    }

    String? b64;
    try {
      final bytes = await File(originalPath).readAsBytes();
      // Only inline base64 up to 4 MB to keep LAN JSON frames responsive.
      if (bytes.length <= 4 * 1024 * 1024) {
        b64 = base64Encode(bytes);
      }
    } catch (_) {}

    return CapturedImageAsset(
      originalPath: originalPath,
      ocrInputPath: ocrPath,
      captureMethod: captureMethod,
      preprocessed: didPreprocess,
      originalBase64: b64,
    );
  }

  static List<int> _utf16LeBytes(String input) {
    final out = <int>[];
    for (final unit in input.codeUnits) {
      out.add(unit & 0xFF);
      out.add((unit >> 8) & 0xFF);
    }
    return out;
  }
}
