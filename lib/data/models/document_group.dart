import 'document_record.dart';

/// A document together with the files the AI derived from it (summary,
/// solution, edit). A document without derived files is a group of one.
class DocumentGroup {
  const DocumentGroup(this.root, this.children);

  final DocumentRecord root;
  final List<DocumentRecord> children;

  bool get isGroup => children.isNotEmpty;

  /// Most recent activity inside the group (used to order the list).
  int get lastOpened => [
    root.lastOpened,
    for (final child in children) child.lastOpened,
  ].reduce((a, b) => a > b ? a : b);
}

/// Groups [records] (already ordered the way the list should show them).
/// A derived file whose original no longer exists is shown on its own.
List<DocumentGroup> groupDocuments(List<DocumentRecord> records) {
  final ids = {for (final r in records) r.id};
  final children = <String, List<DocumentRecord>>{};
  for (final record in records) {
    final parent = record.parentId;
    if (parent != null && ids.contains(parent)) {
      children.putIfAbsent(parent, () => []).add(record);
    }
  }
  final groups = <DocumentGroup>[];
  for (final record in records) {
    final parent = record.parentId;
    if (parent != null && ids.contains(parent)) continue;
    final kids = [...?children[record.id]]
      ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    groups.add(DocumentGroup(record, kids));
  }
  groups.sort((a, b) => b.lastOpened.compareTo(a.lastOpened));
  return groups;
}

/// The name without its extension, used in "ملخص : name".
String baseName(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot > 0 ? fileName.substring(0, dot) : fileName;
}
