import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_gate/models/leave_status.dart';
import 'package:hostel_gate/widgets/status_banner.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('status banner shows the status in words', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StatusBanner(status: LeaveStatus.notEntered),
        ),
      ),
    );

    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Not entered'), findsOneWidget);
  });
}
