# Persistence, migration, and cruise synchronization

## Evidence boundary

Current behavior is described from source inspection. The [P03.4](implementation-plan.md#tb-003-remote-validation), [P03.6](validation.md#cruise-preference-and-baseline-presence) and [P03.7](validation.md#cruise-json-structure-and-schema) validation records identify the external maintainer results and independent review. Mandatory agent restrictions are in [AGENTS.md](../../AGENTS.md). The initiating event for the reported [TB-001 multi-device data loss](../technical-backlog.md#tb-001-multi-device-itinerary-and-excursion-loss) remains unknown. The [later investigation](target-architecture.md#2-current-implementation-and-investigation-evidence) identifies specific risks.

## Existing implementation: storage authorities

| Data | Current storage | Source |
| --- | --- | --- |
| Cruise aggregates | SharedPreferences `cruises_json_v3`; fallback `cruises_json_v1` | [CruiseStore](../../lib/store/cruise_store.dart), `_load`, `_persist` |
| Sync baseline | `cruises_sync_baseline_v3`; fallback `cruises_sync_baseline_v1` | [CruiseSyncService](../../lib/sync/cruise_sync_service.dart), `_loadBaseline`, `_saveBaseline` |
| Documents | `document_store_v1`, `{records: [...]}`; files stored separately | [DocumentStore](../../lib/store/document_store.dart); [document architecture](documents.md) |
| Pending shares | `share_intake_queue_v1`, serialized batches | [ShareIntakeService](../../lib/services/share/share_intake_service.dart) |
| WebDAV settings | Secure storage `webdav_settings_json_v1` | [WebDavSettingsStore](../../lib/settings/webdav_settings_store.dart) |

**The cruise payload schema is 4, although current cruise/baseline keys still end in `v3`.** The authority is `currentCruiseSchemaVersion` in [cruise_persistence_migration.dart](../../lib/sync/cruise_persistence_migration.dart). Writers use `cruiseStoragePayload()` with `schemaVersion` and `cruises`; the baseline is also wrapped. A storage-key rename is not required by the schema migration.

[CruiseRepository](../../lib/data/cruise_repository.dart) still reads/writes the older `cruises_json_v1` key, with mtime/ETag keys and older input shapes. It delegates decoding to the common migration. No application callers were found; it is not the active `CruiseStore` implementation.

## Existing implementation: migration and references

### Cruise JSON structure and schema

[Since P03.7](implementation-plan.md#cruise-json-validation), local preferences, sync baselines and WebDAV downloads use [decodeCruisePersistenceData](../../lib/sync/cruise_persistence_migration.dart#L49). It checks the version first, then [validates every row](../../lib/sync/cruise_persistence_migration.dart#L151) on a detached JSON copy before migration or model decoding. One invalid entry rejects the whole input, including when the entry is a tombstone.

- A wrapper requires a `cruises` list. An omitted `schemaVersion` means v1. Explicit null, non-integer and non-positive versions fail. Versions above 4 retain the dedicated newer-schema error. General bare lists use v1. [Bare baselines](#cruise-preference-and-baseline-presence) retain their key-specific interpretation. Only the legacy repository adapts single-cruise and ID-keyed maps.
- V4 requires `excursions`, `travel`, `route`, `locations` and `documentIds` on each cruise. Excursions require `stops`. A non-null payment plan requires `mode` and `parts`. Each part requires a supported `trigger`, numeric `amount`, boolean `isPaid` and supported `paymentMethods`. All five owner types require `documentIds` containing only nonblank strings.
- V1–V3 may omit child lists. In every supported version, explicit empty lists are valid, including an empty root collection. Explicit null, wrong collection types and malformed entries fail before permissive model normalization. Checks include required object shapes and supported route, travel and location types.
- V1–V3 may omit payment mode, trigger or paid status. Supplied nulls and unknown values for those fields fail. Cash currency preference, due date and payment date remain nullable. A supplied preference must be supported. A recorded payment date survives independently of the flag.
- [Timestamp checks](../../lib/models/sync_metadata.dart) reject calendar, time and offset overflow before normalization. Compact dates, valid offsets and microsecond precision remain supported. Extra fractional digits must be zero. Omitted or null sync times retain their existing semantics. Invalid deletion times cannot become active records.

The [shared index](../../lib/store/cruise_store.dart#L651) requires nonblank, unique IDs across all cruises, locations, excursions, travel and route items in one snapshot, including tombstones. Comparisons use exact IDs. Stops are scoped to one excursion. Multiple owners may share a document ID, including one unresolved outside the payload.

Raw IDs are checked before migration. [Candidate validation](../../lib/sync/cruise_persistence_migration.dart#L359) covers generated location IDs, location references and finite prices and payment amounts. It runs before store replacement and serialization. Each merge input is checked separately before indexing, then the combined result is checked before use. Matching IDs across snapshots remain valid.

A rejected input cannot supply a migration write, merge, backup, upload or successful sync acknowledgment. [WebDavSync.downloadCruises](../../lib/sync/webdav_sync.dart#L69) clears previous upload permission, ETag and bytes before each read. A failed reread leaves uploads blocked. Confirmed absence retains the conditional creation path.

### Migration after validation

After migration and model decoding, `validateCruiseLocations()` checks the resulting location graph. The [compatibility controls](validation.md#cruise-json-structure-and-schema) cover selected historical representations.

- Schema 1/2 compatibility relies on existing model readers plus normalization of missing sync timestamps for pre-v3 data, using a deterministic Unix-epoch fallback.
- The 3-to-4 migration processes port visits before excursions. Names are matched conservatively by trimming/lowercasing. It constructs cruise-local `CruiseLocation` records and `locationId` references, removes historical `portName`/`port` fields, and uses UUID v5 based on cruise/name identity (origin IDs distinguish empty/ambiguous names).
- New user-created locations use the existing UUID-v4 mechanism in `CruiseStore.createLocation()`.
- Locations created solely for deleted records retain tombstone state. `validateCruiseLocations()` rejects duplicate/empty location IDs, missing references, and active references to deleted locations. A null excursion location remains permitted for existing unnamed drafts; port calls require a location.
- Future schema versions raise `RemoteCruiseSchemaTooNewException`; invalid version values raise `FormatException`. The shared decoder also protects local and baseline reads despite the exception's remote-oriented name.
- `CruiseStore` writes migrated data to the current storage key. `CruiseSyncService` saves the wrapped baseline after a successful cruise upload, before document sync and local reconciliation.

The source stores cruise/child soft deletes with `deletedAtUtc`; visible views filter deleted entities. `deleteCruise`, `deleteExcursion`, `deleteTravelItem`, and `deleteRouteItem` also call document reference cleanup. Actual cleanup safety is discussed in [documents](documents.md).

### Cruise preference and baseline presence

Since [P03.6](implementation-plan.md#cruise-preference-validation), [CruiseStore](../../lib/store/cruise_store.dart#L124) and [CruiseSyncService](../../lib/sync/cruise_sync_service.dart#L26) select the current key whenever present. Only its absence permits the v1 fallback. Two absent keys allow an empty initial collection. An explicitly empty JSON collection is also valid. A present non-string, empty string or whitespace-only string raises `FormatException`. Decode failures leave the selected value intact. Bare baseline lists use schema 3 under the v3 key and schema 1 under the v1 key. Wrapped payloads retain the existing migration rules.

The store publishes the list and rebuilds its index after decoding and any required migration write. A failed load leaves the prior list and index readable, sets `isLoaded` to false and blocks mutations until a successful load. A local load error propagates to the manual caller. A baseline error produces a failed app sync at `cruiseDataSync`. Either failure detected before transfer prevents WebDAV requests, backups, document sync and baseline advancement.

## Existing implementation: sync sequence and publication

1. [CruiseStore._performAppSync()](../../lib/store/cruise_store.dart#L696) refreshes the SharedPreferences cache and validates local data before capturing the input, even for an already loaded store.
2. [AppSyncService](../../lib/sync/app_sync_service.dart) loads settings; missing/incomplete settings produce a skipped result. It coalesces callers through static `_inFlightSync` and preserves `localCruisesAtSyncStart` in applicable results.
3. `CruiseSyncService.sync()` validates the local candidate, loads baseline and remote data, merges, uploads, then saves the baseline.
4. [AppSyncService](../../lib/sync/app_sync_service.dart#L164) runs document sync after cruise sync, using the parent of the configured cruise JSON path as the document remote base. A document analysis or action failure propagates through the app result alongside any completed cruise work.
5. On a returned merged result, the store reloads local persistence, calls `CruiseSyncService.reconcileLocalChanges(syncInput, currentLocal, synced)`, rebuilds its index, persists, and publishes state/terminal progress. The reconciliation reuses the three-way merge.
6. If reconciliation leaves local changes beyond the uploaded result, the store schedules a follow-up sync. Document failures represented by a returned document result can coexist with a successful cruise result; this is not an all-or-nothing transaction across subsystems.

The one-second debounce in `_scheduleAutoSync()`, Home's launch/resume path, and manual `SyncProgressScreen` use the established app-sync path. Instance-level and app-service in-flight guards limit duplicate work; they do not make all store instances globally observable or all persistence operations transactional.

### Document metadata and partial completion

[Local and remote document readers](documents.md#remote-metadata-validation) validate the complete record collection with [DocumentRecord.decodeCollection](../../lib/models/documents/document_record.dart#L229). The remote reader separates a structured HTTP 404 from an existing empty list and a failed GET. Reconciliation preserves presence alongside the records. A read failure cannot initialize a new collection.

[Required rereads](documents.md#execution-after-a-metadata-reread) guard file uploads and remote soft-delete propagation. An invalidated plan blocks dependent actions. The executor retains confirmed earlier actions in the result. A failed GET and a lost acknowledgment after a PUT have different consequences. The latter can leave the server's committed state uncertain and remains open under [TB-018](../technical-backlog.md#tb-018-document-scheduling-and-cross-resource-sync-recovery).

## Existing implementation: conflict rules

`CruiseSyncService` classifies entities against the baseline using equality and merges collections by ID. Root fields and nested collections are resolved separately. The table summarizes the source; it is not a replacement specification for every branch.

| Situation | Current handling |
| --- | --- |
| Only local changed | Apply the local change; actual missing values and tombstones have distinct branches. |
| Only remote changed | Apply the remote change when present; missing remote entities have an explicit special case. |
| Remote entity absent | Preserve an active local entity; do not interpret absence alone as a remote tombstone. A local tombstone can instead be omitted. |
| Both active and changed | `_resolveSameEntity()` compares `updatedAtUtc`; newer wins. A present timestamp sorts after a null timestamp. |
| Both deleted | Compare deletion timestamps; equal values fall back to legacy merge. |
| Deleted versus edited | Compare deletion timestamp with the active entity's update timestamp; equal values fall back. |
| Equal/non-deciding timestamps | `_mergeLegacyEntity()` starts from remote fields and applies fields changed only locally against baseline. A field changed on both sides remains remote. Legacy entity mergers without baseline choose local. |

Cruise legacy merge excludes nested `excursions`, `travel`, `route`, and `locations`, which merge independently when the conflict path runs. One-sided aggregate and child shortcuts can bypass deeper comparison. `documentIds` participates in root field comparison. Locations use the entity-collection machinery and merged references are validated. Collection absence, physical removal, and soft-delete metadata must not be conflated.

## Existing implementation: ETags and backups

[WebDavSync](../../lib/sync/webdav_sync.dart) encapsulates cruise transport using [webdav_client_factory.dart](../../lib/sync/webdav_client_factory.dart).

- `downloadCruises()` brackets the read with remote property checks, validates matching ETags, and decodes/migrates the payload before allowing an upload. Only HTTP 404 in the property read denotes a missing remote file.
- Existing files require a strong, nonempty ETag. Missing or weak ETags abort rather than falling back to unconditional overwrite.
- `_backupCurrentRemoteFileIfExists()` writes an `old/` backup before replacement. It attempts conditional server-side COPY and falls back to the exact downloaded bytes, preserving their pre-migration representation. Names include subsecond information.
- `uploadCruises()` uses `If-Match` for existing data and `If-None-Match: *` for creation. A conflict/failed upload prevents baseline advancement. The response ETag replaces the prior value; absent response ETag does not retain the old one as current.
- Subsequent syncs download again. The baseline is saved only after successful upload.

## Mandatory architectural invariants

Preserve compatibility, deterministic migration, reference integrity, serialization/copy/equality agreement, UTC sync metadata, baseline semantics, ETag conditions, and backup-before-overwrite behavior. Consider all four local/remote/edit/delete combinations. Preserve trigger timing and local reconciliation unless explicitly scoped otherwise. A merge must not lose data. Agents must never access live production data or remote WebDAV storage; explicitly authorized read-only offline diagnostics must follow [AGENTS.md](../../AGENTS.md#offline-diagnostic-data).

## Isolated local generations

[Package B acceptance](validation.md#package-b-local-persistence) covers the isolated implementation of [LocalPersistence](../../lib/persistence/local_persistence.dart). Startup and the active stores still use the legacy paths. The platform factory uses Application Support and the existing document root. Tests inject both directories and [filesystem operations](../../lib/persistence/local_files.dart). A shared queue serializes recovery, commits, reader acquisition and reclamation in the application isolate. Other isolates and processes must remain excluded from writes. Each synchronous proposal starts with the latest verified pair. For revision-guarded commits, a stale revision fails before the callback runs. Readers receive detached snapshots and can pin a generation across asynchronous work.

The [state contract](../../lib/persistence/local_state.dart) uses storage version 1 independently in each file. Cruise schema 5 wraps the Package A aggregate rows with per-cruise revisions, link operations, migration evidence, remote baselines and pending operations. Document schema 1 holds records, a metadata revision, owner and file inventory, decisions, receipts and synchronization state. Remote acknowledgments are scoped by identity and epoch. Pending rows preserve operation identity, resource, revision, retries and uncertain outcomes. Existing pending work is protected until a future acknowledgment contract authorizes its replacement. No coordinator runs here.

[Package C acceptance](validation.md#package-c-local-commands) covers the isolated [LocalCommands](../../lib/commands/local_commands.dart) implementation. It resolves typed targets inside `applyCurrent`. A stale field conflicts only if its requested value differs from the current value. The [payment group](../../lib/commands/payment_commands.dart) uses a single comparison. On the first payment correction or stop removal the local cruise envelope advances from schema 5 to 6. Its append-only `editHistory` archives the preceding payment group with the corrected part index or reserves the removed stop ID within its excursion. Aggregate rows and legacy preference schemas stay unchanged. Future reconciliation must carry this history across devices.

The [recovery protocol](../../lib/persistence/generation_protocol.dart) uses version 1 technical records. It flushes and reopens new files, verifies SHA-256 and replaces technical records through same-directory renames.

1. A preparing intent binds the predecessor, generation UUID, revisions, both hashes, affected operation IDs and staged original tokens. Incomplete proposals remain under `state/pending-<uuid>`. A retry uses the last confirmed pair or requires verified migration input for the initial pair.
2. Readiness requires [original verification](documents.md#isolated-original-inventory) immediately before the intent rename. A ready intent requires completion. Recovery reopens the pair, checks versions, identities, graph and work, verifies original publication, renames the generation and preserves the prior descriptor in `previous.json`. Only `current.json` publishes both files. The writer checks required bytes before switching the pointer and again before confirming the selected pair, including on restart.
3. Reclamation requires a confirmed pointer and an obsolete descriptor inherited from earlier commits. It excludes reader pins and revisions needed by bound or hashed pending operations, checks filenames and hashes and resumes interrupted nonrecursive removal under `retiring-<uuid>`. Unknown content, incomplete proposals and temporary files remain available for investigation. Repeated failures can consume space.

If a required original becomes unavailable during ready recovery, the intent and both generations remain protected. Writes, migration and reclamation cannot supersede the transaction. With an unambiguous verified pointer, `read` and `withReader` can return a snapshot marked `publicationPending`. Before the switch both prior domains remain readable. After the switch the selected cruise state remains readable and `documentsAvailable` is false. Access to the new document state and receipts throws until a retry verifies publication. Recovery never rolls back the pointer. Invalid pointers, inconsistent generations and malformed recovery records still block access.

**Open recovery limitation.** Before the pointer switch, the [complete inventory comparison](../../lib/persistence/generation_protocol.dart#L300) runs outside the handler for unavailable publication files. A mismatch involving an unrelated original can still prevent read-only access to an otherwise verified cruise state. [TB-022](../technical-backlog.md#tb-022-unrelated-original-mismatch-can-block-cruise-recovery) requires a correction and regression coverage before local production activation.

### Read-only conversion

[LegacySnapshot](../../lib/persistence/legacy_migration.dart) reloads the five domain preferences without invoking store loads. The cutover owner must freeze all legacy writers and independently verify that no prior cutover was lost. Fresh installation requires positive evidence, absent keys and an empty original inventory. Legacy installations require evidence for any unused local domain. Inaccessible storage, unverified absence, ambiguous identities and malformed selected values block conversion.

Each primary takes precedence by presence. Only the v1 cruise fallback accepts the repository's single-row and ID-keyed shapes. General bare lists use schema 1 and a bare current baseline uses schema 3. Wrapped payloads retain their declared version rules. Migration records fingerprints of all present keys and preserves the decoded baseline separately from trusted acknowledgments. Reconciliation remains pending for local-only, baseline-only, divergent and apparently equal rows. Legacy validators grant no write permission.

Before publication the converter compares both reopened documents against a fresh reconstruction including source fingerprints and [original inventory](documents.md#isolated-original-inventory). Recovery of a ready first generation also requires this comparison. Once the pointer has switched, subsequent migration requests recover the committed state without consulting preferences.

## Approved migration boundaries

- P03–P05 establish [strict local generations and recovery](implementation-plan.md#local-commit-and-recovery) and [read-only legacy migration](implementation-plan.md#preferences-migration). Verify platform durability before P10. Switch both stores together, retain legacy sources for recovery and never dual-write. Reclaim obsolete generations only under the recovery contract.
- P08 prepares [revision-aware acknowledgments](implementation-plan.md#scheduling-and-acknowledgments). At local activation, disconnect the old scheduling and persistence paths. Preserve subsequent edits and pending work when applying confirmed remote results. Reconcile a changed remote explicitly.
- P11–P16 replace the above merge, transport and migration paths under the [approved target](target-architecture.md). Preserve cruise tombstones until explicitly approved otherwise and never prune remote backups automatically. Conflicting versions without reliable baselines require protected resolution. The [cutover contract](implementation-plan.md#remote-migration-and-cutover) requires server-side writer exclusion and separate operational approval. No unfinished migration may access production WebDAV.

## Known deviations

Key suffixes and the legacy `CruiseRepository` naming can obscure current ownership and schema. [P03.2](implementation-plan.md#tb-007-validation) restored `deckname` equality. [Document metadata writes](../../lib/services/documents/document_remote_store.dart#L63) remain unconditional and lack the cruise backup and conflict checks. A concurrent writer can still intervene after a successful reread. Packages B and C remain inactive.

## Unverified risks and future recommendations

A refresh cannot lock the snapshot. Another writer can change preferences after validation, and an already loaded store can overwrite a newer value without rereading it on each mutation. Ordinary cruise and baseline writes still ignore a false `setString` result. An interruption after baseline advancement can leave local state behind. Two missing keys cannot distinguish a first install from loss of earlier data. [Local activation](implementation-plan.md#local-commit-and-recovery) remains pending.

Multiple stores and nontransactional persistence remain sources of possible stale state/concurrent-write effects (TB-005). The reported itinerary/excursion loss (TB-001) cannot be attributed to merge, migration, locations, or UI state from backup sizes alone. Follow the [focused regression sequence](implementation-plan.md#regression-gates) using synthetic data. No private data comparison is required or authorized by this plan.
