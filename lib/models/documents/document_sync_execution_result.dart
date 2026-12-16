import 'document_sync_analysis_result.dart';

enum DocumentSyncExecutionAction {
  upload,
  download,
  localFileRecovery,
  localSoftDeletePropagation,
  remoteSoftDeletePropagation,
  cleanupHardDelete,
}

class DocumentSyncExecutionFailure {
  const DocumentSyncExecutionFailure({
    required this.documentId,
    required this.action,
    required this.errorMessage,
    this.invalidatesPlan = false,
  });

  final String documentId;
  final DocumentSyncExecutionAction action;
  final String errorMessage;
  final bool invalidatesPlan;
}

class DocumentSyncExecutionResult {
  const DocumentSyncExecutionResult({
    required this.analysis,
    required this.analysisErrorMessage,
    required this.completedUploadDocumentIds,
    required this.completedDownloadDocumentIds,
    required this.completedLocalFileRecoveryDocumentIds,
    required this.completedLocalSoftDeleteDocumentIds,
    required this.completedRemoteSoftDeleteDocumentIds,
    required this.completedHardDeleteDocumentIds,
    required this.failures,
  });

  final DocumentSyncAnalysisResult? analysis;
  final String? analysisErrorMessage;
  final List<String> completedUploadDocumentIds;
  final List<String> completedDownloadDocumentIds;
  final List<String> completedLocalFileRecoveryDocumentIds;
  final List<String> completedLocalSoftDeleteDocumentIds;
  final List<String> completedRemoteSoftDeleteDocumentIds;
  final List<String> completedHardDeleteDocumentIds;
  final List<DocumentSyncExecutionFailure> failures;

  bool get hasAnalysisError => analysisErrorMessage != null;

  bool get hasFailures => hasAnalysisError || failures.isNotEmpty;

  bool get planInvalidated => failures.any((failure) => failure.invalidatesPlan);

  bool get hasSuccessfulActions =>
      completedUploadDocumentIds.isNotEmpty ||
      completedDownloadDocumentIds.isNotEmpty ||
      completedLocalFileRecoveryDocumentIds.isNotEmpty ||
      completedLocalSoftDeleteDocumentIds.isNotEmpty ||
      completedRemoteSoftDeleteDocumentIds.isNotEmpty ||
      completedHardDeleteDocumentIds.isNotEmpty;
}
