# Cruise Planner — Target Architecture 2.0

**Status** — Architecture and P00 technical directions approved. Implementation is in progress. See the [phase tracker](implementation-plan.md#phase-tracking) for completed work and pending validation.
**Approved direction:** 2026-12-15, extended following the document audit on 2026-12-16  
**Tracking:** [TB-001 — Multi-device itinerary and excursion loss](../technical-backlog.md#tb-001-multi-device-itinerary-and-excursion-loss)  
**Working branch:** `fix/TB-001-multi-device-sync-data-loss`

## 1. Purpose and authority

The product owner approved the target for cruise and document data. Sections 3–11 define the invariants, sections 12–13 define acceptance and release gates, and section 14 distinguishes approved directions from outstanding engineering work. The [implementation plan](implementation-plan.md) records the P00–P18 sequence, technical contracts and evidence gates. The [product backlog](../product-backlog.md) tracks deferred user features. This document grants no implementation or rollout authority. [AGENTS.md](../../AGENTS.md) remains binding.

The [overview](overview.md), [persistence and sync](persistence-and-sync.md), [documents](documents.md) and [native share and snapshots](native-share-and-snapshots.md) describe the existing system. Where a summary differs from inspected code, use the evidence in the [technical backlog](../technical-backlog.md). Implement in reviewable stages and meet the complete integrity requirements before releasing the replacement protocol.

## 2. Current implementation and investigation evidence

The December 2026 incident involved persisted disappearance of route, excursion and location records from one cruise and regression of child versions and document references in another. The exact initiating device, baseline and event sequence remain unknown.

The static architecture investigation reported 31 production `CruiseStore` constructor call sites across 18 files, including optional fallback construction. Runtime instance counts vary with usage. Independent stores own separate snapshots, listeners and scheduling state while writing shared persistence. The investigation identified the following risks.

- Whole-list writes from stale store snapshots, including potential lost updates without WebDAV.
- Aggregate-level and child-level three-way merge shortcuts that can accept missing or older records without appropriate conflict resolution.
- A gap between baseline advancement and local application of sync results.
- Screen-owned debounce timers and incomplete cross-screen notifications.
- Filtered visible aggregates used as write inputs, potentially removing retained tombstones.
- Editor saves that can overwrite fields the user did not change.

Historical source review identified `555bbed` (2025-11-08) as introducing centralized store construction and `34f1bbe` (2025-11-11) as removing that ownership while adopting ID-based navigation. The product owner clarifies that the original intention was to keep centralized ownership while eliminating model passing between screens. Runtime regression reproduction is still pending.

The product owner has not observed document soft or hard deletion in ordinary use. The audit at `47779e7` found several explanations. Only direct cruise detachment checks for a final reference after unlinking. Deleting a cruise clears its direct links while retained child links still count. Document sync plans propagation and cleanup from one snapshot, with no guaranteed document follow-up. Once both flags are set, cleanup can remove files and both records without proving reference safety. These source findings explain possible outcomes. They do not establish which operations ran on a particular device.

Today, independent `DocumentStore` instances read and replace shared preferences without a common commit boundary. The document service has no long-lived record cache. Transfers and whole-file remote metadata writes lack the cruise protocol's conflict and backup guarantees. See TB-002 through TB-005 and TB-017 through TB-019 for source evidence and validation needs.

## 3. Binding architectural invariants

1. Production has exactly one application-scoped writable `CruiseStore` for cruise data and owner links, one application-scoped writable `DocumentStore` for document metadata and one shared application-scoped Sync Coordinator.
2. All consumers use these authorities through explicit injection, including synchronization, document attachment, share assignment and location selection. Independent writable fallbacks are prohibited.
3. Pass identifiers between screens. Resolve the current aggregate or child through the relevant store.
4. Screens observe committed cruise and document changes, including metadata-only changes, without navigation or manual reloads.
5. Targeted commands operate on current authoritative state. A stale snapshot must never replace a complete collection.
6. Persist local mutations and pending work before publishing success. Coordinate both stores through one recoverable local commit boundary, independent of network availability.
7. Editors save only fields actually changed by the user. Root edits must never replace unrelated child collections.
8. Local editing remains available during network synchronization, outages and incompatible remote versions.
9. Successful local mutations automatically schedule asynchronous synchronization where configured. Coalesce multiple changes into pending work.
10. Missing records are not implicit deletions. Explicit tombstones and legitimate unlink operations must be preserved according to defined conflict semantics.
11. Unknown, corrupt or incompatible persisted data must never be silently replaced with empty data.
12. All supported platforms must preserve identities, timestamps, references and pending changes through migration and recovery.

## 4. Target component model

```mermaid
flowchart TD
  Root[Application composition root] --> Store[One authoritative CruiseStore]
  Root --> Docs[One authoritative DocumentStore]
  Root --> Sync[One Sync Coordinator]
  UI[UI screens and editors] -->|IDs and targeted commands| Store
  Store -->|Change notifications| UI
  Docs -->|Change notifications| UI
  Services[Document / Share / Location services] -->|Queries and commands| Store
  Services -->|Document operations| Docs
  Services --> Files[DocumentFileStore]
  Store --> Commit[Serialized local commit boundary]
  Docs --> Commit
  Sync -->|Reconciled results| Commit
  Commit --> Disk[(Local cruise JSON)]
  Commit --> Meta[(Local documents.json)]
  Commit -->|Coordinate file changes| Files
  Files --> Originals[(Local originals)]
  Commit -->|Publish committed revision| Store
  Commit -->|Publish committed revision| Docs
  Commit -->|Mark pending work| Sync
  Store -->|Immutable revisioned snapshots| Sync
  Docs -->|Immutable revisioned snapshots| Sync
  Sync --> Merge[Per-cruise merge]
  Sync --> Transport[WebDAV transport and GZIP codec]
  Sync --> DocSync[Document reconciliation and transfer]
  DocSync --> Files
  DocSync --> DAV[DocumentRemoteStore]
  DAV <--> Resources[(Remote document metadata and files)]
  Transport <--> Remote[(Manifest and individual cruise files)]
```

The composition root owns both stores and the coordinator for the application lifetime. Inject only the dependencies required by each consumer, including section services, import, attachment, reference cleanup, share assignment, URL capture and sync. Screens may neither construct nor dispose these authorities. Use existing Flutter reactive mechanisms such as `ChangeNotifier`. A new state management framework requires a demonstrated need and architectural approval.

Immutable snapshots, derived read projections and local editor drafts are legitimate. They must never become independent writable authorities. Stateless helpers and planners may have multiple instances. `DocumentFileStore` owns local file IO. `DocumentRemoteStore` and dedicated sync services own remote IO. Keep both local stores free of WebDAV logic.

Preserve `DocumentImportService`, content deduplication, `DocumentAttachmentService`, the five section services, URL link-only and PDF snapshot flows. Keep Android intent handling and iOS Share Extension/App Group transport behind the shared bridge. `ShareIntakeService` remains the Flutter pending-queue authority. The main app owns review, assignment and import. Retain pending items until the corresponding local assignment is durably complete, including both parts of a requested link-and-PDF operation. Recovery must tolerate replay. Native handoff and staging defects remain separately tracked in TB-006 and TB-015.

## 5. UI and mutation contracts

The following navigation API is illustrative.

```dart
ExcursionDetailScreen(cruiseId: cruiseId, excursionId: excursionId)
```

The screen resolves the entity through the application-scoped store. A child presentation widget may receive an immutable display model. Keep authoritative aggregates out of route arguments.

Provide read APIs for cruise lists, individual cruises, routes, excursions, travel items, locations, linked documents and available documents. Return read-only data or immutable projections. Notifications must allow affected open views, including views behind the current route, to display committed changes immediately upon return. Local and remote changes use the same publication mechanism.

An excursion update could use the following command.

```dart
await store.updateExcursion(
  cruiseId: cruiseId,
  excursionId: excursionId,
  changes: changes,
);
```

Actual names and signatures are subject to technical design. P06 targeted commands and P10 editors must reuse the [P03.3 `FieldChange<T>` contract](../../lib/models/field_change.dart). For nullable fields, `unchanged` preserves the current value, `set` supplies a non-null value and `clear` explicitly removes it. Invalid input must never become a clear operation. Apply only intended changes to the current entity. Do not write old form values for unchanged fields, or use a deleted entity's original snapshot as a fallback. Keep full internal records including tombstones separate from filtered UI projections. Limit full-state replacement to controlled internal initialization, migration or recovery operations.

Keep drafts intact across notifications and sync results. Preserve unrelated concurrent changes and require an explicit user choice when the same edited field has conflicting values. Recheck that choice against current state. Reject silent resurrection of a deleted entity and explain the rejection through localization. Preserve current immediate creation and cancellation behavior for the initial release, including existing document and location interactions.

Remove obsolete reload workarounds after all consumers are migrated and reactive behavior is validated. Retain legitimate initialization, explicit recovery and lifecycle refresh where technically required.

Attach and detach commands identify the cruise, owner type, owner ID and document ID. Resolve the current owner and document, reject stale or deleted targets and change only the requested link and associated lifecycle and sync state. Repeating the same command must not duplicate a link or restart retention. Preserve hidden children, unrelated links and pending edits. Apply this contract to Cruise, Excursion, TravelItem, PortCall and SeaDay, including owner deletion and share assignment.

### Excursion payment editing

**Binding target for P06 and P10.** Treat price, currency and payment plan as one group when resolving competing edits. Never silently overwrite or delete payment history.

| Current payment state | Required behavior |
| --- | --- |
| No plan | Allow the user to clear the price. |
| Plan exists and no payment is recorded | Require explicit user confirmation before removing the price and plan together. Cancellation preserves both. |
| A payment is recorded | Block destructive removal of either the price or the payment plan. |

A user must be able to correct an accidentally recorded payment status through a separate, deliberate and safe action. Preserve payment history through that correction. Revalidate each decision against current data before committing. Provide localized messages and regression tests for both targeted commands and editor interactions.

**Current implementation.** [P03.3](implementation-plan.md#nullable-field-validation) protects recorded payments in the tested scenarios. The [editor](../../lib/screens/excursions/excursion_edit_screen.dart#L452) currently allows price removal only when there is no plan, no plan edit and no remaining currency. The block on removing an unpaid plan is temporary. Confirmation for unpaid plans and explicit status correction remain pending.

## 6. Local persistence and coordinated recovery

Store two human-readable, uncompressed, versioned JSON files in private persistent application storage. One file holds all cruise state. A separate `documents.json` holds document metadata, lifecycle decisions, permanent deletion tombstones and the document revision, validator and pending information needed for recovery. Keep original document bytes locally without additional compression. SharedPreferences loses authority for cruise state, baselines and document metadata. Unrelated settings may remain there. Consumers never poll or directly write the files.

The cruise state file must preserve the following information for recovery.

- Local storage format version and relevant domain schema version.
- All cruises and nested entities, including retained tombstones.
- Local revision information and per-cruise synchronization baselines, known remote validators and pending state.
- Any recovery metadata needed to distinguish completed and interrupted operations.

A baseline represents exactly the acknowledged remote content. Keep subsequent local changes pending. A remote acknowledgment and local application must have a recoverable relationship, including if the process terminates between them. Revision and pending-state semantics must handle remote-only changes, local changes during transfer, and uncertain upload outcomes.

Use a serialized local commit boundary shared by local commands and sync-result application. Network IO must not hold that boundary. Failed local writes must not be published as successful commits. Design safe temporary-file creation, flush, replacement, validation and recovery in the same filesystem. Verify the durability guarantees of the selected platform APIs, including failure during rename. Keep a recoverable last-known-good state. Never initialize empty data in response to a read or decode failure.

### 6.1 Platform requirements

Resolve private persistent storage through platform APIs such as `path_provider`. Use Application Support on iOS/iPadOS and private internal application files on Android. Verify actual mappings and dependencies. No hardcoded absolute paths, external storage permissions or cache directories for authoritative data. Consider file protection, backup/restore behavior, storage exhaustion, application lifecycle and termination on both platforms. Unsynced user data is not disposable cache data. The iOS Share Extension must continue to use its existing intake mechanism and must never write either state file directly. Apply equivalent ownership boundaries to any native/background entry point.

### 6.2 Multi-file commits and migration

Independent atomic replacements cannot commit two files as a unit. Use immutable local state generations, a shared commit pointer and a recoverable transaction intent identifying the affected revisions, staged originals, link changes, lifecycle decisions and pending work. A restart at any write boundary must select a consistent committed set or safely finish or roll back the interrupted operation. Reconcile uncertain outcomes before repeating effects. Never expose a half-applied import as successful or lose a committed cruise change when secondary document work fails.

Validate filesystem durability on each supported platform before activation. Retain the last known good generation and all generations needed by recovery or readers. Reclaim only proven obsolete state generations under the [local commit contract](implementation-plan.md#local-commit-and-recovery). This never authorizes removal of document originals, tombstones, legacy evidence or remote backups.

Migrate the supported `cruises_json_v3` and `cruises_sync_baseline_v3` values and their `v1` fallbacks, plus `document_store_v1`. Validate actual schemas independently of key suffixes. Preserve unsynced changes, IDs, original SHA-256 hashes, relative paths, file sizes, timestamps, URL provenance, references and tombstones. Verify both files and their relationship to originals before recording completion. Keep the legacy sources available for recovery without allowing parallel writes. Resume an interrupted migration without replacing a newer committed revision.

Distinguish a verified first installation from missing previously committed data, inaccessible storage, malformed records, duplicate identities and unsupported formats. Preserve evidence and the last known good state. Block dependent writes and deletion on uncertainty. Never persist an empty or partially decoded collection over the source. Keep unrelated safe edits available.

## 7. Remote persistence and compression

Partition remote cruise data by immutable cruise UUID. Use GZIP level 6 for remote JSON data, including each cruise payload and the shared document metadata. Keep the existing root, document and backup hierarchy without a separate `v2` directory. The discovery manifest and legacy barrier retain their agreed paths and readable contracts. Preserve legacy backup bytes exactly.

Target layout (individual backup names and encoded file names remain design choices)

```text
webdav/
  cruises.json                       # legacy compatibility barrier after cutover
  index.json                         # protocol manifest
  cruises/
    <cruise-uuid>.json.gz
  old/
    ...                              # preserve existing backups
    cruises/
      <cruise-uuid>/                  # individual historical backups
  documents/
    metadata/
      documents.json.gz              # sole active document metadata after cutover
      documents.json                 # legacy input, retired at cutover
    files/
      <document-id>/                 # existing originals or encoded resources
```

Keep the index limited to the protocol manifest. Discover cruise resources using WebDAV directory listing (`PROPFIND`, `Depth: 1`) and per-resource ETags where supported. Verify listing completeness, validator semantics and server compatibility. A failed or partial listing is not proof of deletion. Use conditional reads/writes and creation safeguards. Fail safely if required validators are unavailable. Avoid overwriting unchanged resources or generating unnecessary backups.

Each `<cruise-uuid>.json.gz` contains one independently versioned JSON envelope with the complete cruise, including all retained tombstones and document links. Validate identity against the resource name, schema, structure and referential integrity before application. Use bounded decompression and reject invalid payloads without overwriting them.

Keep per-cruise baselines, ETags, revision/pending information and backups. Only transfer changed or newly discovered cruise resources where safe. Completed cruises remain discoverable and editable. Remote absence is not a delete command. Represent cruise deletion explicitly as a tombstone. Retain cruise tombstones until explicitly approved otherwise. Never prune remote backups automatically. Separate resources improve isolation, but do not by themselves guarantee child-level integrity or cross-resource consistency.

### 7.1 Document transport

Document metadata identifies the remote resource path and encoding (original bytes or GZIP) independently of the stable document ID, original extension and local relative path. Record the original byte length and deduplicate using SHA-256 of the original uncompressed content. Existing unchanged files stay in place with their original encoding. Neither title edits nor changes to compression policy justify reuploading unchanged bytes.

Use adaptive GZIP for new document transfers. An initial suggested threshold is at least 10% fewer bytes than the original. The selection algorithm and configuration remain open. Avoid unnecessary recompression of JPEG, PNG and ZIP. Compress PDFs only when measured savings warrant it. Keep encoding decisions transparent to UI, import, sharing and opening.

Validate paths and supported encodings before use. Bound compressed input, decoded output and resource use for JSON and files. Stage downloads and verify decoded length and SHA-256 against the original before publishing local bytes or acknowledging success. Reject unknown, truncated, oversized or mismatched content without replacing a good copy. Preserve pending recovery and report the failure.

## 8. Versioning and client compatibility

Version the following domains independently.

| Domain | Meaning |
| --- | --- |
| `storageVersion` | Local envelope and recovery format for each of the two state files |
| `syncProtocolVersion` | Remote layout, discovery and synchronization contract |
| `schemaVersion` | Domain payload structure, explicit in each cruise and the document metadata envelope |

This example manifest uses illustrative version numbers and field names.

```json
{
  "syncProtocolVersion": 2,
  "minimumClientProtocolVersion": 2,
  "cruiseSchemaVersion": 5,
  "documentSchemaVersion": 1,
  "storageMode": "perCruise",
  "compression": "gzip",
  "migrationStatus": "complete"
}
```

The following example shows a decompressed cruise envelope.

```json
{
  "schemaVersion": 5,
  "cruise": {"id": "<uuid>"}
}
```

Reject unknown newer schemas and incompatible protocols before any affected remote write. Do not silently downgrade or fall back to legacy storage on an incompatible or unreadable manifest. A confirmed missing manifest differs from a network, authentication or server error. A previously migrated client must not bootstrap legacy storage merely because the manifest disappears. Exact version numbers, supported migration ranges and failure scope require technical design.

Enforce compatibility for every remote mutation, including metadata publication, file upload, replacement and deletion, retries and any independently invoked document phase. Bind in-flight work to a validated migration state and invalidate obsolete work across cutover. A successful earlier cruise read alone provides no continuing permission for document writes.

Provide a localized, actionable update-required message for incompatible remote versions, without repeated modal alerts on automatic retry. One possible English message is “App update required. This data was created with a newer version of Cruise Planner. Synchronization has been disabled to protect your data. Update the app to resume synchronization. Your local data remains available.” Use existing localization conventions and update all supported locale resources. Older installed binaries cannot be retroactively given this message.

## 9. Legacy remote migration and old-client barrier

**Deployment assumption.** The product owner reports that the app is in beta and previous installations no longer access the WebDAV storage. This reduces expected exposure but provides no technical guarantee against an old writer reconnecting.

**Historical evidence.** At `d80239d` (source version `0.5.5+27`), `lib/sync/webdav_sync.dart` lines 71–123 accepted a `cruises` list without checking a maximum schema and could rewrite it. `lib/sync/app_sync_service.dart` lines 100–106 then called document sync, including file deletion in `lib/services/documents/document_sync_execution_service.dart` lines 490–509. Commit `dedeb8c` introduced newer-schema rejection. Release and installation of that historical build are unverified. Raising the cruise schema alone cannot guarantee protection of all shared resources.

The product owner approves retaining the legacy `cruises.json` path and raising its schema version as a barrier against old clients. Preserve the original legacy payload unchanged in a verified backup before modifying the active legacy resource. The new manifest and individual resources become the sole remote authority after successful cutover. Retire the legacy monolith from routine merges. A protocol upgrade cannot establish which individual timestamps are newer.

The migration must satisfy the following conditions.

- Validate and preserve the original remote and local state, including unsynchronized changes, UUIDs, timestamps, tombstones and document references.
- Coordinate competing first launches and migration attempts with conditional operations and a recoverable migration state.
- Require server-side exclusion of incompatible writers before deployment. Cover legacy and in-flight requests across cruise, document and backup resources. Demonstrate enforcement during migration and after activation. Stop on unexpected writes and reconcile before proceeding.
- Raise the legacy schema to an unsupported version for old clients while retaining a verified original backup. Test the barrier against representative client versions and document its limits. Server-side protection remains mandatory even when tested clients reject the schema.
- Validate all new files and publish completion only when the new representation is consistent. Resume interrupted migration without overwriting already newer per-cruise resources.
- Never treat a temporary error as absence or start an independent second migration blindly.
- Define how pending edits on an old offline device are preserved upon upgrading.

For document migration, validate the legacy `documents/metadata/documents.json`, its identity mapping, deletion records, owner links and file inventory. Preserve a verified exact backup under the existing backup hierarchy before replacement or retirement. Map legacy originals to their existing paths and encoding without recopying unchanged content. Preserve known deletion decisions and hold ambiguous cases for recovery. Never infer a deletion date from a missing record.

Conditionally stage and verify `documents/metadata/documents.json.gz` against the validated source revision. Coordinate its activation with the manifest, per-cruise resources and writer protection. Detect changes during migration and reconcile or stop before completion. At each recoverable stage there must be at most one writable metadata authority. After cutover the compressed resource alone is authoritative. Never merge later writes to the retired file automatically or fall back to it after an error.

Review the [cutover sequence](implementation-plan.md#remote-migration-and-cutover), conditional requests, fencing, ownership and recovery on isolated synthetic systems. Never connect incomplete implementations to production WebDAV. The operational production migration procedure requires separate approval. Restoration requires its own authorization.

## 10. Central synchronization lifecycle

One application-scoped coordinator owns scheduling, in-flight work, pending state, retry and completion. Screens cannot cancel pending work by disposing. Synchronize automatically on successful relevant mutations, app startup and resume, and support manual synchronization. Connectivity recovery may trigger a coalesced retry when available. Connectivity indications alone do not prove server reachability.

Use durable per-cruise pending state, debouncing, single-flight operation, bounded retry with increasing delay and jitter, and finite network timeouts. Twenty offline changes must not generate twenty sequential redundant sync jobs. New mutations during a sync remain locally committed and are reconciled on completion. Schedule a follow-up only when needed. Manual sync joins or accelerates scheduled work without creating a parallel operation. Permanent configuration or compatibility errors require user action rather than endless automatic retries. Validate the [initial timing settings](implementation-plan.md#scheduling-and-acknowledgments) and localized status UX. Reconcile remote configuration changes explicitly before resuming publication. Preserve document pending work as well as cruise pending work.

Capture immutable snapshots and revisions for network operations. Apply results through the same local commit boundary as other commands, considering intervening local mutations. Do not advance baselines independently in a way that permits a subsequent stale upload. Recover safely from uncertain upload acknowledgments, partial per-cruise success and app interruption. Editing must remain possible while the network is stalled.

Asynchronous in-app synchronization is required. Do not rely on unrestricted OS background execution. Respect platform suspension limits and recover pending work after relaunch. A dedicated native background worker is not part of the approved scope unless separately justified.

### 10.1 Document work and cross-resource ordering

The same coordinator durably tracks document uploads, downloads, verified availability, metadata changes, deletion propagation, retention reviews, cleanup progress and retry state. Record pending work with the local commit, even for metadata-only changes. Replan on confirmed transitions and schedule necessary follow-up independently of cruise equality. A delayed retention review must survive restart without repeated full transfers. Distinguish completed, deferred, blocked and failed actions in privacy-safe status reporting.

| Operation | Required ordering and recovery |
| --- | --- |
| Publish a new remote link | Confirm availability of the matching file and active metadata before publishing the dependent cruise reference. Use conditional durable link reservations subject to concurrency and recovery validation. Keep local edits usable while the dependency is pending. |
| Apply remote changes | Resolve against current local revisions and pending links. Preserve a link with unavailable content as unresolved and recover the content. Missing data cannot establish deletion. |
| Unlink or delete | Track all affected cruises. Confirm the relevant remote link removals before propagating a destructive decision. Protect content during conflicts and re-evaluate after propagation. |
| Partial or uncertain success | Record confirmations per resource. Recheck remote state before retrying an ambiguous write. Resume unfinished steps without undoing successful independent work or reuploading verified bytes. |

Use conditional document metadata creation and replacement with validated strong ETags or equivalent verified preconditions. Back up the exact prior metadata before overwrite. On conflict, reread and reconcile against the acknowledged revision and intervening local work. Never publish from an invalid or partial read. Protect file identity against concurrent replacement. Lack of required server guarantees blocks affected writes.

## 11. Merge and document integrity

Correct the three-way merge at both cruise and child levels. Do not bypass child resolution merely because only one aggregate differs from baseline. Distinguish absence, unchanged state, genuine updates and explicit tombstones. Prevent stale version regression and accidental physical removal. Preserve legitimate new changes, soft deletes and document unlink operations. Never blindly union document IDs. Define deterministic handling of equal or missing timestamps, concurrent same-entity updates, deletes, absent baselines and legacy data. When conflicting versions lack a reliable baseline, retain them in a protected conflict state for resolution. Repeated synchronization should converge without unnecessary writes or resurrection.

Validate location references and preserve child identities. A valid reference graph alone is not proof that records have not been lost.

### 11.1 Document decisions

Reconcile document metadata by identity, acknowledged revisions, ordered, individually identifiable lifecycle decisions and pending operations. Account for local-only, remote-only and simultaneous edits, deletion versus modification, restoration and concurrent linking. An absent counterpart does not prove a record is new. Never blindly transfer a one-sided tombstone as an ordinary file or apply a stale deletion solely because one flag is set. Define deterministic conflict and tie handling separately from cruise timestamps.

Apply the following rules across every cruise and all five owner types, including descendants of a deleted cruise.

| Reference class | Consequence |
| --- | --- |
| Active | A link from a live owner in a live cruise prevents document deletion. Count shared use across cruises. |
| Historical | Links in tombstones or beneath deleted parents preserve history. Keep them separate from live usage and account for restoration obligations. |
| Unresolved | Pending or concurrent links, unavailable cruises, uncertain imports, invalid metadata or incomplete discovery protect content and block irreversible cleanup. |

### 11.2 Deletion and restoration

1. **Active.** Active documents never expire by age. An unreferenced record without a confirmed unlink or owner deletion may represent an interrupted operation. Investigate or recover it without inferring deletion.
2. **Final unlink.** Removing the final active reference initiates a coordinated soft delete. Apply the same rule to explicit detachment, child deletion and cruise deletion. Evaluate all affected IDs against the resulting full state. Commit the link change, lifecycle decision or pending review, and sync obligations recoverably. Resolve competing active links before confirming deletion.
3. **Retention.** Preserve the file for at least **365 days after the confirmed deletion decision**. Persist the decision and its time. A retry or repeated observation must not restart or shorten retention. An uncertain date cannot establish eligibility. Maintain technical restoration during retention by validating content, owner and a new explicit decision that supersedes the deletion. Reject silent resurrection.
4. **Eligibility review.** Expiry alone never authorizes physical deletion. Require proof of reference integrity, absence of unresolved linking or restoration, satisfied historical obligations, complete relevant remote state and confirmed unlink propagation where applicable, compatible writers, conflict protection and protection against stale offline clients.
5. **Physical deletion.** Keep irreversible document cleanup disabled for the initial release. Never remove originals with an unknown confirmed deletion date. Any later activation requires separate approval and validated protection throughout removal and recovery. A final reference check alone leaves a race with other writers. Invalidate stale plans, prevent conflicting publication during removal, track local and remote outcomes independently and recover partial failures without recreating removed content.
6. **Permanent history.** Preserve document deletion tombstones permanently, including after physical file removal. Retain identity and enough ordered decision history to reject stale uploads and links even after years offline. Retain prior deletion knowledge across explicit restoration. Never treat an old active copy as a restore request.

### 11.3 Local-only and disconnected installations

An installation with no configured remote can confirm local decisions, retain content, restore and review eligibility locally. Apply the same minimum retention, permanent tombstones, conflict and recovery safeguards. Require proof that no remote obligations remain before local-only removal. Reconcile retained history before publishing to a newly configured remote. An unreachable, temporarily disabled or previously configured remote with unresolved work cannot be treated as absent. Preserve pending work and block irreversible cleanup until relevant state is verified.

**Deferred product features.** [PB-001](../product-backlog.md#pb-001-document-trash-and-restoration-ui) covers the trash and restoration UI. [PB-002](../product-backlog.md#pb-002-user-friendly-document-filenames) covers display filenames. Neither UI feature is a prerequisite for the lifecycle and identity safeguards.

## 12. Acceptance and regression requirements

Use synthetic or explicitly authorized anonymized fixtures only. Verify committed persistence alongside visible projections. The following scenarios define minimum acceptance.

| Area | Required result |
| --- | --- |
| Ownership | All consumers share one CruiseStore, one DocumentStore and one coordinator. Verify no independent writable fallbacks or legacy writers remain. |
| Local concurrency | Independent commands preserve both changes without WebDAV, including unrelated cruises. |
| Reactive UI | Local and remote updates appear in open and back-stack views without navigation-triggered reload workarounds. |
| Editors | Save only changed fields. Preserve unrelated concurrent edits and drafts. Reject silent resurrection. |
| Excursion payments | Verify [all payment states](#excursion-payment-editing), localized confirmation and cancellation, safe status correction and protection against stale confirmations. |
| Tombstones | Root edits and document operations retain hidden child tombstones. |
| Persistence | Failed writes, malformed state, interruptions and migration never silently reset data or publish uncommitted changes. |
| Offline scheduling | Coalesce multiple changes. Pending work survives navigation and disposal and resumes on restart. |
| Active sync | Local editing remains possible and intervening changes survive result application. |
| Merge | Both TB-001 patterns reproduced on old behavior and prevented by corrected behavior. Cover reversed sides and nested merge paths. |
| Conflict controls | Legitimate deletes, unlink, unchanged entities and independent changes remain correct. |
| Per-cruise transport | Transfer changed files selectively. Isolate and recover from ETag conflicts and partial failures. |
| Migration | Concurrent starts, interruptions, old clients, unknown schemas, missing manifest and unsynced legacy data handled safely. |
| Documents | Exercise file picker, native shares, URL links, PDF snapshots, hash reuse and metadata-only updates. Verify reactive changes in open and back-stack views. |
| Platforms | Realistic iOS/iPadOS and Android storage, upgrade, restart and lifecycle tests pass. |
| Multi-device | Repeated syncs across devices, stale offline device, poor network, simultaneous edits and restart converge without data loss. |

### 12.1 Document integrity scenarios

| Scenario | Required observation in committed data, transfer history and UI where applicable |
| --- | --- |
| Concurrent local operations | Interleave imports, downloads, link edits and metadata changes without WebDAV. Preserve both writes and deduplicate concurrent identical imports without losing an owner. |
| Cross-store interruption | Stop after staging bytes, after either state file changes, during migration and before acknowledgment. Restart into a consistent state with a recoverable assignment and pending work. |
| Invalid state | Missing prior files, malformed JSON, duplicate IDs, invalid single records and future schemas never become an empty save base locally or remotely. |
| Five owner types | For each type, attach twice, detach, delete the owner and delete its parent cruise. Preserve live links in other cruises, retain hidden children and initiate one soft delete on the last active removal. |
| Publication order | Delay one of two uploads and fail its metadata write. Publish only verified dependencies. Resume without repeating successful file transfers or blocking unrelated edits. |
| Concurrent writers | Race metadata publication, relink, restore and delete across devices. Preserve a verified backup, reject stale writes and cancel unsafe removal even after the initial check. |
| Retention | Check just before and at 365 days, unknown confirmation time and overdue reviews. No early removal, automatic expiry or erasure of history. An explicit restore during retention verifies bytes and owner. Active content never expires. |
| Remote availability | Compare a never-configured device with a temporarily offline device. Preserve local lifecycle decisions across restart. Incomplete listings, missing validators or inaccessible cruises block irreversible cleanup. |
| Safe physical cleanup | For the initial release, prove every automatic and direct cleanup path preserves originals and history, including after expiry and offline return. Before any separately approved future activation, prove protection through removal, interrupt each local and remote step, resume idempotently and reject stale uploads and links. |
| Transfer integrity | Cover original and GZIP files, compressible and incompressible PDFs, JPEG, PNG, ZIP, unknown encodings, truncated input, excessive output, wrong length and wrong hash. Protect good copies and reuse unchanged legacy bytes. |
| Cutover | Interrupt or race migration, replay an old writer and resume an in-flight legacy operation. Verify a single writable metadata source, intact backups and no incompatible publication. |
| Progress and retry | Preserve the cruise sync obligation through secondary failure. Distinguish skipped, pending, partial and completed work. Verify subsequent syncs converge without repeated cleanup or transfer. |

#### Physical document path collisions

[P03.5](implementation-plan.md#document-path-validation) establishes the logical association between a document ID, its extension and its canonical relative path. Two different canonical strings can still resolve to one file or WebDAV resource. **Production activation requires evidence of physical collision protection** on actual iOS and Android filesystems and every supported WebDAV server configuration.

Evaluate the **combined local and remote metadata collections**, including tombstones. Test distinct IDs present only on opposite sides as well as collisions within each side. Cover case-insensitive filesystems, Unicode normalization, trailing dots and whitespace, reserved filenames and URL encoding and decoding through the client and server. Multiple owners of one identity remain valid.

If distinct identities resolve to the same resource or resolution is ambiguous, block affected transfers, mutations and success acknowledgments. Preserve the original bytes, metadata and historical IDs for explicit recovery. Never rewrite identities to make paths unique. Record the [platform and server evidence](validation.md#physical-collision-release-gate) before activation.

## 13. Implementation planning and gates

The [implementation packages](implementation-plan.md#implementation-packages) group phases for explicitly scoped implementation, tests, documentation and review. Preserve every phase ID, dependency and acceptance criterion. Intermediate states need not compile, build or be usable. Maintain architectural quality without temporary compatibility layers for build continuity. Never introduce concurrent writable authorities or allow intermediate implementations to access production data or production WebDAV.

Follow the [regression gates](implementation-plan.md#regression-gates) for confirmed critical corrections, including separate Stage B authorization and independent architectural review. Develop risk-based contract tests with new components. Use [compilable milestones](validation.md#intermediate-and-release-validation) and record pending evidence. Full application builds, manual, real-device and multi-device acceptance follow P18 implementation. Implementation alone establishes neither runtime acceptance nor release eligibility. All [repository restrictions](../../AGENTS.md#2-mandatory-execution-restrictions) remain binding.

### 13.1 Dependencies and release blockers

1. Follow [AGENTS.md](../../AGENTS.md) and the approved [activation boundaries](implementation-plan.md#activation-and-retirement). Preserve load and reconciliation safeguards on legacy paths until their replacements are validated. Review changes to merge, validators, backups, timing, baselines and retries explicitly. Preserve native intake separation.
2. Define commit, recovery, lifecycle and conflict contracts before wiring the two authorities. Migrate consumers, targeted commands and reactive publication together with tests for hidden tombstones and final unlink (TB-005, TB-017).
3. Validate local migration, corruption handling, shared scheduling, result application, cruise merge and document recovery (TB-003, TB-018, TB-019). Retire obsolete writers only after recovery is proven.
4. Validate conditional metadata writes and backups (TB-002), resource ordering, bounded compression, per-cruise transport, migration and exclusion of incompatible writers. These integrity requirements and the applicable acceptance scenarios block protocol release. Keep unrelated native corrections separately scoped unless needed for migration safety.
5. **Cleanup gate (TB-004).** Prove irreversible document cleanup stays disabled for the initial release. Track any future activation separately under section 11.2. Complete functional, platform and multi-device validation before production release.
6. **Physical document path gate (TB-019).** Pass the [collision scenarios](#physical-document-path-collisions) before production activation. Logical validation and loopback tests alone cannot establish physical uniqueness.

Only after corrected application release and controlled validation should real lost data be restored. Keep original backups untouched. The separate agentic documentation-policy improvement remains deferred until the TB-001 work is complete.

## 14. Approved directions and remaining engineering work

The product owner approved the directions in sections 3–13 and the [P00 decision record](implementation-plan.md#approved-directions). They govern subsequent work. The experimental `feature/document-assistant` branch is excluded. Its APIs, integration and completion impose no compatibility or release requirements.

Review concrete APIs, envelope versions, durability evidence, conflict ordering, server capabilities, reservation recovery, transfer limits and operational controls at the [specified gates](implementation-plan.md#engineering-reviews). Escalate a demonstrated incompatibility or required scope change to the architect and product owner before implementing the affected work. Technical review does not reopen approved product decisions.
