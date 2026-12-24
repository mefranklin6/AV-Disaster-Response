import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Formats clock times in local time, following the system's 12 or 24 hour
/// setting.
@immutable
class TimeText {
  /// Creates a formatter. [use24Hour] picks "14:05" over "2:05 PM".
  const TimeText({required this.use24Hour});

  /// A formatter that follows the system setting for [context].
  factory TimeText.of(BuildContext context) =>
      TimeText(use24Hour: MediaQuery.alwaysUse24HourFormatOf(context));

  /// Whether times use the 24 hour clock.
  final bool use24Hour;

  /// Hours and minutes, such as "10:05" or "10:05 AM".
  String clock(DateTime time) =>
      DateFormat(use24Hour ? 'HH:mm' : 'h:mm a').format(time.toLocal());

  /// Hours, minutes and seconds, such as "10:05:31" or "10:05:31 AM".
  String clockSeconds(DateTime time) =>
      DateFormat(use24Hour ? 'HH:mm:ss' : 'h:mm:ss a').format(time.toLocal());
}

/// "1 room" or "23 rooms".
String plural(int count, String noun, [String? pluralNoun]) =>
    '$count ${count == 1 ? noun : (pluralNoun ?? '${noun}s')}';
