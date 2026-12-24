import 'package:meta/meta.dart';

import '../model/codec.dart';
import 'impact_summary.dart';
import 'plain_text.dart';
import 'template_engine.dart';

/// A message filled from a template: a subject line and a body.
@immutable
final class RenderedMessage {
  /// Creates a message.
  const RenderedMessage({required this.subject, required this.body});

  /// The subject, for email; empty when the template has none.
  final String subject;

  /// The message text.
  final String body;

  /// Subject and body together, for pasting where there is no subject
  /// field.
  String get text => subject.isEmpty ? body : '$subject\n\n$body';
}

/// One problem in a [MessageTemplate], tied to the field it is in.
@immutable
final class MessageTemplateIssue {
  /// Creates an issue.
  const MessageTemplateIssue(this.field, this.issue);

  /// `name`, `subject` or `body`.
  final String field;

  /// The problem.
  final TemplateIssue issue;

  @override
  bool operator ==(Object other) =>
      other is MessageTemplateIssue &&
      other.field == field &&
      other.issue == issue;

  @override
  int get hashCode => Object.hash(field, issue);

  @override
  String toString() => '$field, $issue';
}

/// An editable message draft for the commander to send, such as a campus
/// status update.
///
/// [subject] and [body] use the [TextTemplate] syntax and may only use the
/// placeholders in [ImpactSummary.schema], which has no person fields.
@immutable
final class MessageTemplate {
  /// Creates a template.
  const MessageTemplate({
    required this.id,
    required this.name,
    this.subject = '',
    required this.body,
  });

  /// Decodes a template written by [toJson].
  factory MessageTemplate.fromJson(Object? json) {
    final map = asJsonMap(json, 'messageTemplate');
    return MessageTemplate(
      id: readString(map, 'id'),
      name: readString(map, 'name'),
      subject: readOptString(map, 'subject') ?? '',
      body: readString(map, 'body'),
    );
  }

  /// Stable identifier.
  final String id;

  /// Name shown in the template picker.
  final String name;

  /// Subject line template; may be empty.
  final String subject;

  /// Body template.
  final String body;

  /// Problems in [subject] and [body]: unknown placeholders, unbalanced
  /// sections and malformed tags. Empty when the template is good to use.
  List<MessageTemplateIssue> validate() => [
    if (name.trim().isEmpty)
      const MessageTemplateIssue('name', TemplateIssue(1, 'Name is empty.')),
    for (final issue in TextTemplate.parse(
      subject,
    ).validate(ImpactSummary.schema))
      MessageTemplateIssue('subject', issue),
    if (subject.contains(_lineBreak))
      const MessageTemplateIssue(
        'subject',
        TemplateIssue(1, 'The subject must be one line.'),
      ),
    for (final issue in TextTemplate.parse(body).validate(ImpactSummary.schema))
      MessageTemplateIssue('body', issue),
  ];

  /// Fills the template from [summary]. Placeholders outside the schema
  /// render as nothing, so a template with issues still renders.
  RenderedMessage render(
    ImpactSummary summary, {
    TimeFormatter? formatTime,
    TimeFormatter? formatDate,
  }) {
    final context = summary.toTemplateContext(
      formatTime: formatTime,
      formatDate: formatDate,
    );
    return RenderedMessage(
      subject: PlainText.clean(
        TextTemplate.parse(subject).render(context),
        singleLine: true,
      ),
      body: _tidy(TextTemplate.parse(body).render(context)),
    );
  }

  static final RegExp _lineBreak = RegExp('[\r\n\u0085\u2028\u2029]');
  static final RegExp _blankRuns = RegExp(r'\n{3,}');
  static final RegExp _trailingSpace = RegExp(r'[ \t]+\n');

  // Collapses runs of blank lines left by empty sections and trims the ends.
  static String _tidy(String text) => text
      .replaceAll(_trailingSpace, '\n')
      .replaceAll(_blankRuns, '\n\n')
      .trim();

  /// Returns a copy with the given fields replaced.
  MessageTemplate copyWith({String? name, String? subject, String? body}) =>
      MessageTemplate(
        id: id,
        name: name ?? this.name,
        subject: subject ?? this.subject,
        body: body ?? this.body,
      );

  /// Encodes this template as JSON.
  JsonMap toJson() => {
    'id': id,
    'name': name,
    'subject': subject,
    'body': body,
  };

  @override
  bool operator ==(Object other) =>
      other is MessageTemplate &&
      other.id == id &&
      other.name == name &&
      other.subject == subject &&
      other.body == body;

  @override
  int get hashCode => Object.hash(id, name, subject, body);

  @override
  String toString() => 'MessageTemplate($id)';

  /// A factual campus-wide status update.
  static const MessageTemplate campusStatus = MessageTemplate(
    id: 'campus-status',
    name: 'Campus status update',
    subject: 'AV status update, {{asOf}}',
    body: '''
AV status update as of {{asOf}}

{{#hasBuildings}}
Devices offline: {{deviceOfflineCount}} in {{buildingsText}}
Rooms affected: {{roomCount}}
{{/hasBuildings}}
{{^hasBuildings}}
No AV devices are reported offline.
{{/hasBuildings}}
{{#hasRestored}}
Rooms restored: {{restoredRoomCount}}
{{/hasRestored}}

{{#buildings}}
- {{line}}
{{/buildings}}

Technicians responding: {{technicianCount}}
We will send another update when the status changes.
''',
  );

  /// A notice for instructors teaching in affected rooms.
  static const MessageTemplate facultyNotice = MessageTemplate(
    id: 'faculty-notice',
    name: 'Faculty notice',
    subject: 'Classroom AV update, {{asOf}}',
    body: '''
As of {{asOf}}, classroom AV equipment is offline in the rooms below.

{{#buildings}}
{{#roomCount}}
- {{name}}: {{roomList}}
{{/roomCount}}
{{/buildings}}

Technicians are visiting these rooms, starting with rooms where a class is in session or about to start.
{{#hasRestored}}

Working again:
{{#restoredRooms}}
- {{building}} {{room}}
{{/restoredRooms}}
{{/hasRestored}}

We will send an update when service is restored.
''',
  );

  /// A short summary for leadership.
  static const MessageTemplate leadershipUpdate = MessageTemplate(
    id: 'leadership-update',
    name: 'Leadership update',
    subject: 'AV incident summary, {{asOf}}',
    body: '''
Incident status: {{incidentState}}, opened {{openedDate}} at {{openedAt}} ({{elapsed}} ago)

- Buildings affected: {{buildingCount}}
- Devices offline: {{deviceOfflineCount}} of {{deviceTotalCount}} monitored
- Rooms affected: {{roomCount}} ({{urgentRoomCount}} at P1 or P2)
- Rooms restored: {{restoredRoomCount}}
- Technicians responding: {{technicianCount}}
{{#hasBuildings}}

Most affected buildings:
{{#topBuildings}}
- {{line}}
{{/topBuildings}}
{{/hasBuildings}}
''',
  );

  /// The templates a new install starts with.
  static const List<MessageTemplate> defaults = [
    campusStatus,
    facultyNotice,
    leadershipUpdate,
  ];
}
