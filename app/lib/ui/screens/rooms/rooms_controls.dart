import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import 'review_actions.dart';

/// The sentence shown when one of the commander's actions fails: the
/// action's own message when it wrote one for people, else a generic
/// sentence. Never an exception's raw text, which could hold a secret.
String actionErrorText(Object error) {
  final reason = switch (error) {
    ReviewActionException(:final message) => message,
    SourceException(:final message) => Redaction.redactText(message),
    _ => 'The change did not complete.',
  };
  return 'That did not work. $reason';
}

/// Moves focus to [fallback] after this frame when the control that had
/// focus is gone or disabled, so keyboard users keep their place
/// (WCAG 2.4.3). A disabled or removed control hands focus to its scope,
/// which would send the next Tab back to the top of the window.
void keepFocusAfterChange(State state, FocusNode? fallback) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!state.mounted || fallback == null || fallback.context == null) return;
    if (focusWasLost()) fallback.requestFocus();
  });
}

/// Whether no control has focus: nothing, a detached node or only a focus
/// scope.
bool focusWasLost() {
  final focus = FocusManager.instance.primaryFocus;
  return focus == null || focus.context == null || focus is FocusScopeNode;
}

/// A labelled drop-down for a filter bar. The label is always visible and
/// is the control's accessible name.
class FilterDropdown<T> extends StatelessWidget {
  /// Creates the drop-down.
  const FilterDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.width = 220,
  });

  /// The visible label.
  final String label;

  /// The selected value.
  final T value;

  /// The values and their words.
  final List<(T, String)> options;

  /// Called with the new value.
  final ValueChanged<T> onChanged;

  /// The width at 100% text; it grows with the text size but never past
  /// the space available.
  final double width;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final max = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : double.infinity;
        return SizedBox(
          width: (width * scale).clamp(0, max).toDouble(),
          child: DropdownButtonFormField<T>(
            initialValue: value,
            isExpanded: true,
            decoration: InputDecoration(labelText: label),
            items: [
              for (final (v, text) in options)
                DropdownMenuItem<T>(
                  value: v,
                  child: Text(text, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        );
      },
    );
  }
}

/// A search box with a visible label, for a filter bar.
class SearchField extends StatelessWidget {
  /// Creates the field.
  const SearchField({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.hint,
    this.width = 320,
    this.focusNode,
  });

  /// The visible label.
  final String label;

  /// Optional hint, such as "Room, name or alias".
  final String? hint;

  /// The text.
  final TextEditingController controller;

  /// Called on every change.
  final ValueChanged<String> onChanged;

  /// The width at 100% text.
  final double width;

  /// Lets the screen move focus here, for example after "Clear filters".
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final max = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : double.infinity;
        return SizedBox(
          width: (width * scale).clamp(0, max).toDouble(),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            onChanged: onChanged,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              prefixIcon: const Icon(Icons.search),
            ),
          ),
        );
      },
    );
  }
}

/// A checkbox with its label as one tap target and one accessible name.
class LabeledCheckbox extends StatelessWidget {
  /// Creates the checkbox.
  const LabeledCheckbox({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.focusNode,
  });

  /// The visible label.
  final String label;

  /// Lets the screen move focus here.
  final FocusNode? focusNode;

  /// Whether it is ticked.
  final bool value;

  /// Called with the new value, or null to disable.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return MergeSemantics(
      child: InkWell(
        canRequestFocus: false,
        onTap: change == null ? null : () => change(!value),
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                focusNode: focusNode,
                value: value,
                onChanged: change == null ? null : (v) => change(v ?? false),
              ),
              Flexible(child: Text(label)),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// A line of text that reports the result of the commander's last action,
/// such as "Linked 4 items." It stays until the next action (no timeout,
/// WCAG 2.2.1).
class ResultText extends StatelessWidget {
  /// Creates the text.
  const ResultText(
    this.text, {
    super.key,
    this.isError = false,
    this.focusNode,
  });

  /// The message.
  final String text;

  /// Whether it reports a failure.
  final bool isError;

  /// Lets the screen move focus here when the control that was used is
  /// gone. Tab skips the text itself.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final node = focusNode;
    final child = _content(cs);
    return node == null
        ? child
        : Focus(focusNode: node, skipTraversal: true, child: child);
  }

  Widget _content(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              isError ? Icons.error_outline : Icons.info_outline,
              size: 20,
              color: isError ? cs.error : cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: isError ? cs.error : cs.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}
