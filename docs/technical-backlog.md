# Technical backlog

This backlog separates reported incidents, inspected source behavior and unverified runtime consequences. The TB-001 cruise and document investigations inform [Target Architecture 2.0](architecture/target-architecture.md). Its [release gates](architecture/target-architecture.md#131-dependencies-and-release-blockers) are pending. Deferred user features belong in the [product backlog](product-backlog.md). No entry authorizes implementation, live WebDAV access, offline backup inspection or prohibited commands. Follow [AGENTS.md](../AGENTS.md).

Priorities are proposed: **P1** potential data loss/persistence integrity or essential validation of those paths; **P2** functional correctness, release reliability, or operational risk; **P3** maintenance/cosmetic work. A confirmed source condition is not proof of its suspected runtime impact. IDs are stable and must not be renumbered when priorities change.

## TB-001 Multi-device itinerary and excursion loss

- **Proposed priority:** P1 — potential data loss.
- **Status:** Open. Architecture approved following both investigations. The initiating event and runtime reproduction remain unconfirmed.
- **Root cause:** Unknown.
- **Initial report.** The product owner reported disappearing itinerary items and excursions after multiple synchronization cycles between devices. The following reported WebDAV backup sizes were the original Phase 1 evidence.

| Reported backup timestamp | Approximate size |
| --- | --- |
| December 7, 2026, 20:07:32 | 66 KB |
| December 7, 2026, 20:14:14 | 50 KB |
| Subsequent backups | Approximately 50 KB |

- **Evidence limits.** The roughly 24% size change alone cannot identify missing entities, device, timing or cause. No backup was inspected in Phase 1 or during this documentation update. The [subsequent cruise investigation](architecture/target-architecture.md#2-current-implementation-and-investigation-evidence) records persisted route, excursion and location disappearance in one cruise and regression of child versions and document links in another. The exact baseline and event order remain unknown.
- **P03.6 completed.** [Synthetic regressions](architecture/validation.md#cruise-preference-and-baseline-presence) reproduced a path where blank preferences could supply an empty or stale snapshot and authorize an upload. Invalid baselines could also permit writes. The correction blocks these paths. Whether either occurred in the reported incident remains unknown.
- **P03.7 completed.** [Schema-aware validation](architecture/persistence-and-sync.md#cruise-json-structure-and-schema) blocks malformed cruise collections before migration and sync. Valid empty lists remain supported. The [regressions](architecture/validation.md#cruise-json-structure-and-schema) do not establish whether malformed JSON contributed to TB-001.
- **Merge evidence.** [CruiseSyncService._mergeCruiseValue](../lib/sync/cruise_sync_service.dart#L139) can accept a one-sided aggregate without resolving children individually. [Child resolution](../lib/sync/cruise_sync_service.dart#L351) can similarly bypass timestamp comparison. Missing entries, older versions, explicit tombstones and legitimate unlink operations need distinct handling. Preserve documented timestamp and tie behavior unless explicitly revised.
- **Commit evidence.** [CruiseSyncService.sync](../lib/sync/cruise_sync_service.dart#L55) saves the baseline after upload. [AppSyncService](../lib/sync/app_sync_service.dart#L164) then runs document sync before [CruiseStore](../lib/store/cruise_store.dart#L725) applies the cruise result locally. Interruption can separate acknowledgment from local state. Reproduce both incident patterns with synthetic data, reverse sides and interrupt each boundary. Compare committed records, baselines, pending changes and rendered views independently.
- **Migration dependency.** The [historical compatibility evidence](architecture/target-architecture.md#9-legacy-remote-migration-and-old-client-barrier) shows source at `d80239d` could ignore a higher cruise schema and still execute document cleanup. `dedeb8c` introduced schema rejection. Whether that older source shipped is unverified. The beta deployment assumption cannot replace proof that old or in-flight writers cannot invalidate the cutover. Validate conditional writes, exact legacy backups and recovery of unsynced data before activating the manifest, individual cruises and compressed document metadata.
- **Scope.** TB-005 and TB-017 cover ownership and targeted mutations. TB-002, TB-003, TB-018 and TB-019 cover persistence, transport and recovery requirements for release. P02 disabled irreversible cleanup under TB-004. Preserve this protection throughout the initial release. Apply the relevant TB-012 scenarios. TB-006 and TB-015 remain independent native work unless migration safety depends on them. Any real restoration requires separate authorization after validation.

## TB-002 Document metadata sync has no conditional ETag writes

- **Proposed priority:** P1.
- **Status:** Open — static finding; concurrent data-loss scenario not reproduced.
- **Source evidence:** [DocumentRemoteStore.writeDocuments](../lib/services/documents/document_remote_store.dart) writes the complete metadata payload with `client.write`; [DocumentSyncExecutionService](../lib/services/documents/document_sync_execution_service.dart) rereads/updates metadata without a conditional write contract. Cruise `WebDavSync.uploadCruises` uses ETag conditions separately.
- **Potential impact:** Concurrent devices could overwrite each other's document metadata/link availability despite a prior reread.
- **Confirmation level:** Absence of conditional writes is statically confirmed; lost-update behavior requires controlled validation.
- **Additional evidence.** [Upload](../lib/services/documents/document_sync_execution_service.dart#L326) reads metadata before transferring files. [Propagation](../lib/services/documents/document_sync_execution_service.dart#L525) copies a full record from the earlier plan after validating the reread. The [planner](../lib/services/documents/document_delete_propagation_planning_service.dart#L13) favors the deleted flag regardless of recency. Two active records with different metadata receive no general reconciliation. [Remote writes](../lib/services/documents/document_remote_store.dart#L63) have no metadata backup step.
- **TB-001 release dependency.** Require validated conditional creation and replacement, backup before overwrite and conflict-aware reconciliation of pending edits, deletes and explicit restores. Race two synthetic writers, including an uncertain response and retry. Preserve independent changes and the exact prior representation.

## TB-003 Corrupt local document metadata can become an empty save base

- **Proposed priority:** P1.
- **Status.** Partially resolved. [P03.1](architecture/implementation-plan.md#tb-003-local-validation) completed local corruption protection and [P03.4](architecture/implementation-plan.md#tb-003-remote-validation) completed remote read protection. [P03.5](architecture/implementation-plan.md#document-path-validation) completed logical document identity and path validation. [Package A](architecture/validation.md#package-a-codec-integrity) completed shared metadata validation in Stage C.
- **Reproduced defect.** Before P03.1, a single or batch save could overwrite recoverable local metadata after a parse failure, skipped record, duplicate ID or misread deletion flag. The [synthetic regressions](../test/tb003_document_corruption_test.dart) reproduced the overwrite. Real-world corruption sources and user impact remain unknown.
- **Local protection.** [DocumentStore](../lib/store/document_store.dart#L113) rejects the invalid collection before mutation and preserves the exact preference. [Supported legacy representations](architecture/documents.md#local-metadata-validation) remain readable. Recovery of damaged data, concurrent writes and write acknowledgments remain separate concerns.
- **P03.1 evidence.** The maintainer reported 22 expected failures and 5 passing controls before the correction, then 27 passing regressions, 92 passing focused integration tests, 146 passing full-suite tests and a clean analyzer result. [Independent review](architecture/implementation-plan.md#tb-003-local-validation) found no architectural concerns in the submitted production diff.
- **Remote protection.** The [remote reader](../lib/services/documents/document_remote_store.dart#L30) uses the [shared collection validator](../lib/models/documents/document_record.dart#L229). Invalid or partial input and duplicate IDs fail the read. Only structured HTTP 404 confirms absence. [Reconciliation](../lib/services/documents/document_metadata_reconciliation_service.dart#L60) distinguishes absence from valid empty metadata.
- **Execution.** An [untrusted reread](../lib/services/documents/document_sync_execution_service.dart#L547) invalidates dependent work, including stale local deletion after a failed upload reread. Earlier confirmations survive. P03.4 preserves TB-004 containment. Concurrent writes and ambiguous acknowledgments remain open under TB-002 and TB-018.
- **P03.4 evidence.** The maintainer observed 42 expected failures and 20 passing controls across 62 initial cases. All 87 [remote tests](../test/p03_remote_document_corruption_test.dart) passed after correction, including 25 added cases. The maintainer also reported 34 passing local corruption and cleanup tests, 79 passing integration tests, 91 passing nullable model and editor tests, 331 passing full-suite tests and a clean analyzer result. [Independent review](architecture/implementation-plan.md#tb-003-remote-validation) accepted the submitted P03.4 scope.
- **P03.5 protection.** The [shared validator](architecture/documents.md#document-identity-and-original-paths) rejects mismatched originals across local and remote reads, rereads and outgoing writes, including tombstones. Batch validation precedes indexing. [Stage C evidence](architecture/validation.md#document-identity-and-original-paths) covers byte preservation and blocked acknowledgments.
- **P03.6 completed.** [Cruise preference and baseline checks](architecture/persistence-and-sync.md#cruise-preference-and-baseline-presence) preserve invalid selected values and restrict legacy fallback to absent primary keys. Recoverable storage remains open.
- **Package B completed in isolation.** [Acceptance](architecture/validation.md#package-b-local-persistence) covers [recoverable generations and preferences conversion](architecture/persistence-and-sync.md#isolated-local-generations). TB-021, TB-022, exclusive cutover and platform proof remain open before local activation. The active stores and the TB-005, TB-018 and TB-019 production risks remain unchanged.

### P03.7 review findings

Independent architecture review accepted [P03.7](architecture/implementation-plan.md#cruise-json-validation) with the two findings below. [Package A](architecture/implementation-plan.md#remaining-p03-work) also covers duplicate cruise and child IDs before indexing and the remaining loss-sensitive cruise and document codec checks.

- **Silent payment defaults.** Unknown strings for [payment mode](../lib/models/excursions/excursion_payment_plan.dart#L18), [trigger](../lib/models/excursions/excursion_payment_trigger.dart#L25) and [cash currency preference](../lib/models/excursions/cash_currency_preference.dart#L21) silently become `fullOnBooking`, `onBooking` and `localOnly`, respectively. Package A checks these values [before model decoding](architecture/persistence-and-sync.md#cruise-json-structure-and-schema), preserving historical omissions and the existing payment-method checks.
- **Travel type drift.** The [factory](../lib/models/travel/factory.dart#L12) and [persistence validator](../lib/sync/cruise_persistence_migration.dart#L121) currently recognize the same seven serialized travel types. Package A adds [parameterized parity coverage](../test/p03_codec_integrity_test.dart). Defer structural consolidation to review at the next supported type change.

## TB-004 Hard-delete reference safety and stale cleanup plans

- **Proposed priority:** P1.
- **Status.** Contained. P01 and P02 are complete. Irreversible cleanup is disabled for the initial release. Full resolution remains deferred.
- **Reproduced defect.** Before P02, matching deletion flags qualified a document for removal. The executor reread remote metadata but still used the original plan. [Synthetic regressions](../test/tb004_unsafe_cleanup_test.dart) demonstrated loss of both originals and both metadata records through full sync and standalone phase 6 with a live reference, after restoration and relinking, and without proof of retention or cross-device safety.
- **Containment.** The [planner](../lib/services/documents/document_cleanup_planning_service.dart#L7) returns no hard deletes. [Phase 6](../lib/services/documents/document_sync_execution_service.dart#L291) independently skips even stale or supplied candidates, preserves originals and metadata and reports no completed hard deletes. Soft-delete propagation remains active.
- **Stage C evidence.** The maintainer observed 6 expected failures and 1 passing control before the fix. All 7 passed after the fix and again after the lint-only edit. See [validation results and independent review](architecture/implementation-plan.md#tb-004-validation).
- **Deferred work.** Any safe physical deletion mechanism requires separate scope and approval. Retain files for at least 365 days from confirmed deletion and preserve tombstones permanently, including after removal. Unknown dates prohibit removal. Expiry and a final reference check alone are insufficient. Prove complete state, protected concurrent linking and restoration, compatible writers, restartable partial removal and rejection of stale clients before enabling irreversible cleanup. Cover local-only operation separately from outages. See [lifecycle requirements](architecture/target-architecture.md#112-deletion-and-restoration).

## TB-005 Multiple CruiseStore instances and stale-state/concurrent-write risks

- **Proposed priority:** P1.
- **Status:** Open — architecture confirmed; residual integrity risk unverified.
- **Source evidence:** [HomeScreen](../lib/screens/home_screen.dart), [CruiseHubScreen](../lib/screens/cruise_hub_screen.dart), and [DocumentAttachmentService](../lib/services/documents/document_attachment_service.dart) construct independent stores. [CruiseStore._performAppSync](../lib/store/cruise_store.dart) reloads/reconciles; notifications remain instance-local. Existing [app sync tests](../test/app_sync_service_test.dart) cover several concurrent-edit cases.
- **Potential impact:** Open screens can retain stale snapshots; overlapping read/modify/write operations may have effects beyond covered reconciliation cases. UI staleness alone is not persisted data loss.
- **Confirmation level:** Multiple instances and notification boundaries are statically confirmed; additional destructive interleavings require reproduction. No causal link to TB-001 is established.
- **Cruise evidence.** The audit counted 31 production constructor sites across 18 files, including [share assignment](../lib/services/share/pending_share_assignment_service.dart#L83) and [cleanup](../lib/services/documents/document_reference_cleanup_service.dart#L9). [Cruise attachment and detachment](../lib/services/documents/document_attachment_service.dart#L38) write back a [filtered projection](../lib/store/cruise_store.dart#L774) through [whole-aggregate replacement](../lib/store/cruise_store.dart#L603). This can drop hidden child tombstones even offline.
- **P03.3 completed.** [Stage C](architecture/implementation-plan.md#nullable-field-validation) accepted the [typed field changes](../lib/models/field_change.dart) for 34 nullable fields. The [cruise editor](../lib/screens/details/cruise_edit_screen.dart#L88) now resolves the current full active record and preserves hidden children. The reviewed editor saves cover specific cases. Independent writers, attachment paths and remaining editor integration coverage keep TB-005 open.
- **P03.6 completed.** A failed cruise reload preserves the last readable snapshot and blocks writes from that store until a successful load. Refreshing preferences before sync leaves a race between validation and writes by independent stores. Cross-store serialization and durable acknowledgments remain pending.
- **P06 Completed for the isolated implementation scope.** [Package C](architecture/validation.md#package-c-local-commands) covers targeted updates and payment decisions. P10 still owns localized editor interactions and the production transition.
- **Document evidence.** [DocumentStore](../lib/store/document_store.dart#L56) reloads records per operation, with no long-lived instance cache. Multiple callers can independently read, change and rewrite the whole collection. [Persistence](../lib/store/document_store.dart#L149) ignores the boolean write result. Stateless file helpers do not own an independent metadata collection.
- **TB-001 core scope.** Inject one writable store per domain and one coordinator. Serialize local commands and sync application, preserve hidden children and publish committed changes reactively. Interleave edits, imports, shares, deletion and remote application without WebDAV using synthetic results. Verify stored state and open views separately.

## TB-006 iOS share-intake crash recovery

- **Proposed priority:** P1.
- **Status:** Open — static handoff gap; loss on termination unverified.
- **Source evidence:** [AppDelegate.readQueuedSharedBatches](../ios/Runner/AppDelegate.swift) removes shared defaults during reading; [ShareIntakeService._captureSharedItems](../lib/services/share/share_intake_service.dart) persists the Flutter batch later. No durable acknowledgment spanning those steps is visible.
- **Potential impact:** Incoming shares might be lost if the main app terminates between native consumption and Flutter persistence.
- **Confirmation level:** Ordering is statically confirmed; actual crash-window behavior requires native validation.
- **Additional evidence and scope.** [Runner](../ios/Runner/AppDelegate.swift#L221) clears shared keys via `defer` even if decoding yields an empty queue. [Flutter](../lib/services/share/share_intake_service.dart#L284) assigns a new batch ID and persists later. Keep handoff acknowledgment and replay work separately scoped. The migration must preserve extension isolation and the central pending queue.
- **Next step:** Use synthetic shares and controlled termination at handoff boundaries in a separately authorized device test; characterize replay/duplication as well as loss.

## TB-007 Cruise.deckname missing from equality properties

- **Proposed priority:** P2.
- **Status.** Resolved in P03.2. P03 is now Completed.
- **Reproduced defect.** [Synthetic tests](../test/tb007_cruise_equality_test.dart) showed that otherwise identical cruises compared equal when only `deckname` differed, including `null` versus a populated name. [CruiseSyncService._classifyEntityChange](../lib/sync/cruise_sync_service.dart#L414) uses this equality check. The tests establish the model defect without establishing a specific sync loss.
- **Correction.** [Cruise.props](../lib/models/cruise.dart#L149) now includes `deckname`. P03.2 left serialization, deserialization, `copyWith` and nullable field semantics unchanged.
- **Stage C evidence.** The maintainer reported 2 expected failures and 5 passing controls before the correction, then 7 passing regressions and 153 passing full-suite tests. `flutter analyze` reported “No issues found”. [Independent review](architecture/implementation-plan.md#tb-007-validation) approved the one-line production change.

## TB-008 Native debug labels and cached capture images

- **Proposed priority:** P2.
- **Status:** Open — diagnostics confirmed; exposure/retention consequences unverified.
- **Source evidence:** [ShareViewController.configureUI/updateStatus](../ios/Share%20Extension/ShareViewController.swift) displays a debug label and App Group/queue details. [UrlSnapshotWebViewFactory.writeDebugBitmapIfNeeded](../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/UrlSnapshotWebViewFactory.kt) writes selected PDF-capture images to cache without a visible debug-build guard at call/helper.
- **Potential impact:** Internal details remain in product UI; extra captured-page copies increase cache usage and retain potentially sensitive page content.
- **Confirmation level:** Source behavior is statically confirmed; release/device retention and visibility were not tested.
- **Next step:** Review diagnostic purpose, build gating, storage lifetime and release behavior with synthetic pages; define minimal removal/gating separately.

## TB-009 Localization inconsistencies and generator ownership

- **Proposed priority:** P2.
- **Status:** Open — static inconsistencies; generator discovery unverified.
- **Source evidence:** [app_en.arb](../lib/l10n/app_en.arb) has `cruisePlanner` absent from [app_de.arb](../lib/l10n/app_de.arb) (218 versus 217 text keys in the audit). [WebDavSettingsScreen](../lib/screens/settings/webdav_settings_screen.dart), [showMapAppPicker](../lib/widgets/show_map_app_picker.dart), [main.dart](../lib/main.dart), and the native extension contain hardcoded text. The settings footer describes sync as future work. [lib/l10n.yaml](../lib/l10n.yaml) exists without a root counterpart; generated classes are checked in.
- **Potential impact:** Inconsistent language, obsolete UI guidance, or unreliable regeneration workflow.
- **Confirmation level:** Text/key/configuration conditions are statically confirmed; actual generator discovery/output was not run.
- **Next step:** Have an external maintainer validate explicit generation and ARB/generated parity; classify unused keys and native localization requirements. Agents must not execute Flutter/Dart generators or hand-patch generated files as a permanent workaround. No generated files were patched in Phase 1.

## TB-010 Legacy models, repository, and duplicate helpers

- **Proposed priority:** P3.
- **Status:** Open — maintenance finding; removal safety unverified.
- **Source evidence:** [route_item.dart](../lib/models/route_item.dart), [travel_old.dart](../lib/models/travel_old.dart), [CruiseRepository](../lib/data/cruise_repository.dart), and [number_localized.dart](../lib/utils/number_localized.dart) remain without found application imports/callers. `parseLocalizedNumber` also exists in [format.dart](../lib/utils/format.dart); old route/localization helpers remain under `lib/utils/`.
- **Potential impact:** Agents/maintainers may select obsolete persistence/models or duplicate behavior during fixes.
- **Confirmation level:** Definitions and search results are statically confirmed, not proof that all external uses are absent.
- **Next step:** Establish import/tooling/public API reachability and intended compatibility status before considering removal; no cleanup was performed in Phase 1.

## TB-011 Business logic and platform IO in presentation code

- **Proposed priority:** P2.
- **Status:** Open — architectural deviation confirmed; refactoring not authorized.
- **Source evidence:** [ExcursionEditScreen._buildPaymentPlan](../lib/screens/excursions/excursion_edit_screen.dart) computes payment remainders/parts. [showMapAppPicker](../lib/widgets/show_map_app_picker.dart) performs geocoding/platform operations. [ExcursionPaymentStatusExtension](../lib/models/excursions/excursion_payment_status_extension.dart) depends on Flutter presentation/localization.
- **Potential impact:** Business rules and IO are harder to validate independently, and similar UI paths may diverge.
- **Confirmation level:** Placement is statically confirmed; no incorrect payment or mapping behavior was demonstrated.
- **Next step:** Inventory shared rule consumers and behavior-preserving test seams for a separately scoped change, avoiding a broad architecture rewrite.

## TB-012 Document-sync and native regression coverage gaps

- **Proposed priority:** P1.
- **Status:** Open — test inventory gap; runtime correctness unknown.
- **Source evidence:** [TB-004 regressions](../test/tb004_unsafe_cleanup_test.dart) exercise full document sync and standalone cleanup with a fake remote. [P03.4 regressions](../test/p03_remote_document_corruption_test.dart) exercise metadata reads and execution against a loopback server. [url_document_service_test.dart](../test/url_document_service_test.dart) uses fake import/capture components. [iOS RunnerTests](../ios/RunnerTests/RunnerTests.swift), [macOS RunnerTests](../macos/RunnerTests/RunnerTests.swift), and [widget_test.dart](../test/widget_test.dart) are placeholders; no device integration directory was found.
- **Potential impact:** Data-integrity failures, native handoff loss, and PDF errors can escape existing regression coverage.
- **Confirmation level.** [TB-004 validation](architecture/implementation-plan.md#tb-004-validation) establishes cleanup containment. [P03.4 validation](architecture/implementation-plan.md#tb-003-remote-validation) covers corrupt remote metadata and invalidated plans. Broader document sync and native scenarios remain open.
- **Test isolation.** The maintainer observed a `MissingPluginException` during [UrlDocumentService tests](../test/url_document_service_test.dart) in the passing P03.5 suite. The specific cause remains unverified. In the future [Sync Coordinator work](architecture/implementation-plan.md#scheduling-and-acknowledgments), fixtures must control background synchronization, including scheduling and completion. Verify that no background work escapes the test or invokes an unconfigured platform plugin.
- **Next step.** Cover the [TB-001 document scenarios](architecture/target-architecture.md#121-document-integrity-scenarios) with synthetic stores, files and controlled remote responses. Include the contradictory unlink expectation in TB-017. Validate native handoff and capture separately on devices. External maintainers own execution under current agent restrictions.

## TB-013 CI test coverage and build reproducibility

- **Proposed priority:** P2.
- **Status:** Open — YAML gaps confirmed; hosted CI state unknown.
- **Source evidence:** [codemagic.yaml](../codemagic.yaml) selects Flutter `stable` in all three workflows, has no test step, and explicitly analyzes only in `ios_prep_unsigned`. Its Android step is named optional without a condition.
- **Potential impact:** SDK drift or untested regressions may reach release workflows; step names may mislead operators.
- **Confirmation level:** Repository configuration is statically confirmed; external triggers, runs, installed toolchains and policies were not checked.
- **Next step:** Review maintainer-owned validation gates, desired SDK pinning, and workflow expectations before a separate CI change. Do not trigger publishing workflows as a diagnostic shortcut.

## TB-014 Release signing and externally configured provisioning

- **Proposed priority:** P2.
- **Status:** Open — Android setting confirmed; iOS provisioning unverified.
- **Source evidence:** [android/app/build.gradle.kts](../android/app/build.gradle.kts) uses debug signing for release. [codemagic.yaml](../codemagic.yaml) uses external signing groups/variables and TestFlight publication; the [Xcode project](../ios/Runner.xcodeproj/project.pbxproj) includes Runner/Share Extension entitlements and App Group settings.
- **Potential impact:** Release artifact/signing expectations may not match the repository configuration; extension provisioning could fail if external profiles differ.
- **Confirmation level:** Android setting is statically confirmed; no iOS signing failure is asserted.
- **Next step:** Have the release owner verify intended Android distribution and Runner/extension profile capabilities in a separately authorized review. Never expose signing credentials. Signing was left unchanged in Phase 1.

## TB-015 Share staging and temporary-file lifecycle

- **Proposed priority:** P2 for staging cleanup, P1 for potential silent replacement of pending content.
- **Status:** Open — storage paths confirmed; lifecycle completeness unverified.
- **Source evidence:** [MainActivity.copyUriToCache](../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/MainActivity.kt) creates share cache files; [ShareViewController](../ios/Share%20Extension/ShareViewController.swift) copies shared files into the App Group; [ShareIntakeService](../lib/services/share/share_intake_service.dart) clears queue entries; [UrlDocumentService.saveSnapshot](../lib/services/documents/url_document_service.dart) cleans its PDF in `finally`.
- **Potential impact:** Abandoned files may accumulate, or queued references to evicted temporary files may become unusable. PDF cleanup does not establish complete staging cleanup.
- **Confirmation level:** Paths and individual cleanup operations are statically confirmed; retention/loss scenarios need investigation.
- **Additional evidence.** The [iOS extension](../ios/Share%20Extension/ShareViewController.swift#L465) removes an existing destination before copying. Its [naming helpers](../ios/Share%20Extension/ShareViewController.swift#L533) reuse supplied names. Two pending shares with the same name can therefore refer to replaced content. [Android](../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/MainActivity.kt#L84) uses a single pending list before event delivery and [UUID-suffixed cache files](../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/MainActivity.kt#L208) for content URIs. [Queue removal](../lib/services/share/share_intake_service.dart#L168) changes batch records without deleting staging copies.
- **Separate native scope.** Verify two same-name files with different bytes, rapid initial deliveries, eviction, cancellation, dismissal, assignment and restart. Include TB-008 debug images. Never infer permission to remove imported originals from staging cleanup.

## TB-016 Platform/support scope and demo fixture currency

- **Proposed priority:** P3.
- **Status:** Open — documentation/fixture differences confirmed; product intent unknown.
- **Source evidence:** Public [support](index.md) and [privacy](privacy.md) pages describe iPhone, while Android integration exists. Privacy text does not describe WebView/geocoding or staging paths. [install_android_emulator.ps1](../demo/screenshot_seed/install_android_emulator.ps1) emits schema 3 and overwrites emulator preferences; its README describes current payloads.
- **Potential impact:** Platform/data-flow expectations may be unclear; screenshot fixtures rely on migration rather than directly representing schema 4.
- **Confirmation level:** Text and script contents are statically confirmed. Intentional iPhone-only publication and fixture compatibility remain unverified; this is not a legal compliance assessment.
- **Next step:** Ask the product owner to define supported/public platform scope and have maintainers validate synthetic fixture migration. Support/privacy pages and the seed script were left unchanged in Phase 1.

## TB-017 Inconsistent final unlink and owner deletion

- **P07 Completed for the isolated implementation scope.** [Package C acceptance](architecture/validation.md#package-c-local-commands) covers local lifecycle decisions. Legacy regression evidence, integration and production activation checks remain open.

- **Priority / status.** P1, open. TB-001 mutation and lifecycle scope. The product owner has not observed soft or hard deletes in ordinary use. The specific device history is unknown.
- **Source evidence.** [DocumentAttachmentService](../lib/services/documents/document_attachment_service.dart#L63) checks the last reference after cruise detach at line 85. Excursion, TravelItem, PortCall and SeaDay check after attach at lines 128, 200, 272 and 344. Their detach methods return after saving the link change without that check. The [SeaDay test](../test/sea_day_document_support_test.dart#L108) expects an active record after the sole unlink, unlike the [cruise test](../test/app_sync_service_test.dart#L645) and the [repository rule](../AGENTS.md#7-document-safeguards).
- **Owner deletion.** [CruiseStore.deleteCruise](../lib/store/cruise_store.dart#L446) clears only direct links. Individual child deletion clears the respective child links. [Reference counting](../lib/services/documents/document_reference_cleanup_service.dart#L30) includes stored descendants of deleted cruises. Historical links can therefore prevent a soft delete. [DocumentStore.restoreDocument](../lib/store/document_store.dart#L87) has no production caller found. The [linked-record lookup](../lib/services/documents/document_attachment_service.dart#L478) skips missing records but can still return deleted ones.
- **Acceptance.** Use the same coordinated last-active-reference decision for all five owners, including cruise deletion. Protect live links across cruises, preserve historical information and block unsafe cleanup on unresolved use. Verify persisted metadata, visibility and restart. Avoid retrospectively deleting every unlinked record. The restoration UI is deferred to [PB-001](product-backlog.md#pb-001-document-trash-and-restoration-ui).

## TB-018 Document scheduling and cross-resource sync recovery

- **Priority / status.** P1, open. TB-001 coordinator and release dependency. Source ordering is confirmed. Actual failed or repeated transfers require controlled validation.
- **Source evidence.** [AppSyncService](../lib/sync/app_sync_service.dart#L148) runs cruise sync before documents. A link can reach the server before its file. [Owner deletion](../lib/store/cruise_store.dart#L464) awaits secondary cleanup before notifying and scheduling, so an exception can suppress both. [Store timers](../lib/store/cruise_store.dart#L768) can be cancelled on disposal. [Follow-up](../lib/store/cruise_store.dart#L731) relies on cruise equality, leaving no durable document-specific retry.
- **Repeated cycles.** [One analysis](../lib/services/documents/document_sync_orchestration_service.dart#L73) feeds [full sync](../lib/services/documents/document_sync_execution_service.dart#L59) until completion or plan invalidation. Since P02, later runs also preserve matching tombstones in phase 6. [One-sided records](../lib/services/documents/document_sync_planning_service.dart#L10) still trigger file transfers even when deleted. An earlier partial removal can therefore lead to reuploads or repeated attempts to transfer a missing file. If both records are already missing, a stale device can republish an old active copy. Reconciliation by ID cannot infer an omitted final unlink.
- **Observability.** [Phase results](../lib/models/documents/document_full_sync_execution_result.dart#L39) contain completed IDs. The [manual screen](../lib/screens/sync/sync_progress_screen.dart#L209) displays transient planned counts. [Phase 6](../lib/services/documents/document_sync_execution_service.dart#L291) reports zero items and no completed hard deletes. It logs the count of supplied candidates it skips without persisting a retry. [Failure reporting](../lib/sync/app_sync_service.dart#L234) selects the first error.
- **Ambiguous remote write acknowledgment.** The independent P03.4 review identified a static data-integrity risk in [`_executeRemoteSoftDeletePropagations`](../lib/services/documents/document_sync_execution_service.dart#L498). With multiple remote soft deletes pending, the server could commit a metadata PUT and lose its response. On error the executor [restores the previous record in memory](../lib/services/documents/document_sync_execution_service.dart#L534). A subsequent whole-collection PUT could overwrite the committed tombstone. The scenario has not been reproduced.
- **Separate staged investigation.** Use a synthetic server that commits the first PUT before dropping its response. Inspect server state, later requests and reported outcomes. Require preservation of committed tombstones, no dependent writes from uncertain state, explicit handling of ambiguous acknowledgments and reconciliation against trusted remote state before retry. Report confirmed successes, failures and unresolved outcomes accurately.
- **Acceptance.** Test interrupted publication and deletion on two devices, including restart, offline return and metadata-only changes. Persist independent confirmations, retries and reasons for deferral. Prove convergence without repeated transfers or resurrection. Follow-up work must respect TB-004.

## TB-019 Import and file transfer integrity

- **Priority / status.** P1, partially resolved. TB-001 cross-store recovery and transport dependency. The remaining import and transfer failure windows are confirmed in source. Actual content loss is unverified.
- **Completed scope.** [P03.5](architecture/implementation-plan.md#document-path-validation) closed the logical identity and original path defect. A foreign path could cause an overwrite or publish a different document's bytes. No production loss was established.
- **Package C / P07 · URL import integrity.** [UrlDocumentService.normalizeSourceUrl](../lib/services/documents/url_document_service.dart#L41) checks the HTTP(S) scheme. [DocumentRecord](../lib/models/documents/document_record.dart#L211) also requires a nonempty host. A hostless URL can therefore pass the first check and fail metadata validation after [bytes have been written](../lib/services/documents/document_import_service.dart#L179). The [accepted isolated commands](architecture/validation.md#package-c-local-commands) validate source and effective hosts before staging, enforce symmetric provenance checks and protect newer unlinks. The legacy exposure remains open until controlled replacement.
- **Mandatory release gate.** [Physical resource collisions](architecture/target-architecture.md#physical-document-path-collisions) remain open. Check combined local and remote metadata against actual iOS, Android and supported WebDAV behavior after P18 implementation and before production activation. Preserve historical identities. [Package A](architecture/implementation-plan.md#remaining-p03-work) covers logical metadata, B/P04–P05 verifies local inventory, C/P07 verifies import reuse and G/P13 verifies decoded transfer length and SHA-256 before publication or acknowledgment.
- **Source evidence.** [DocumentImportService](../lib/services/documents/document_import_service.dart#L255) can reuse an active hash without checking the stored file. New bytes precede metadata, which precedes [owner assignment](../lib/services/documents/cruise_document_section_service.dart#L97). Interruptions can leave files without records or active records without links. [Shared URL assignment](../lib/screens/share/pending_share_assignment_screen.dart#L210) can complete the PDF before linking the URL and removing the pending entry.
- **Transfer evidence.** [Remote download](../lib/services/documents/document_remote_store.dart#L111) writes directly to the destination. [Recovery planning](../lib/services/documents/document_local_file_recovery_planning_service.dart#L17) covers missing local files for two active records. [Execution](../lib/services/documents/document_sync_execution_service.dart#L452) verifies existence without checking original size or hash. No corresponding repair plan for a missing remote file with matching active metadata was found.
- **Acceptance.** Interrupt each import and transfer boundary. Recover or flag missing originals without treating unknown files as trash. Preserve IDs and original SHA-256 across original and adaptive GZIP transport, reject malformed or oversized downloads, and avoid reuploading unchanged legacy files. User-visible filenames are deferred to [PB-002](product-backlog.md#pb-002-user-friendly-document-filenames).

## TB-020 Travel model contents in diagnostic output

- **Proposed priority and status.** P2, open. During P03.3 the maintainer observed a complete `HotelItem` representation in test output. Release-build behavior, production exposure and log retention remain unverified.
- **Source evidence.** [`_TravelEditScreenState._load`](../lib/screens/travel/travel_edit_screen.dart#L59) passes the loaded travel item to `debugPrint` through string interpolation. The hotel branch of [`_TravelListScreenState._create`](../lib/screens/travel/travel_list_screen.dart#L138) also prints the newly constructed item. The [hotel editor test](../test/p03_editor_nullable_mutation_test.dart#L27) exercises the editor path.
- **Potential exposure.** [HotelItem.props](../lib/models/travel/hotel_item.dart#L154) includes travel dates, notes, prices, currencies, company and hotel names, locations, addresses, booking references and other personal travel information. The actual contents depend on the populated fields and runtime representation.
- **Acceptance.** Remove unnecessary whole-model dumps. Limit necessary diagnostics to non-sensitive operational details. Capture output with synthetic values during creation, loading and editing. Verify that neither model dumps nor sensitive fields appear in logs, and check release-build behavior separately.

## TB-021 Local commit cost for large original inventories

- **Status.** Open. Assess before production activation of Package B.
- **Source evidence.** [LocalPersistence.commit](../lib/persistence/local_persistence.dart) and [ready recovery](../lib/persistence/generation_protocol.dart) each request an [inventory](../lib/persistence/original_inventory.dart). Even a cruise-only edit can enumerate and hash every original multiple times while holding the serialized writer. Device latency and energy costs remain unmeasured.
- **Acceptance.** Measure bytes read, hash passes, commit latency and time waiting for the writer with small and large synthetic inventories on Android, iOS and iPadOS. Compare cruise-only edits, metadata changes, new originals and interrupted replay. Resolve unacceptable costs before activation while preserving independent byte verification, missing-file handling, recovery and receipt integrity. No caching change is part of this correction.

## TB-022 Unrelated original mismatch can block cruise recovery

- **Status.** Open. Resolution and passing regression coverage are required before local production activation.
- **Source evidence.** During recovery of a ready intent before the pointer switch, the [complete inventory comparison](../lib/persistence/generation_protocol.dart#L300) runs after the targeted publication check and outside its read-only recovery handler. A mismatch in an unrelated original can prevent `read` and `withReader` from returning an otherwise verified committed cruise snapshot.
- **Acceptance.** Interrupt a synthetic transaction after readiness, change or remove an unrelated original and reopen through both reader APIs. Verify access to the unambiguous committed cruise revision, preservation of the intent and recovery evidence, and no unsafe publication or acknowledgment. Verify that ambiguous pointers and invalid generations still block access and that retry after the mismatch is resolved completes exactly once.
