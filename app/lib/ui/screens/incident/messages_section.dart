import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/incident_command_state.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/copy_button.dart';
import '../../widgets/heading.dart';
import '../../widgets/time_text.dart';
import 'incident_widgets.dart';

const String _newCustomId = '__new_custom__';

Future<void> _systemClipboard(String text) =>
    Clipboard.setData(ClipboardData(text: text));

/// Message drafts: a template picker, the editable template with its
/// problems listed, a live preview filled from the incident's impact, and
/// "Copy message". Template edits are saved through the incident state.
class MessagesSection extends StatefulWidget {
  /// Creates the section. [writer] replaces the system clipboard in tests.
  const MessagesSection({super.key, this.writer});

  /// Writes copied text; the system clipboard by default.
  final ClipboardWriter? writer;

  @override
  State<MessagesSection> createState() => _MessagesSectionState();
}

class _MessagesSectionState extends State<MessagesSection> with SectionActions {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _subject = TextEditingController();
  final TextEditingController _body = TextEditingController();
  List<MessageTemplate>? _templates;
  MessageTemplate? _base;
  bool _isNew = false;

  /// The template picker. It has no changing key (a new field would drop
  /// keyboard focus after a choice); it follows [_base] through its
  /// initial value, and is reset when the commander cancels a switch.
  final GlobalKey<FormFieldState<String>> _picker = GlobalKey();
  String? _loadError;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _subject, _body]) {
      c.addListener(_changed);
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final list = await context.read<IncidentCommandState>().templates();
      if (!mounted) return;
      setState(() {
        _templates = list;
        _loadError = null;
      });
      if (list.isNotEmpty) _select(list.first);
    } on Object {
      if (mounted) {
        setState(() => _loadError = 'The message templates could not be read.');
      }
    }
  }

  void _select(MessageTemplate t, {bool isNew = false}) {
    setState(() {
      _base = t;
      _isNew = isNew;
      actionError = null;
    });
    _name.text = t.name;
    _subject.text = t.subject;
    _body.text = t.body;
  }

  MessageTemplate? get _edited {
    final base = _base;
    if (base == null) return null;
    return base.copyWith(
      name: _name.text,
      subject: _subject.text,
      body: _body.text,
    );
  }

  bool get _dirty {
    final e = _edited;
    return _isNew || (e != null && e != _base);
  }

  Future<void> _pick(String? id) async {
    if (id == null || id == _base?.id) return;
    if (_dirty) {
      final ok = await showConfirmDialog(
        context,
        title: 'Discard changes?',
        message: 'Your changes to "${_base?.name}" are not saved.',
        confirmLabel: 'Discard changes',
      );
      if (!ok || !mounted) {
        // Show the template being edited again.
        if (mounted) _picker.currentState?.reset();
        return;
      }
    }
    if (id == _newCustomId) {
      _select(
        MessageTemplate(
          id: 'custom-${DateTime.now().millisecondsSinceEpoch}',
          name: 'Custom message',
          subject: 'AV update, {{asOf}}',
          body:
              'As of {{asOf}}, {{deviceOfflineCount}} AV devices are offline '
              'in {{buildingsText}}. Rooms affected: {{roomCount}}.',
        ),
        isNew: true,
      );
      return;
    }
    final t = _templates?.where((t) => t.id == id).firstOrNull;
    if (t != null) _select(t);
  }

  Future<void> _save(IncidentCommandState state) async {
    final edited = _edited;
    final list = _templates;
    if (edited == null || list == null || edited.validate().isNotEmpty) return;
    final next = [
      for (final t in list) t.id == edited.id ? edited : t,
      if (!list.any((t) => t.id == edited.id)) edited,
    ];
    if (await act(() => state.saveTemplates(next)) && mounted) {
      setState(() {
        _templates = next;
        _base = edited;
        _isNew = false;
      });
    }
  }

  Future<void> _delete(IncidentCommandState state) async {
    final base = _base;
    final list = _templates;
    if (base == null || list == null) return;
    final ok = await showConfirmDialog(
      context,
      title: 'Delete "${base.name}"?',
      message:
          'The template is removed. Messages already copied stay as '
          'they are.',
      confirmLabel: 'Delete template',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final next = [
      for (final t in list)
        if (t.id != base.id) t,
    ];
    if (await act(() => state.saveTemplates(next)) && mounted) {
      setState(() => _templates = next);
      if (next.isNotEmpty) _select(next.first);
    }
  }

  static MessageTemplate? _defaultFor(String id) =>
      MessageTemplate.defaults.where((t) => t.id == id).firstOrNull;

  static String _issueText(MessageTemplateIssue i) =>
      'Line ${i.issue.line}: ${i.issue.message}';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final list = _templates;
    if (_loadError case final error?) {
      return IncidentCard(title: 'Messages', children: [InlineError(error)]);
    }
    final base = _base;
    final edited = _edited;
    if (list == null || base == null || edited == null) {
      return const IncidentCard(
        title: 'Messages',
        children: [Text('Loading the message templates.')],
      );
    }
    final issues = edited.validate();
    String? fieldErrors(String field) {
      final mine = [
        for (final i in issues)
          if (i.field == field) _issueText(i),
      ];
      return mine.isEmpty ? null : mine.join('\n');
    }

    final time = TimeText.of(context);
    RenderedMessage? preview;
    if (issues.isEmpty && state.hasOpenIncident) {
      try {
        preview = edited.render(state.impact(), formatTime: time.clock);
      } on Object {
        preview = null;
      }
    }
    final defaultVersion = _defaultFor(base.id);
    final isDefault = defaultVersion != null;
    final writer = widget.writer ?? _systemClipboard;
    final items = [
      for (final t in list) DropdownMenuItem(value: t.id, child: Text(t.name)),
      if (_isNew) DropdownMenuItem(value: base.id, child: Text(base.name)),
      const DropdownMenuItem(
        value: _newCustomId,
        child: Text('New custom message'),
      ),
    ];

    return IncidentCard(
      title: 'Messages',
      children: [
        const Text(
          'Pick a template, check the preview, then copy the message into '
          'Teams or email. Placeholders in double braces are filled from '
          'the incident. Templates cannot hold people\'s names.',
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            width: fieldWidth(context, constraints.maxWidth, 360),
            child: DropdownButtonFormField<String>(
              key: _picker,
              initialValue: base.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Template'),
              items: items,
              onChanged: _pick,
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          decoration: InputDecoration(
            labelText: 'Template name',
            errorText: fieldErrors('name'),
            errorMaxLines: 6,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _subject,
          decoration: InputDecoration(
            labelText: 'Subject',
            errorText: fieldErrors('subject'),
            errorMaxLines: 6,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _body,
          minLines: 6,
          maxLines: 14,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            labelText: 'Message text',
            alignLabelWithHint: true,
            errorText: fieldErrors('body'),
            errorMaxLines: 8,
          ),
        ),
        if (issues.isNotEmpty) ...[
          const SizedBox(height: 8),
          InlineError(
            'Fix ${issues.length == 1 ? 'this' : 'these'} before saving or '
            'copying:\n${[for (final i in issues) '${_fieldName(i.field)}, ${_issueText(i)}'].join('\n')}',
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            if (_dirty && issues.isEmpty)
              FilledButton.tonalIcon(
                onPressed: () => _save(state),
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save template'),
              ),
            if (_dirty)
              OutlinedButton(
                onPressed: () {
                  if (_isNew) {
                    _select(list.first);
                  } else {
                    _select(base);
                  }
                },
                child: const Text('Discard changes'),
              ),
            if (isDefault && edited != defaultVersion)
              OutlinedButton(
                onPressed: () {
                  _name.text = defaultVersion.name;
                  _subject.text = defaultVersion.subject;
                  _body.text = defaultVersion.body;
                },
                child: const Text('Restore default text'),
              ),
            if (!isDefault && !_isNew)
              OutlinedButton(
                onPressed: () => _delete(state),
                child: const Text('Delete template'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        const Heading('Preview', level: 3),
        const SizedBox(height: 8),
        OutlinedBox(
          child: preview == null
              ? Text(
                  issues.isEmpty
                      ? 'The preview is not available.'
                      : 'The preview shows once the template is fixed.',
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (preview.subject.isNotEmpty) ...[
                      Text(
                        'Subject: ${preview.subject}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(preview.body),
                  ],
                ),
        ),
        if (preview != null) ...[
          const SizedBox(height: 12),
          CopyToClipboardButton(
            text: preview.text,
            label: 'Copy message',
            writer: (text) async {
              await writer(text);
              try {
                await state.noteMessageCopied(edited);
              } on Object {
                // The message is on the clipboard; only the timeline entry
                // is missing.
              }
            },
          ),
        ],
        if (actionError case final error?) InlineError(error),
      ],
    );
  }

  static String _fieldName(String field) => switch (field) {
    'name' => 'Template name',
    'subject' => 'Subject',
    'body' => 'Message text',
    _ => field,
  };
}
