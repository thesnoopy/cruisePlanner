import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart' show mapEquals;

import '../../models/documents/document_full_sync_execution_result.dart';
import '../../models/documents/document_record.dart';
import '../../models/documents/document_sync_analysis_result.dart';
import '../../models/documents/document_sync_execution_result.dart';
import '../../settings/webdav_settings.dart';
import '../../store/document_store.dart';
import '../../sync/app_sync_progress.dart';
import 'document_file_store.dart';
import 'document_remote_store.dart';
import 'document_sync_orchestration_service.dart';

class DocumentSyncExecutionService {
  DocumentSyncExecutionService({
    DocumentStore? documentStore,
    DocumentFileStore? documentFileStore,
    required DocumentRemoteStore remoteStore,
    DocumentSyncOrchestrationService? orchestrationService,
    AppSyncProgressCallback? onProgress,
  })  : _documentStore = documentStore ?? DocumentStore(),
        _documentFileStore = documentFileStore ?? DocumentFileStore(),
        _remoteStore = remoteStore,
        _orchestrationService =
            orchestrationService ??
            DocumentSyncOrchestrationService(
              documentStore: documentStore,
              documentFileStore: documentFileStore,
              remoteStore: remoteStore,
            ),
        _onProgress = onProgress;

  factory DocumentSyncExecutionService.fromSettings({
    DocumentStore? documentStore,
    DocumentFileStore? documentFileStore,
    required WebDavSettings settings,
    DocumentSyncOrchestrationService? orchestrationService,
    AppSyncProgressCallback? onProgress,
  }) {
    final remoteStore = DocumentRemoteStore(settings);
    return DocumentSyncExecutionService(
      documentStore: documentStore,
      documentFileStore: documentFileStore,
      remoteStore: remoteStore,
      orchestrationService: orchestrationService,
      onProgress: onProgress,
    );
  }

  final DocumentStore _documentStore;
  final DocumentFileStore _documentFileStore;
  final DocumentRemoteStore _remoteStore;
  final DocumentSyncOrchestrationService _orchestrationService;
  final AppSyncProgressCallback? _onProgress;

  Future<DocumentFullSyncExecutionResult> executeFullSync() async {
    try {
      _emitProgress(AppSyncProgress.documentMetadataAnalysis());
      final analysis = await _orchestrationService.analyze();
      final phase3Result = await _executeAnalyzedPhase3Actions(analysis);
      DocumentSyncExecutionResult? phase4Result;
      DocumentSyncExecutionResult? phase5Result;
      DocumentSyncExecutionResult? phase6Result;
      if (!phase3Result.planInvalidated) {
        phase4Result = await _executeAnalyzedPhase4LocalFileRecoveries(analysis);
        phase5Result = await _executeAnalyzedPhase5SoftDeletePropagations(
          analysis,
          phase3Result.completedUploadDocumentIds.toSet(),
        );
        if (!phase5Result.planInvalidated) {
          phase6Result = await _executeAnalyzedPhase6Cleanup(analysis);
        }
      }

      return DocumentFullSyncExecutionResult(
        analysis: analysis,
        analysisErrorMessage: null,
        executedPhases: List<DocumentSyncExecutionPhase>.unmodifiable([
          DocumentSyncExecutionPhase.phase3UploadDownload,
          if (phase4Result != null)
            DocumentSyncExecutionPhase.phase4LocalFileRecovery,
          if (phase5Result != null)
            DocumentSyncExecutionPhase.phase5SoftDeletePropagation,
          if (phase6Result != null)
            DocumentSyncExecutionPhase.phase6CleanupHardDelete,
        ]),
        phase3Result: phase3Result,
        phase4Result: phase4Result,
        phase5Result: phase5Result,
        phase6Result: phase6Result,
      );
    } catch (error) {
      return DocumentFullSyncExecutionResult(
        analysis: null,
        analysisErrorMessage: error.toString(),
        executedPhases: const <DocumentSyncExecutionPhase>[],
        phase3Result: null,
        phase4Result: null,
        phase5Result: null,
        phase6Result: null,
      );
    }
  }

  Future<DocumentSyncExecutionResult> executePhase3Actions() async {
    try {
      _emitProgress(AppSyncProgress.documentMetadataAnalysis());
      final analysis = await _orchestrationService.analyze();
      return _executeAnalyzedPhase3Actions(analysis);
    } catch (error) {
      return DocumentSyncExecutionResult(
        analysis: null,
        analysisErrorMessage: error.toString(),
        completedUploadDocumentIds: const <String>[],
        completedDownloadDocumentIds: const <String>[],
        completedLocalFileRecoveryDocumentIds: const <String>[],
        completedLocalSoftDeleteDocumentIds: const <String>[],
        completedRemoteSoftDeleteDocumentIds: const <String>[],
        completedHardDeleteDocumentIds: const <String>[],
        failures: const <DocumentSyncExecutionFailure>[],
      );
    }
  }

  Future<DocumentSyncExecutionResult> executePhase4LocalFileRecoveries() async {
    try {
      _emitProgress(AppSyncProgress.documentMetadataAnalysis());
      final analysis = await _orchestrationService.analyze();
      return _executeAnalyzedPhase4LocalFileRecoveries(analysis);
    } catch (error) {
      return DocumentSyncExecutionResult(
        analysis: null,
        analysisErrorMessage: error.toString(),
        completedUploadDocumentIds: const <String>[],
        completedDownloadDocumentIds: const <String>[],
        completedLocalFileRecoveryDocumentIds: const <String>[],
        completedLocalSoftDeleteDocumentIds: const <String>[],
        completedRemoteSoftDeleteDocumentIds: const <String>[],
        completedHardDeleteDocumentIds: const <String>[],
        failures: const <DocumentSyncExecutionFailure>[],
      );
    }
  }

  Future<DocumentSyncExecutionResult> executePhase6Cleanup() async {
    try {
      _emitProgress(AppSyncProgress.documentMetadataAnalysis());
      final analysis = await _orchestrationService.analyze();
      return _executeAnalyzedPhase6Cleanup(analysis);
    } catch (error) {
      return DocumentSyncExecutionResult(
        analysis: null,
        analysisErrorMessage: error.toString(),
        completedUploadDocumentIds: const <String>[],
        completedDownloadDocumentIds: const <String>[],
        completedLocalFileRecoveryDocumentIds: const <String>[],
        completedLocalSoftDeleteDocumentIds: const <String>[],
        completedRemoteSoftDeleteDocumentIds: const <String>[],
        completedHardDeleteDocumentIds: const <String>[],
        failures: const <DocumentSyncExecutionFailure>[],
      );
    }
  }

  Future<DocumentSyncExecutionResult> _executeAnalyzedPhase3Actions(
    DocumentSyncAnalysisResult analysis,
  ) async {
    _emitProgress(
      AppSyncProgress.documentUploads(
        totalItems: analysis.syncPlan.uploads.length,
      ),
    );
    final completedUploadDocumentIds = <String>[];
    final completedDownloadDocumentIds = <String>[];
    final failures = <DocumentSyncExecutionFailure>[];
    await _executeUploads(
      analysis: analysis,
      completedUploadDocumentIds: completedUploadDocumentIds,
      failures: failures,
    );
    if (!failures.any((failure) => failure.invalidatesPlan)) {
      _emitProgress(
        AppSyncProgress.documentDownloads(
          totalItems: analysis.syncPlan.downloads.length,
        ),
      );
      await _executeDownloads(
        analysis: analysis,
        completedDownloadDocumentIds: completedDownloadDocumentIds,
        failures: failures,
      );
    }

    return DocumentSyncExecutionResult(
      analysis: analysis,
      analysisErrorMessage: null,
      completedUploadDocumentIds: List<String>.unmodifiable(
        completedUploadDocumentIds,
      ),
      completedDownloadDocumentIds: List<String>.unmodifiable(
        completedDownloadDocumentIds,
      ),
      completedLocalFileRecoveryDocumentIds: const <String>[],
      completedLocalSoftDeleteDocumentIds: const <String>[],
      completedRemoteSoftDeleteDocumentIds: const <String>[],
      completedHardDeleteDocumentIds: const <String>[],
      failures: List<DocumentSyncExecutionFailure>.unmodifiable(failures),
    );
  }

  Future<DocumentSyncExecutionResult> _executeAnalyzedPhase4LocalFileRecoveries(
    DocumentSyncAnalysisResult analysis,
  ) async {
    _emitProgress(
      AppSyncProgress.localDocumentRecovery(
        totalItems: analysis.localFileRecoveryPlan.recoveries.length,
      ),
    );
    final completedLocalFileRecoveryDocumentIds = <String>[];
    final failures = <DocumentSyncExecutionFailure>[];
    await _executeLocalFileRecoveries(
      analysis: analysis,
      completedLocalFileRecoveryDocumentIds:
          completedLocalFileRecoveryDocumentIds,
      failures: failures,
    );

    return DocumentSyncExecutionResult(
      analysis: analysis,
      analysisErrorMessage: null,
      completedUploadDocumentIds: const <String>[],
      completedDownloadDocumentIds: const <String>[],
      completedLocalFileRecoveryDocumentIds: List<String>.unmodifiable(
        completedLocalFileRecoveryDocumentIds,
      ),
      completedLocalSoftDeleteDocumentIds: const <String>[],
      completedRemoteSoftDeleteDocumentIds: const <String>[],
      completedHardDeleteDocumentIds: const <String>[],
      failures: List<DocumentSyncExecutionFailure>.unmodifiable(failures),
    );
  }

  Future<DocumentSyncExecutionResult>
  _executeAnalyzedPhase5SoftDeletePropagations(
    DocumentSyncAnalysisResult analysis,
    Set<String> completedUploads,
  ) async {
    _emitProgress(
      AppSyncProgress.deletionPropagation(
        totalItems:
            analysis.deletePropagationPlan.plannedLocalSoftDeletes.length +
            analysis.deletePropagationPlan.plannedRemoteSoftDeletes.length,
      ),
    );
    final completedLocalSoftDeleteDocumentIds = <String>[];
    final completedRemoteSoftDeleteDocumentIds = <String>[];
    final failures = <DocumentSyncExecutionFailure>[];

    await _executeLocalSoftDeletePropagations(
      analysis: analysis,
      completedLocalSoftDeleteDocumentIds: completedLocalSoftDeleteDocumentIds,
      failures: failures,
    );
    await _executeRemoteSoftDeletePropagations(
      analysis: analysis,
      completedUploads: completedUploads,
      completedRemoteSoftDeleteDocumentIds: completedRemoteSoftDeleteDocumentIds,
      failures: failures,
    );

    return DocumentSyncExecutionResult(
      analysis: analysis,
      analysisErrorMessage: null,
      completedUploadDocumentIds: const <String>[],
      completedDownloadDocumentIds: const <String>[],
      completedLocalFileRecoveryDocumentIds: const <String>[],
      completedLocalSoftDeleteDocumentIds: List<String>.unmodifiable(
        completedLocalSoftDeleteDocumentIds,
      ),
      completedRemoteSoftDeleteDocumentIds: List<String>.unmodifiable(
        completedRemoteSoftDeleteDocumentIds,
      ),
      completedHardDeleteDocumentIds: const <String>[],
      failures: List<DocumentSyncExecutionFailure>.unmodifiable(failures),
    );
  }

  Future<DocumentSyncExecutionResult> _executeAnalyzedPhase6Cleanup(
    DocumentSyncAnalysisResult analysis,
  ) async {
    // TB-004: keep phase 6 non-destructive even for stale or injected plans.
    final deferredCount = analysis.cleanupPlan.plannedHardDeletes.length;
    if (deferredCount > 0) {
      developer.log(
        'Physical document cleanup disabled (deferred=$deferredCount).',
        name: 'DocumentSyncExecutionService',
      );
    }
    _emitProgress(AppSyncProgress.cleanup(totalItems: 0));

    return DocumentSyncExecutionResult(
      analysis: analysis,
      analysisErrorMessage: null,
      completedUploadDocumentIds: const <String>[],
      completedDownloadDocumentIds: const <String>[],
      completedLocalFileRecoveryDocumentIds: const <String>[],
      completedLocalSoftDeleteDocumentIds: const <String>[],
      completedRemoteSoftDeleteDocumentIds: const <String>[],
      completedHardDeleteDocumentIds: const <String>[],
      failures: const <DocumentSyncExecutionFailure>[],
    );
  }

  Future<void> _executeUploads({
    required DocumentSyncAnalysisResult analysis,
    required List<String> completedUploadDocumentIds,
    required List<DocumentSyncExecutionFailure> failures,
  }) async {
    if (analysis.syncPlan.uploads.isEmpty) {
      return;
    }

    final remoteMetadataById = await _loadRemoteMetadataById(
      analysis: analysis,
      action: DocumentSyncExecutionAction.upload,
      documentIds: analysis.syncPlan.uploads.map((upload) => upload.documentId),
      failures: failures,
    );
    if (remoteMetadataById == null) {
      return;
    }

    final successfullyUploadedRecords = <DocumentRecord>[];

    for (final upload in analysis.syncPlan.uploads) {
      try {
        final localFile = await _documentFileStore.resolveAbsoluteFile(
          upload.localRecord.localRelativePath,
        );
        await _remoteStore.uploadDocumentFile(
          document: upload.localRecord,
          localFile: localFile,
        );
        successfullyUploadedRecords.add(upload.localRecord);
      } catch (error) {
        failures.add(
          DocumentSyncExecutionFailure(
            documentId: upload.documentId,
            action: DocumentSyncExecutionAction.upload,
            errorMessage: error.toString(),
          ),
        );
      }
    }

    if (successfullyUploadedRecords.isEmpty) {
      return;
    }

    for (final document in successfullyUploadedRecords) {
      remoteMetadataById[document.id] = document;
    }

    try {
      await _remoteStore.writeDocuments(_sortDocuments(remoteMetadataById.values));
      completedUploadDocumentIds.addAll(
        successfullyUploadedRecords.map((document) => document.id),
      );
    } catch (error) {
      _addCommitFailures(
        documentIds: successfullyUploadedRecords.map((document) => document.id),
        action: DocumentSyncExecutionAction.upload,
        errorMessage: error.toString(),
        failures: failures,
      );
    }
  }

  Future<void> _executeDownloads({
    required DocumentSyncAnalysisResult analysis,
    required List<String> completedDownloadDocumentIds,
    required List<DocumentSyncExecutionFailure> failures,
  }) async {
    if (analysis.syncPlan.downloads.isEmpty) {
      return;
    }

    final successfullyDownloadedRecords = <DocumentRecord>[];

    for (final download in analysis.syncPlan.downloads) {
      try {
        final destinationFile = await _documentFileStore.resolveAbsoluteFile(
          download.remoteRecord.localRelativePath,
        );
        await _remoteStore.downloadDocumentFile(
          document: download.remoteRecord,
          destinationFile: destinationFile,
        );
        successfullyDownloadedRecords.add(download.remoteRecord);
      } catch (error) {
        failures.add(
          DocumentSyncExecutionFailure(
            documentId: download.documentId,
            action: DocumentSyncExecutionAction.download,
            errorMessage: error.toString(),
          ),
        );
      }
    }

    if (successfullyDownloadedRecords.isEmpty) {
      return;
    }

    try {
      await _documentStore.saveDocuments(successfullyDownloadedRecords);
      completedDownloadDocumentIds.addAll(
        successfullyDownloadedRecords.map((document) => document.id),
      );
    } catch (error) {
      _addCommitFailures(
        documentIds: successfullyDownloadedRecords.map((document) => document.id),
        action: DocumentSyncExecutionAction.download,
        errorMessage: error.toString(),
        failures: failures,
      );
    }
  }

  Future<void> _executeLocalFileRecoveries({
    required DocumentSyncAnalysisResult analysis,
    required List<String> completedLocalFileRecoveryDocumentIds,
    required List<DocumentSyncExecutionFailure> failures,
  }) async {
    if (analysis.localFileRecoveryPlan.recoveries.isEmpty) {
      return;
    }

    for (final recovery in analysis.localFileRecoveryPlan.recoveries) {
      try {
        final destinationFile = await _documentFileStore.resolveAbsoluteFile(
          recovery.localRecord.localRelativePath,
        );
        await _remoteStore.downloadDocumentFile(
          document: recovery.remoteRecord,
          destinationFile: destinationFile,
        );

        if (!await destinationFile.exists()) {
          throw FileSystemException(
            'Document file was not restored.',
            destinationFile.path,
          );
        }

        completedLocalFileRecoveryDocumentIds.add(recovery.documentId);
      } catch (error) {
        failures.add(
          DocumentSyncExecutionFailure(
            documentId: recovery.documentId,
            action: DocumentSyncExecutionAction.localFileRecovery,
            errorMessage: error.toString(),
          ),
        );
      }
    }
  }

  Future<void> _executeLocalSoftDeletePropagations({
    required DocumentSyncAnalysisResult analysis,
    required List<String> completedLocalSoftDeleteDocumentIds,
    required List<DocumentSyncExecutionFailure> failures,
  }) async {
    if (analysis.deletePropagationPlan.plannedLocalSoftDeletes.isEmpty) {
      return;
    }

    for (final localSoftDelete
        in analysis.deletePropagationPlan.plannedLocalSoftDeletes) {
      try {
        await _documentStore.saveDocument(localSoftDelete.remoteRecord);
        completedLocalSoftDeleteDocumentIds.add(localSoftDelete.documentId);
      } catch (error) {
        failures.add(
          DocumentSyncExecutionFailure(
            documentId: localSoftDelete.documentId,
            action: DocumentSyncExecutionAction.localSoftDeletePropagation,
            errorMessage: error.toString(),
          ),
        );
      }
    }
  }

  Future<void> _executeRemoteSoftDeletePropagations({
    required DocumentSyncAnalysisResult analysis,
    required Set<String> completedUploads,
    required List<String> completedRemoteSoftDeleteDocumentIds,
    required List<DocumentSyncExecutionFailure> failures,
  }) async {
    if (analysis.deletePropagationPlan.plannedRemoteSoftDeletes.isEmpty) {
      return;
    }

    final remoteMetadataById = await _loadRemoteMetadataById(
      analysis: analysis,
      action: DocumentSyncExecutionAction.remoteSoftDeletePropagation,
      committedUploads: analysis.metadataReconciliation.localOnly.where(
        (record) => completedUploads.contains(record.id),
      ),
      documentIds: analysis.deletePropagationPlan.plannedRemoteSoftDeletes.map(
        (softDelete) => softDelete.documentId,
      ),
      failures: failures,
    );
    if (remoteMetadataById == null) {
      return;
    }

    for (final remoteSoftDelete
        in analysis.deletePropagationPlan.plannedRemoteSoftDeletes) {
      remoteMetadataById[remoteSoftDelete.documentId] =
          remoteSoftDelete.localRecord;

      try {
        await _remoteStore.writeDocuments(
          _sortDocuments(remoteMetadataById.values),
        );
        completedRemoteSoftDeleteDocumentIds.add(remoteSoftDelete.documentId);
      } catch (error) {
        remoteMetadataById[remoteSoftDelete.documentId] =
            remoteSoftDelete.remoteRecord;
        failures.add(
          DocumentSyncExecutionFailure(
            documentId: remoteSoftDelete.documentId,
            action: DocumentSyncExecutionAction.remoteSoftDeletePropagation,
            errorMessage: error.toString(),
          ),
        );
      }
    }
  }

  Future<Map<String, DocumentRecord>?> _loadRemoteMetadataById({
    required DocumentSyncAnalysisResult analysis,
    required DocumentSyncExecutionAction action,
    required Iterable<String> documentIds,
    Iterable<DocumentRecord> committedUploads = const [],
    required List<DocumentSyncExecutionFailure> failures,
  }) async {
    try {
      final remoteDocuments = await _remoteStore.readDocuments();
      final previous = analysis.metadataReconciliation;
      if ((remoteDocuments != null) != previous.remoteMetadataPresent) {
        throw StateError('Remote document metadata presence changed.');
      }
      if (remoteDocuments == null) return <String, DocumentRecord>{};

      final current = {
        for (final document in remoteDocuments) document.id: document,
      };
      // Retain unrelated additions, but protect analyzed records and any
      // metadata we already committed in phase 3 of this same run.
      final known = previous.remoteOnly
          .followedBy(previous.both.map((match) => match.remoteRecord))
          .followedBy(committedUploads);
      final changed = known.any(
        (record) => !mapEquals(record.toJson(), current[record.id]?.toJson()),
      );
      if (changed ||
          (action == DocumentSyncExecutionAction.upload &&
              documentIds.any(current.containsKey))) {
        throw StateError('Remote document metadata changed since analysis.');
      }
      return current;
    } catch (error) {
      _addCommitFailures(
        documentIds: documentIds,
        action: action,
        errorMessage: error.toString(),
        failures: failures,
        invalidatesPlan: true,
      );
      return null;
    }
  }

  void _addCommitFailures({
    required Iterable<String> documentIds,
    required DocumentSyncExecutionAction action,
    required String errorMessage,
    required List<DocumentSyncExecutionFailure> failures,
    bool invalidatesPlan = false,
  }) {
    for (final documentId in documentIds) {
      failures.add(
        DocumentSyncExecutionFailure(
          documentId: documentId,
          action: action,
          errorMessage: errorMessage,
          invalidatesPlan: invalidatesPlan,
        ),
      );
    }
  }

  List<DocumentRecord> _sortDocuments(Iterable<DocumentRecord> documents) {
    final sorted = documents.toList(growable: false)
      ..sort((left, right) {
        final updatedAtComparison = right.updatedAt.compareTo(left.updatedAt);
        if (updatedAtComparison != 0) {
          return updatedAtComparison;
        }

        return left.id.compareTo(right.id);
      });
    return List<DocumentRecord>.unmodifiable(sorted);
  }

  void _emitProgress(AppSyncProgress progress) {
    _onProgress?.call(progress);
  }
}
