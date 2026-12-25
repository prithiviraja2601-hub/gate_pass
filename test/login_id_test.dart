import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_gate/models/leave_status.dart';
import 'package:hostel_gate/services/login_id.dart';

void main() {
  test('login ids become emulator emails', () {
    expect(normalizeLoginId(' 22cs001 '), '22CS001');
    expect(emailForLoginId('22CS001'), '22cs001@gatepass.local');
    expect(emailForLoginId('warden01'), 'warden01@gatepass.local');
  });

  test('login ids reject spaces and symbols', () {
    expect(() => normalizeLoginId('22 CS'), throwsA(isA<LoginIdException>()));
    expect(() => normalizeLoginId('a@b.com'), throwsA(isA<LoginIdException>()));
    expect(() => normalizeLoginId('abc'), throwsA(isA<LoginIdException>()));
  });

  test('status labels stay in words', () {
    expect(LeaveStatus.values.map((status) => status.label).toList(), [
      'Entered',
      'Leave granted',
      'On leave',
      'Not entered',
    ]);
    expect(LeaveStatus.parse('Not entered'), LeaveStatus.notEntered);
    expect(() => LeaveStatus.parse('absent'), throwsFormatException);
  });
}
