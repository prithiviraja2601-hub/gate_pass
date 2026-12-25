import 'package:cloud_firestore/cloud_firestore.dart';

class LeaveHistoryEntry {
  const LeaveHistoryEntry({
    required this.action,
    required this.byStaffId,
    required this.byName,
    required this.at,
    this.note,
  });

  final String action;
  final String byStaffId;
  final String byName;
  final String at;
  final String? note;

  factory LeaveHistoryEntry.fromMap(Map<String, dynamic> data) {
    return LeaveHistoryEntry(
      action: (data['action'] as String?) ?? '',
      byStaffId: (data['byStaffId'] as String?) ?? '',
      byName: (data['byName'] as String?) ?? '',
      at: (data['at'] as String?) ?? '',
      note: data['note'] as String?,
    );
  }
}

class LeaveRecord {
  const LeaveRecord({
    required this.id,
    required this.secId,
    required this.studentName,
    required this.studentYear,
    required this.fromDate,
    required this.toDate,
    required this.reason,
    required this.leaveType,
    required this.status,
    required this.grantedByStaffId,
    required this.grantedByName,
    required this.history,
    this.lateReason,
    this.grantedAt,
  });

  final String id;
  final String secId;
  final String studentName;
  final int studentYear;
  final String fromDate;
  final String toDate;
  final String reason;
  final String leaveType;
  final String status;
  final String grantedByStaffId;
  final String grantedByName;
  final List<LeaveHistoryEntry> history;
  final String? lateReason;
  final DateTime? grantedAt;

  bool get isEditable =>
      status == 'granted' || status == 'active' || status == 'not_entered';

  bool get isCancellable => status == 'granted';

  String get leaveTypeLabel => switch (leaveType) {
        'medical' => 'Medical (1-day)',
        'festival' => 'Festival',
        _ => 'Standard',
      };

  factory LeaveRecord.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const <String, dynamic>{};
    final grantedBy = data['grantedBy'] as Map<String, dynamic>? ?? const {};
    final rawHistory = data['history'] as List<dynamic>? ?? const [];
    final ts = data['grantedAt'];
    return LeaveRecord(
      id: doc.id,
      secId: (data['secId'] as String?) ?? '',
      studentName: (data['studentName'] as String?) ?? '',
      studentYear: ((data['studentYear'] as num?) ?? 1).toInt(),
      fromDate: (data['fromDate'] as String?) ?? '',
      toDate: (data['toDate'] as String?) ?? '',
      reason: (data['reason'] as String?) ?? '',
      leaveType: (data['leaveType'] as String?) ?? 'standard',
      status: (data['status'] as String?) ?? 'granted',
      grantedByStaffId: (grantedBy['staffId'] as String?) ?? '',
      grantedByName: (grantedBy['name'] as String?) ?? '',
      history: rawHistory
          .whereType<Map<String, dynamic>>()
          .map(LeaveHistoryEntry.fromMap)
          .toList(),
      lateReason: data['lateReason'] as String?,
      grantedAt: ts is Timestamp ? ts.toDate() : null,
    );
  }
}
