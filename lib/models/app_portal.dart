/// Which website this build is serving.
enum AppPortal {
  student,
  warden;

  String get title => switch (this) {
        AppPortal.student => 'Sairam Gate Pass — Student',
        AppPortal.warden => 'Sairam Gate Pass — Warden',
      };

  String get idLabel => switch (this) {
        AppPortal.student => 'SEC ID',
        AppPortal.warden => 'Staff ID',
      };

  String get siteLabel => switch (this) {
        AppPortal.student => 'Student',
        AppPortal.warden => 'Warden and gate',
      };

  bool acceptsRole(String role) => switch (this) {
        AppPortal.student => role == 'student',
        AppPortal.warden => role == 'warden' || role == 'watchman',
      };
}
