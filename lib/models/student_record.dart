import 'leave_status.dart';

class StudentRecord {
  const StudentRecord({
    required this.secId,
    required this.name,
    required this.year,
    required this.status,
    this.activeLeaveId,
    this.deviceId,
    this.lateReturnAlert = false,
  });

  final String secId;
  final String name;
  final int year;
  final LeaveStatus status;
  final String? activeLeaveId;
  final String? deviceId;
  final bool lateReturnAlert;

  factory StudentRecord.fromMap(Map<String, dynamic> data) {
    return StudentRecord(
      secId: data['secId'] as String,
      name: data['name'] as String,
      year: (data['year'] as num).toInt(),
      status: LeaveStatus.parse(data['status'] as String),
      activeLeaveId: data['activeLeaveId'] as String?,
      deviceId: data['deviceId'] as String?,
      lateReturnAlert: (data['lateReturnAlert'] as bool?) ?? false,
    );
  }
}
