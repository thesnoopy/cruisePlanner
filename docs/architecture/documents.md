# Documents, linking, and lifecycle

## Evidence boundary

This description combines static source inspection with maintainer-reported results for [TB-003 local metadata](implementation-plan.md#tb-003-local-validation) using mocked SharedPreferences, [TB-003 remote metadata](implementation-plan.md#tb-003-remote-validation) using a loopback WebDAV server and [TB-004 cleanup](implementation-plan.md#tb-004-validation) using isolated local files and a fake remote. Device and live-server behavior remain unverified. [AGENTS.md](../../AGENTS.md) defines mandatory restrictions. The [technical backlog](../technical-backlog.md) records investigation needs without authorizing fixes.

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

## Local metadata validation

P03.1 is complete. [DocumentStore._loadRecordMap](../../lib/store/document_store.dart#L113) allows initialization when `document_store_v1` is absent and accepts an explicit empty `records` list. A present value must be a nonblank JSON string containing an object with a list of records. The reader rejects malformed input, invalid records, duplicate decoded IDs, unreadable deletion flags and numeric byte sizes that cannot be converted losslessly to integers.

[Single and batch saves, soft deletion, restoration and metadata removal](../../lib/store/document_store.dart#L56) all load the complete collection before changing it. Validation failure raises a sanitized `FormatException` before any write, preserving the original preference exactly. The [regression tests](../../test/tb003_document_corruption_test.dart) cover both save methods, initial and empty stores, updates with a retained tombstone, records predating URL imports and supported string values.

Since P03.4 both stores use [DocumentRecord.decodeCollection](../../lib/models/documents/document_record.dart#L229). It validates all rows, checks numeric sizes before integer conversion and rejects duplicate IDs after normalization. [Deletion flags](../../lib/models/documents/document_record.dart#L380) retain the original decoder's representations from `7d3b769`. Booleans and case-insensitive strings `true` and `false` are accepted without trimming. Only omission permits the [legacy default](../../lib/models/documents/document_record.dart#L316) of false. Explicit null, numbers and unreadable strings invalidate the whole collection. Integer strings and losslessly convertible integral numbers remain supported.

Package A moves the remote field checks into the shared decoder. Both readers reject unsupported kind, origin and snapshot values, invalid source field types and invalid timestamps, including capture times. Records predating URL import may omit origin. URL imports, snapshot records and supplied source URLs require HTTP(S) with a host.

Both writers use [DocumentRecord.storagePayload](../../lib/models/documents/document_record.dart#L218). The same metadata constraints apply to active records and tombstones, including nonblank title and MIME type, nonnegative byte size and 64 hexadecimal SHA-256 digits. These checks cover declared metadata only. File content and transfer verification remain separate work.

## Document identity and original paths

[P03.5](implementation-plan.md#document-path-validation) uses [DocumentOriginalPath](../../lib/models/documents/document_original_path.dart) for the canonical local path `documents/<documentId>/original.<fileExtension>` and the corresponding WebDAV file under `documents/files/<documentId>/`. The ID must be a single path segment. Historical non-UUID IDs retain their case. The validator trims outer whitespace, handles legacy backslash separators, lowercases the extension and removes one leading dot. The source filename must agree with the normalized extension, including the importer's `bin` fallback for extensionless names.

[DocumentRecord.checkedOriginalPath](../../lib/models/documents/document_record.dart#L178) compares the entire normalized path with the path derived from that record. A foreign path fails even if the actual owner is absent. Distinct IDs cannot claim the same logical path. One invalid record, including a tombstone, rejects the whole collection on local reads, initial remote reads and rereads. Multiple owners can still reference one document. Link-only text and PDF snapshots follow the same rules.

[Local batch saves](../../lib/store/document_store.dart#L62) validate the inputs before indexing, so a later row cannot hide a bad entry. The [local writer](../../lib/store/document_store.dart#L143) checks the resulting collection before persistence. The [remote writer](../../lib/services/documents/document_remote_store.dart#L63) validates and encodes the collection before creating directories or writing metadata. Invalid associations never authorize transfers, recovery, soft-delete propagation or successful acknowledgments. [P03.4 reread handling](#execution-after-a-metadata-reread) preserves earlier confirmed work. No automatic repair or relocation occurs.

This contract establishes logical path integrity. [Physical resource uniqueness](target-architecture.md#physical-document-path-collisions) across both collections and transfer hash verification remain open.

## Remote metadata validation

[DocumentRemoteStore.readDocuments](../../lib/services/documents/document_remote_store.dart#L30) accepts a bare JSON list or an object containing a `records` list. The legacy remote format has no mandatory schema version. The local preference still requires the object form.

| Metadata GET outcome | Result used for analysis |
| --- | --- |
| Valid collection, including an explicit empty list | An immutable list of decoded records. The resource is present. |
| Confirmed HTTP 404 | `null` indicates absence. Initial synchronization can create metadata if the required reread still confirms absence. |
| Unreadable or invalid response | Initial analysis fails. The reader rejects the entire collection without forwarding a subset of valid rows. |

The [HTTP classifier](../../lib/services/documents/document_remote_store.dart#L234) reads the exception's structured `response.statusCode`. A timeout, interrupted transfer, authentication failure, server error or unavailable status fails the read. Text such as “404” in a transport error or a JSON excerpt cannot establish absence. UTF-8 and JSON parsing happen outside the transport error handler. Empty or whitespace-only bodies, malformed JSON and invalid containers fail without exposing input in decoder errors.

The [shared metadata checks](#local-metadata-validation) apply on every read. [Reconciliation](../../lib/services/documents/document_metadata_reconciliation_service.dart#L20) indexes the validated rows and carries [remoteMetadataPresent](../../lib/models/documents/document_metadata_reconciliation_result.dart#L23) into the analysis even when the index is empty.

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

[DocumentSyncOrchestrationService.analyze()](../../lib/services/documents/document_sync_orchestration_service.dart) combines metadata reconciliation and separate planning services. [Full sync](../../lib/services/documents/document_sync_execution_service.dart#L59) starts with one analysis. Standalone phases [3](../../lib/services/documents/document_sync_execution_service.dart#L108), [4](../../lib/services/documents/document_sync_execution_service.dart#L128) and [6](../../lib/services/documents/document_sync_execution_service.dart#L148) each run a fresh analysis. Invalid input produces an analysis failure even when no work would otherwise be scheduled.

| Phase | Current behavior |
| --- | --- |
| Metadata analysis | `DocumentMetadataReconciliationService` groups records by ID as local-only, remote-only, or both. This is classification, not a cruise-style three-way field merge. |
| 3: upload/download | `DocumentSyncPlanningService` plans local-only uploads and remote-only downloads. Execution transfers files and commits successful metadata updates, recording failures. |
| 4: local file recovery | `DocumentLocalFileRecoveryPlanningService` selects records present and active on both sides whose local file is missing; execution downloads the file. |
| 5: soft-delete propagation | `DocumentDeletePropagationPlanningService` plans propagation when matching records differ in their `deleted` flags. A deleted side drives propagation; there is no corresponding cruise timestamp conflict comparison here. |
| 6: cleanup | Irreversible cleanup is disabled. The [planner](../../lib/services/documents/document_cleanup_planning_service.dart#L7) always returns an empty list of hard deletes, even when both records carry deletion flags. |

### Execution after a metadata reread

The executor [rereads metadata](../../lib/services/documents/document_sync_execution_service.dart#L547) before uploading files in phase 3 and before propagating remote soft deletes in phase 5 when those actions are pending. It invalidates the plan on a failed read, a change in resource presence, a missing or changed analyzed record, or a planned upload ID already present remotely. A 404 after a previously valid empty collection therefore blocks creation. The executor retains unrelated additions and checks that uploads confirmed earlier in this run remain present and unchanged before the later write.

- A [plan-invalidating failure](../../lib/models/documents/document_sync_execution_result.dart#L53) during upload preparation blocks uploads and [dependent downloads](../../lib/services/documents/document_sync_execution_service.dart#L184). Full sync skips phases 4–6, including local deletion based on the stale plan.
- [Phase 5](../../lib/services/documents/document_sync_execution_service.dart#L247) applies planned local soft deletes before the remote reread. If that read fails, remote propagation and phase 6 are blocked. [Results](../../lib/models/documents/document_full_sync_execution_result.dart) preserve earlier completed actions, including downloads and local soft deletes, alongside the failure. Skipped phases have no execution entry. Blocked actions receive no success confirmation.

### Physical deletion containment

[Full sync](../../lib/services/documents/document_sync_execution_service.dart#L59) and [standalone cleanup](../../lib/services/documents/document_sync_execution_service.dart#L148) share the same [phase 6 implementation](../../lib/services/documents/document_sync_execution_service.dart#L291). It skips every candidate, including those in stale or externally supplied plans. After analysis, phase 6 performs no file or metadata IO. It preserves local and remote originals, records, deletion flags and existing history.

Phase 6 reports `totalItems: 0` and returns the original analysis with an empty `completedHardDeleteDocumentIds` list. If a plan contains candidates, the executor logs the deferred count without document identifiers. Deferral creates no failure or persistent retry request.

### Remaining write risks

An initial valid list alone cannot reveal an omitted record without earlier evidence. [DocumentRemoteStore.writeDocuments](../../lib/services/documents/document_remote_store.dart#L63) replaces the collection without a conditional ETag or backup. A concurrent change after the last validated GET can still be overwritten (TB-002). Read validation provides no atomic remote transaction. [TB-018](../technical-backlog.md#tb-018-document-scheduling-and-cross-resource-sync-recovery) tracks uncertainty after a lost PUT response separately.

## Existing implementation: URL documents

[UrlDocumentService](../../lib/services/documents/url_document_service.dart) validates HTTP(S) URLs and delegates to the common import/attachment services. `saveSnapshot()` imports a captured PDF and records origin, source URL/host, snapshot status, and capture time; its `finally` block attempts to delete the native temporary PDF. Titles use the page title or host/timestamp fallback.

`saveLinkOnly()` stores URL text as a small text document with `DocumentSnapshotStatus.linkOnly`. `DocumentRecord` preserves provenance fields through JSON. Link-only support is implemented and is not equivalent to an offline PDF snapshot. See [native share and snapshots](native-share-and-snapshots.md).

## Mandatory architectural invariants

Keep `DocumentStore` and `DocumentFileStore` local-only, with remote IO isolated in remote/sync services. Preserve compatible metadata, relative paths, content deduplication, all five owner types, and the single import/link pipeline. Do not introduce a second metadata authority. Preserve reference-aware last-unlink soft deletion. Do not silently substitute cruise conflict rules for document rules.

## Isolated original inventory

The inactive [Package B inventory](../../lib/persistence/original_inventory.dart) scans the existing `DocumentFileStore` root without following links. It streams SHA-256 and length checks for all files, including deleted records. A mismatch or inaccessible path blocks publication. Missing originals retain their expected path, hash and size with unresolved status. Unclaimed files keep their measured identity and a review obligation. Migration leaves every original in place.

The [generation contract](persistence-and-sync.md#isolated-local-generations) checks the stored owner graph against all five owner types, including descendants of deleted cruises. Historical references, absent metadata and live links to deleted records remain identifiable. Legacy deletion decisions receive stable IDs with unknown confirmation and retention dates. No deletion date is inferred from a metadata update.

Staged bytes are flushed and verified in a sibling of the document root before entering the writer. An interrupted or superseded candidate may remain there for recovery. Inventory and the final check before readiness require matching length and SHA-256 from the staged file or an independently verified destination. Recovery derives the destination from checked metadata and verifies it again when completing publication. A conflicting copy is never overwritten. Publication by rename requires exclusive writer ownership and platform validation. Generation reclamation cannot reach originals or their staging area.

The [receipt checks](../../lib/persistence/local_state.dart) compare the complete predecessor and proposed generation. A new successful PDF receipt requires PDF metadata, a verified inventory entry and the matching bytes at publication. URL-only receipts do not require a PDF. A later missing original can be recorded without erasing a historical receipt or authorizing another assignment. [Package C](validation.md#package-c-local-commands) extends publication verification to each new `publishOriginal` obligation, including reused files and restored originals.

[Document commands](../../lib/commands/document_commands.dart) use prepared inputs from DocumentImportService and recheck active hash matches inside the writer. Before adding a link, the writer checks the selected document and owner against the link history observed before staging. A newer unlink blocks the import and any associated assignment receipt. Reuse requires an unambiguous identity, verified bytes and matching origin, snapshot status, source URL and effective host in either import order. Owner deletion preserves historical links. Conflicting decisions or unresolved references create review work. A trusted local-only confirmation can start retention. Expiry only makes a review due.

[ShareIntakeService](../../lib/services/share/durable_assignment.dart) persists stable item IDs on first assignment. A combined assignment commits separate URL and PDF receipts in one generation. A retry can acknowledge both without the original staging source. The existing screen flow remains active until cutover.

## Approved transition

The phase numbers 3–6 above name existing executor stages. The [implementation plan](implementation-plan.md#phase-tracking) uses separate P00–P18 identifiers. P01 and P02 are complete. [TB-004](../technical-backlog.md#tb-004-hard-delete-reference-safety-and-stale-cleanup-plans) is contained. A safe physical deletion mechanism remains deferred and requires separate approval and validation.

P07 coordinates all five owners, verified originals, import, metadata, durable assignment and final active unlink under the [lifecycle contract](implementation-plan.md#document-lifecycle-and-assignment). Preserve ordered decisions and permanent tombstones. Keep originals for at least 365 days from confirmed deletion. Unknown dates prohibit removal. Irreversible cleanup stays disabled for the initial release. Obsolete local state generation reclamation has no authority over document content.

P11–P16 introduce [reconciliation and publication ordering](implementation-plan.md#merge-and-publication), conditional reservations, verified backups and protected metadata cutover. Validate concurrency and replay before activation. Preserve the existing native intake and URL flows. The [product backlog](../product-backlog.md) defers trash UI and display filenames.

## Known deviations

[TB-003](../technical-backlog.md#tb-003-corrupt-local-document-metadata-can-become-an-empty-save-base) is partially resolved. P03.1 and P03.4 protect local and remote metadata reads. [P03.5](#document-identity-and-original-paths) also protects logical path associations on reads and writes. The [new local persistence path](#isolated-original-inventory) still requires integration and platform validation before activation. The [TB-004 tests](../../test/tb004_unsafe_cleanup_test.dart) cover cleanup through both entry points and include a soft-delete propagation control. Broader document sync and native coverage gaps remain open (TB-012).

## Unverified risks and future recommendations

Validation preserves corrupt input for recovery. A missing key alone cannot distinguish a first installation from lost prior state. A read failure may leave a [document section](../../lib/widgets/documents/cruise_documents_section.dart#L45) loading. An [owner deletion](../../lib/store/cruise_store.dart#L464) may already have been saved when document cleanup fails. Concurrent metadata writes may still overwrite changes.

Future investigations should use synthetic metadata, isolated local files and fake or loopback remotes to check partial failures, retries, concurrent linking and restoration, and owner deletion. Agents must never access live production data or remote WebDAV storage. Explicitly authorized read-only offline diagnostics must follow [AGENTS.md](../../AGENTS.md#offline-diagnostic-data).
