import 'dart:io';

import 'package:file_selector/file_selector.dart';

import '../../../services/incident_service.dart';
import 'history_format.dart';

/// Deletes one stored incident (closed ones only) with its plans.
///
/// The History screen uses `context.read<IncidentDeleter?>()`, falling
/// back to `IncidentCommandState.deleteIncident`, so tests can make a
/// delete fail.
abstract interface class IncidentDeleter {
  /// Deletes the incident with [incidentId] and its plans. Throws when it
  /// is still open or could not be deleted.
  Future<void> deleteIncident(String incidentId);
}

/// Asks where to save an after-action report and writes it there.
///
/// The History screen uses `context.read<AfterActionSaver?>()`, falling
/// back to this class, so tests can replace the Windows save dialog and
/// the file system.
class AfterActionSaver {
  /// Creates the default saver: the Windows "Save as" dialog and a UTF-8
  /// file.
  const AfterActionSaver();

  /// Shows the save dialog suggesting [suggestedName]. Returns the chosen
  /// path, or `null` when the commander cancelled.
  Future<String?> chooseLocation({
    required String suggestedName,
    required AfterActionFormat format,
  }) async {
    final markdown = format == AfterActionFormat.markdown;
    final location = await getSaveLocation(
      suggestedName: suggestedName,
      confirmButtonText: 'Save',
      acceptedTypeGroups: [
        XTypeGroup(
          label: markdown ? 'Markdown' : 'CSV',
          extensions: [HistoryFormat.extension(format)],
        ),
      ],
    );
    return location?.path;
  }

  /// Writes [content] to [path], replacing any file there.
  Future<void> write(String path, String content) =>
      File(path).writeAsString(content, flush: true);
}
