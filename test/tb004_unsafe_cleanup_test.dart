import 'dart:convert';
import 'dart:io';

import 'package:cruiseplanner/models/cruise.dart';
import 'package:cruiseplanner/models/documents/document_cleanup_plan.dart';
import 'package:cruiseplanner/models/documents/document_kind.dart';
import 'package:cruiseplanner/models/documents/document_record.dart';
import 'package:cruiseplanner/models/documents/document_sync_analysis_result.dart';
import 'package:cruiseplanner/models/documents/document_sync_execution_result.dart';
import 'package:cruiseplanner/models/period.dart';
import 'package:cruiseplanner/models/ship.dart';
import 'package:cruiseplanner/services/documents/document_file_store.dart';
import 'package:cruiseplanner/services/documents/document_reference_cleanup_service.dart';
import 'package:cruiseplanner/services/documents/document_remote_store.dart';
import 'package:cruiseplanner/services/documents/document_sync_execution_service.dart';
import 'package:cruiseplanner/services/documents/document_sync_orchestration_service.dart';
import 'package:cruiseplanner/store/cruise_store.dart';
import 'package:cruiseplanner/store/document_store.dart';
import 'package:cruiseplanner/sync/cruise_persistence_migration.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _id = 'tb004';
const _path = 'documents/$_id/original.txt';
final _bytes = utf8.encode('Synthetic TB-004 original');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LocalMetadataSpy local;
  late _LocalFileSpy files;
  late _RemoteSpy remote;
  late DocumentRecord tombstone;
  late CruiseStore cruises;
  late DocumentReferenceCleanupService references;
  late List<String> attempts;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    cruises = CruiseStore();
    addTearDown(cruises.dispose);
    attempts = <String>[];
    local = _LocalMetadataSpy(attempts);
    references = DocumentReferenceCleanupService(
      cruiseStore: cruises,
      documentStore: local,
    );
    final directory = await Directory.current.createTemp('tb004-');
    addTearDown(() async {
      await directory.delete(recursive: true);
    });
    final original = File('${directory.path}/original.txt');
    await original.writeAsBytes(_bytes);
    files = _LocalFileSpy(original, attempts);
    tombstone = DocumentRecord(
      id: _id,
      kind: DocumentKind.unknown,
      title: 'Synthetic document',
      originalFileName: 'original.txt',
      mimeType: 'text/plain',
      fileExtension: 'txt',
      localRelativePath: _path,
      byteSize: _bytes.length,
      contentHash: sha256.convert(_bytes).toString(),
      createdAt: DateTime.utc(2020),
      updatedAt: DateTime.utc(2021),
      deleted: true,
    );
    await local.saveDocument(tombstone);
    remote = _RemoteSpy(tombstone, attempts);
  });

  Future<void> linkOwner() async {
    final owner = Cruise(
      id: 'owner',
      title: 'Synthetic cruise',
      ship: const Ship(name: 'Test ship'),
      period: Period(start: DateTime.utc(2026), end: DateTime.utc(2026, 1, 7)),
      documentIds: const [_id],
    );
    // Seed a concurrent writer's committed link without scheduling auto-sync.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'cruises_json_v3',
      jsonEncode(cruiseStoragePayload([owner])),
    );
    expect(await references.countDocumentReferences(_id), 1);
    expect(cruises.activeCruises.single.documentIds, [_id]);
  }

  DocumentSyncExecutionService executor({
    DocumentSyncOrchestrationService? orchestration,
  }) => DocumentSyncExecutionService(
    documentStore: local,
    documentFileStore: files,
    remoteStore: remote,
    orchestrationService: orchestration,
  );

  Future<void> expectPreserved(
    DocumentRecord expected, {
    List<String>? completed,
  }) async {
    final original = files.original;
    final bytes = await original.exists() ? await original.readAsBytes() : null;
    final stored = await local.getDocumentById(_id);
    // Report all four effects together, even if the first delete succeeded.
    expect(
      <String, Object?>{
        'removal attempts': attempts,
        'completed hard deletes': ?completed,
        'remote bytes': remote.bytes,
        'remote metadata': remote.records.map((r) => r.id).toList(),
        'local bytes': bytes,
        'local metadata': stored?.id,
      },
      <String, Object?>{
        'removal attempts': [],
        if (completed != null) 'completed hard deletes': [],
        'remote bytes': _bytes,
        'remote metadata': [_id],
        'local bytes': _bytes,
        'local metadata': _id,
      },
      reason: completed == null
          ? 'Invalid fixture before execution.'
          : 'TB-004: irreversible cleanup must stay disabled.',
    );
    expect(stored?.toJson(), expected.toJson());
    expect(remote.records.single.toJson(), expected.toJson());
    final visible = await local.loadDocuments();
    expect(visible.map((r) => r.id), expected.deleted ? <String>[] : [_id]);
  }

  test('control: full sync propagates only a soft delete', () async {
    remote.records = [tombstone.copyWith(deleted: false)];
    final result = await executor().executeFullSync();
    expect(result.analysisErrorMessage, isNull);
    expect(result.failures, isEmpty);
    expect(result.completedRemoteSoftDeleteDocumentIds, [_id]);
    await expectPreserved(
      tombstone,
      completed: result.completedHardDeleteDocumentIds,
    );
  });

  for (final fullSync in [true, false]) {
    group(fullSync ? 'TB-004 full sync' : 'TB-004 standalone phase 6', () {
      Future<void> runCleanup(
        DocumentRecord expected, {
        DocumentSyncOrchestrationService? orchestration,
      }) async {
        await expectPreserved(expected);
        final service = executor(orchestration: orchestration);
        final DocumentSyncExecutionResult cleanup;
        if (fullSync) {
          final result = await service.executeFullSync();
          expect(result.analysisErrorMessage, isNull);
          expect(result.failures, isEmpty);
          expect(result.phase6Result, isNotNull);
          cleanup = result.phase6Result!;
        } else {
          cleanup = await service.executePhase6Cleanup();
        }
        expect(cleanup.analysisErrorMessage, isNull);
        expect(cleanup.failures, isEmpty);
        final match = cleanup.analysis!.metadataReconciliation.both.single;
        expect(match.localRecord.toJson(), tombstone.toJson());
        expect(match.remoteRecord.toJson(), tombstone.toJson());
        await expectPreserved(
          expected,
          completed: cleanup.completedHardDeleteDocumentIds,
        );
      }

      test('protects a live owner despite two deletion flags', () async {
        await linkOwner();
        await runCleanup(tombstone);
      });

      test('protects a restore and relink after planning', () async {
        expect(await references.countDocumentReferences(_id), 0);
        final snapshot = await DocumentSyncOrchestrationService(
          documentStore: local,
          documentFileStore: files,
          remoteStore: remote,
        ).analyze();
        final stale = _FrozenCleanup(snapshot);

        expect(await local.restoreDocument(_id), isTrue);
        final restored = (await local.getDocumentById(_id))!;
        expect(restored.deleted, isFalse);
        await remote.writeDocuments([restored]);
        await linkOwner();
        await runCleanup(restored, orchestration: stale);
      });

      test('keeps unreferenced tombstones without safety proof', () async {
        // updatedAt proves neither retention nor cross-device safety.
        expect(await references.countDocumentReferences(_id), 0);
        await runCleanup(tombstone);
      });
    });
  }
}

class _FrozenCleanup extends Fake implements DocumentSyncOrchestrationService {
  _FrozenCleanup(DocumentSyncAnalysisResult analysis)
    : snapshot = _freeze(analysis);

  final DocumentSyncAnalysisResult snapshot;

  @override
  Future<DocumentSyncAnalysisResult> analyze() async => snapshot;

  static DocumentSyncAnalysisResult _freeze(DocumentSyncAnalysisResult snapshot) {
    if (snapshot.cleanupPlan.hasCandidates) return snapshot;

    // Keep exercising the executor with a legacy candidate after planner shutdown.
    final match = snapshot.metadataReconciliation.both.single;
    return DocumentSyncAnalysisResult(
      metadataReconciliation: snapshot.metadataReconciliation,
      syncPlan: snapshot.syncPlan,
      localFileRecoveryPlan: snapshot.localFileRecoveryPlan,
      deletePropagationPlan: snapshot.deletePropagationPlan,
      cleanupPlan: DocumentCleanupPlan(
        plannedHardDeletes: [
          PlannedDocumentHardDelete(
            documentId: match.documentId,
            localRecord: match.localRecord,
            remoteRecord: match.remoteRecord,
          ),
        ],
      ),
    );
  }
}

class _LocalMetadataSpy extends DocumentStore {
  _LocalMetadataSpy(this.attempts);

  final List<String> attempts;

  @override
  Future<bool> removeDocumentMetadata(String id) {
    attempts.add('local metadata $id');
    return super.removeDocumentMetadata(id);
  }
}

class _LocalFileSpy extends Fake implements DocumentFileStore {
  _LocalFileSpy(this.original, this.attempts);

  final File original;
  final List<String> attempts;

  @override
  Future<bool> fileExists(String relativePath) async =>
      relativePath == _path && await original.exists();

  @override
  Future<bool> deleteFile(String relativePath) async {
    attempts.add('local file $relativePath');
    if (!await fileExists(relativePath)) return false;
    await original.delete();
    return true;
  }
}

class _RemoteSpy extends Fake implements DocumentRemoteStore {
  _RemoteSpy(DocumentRecord record, this.attempts) : records = [record];

  final List<String> attempts;
  List<DocumentRecord> records;
  List<int>? bytes = List.of(_bytes);

  @override
  Future<List<DocumentRecord>> readDocuments() async =>
      List.unmodifiable(records);

  @override
  Future<void> deleteDocumentFile(DocumentRecord document) async {
    attempts.add('remote file ${document.id}');
    if (document.id == _id) bytes = null;
  }

  @override
  Future<void> writeDocuments(List<DocumentRecord> documents) async {
    for (final record in records) {
      if (!documents.any((next) => next.id == record.id)) {
        attempts.add('remote metadata ${record.id}');
      }
    }
    records = List.of(documents);
  }
}
