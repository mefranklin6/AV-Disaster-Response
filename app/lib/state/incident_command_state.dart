import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../services/incident_service.dart';

/// The incident screen's state: the open incident, the detection
/// suggestion, technicians, room work, the dispatch plan, run sheets,
/// message drafts, history and the after-action export.
///
/// (Named for incident command because adr_core's `IncidentState` is the
/// incident life-cycle enum.)
///
/// Every action goes through [IncidentService], which saves the incident
/// and its timeline. Actions rethrow errors after recording a plain
/// [lastError] the screen can show.
class IncidentCommandState extends ChangeNotifier {
  /// Creates the state. Call [start] once the service has started.
  IncidentCommandState({required this._incidents, required this._store});

  final IncidentService _incidents;
  final LocalStore _store;
  StreamSubscription<IncidentSnapshot>? _sub;
  IncidentSnapshot _latest = IncidentSnapshot();
  bool _busy = false;
  String? _lastError;
  bool _disposed = false;

  /// Starts following the service.
  void start() {
    _latest = _incidents.latest;
    _sub ??= _incidents.snapshots.listen((s) {
      _latest = s;
      _notify();
    });
    _notify();
  }

  /// Everything the screen shows.
  IncidentSnapshot get snapshot => _latest;

  /// The open incident, or `null`.
  Incident? get current => _latest.current;

  /// Whether an incident is open.
  bool get hasOpenIncident => _latest.current?.isOpen ?? false;

  /// A detection result offering an incident, waiting for the commander.
  DetectionResult? get suggestion => _latest.suggestion;

  /// The current plan and the plan before it.
  IncidentPlans? get plans => _latest.plans;

  /// Run sheet text per technician ID.
  Map<String, String> get runSheets => _latest.runSheets;

  /// How recovery looks, with a suggested state change.
  RecoveryReport? get recovery => _latest.recovery;

  /// Every stored incident, newest first.
  List<Incident> get history => _latest.history;

  /// Whether an action is running.
  bool get busy => _busy;

  /// What went wrong in the last failed action, or `null`.
  String? get lastError => _lastError;

  /// Opens an incident from [suggestion].
  Future<Incident?> confirmSuggestion() =>
      _run(_incidents.confirmSuggestion, 'The incident could not be opened.');

  /// Dismisses [suggestion]. The detector offers a new one only for new
  /// offline devices.
  void dismissSuggestion() {
    _incidents.dismissSuggestion();
    _notify();
  }

  /// Opens an incident by hand.
  Future<Incident> declare({IncidentKind kind = IncidentKind.unspecified}) =>
      _run(
        () => _incidents.declare(kind: kind),
        'The incident could not be opened.',
      );

  /// Moves the open incident to [state] (closing it with
  /// `IncidentState.closed`).
  Future<void> moveTo(IncidentState state, {String? detail}) => _run(
    () => _incidents.moveTo(state, detail: detail),
    'The incident state could not be changed.',
  );

  /// Sets what kind of incident it is.
  Future<void> setKind(IncidentKind kind) =>
      _run(() => _incidents.setKind(kind), 'The kind could not be saved.');

  /// Adds a note to the timeline.
  Future<void> addNote(String text) =>
      _run(() => _incidents.addNote(text), 'The note could not be saved.');

  /// Sets the number of technicians, numbered "Tech 1", "Tech 2"...
  Future<void> setTechnicianCount(int count) => _run(
    () => _incidents.setTechnicianCount(count),
    'The technicians could not be saved.',
  );

  /// Adds or replaces a technician.
  Future<void> upsertTechnician(Technician technician) => _run(
    () => _incidents.upsertTechnician(technician),
    'The technician could not be saved.',
  );

  /// Removes a technician; their unfinished rooms go back to pending.
  Future<void> removeTechnician(String technicianId) => _run(
    () => _incidents.removeTechnician(technicianId),
    'The technician could not be removed.',
  );

  /// Records work on [roomId].
  Future<void> updateRoom(
    String roomId,
    RoomWorkState state, {
    String? technicianId,
    String? note,
  }) => _run(
    () => _incidents.updateRoom(
      roomId,
      state,
      technicianId: technicianId,
      note: note,
    ),
    'The room could not be updated.',
  );

  /// Builds a new dispatch plan, keeping close to the previous one.
  Future<Plan> replan() =>
      _run(_incidents.replan, 'The plan could not be built.');

  /// The jobs the planner would get now, for display.
  List<Job> jobs() {
    final incident = current;
    return incident == null ? const [] : _incidents.buildJobs(incident);
  }

  /// The whole plan as plain text for copying, or `null` without a plan.
  String? planText() => _incidents.planText();

  /// Counts for status messages.
  ImpactSummary impact([Incident? incident]) => _incidents.impact(incident);

  /// Every message template filled from the open incident.
  Future<List<MessageDraft>> drafts() => _incidents.drafts();

  /// Records in the timeline that [template]'s message was copied.
  Future<void> noteMessageCopied(MessageTemplate template) =>
      _incidents.noteMessageCopied(template);

  /// The saved message templates, or the defaults.
  Future<List<MessageTemplate>> templates() async =>
      await _store.loadTemplates() ?? MessageTemplate.defaults;

  /// Saves the message templates.
  Future<void> saveTemplates(List<MessageTemplate> templates) =>
      _run(() => _store.saveTemplates(templates), 'Templates not saved.');

  /// The after-action report of [incidentId] in [format]. Technician
  /// labels are replaced by numbers unless [includeTechnicianLabels].
  Future<String> exportAfterAction(
    String incidentId, {
    AfterActionFormat format = AfterActionFormat.markdown,
    bool includeTechnicianLabels = false,
  }) => _incidents.exportAfterAction(
    incidentId,
    format: format,
    includeTechnicianLabels: includeTechnicianLabels,
  );

  /// The plans of [incidentId]: the open incident's from the service, a
  /// past incident's last plan from the store. `null` when it has none.
  Future<IncidentPlans?> loadPlans(String incidentId) async {
    final latest = _latest;
    if (latest.current?.id == incidentId && latest.plans != null) {
      return latest.plans;
    }
    return _store.loadPlans(incidentId);
  }

  /// Deletes a closed incident and its plans from this computer.
  ///
  /// Rethrows when it fails, or when the incident is still open (a
  /// `StateError`), after setting [lastError], so the screen can say so.
  Future<void> deleteIncident(String incidentId) => _run(
    () => _incidents.deleteIncident(incidentId),
    'The incident was not deleted.',
  );

  /// Clears [lastError].
  void clearError() {
    _lastError = null;
    _notify();
  }

  Future<T> _run<T>(Future<T> Function() action, String failure) async {
    _busy = true;
    _lastError = null;
    _notify();
    try {
      return await action();
    } on Object {
      _lastError = failure;
      rethrow;
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    super.dispose();
  }
}
