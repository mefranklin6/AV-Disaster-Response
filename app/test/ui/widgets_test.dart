// The shared widgets: status chips in words, keyboard sorting, copy
// confirmation, confirm dialogs, safe errors and the two-pane layout.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/theme/app_theme.dart';
import 'package:av_disaster_response/ui/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/ui_helpers.dart';

void main() {
  group('status chips', () {
    final specs = <String, StatusSpec>{
      for (final s in DeviceState.values)
        'device ${s.name}': deviceStateSpec(s),
      for (final s in SourceStatus.values)
        'source ${s.name}': sourceStatusSpec(s),
      for (final p in [...Priority.levels, Priority.unknown])
        'priority ${p.label}': prioritySpec(p),
      for (final s in IncidentState.values)
        'incident ${s.name}': incidentStateSpec(s),
      for (final s in RoomWorkState.values) 'work ${s.name}': roomWorkSpec(s),
    };

    test('every state has a word and an icon', () {
      for (final MapEntry(:key, :value) in specs.entries) {
        expect(value.label.trim(), isNotEmpty, reason: key);
        expect(value.icon, isNotNull, reason: key);
      }
    });

    test('words are unique within each family', () {
      Set<String> words(Iterable<StatusSpec> s) => {for (final x in s) x.label};
      expect(words(DeviceState.values.map(deviceStateSpec)).length, 5);
      expect(
        words(SourceStatus.values.map(sourceStatusSpec)).length,
        SourceStatus.values.length,
      );
      expect(
        words([...Priority.levels, Priority.unknown].map(prioritySpec)).length,
        6,
      );
      expect(
        words(IncidentState.values.map(incidentStateSpec)).length,
        IncidentState.values.length,
      );
      expect(
        words(RoomWorkState.values.map(roomWorkSpec)).length,
        RoomWorkState.values.length,
      );
    });

    test('a down source reads Unknown for its devices, never Offline', () {
      expect(deviceStateSpec(DeviceState.unknown).label, 'Unknown');
      expect(
        sourceStatusSpec(SourceStatus.unreachable).label,
        isNot('Offline'),
      );
    });

    testWidgets('chips render the word, a border, and a spoken name', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        themed(
          Wrap(
            children: [
              StatusChip.device(DeviceState.offline),
              StatusChip.source(SourceStatus.authFailed),
              StatusChip.priority(Priority.p1),
              StatusChip.incident(IncidentState.active),
              StatusChip.roomWork(RoomWorkState.blocked),
            ],
          ),
        ),
      );
      for (final word in [
        'Offline',
        'Sign-in failed',
        'P1',
        'Active',
        'Blocked',
      ]) {
        expect(find.text(word), findsOneWidget);
      }
      final p1 = tester.getSemantics(find.byType(StatusChip).at(2));
      expect(p1.getSemanticsData().label, 'Priority 1');
      for (final box in tester.widgetList<Container>(
        find.descendant(
          of: find.byType(StatusChip),
          matching: find.byType(Container),
        ),
      )) {
        final d = box.decoration! as BoxDecoration;
        expect(d.border, isNotNull);
      }
      semantics.dispose();
    });

    testWidgets('the map legend pairs every colour with an icon and a word', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(themed(MapLegend.deviceStates()));
      for (final s in DeviceState.values) {
        expect(find.text(deviceStateSpec(s).label), findsOneWidget);
      }
      expect(find.widgetWithText(Heading, 'Legend'), findsOneWidget);
      await tester.pumpWidget(
        themed(
          MapMarkerBadge(
            entry: LegendEntry.spec(deviceStateSpec(DeviceState.offline)),
            label: 'SCI',
            count: 12,
          ),
        ),
      );
      expect(find.text('SCI 12'), findsOneWidget);
      expect(
        tester
            .getSemantics(find.byType(MapMarkerBadge))
            .getSemanticsData()
            .label,
        'SCI, 12 Offline',
      );
      semantics.dispose();
    });
  });

  group('SortableTable', () {
    final rows = [('SCI 101', 3), ('ART 20', 12), ('LIB 5', 7)];
    final columns = [
      TableColumnSpec<(String, int)>(
        label: 'Room',
        cell: (r) => Text(r.$1),
        compare: (a, b) => a.$1.compareTo(b.$1),
      ),
      TableColumnSpec<(String, int)>(
        label: 'Offline',
        numeric: true,
        cell: (r) => Text('${r.$2}'),
        compare: (a, b) => a.$2.compareTo(b.$2),
      ),
    ];

    List<String> order(WidgetTester tester) =>
        [
          for (final r in rows)
            if (find.text(r.$1).evaluate().isNotEmpty) r.$1,
        ]..sort(
          (a, b) => tester
              .getTopLeft(find.text(a))
              .dy
              .compareTo(tester.getTopLeft(find.text(b)).dy),
        );

    testWidgets('sorts by keyboard and announces the order', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        themed(
          FocusRingOverlay(
            child: SortableTable<(String, int)>(
              columns: columns,
              rows: rows,
              initialSortColumn: 0,
            ),
          ),
          theme: AppTheme.light(),
        ),
      );
      expect(order(tester), ['ART 20', 'LIB 5', 'SCI 101']);
      expect(
        tester.getSemantics(find.text('Room')).getSemanticsData().label,
        contains('Room, sorted ascending'),
      );

      // Tab to the "Offline" header and press Enter: ascending by count.
      final offlineHeader = find.ancestor(
        of: find.text('Offline'),
        matching: find.byType(InkWell),
      );
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final f = FocusManager.instance.primaryFocus?.context;
        if (f != null &&
            find
                .ancestor(of: find.byWidget(f.widget), matching: offlineHeader)
                .evaluate()
                .isNotEmpty) {
          break;
        }
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(order(tester), ['SCI 101', 'LIB 5', 'ART 20']);
      // The focused header has a visible ring.
      expect(FocusRingOverlay.debugRingRect, isNotNull);

      // Space reverses it.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(order(tester), ['ART 20', 'LIB 5', 'SCI 101']);
      expect(
        tester.getSemantics(find.text('Offline')).getSemanticsData().label,
        contains('Offline, sorted descending'),
      );
      semantics.dispose();
    });

    testWidgets('rows grow with 200% text instead of clipping', (tester) async {
      setSize(tester, const Size(800, 600));
      await tester.pumpWidget(
        themed(
          SortableTable<(String, int)>(
            columns: columns,
            rows: const [('A very long room name that wraps', 1)],
          ),
          textScale: 2,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('copy button writes, confirms in words and resets', (
    tester,
  ) async {
    final copied = <String>[];
    await tester.pumpWidget(
      themed(
        CopyToClipboardButton(
          text: 'Run sheet for tech 1',
          label: 'Copy run sheet',
          writer: (t) async => copied.add(t),
        ),
      ),
    );
    await tester.tap(find.text('Copy run sheet'));
    await tester.pump();
    expect(copied, ['Run sheet for tech 1']);
    expect(find.text('Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Copy run sheet'), findsOneWidget);

    await tester.pumpWidget(
      themed(
        CopyToClipboardButton(
          text: 'x',
          writer: (_) async => throw PlatformException(code: 'busy'),
        ),
      ),
    );
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(find.text('Copy failed'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('confirm dialog: confirm, cancel and Escape', (tester) async {
    bool? result;
    await tester.pumpWidget(
      themed(
        Builder(
          builder: (context) => FilledButton(
            onPressed: () async => result = await showConfirmDialog(
              context,
              title: 'Close this incident?',
              message: 'The incident moves to History.',
              confirmLabel: 'Close incident',
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Close this incident?'), findsOneWidget);
    await tester.tap(find.text('Close incident'));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // Focus starts on Cancel, so Enter does nothing harmful.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(result, isFalse);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  group('ErrorPanel', () {
    testWidgets('shows a source message and retries', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        themed(
          ErrorPanel.forError(
            SourceUnreachableException(
              'GET gve.example.edu/api/rooms timed out',
            ),
            title: 'Could not load rooms',
            onRetry: () => retried++,
          ),
        ),
      );
      expect(find.text('GET gve.example.edu/api/rooms timed out'), findsOne);
      await tester.tap(find.text('Try again'));
      expect(retried, 1);
    });

    test('never shows the text of an unknown error', () {
      final message = ErrorPanel.safeErrorMessage(
        Exception('token=abc123 leaked'),
      );
      expect(message, isNot(contains('abc123')));
    });

    test('redacts secrets in a given message', () {
      final panel = ErrorPanel(message: 'Failed with password=hunter2');
      expect(panel.message, isNot(contains('hunter2')));
    });

    test('redacts secrets in the title too', () {
      final panel = ErrorPanel(
        message: 'Sign-in failed.',
        title: 'Rejected token=abc123',
      );
      expect(panel.title, isNot(contains('abc123')));
    });
  });

  group('MasterDetail', () {
    Widget layout(double width, {bool selected = true}) => MediaQuery(
      data: MediaQueryData(size: Size(width, 600)),
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: MasterDetail(
              master: const Text('Buildings'),
              detail: selected ? const Text('SCI rooms') : null,
              emptyDetail: const Text('Select a building'),
              onCloseDetail: () {},
              backLabel: 'Back to buildings',
            ),
          ),
        ),
      ),
    );

    testWidgets('two panes on wide windows', (tester) async {
      setSize(tester, const Size(1280, 800));
      await tester.pumpWidget(layout(1280));
      expect(find.text('Buildings'), findsOneWidget);
      expect(find.text('SCI rooms'), findsOneWidget);
      expect(find.text('Back to buildings'), findsNothing);
      await tester.pumpWidget(layout(1280, selected: false));
      expect(find.text('Select a building'), findsOneWidget);
    });

    testWidgets('large text gets one pane in a wide window', (tester) async {
      setSize(tester, const Size(1280, 800));
      // MaterialApp re-reads the view's MediaQuery, so scale inside it.
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: Scaffold(
                body: MasterDetail(
                  master: const Text('Buildings'),
                  detail: const Text('SCI rooms'),
                  onCloseDetail: () {},
                  backLabel: 'Back to buildings',
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Buildings'), findsNothing);
      expect(find.text('Back to buildings'), findsOneWidget);
    });

    testWidgets('one pane with a back button on narrow windows', (
      tester,
    ) async {
      setSize(tester, const Size(800, 600));
      await tester.pumpWidget(layout(800));
      expect(find.text('Buildings'), findsNothing);
      expect(find.text('SCI rooms'), findsOneWidget);
      expect(find.text('Back to buildings'), findsOneWidget);
      await tester.pumpWidget(layout(800, selected: false));
      expect(find.text('Buildings'), findsOneWidget);
    });
  });

  testWidgets('fact rows read as one phrase and stack at large text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    setSize(tester, const Size(800, 600));
    await tester.pumpWidget(
      themed(
        const SizedBox(
          width: 300,
          child: FactRow(label: 'IP address', value: '10.20.30.40'),
        ),
        textScale: 2,
      ),
    );
    expect(tester.takeException(), isNull);
    final label = tester
        .getSemantics(find.byType(FactRow))
        .getSemanticsData()
        .label;
    expect(label, contains('IP address'));
    expect(label, contains('10.20.30.40'));
    // Stacked: the value is below the label.
    expect(
      tester.getTopLeft(find.text('10.20.30.40')).dy,
      greaterThan(tester.getTopLeft(find.text('IP address')).dy),
    );
    semantics.dispose();
  });

  testWidgets('a heading with a focus node is skipped by Tab', (tester) async {
    // The screen's own node does not opt out of traversal; the heading must.
    final headingNode = FocusNode(debugLabel: 'heading');
    addTearDown(headingNode.dispose);
    await tester.pumpWidget(
      themed(
        Column(
          children: [
            OutlinedButton(onPressed: () {}, child: const Text('Before')),
            Heading('Rooms', focusNode: headingNode),
            OutlinedButton(onPressed: () {}, child: const Text('After')),
          ],
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(headingNode.hasPrimaryFocus, isFalse, reason: 'tab $i');
    }
    headingNode.requestFocus();
    await tester.pump();
    expect(headingNode.hasPrimaryFocus, isTrue, reason: 'focus by code');
  });

  testWidgets('section cards title their section with a level 2 heading', (
    tester,
  ) async {
    await tester.pumpWidget(
      themed(const SectionCard(title: 'Sources', children: [Text('GVE')])),
    );
    final h = tester.widget<Heading>(find.byType(Heading));
    expect((h.text, h.level), ('Sources', 2));
  });

  testWidgets('empty states hide their icon from screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      themed(
        const EmptyState(
          icon: Icons.history,
          title: 'No past incidents',
          text: 'Closed incidents appear here.',
        ),
      ),
    );
    expect(find.text('No past incidents'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ExcludeSemantics),
        matching: find.byIcon(Icons.history),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });
}
