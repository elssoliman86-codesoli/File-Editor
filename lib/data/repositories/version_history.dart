import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// One saved state of a document.
class VersionEntry {
  const VersionEntry({
    required this.documentId,
    required this.at,
    required this.label,
    required this.file,
    required this.size,
  });

  final String documentId;

  /// Milliseconds since the epoch.
  final int at;

  /// Why it was kept: empty for a periodic save, 'ai' before an AI change,
  /// 'restore' before going back to an older version.
  final String label;
  final File file;
  final int size;

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(at);
}

/// Older states of each document, kept on the device so any of them can be
/// brought back. It works without a network, like the rest of the editor.
class VersionHistory {
  VersionHistory(this.root);

  final Directory root;

  static const defaultGap = Duration(minutes: 5);
  static const defaultKeep = 30;

  Directory _dir(String documentId) => Directory(
    p.join(root.path, documentId.replaceAll(RegExp(r'[^\w-]'), '_')),
  );

  static final _name = RegExp(r'^(\d+)-([0-9a-f]{8})(?:-([a-z]*))?\.snap$');

  /// Keeps [payload] as a version of [documentId].
  ///
  /// Returns null when nothing was kept: the content equals the latest
  /// version, or (unless [force]) the latest one is newer than [minGap].
  Future<VersionEntry?> record(
    String documentId,
    List<int> payload, {
    String label = '',
    bool force = false,
    Duration minGap = defaultGap,
    int keep = defaultKeep,
    int? now,
  }) async {
    final at = now ?? DateTime.now().millisecondsSinceEpoch;
    final hash = sha256.convert(payload).toString().substring(0, 8);
    final existing = await list(documentId);
    if (existing.isNotEmpty) {
      final latest = existing.first;
      if (_hashOf(latest) == hash) return null;
      if (!force && at - latest.at < minGap.inMilliseconds) return null;
    }
    final dir = await _dir(documentId).create(recursive: true);
    final safeLabel = label.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    final file = File(
      p.join(
        dir.path,
        '$at-$hash${safeLabel.isEmpty ? '' : '-$safeLabel'}.snap',
      ),
    );
    await file.writeAsBytes(payload, flush: true);
    final entry = VersionEntry(
      documentId: documentId,
      at: at,
      label: safeLabel,
      file: file,
      size: payload.length,
    );
    final all = [entry, ...existing];
    for (final old in all.skip(keep)) {
      try {
        await old.file.delete();
      } on FileSystemException {
        // Already gone.
      }
    }
    return entry;
  }

  String _hashOf(VersionEntry e) =>
      _name.firstMatch(p.basename(e.file.path))?.group(2) ?? '';

  /// The versions of [documentId], newest first.
  Future<List<VersionEntry>> list(String documentId) async {
    final dir = _dir(documentId);
    if (!await dir.exists()) return const [];
    final out = <VersionEntry>[];
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final m = _name.firstMatch(p.basename(entity.path));
      if (m == null) continue;
      out.add(
        VersionEntry(
          documentId: documentId,
          at: int.parse(m.group(1)!),
          label: m.group(3) ?? '',
          file: entity,
          size: await entity.length(),
        ),
      );
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  Future<List<int>> read(VersionEntry entry) => entry.file.readAsBytes();

  Future<void> deleteAll(String documentId) async {
    final dir = _dir(documentId);
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
