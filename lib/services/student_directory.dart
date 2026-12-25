import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/leave_record.dart';
import '../models/student_record.dart';

class StudentDirectory {
  StudentDirectory({FirebaseFirestore? firestore})
      : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  Stream<StudentRecord?> watchStudent(String secId) {
    return _firestore.collection('students').doc(secId).snapshots().map((doc) {
      final data = doc.data();
      if (!doc.exists || data == null) return null;
      return StudentRecord.fromMap(data);
    });
  }

  /// Warden list. Rules reject this query for every other role.
  Stream<List<StudentRecord>> watchAllStudents() {
    return _firestore
        .collection('students')
        .orderBy('secId')
        .snapshots()
        .map((snap) => snap.docs.map((d) => StudentRecord.fromMap(d.data())).toList());
  }

  /// Warden list count.
  Stream<int> watchStudentCount() {
    return _firestore.collection('students').snapshots().map((snap) => snap.size);
  }

  Stream<LeaveRecord?> watchLeave(String leaveId) {
    return _firestore.collection('leaves').doc(leaveId).snapshots().map((doc) {
      if (!doc.exists) return null;
      return LeaveRecord.fromDoc(doc);
    });
  }

  /// Watches recent leaves for a student (or all leaves for warden).
  Stream<List<LeaveRecord>> watchLeavesForStudent(String secId) {
    return _firestore
        .collection('leaves')
        .where('secId', isEqualTo: secId)
        .snapshots()
        .map((snap) {
          final list = snap.docs.map(LeaveRecord.fromDoc).toList();
          list.sort((a, b) {
            final aTime = a.grantedAt?.millisecondsSinceEpoch ?? 0;
            final bTime = b.grantedAt?.millisecondsSinceEpoch ?? 0;
            return bTime.compareTo(aTime);
          });
          return list;
        });
  }

  Stream<List<LeaveRecord>> watchAllLeaves() {
    return _firestore.collection('leaves').snapshots().map((snap) {
      final list = snap.docs.map(LeaveRecord.fromDoc).toList();
      list.sort((a, b) {
        final aTime = a.grantedAt?.millisecondsSinceEpoch ?? 0;
        final bTime = b.grantedAt?.millisecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      });
      return list;
    });
  }
}
