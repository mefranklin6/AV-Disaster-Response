import 'dart:collection';

import 'package:adr_core/adr_core.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';

/// Reads a whole number, or `null` when [text] is not one.
int? parseWhole(String text) => int.tryParse(text.trim());

/// Reads a decimal number, or `null` when [text] is not a finite number.
double? parseDecimal(String text) {
  final value = double.tryParse(text.trim());
  return value != null && value.isFinite ? value : null;
}

/// Shows [value] without a trailing ".0".
String formatNumber(num value) {
  if (value is int) return '$value';
  final d = value.toDouble();
  if (d.isFinite && d == d.roundToDouble() && d.abs() < 1e15) {
    return '${d.toInt()}';
  }
  return '$d';
}

/// The message for a field that does not hold a whole number.
const String notWholeNumber = 'Enter a whole number.';

/// The message for a field that does not hold a number.
const String notNumber = 'Enter a number, such as 1.5.';

/// The text controllers and focus nodes of one settings form, by field key.
///
/// Keys follow the validation paths under `settings`, such as
/// `detection.minNewOffline`, so validation messages land on their field.
class DraftFields {
  /// Creates an empty set; [onChanged] runs after the user edits a field.
  DraftFields({this.onChanged});

  /// Called when any field's text changes, except while [set] loads values.
  VoidCallback? onChanged;

  final LinkedHashMap<String, TextEditingController> _controllers =
      LinkedHashMap();
  final Map<String, FocusNode> _focus = {};
  bool _loading = false;

  /// The controller for [key], created on first use.
  TextEditingController controller(String key) =>
      _controllers.putIfAbsent(key, () {
        final c = TextEditingController();
        c.addListener(() {
          if (!_loading) onChanged?.call();
        });
        return c;
      });

  /// The focus node for [key], created on first use.
  FocusNode focusNode(String key) =>
      _focus.putIfAbsent(key, () => FocusNode(debugLabel: key));

  /// The text of [key], or an empty string.
  String text(String key) => _controllers[key]?.text ?? '';

  /// Sets [key] to [value] without counting as an edit.
  void set(String key, String value) {
    _loading = true;
    try {
      final c = controller(key);
      if (c.text != value) c.text = value;
    } finally {
      _loading = false;
    }
  }

  /// The keys in the order their fields were created.
  Iterable<String> get keys => _controllers.keys;

  /// Whether a focus node was made for [key], such as for a drop-down
  /// that has no text controller.
  bool hasFocusNode(String key) => _focus.containsKey(key);

  /// Forgets [key] and releases its controller after this frame.
  void remove(String key) {
    final c = _controllers.remove(key);
    final f = _focus.remove(key);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      c?.dispose();
      f?.dispose();
    });
  }

  /// Releases every controller and focus node.
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _controllers.clear();
    _focus.clear();
  }
}

/// A draft read from a form: the value, or the fields that do not parse.
@immutable
class DraftResult<T> {
  /// Creates a result. [partial] is the value read with stand-ins for the
  /// fields that do not parse; it defaults to [value].
  const DraftResult(this.value, [this.errors = const {}, T? partial])
    : _partial = partial;

  /// The value, or `null` when a field does not parse.
  final T? value;

  final T? _partial;

  /// The value with stand-ins for fields that do not parse, so the other
  /// fields can still be checked.
  T? get partial => value ?? _partial;

  /// Messages by field key for fields that do not parse.
  final Map<String, String> errors;
}

/// Reads numeric fields of a form and collects messages for the ones that
/// do not parse.
class FieldReader {
  /// Creates a reader over [fields].
  FieldReader(this.fields);

  /// The form's fields.
  final DraftFields fields;

  /// Messages by field key.
  final Map<String, String> errors = {};

  /// The whole number in [key], or [fallback] (with an error recorded).
  int whole(String key, {int fallback = 0}) {
    final v = parseWhole(fields.text(key));
    if (v == null) {
      errors[key] = notWholeNumber;
      return fallback;
    }
    return v;
  }

  /// The number in [key], or [fallback] (with an error recorded).
  double decimal(String key, {double fallback = 0}) {
    final v = parseDecimal(fields.text(key));
    if (v == null) {
      errors[key] = notNumber;
      return fallback;
    }
    return v;
  }

  /// Wraps [value] in a result, without a value when any field failed.
  DraftResult<T> result<T>(T value) =>
      DraftResult(errors.isEmpty ? value : null, Map.of(errors), value);
}

/// A labelled text field for settings: the label sits above the field and
/// wraps at large text sizes; the same text is the field's accessible name.
/// The error, when present, is shown under the field and read with it.
class SettingsTextField extends StatelessWidget {
  /// Creates a field.
  const SettingsTextField({
    super.key,
    required this.label,
    required this.controller,
    this.focusNode,
    this.semanticLabel,
    this.helper,
    this.error,
    this.suffix,
    this.width = 280,
    this.numeric = true,
    this.onSubmitted,
    this.maxLines = 1,
    this.monospace = false,
    this.autofocus = false,
  });

  /// The visible label.
  final String label;

  /// The spoken name when it must say more than [label], such as which row
  /// the field is in. It should start with [label]'s words.
  final String? semanticLabel;

  /// The field's text.
  final TextEditingController controller;

  /// The field's focus node.
  final FocusNode? focusNode;

  /// A short hint under the field.
  final String? helper;

  /// The validation message, or `null`.
  final String? error;

  /// A unit shown after the text, such as "minutes".
  final String? suffix;

  /// The widest the field grows.
  final double width;

  /// Whether the field takes a number.
  final bool numeric;

  /// Called when Enter is pressed.
  final ValueChanged<String>? onSubmitted;

  /// Lines of text; more than one makes a multi-line field.
  final int maxLines;

  /// Whether to use a fixed-width font, for regular expressions.
  final bool monospace;

  /// Whether the field takes focus when it first appears.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Text(label, style: theme.textTheme.titleSmall),
          ),
          const SizedBox(height: 4),
          Semantics(
            label: semanticLabel ?? label,
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              keyboardType: numeric
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : (maxLines > 1 ? TextInputType.multiline : null),
              maxLines: maxLines,
              minLines: 1,
              onSubmitted: onSubmitted,
              style: monospace ? const TextStyle(fontFamily: 'Consolas') : null,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                isDense: false,
                helperText: helper,
                helperMaxLines: 6,
                errorText: error,
                errorMaxLines: 6,
                suffixText: suffix,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A labelled drop-down for settings, the label above the control.
class SettingsDropdown<T> extends StatelessWidget {
  /// Creates a drop-down.
  const SettingsDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.semanticLabel,
    this.error,
    this.width = 280,
    this.hint = 'Choose',
    this.focusNode,
  });

  /// The drop-down's focus node.
  final FocusNode? focusNode;

  /// The visible label.
  final String label;

  /// The spoken name when it must say more than [label].
  final String? semanticLabel;

  /// The selected value, or `null`.
  final T? value;

  /// The choices: value and visible text.
  final List<(T, String)> items;

  /// Called with the new value.
  final ValueChanged<T?>? onChanged;

  /// The validation message, or `null`.
  final String? error;

  /// The widest the control grows.
  final double width;

  /// Shown when nothing is chosen.
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Text(label, style: theme.textTheme.titleSmall),
          ),
          const SizedBox(height: 4),
          Semantics(
            label: semanticLabel ?? label,
            child: InputDecorator(
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                errorText: error,
                errorMaxLines: 6,
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<T>(
                  focusNode: focusNode,
                  value: value,
                  isExpanded: true,
                  hint: Text(hint),
                  itemHeight: null,
                  items: [
                    for (final (v, text) in items)
                      DropdownMenuItem<T>(value: v, child: Text(text)),
                  ],
                  onChanged: onChanged,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A wrapping row of fields with even spacing.
class FieldWrap extends StatelessWidget {
  /// Creates the row.
  const FieldWrap({super.key, required this.children});

  /// The fields.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 16, runSpacing: 16, children: children);
}

/// Plain body text in the muted colour, for explanations under a heading.
class SettingsNote extends StatelessWidget {
  /// Creates the note.
  const SettingsNote(this.text, {super.key});

  /// The text.
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// An inline message shown near the control it is about.
///
/// It is not a live region: the result of an action is spoken once with
/// [Announcer.announceNow] by whoever shows the message, so screen readers
/// do not hear it twice, and messages that follow typing are not spoken at
/// every key press (WCAG 4.1.3).
class SettingsMessage extends StatelessWidget {
  /// Creates the message.
  const SettingsMessage(this.text, {super.key, this.isError = false});

  /// The text.
  final String text;

  /// Whether it reports a problem.
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = isError ? cs.error : cs.onSurface;
    return Semantics(
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              isError ? Icons.error_outline : Icons.check_circle_outline,
              color: color,
              size: 20,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isError ? 'Problem: $text' : text,
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// The "Unsaved changes" chip.
const StatusSpec unsavedSpec = StatusSpec(
  'Unsaved changes',
  Icons.edit_note,
  Tone.attention,
);

/// A settings section that edits part of the configuration with a draft,
/// Save and Reset to defaults.
abstract class SettingsFormSection extends StatefulWidget {
  /// Creates the section showing [config].
  const SettingsFormSection({super.key, required this.config});

  /// The configuration in use.
  final AppConfig config;
}

/// The state behind a [SettingsFormSection].
///
/// Subclasses describe the value [T] they edit; this class keeps the draft,
/// checks it with the settings' own `validate()` as the user types, saves
/// it through [AppConfigState.edit], and puts every message next to the
/// field it is about.
abstract class SettingsFormState<W extends SettingsFormSection, T>
    extends State<W> {
  /// The form's text fields.
  late final DraftFields fields = DraftFields(onChanged: changed);

  /// The saved value the draft started from.
  late T loaded;

  bool _saving = false;
  String? _message;
  bool _messageIsError = false;
  List<ValidationIssue> _saveIssues = const [];

  /// The section title, a level 2 heading.
  String get title;

  /// The saved value in [config].
  T savedFrom(AppConfig config);

  /// The default value.
  T get defaults;

  /// Shows [value] in the form. Called inside `setState` when needed.
  void load(T value);

  /// Reads the form.
  DraftResult<T> read();

  /// Problems with [value], with paths under `settings`.
  List<ValidationIssue> check(T value);

  /// [config] with [value] in place.
  AppConfig apply(AppConfig config, T value);

  /// The field key an issue path (under `settings`) belongs to, or `null`
  /// when no field shows it. By default the path itself, when a field has
  /// that key.
  String? fieldFor(String path) => fields.keys.contains(path) ? path : null;

  /// The fields and other controls, given the messages by field key.
  List<Widget> buildFields(BuildContext context, Map<String, String> errors);

  /// Extra problems that are not field-level, such as duplicate rows.
  List<String> extraProblems() => const [];

  /// Whether [a] and [b] mean the same settings.
  bool same(T a, T b) => a == b;

  /// Makes the field [key] visible before it takes focus, such as by
  /// opening the editor it sits in. Called inside `setState`.
  void reveal(String key) {}

  @override
  void initState() {
    super.initState();
    loaded = savedFrom(widget.config);
    load(loaded);
  }

  @override
  void didUpdateWidget(covariant W oldWidget) {
    super.didUpdateWidget(oldWidget);
    final saved = savedFrom(widget.config);
    if (same(saved, loaded)) return;
    final wasDirty = isDirty;
    loaded = saved;
    if (!wasDirty) load(saved);
  }

  @override
  void dispose() {
    fields.dispose();
    super.dispose();
  }

  /// Rebuilds after an edit and clears messages from the last save.
  void changed() {
    if (!mounted) return;
    setState(() {
      _saveIssues = const [];
      _message = null;
    });
  }

  /// Whether the draft differs from the saved value.
  bool get isDirty {
    final value = read().value;
    return value == null || !same(value, loaded);
  }

  /// Every message by field key, and the ones no field shows.
  (Map<String, String>, List<String>) _errors(DraftResult<T> draft) {
    final byField = <String, String>{...draft.errors};
    final general = <String>[...extraProblems()];
    final value = draft.partial;
    final issues = [if (value != null) ...check(value), ..._saveIssues];
    for (final issue in issues) {
      final key = fieldFor(issue.path);
      if (key != null) {
        byField.putIfAbsent(key, () => issue.message);
      } else {
        general.add(issue.message);
      }
    }
    return (byField, general);
  }

  /// Fills the form with the defaults; the user saves to keep them.
  void resetToDefaults() {
    setState(() {
      load(defaults);
      _saveIssues = const [];
      _message =
          'Defaults filled in. Select Save to keep them, or change them '
          'first.';
      _messageIsError = false;
    });
  }

  /// Saves the draft when it has no problems.
  Future<void> save() async {
    final draft = read();
    final (byField, general) = _errors(draft);
    final value = draft.value;
    if (value == null || byField.isNotEmpty || general.isNotEmpty) {
      _notSaved(byField.length + general.length);
      _focusFirst(byField);
      return;
    }
    final state = context.read<AppConfigState?>();
    if (state == null) return;
    setState(() => _saving = true);
    List<ValidationIssue> issues;
    try {
      issues = await state.edit((c) => apply(c, value));
    } on Object {
      issues = const [
        ValidationIssue('', 'The settings could not be saved. Try again.'),
      ];
    }
    if (!mounted) return;
    final mine = [
      for (final i in issues)
        if (i.path.startsWith('settings.'))
          ValidationIssue(i.path.substring('settings.'.length), i.message)
        else
          i,
    ];
    if (mine.isNotEmpty) {
      setState(() {
        _saving = false;
        _saveIssues = mine;
      });
      _notSaved(mine.length);
      _focusFirst(_errors(read()).$1);
      return;
    }
    setState(() {
      _saving = false;
      loaded = value;
      _saveIssues = const [];
      _message = 'Saved.';
      _messageIsError = false;
    });
    Announcer.announceNow(context, '$title saved.');
  }

  /// Shows and speaks that the draft was not saved.
  void _notSaved(int problems) {
    setState(() {
      _message = 'Not saved. Fix the problems marked above.';
      _messageIsError = true;
    });
    Announcer.announceNow(
      context,
      '$title not saved. '
      '${problems == 1 ? '1 problem' : '$problems problems'} to fix.',
    );
  }

  /// Moves focus to the first field with a message: a text field in page
  /// order, else a drop-down.
  void _focusFirst(Map<String, String> byField) {
    final first =
        fields.keys.firstWhereOrNull(byField.containsKey) ??
        byField.keys.firstWhereOrNull(fields.hasFocusNode);
    if (first != null) _focusField(first);
  }

  /// Opens what holds the field [key] and moves focus to it.
  void _focusField(String key) {
    setState(() => reveal(key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final node = fields.focusNode(key);
      if (node.context != null) node.requestFocus();
    });
  }

  /// Content after the Save and Reset buttons, such as related actions
  /// that are not part of the draft.
  List<Widget> buildAfter(BuildContext context) => const [];

  @override
  Widget build(BuildContext context) {
    final draft = read();
    final (byField, general) = _errors(draft);
    final value = draft.value;
    final dirty = value == null || !same(value, loaded);
    return SectionCard(
      title: title,
      trailing: dirty ? StatusChip.spec(unsavedSpec) : null,
      children: [
        ...buildFields(context, byField),
        const SizedBox(height: 16),
        if (general.isNotEmpty) ...[
          for (final g in general) ...[
            SettingsMessage(g, isError: true),
            const SizedBox(height: 4),
          ],
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _saving ? null : save,
              icon: const Icon(Icons.save_outlined),
              label: Text('Save', semanticsLabel: 'Save $title'),
            ),
            OutlinedButton.icon(
              onPressed: _saving ? null : resetToDefaults,
              icon: const Icon(Icons.restart_alt),
              label: Text(
                'Reset to defaults',
                semanticsLabel: 'Reset to defaults, $title',
              ),
            ),
          ],
        ),
        if (_message case final message?) ...[
          const SizedBox(height: 8),
          SettingsMessage(message, isError: _messageIsError),
        ],
        ...buildAfter(context),
      ],
    );
  }
}
