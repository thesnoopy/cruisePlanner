import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cruiseplanner/models/documents/document_kind.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/persistence/local_files.dart';
import 'package:cruiseplanner/persistence/local_persistence.dart';
import 'package:path/path.dart' as p;

const cruiseKey = 'cruises_json_v3';
const oldKey = 'cruises_json_v1';
const baselineKey = 'cruises_sync_baseline_v3';
const oldBaselineKey = 'cruises_sync_baseline_v1';
const documentKey = 'document_store_v1';
const timestamp = '2025-03-01T12:30:45.123456Z';
const content = [1, 3, 5, 7];

DocumentRecord document(String id, {bool deleted = false}) => DocumentRecord(
  id: id,
  kind: DocumentKind.pdf,
  title: 'Synthetic',
  originalFileName: 'example.pdf',
  mimeType: 'application/pdf',
  fileExtension: 'pdf',
  localRelativePath: 'documents/$id/original.pdf',
  byteSize: content.length,
  contentHash: sha256.convert(content).toString(),
  createdAt: DateTime.parse(timestamp),
  updatedAt: DateTime.parse(timestamp),
  deleted: deleted,
  origin: DocumentOrigin.urlImport,
  sourceUrl: 'https://example.invalid/synthetic',
  sourceHost: 'example.invalid',
  snapshotStatus: DocumentSnapshotStatus.available,
  capturedAtUtc: DateTime.parse(timestamp),
);

Map<String, dynamic> cruise({String title = 'Local'}) => {
  'id': 'root', 'title': title,
  'period': {'start': '2025-05-01', 'end': '2025-05-08'},
  'ship': {'name': 'Synthetic'},
  'documentIds': ['a', 'unknown'],
  'route': [
    {'type': 'port', 'id': 'port', 'portName': 'Bay',
      'date': '2025-05-03', 'documentIds': ['a']},
    {'type': 'sea', 'id': 'sea', 'date': '2025-05-02',
      'documentIds': ['a', 'b'], 'deletedAtUtc': timestamp},
  ],
  'travel': [
    {'type': 'train', 'id': 'train', 'start': '2025-05-01', 'documentIds': ['a']},
  ],
  'excursions': [
    {'id': 'walk', 'title': 'Walk', 'date': '2025-05-03', 'port': 'bay',
      'stops': [{'id': 'stop', 'name': 'View', 'visited': true}],
      'documentIds': ['a'], 'updatedAtUtc': timestamp},
  ],
};

Map<String, Object> legacy() => {
  cruiseKey: jsonEncode([cruise()]),
  baselineKey: jsonEncode([cruise(title: 'Prior')]),
  documentKey: jsonEncode(DocumentRecord.storagePayload([
    document('a'), document('b', deleted: true),
  ])),
};

Future<LegacySnapshot> source() async => LegacySnapshot(legacy(),
    installation: InstallationEvidence.verifiedLegacy);

class Fixture {
  Fixture(this.root);
  final Directory root;

  static Future<Fixture> create() async =>
      Fixture(await Directory.systemTemp.createTemp('cruise-state-'));

  Directory get state => Directory(p.join(root.path, 'state'));
  File technical(String name) => File(p.join(state.path, '$name.json'));
  Directory generation(String id) => Directory(p.join(state.path, id));
  File file(String id, String name) => File(p.join(state.path, id, '$name.json'));
  File original(String id) => File(p.join(root.path, 'documents', id, 'original.pdf'));
  File stage(StagedOriginal item) =>
      File(p.join(root.path, 'cruise-original-staging', '${item.token}.part'));

  Future<void> put(String id, [List<int> bytes = content]) async {
    final path = original(id);
    await path.parent.create(recursive: true);
    await path.writeAsBytes(bytes);
  }

  LocalPersistence open([LocalFiles files = const LocalFiles()]) =>
      LocalPersistence(support: root,
          originalRoot: Directory(p.join(root.path, 'documents')), files: files);

  Future<void> dispose() => root.delete(recursive: true);
}

/// Fail after the selected filesystem mutation, including after a rename
/// succeeded but before its caller could observe success.
class InterruptedFiles extends LocalFiles {
  InterruptedFiles([this.stop]);
  final int? stop;
  final events = <String>[];

  void _after(String event) {
    events.add(event);
    if (events.length == stop) throw const FileSystemException('Interrupted');
  }

  @override
  Future<void> createDirectory(String path) async {
    await super.createDirectory(path);
    _after('mkdir');
  }

  @override
  Future<void> writeNew(String path, Stream<List<int>> bytes) async {
    await super.writeNew(path, bytes);
    _after('flush');
  }

  @override
  Future<void> renameFile(String source, String destination) async {
    await super.renameFile(source, destination);
    _after(p.basename(destination));
  }

  @override
  Future<void> renameDirectory(String source, String destination) async {
    await super.renameDirectory(source, destination);
    _after('rename directory');
  }

  @override
  Future<void> removeFile(String path) async {
    await super.removeFile(path);
    _after('remove file');
  }

  @override
  Future<void> removeEmptyDirectory(String path) async {
    await super.removeEmptyDirectory(path);
    _after('remove directory');
  }
}
