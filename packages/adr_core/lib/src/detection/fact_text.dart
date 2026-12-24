/// Small helpers for wording facts. Internal to the detection area.
library;

/// `1 device` or `3 devices`.
String countOf(int count, String singular, [String? plural]) =>
    '$count ${count == 1 ? singular : plural ?? '${singular}s'}';

/// Joins [items] as `A`, `A and B`, or `A, B and C`, listing at most [max]
/// and summarizing the rest as `and N more`. At least one item is always
/// listed.
String joinNames(List<String> items, {int max = 5}) {
  if (items.isEmpty) return '';
  if (max < 1) max = 1;
  if (items.length > max) {
    final shown = items.take(max).join(', ');
    return '$shown and ${items.length - max} more';
  }
  if (items.length == 1) return items.single;
  return '${items.take(items.length - 1).join(', ')} and ${items.last}';
}

/// A percentage without a needless `.0`, such as `50%` or `33.3%`.
String percentText(double percent) {
  final rounded = (percent * 10).round() / 10;
  return rounded == rounded.truncateToDouble()
      ? '${rounded.toInt()}%'
      : '$rounded%';
}

String _two(int value) => value.toString().padLeft(2, '0');

/// The local wall-clock time of [moment]: `HH:mm` when it is on the same
/// local day as [now], else `yyyy-MM-dd HH:mm`.
String clockText(DateTime moment, DateTime now) {
  final local = moment.toLocal();
  final today = now.toLocal();
  final time = '${_two(local.hour)}:${_two(local.minute)}';
  if (local.year == today.year &&
      local.month == today.month &&
      local.day == today.day) {
    return time;
  }
  return '${local.year}-${_two(local.month)}-${_two(local.day)} $time';
}
