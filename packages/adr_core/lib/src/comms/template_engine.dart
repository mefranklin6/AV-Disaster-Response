import 'package:meta/meta.dart';

import 'plain_text.dart';

/// What a placeholder name refers to in a [TemplateSchema].
@immutable
sealed class TemplateField {
  const TemplateField(this.description);

  /// A value printed with `{{name}}`.
  const factory TemplateField.text(String description) = TemplateTextField;

  /// A yes/no value for `{{#name}}...{{/name}}` and `{{^name}}...{{/name}}`.
  const factory TemplateField.flag(String description) = TemplateFlagField;

  /// A list repeated with `{{#name}}...{{/name}}`; inside, the item's
  /// [fields] are in scope.
  const factory TemplateField.list(
    String description,
    Map<String, TemplateField> fields,
  ) = TemplateListField;

  /// What the field holds, for the placeholder picker.
  final String description;
}

/// A value printed with `{{name}}`. A number also works as a section: it
/// renders when not zero.
final class TemplateTextField extends TemplateField {
  /// Creates a text field.
  const TemplateTextField(super.description);
}

/// A yes/no value for sections.
final class TemplateFlagField extends TemplateField {
  /// Creates a flag field.
  const TemplateFlagField(super.description);
}

/// A list of items, each with [fields].
final class TemplateListField extends TemplateField {
  /// Creates a list field.
  const TemplateListField(super.description, this.fields);

  /// The fields of each item.
  final Map<String, TemplateField> fields;
}

/// The placeholders a template may use: the allow-list that [TextTemplate]
/// validates against.
typedef TemplateSchema = Map<String, TemplateField>;

/// One problem in a template, safe to show to the user.
@immutable
final class TemplateIssue {
  /// Creates an issue on [line] (1-based).
  const TemplateIssue(this.line, this.message);

  /// The line the problem is on.
  final int line;

  /// What is wrong.
  final String message;

  @override
  bool operator ==(Object other) =>
      other is TemplateIssue && other.line == line && other.message == message;

  @override
  int get hashCode => Object.hash(line, message);

  @override
  String toString() => 'Line $line: $message';
}

sealed class _Node {
  const _Node(this.line);

  final int line;
}

final class _Text extends _Node {
  const _Text(super.line, this.text);

  final String text;
}

final class _Var extends _Node {
  const _Var(super.line, this.name);

  final String name;
}

final class _Section extends _Node {
  _Section(super.line, this.name, {required this.inverted});

  final String name;
  final bool inverted;
  final List<_Node> children = [];
}

enum _TagKind { variable, section, inverted, close, comment }

final class _Token {
  _Token.text(this.text, this.line) : kind = null, name = '';

  _Token.tag(this.kind, this.name, this.line, this.text);

  /// `null` for plain text.
  final _TagKind? kind;
  final String name;
  final int line;
  String text;

  bool get isStandaloneKind =>
      kind == _TagKind.section ||
      kind == _TagKind.inverted ||
      kind == _TagKind.close ||
      kind == _TagKind.comment;
}

/// A mustache-like plain-text template.
///
/// Syntax:
/// 1. `{{name}}` prints a value.
/// 2. `{{#name}}...{{/name}}` repeats for each item of a list, or shows the
///    block when a flag is true, a number is not zero, or text is not empty.
/// 3. `{{^name}}...{{/name}}` shows the block when the value is false, zero,
///    empty or missing.
/// 4. `{{! note }}` is a comment.
///
/// A section, inverted or closing tag alone on its line removes the whole
/// line, so blocks can sit on their own lines. Nothing is escaped, since the
/// output is plain text, but control characters are removed from values and
/// output.
final class TextTemplate {
  TextTemplate._(this.source, this._nodes, this.syntaxIssues);

  /// Parses [source]. Never throws: problems go to [syntaxIssues], and the
  /// template still renders what it can.
  factory TextTemplate.parse(String source) {
    final issues = <TemplateIssue>[];
    final tokens = _tokenize(source.replaceAll(_crlf, '\n'), issues);
    _trimStandalone(tokens);
    final root = <_Node>[];
    final stack = <_Section>[];
    List<_Node> current() => stack.isEmpty ? root : stack.last.children;
    for (final token in tokens) {
      switch (token.kind) {
        case null:
          if (token.text.isNotEmpty) {
            current().add(_Text(token.line, token.text));
          }
        case _TagKind.comment:
          break;
        case _TagKind.variable:
          current().add(_Var(token.line, token.name));
        case _TagKind.section || _TagKind.inverted:
          final section = _Section(
            token.line,
            token.name,
            inverted: token.kind == _TagKind.inverted,
          );
          current().add(section);
          stack.add(section);
        case _TagKind.close:
          if (stack.isEmpty) {
            issues.add(
              TemplateIssue(
                token.line,
                '{{/${token.name}}} closes a section that was never opened.',
              ),
            );
          } else if (stack.last.name != token.name) {
            final open = stack.last;
            issues.add(
              TemplateIssue(
                token.line,
                '{{/${token.name}}} does not match '
                '{{${open.inverted ? '^' : '#'}${open.name}}} on line '
                '${open.line}.',
              ),
            );
            // Close the matching section further out, if any, so one typo
            // does not swallow the rest of the template.
            final at = stack.lastIndexWhere((s) => s.name == token.name);
            if (at >= 0) stack.removeRange(at, stack.length);
          } else {
            stack.removeLast();
          }
      }
    }
    for (final open in stack.reversed) {
      issues.add(
        TemplateIssue(
          open.line,
          '{{${open.inverted ? '^' : '#'}${open.name}}} is never closed '
          'with {{/${open.name}}}.',
        ),
      );
    }
    return TextTemplate._(
      source,
      List.unmodifiable(root),
      List.unmodifiable(_byLine(issues)),
    );
  }

  static final RegExp _crlf = RegExp('\r\n?');

  static final RegExp _name = RegExp(r'^(?:[A-Za-z_][A-Za-z0-9_]*|\.)$');

  static List<_Token> _tokenize(String source, List<TemplateIssue> issues) {
    final tokens = <_Token>[];
    var line = 1;
    var i = 0;
    int linesIn(String text) => '\n'.allMatches(text).length;
    while (i < source.length) {
      final start = source.indexOf('{{', i);
      if (start < 0) {
        tokens.add(_Token.text(source.substring(i), line));
        break;
      }
      final before = source.substring(i, start);
      tokens.add(_Token.text(before, line));
      line += linesIn(before);
      final end = source.indexOf('}}', start + 2);
      if (end < 0) {
        issues.add(TemplateIssue(line, 'A "{{" is never closed with "}}".'));
        tokens.add(_Token.text(source.substring(start), line));
        break;
      }
      final raw = source.substring(start, end + 2);
      final inner = source.substring(start + 2, end).trim();
      final tagLine = line;
      line += linesIn(raw);
      i = end + 2;
      if (inner.startsWith('!')) {
        tokens.add(_Token.tag(_TagKind.comment, '', tagLine, raw));
        continue;
      }
      final (kind, name) = switch (inner.isEmpty ? '' : inner[0]) {
        '#' => (_TagKind.section, inner.substring(1).trim()),
        '^' => (_TagKind.inverted, inner.substring(1).trim()),
        '/' => (_TagKind.close, inner.substring(1).trim()),
        _ => (_TagKind.variable, inner),
      };
      if (!_name.hasMatch(name) || (name == '.' && kind != _TagKind.variable)) {
        issues.add(
          TemplateIssue(
            tagLine,
            '"${PlainText.clean(raw, singleLine: true)}" is not a valid '
            'placeholder. Use letters, digits and underscores.',
          ),
        );
        tokens.add(_Token.text(raw, tagLine));
        continue;
      }
      tokens.add(_Token.tag(kind, name, tagLine, raw));
    }
    return tokens;
  }

  static final RegExp _blankTail = RegExp(r'(^|\n)[ \t]*$');
  static final RegExp _blankHead = RegExp(r'^[ \t]*(\n|$)');

  // Removes the line around a section, inverted, closing or comment tag that
  // is alone on its line. Decisions use the original text, so two tags on
  // consecutive lines are both seen as standalone.
  static void _trimStandalone(List<_Token> tokens) {
    final cutStart = List<int>.filled(tokens.length, 0);
    final cutEnd = [for (final t in tokens) t.text.length];
    final last = tokens.length - 1;
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (!token.isStandaloneKind) continue;
      // Text tokens always sit between tags, so a missing neighbour means
      // the start or end of the template.
      final hasPrev = i > 0 && tokens[i - 1].kind == null;
      final hasNext = i < last && tokens[i + 1].kind == null;
      if ((i > 0 && !hasPrev) || (i < last && !hasNext)) continue;
      final before = hasPrev ? tokens[i - 1].text : '';
      final after = hasNext ? tokens[i + 1].text : '';
      final tail = _blankTail.firstMatch(before);
      final head = _blankHead.firstMatch(after);
      if (tail == null || head == null) continue;
      // Without a newline, the blank text must reach the template's edge.
      if (tail.group(1)!.isEmpty && i - 1 > 0) continue;
      if (head.group(1)!.isEmpty && i + 1 < last) continue;
      if (hasPrev) cutEnd[i - 1] = tail.start + tail.group(1)!.length;
      if (hasNext) cutStart[i + 1] = head.end;
    }
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (token.kind != null) continue;
      final from = cutStart[i];
      final to = cutEnd[i] < from ? from : cutEnd[i];
      token.text = token.text.substring(from, to);
    }
  }

  /// The template text.
  final String source;

  final List<_Node> _nodes;

  /// Unbalanced sections, unclosed tags and malformed names.
  final List<TemplateIssue> syntaxIssues;

  /// [syntaxIssues] plus every placeholder [schema] does not allow, in line
  /// order.
  List<TemplateIssue> validate(TemplateSchema schema) {
    final issues = [...syntaxIssues];
    void walk(List<_Node> nodes, List<TemplateSchema> scopes) {
      TemplateField? find(String name) {
        for (final scope in scopes.reversed) {
          final field = scope[name];
          if (field != null) return field;
        }
        return null;
      }

      for (final node in nodes) {
        switch (node) {
          case _Text():
            break;
          case _Var(:final name):
            if (name == '.') continue;
            final field = find(name);
            if (field == null) {
              issues.add(TemplateIssue(node.line, _unknown(name, scopes)));
            } else if (field is TemplateListField) {
              issues.add(
                TemplateIssue(
                  node.line,
                  '{{$name}} is a list. Repeat it with '
                  '{{#$name}}...{{/$name}}.',
                ),
              );
            }
          case _Section(:final name, :final children, :final inverted):
            final field = find(name);
            if (field == null) {
              issues.add(TemplateIssue(node.line, _unknown(name, scopes)));
              walk(children, scopes);
            } else if (field is TemplateListField && !inverted) {
              walk(children, [...scopes, field.fields]);
            } else {
              walk(children, scopes);
            }
        }
      }
    }

    walk(_nodes, [schema]);
    return _byLine(issues);
  }

  // Sorts by line, keeping the found order within a line (`List.sort` alone
  // is not stable for longer lists).
  static List<TemplateIssue> _byLine(List<TemplateIssue> issues) {
    final indexed = [for (var i = 0; i < issues.length; i++) (i, issues[i])];
    indexed.sort((a, b) {
      final byLine = a.$2.line.compareTo(b.$2.line);
      return byLine != 0 ? byLine : a.$1.compareTo(b.$1);
    });
    return [for (final (_, issue) in indexed) issue];
  }

  static String _unknown(String name, List<TemplateSchema> scopes) =>
      scopes.length > 1
      ? '{{$name}} is not a known placeholder here.'
      : '{{$name}} is not a known placeholder.';

  /// Renders with [context], a JSON-like map of strings, numbers, booleans,
  /// lists and maps. Missing values render as nothing.
  String render(Map<String, Object?> context) {
    final out = StringBuffer();
    void walk(List<_Node> nodes, List<Object?> stack) {
      Object? find(String name) {
        if (name == '.') return stack.last;
        for (final frame in stack.reversed) {
          if (frame is Map && frame.containsKey(name)) return frame[name];
        }
        return null;
      }

      for (final node in nodes) {
        switch (node) {
          case _Text(:final text):
            out.write(text);
          case _Var(:final name):
            out.write(_display(find(name)));
          case _Section(:final name, :final children, :final inverted):
            final value = find(name);
            if (inverted) {
              if (!_truthy(value)) walk(children, stack);
            } else if (value is List) {
              for (final item in value) {
                walk(children, [...stack, item]);
              }
            } else if (value is Map) {
              walk(children, [...stack, value]);
            } else if (_truthy(value)) {
              walk(children, stack);
            }
        }
      }
    }

    walk(_nodes, [context]);
    return PlainText.clean(out.toString());
  }

  static bool _truthy(Object? value) => switch (value) {
    null => false,
    bool() => value,
    num() => value != 0,
    String() => value.isNotEmpty,
    List() => value.isNotEmpty,
    Map() => value.isNotEmpty,
    _ => true,
  };

  static String _display(Object? value) => switch (value) {
    null => '',
    double() when value.isFinite && value == value.truncateToDouble() =>
      value.toInt().toString(),
    List() => [
      for (final item in value) _display(item),
    ].where((s) => s.isNotEmpty).join(', '),
    Map() => '',
    _ => PlainText.clean(value.toString(), singleLine: true),
  };
}
