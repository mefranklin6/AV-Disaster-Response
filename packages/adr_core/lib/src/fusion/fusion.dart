/// Status fusion: combines each source's observations into one device state
/// (online, offline, degraded, unknown or conflict). A source that is down
/// gives Unknown, never Offline.
///
/// It holds the following:
/// 1. [StatusFuser], which turns devices, observations and source health
///    into a [FusedStatus] per device. Readings count only from usable
///    sources and only while fresh; retired devices get no status.
/// 2. [DeviceTransition] and [TransitionLog]: `TransitionLog.diff` compares
///    the previous and new status maps and returns one transition per
///    device whose state changed, and the log keeps a bounded history for
///    incident detection.
/// 3. [StateCounts] and [FusionSummary]: counts by state overall, per
///    building and per source.
library;

import '../model/device.dart';

export 'status_fuser.dart';
export 'summary.dart';
export 'transitions.dart';
