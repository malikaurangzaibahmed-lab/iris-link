import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'wake_gesture_service.dart';

class OcrLineBlock {
  const OcrLineBlock({
    required this.text,
    required this.left,
    required this.top,
    required this.height,
    required this.confidence,
    required this.lowConfidenceWords,
  });

  final String text;
  final int left;
  final int top;
  final int height;
  final double confidence; // 0.0 to 1.0
  final List<String> lowConfidenceWords;
}

class LayoutOcrResult {
  const LayoutOcrResult({
    required this.fullText,
    required this.lines,
    required this.averageConfidence,
    required this.lowConfidenceWords,
    required this.engine,
  });

  final String fullText;
  final List<OcrLineBlock> lines;
  final double averageConfidence; // 0.0 to 1.0
  final List<String> lowConfidenceWords;
  final String engine;
}

/// Layout-aware OCR service:
/// - Windows: automatically uses built-in Windows 10/11 WinRT OCR
///   (`Windows.Media.Ocr.OcrEngine`) and/or Tesseract TSV when installed, with
///   zero external installation required.
/// - macOS / Linux: uses Tesseract TSV (`--oem 3 --psm 6 tsv`).
/// - Mobile (Android/iOS): runs on-device ML Kit Text Recognition.
class LayoutOcrService {
  static Future<String?> _findTesseractExecutable() async {
    if (!Platform.isWindows) return 'tesseract';

    final candidates = <String>[
      r'C:\Program Files\Tesseract-OCR\tesseract.exe',
      r'C:\Program Files (x86)\Tesseract-OCR\tesseract.exe',
      if (Platform.environment['LOCALAPPDATA'] != null)
        '${Platform.environment['LOCALAPPDATA']}\\Programs\\Tesseract-OCR\\tesseract.exe',
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    try {
      final whereRes = await Process.run('where', ['tesseract']);
      if (whereRes.exitCode == 0) {
        final first = whereRes.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((e) => e.trim())
            .firstWhere((e) => e.isNotEmpty, orElse: () => '');
        if (first.isNotEmpty && File(first).existsSync()) return first;
      }
    } catch (_) {}
    return null;
  }

  /// Reports the primary Windows OCR engine available on this system.
  static Future<String> probeActiveEngineLabel() async {
    if (kIsWeb) return 'Unsupported';
    if (Platform.isWindows) {
      final tess = await _findTesseractExecutable();
      if (tess != null) {
        return 'Windows Native OCR + Tesseract TSV';
      }
      return 'Windows Native OCR (Built-in)';
    }
    if (Platform.isAndroid || Platform.isIOS) return 'On-device ML Kit';
    if (Platform.isLinux) {
      try {
        final whichRes = await Process.run('which', ['tesseract']);
        if (whichRes.exitCode == 0) {
          return 'Tesseract TSV';
        }
      } catch (_) {}
      return 'Install tesseract-ocr';
    }
    return 'Tesseract TSV';
  }

  Future<LayoutOcrResult> recognize(String path) async {
    if (kIsWeb) {
      throw UnsupportedError('Web OCR is not supported.');
    }

    if (Platform.isWindows) {
      // 1. Prefer ultra-fast in-process Windows 10/11 Native OCR (zero external deps).
      final winRt = await WindowsWakeMonitor.instance.recognizeImageNative(path);
      if (winRt != null && winRt.success && winRt.fullText.trim().isNotEmpty) {
        return _fromWinRtResult(winRt);
      }

      // 2. Try Tesseract TSV if installed on the system.
      final tessExe = await _findTesseractExecutable();
      if (tessExe != null) {
        final result = await Process.run(
          tessExe,
          [path, 'stdout', '--oem', '3', '--psm', '6', 'tsv'],
        );
        if (result.exitCode == 0) {
          final parsed = parseTesseractTsv(
            result.stdout.toString(),
            engine: 'Tesseract TSV (layout-aware)',
          );
          if (parsed.fullText.trim().isNotEmpty) {
            return parsed;
          }
        }
      }

      if (winRt != null && winRt.success) {
        return _fromWinRtResult(winRt);
      }

      throw StateError(
        winRt?.error ??
            'Could not recognize text from this region. Try capturing a clearer area.',
      );
    }

    if (Platform.isLinux || Platform.isMacOS) {
      final result = await Process.run(
        'tesseract',
        [path, 'stdout', '--oem', '3', '--psm', '6', 'tsv'],
      );
      if (result.exitCode != 0) {
        final stderr = result.stderr.toString().trim();
        throw StateError(
          'Install Tesseract OCR and add it to PATH.${stderr.isEmpty ? '' : ' ($stderr)'}',
        );
      }
      return parseTesseractTsv(
        result.stdout.toString(),
        engine: 'Tesseract TSV (layout-aware)',
      );
    }

    if (Platform.isAndroid || Platform.isIOS) {
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final recognized =
            await recognizer.processImage(InputImage.fromFilePath(path));
        final lines = <OcrLineBlock>[];
        for (final block in recognized.blocks) {
          for (final line in block.lines) {
            final box = line.boundingBox;
            lines.add(OcrLineBlock(
              text: line.text.trim(),
              left: box.left.round(),
              top: box.top.round(),
              height: box.height.round(),
              confidence: 0.85,
              lowConfidenceWords: const [],
            ));
          }
        }
        lines.sort((a, b) => a.top.compareTo(b.top));
        return LayoutOcrResult(
          fullText: lines.map((l) => l.text).join('\n').trim(),
          lines: lines,
          averageConfidence: lines.isEmpty ? 0.0 : 0.85,
          lowConfidenceWords: const [],
          engine: 'On-device ML Kit',
        );
      } finally {
        await recognizer.close();
      }
    }

    throw UnsupportedError('OCR is not configured for this platform.');
  }

  static LayoutOcrResult _fromWinRtResult(NativeWinRtOcrResult winRt) {
    final full = winRt.fullText.trim();
    if (full.isEmpty) {
      return LayoutOcrResult(
        fullText: '',
        lines: const [],
        averageConfidence: 0.0,
        lowConfidenceWords: const [],
        engine: 'Windows OCR (${winRt.languageTag})',
      );
    }

    final lowWords = <String>[];
    final lines = <OcrLineBlock>[];
    var totalTokens = 0;
    var cleanTokens = 0;

    for (final line in winRt.lines) {
      final lineLow = <String>[];
      for (final word in line.words) {
        final w = word.text.trim();
        if (w.isEmpty) continue;
        totalTokens++;
        final hasAlphaNum = RegExp(r'[A-Za-z0-9]').hasMatch(w);
        final weirdRatio =
            w.replaceAll(RegExp(r'''[A-Za-z0-9.,?!:;'"()\-\/%+=<>]'''), '').length /
                w.length;
        if (hasAlphaNum && weirdRatio < 0.35) {
          cleanTokens++;
        } else if (w.length > 2) {
          lineLow.add(w);
          lowWords.add(w);
        }
      }
      final lineConf = line.words.isEmpty
          ? 0.82
          : (0.91 - (lineLow.length / line.words.length) * 0.35)
              .clamp(0.45, 0.94);

      lines.add(OcrLineBlock(
        text: line.text.trim(),
        left: line.left,
        top: line.top,
        height: line.height,
        confidence: lineConf,
        lowConfidenceWords: lineLow,
      ));
    }

    final cleanRatio = totalTokens == 0 ? 0.8 : cleanTokens / totalTokens;
    final avgConf = (0.58 + 0.34 * cleanRatio).clamp(0.0, 0.94);

    return LayoutOcrResult(
      fullText: full,
      lines: lines,
      averageConfidence: avgConf,
      lowConfidenceWords: lowWords,
      engine: 'Windows OCR (${winRt.languageTag})',
    );
  }

  /// Parses Tesseract TSV output into layout-ordered lines with real confidence scores.
  static LayoutOcrResult parseTesseractTsv(
    String tsv, {
    String engine = 'Tesseract TSV',
  }) {
    final rows = tsv.split(RegExp(r'\r?\n'));
    final grouped = <String, List<_TsvWord>>{};

    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.trim().isEmpty) continue;
      final cols = row.split('\t');
      if (cols.length < 12) continue;

      final level = int.tryParse(cols[0]) ?? 0;
      if (level != 5) continue;

      final text = cols.sublist(11).join('\t').trim();
      if (text.isEmpty) continue;

      final blockNum = int.tryParse(cols[2]) ?? 0;
      final parNum = int.tryParse(cols[3]) ?? 0;
      final lineNum = int.tryParse(cols[4]) ?? 0;
      final left = int.tryParse(cols[6]) ?? 0;
      final top = int.tryParse(cols[7]) ?? 0;
      final height = int.tryParse(cols[9]) ?? 0;
      final confRaw = double.tryParse(cols[10]) ?? -1.0;
      if (confRaw < 0) continue;

      final key = '$blockNum:$parNum:$lineNum';
      grouped.putIfAbsent(key, () => []).add(
            _TsvWord(
              text: text,
              left: left,
              top: top,
              height: height,
              confidence: (confRaw / 100.0).clamp(0.0, 1.0),
            ),
          );
    }

    final lines = <OcrLineBlock>[];
    final allLowConf = <String>[];
    var confSum = 0.0;
    var wordCount = 0;

    for (final words in grouped.values) {
      words.sort((a, b) => a.left.compareTo(b.left));
      final lineText = words.map((w) => w.text).join(' ').trim();
      if (lineText.isEmpty) continue;

      final lowWords = <String>[];
      var lineConfSum = 0.0;
      for (final w in words) {
        lineConfSum += w.confidence;
        confSum += w.confidence;
        wordCount++;
        if (w.confidence < 0.60) {
          lowWords.add(w.text);
          allLowConf.add(w.text);
        }
      }

      lines.add(OcrLineBlock(
        text: lineText,
        left: words.first.left,
        top: words.map((w) => w.top).reduce((a, b) => a < b ? a : b),
        height: words.map((w) => w.height).reduce((a, b) => a > b ? a : b),
        confidence: lineConfSum / words.length,
        lowConfidenceWords: lowWords,
      ));
    }

    lines.sort((a, b) {
      final dy = (a.top - b.top).abs();
      if (dy <= 10) return a.left.compareTo(b.left);
      return a.top.compareTo(b.top);
    });

    final buffer = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) {
        final prev = lines[i - 1];
        final gap = lines[i].top - (prev.top + prev.height);
        buffer.write(gap > prev.height * 0.9 ? '\n\n' : '\n');
      }
      buffer.write(lines[i].text);
    }

    final avgConf = wordCount == 0 ? 0.0 : (confSum / wordCount).clamp(0.0, 1.0);
    return LayoutOcrResult(
      fullText: buffer.toString().trim(),
      lines: lines,
      averageConfidence: avgConf,
      lowConfidenceWords: allLowConf,
      engine: engine,
    );
  }
}

class _TsvWord {
  const _TsvWord({
    required this.text,
    required this.left,
    required this.top,
    required this.height,
    required this.confidence,
  });

  final String text;
  final int left;
  final int top;
  final int height;
  final double confidence;
}
