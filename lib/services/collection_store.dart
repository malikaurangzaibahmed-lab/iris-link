import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/collected_question.dart';
import '../models/collection_session.dart';
import 'app_settings.dart';
import 'windows_capture_service.dart';

class CollectionStore extends ChangeNotifier {
  CollectionStore._();
  static final CollectionStore instance = CollectionStore._();

  static const _sessionsKey = 'iris_link_sessions_v2';
  static const _questionsKey = 'iris_link_questions_v2';
  static const _activeSessionKey = 'iris_link_active_session_v2';
  static const _pendingTransferKey = 'iris_link_pending_transfer_v2';

  final List<CollectionSession> _sessions = [];
  final List<CollectedQuestion> _questions = [];
  final Set<String> _pendingTransferIds = {};
  String? _activeSessionId;

  List<CollectionSession>? _cachedSessions;
  List<CollectedQuestion>? _cachedQuestions;
  int? _cachedRecognizedCount;
  int? _cachedUncertainCount;

  void _invalidateCaches() {
    _cachedSessions = null;
    _cachedQuestions = null;
    _cachedRecognizedCount = null;
    _cachedUncertainCount = null;
  }

  void _emitChanged() {
    _invalidateCaches();
    notifyListeners();
  }

  List<CollectionSession> get sessions {
    return _cachedSessions ??= List<CollectionSession>.unmodifiable(
      List<CollectionSession>.from(_sessions)
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt)),
    );
  }

  CollectionSession? get activeSession {
    if (_activeSessionId != null) {
      for (final s in _sessions) {
        if (s.id == _activeSessionId) return s;
      }
    }
    for (final s in _sessions) {
      if (s.isActive) return s;
    }
    return _sessions.isNotEmpty ? _sessions.first : null;
  }

  List<CollectedQuestion> get questions {
    return _cachedQuestions ??= List<CollectedQuestion>.unmodifiable(
      List<CollectedQuestion>.from(_questions)
        ..sort((a, b) {
          if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
          return b.capturedAt.compareTo(a.capturedAt);
        }),
    );
  }

  List<CollectedQuestion> questionsForSession(String sessionId) =>
      List.unmodifiable(
        questions.where((q) => q.sessionId == sessionId),
      );

  List<CollectedQuestion> get pendingTransferQuestions => List.unmodifiable(
        _questions.where((q) => _pendingTransferIds.contains(q.id)),
      );

  int get pendingTransferCount => _pendingTransferIds.length;
  int get totalCapturesCount => _questions.length;
  int get recognizedQuestionsCount => _cachedRecognizedCount ??= _questions
      .where((q) =>
          q.effectiveQuestionText.trim().isNotEmpty &&
          q.processingStatus != ProcessingStatus.failed)
      .length;
  int get uncertainCapturesCount =>
      _cachedUncertainCount ??= _questions.where((q) => q.isUncertain).length;
  int get mcqCount =>
      _questions.where((q) => q.questionType == QuestionType.mcq).length;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();

    final rawSessions = prefs.getString(_sessionsKey);
    if (rawSessions != null) {
      try {
        final decoded = jsonDecode(rawSessions) as List<dynamic>;
        _sessions
          ..clear()
          ..addAll(decoded.map((e) =>
              CollectionSession.fromJson(Map<String, dynamic>.from(e as Map))));
      } catch (_) {}
    }

    final rawQuestions = prefs.getString(_questionsKey);
    if (rawQuestions != null) {
      try {
        final decoded = jsonDecode(rawQuestions) as List<dynamic>;
        _questions
          ..clear()
          ..addAll(decoded.map((e) =>
              CollectedQuestion.fromJson(Map<String, dynamic>.from(e as Map))));
      } catch (_) {}
    }

    _activeSessionId = prefs.getString(_activeSessionKey);
    final pending = prefs.getStringList(_pendingTransferKey);
    if (pending != null) {
      _pendingTransferIds
        ..clear()
        ..addAll(pending.where((id) => _questions.any((q) => q.id == id)));
    }
    _emitChanged();
  }

  Future<CollectionSession> ensureActiveSession({String? title}) async {
    final existing = activeSession;
    if (existing != null && existing.isActive) return existing;
    return startSession(
      title: title ?? 'Quiz Session ${_sessions.length + 1}',
    );
  }

  Future<CollectionSession> startSession({
    required String title,
    String? hostDeviceName,
  }) async {
    // End any currently active session before starting a new one.
    final now = DateTime.now().toUtc();
    for (var i = 0; i < _sessions.length; i++) {
      if (_sessions[i].isActive) {
        _sessions[i] = _sessions[i].copyWith(endedAt: now);
      }
    }
    final session = CollectionSession.start(
      title: title,
      hostDeviceName: hostDeviceName ?? AppSettings.instance.deviceName,
    );
    _sessions.insert(0, session);
    _activeSessionId = session.id;
    _emitChanged();
    await _persist();
    return session;
  }

  Future<void> selectSession(String sessionId) async {
    final exists = _sessions.any((s) => s.id == sessionId);
    if (!exists || _activeSessionId == sessionId) return;
    _activeSessionId = sessionId;
    _emitChanged();
    await _persist();
  }

  Future<void> endActiveSession() async {
    final current = activeSession;
    if (current == null || !current.isActive) return;
    final idx = _sessions.indexWhere((s) => s.id == current.id);
    if (idx != -1) {
      _sessions[idx] = _sessions[idx].copyWith(endedAt: DateTime.now().toUtc());
      _emitChanged();
      await _persist();
    }
  }

  Future<void> upsertSession(CollectionSession session) async {
    final idx = _sessions.indexWhere((s) => s.id == session.id);
    if (idx != -1) {
      _sessions[idx] = session;
    } else {
      _sessions.insert(0, session);
    }
    if (session.isActive) {
      _activeSessionId = session.id;
    }
    _emitChanged();
    await _persist();
  }

  Future<void> upsertQuestion(
    CollectedQuestion question, {
    bool queueForTransfer = false,
  }) async {
    // Persist incoming base64 screenshot to a local file when possible so Android
    // keeps original images cleanly on disk.
    final normalized = await _persistImageIfNeeded(question);

    final idx = _questions.indexWhere((q) => q.id == normalized.id);
    if (idx != -1) {
      _questions[idx] = normalized;
    } else {
      _questions.insert(0, normalized);
    }

    if (queueForTransfer) {
      _pendingTransferIds.add(normalized.id);
    }
    _emitChanged();
    await _persist();
  }

  Future<CollectedQuestion> _persistImageIfNeeded(CollectedQuestion q) async {
    if (kIsWeb || q.originalImageBase64 == null) return q;
    if (q.originalImagePath != null && File(q.originalImagePath!).existsSync()) {
      return q;
    }
    try {
      final dir = await WindowsCaptureService.capturesDirectory();
      final outFile = File('${dir.path}${Platform.pathSeparator}${q.id}.png');
      final bytes = base64Decode(q.originalImageBase64!);
      await outFile.writeAsBytes(bytes, flush: true);
      return q.copyWith(originalImagePath: outFile.path);
    } catch (_) {
      return q;
    }
  }

  Future<void> markTransferred(String questionId) async {
    _pendingTransferIds.remove(questionId);
    final idx = _questions.indexWhere((q) => q.id == questionId);
    if (idx != -1) {
      _questions[idx] =
          _questions[idx].copyWith(transferStatus: TransferStatus.transferred);
    }
    _emitChanged();
    await _persist();
  }

  Future<void> queueTransfer(String questionId) async {
    final idx = _questions.indexWhere((q) => q.id == questionId);
    if (idx != -1) {
      _pendingTransferIds.add(questionId);
      _questions[idx] =
          _questions[idx].copyWith(transferStatus: TransferStatus.queued);
      _emitChanged();
      await _persist();
    }
  }

  Future<void> togglePin(String id) async {
    final idx = _questions.indexWhere((q) => q.id == id);
    if (idx == -1) return;
    _questions[idx] = _questions[idx].copyWith(isPinned: !_questions[idx].isPinned);
    _emitChanged();
    await _persist();
  }

  Future<CollectedQuestion?> removeQuestion(String id) async {
    final idx = _questions.indexWhere((q) => q.id == id);
    if (idx == -1) return null;
    final removed = _questions.removeAt(idx);
    _pendingTransferIds.remove(id);
    _emitChanged();
    await _persist();
    return removed;
  }

  Future<void> clearAll() async {
    _questions.clear();
    _sessions.clear();
    _pendingTransferIds.clear();
    _activeSessionId = null;
    _emitChanged();
    await _persist();
  }

  String exportAsMarkdown({String? sessionId}) {
    final subset = sessionId == null ? questions : questionsForSession(sessionId);
    final buf = StringBuffer('# IRIS Link — Collected Questions\n\n');
    for (var i = 0; i < subset.length; i++) {
      final q = subset[i];
      buf.writeln('## Q${i + 1}. ${q.displayHeadline}');
      buf.writeln(
        '- **Type:** ${q.typeLabel} · **OCR Confidence:** ${(q.ocrConfidence * 100).round()}% · **Status:** ${q.processingStatus.name}',
      );
      if (q.tags.isNotEmpty) {
        buf.writeln('- **Tags:** ${q.tags.join(', ')}');
      }
      buf.writeln();
      buf.writeln(q.effectiveQuestionText);
      if (q.options.isNotEmpty) {
        buf.writeln();
        for (final opt in q.options) {
          final mark = opt.isVisibleAnswer ? ' *(visible answer)*' : '';
          buf.writeln('- **${opt.label}.** ${opt.text}$mark');
        }
      }
      if (q.hasVisibleOrCorrectedAnswer) {
        buf.writeln();
        buf.writeln(
          '> **Answer (${q.provenanceLabel}):** ${q.effectiveAnswer}',
        );
      }
      buf.writeln();
    }
    return buf.toString().trimRight();
  }

  String exportAsJson({String? sessionId}) {
    final subset = sessionId == null ? questions : questionsForSession(sessionId);
    return const JsonEncoder.withIndent('  ').convert({
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'sessions': _sessions.map((s) => s.toJson()).toList(),
      'questions':
          subset.map((q) => q.toJson(includeImageBytes: false)).toList(),
    });
  }

  Future<void> _persist() async {
    _invalidateCaches();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _sessionsKey,
      jsonEncode(_sessions.map((s) => s.toJson()).toList()),
    );
    // Avoid bloating SharedPreferences with huge base64 strings once saved on disk.
    await prefs.setString(
      _questionsKey,
      jsonEncode(
        _questions
            .map((q) => q.toJson(
                  includeImageBytes: q.originalImagePath == null,
                ))
            .toList(),
      ),
    );
    if (_activeSessionId != null) {
      await prefs.setString(_activeSessionKey, _activeSessionId!);
    } else {
      await prefs.remove(_activeSessionKey);
    }
    await prefs.setStringList(_pendingTransferKey, _pendingTransferIds.toList());
  }
}
