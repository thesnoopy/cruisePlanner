# Documents, linking, and lifecycle

## Evidence boundary

This describes source paths inspected statically. No file import, cleanup, remote operation, or runtime recovery was executed. [AGENTS.md](../../AGENTS.md) defines mandatory restrictions; [technical backlog](../technical-backlog.md) records investigation needs without authorizing fixes.

## Existing implementation: responsibilities and storage

| Source | Responsibility |
| --- | --- |
| [document_record.dart](../../lib/models/documents/document_record.dart) / `DocumentRecord` | ID, kind, title, original filename, MIME type, extension, relative path, byte size, content hash, creation/update timestamps, deletion flag, and optional URL provenance/snapshot fields. |
| [document_store.dart](../../lib/store/document_store.dart) / `DocumentStore` | Local metadata in SharedPreferences `document_store_v1`, keyed by ID in memory and serialized as `{records: [...]}`. Supports save, hash lookup, soft delete, restore, and metadata removal. |
| [document_file_store.dart](../../lib/services/documents/document_file_store.dart) / `DocumentFileStore` | Local file creation/copy/resolution, SHA-256 hashing, existence checks, and deletion. Relative paths are `documents/<documentId>/original.<ext>` under the application documents directory. |
| [document_remote_store.dart](../../lib/services/documents/document_remote_store.dart) / `DocumentRemoteStore` | WebDAV metadata and file operations. Under the document base: `documents/metadata/documents.json` and `documents/files/<documentId>/original.<ext>`. |
| [document_import_service.dart](../../lib/services/documents/document_import_service.dart) / `DocumentImportService` | File/byte import, metadata construction, and content-hash deduplication through the local stores. |
| [document_attachment_service.dart](../../lib/services/documents/document_attachment_service.dart) / `DocumentAttachmentService` | Owner lookups, linking/unlinking, document resolution, and reference-cleanup delegation. |
| [document_open_service.dart](../../lib/services/documents/document_open_service.dart) / `DocumentOpenService` | Local opening via `open_filex` and source-URL launching. |

`AppSyncService._documentSyncSettings()` derives the document base from the parent directory of the configured cruise JSON file. Document metadata and cruise JSON remain separate persisted collections, with owner-side IDs connecting them.

## Existing implementation: all five owner types

| Owner | Owner model | Section service under `lib/services/documents/` |
| --- | --- | --- |
| Cruise | `Cruise.documentIds` | `cruise_document_section_service.dart` / `CruiseDocumentSectionService` |
| Excursion | `Excursion.documentIds` | `excursion_document_section_service.dart` / `ExcursionDocumentSectionService` |
| Travel item | `TravelItem.documentIds` | `travel_document_section_service.dart` / `TravelDocumentSectionService` |
| Port call | `PortCallItem.documentIds` | `port_call_document_section_service.dart` / `PortCallDocumentSectionService` |
| Sea day | `SeaDayItem.documentIds` | `sea_day_document_section_service.dart` / `SeaDayDocumentSectionService` |

Corresponding widgets under `lib/widgets/documents/` load linked/available records, delegate importing/attaching/detaching, and refresh after actions. `DocumentIds` normalizes lists and implements `appendUnique`/removal. Documents are not restricted to one owner or one attachment per cruise.

`DocumentImportService.importFileIfNeeded()` hashes incoming content before creating a UUID and copying a new file. `createStoredDocumentIfNeeded()` handles supplied bytes, including URL snapshots/link documents, through the same metadata/file authorities. An existing active hash can be reused; owner services distinguish imported-and-linked, existing-linked, and already-linked outcomes. File-picker selection limits apply to an individual selection, not the owner's total link count.

## Existing implementation: unlink and deletion

[DocumentAttachmentService](../../lib/services/documents/document_attachment_service.dart#L63) reloads cruise persistence before owner operations. Only direct cruise detach checks for a final reference after unlinking through [DocumentReferenceCleanupService](../../lib/services/documents/document_reference_cleanup_service.dart). Excursion, TravelItem, PortCall and SeaDay currently perform that check after attachment and return after saving a detach without the check.

`countDocumentReferences()` examines owner IDs across cruises, excursions, travel, port calls, and sea days. `softDeleteDocumentsIfUnreferenced()` marks a document deleted only when that reference check finds none. Store entity-delete methods collect affected document IDs and invoke this service. Counting includes retained child links under deleted cruises. This can prevent a final active unlink from producing a soft delete (TB-017).

`DocumentStore.deleteDocumentSoft()` sets `deleted` and updates the metadata timestamp. It does not immediately remove the file. `restoreDocument()` and `removeDocumentMetadata()` are separate operations. File content is treated as an imported immutable artifact; existing metadata/lifecycle operations still mutate records.

## Existing implementation: document sync phases

[DocumentSyncOrchestrationService.analyze()](../../lib/services/documents/document_sync_orchestration_service.dart) combines metadata reconciliation and separate planning services. [DocumentSyncExecutionService.executeFullSync()](../../lib/services/documents/document_sync_execution_service.dart) runs the resulting phases:

| Phase | Current behavior |
| --- | --- |
| Metadata analysis | `DocumentMetadataReconciliationService` groups records by ID as local-only, remote-only, or both. This is classification, not a cruise-style three-way field merge. |
| 3: upload/download | `DocumentSyncPlanningService` plans local-only uploads and remote-only downloads. Execution transfers files and commits successful metadata updates, recording failures. |
| 4: local file recovery | `DocumentLocalFileRecoveryPlanningService` selects records present and active on both sides whose local file is missing; execution downloads the file. |
| 5: soft-delete propagation | `DocumentDeletePropagationPlanningService` plans propagation when matching records differ in their `deleted` flags. A deleted side drives propagation; there is no corresponding cruise timestamp conflict comparison here. |
| 6: hard-delete cleanup | `DocumentCleanupPlanningService` selects matching records deleted on both sides. Execution removes remote file/metadata, then local file/metadata, with per-action failure reporting. |

Full-sync plans originate from the initial analysis. Because phase 6 requires both records already deleted in that analysis, phase-5 propagation does not automatically make a newly converged record a cleanup candidate in that same plan.

The executor rereads remote metadata for relevant writes, but `DocumentRemoteStore.writeDocuments()` uses `client.write()` without the conditional ETag writes used by cruise JSON. Rereading is not a compare-and-swap guarantee. Hard-delete execution does not visibly perform a fresh cruise-owner reference check immediately before deleting files. These are static observations; multi-device failure consequences remain unverified.

## Existing implementation: URL documents

[UrlDocumentService](../../lib/services/documents/url_document_service.dart) validates HTTP(S) URLs and delegates to the common import/attachment services. `saveSnapshot()` imports a captured PDF and records origin, source URL/host, snapshot status, and capture time; its `finally` block attempts to delete the native temporary PDF. Titles use the page title or host/timestamp fallback.

`saveLinkOnly()` stores URL text as a small text document with `DocumentSnapshotStatus.linkOnly`. `DocumentRecord` preserves provenance fields through JSON. Link-only support is implemented and is not equivalent to an offline PDF snapshot. See [native share and snapshots](native-share-and-snapshots.md).

## Mandatory architectural invariants

Keep `DocumentStore` and `DocumentFileStore` local-only, with remote IO isolated in remote/sync services. Preserve compatible metadata, relative paths, content deduplication, all five owner types, and the single import/link pipeline. Do not introduce a second metadata authority. Preserve reference-aware last-unlink soft deletion. Do not silently substitute cruise conflict rules for document rules.

## Approved transition

The phase numbers 3–6 above name existing executor stages. The [implementation plan](implementation-plan.md#phase-tracking) uses separate P00–P18 identifiers. P01 targets TB-004 first. P02 must protect both the full executor and standalone cleanup. Both phases are pending.

P07 coordinates all five owners, verified originals, import, metadata, durable assignment and final active unlink under the [lifecycle contract](implementation-plan.md#document-lifecycle-and-assignment). Preserve ordered decisions and permanent tombstones. Keep originals for at least 365 days from confirmed deletion. Unknown dates prohibit removal. Irreversible cleanup stays disabled for the initial release. Obsolete local state generation reclamation has no authority over document content.

P11–P16 introduce [reconciliation and publication ordering](implementation-plan.md#merge-and-publication), conditional reservations, verified backups and protected metadata cutover. Validate concurrency and replay before activation. Preserve the existing native intake and URL flows. The [product backlog](../product-backlog.md) defers trash UI and display filenames.

## Known deviations

Document metadata writes do not have cruise-style conditional ETag protection (TB-002). Local metadata loading skips invalid records and can return an empty map for malformed payloads (TB-003). Hard-delete selection/execution lacks an explicit final owner-reference guard (TB-004). No direct full document-sync regression suite was found (TB-012).

## Unverified risks and future recommendations

Concurrent metadata writes may overwrite changes; a corrupt local metadata payload followed by a save may replace recoverable information; stale deletion plans may affect referenced files. These are potential consequences, not reproduced bugs. Future investigations should use synthetic metadata, isolated local files, and fake/loopback remotes, and check partial failures, retries, concurrent linking/restoration, and owner deletion. Agents must never access live production data or remote WebDAV storage; explicitly authorized read-only offline diagnostics must follow [AGENTS.md](../../AGENTS.md#offline-diagnostic-data).
