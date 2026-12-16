import 'ai_edit.dart';

/// What the document looked like before an AI proposal, so the proposal can
/// be shown as a list of changes before anything is applied.
class AiEditSnapshot {
  AiEditSnapshot._(this.lines, this.tables, this.order);

  final Map<int, String> lines;
  final Map<int, List<List<String>>> tables;
  final List<int> order;

  factory AiEditSnapshot.of(List<EditItem> items) {
    final lines = <int, String>{};
    final tables = <int, List<List<String>>>{};
    for (final item in items) {
      if (item.kind == EditKind.line) {
        lines[item.id] = item.text;
      } else if (item.kind == EditKind.table) {
        tables[item.id] = [
          for (final row in item.table!.rows) [for (final c in row) c.text],
        ];
      }
    }
    return AiEditSnapshot._(lines, tables, [for (final i in items) i.id]);
  }
}

enum AiChangeKind { added, removed, modified }

/// One entry in the preview.
class AiChange {
  const AiChange(
    this.kind, {
    this.before = '',
    this.after = '',
    this.note = '',
  });
  final AiChangeKind kind;
  final String before;
  final String after;

  /// For tables: what changed in words-free form ("12 cells, +3 rows").
  final String note;
}

/// The differences between [before] and the items an edit produced.
List<AiChange> diffEdit(AiEditSnapshot before, List<EditItem> after) {
  final changes = <AiChange>[];
  final kept = <int>{};
  for (final item in after) {
    if (item.id > 0) kept.add(item.id);
    switch (item.kind) {
      case EditKind.line:
        if (item.added) {
          changes.add(AiChange(AiChangeKind.added, after: item.text));
        } else if (before.lines[item.id] != item.text) {
          changes.add(
            AiChange(
              AiChangeKind.modified,
              before: before.lines[item.id] ?? '',
              after: item.text,
            ),
          );
        }
      case EditKind.table:
        if (item.added) {
          changes.add(
            AiChange(
              AiChangeKind.added,
              note: 'table ${item.table!.rowCount}×${item.table!.columnCount}',
            ),
          );
          break;
        }
        final old = before.tables[item.id];
        if (old == null || !item.changed) break;
        var cells = 0;
        final rows = item.table!.rows;
        for (var r = 0; r < rows.length; r++) {
          for (var c = 0; c < rows[r].length; c++) {
            final was = r < old.length && c < old[r].length ? old[r][c] : null;
            if (was != rows[r][c].text) cells++;
          }
        }
        final rowDelta = rows.length - old.length;
        final colDelta =
            (rows.isEmpty ? 0 : rows.first.length) -
            (old.isEmpty ? 0 : old.first.length);
        if (cells > 0 || rowDelta != 0 || colDelta != 0) {
          changes.add(
            AiChange(
              AiChangeKind.modified,
              note:
                  'table: $cells cells'
                  '${rowDelta == 0 ? '' : ', ${rowDelta > 0 ? '+' : ''}$rowDelta rows'}'
                  '${colDelta == 0 ? '' : ', ${colDelta > 0 ? '+' : ''}$colDelta columns'}',
            ),
          );
        }
      case EditKind.opaque:
        break;
    }
  }
  for (final id in before.order) {
    if (kept.contains(id)) continue;
    changes.add(
      AiChange(
        AiChangeKind.removed,
        before: before.lines[id] ?? '',
        note: before.tables.containsKey(id) ? 'table' : '',
      ),
    );
  }
  return changes;
}
