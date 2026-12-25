class SessionUser {
  const SessionUser({
    required this.uid,
    required this.role,
    required this.loginId,
    required this.displayName,
  });

  final String uid;
  final String role;
  final String loginId;
  final String displayName;

  bool get isStudent => role == 'student';
  bool get isWarden => role == 'warden';
  bool get isWatchman => role == 'watchman';
}
