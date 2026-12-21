import 'dart:ui' show VoidCallback;

import 'package:flutter/foundation.dart' show Listenable;

import '../ai_edit.dart';

/// How the assistant reaches the document that is open in an editor.
///
/// The editor creates one when it opens and passes it to the assistant; the
/// assistant never knows which kind of editor it is talking to.
class AiDocumentHandle {
  const AiDocumentHandle({
    required this.key,
    required this.name,
    required this.plain,
    required this.read,
    required this.selection,
    this.write,
    this.undo,
    this.selectedText,
    this.selectionChanges,
    this.insertAtCursor,
  });

  /// Identifies the document (conversations are kept per key).
  final String key;
  final String name;

  /// A text file: one outline item per line and no styles or tables.
  final bool plain;

  /// The document as outline items, as it is right now.
  final Future<List<EditItem>> Function() read;

  /// The selected range in the same coordinates as the items (start, end).
  final (int, int) Function() selection;

  /// Puts changed items back into the editor as one undoable change. Null
  /// for documents that cannot be edited here (PDF).
  final void Function(List<EditItem> items)? write;

  /// Reverts the last [write].
  final VoidCallback? undo;

  /// The text the user has selected, so the panel can show it. Null when the
  /// editor cannot say.
  final String Function()? selectedText;

  /// Puts text at the cursor (replacing a selection). Null when the editor
  /// cannot do it.
  final void Function(String text)? insertAtCursor;

  /// Fires when the selection (or the text) changes.
  final Listenable? selectionChanges;

  bool get canEdit => write != null;
}
