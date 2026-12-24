import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/incident_service.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/history/history_actions.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/fakes.dart';

/// A technician label that looks like a person's name, to prove the export
/// hides it by default.
const String nameLikeLabel = 'Jordan Lee';

/// Closed, power, with room work, technicians and a saved plan.
final Incident closedWithWork = Incident(
  id: 'inc-old',
  state: IncidentState.closed,
  kind: IncidentKind.power,
  openedAt: DateTime(2026, 3, 2, 8),
  closedAt: DateTime(2026, 3, 2, 10, 30),
  trigger: const ManualTrigger(),
  affectedDeviceIds: const {'d1', 'd2', 'd3', 'd4'},
  technicians: const [
    Technician(id: 't1', label: nameLikeLabel),
    Technician(id: 't2', label: 'Tech 2'),
  ],
  roomWork: {
    'sci-101': RoomWork(
      roomId: 'sci-101',
      state: RoomWorkState.done,
      technicianId: 't1',
      updatedAt: DateTime(2026, 3, 2, 8, 40),
    ),
    'sci-102': RoomWork(
      roomId: 'sci-102',
      state: RoomWorkState.blocked,
      technicianId: 't2',
      updatedAt: DateTime(2026, 3, 2, 9),
      note: 'Door locked',
    ),
    'lib-101': RoomWork(
      roomId: 'lib-101',
      state: RoomWorkState.done,
      technicianId: 't1',
      updatedAt: DateTime(2026, 3, 2, 9, 30),
    ),
  },
  timeline: [
    TimelineEntry(
      at: DateTime(2026, 3, 2, 8),
      kind: TimelineKind.stateChange,
      text: 'Incident declared.',
    ),
    TimelineEntry(
      at: DateTime(2026, 3, 2, 8, 40),
      kind: TimelineKind.roomUpdate,
      text: 'SCI 101 done ($nameLikeLabel).',
    ),
    TimelineEntry(
      at: DateTime(2026, 3, 2, 10, 30),
      kind: TimelineKind.stateChange,
      text: 'Incident closed.',
    ),
  ],
);

/// Closed, network, nothing recorded.
final Incident closedEmpty = Incident(
  id: 'inc-mid',
  state: IncidentState.closed,
  kind: IncidentKind.network,
  openedAt: DateTime(2026, 3, 5, 13),
  closedAt: DateTime(2026, 3, 5, 13, 40),
  trigger: const AutoTrigger('offline-count'),
);

/// Still open.
final Incident stillOpen = Incident(
  id: 'inc-open',
  state: IncidentState.active,
  openedAt: DateTime(2026, 3, 9, 9, 50),
  trigger: const ManualTrigger(),
  roomWork: {
    'sci-103': RoomWork(
      roomId: 'sci-103',
      state: RoomWorkState.inProgress,
      updatedAt: DateTime(2026, 3, 9, 10),
    ),
  },
);

/// The last plan of [closedWithWork].
Plan closedPlan() => Plan(
  createdAt: DateTime(2026, 3, 2, 8, 10),
  routes: [
    TechnicianRoute(
      technicianId: 't1',
      label: nameLikeLabel,
      stops: [
        PlanStop(
          buildingId: 'sci',
          rooms: [
            PlannedRoom(
              roomId: 'sci-101',
              buildingId: 'sci',
              roomNumber: '101',
              priority: Priority.of(1),
              plannerWeight: 1,
              eta: DateTime(2026, 3, 2, 8, 20),
              etaMinutes: 10,
              serviceMinutes: 15,
              latenessMinutes: 0,
            ),
          ],
          arrival: DateTime(2026, 3, 2, 8, 20),
          arrivalMinutes: 10,
          departureMinutes: 25,
          travelMinutes: 10,
          inBuildingMinutes: 0,
          serviceMinutes: 15,
        ),
      ],
    ),
  ],
  unassigned: [
    UnassignedJob(
      roomId: 'lib-102',
      buildingId: 'lib',
      roomNumber: '102',
      priority: Priority.of(4),
      reason: UnassignedReason.noTechniciansAvailable,
    ),
  ],
);

/// Records what the export would save, instead of a Windows dialog.
class FakeSaver implements AfterActionSaver {
  /// The path the "Save as" dialog returns; `null` acts as Cancel.
  String? answer = r'C:\Reports\report';

  /// Whether writing fails.
  bool failWrite = false;

  /// Suggested names asked for.
  final List<String> suggested = [];

  /// Files written: path and content.
  final Map<String, String> written = {};

  @override
  Future<String?> chooseLocation({
    required String suggestedName,
    required AfterActionFormat format,
  }) async {
    suggested.add(suggestedName);
    return answer;
  }

  @override
  Future<void> write(String path, String content) async {
    if (failWrite) throw const FileSystemException('denied');
    written[path] = content;
  }
}

/// Records deletions.
class FakeDeleter implements IncidentDeleter {
  /// Whether deleting fails.
  bool fail = false;

  /// IDs deleted.
  final List<String> deleted = [];

  @override
  Future<void> deleteIncident(String incidentId) async {
    if (fail) throw StateError('nope');
    deleted.add(incidentId);
  }
}

/// Real services and state over a memory store with [incidents].
class HistoryHarness {
  HistoryHarness._(this.app, this.saver, this.deleter, this.announcements);

  /// The composition root (not started: no polling, no timers).
  final AppServices app;

  /// The fake save dialog and file system.
  final FakeSaver saver;

  /// The fake delete action, or `null` to delete through the real
  /// `IncidentCommandState`.
  final FakeDeleter? deleter;

  /// Batched announcements.
  final List<String> announcements;

  /// The shell's navigation, starting on History.
  final ShellNavigation navigation = ShellNavigation(AppDestination.history);

  /// Builds the services with [incidents] stored and the plan of
  /// [closedWithWork] saved.
  static Future<HistoryHarness> create({
    List<Incident>? incidents,
    RetentionSettings retention = const RetentionSettings(),
    bool withDeleter = true,
  }) async {
    final store = MemoryLocalStore();
    await store.saveConfig(
      testCampus(settings: AppSettings(retention: retention)),
    );
    for (final i in incidents ?? [closedWithWork, closedEmpty, stillOpen]) {
      await store.saveIncident(i);
    }
    await store.savePlan(closedWithWork.id, closedPlan());
    final app = await AppServices.forTesting(
      store: store,
      secrets: MemorySecretStore(),
      registry: fakeRegistry(),
      ouiDirectory: Directory.systemTemp,
    );
    await app.incidents.start();
    app.incident.start();
    return HistoryHarness._(
      app,
      FakeSaver(),
      withDeleter ? FakeDeleter() : null,
      [],
    );
  }

  /// Pumps the app on the History page.
  Future<UiPrefs> pump(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    double textScale = 1.0,
    ThemeVariant theme = (
      name: 'light',
      mode: ThemeMode.light,
      highContrast: false,
    ),
  }) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    setSize(tester, size);
    final prefs = UiPrefs()
      ..themeMode = theme.mode
      ..highContrast = theme.highContrast
      ..textScale = textScale;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<UiPrefs>.value(value: prefs),
          ...app.providers(),
          Provider<AfterActionSaver>.value(value: saver),
          if (deleter case final d?) Provider<IncidentDeleter>.value(value: d),
        ],
        child: AdrApp(
          prefs: prefs,
          status: app.status,
          navigation: navigation,
          // Other screens are stubbed: these tests only check that History
          // sends the commander there.
          pages: {
            for (final d in AppDestination.values)
              if (d != AppDestination.history)
                d: (_) => ScreenBody(title: d.label, children: const []),
          },
          announcementSink: announcements.add,
        ),
      ),
    );
    await settle(tester);
    return prefs;
  }
}

/// The Opened button of [incident]'s row.
Finder openButton(String openedText) =>
    find.widgetWithText(TextButton, openedText);

// Local copies of the shared UI test helpers, so these tests do not break
// while the shared helpers change.

/// A theme variant to test.
typedef ThemeVariant = ({String name, ThemeMode mode, bool highContrast});

/// Light, dark, and both high-contrast themes.
const List<ThemeVariant> themeVariants = [
  (name: 'light', mode: ThemeMode.light, highContrast: false),
  (name: 'dark', mode: ThemeMode.dark, highContrast: false),
  (name: 'light high contrast', mode: ThemeMode.light, highContrast: true),
  (name: 'dark high contrast', mode: ThemeMode.dark, highContrast: true),
];

/// The desktop window sizes tested.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The text sizes tested.
const List<double> textScales = [1.0, 2.0];

/// Sets the test window to [size] logical pixels.
void setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pumps a few frames without waiting for endless animations.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Readable contrast and labelled, large enough tap targets (WCAG 1.4.3,
/// 2.5.8, 4.1.2).
Future<void> expectAccessible(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
}
