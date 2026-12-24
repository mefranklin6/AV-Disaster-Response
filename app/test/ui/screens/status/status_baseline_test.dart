// The status board's "Network baseline" section: offline hosts compared
// with the saved baseline, from the ping source, with a link to the
// Network page. A failing ping source reads Unknown, never Offline.

import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/ui/screens/status/baseline_line_section.dart';
import 'package:av_disaster_response/ui/screens/status/status_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/fakes.dart';
import 'status_harness.dart';

/// [finder] inside the baseline section.
Finder inSection(Finder finder) =>
    find.descendant(of: find.byType(BaselineLineSection), matching: finder);

/// The section's text, chip and all.
String sectionText(WidgetTester tester) => tester
    .widgetList<Text>(inSection(find.byType(Text)))
    .map((t) => t.data ?? '')
    .join(' | ');

/// The state chip in the section.
StatusChip sectionChip(WidgetTester tester) =>
    tester.widget<StatusChip>(inSection(find.byType(StatusChip)));

void main() {
  testWidgets('no baseline: says so, links to the Network page', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    expect(find.widgetWithText(Heading, 'Network baseline'), findsOneWidget);
    expect(
      inSection(
        find.text(
          'Network baseline: none saved, so no hosts are compared with one. '
          'Sweep the network and save a baseline on the Network page.',
        ),
      ),
      findsOneWidget,
    );
    expect(sectionChip(tester).label, 'No baseline');
    expect(sectionChip(tester).icon, isNotNull);

    final open = inSection(
      find.widgetWithText(OutlinedButton, 'Open Network page'),
    );
    await scrollTo(tester, open);
    await tester.tap(open);
    await settle(tester);
    expect(board.navigation.current, AppDestination.network);
    await board.close();
  });

  testWidgets('a baseline with ping monitoring off: says so in one line', (
    tester,
  ) async {
    final board = await pumpBoard(tester, baselines: [testBaseline()]);
    expect(sectionChip(tester).label, 'Monitoring off');
    expect(
      inSection(
        find.text(
          'Network baseline: ping monitoring is off, so the hosts of the '
          'saved baseline are not checked. Turn it on from the Network page.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      inSection(find.widgetWithText(OutlinedButton, 'Open Network page')),
      findsOneWidget,
    );
    await board.close();
  });

  testWidgets('baseline hosts not answering are counted', (tester) async {
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), pingConfig()],
      baselines: [testBaseline()],
    );
    expect(
      inSection(
        find.text('Network baseline: all 4 baseline hosts are answering.'),
      ),
      findsOneWidget,
    );
    expect(sectionChip(tester).label, 'All answering');

    board.pinger.silent.addAll(['10.20.0.10', '10.20.0.11']);
    await board.poll();
    expect(
      inSection(
        find.text('Network baseline: 2 of 4 baseline hosts are not answering.'),
      ),
      findsOneWidget,
    );
    expect(sectionChip(tester).label, 'Not answering');
    expect(sectionChip(tester).tone, Tone.alert);
    // The same hosts count on the board's totals.
    expect(find.bySemanticsLabel('Offline: 2 devices'), findsOneWidget);
    await board.close();
  });

  testWidgets('a failing ping source reads Unknown, never Offline', (
    tester,
  ) async {
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), pingConfig()],
      baselines: [testBaseline()],
    );
    board.pinger.silent.add('10.20.0.10');
    await board.poll();
    expect(sectionChip(tester).label, 'Not answering');

    board.pinger.fail = NetscanException('Ping is not available.');
    await board.poll();
    expect(
      inSection(
        find.text(
          'Network baseline: Unknown. Ping (Fall term) has not answered '
          'since 10:01, so its 4 baseline hosts read Unknown, not Offline.',
        ),
      ),
      findsOneWidget,
    );
    expect(sectionChip(tester).label, 'Unknown');
    expect(sectionText(tester), isNot(contains('not answering')));
    await board.close();
  });

  testWidgets("this PC's own network down: Unknown, not Offline", (
    tester,
  ) async {
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), pingConfig()],
      baselines: [testBaseline()],
    );
    board.pinger.silent.addAll(['10.20.0.10', testGateway]);
    await board.poll();
    expect(sectionChip(tester).label, 'Unknown');
    expect(
      sectionText(tester),
      contains(
        "Ping (Fall term) could not confirm this PC's own network "
        'connection, so its 4 baseline hosts read Unknown, not Offline.',
      ),
    );
    await board.close();
  });

  testWidgets('ping monitoring of a deleted baseline: no baseline', (
    tester,
  ) async {
    final board = await pumpBoard(
      tester,
      sources: [
        gveConfig(),
        pingConfig(baselineId: 'gone'),
      ],
      baselines: [testBaseline()],
    );
    expect(sectionChip(tester).label, 'No baseline');
    expect(sectionText(tester), contains('none saved for ping monitoring'));
    await board.close();
  });

  testWidgets('screen readers hear the state word and the whole sentence', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final board = await pumpBoard(
      tester,
      sources: [gveConfig(), pingConfig()],
      baselines: [testBaseline()],
    );
    board.pinger.silent.add('10.20.0.12');
    await board.poll();
    // The state is a word as well as an icon and a colour, and the
    // sentence is read in full.
    final chipLabel = tester
        .getSemantics(inSection(find.byType(StatusChip)))
        .getSemanticsData()
        .label;
    expect(chipLabel, contains('Not answering'));
    final sentence = tester
        .getSemantics(
          inSection(
            find.text(
              'Network baseline: 1 of 4 baseline hosts is not answering.',
            ),
          ),
        )
        .getSemanticsData()
        .label;
    expect(
      sentence,
      contains('Network baseline: 1 of 4 baseline hosts is not answering.'),
    );
    await board.close();
    semantics.dispose();
  });

  testWidgets('the section sits between the totals and the sources', (
    tester,
  ) async {
    final board = await pumpBoard(tester);
    final devices = tester.getTopLeft(find.widgetWithText(Heading, 'Devices'));
    final baseline = tester.getTopLeft(
      find.widgetWithText(Heading, 'Network baseline'),
    );
    final sources = tester.getTopLeft(find.widgetWithText(Heading, 'Sources'));
    expect(devices.dy, lessThan(baseline.dy));
    expect(baseline.dy, lessThan(sources.dy));
    expect(find.byType(StatusScreen), findsOneWidget);
    await board.close();
  });
}
