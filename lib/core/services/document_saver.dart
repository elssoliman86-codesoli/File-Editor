import 'dart:typed_data';

import 'package:document_core/document_core.dart';

import '../../data/models/document_record.dart';
import '../../data/platform/storage_channel.dart';
import '../../data/repositories/workspace_repository.dart';

/// Where a Save ended up.
enum SaveTarget {
  /// The document's own file was overwritten.
  sameFile,

  /// The original cannot be written (a read-only share, for example), so a new
  /// file was created. From now on Save writes into that new file.
  newFile,
}

class SaveOutcome {
  const SaveOutcome(this.target, this.receipt);
  final SaveTarget target;
  final SaveReceipt receipt;
}

/// Saves a document into the file it came from.
///
/// The first Save of a document that has no writable file asks where to put it
/// (the system file picker); that place is remembered, so every later Save
/// replaces the same file rather than producing "name (1)", "name (2)"...
class DocumentSaver {
  DocumentSaver(this._storage, this._workspace);
  final StorageChannel _storage;
  final WorkspaceRepository _workspace;

  Future<SaveOutcome> save(
    DocumentRecord record, {
    required String name,
    required DocumentKind kind,
    required Uint8List bytes,
    String? copyName,
  }) async {
    final known =
        (await _workspace.byId(record.id))?.sourceUri ?? record.sourceUri;
    if (known != null && known.isNotEmpty) {
      try {
        final receipt = await _storage.replaceOriginal(
          uri: known,
          name: name,
          bytes: bytes,
        );
        if (receipt.verified && receipt.sha256.isNotEmpty) {
          return SaveOutcome(SaveTarget.sameFile, receipt);
        }
      } on Object {
        // Not writable (no permission, file moved, provider is read-only):
        // fall through and ask for a place once.
      }
    }
    final receipt = await _storage.saveCopy(
      name: copyName ?? name,
      mimeType: kind.mimeType,
      bytes: bytes,
    );
    if (!receipt.verified || receipt.sha256.isEmpty) {
      throw const DocumentFailure(
        'The destination did not pass read-back verification.',
      );
    }
    final destination = receipt.destination;
    if (destination != null && destination.startsWith('content://')) {
      await _workspace.setSourceUri(record.id, destination);
    }
    return SaveOutcome(SaveTarget.newFile, receipt);
  }
}

/// The sentence shown after a Save.
String saveOutcomeMessage(String Function(String key) t, SaveOutcome outcome) =>
    switch (outcome.target) {
      SaveTarget.sameFile => t('savedSameFile'),
      SaveTarget.newFile => t('savedNewFileFromNowOn'),
    };
