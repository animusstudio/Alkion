import 'package:flutter/foundation.dart';

enum AnimusWorkoutSendStatus {
  ready,
  sending,
  sent,
  uncertain,
  needsReview,
  unsupported,
}

enum AnimusWorkoutSendIssue {
  notConnected,
  differentScope,
  missingTimeEvidence,
  unsupportedWorkout,
  unsupportedDefinition,
  invalidValues,
  capabilityMissing,
  recoveryBlocked,
  accessDenied,
  dependencyFailed,
  network,
  invalidResponse,
  localCommitUncertain,
  readBackFailed,
  cancelled,
  requestTooLarge,
  busy,
  // The profile holds the attachment the retired native send made under
  // this same account and space: catalog sends never use it.
  retiredSendRecords,
}

@immutable
final class AnimusWorkoutSelection {
  const AnimusWorkoutSelection({
    required this.sessionId,
    required this.selectionId,
    required this.exerciseCount,
    required this.setCount,
    required this.exerciseNames,
    required this.status,
    this.issue,
    this.workoutLabel = '',
    this.savedDay = '',
    this.readBackVerified = false,
    this.serverReason,
    this.httpStatus,
  });
  final String sessionId, selectionId, workoutLabel, savedDay;
  final int exerciseCount, setCount;
  final List<String> exerciseNames;
  final AnimusWorkoutSendStatus status;
  final AnimusWorkoutSendIssue? issue;
  final bool readBackVerified;

  /// The stable `reason` of the server's rejection behind [issue], such as
  /// `measurement_mismatch`, for Details; never shown as the message.
  final String? serverReason;

  /// The HTTP status of the server's reply behind [issue]: the one a
  /// rejection was stored with, or the one this run met. Read with [issue]
  /// and [serverReason] for the front message; it adds nothing to what is
  /// stored.
  final int? httpStatus;
  bool get canRetry =>
      selectionId.isNotEmpty &&
      issue != AnimusWorkoutSendIssue.invalidValues &&
      issue != AnimusWorkoutSendIssue.recoveryBlocked &&
      (status == AnimusWorkoutSendStatus.ready ||
          status == AnimusWorkoutSendStatus.uncertain ||
          status == AnimusWorkoutSendStatus.needsReview ||
          status == AnimusWorkoutSendStatus.sent && !readBackVerified);
  AnimusWorkoutSelection withState(
    AnimusWorkoutSendStatus value,
    AnimusWorkoutSendIssue? reason, {
    String? serverReason,
    int? httpStatus,
  }) => AnimusWorkoutSelection(
    sessionId: sessionId,
    selectionId: selectionId,
    exerciseCount: exerciseCount,
    setCount: setCount,
    exerciseNames: exerciseNames,
    status: value,
    issue: reason,
    workoutLabel: workoutLabel,
    savedDay: savedDay,
    readBackVerified: readBackVerified,
    serverReason: serverReason,
    httpStatus: httpStatus,
  );
}

abstract interface class AnimusWorkoutSendPort implements Listenable {
  bool get busy;
  Future<AnimusWorkoutSelection> select(String sessionId);
  Future<AnimusWorkoutSelection?> selectionFor(String sessionId);
  Future<void> send(AnimusWorkoutSelection selection);
  Future<void> close();
}

final class WorkoutUploadBlocked implements Exception {
  const WorkoutUploadBlocked(this.issue, {this.httpStatus});
  final AnimusWorkoutSendIssue issue;

  /// The HTTP status of the reply that blocked the send, when one did.
  final int? httpStatus;
  @override
  String toString() => 'Animus workout upload blocked: ${issue.name}';
}
