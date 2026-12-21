import '../ai_edit.dart';
import '../ai_edit_diff.dart';
import '../strategy/ai_task_detector.dart';
import 'ai_retriever.dart';

enum AiChatRole { user, assistant }

enum AiProposalState { pending, applied, rejected, superseded, stale, undone }

/// One improvement the assistant suggests for the document.
class AiTip {
  AiTip(this.text);
  final String text;
  bool dismissed = false;
  bool applied = false;
}

/// The changes one operation of a proposal makes; the user can accept or
/// reject each of them on its own.
class AiOpChange {
  AiOpChange(this.opIndex, this.changes);
  final int opIndex;
  final List<AiChange> changes;
  bool accepted = true;
}

/// A change the assistant suggests for the open document. Nothing touches
/// the document until the user applies it.
class AiProposal {
  AiProposal({
    required this.plan,
    required this.outline,
    required this.changes,
    required this.skipped,
    this.groups = const [],
  });

  /// The changes grouped by operation (empty when the proposal is a single
  /// operation or too large to split).
  final List<AiOpChange> groups;

  /// How many of the [groups] are accepted.
  int get acceptedCount => groups.where((g) => g.accepted).length;

  /// What gets applied: the accepted operations only.
  AiEditPlan get effectivePlan => groups.isEmpty
      ? plan
      : AiEditPlan(plan.summary, [
          for (final g in groups)
            if (g.accepted) plan.ops[g.opIndex],
        ]);

  /// The operations (re-applied to the document as it is when applied).
  final AiEditPlan plan;

  /// The document outline the plan was written against.
  final String outline;
  final List<AiChange> changes;
  final int skipped;
  AiProposalState state = AiProposalState.pending;
}

/// What the assistant points to besides its text.
enum AiHint { none, generator, needsText }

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

  /// The paragraphs of the document the answer cites.
  List<AiSource> sources = const [];

  /// A line of progress while a long document is read in pieces.
  String status = '';

  /// True while [status] counts pieces being translated (not read).
  bool translating = false;

  /// A few words to continue the text at the cursor, waiting for a decision.
  String completion = '';
  AiProposalState completionState = AiProposalState.pending;

  /// Improvements the assistant suggests; each can be applied or dismissed.
  List<AiTip> tips = const [];

  /// The AI service has no address/key/model yet.
  bool notConfigured;

  /// What the user picked in the panel for this message (kept so
  /// regenerating asks the same thing).
  AiTask? forcedTask;
  AiIntent? forcedIntent;

  bool get isUser => role == AiChatRole.user;
}
