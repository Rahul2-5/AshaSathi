/// The ASHA workday follows Asia/Kolkata, not the handset's time zone.
/// Modern India Standard Time is UTC+05:30 with no seasonal shift.
class TaskWorkday {
  static String of(DateTime instant) => instant
      .toUtc()
      .add(const Duration(hours: 5, minutes: 30))
      .toIso8601String()
      .substring(0, 10);

  static String? parse(Object? value) {
    if (value is! String ||
        !RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$').hasMatch(value)) {
      return null;
    }
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date == null || date.toIso8601String().substring(0, 10) != value) {
      return null;
    }
    return value;
  }
}
