import 'package:cloud_firestore/cloud_firestore.dart';

class GateLogRecord {
  const GateLogRecord({
    required this.id,
    required this.secId,
    required this.studentName,
    required this.studentYear,
    required this.allowed,
    required this.action,
    required this.resultStatus,
    required this.reason,
    required this.scannedAtMs,
  });

  final String id;
  final String secId;
  final String studentName;
  final int studentYear;
  final bool allowed;
  final String action;
  final String resultStatus;
  final String reason;
  final int scannedAtMs;

  factory GateLogRecord.fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? const <String, dynamic>{};
    return GateLogRecord(
      id: doc.id,
      secId: (data['secId'] as String?) ?? '',
      studentName: (data['studentName'] as String?) ?? '',
      studentYear: ((data['studentYear'] as num?) ?? 1).toInt(),
      allowed: (data['allowed'] as bool?) ?? false,
      action: (data['action'] as String?) ?? '',
      resultStatus: (data['resultStatus'] as String?) ?? '',
      reason: (data['reason'] as String?) ?? '',
      scannedAtMs: ((data['scannedAtMs'] as num?) ?? 0).toInt(),
    );
  }
}
