enum TaskStatus {
  urgent('URGENT'),
  pending('PENDING'),
  inProgress('IN_PROGRESS'),
  completed('COMPLETED'),
  unknown('UNKNOWN');

  const TaskStatus(this.code);
  final String code;

  static TaskStatus parse(Object? value) =>
      values
          .where(
            (s) =>
                s.code == (value is String ? value.trim().toUpperCase() : null),
          )
          .firstOrNull ??
      unknown;
}

class TaskModel {
  final int? id;
  final String uuid;
  final String title;
  final String description;
  final TaskStatus status;
  final String? createdDate;
  final bool needsSyncReview;

  TaskModel({
    this.id,
    required this.uuid,
    required this.title,
    required this.description,
    required this.status,
    this.createdDate,
    this.needsSyncReview = false,
  });

  // Java returns a LocalDate. Keep that calendar day, without a timezone
  // conversion; older cached rows may have a local ISO timestamp instead.
  static String? calendarDay(Object? input) {
    if (input is! String) return null;
    final text = input.trim();
    final match = RegExp(r'^(\d{4}-\d{2}-\d{2})(?:$|[T ])').firstMatch(text);
    if (match == null) return null;
    final day = match.group(1)!;
    final parsed = DateTime.tryParse(day);
    return parsed != null && parsed.toIso8601String().startsWith(day)
        ? day
        : null;
  }

  factory TaskModel.fromJson(Map<String, dynamic> json) {
    final raw = json['id'];
    final id = raw is int
        ? raw
        : raw is String
        ? int.tryParse(raw.trim())
        : null;
    if (id == null || id <= 0) {
      throw const FormatException('Server task has no usable ID');
    }
    final clientId = json['uuid'];
    return TaskModel(
      id: id,
      uuid: clientId is String && clientId.trim().isNotEmpty
          ? clientId.trim()
          : id.toString(),
      title: json['title'] is String ? json['title'] as String : '',
      description: json['description'] is String
          ? json['description'] as String
          : '',
      status: TaskStatus.parse(json['status']),
      createdDate: calendarDay(json['createdDate']),
    );
  }

  Map<String, dynamic> toJson() {
    if (status == TaskStatus.unknown) {
      throw StateError('Choose a known task status before saving.');
    }
    return {'title': title, 'description': description, 'status': status.code};
  }

  bool get isCompleted => status == TaskStatus.completed;
  bool get isOpen => !isCompleted && status != TaskStatus.unknown;
}
