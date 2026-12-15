import '../ai_edit.dart';
import '../ai_edit_diff.dart';
import '../strategy/ai_task_detector.dart';

enum AiChatRole { user, assistant }

enum AiProposalState { pending, applied, rejected, superseded, stale, undone }

/// A change the assistant suggests for the open document. Nothing touches
/// the document until the user applies it.
class AiProposal {
  AiProposal({
    required this.plan,
    required this.outline,
    required this.changes,
    required this.skipped,
  });

  /// The operations (re-applied to the document as it is when applied).
  final AiEditPlan plan;

  /// The document outline the plan was written against.
  final String outline;
  final List<AiChange> changes;
  final int skipped;
  AiProposalState state = AiProposalState.pending;
}

/// What the assistant points to besides its text.
enum AiHint { none, generator }

class AiChatMessage {
  AiChatMessage({
    required this.id,
    required this.role,
    this.text = '',
    DateTime? time,
    this.task,
    this.intent,
    this.proposal,
    this.hint = AiHint.none,
    this.streaming = false,
    this.error = false,
    this.notConfigured = false,
    this.forcedTask,
    this.forcedIntent,
  }) : time = time ?? DateTime.now();

  final int id;
  final AiChatRole role;
  String text;
  final DateTime time;
  AiTask? task;
  AiIntent? intent;
  AiProposal? proposal;
  AiHint hint;
  bool streaming;
  bool error;

  /// The AI service has no address/key/model yet.
  bool notConfigured;

  /// What the user picked in the panel for this message (kept so
  /// regenerating asks the same thing).
  AiTask? forcedTask;
  AiIntent? forcedIntent;

  bool get isUser => role == AiChatRole.user;
}
