import 'package:material_ui/material_ui.dart';

import '../models/leave_status.dart';

/// UN SDG palette for Sairam Hostel Gate Pass.
class AppColors {
  static const Color primary = Color(0xFF19486A);
  static const Color action = Color(0xFF00689D);
  static const Color allowed = Color(0xFF4C9F38);
  static const Color warning = Color(0xFFFD9D24);
  static const Color blocked = Color(0xFFC5192D);
  static const Color background = Color(0xFFFFFFFF);
  static const Color surface = Color(0xFFF4F7F8);
  static const Color text = Color(0xFF1C2830);
  static const Color muted = Color(0xFF5C6B76);
  static const Color line = Color(0xFFD5DEE4);

  static Color forStatus(LeaveStatus status) => switch (status) {
        LeaveStatus.entered => primary,
        LeaveStatus.leaveGranted => allowed,
        LeaveStatus.onLeave => warning,
        LeaveStatus.notEntered => blocked,
      };
}

class AppTheme {
  static ThemeData get lightTheme {
    const scheme = ColorScheme.light(
      primary: AppColors.primary,
      onPrimary: Colors.white,
      secondary: AppColors.action,
      onSecondary: Colors.white,
      error: AppColors.blocked,
      onError: Colors.white,
      surface: AppColors.background,
      onSurface: AppColors.text,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.action,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppColors.line,
          disabledForegroundColor: AppColors.muted,
          minimumSize: const Size.fromHeight(52),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        labelStyle: const TextStyle(color: AppColors.muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.action, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      ),
      cardTheme: CardThemeData(
        color: AppColors.background,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppColors.line),
        ),
      ),
    );
  }
}
