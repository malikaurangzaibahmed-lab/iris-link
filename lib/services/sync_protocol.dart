import '../models/collected_question.dart';
import '../models/collection_session.dart';

class SyncMessageType {
  static const hello = 'device.hello';
  static const syncRequest = 'sync.request';
  static const sessionSync = 'session.sync';
  static const questionCreated = 'question.created';
  static const questionUpdated = 'question.updated';
  static const questionAck = 'question.ack';
  static const remoteTypeRequest = 'remote.type.request';
  static const remoteTypeStatus = 'remote.type.status';
  static const ping = 'ping';
  static const pong = 'pong';
  static const error = 'error';
}

class SyncEnvelope {
  const SyncEnvelope({
    required this.type,
    required this.sentAt,
    this.deviceId,
    this.deviceName,
    this.deviceRole,
    this.knownQuestionIds,
    this.session,
    this.question,
    this.questionId,
    this.message,
    this.text,
    this.typingMode,
    this.charDelayMs,
  });

  final String type;
  final DateTime sentAt;
  final String? deviceId;
  final String? deviceName;
  final String? deviceRole; // 'windows-host' | 'android-companion'
  final List<String>? knownQuestionIds;
  final CollectionSession? session;
  final CollectedQuestion? question;
  final String? questionId;
  final String? message;
  final String? text;
  final String? typingMode; // 'wiggle' | 'instant' | 'cancel'
  final int? charDelayMs;

  Map<String, Object?> toJson() => {
        'type': type,
        'sentAt': sentAt.toUtc().toIso8601String(),
        if (deviceId != null) 'deviceId': deviceId,
        if (deviceName != null) 'deviceName': deviceName,
        if (deviceRole != null) 'deviceRole': deviceRole,
        if (knownQuestionIds != null) 'knownQuestionIds': knownQuestionIds,
        if (session != null) 'session': session!.toJson(),
        if (question != null) 'question': question!.toJson(),
        if (questionId != null) 'questionId': questionId,
        if (message != null) 'message': message,
        if (text != null) 'text': text,
        if (typingMode != null) 'typingMode': typingMode,
        if (charDelayMs != null) 'charDelayMs': charDelayMs,
      };

  factory SyncEnvelope.fromJson(Map<String, dynamic> json) {
    final rawSession = json['session'];
    final rawQuestion = json['question'];
    final rawSentAt = json['sentAt'] as String?;
    final rawKnown = json['knownQuestionIds'];

    return SyncEnvelope(
      type: (json['type'] as String?) ?? SyncMessageType.error,
      sentAt: rawSentAt != null
          ? (DateTime.tryParse(rawSentAt) ?? DateTime.now().toUtc())
          : DateTime.now().toUtc(),
      deviceId: json['deviceId'] as String?,
      deviceName: json['deviceName'] as String?,
      deviceRole: json['deviceRole'] as String?,
      knownQuestionIds: rawKnown is List
          ? rawKnown.whereType<String>().toList(growable: false)
          : null,
      session: rawSession is Map
          ? CollectionSession.fromJson(Map<String, dynamic>.from(rawSession))
          : null,
      question: rawQuestion is Map
          ? CollectedQuestion.fromJson(Map<String, dynamic>.from(rawQuestion))
          : null,
      questionId: json['questionId'] as String?,
      message: json['message'] as String?,
      text: json['text'] as String?,
      typingMode: json['typingMode'] as String?,
      charDelayMs: (json['charDelayMs'] as num?)?.toInt(),
    );
  }
}
