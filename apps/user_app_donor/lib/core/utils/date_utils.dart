// Date and time formatting helpers and constants for user app donor.

const List<String> kShortMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const List<String> kShortWeekdays = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
];

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Formats a local [DateTime] as `Today`, `Yesterday`, or `24 Jul 2026`.
String formatDayOrDate(DateTime dt, {DateTime? now}) {
  final today = now ?? DateTime.now();
  if (_isSameDay(dt, today)) return 'Today';
  if (_isSameDay(dt, today.subtract(const Duration(days: 1)))) {
    return 'Yesterday';
  }
  return '${dt.day} ${kShortMonths[dt.month - 1]} ${dt.year}';
}

/// Formats a local [DateTime] as `Today, 2:30 PM`, `Yesterday, ...`, or `24 Jul 2026, 2:30 PM`.
String formatDateTimeWithDay(DateTime dt, {DateTime? now}) {
  final dayLabel = formatDayOrDate(dt, now: now);
  final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final ampm = dt.hour >= 12 ? 'PM' : 'AM';
  final min = dt.minute.toString().padLeft(2, '0');
  return '$dayLabel, $hour:$min $ampm';
}

