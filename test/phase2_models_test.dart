import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_gate/models/leave_status.dart';
import 'package:hostel_gate/models/student_record.dart';
import 'package:hostel_gate/services/kolkata_date.dart';

void main() {
  test('KolkataDate formats and parses YYYY-MM-DD', () {
    final dt = DateTime(2026, 12, 25);
    expect(KolkataDate.format(dt), '2026-12-25');
    expect(KolkataDate.parse('2026-12-25'), dt);
    expect(() => KolkataDate.parse('2026/12/25'), throwsFormatException);
  });

  test('StudentRecord parses optional leave and device fields', () {
    final record = StudentRecord.fromMap({
      'secId': '22CS001',
      'name': 'Test Student',
      'year': 3,
      'status': 'Leave granted',
      'activeLeaveId': 'leave123',
      'deviceId': 'dev456',
      'lateReturnAlert': false,
    });

    expect(record.secId, '22CS001');
    expect(record.year, 3);
    expect(record.status, LeaveStatus.leaveGranted);
    expect(record.activeLeaveId, 'leave123');
    expect(record.deviceId, 'dev456');
    expect(record.lateReturnAlert, false);
  });
}
