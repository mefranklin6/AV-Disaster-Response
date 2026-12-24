// End to end: the real app over the mock servers, in-process.
//
// It performs the following:
// 1. Starts the mock servers with the building-power scenario and a manual
//    clock, and opens demo mode through the StartupController and
//    StartupView, as main.dart does.
// 2. Walks the incident commander's whole job (see demo_walk.dart): the
//    outage, detection's suggestion and its confirmation, a plan for three
//    technicians, rooms marked done, a replan, a copied run sheet and
//    message draft, closing the incident and exporting the after-action
//    report from History.
// 3. Checks that nothing copied, announced or exported, and no schedule
//    entry the app keeps, holds a secret or a person name from the
//    schedule.
// 4. Checks contrast and tap targets on the Status, Incident and History
//    pages while they show live data from the mocks.
//
// Real HTTP and the services' timers run in tester.runAsync; the widgets
// are pumped in between. Detection's timer is held back, so the test runs
// each detection round itself and no real minute passes.

import 'dart:io';

import 'package:av_disaster_response/ui/shell/window_caption.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/ui_helpers.dart' show expectAccessible, setSize;
import 'demo_walk.dart';

void main() {
  // flutter_test answers every HttpClient request with 400. The mock
  // servers are real loopback servers, so let requests through.
  setUpAll(() => HttpOverrides.global = null);

  testWidgets('demo campus: detection to after-action report', (tester) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    setSize(tester, const Size(1280, 800));

    final caption = WindowCaption();
    final walk = await DemoWalk.open(tester, caption: caption);
    try {
      await walk.start();
      await walk.run(
        expectCaption: (page) async =>
            expect(caption.caption, '$page - AV Disaster Response'),
        // Contrast and tap targets with live data from the mocks.
        checkPage: (_) => expectAccessible(tester),
      );
    } finally {
      await walk.close();
      // Let batched announcements and "Copied" labels time out.
      await tester.pump(const Duration(minutes: 1));
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
