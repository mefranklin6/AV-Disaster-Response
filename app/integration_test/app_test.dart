// The real app on Windows, over the mock servers.
//
// Run from app/:
//   flutter test integration_test -d windows
//
// It performs the following:
// 1. Starts the mock servers in this process on a free loopback port, with
//    the building-power scenario and a manual clock.
// 2. Opens the app in demo mode through the same StartupController and
//    StartupView that main.dart uses, with the native window caption.
// 3. Walks the incident commander's whole job, shared with the in-process
//    end-to-end test (test/e2e/demo_walk.dart): the outage, detection's
//    suggestion and its confirmation, a plan for three technicians, rooms
//    marked done, a replan, a copied run sheet and message draft, closing
//    the incident and exporting the after-action report from History. It
//    checks that nothing copied, announced or exported holds a secret or
//    a person name from the schedule, and that the Windows title bar
//    names each page.
// 4. Checks that the window cannot be made smaller than 800 x 600.
//
// It never opens the real local data: demo mode keeps everything in
// memory and the reports go to a temp folder, so running it does not
// touch this computer's incidents, settings or saved passwords.

import 'dart:io';

import 'package:av_disaster_response/ui/shell/window_caption.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart' as wm;

import '../test/e2e/demo_walk.dart';

/// Waits until the Windows title bar reads [expected], as read back from
/// the native window.
Future<void> _expectWindowTitle(WidgetTester tester, String expected) async {
  var title = '';
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(end)) {
    // ignore: deprecated_member_use
    title = await wm.windowManager.getTitle();
    if (title == expected) return;
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(title, expected, reason: 'the Windows caption names the page');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);

  testWidgets('demo campus on Windows: detection to after-action report', (
    tester,
  ) async {
    final caption = WindowCaption.native();
    final walk = await DemoWalk.open(tester, caption: caption);
    try {
      await walk.start();
      await walk.run(
        expectCaption: (page) async {
          final expected = '$page - AV Disaster Response';
          expect(caption.caption, expected);
          await _expectWindowTitle(tester, expected);
        },
      );
    } finally {
      await walk.close();
    }
  });
  testWidgets('the window never gets smaller than 800 x 600', (tester) async {
    // The runner keeps the client area at least 800 x 600 logical pixels
    // (less only when the monitor's work area is smaller).
    await tester.pumpWidget(const SizedBox.shrink());
    // ignore: deprecated_member_use
    final manager = wm.windowManager;
    await manager.ensureInitialized();
    final before = await manager.getBounds();
    try {
      await manager.setSize(const Size(300, 200));
      await tester.pump(const Duration(milliseconds: 500));
      final size = await manager.getSize();
      expect(size.width, greaterThanOrEqualTo(800));
      expect(size.height, greaterThanOrEqualTo(600));
    } finally {
      await manager.setBounds(before);
    }
  });
}
