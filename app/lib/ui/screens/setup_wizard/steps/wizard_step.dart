/// A step that has edits to check and save before the wizard leaves it.
abstract interface class WizardStepState {
  /// Checks and saves the step's edits. Returns false, with the problems
  /// shown next to their fields, when the step cannot be left yet.
  ///
  /// With [check] false (going back), edits that pass the checks are saved
  /// and the rest are dropped without messages; the step can always be
  /// left, except for a source form with unsaved changes.
  Future<bool> leave({bool check = true});
}
