import '../models/call_log.dart';

/// Tracks which missed calls the user has already seen on the Calls tab.
///
/// The marker is a timestamp in the settings box, so the CallLog model and any
/// live call state stay untouched. The key is the one the old Calls History
/// dot used, so what was already seen stays seen after the update.
class MissedCallsSeen {
  const MissedCallsSeen._();

  static const String settingsKey = 'calls_history_seen_at';

  static int unseenCount(Iterable<CallLog> logs, int seenAt) =>
      logs.where((log) => log.isMissed && log.timestamp > seenAt).length;
}
