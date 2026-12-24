import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

const TemplateSchema schema = {
  'title': TemplateField.text('Title.'),
  'count': TemplateField.text('A number.'),
  'ready': TemplateField.flag('A flag.'),
  'items': TemplateField.list('Items.', {
    'name': TemplateField.text('Item name.'),
    'tags': TemplateField.list('Tags.', {'tag': TemplateField.text('Tag.')}),
  }),
};

String render(String source, Map<String, Object?> context) =>
    TextTemplate.parse(source).render(context);

List<String> issues(String source) => [
  for (final issue in TextTemplate.parse(source).validate(schema))
    issue.toString(),
];

void main() {
  group('rendering', () {
    test('fills placeholders and leaves missing ones empty', () {
      expect(
        render('Hello {{ title }}, {{count}} left.{{missing}}', {
          'title': 'Campus',
          'count': 3,
        }),
        'Hello Campus, 3 left.',
      );
      expect(render('{{count}}', {'count': 4.0}), '4');
    });

    test('repeats list sections with outer values in scope', () {
      expect(
        render('{{#items}}{{name}} of {{title}}; {{/items}}', {
          'title': 'T',
          'items': [
            {'name': 'a'},
            {'name': 'b'},
          ],
        }),
        'a of T; b of T; ',
      );
    });

    test('shows sections for truthy values and inverted for falsy', () {
      const source = '{{#ready}}yes{{/ready}}{{^ready}}no{{/ready}}';
      expect(render(source, {'ready': true}), 'yes');
      expect(render(source, {'ready': false}), 'no');
      expect(render(source, {}), 'no');
      expect(render('{{#count}}some{{/count}}', {'count': 0}), '');
      expect(render('{{#count}}some{{/count}}', {'count': 2}), 'some');
      expect(render('{{^items}}none{{/items}}', {'items': <Object>[]}), 'none');
    });

    test('a tag alone on its line removes the line', () {
      const source =
          'Start\n'
          '{{#items}}\n'
          '- {{name}}\n'
          '{{/items}}\n'
          '  {{^items}}  \n'
          'Nothing\n'
          '{{/items}}\n'
          'End\n';
      expect(
        render(source, {
          'items': [
            {'name': 'a'},
            {'name': 'b'},
          ],
        }),
        'Start\n- a\n- b\nEnd\n',
      );
      expect(render(source, {'items': <Object>[]}), 'Start\nNothing\nEnd\n');
    });

    test('Windows line endings work the same', () {
      expect(
        render('A\r\n{{#ready}}\r\nB\r\n{{/ready}}\r\nC', {'ready': true}),
        'A\nB\nC',
      );
    });

    test('inline sections keep the surrounding text', () {
      expect(render('a {{#ready}}b{{/ready}} c', {'ready': true}), 'a b c');
    });

    test('nothing is escaped, control characters are stripped', () {
      expect(
        render('{{title}}', {'title': '<b>&"Hall"</b>\u0007\u202E'}),
        '<b>&"Hall"</b>',
      );
      expect(
        render('{{title}}', {'title': 'Line\none'}),
        'Line one',
        reason: 'values stay on one line',
      );
      expect(render('a\u0000b\tc\n', {}), 'ab\tc\n');
    });

    test('comments render as nothing', () {
      expect(render('a{{! note }}b\n{{! own line }}\nc', {}), 'ab\nc');
    });
  });

  group('validation', () {
    test('a good template has no issues', () {
      expect(
        issues(
          '{{title}}\n{{#items}}{{name}} {{title}}\n'
          '{{#tags}}{{tag}}{{/tags}}{{/items}}{{^ready}}x{{/ready}}',
        ),
        isEmpty,
      );
    });

    test('lists unknown placeholders with their line', () {
      expect(issues('{{title}}\n{{instructor}}\n{{#nope}}{{/nope}}'), [
        'Line 2: {{instructor}} is not a known placeholder.',
        'Line 3: {{nope}} is not a known placeholder.',
      ]);
    });

    test('item fields are only known inside their list', () {
      expect(issues('{{name}}'), [
        'Line 1: {{name}} is not a known placeholder.',
      ]);
      expect(issues('{{#items}}{{tag}}{{/items}}'), [
        'Line 1: {{tag}} is not a known placeholder here.',
      ]);
    });

    test('a list used as a value is reported', () {
      expect(issues('{{items}}'), [
        'Line 1: {{items}} is a list. Repeat it with {{#items}}...{{/items}}.',
      ]);
    });

    test('reports unbalanced sections', () {
      expect(issues('{{#ready}}\nx'), [
        'Line 1: {{#ready}} is never closed with {{/ready}}.',
      ]);
      expect(issues('x\n{{/ready}}'), [
        'Line 2: {{/ready}} closes a section that was never opened.',
      ]);
      expect(issues('{{#ready}}\n{{#items}}\n{{/ready}}'), [
        'Line 3: {{/ready}} does not match {{#items}} on line 2.',
      ]);
    });

    test('reports unclosed and malformed tags', () {
      expect(issues('a {{title'), [
        'Line 1: A "{{" is never closed with "}}".',
      ]);
      expect(issues('{{two words}}'), [
        'Line 1: "{{two words}}" is not a valid placeholder. '
            'Use letters, digits and underscores.',
      ]);
      expect(issues('{{#.}}{{/.}}'), hasLength(2));
    });

    test('issues on one line stay in the order they appear', () {
      final source = [for (var i = 0; i < 40; i++) '{{u$i}}'].join(' ');
      expect(issues(source), [
        for (var i = 0; i < 40; i++)
          'Line 1: {{u$i}} is not a known placeholder.',
      ]);
    });

    test('a broken template still renders what it can', () {
      final template = TextTemplate.parse('{{title}} {{#ready}}x');
      expect(template.syntaxIssues, hasLength(1));
      expect(template.render({'title': 'T', 'ready': true}), 'T x');
    });
  });
}
