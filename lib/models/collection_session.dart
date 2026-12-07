import 'package:uuid/uuid.dart';

class CollectionSession {
  const CollectionSession({
    required this.id,
    required this.title,
    required this.hostDeviceName,
    required this.startedAt,
    this.endedAt,
  });

  final String id;
  final String title;
  final String hostDeviceName;
  final DateTime startedAt;
  final DateTime? endedAt;

  bool get isActive => endedAt == null;

  factory CollectionSession.start({
    required String title,
    required String hostDeviceName,
  }) {
    return CollectionSession(
      id: const Uuid().v4(),
      title: title.trim().isEmpty ? 'Quiz Collection Session' : title.trim(),
      hostDeviceName: hostDeviceName.trim().isEmpty
          ? 'Windows PC'
          : hostDeviceName.trim(),
      startedAt: DateTime.now().toUtc(),
    );
  }

  CollectionSession copyWith({
    String? title,
    String? hostDeviceName,
    DateTime? startedAt,
    DateTime? endedAt,
    bool clearEndedAt = false,
  }) {
    return CollectionSession(
      id: id,
      title: title ?? this.title,
      hostDeviceName: hostDeviceName ?? this.hostDeviceName,
      startedAt: startedAt ?? this.startedAt,
      endedAt: clearEndedAt ? null : (endedAt ?? this.endedAt),
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'hostDeviceName': hostDeviceName,
        'startedAt': startedAt.toIso8601String(),
        if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
      };

  factory CollectionSession.fromJson(Map<String, dynamic> json) =>
      CollectionSession(
        id: json['id'] as String,
        title: (json['title'] as String?) ?? 'Quiz Collection Session',
        hostDeviceName: (json['hostDeviceName'] as String?) ?? 'Windows PC',
        startedAt: DateTime.parse(json['startedAt'] as String),
        endedAt: json['endedAt'] != null
            ? DateTime.parse(json['endedAt'] as String)
            : null,
      );
}
