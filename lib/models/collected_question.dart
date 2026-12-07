import 'package:uuid/uuid.dart';

enum QuestionType { mcq, trueFalse, shortAnswer, unknown }

/// Strictly distinguishes visible source answers from manual corrections or AI suggestions.
enum AnswerProvenance {
  none,
  sourceVisible,
  userCorrected,
  aiSuggested,
}

enum ProcessingStatus {
  complete,
  needsReview,
  incomplete,
  failed,
}

enum TransferStatus {
  localOnly,
  queued,
  transferred,
}

class QuestionOption {
  const QuestionOption({
    required this.label,
    required this.text,
    this.isVisibleAnswer = false,
  });

  final String label;
  final String text;
  final bool isVisibleAnswer;

  QuestionOption copyWith({
    String? label,
    String? text,
    bool? isVisibleAnswer,
  }) {
    return QuestionOption(
      label: label ?? this.label,
      text: text ?? this.text,
      isVisibleAnswer: isVisibleAnswer ?? this.isVisibleAnswer,
    );
  }

  Map<String, Object?> toJson() => {
        'label': label,
        'text': text,
        'isVisibleAnswer': isVisibleAnswer,
      };

  factory QuestionOption.fromJson(Map<String, dynamic> json) => QuestionOption(
        label: (json['label'] as String?) ?? '',
        text: (json['text'] as String?) ?? '',
        isVisibleAnswer: (json['isVisibleAnswer'] as bool?) ?? false,
      );
}

class CollectedQuestion {
  const CollectedQuestion({
    required this.id,
    required this.sessionId,
    required this.questionText,
    required this.rawOcrText,
    required this.questionType,
    required this.options,
    required this.answerProvenance,
    required this.ocrConfidence,
    required this.capturedAt,
    required this.processingStatus,
    this.originalImagePath,
    this.originalImageBase64,
    this.visibleAnswer,
    this.userCorrectedQuestion,
    this.userCorrectedAnswer,
    this.ocrEngine = 'Tesseract TSV',
    this.captureMethod = 'region',
    this.reviewNotes = const [],
    this.tags = const [],
    this.isPinned = false,
    this.transferStatus = TransferStatus.localOnly,
  });

  final String id;
  final String sessionId;
  final String? originalImagePath;
  final String? originalImageBase64;
  final String questionText;
  final String rawOcrText;
  final QuestionType questionType;
  final List<QuestionOption> options;
  final String? visibleAnswer;
  final AnswerProvenance answerProvenance;
  final double ocrConfidence; // 0.0 to 1.0
  final DateTime capturedAt;
  final ProcessingStatus processingStatus;
  final String? userCorrectedQuestion;
  final String? userCorrectedAnswer;
  final String ocrEngine;
  final String captureMethod;
  final List<String> reviewNotes;
  final List<String> tags;
  final bool isPinned;
  final TransferStatus transferStatus;

  String get effectiveQuestionText =>
      (userCorrectedQuestion != null && userCorrectedQuestion!.trim().isNotEmpty)
          ? userCorrectedQuestion!.trim()
          : questionText;

  String? get effectiveAnswer =>
      (userCorrectedAnswer != null && userCorrectedAnswer!.trim().isNotEmpty)
          ? userCorrectedAnswer!.trim()
          : visibleAnswer;

  bool get hasVisibleOrCorrectedAnswer =>
      effectiveAnswer != null && effectiveAnswer!.trim().isNotEmpty;

  bool get isUncertain =>
      processingStatus == ProcessingStatus.needsReview ||
      processingStatus == ProcessingStatus.incomplete ||
      processingStatus == ProcessingStatus.failed ||
      ocrConfidence < 0.72;

  String get displayHeadline {
    final text = effectiveQuestionText;
    if (text.trim().isEmpty) return 'Incomplete capture (needs review)';
    final firstLine = text
        .split('\n')
        .map((e) => e.trim())
        .firstWhere((e) => e.isNotEmpty, orElse: () => text.trim());
    if (firstLine.length <= 64) return firstLine;
    return '${firstLine.substring(0, 64).trimRight()}…';
  }

  String get typeLabel {
    switch (questionType) {
      case QuestionType.mcq:
        return 'MCQ (${options.length})';
      case QuestionType.trueFalse:
        return 'True / False';
      case QuestionType.shortAnswer:
        return 'Short Answer';
      case QuestionType.unknown:
        return 'Unclassified';
    }
  }

  String get provenanceLabel {
    switch (answerProvenance) {
      case AnswerProvenance.sourceVisible:
        return 'Visible in source';
      case AnswerProvenance.userCorrected:
        return 'User corrected';
      case AnswerProvenance.aiSuggested:
        return 'AI suggested';
      case AnswerProvenance.none:
        return 'No visible answer';
    }
  }

  factory CollectedQuestion.create({
    required String sessionId,
    required String questionText,
    required String rawOcrText,
    required QuestionType questionType,
    required List<QuestionOption> options,
    required AnswerProvenance answerProvenance,
    required double ocrConfidence,
    required ProcessingStatus processingStatus,
    String? originalImagePath,
    String? originalImageBase64,
    String? visibleAnswer,
    String ocrEngine = 'Tesseract TSV',
    String captureMethod = 'region',
    List<String> reviewNotes = const [],
    List<String> tags = const [],
  }) {
    return CollectedQuestion(
      id: const Uuid().v4(),
      sessionId: sessionId,
      originalImagePath: originalImagePath,
      originalImageBase64: originalImageBase64,
      questionText: questionText,
      rawOcrText: rawOcrText,
      questionType: questionType,
      options: options,
      visibleAnswer: visibleAnswer,
      answerProvenance: answerProvenance,
      ocrConfidence: ocrConfidence.clamp(0.0, 1.0),
      capturedAt: DateTime.now().toUtc(),
      processingStatus: processingStatus,
      ocrEngine: ocrEngine,
      captureMethod: captureMethod,
      reviewNotes: reviewNotes,
      tags: tags,
    );
  }

  CollectedQuestion copyWith({
    String? sessionId,
    String? originalImagePath,
    String? originalImageBase64,
    String? questionText,
    String? rawOcrText,
    QuestionType? questionType,
    List<QuestionOption>? options,
    String? visibleAnswer,
    AnswerProvenance? answerProvenance,
    double? ocrConfidence,
    DateTime? capturedAt,
    ProcessingStatus? processingStatus,
    String? userCorrectedQuestion,
    String? userCorrectedAnswer,
    String? ocrEngine,
    String? captureMethod,
    List<String>? reviewNotes,
    List<String>? tags,
    bool? isPinned,
    TransferStatus? transferStatus,
  }) {
    return CollectedQuestion(
      id: id,
      sessionId: sessionId ?? this.sessionId,
      originalImagePath: originalImagePath ?? this.originalImagePath,
      originalImageBase64: originalImageBase64 ?? this.originalImageBase64,
      questionText: questionText ?? this.questionText,
      rawOcrText: rawOcrText ?? this.rawOcrText,
      questionType: questionType ?? this.questionType,
      options: options ?? this.options,
      visibleAnswer: visibleAnswer ?? this.visibleAnswer,
      answerProvenance: answerProvenance ?? this.answerProvenance,
      ocrConfidence: ocrConfidence ?? this.ocrConfidence,
      capturedAt: capturedAt ?? this.capturedAt,
      processingStatus: processingStatus ?? this.processingStatus,
      userCorrectedQuestion:
          userCorrectedQuestion ?? this.userCorrectedQuestion,
      userCorrectedAnswer: userCorrectedAnswer ?? this.userCorrectedAnswer,
      ocrEngine: ocrEngine ?? this.ocrEngine,
      captureMethod: captureMethod ?? this.captureMethod,
      reviewNotes: reviewNotes ?? this.reviewNotes,
      tags: tags ?? this.tags,
      isPinned: isPinned ?? this.isPinned,
      transferStatus: transferStatus ?? this.transferStatus,
    );
  }

  Map<String, Object?> toJson({bool includeImageBytes = true}) => {
        'id': id,
        'sessionId': sessionId,
        if (originalImagePath != null) 'originalImagePath': originalImagePath,
        if (includeImageBytes && originalImageBase64 != null)
          'originalImageBase64': originalImageBase64,
        'questionText': questionText,
        'rawOcrText': rawOcrText,
        'questionType': questionType.name,
        'options': options.map((e) => e.toJson()).toList(),
        if (visibleAnswer != null) 'visibleAnswer': visibleAnswer,
        'answerProvenance': answerProvenance.name,
        'ocrConfidence': ocrConfidence,
        'capturedAt': capturedAt.toIso8601String(),
        'processingStatus': processingStatus.name,
        if (userCorrectedQuestion != null)
          'userCorrectedQuestion': userCorrectedQuestion,
        if (userCorrectedAnswer != null)
          'userCorrectedAnswer': userCorrectedAnswer,
        'ocrEngine': ocrEngine,
        'captureMethod': captureMethod,
        'reviewNotes': reviewNotes,
        'tags': tags,
        'isPinned': isPinned,
        'transferStatus': transferStatus.name,
      };

  factory CollectedQuestion.fromJson(Map<String, dynamic> json) {
    final rawOptions = (json['options'] as List<dynamic>?) ?? const [];
    final rawReview = (json['reviewNotes'] as List<dynamic>?) ?? const [];
    final rawTags = (json['tags'] as List<dynamic>?) ?? const [];

    return CollectedQuestion(
      id: json['id'] as String,
      sessionId: (json['sessionId'] as String?) ?? 'default',
      originalImagePath: json['originalImagePath'] as String?,
      originalImageBase64: json['originalImageBase64'] as String?,
      questionText: (json['questionText'] as String?) ?? '',
      rawOcrText: (json['rawOcrText'] as String?) ?? '',
      questionType: QuestionType.values.firstWhere(
        (e) => e.name == json['questionType'],
        orElse: () => QuestionType.unknown,
      ),
      options: rawOptions
          .map((e) => QuestionOption.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      visibleAnswer: json['visibleAnswer'] as String?,
      answerProvenance: AnswerProvenance.values.firstWhere(
        (e) => e.name == json['answerProvenance'],
        orElse: () => AnswerProvenance.none,
      ),
      ocrConfidence: ((json['ocrConfidence'] as num?) ?? 0.0).toDouble(),
      capturedAt: DateTime.parse(json['capturedAt'] as String),
      processingStatus: ProcessingStatus.values.firstWhere(
        (e) => e.name == json['processingStatus'],
        orElse: () => ProcessingStatus.needsReview,
      ),
      userCorrectedQuestion: json['userCorrectedQuestion'] as String?,
      userCorrectedAnswer: json['userCorrectedAnswer'] as String?,
      ocrEngine: (json['ocrEngine'] as String?) ?? 'Tesseract TSV',
      captureMethod: (json['captureMethod'] as String?) ?? 'region',
      reviewNotes: rawReview.map((e) => e.toString()).toList(),
      tags: rawTags.map((e) => e.toString()).toList(),
      isPinned: (json['isPinned'] as bool?) ?? false,
      transferStatus: TransferStatus.values.firstWhere(
        (e) => e.name == json['transferStatus'],
        orElse: () => TransferStatus.localOnly,
      ),
    );
  }
}
