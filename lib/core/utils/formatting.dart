/// Human-friendly relative dates for library listings.
String formatRelativeDate(DateTime date, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final today = DateTime(current.year, current.month, current.day);
  final day = DateTime(date.year, date.month, date.day);
  final diffDays = today.difference(day).inDays;
  final time = '${_two(date.hour)}:${_two(date.minute)}';
  if (diffDays == 0) {
    final minutes = current.difference(date).inMinutes;
    if (minutes < 1) return 'Just now';
    if (minutes < 60) return '$minutes min ago';
    return 'Today, $time';
  }
  if (diffDays == 1) return 'Yesterday, $time';
  if (diffDays < 7) return '${_weekdays[date.weekday - 1]}, $time';
  final sameYear = date.year == current.year;
  return '${_months[date.month - 1]} ${date.day}${sameYear ? '' : ', ${date.year}'}';
}

String _two(int v) => v.toString().padLeft(2, '0');

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Makes a string safe for use as a file name on macOS and Windows.
String sanitizeFileName(String input, {String fallback = 'Untitled'}) {
  final cleaned = input
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '-')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+'), '');
  if (cleaned.isEmpty) return fallback;
  return cleaned.length > 120 ? cleaned.substring(0, 120).trim() : cleaned;
}
