/// Formats and parses calendar dates (YYYY-MM-DD) in Asia/Kolkata (UTC+05:30).
class KolkataDate {
  static const Duration _istOffset = Duration(hours: 5, minutes: 30);

  static DateTime now() {
    return DateTime.now().toUtc().add(_istOffset);
  }

  static String todayString() {
    return format(now());
  }

  static String format(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static DateTime parse(String raw) {
    final parts = raw.split('-');
    if (parts.length != 3) {
      throw FormatException('Invalid date: $raw');
    }
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }
}
