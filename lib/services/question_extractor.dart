import '../models/collected_question.dart';
import 'layout_ocr_service.dart';

class ExtractedQuestionDraft {
  const ExtractedQuestionDraft({
    required this.questionText,
    required this.rawOcrText,
    required this.questionType,
    required this.options,
    required this.visibleAnswer,
    required this.answerProvenance,
    required this.ocrConfidence,
    required this.processingStatus,
    required this.reviewNotes,
  });

  final String questionText;
  final String rawOcrText;
  final QuestionType questionType;
  final List<QuestionOption> options;
  final String? visibleAnswer;
  final AnswerProvenance answerProvenance;
  final double ocrConfidence;
  final ProcessingStatus processingStatus;
  final List<String> reviewNotes;
}

/// Deterministic layout-aware parser for questions, MCQ options, and explicitly visible answers.
/// Never guesses or assumes a correct answer merely because options are present.
class QuestionExtractor {
  static final _optionPattern = RegExp(
    r'^(?:[\(\[]?([A-Ea-e])[\)\.\:\]]|([A-Ea-e])\s*[-–])\s+(.+)$',
  );
  static final _visibleAnswerPattern = RegExp(
    r'^(?:correct\s+answer|answer|ans|solution)\s*[:\-]\s*(.+)$',
    caseSensitive: false,
  );
  static final _inlineCorrectMarker = RegExp(
    r'(?:✓|✔|\[correct\]|\(correct\))',
    caseSensitive: false,
  );
  static final _questionPrefixPattern = RegExp(
    r'^(?:q(?:uestion)?\s*\d+\s*[\.\:\)\-]|\d+\s*[\.\)])\s*',
    caseSensitive: false,
  );

  static ExtractedQuestionDraft extract(LayoutOcrResult ocr) {
    final rawText = ocr.fullText.trim();
    final reviewNotes = <String>[];

    if (rawText.isEmpty) {
      return ExtractedQuestionDraft(
        questionText: '',
        rawOcrText: '',
        questionType: QuestionType.unknown,
        options: const [],
        visibleAnswer: null,
        answerProvenance: AnswerProvenance.none,
        ocrConfidence: ocr.averageConfidence,
        processingStatus: ProcessingStatus.incomplete,
        reviewNotes: const ['No readable text detected in captured region.'],
      );
    }

    final rawLines = rawText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final stemLines = <String>[];
    final parsedOptions = <QuestionOption>[];
    String? explicitVisibleAnswer;
    var inOptionsSection = false;

    for (final line in rawLines) {
      // 1. Check explicit visible answer lines ("Answer: B", "Correct Answer: ...")
      final ansMatch = _visibleAnswerPattern.firstMatch(line);
      if (ansMatch != null) {
        final ansBody = ansMatch.group(1)?.trim();
        if (ansBody != null && ansBody.isNotEmpty) {
          explicitVisibleAnswer = ansBody;
        }
        continue;
      }

      // 2. Check MCQ option lines ("A. ...", "(B) ...", "C) ...")
      final optMatch = _optionPattern.firstMatch(line);
      if (optMatch != null) {
        inOptionsSection = true;
        final label = (optMatch.group(1) ?? optMatch.group(2) ?? '').toUpperCase();
        var body = (optMatch.group(3) ?? '').trim();
        final markedCorrect = _inlineCorrectMarker.hasMatch(body);
        if (markedCorrect) {
          body = body.replaceAll(_inlineCorrectMarker, '').trim();
          explicitVisibleAnswer ??= '$label. $body';
        }
        parsedOptions.add(QuestionOption(
          label: label,
          text: body,
          isVisibleAnswer: markedCorrect,
        ));
        continue;
      }

      // 3. Multi-line continuation of an option or part of the question stem
      if (inOptionsSection && parsedOptions.isNotEmpty) {
        final last = parsedOptions.removeLast();
        final markedCorrect = _inlineCorrectMarker.hasMatch(line);
        final cleanContinuation =
            line.replaceAll(_inlineCorrectMarker, '').trim();
        final combinedText = '${last.text} $cleanContinuation'.trim();
        if (markedCorrect) {
          explicitVisibleAnswer ??= '${last.label}. $combinedText';
        }
        parsedOptions.add(last.copyWith(
          text: combinedText,
          isVisibleAnswer: last.isVisibleAnswer || markedCorrect,
        ));
      } else {
        stemLines.add(line);
      }
    }

    // If an explicit visible answer references an option label ("B" or "B."), highlight that option.
    final normalizedOptions = parsedOptions.map((opt) {
      if (explicitVisibleAnswer == null) return opt;
      final ansUpper = explicitVisibleAnswer.trim().toUpperCase();
      final matchesLabel = ansUpper == opt.label ||
          ansUpper.startsWith('${opt.label}.') ||
          ansUpper.startsWith('${opt.label})') ||
          ansUpper == opt.text.toUpperCase();
      return matchesLabel ? opt.copyWith(isVisibleAnswer: true) : opt;
    }).toList();

    var stem = stemLines.join('\n').trim();
    if (stem.isNotEmpty) {
      stem = stem.replaceFirst(_questionPrefixPattern, '').trim();
    }

    // Classify question type honestly.
    final QuestionType type;
    if (normalizedOptions.length == 2 &&
        normalizedOptions.any((o) => o.text.toLowerCase() == 'true') &&
        normalizedOptions.any((o) => o.text.toLowerCase() == 'false')) {
      type = QuestionType.trueFalse;
    } else if (normalizedOptions.length >= 2) {
      type = QuestionType.mcq;
    } else if (stem.isNotEmpty) {
      type = QuestionType.shortAnswer;
    } else {
      type = QuestionType.unknown;
    }

    final provenance = explicitVisibleAnswer != null
        ? AnswerProvenance.sourceVisible
        : AnswerProvenance.none;

    // Assess capture completeness & OCR uncertainty.
    if (ocr.averageConfidence < 0.72) {
      reviewNotes.add(
        'Low OCR confidence (${(ocr.averageConfidence * 100).round()}%) — verify against original screenshot.',
      );
    }
    if (ocr.lowConfidenceWords.isNotEmpty) {
      final sample = ocr.lowConfidenceWords.take(4).join(', ');
      reviewNotes.add('Uncertain OCR words: $sample');
    }
    if (stem.length < 8) {
      reviewNotes.add('Question stem looks short or incomplete.');
    }
    if (normalizedOptions.length == 1) {
      reviewNotes.add('Only 1 option detected — part of the MCQ may be cut off.');
    }

    final ProcessingStatus status;
    if (stem.isEmpty) {
      status = ProcessingStatus.incomplete;
    } else if (reviewNotes.isNotEmpty) {
      status = ProcessingStatus.needsReview;
    } else {
      status = ProcessingStatus.complete;
    }

    return ExtractedQuestionDraft(
      questionText: stem.isEmpty ? rawText : stem,
      rawOcrText: rawText,
      questionType: type,
      options: normalizedOptions,
      visibleAnswer: explicitVisibleAnswer,
      answerProvenance: provenance,
      ocrConfidence: ocr.averageConfidence,
      processingStatus: status,
      reviewNotes: reviewNotes,
    );
  }
}
