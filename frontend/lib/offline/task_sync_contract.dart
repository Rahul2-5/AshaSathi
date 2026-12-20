import '../task/task_workday.dart';

class TaskSyncContract {
  static const capabilityHeader = 'x-ashasathi-task-contract';
  static const workdayHeader = 'x-ashasathi-workday';
  static const capability = 'idempotent-v1';

  static String? _header(Map<String, String> headers, String name) => headers
      .entries
      .where((entry) => entry.key.toLowerCase() == name)
      .firstOrNull
      ?.value;

  static bool isSupported(Map<String, String> headers) =>
      _header(headers, capabilityHeader) == capability;

  static String? serverWorkday(Map<String, String> headers) =>
      TaskWorkday.parse(_header(headers, workdayHeader));
}
