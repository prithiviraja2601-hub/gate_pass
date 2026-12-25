/// Hostel presence. The word is the source of truth; colour only supports it.
enum LeaveStatus {
  entered,
  leaveGranted,
  onLeave,
  notEntered;

  String get label => switch (this) {
        LeaveStatus.entered => 'Entered',
        LeaveStatus.leaveGranted => 'Leave granted',
        LeaveStatus.onLeave => 'On leave',
        LeaveStatus.notEntered => 'Not entered',
      };

  static LeaveStatus parse(String raw) {
    for (final status in LeaveStatus.values) {
      if (status.label == raw) return status;
    }
    throw FormatException('Unknown leave status: $raw');
  }
}
