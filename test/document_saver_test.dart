import 'dart:typed_data';

import 'package:document_core/document_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midad/core/services/document_saver.dart';
import 'package:midad/data/models/document_record.dart';
import 'package:midad/data/platform/storage_channel.dart';
import 'package:midad/data/repositories/workspace_repository.dart';

class _Storage extends StorageChannel {
  _Storage({this.canReplace = true});
  final bool canReplace;
  final replaced = <String>[];
  final created = <String>[];

  SaveReceipt _receipt(String uri) => SaveReceipt(
    name: 'a.docx',
    destination: uri,
    byteCount: 3,
    sha256: 'abc',
    verified: true,
  );

  @override
  Future<SaveReceipt> replaceOriginal({
    required String uri,
    required String name,
    required Uint8List bytes,
  }) async {
    if (!canReplace) throw StateError('read-only');
    replaced.add(uri);
    return _receipt(uri);
  }

  @override
  Future<SaveReceipt> saveCopy({
    required String name,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    created.add(name);
    return _receipt('content://docs/new-${created.length}');
  }
}

class _Workspace implements WorkspaceRepository {
  _Workspace(this.record);
  DocumentRecord record;

  @override
  Future<DocumentRecord?> byId(String id) async => record;

  @override
  Future<void> setSourceUri(String id, String uri) async {
    record = record.copyWith(sourceUri: uri);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DocumentRecord _record({String? sourceUri}) => DocumentRecord(
  id: 'd1',
  name: 'a.docx',
  kind: DocumentKind.docx,
  originalPath: '/x/original.docx',
  payloadPath: '/x/content.json',
  lastOpened: 0,
  updatedAt: 0,
  favorite: false,
  dirty: false,
  encoding: 'utf-8',
  eol: '\n',
  sourceUri: sourceUri,
);

final _bytes = Uint8List.fromList([1, 2, 3]);

Future<SaveOutcome> _save(DocumentSaver saver, DocumentRecord r) => saver.save(
  r,
  name: 'a.docx',
  kind: DocumentKind.docx,
  bytes: _bytes,
);

void main() {
  test('a file with a writable source is overwritten, no new copy', () async {
    final storage = _Storage();
    final ws = _Workspace(_record(sourceUri: 'content://docs/orig'));
    final outcome = await _save(DocumentSaver(storage, ws), ws.record);
    expect(outcome.target, SaveTarget.sameFile);
    expect(storage.replaced, ['content://docs/orig']);
    expect(storage.created, isEmpty);
  });

  test('a read-only source asks once, then reuses that file', () async {
    final storage = _Storage(canReplace: false);
    final ws = _Workspace(_record(sourceUri: 'content://whatsapp/item/1'));
    final saver = DocumentSaver(storage, ws);

    final first = await _save(saver, ws.record);
    expect(first.target, SaveTarget.newFile);
    expect(storage.created, hasLength(1));
    expect(ws.record.sourceUri, 'content://docs/new-1');

    // The new file is writable (the fake only refuses the old source).
    final writable = _Storage();
    final second = await _save(DocumentSaver(writable, ws), ws.record);
    expect(second.target, SaveTarget.sameFile);
    expect(writable.replaced, ['content://docs/new-1']);
    expect(writable.created, isEmpty);
  });

  test('a document with no file is created once, then reused', () async {
    final storage = _Storage();
    final ws = _Workspace(_record());
    final first = await _save(DocumentSaver(storage, ws), ws.record);
    expect(first.target, SaveTarget.newFile);
    final second = await _save(DocumentSaver(storage, ws), ws.record);
    expect(second.target, SaveTarget.sameFile);
    expect(storage.created, hasLength(1));
    expect(storage.replaced, ['content://docs/new-1']);
  });

  test('messages tell which of the two happened', () {
    String t(String key) => key;
    final receipt = SaveReceipt(
      name: 'a',
      destination: 'u',
      byteCount: 1,
      sha256: 'x',
      verified: true,
    );
    expect(
      saveOutcomeMessage(t, SaveOutcome(SaveTarget.sameFile, receipt)),
      'savedSameFile',
    );
    expect(
      saveOutcomeMessage(t, SaveOutcome(SaveTarget.newFile, receipt)),
      'savedNewFileFromNowOn',
    );
  });
}
