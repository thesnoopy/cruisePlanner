import '../../models/documents/document_cleanup_plan.dart';
import '../../models/documents/document_metadata_reconciliation_result.dart';

class DocumentCleanupPlanningService {
  const DocumentCleanupPlanningService();

  DocumentCleanupPlan planCleanupCandidates(
    DocumentMetadataReconciliationResult reconciliation,
  ) {
    // TB-004: matching tombstones cannot prove retention or cross-device safety.
    return const DocumentCleanupPlan(
      plannedHardDeletes: <PlannedDocumentHardDelete>[],
    );
  }
}
