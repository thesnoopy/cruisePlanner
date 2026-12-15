# Technical backlog

This backlog records the completed static audit and the product owner's additional report. It does not authorize implementation, live production data access, remote WebDAV access, offline backup inspection, or prohibited commands. No item was investigated through runtime execution or fixed in Phase 1. Follow [AGENTS.md](../AGENTS.md).

Priorities are proposed: **P1** potential data loss/persistence integrity or essential validation of those paths; **P2** functional correctness, release reliability, or operational risk; **P3** maintenance/cosmetic work. A confirmed source condition is not proof of its suspected runtime impact. IDs are stable and must not be renumbered when priorities change.

## TB-001 Multi-device itinerary and excursion loss

- **Proposed priority:** P1 — potential data loss. First practical use case for the future bug-analysis skill; that skill was not created in Phase 1.
- **Status:** User-reported, supported by backup size observations, not yet reproduced.
- **Root cause:** Unknown.
- **Evidence:** The product owner reports that itinerary items and excursions unexpectedly disappear after multiple synchronization cycles between several devices. They report the following WebDAV backup history; no actual backup file was accessed or inspected by the agent.

| Reported backup timestamp | Approximate size |
| --- | --- |
| December 7, 2026, 20:07:32 | 66 KB |
| December 7, 2026, 20:14:14 | 50 KB |
| Subsequent backups | Approximately 50 KB |

- **Evidence limits:** The reported reduction is approximately 24%. The actual JSON contents have not been compared. Timestamp timezone was not supplied, and backup timestamps do not necessarily identify the time of the underlying loss. Size reduction alone does not establish missing entities, a root cause, or a specific responsible device/app version.
- **Potential impact:** Loss of persisted itinerary/excursion records, or stale/inconsistent UI that makes intact records appear missing. These outcomes must be distinguished explicitly.
- **Potentially affected areas:** `CruiseStore` instances and local persistence; sync baselines; three-way merge; soft-delete handling; reconciliation; schema migration; and location references. Relevant source entry points are [CruiseStore](../lib/store/cruise_store.dart), [CruiseSyncService](../lib/sync/cruise_sync_service.dart), [WebDavSync](../lib/sync/webdav_sync.dart), and [cruise_persistence_migration.dart](../lib/sync/cruise_persistence_migration.dart). These are investigation candidates, not evidence that any one caused the report.
- **Confirmation level:** User report and user-supplied size observations only; persisted loss, reproduction, and cause require further investigation. Do not equate this report with another backlog hypothesis.
- **Recommended first step:** In a separate explicitly authorized analysis task, compare relevant local offline JSON backup copies read-only within the approved data scope and the [offline diagnostic safeguards](../AGENTS.md#offline-diagnostic-data). Compare schema, cruise/child IDs, collection counts, update/delete timestamps, and location references; separate absent records from tombstones and display filtering. Then establish whether persisted differences explain the UI report before tracing source paths. Any restoration requires separate explicit authorization.
- **Historical Phase 1 scope:** This issue was recorded only. No actual backups were accessed, restored, modified, or compared; the issue was neither investigated nor fixed. Future investigation or implementation requires separate explicit authorization.

## TB-002 Document metadata sync has no conditional ETag writes

- **Proposed priority:** P1.
- **Status:** Open — static finding; concurrent data-loss scenario not reproduced.
- **Source evidence:** [DocumentRemoteStore.writeDocuments](../lib/services/documents/document_remote_store.dart) writes the complete metadata payload with `client.write`; [DocumentSyncExecutionService](../lib/services/documents/document_sync_execution_service.dart) rereads/updates metadata without a conditional write contract. Cruise `WebDavSync.uploadCruises` uses ETag conditions separately.
- **Potential impact:** Concurrent devices could overwrite each other's document metadata/link availability despite a prior reread.
- **Confirmation level:** Absence of conditional writes is statically confirmed; lost-update behavior requires controlled validation.
- **Next step:** Reproduce two independent metadata writers against a synthetic loopback/fake remote, including upload, deletion, and retry interleavings. Do not assume the cruise protocol already protects documents.

## TB-003 Corrupt local document metadata can become an empty save base

- **Proposed priority:** P1.
- **Status:** Open — static finding; overwrite/recovery consequences not reproduced.
- **Source evidence:** [DocumentStore._loadRecordMap](../lib/store/document_store.dart) returns an empty map for invalid shapes/parse failures and skips invalid records; `saveDocument`/`saveDocuments` persist the resulting map through `_persistRecordMap`.
- **Potential impact:** A subsequent save could replace recoverable metadata with an incomplete collection; users may lose access to otherwise present files.
- **Confirmation level:** Read/write behavior is statically confirmed; actual corruption sources and user impact require investigation.
- **Next step:** Use malformed synthetic preferences and a controlled save to characterize preservation, diagnostics, and recovery requirements before proposing any persistence change.

## TB-004 Hard-delete reference safety and stale cleanup plans

- **Proposed priority:** P1.
- **Status:** Open — static guard gap; unsafe deletion not reproduced.
- **Source evidence:** [DocumentCleanupPlanningService.planCleanupCandidates](../lib/services/documents/document_cleanup_planning_service.dart) selects records deleted on both sides. [DocumentSyncExecutionService._executeHardDeletes](../lib/services/documents/document_sync_execution_service.dart) deletes remote/local files and metadata without a visible fresh owner-reference check immediately before deletion. [DocumentReferenceCleanupService.countDocumentReferences](../lib/services/documents/document_reference_cleanup_service.dart) is used elsewhere in lifecycle handling.
- **Potential impact:** Concurrent relinking/restoration or inconsistent metadata could make an earlier cleanup plan unsafe. Owner deletion and reference counting also need explicit lifecycle expectations.
- **Confirmation level:** Selection and missing final check are statically confirmed; harmful interleavings are unverified.
- **Next step:** Build synthetic lifecycle scenarios with all five owner types, relinking during sync, tombstones, owner deletion, and partial remote/local failures; verify actual reference safety before changing cleanup.

## TB-005 Multiple CruiseStore instances and stale-state/concurrent-write risks

- **Proposed priority:** P1.
- **Status:** Open — architecture confirmed; residual integrity risk unverified.
- **Source evidence:** [HomeScreen](../lib/screens/home_screen.dart), [CruiseHubScreen](../lib/screens/cruise_hub_screen.dart), and [DocumentAttachmentService](../lib/services/documents/document_attachment_service.dart) construct independent stores. [CruiseStore._performAppSync](../lib/store/cruise_store.dart) reloads/reconciles; notifications remain instance-local. Existing [app sync tests](../test/app_sync_service_test.dart) cover several concurrent-edit cases.
- **Potential impact:** Open screens can retain stale snapshots; overlapping read/modify/write operations may have effects beyond covered reconciliation cases. UI staleness alone is not persisted data loss.
- **Confirmation level:** Multiple instances and notification boundaries are statically confirmed; additional destructive interleavings require reproduction. No causal link to TB-001 is established.
- **Next step:** Trace ownership, reloads, persistence and notifications in controlled two-store scenarios; separately assert stored JSON, ID lookups, and rendered UI before recommending a state-management change.

## TB-006 iOS share-intake crash recovery

- **Proposed priority:** P1.
- **Status:** Open — static handoff gap; loss on termination unverified.
- **Source evidence:** [AppDelegate.readQueuedSharedBatches](../ios/Runner/AppDelegate.swift) removes shared defaults during reading; [ShareIntakeService._captureSharedItems](../lib/services/share/share_intake_service.dart) persists the Flutter batch later. No durable acknowledgment spanning those steps is visible.
- **Potential impact:** Incoming shares might be lost if the main app terminates between native consumption and Flutter persistence.
- **Confirmation level:** Ordering is statically confirmed; actual crash-window behavior requires native validation.
- **Next step:** Use synthetic shares and controlled termination at handoff boundaries in a separately authorized device test; characterize replay/duplication as well as loss.

## TB-007 Cruise.deckname missing from equality properties

- **Proposed priority:** P2.
- **Status:** Open — confirmed source inconsistency; runtime effect unverified.
- **Source evidence:** [Cruise](../lib/models/cruise.dart) includes `deckname` in `copyWith` and serialization but omits it from `props`. [CruiseSyncService._classifyEntityChange](../lib/sync/cruise_sync_service.dart) uses equality for change classification.
- **Potential impact:** Equality-based consumers may miss a deck-name-only difference, depending on timestamps and other changed fields.
- **Confirmation level:** Omission is statically confirmed; user-visible or sync loss has not been reproduced.
- **Next step:** Compare otherwise identical models and merge inputs differing only in `deckname`, controlling timestamps; define a focused regression before any fix.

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
- **Source evidence:** [test/](../test/) contains service/widget regressions but no direct full `DocumentSyncExecutionService`/remote-cleanup suite found. [url_document_service_test.dart](../test/url_document_service_test.dart) uses fake import/capture components. [iOS RunnerTests](../ios/RunnerTests/RunnerTests.swift), [macOS RunnerTests](../macos/RunnerTests/RunnerTests.swift), and [widget_test.dart](../test/widget_test.dart) are placeholders; no device integration directory was found.
- **Potential impact:** Data-integrity failures, native handoff loss, and PDF errors can escape existing regression coverage.
- **Confirmation level:** Inventory is statically confirmed; no coverage percentage or passing test status is claimed.
- **Next step:** Plan focused synthetic regressions for metadata conflicts/corruption, cleanup, partial failures, retries, and native handoff/capture. External maintainers own execution under current agent restrictions.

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

- **Proposed priority:** P2.
- **Status:** Open — storage paths confirmed; lifecycle completeness unverified.
- **Source evidence:** [MainActivity.copyUriToCache](../android/app/src/main/kotlin/de/mailsmart/cruiseplanner/MainActivity.kt) creates share cache files; [ShareViewController](../ios/Share%20Extension/ShareViewController.swift) copies shared files into the App Group; [ShareIntakeService](../lib/services/share/share_intake_service.dart) clears queue entries; [UrlDocumentService.saveSnapshot](../lib/services/documents/url_document_service.dart) cleans its PDF in `finally`.
- **Potential impact:** Abandoned files may accumulate, or queued references to evicted temporary files may become unusable. PDF cleanup does not establish complete staging cleanup.
- **Confirmation level:** Paths and individual cleanup operations are statically confirmed; retention/loss scenarios need investigation.
- **Next step:** Map ownership from intake through assignment, dismissal, cancellation, failure, and restart using synthetic files; include TB-008 debug images in the lifecycle review.

## TB-016 Platform/support scope and demo fixture currency

- **Proposed priority:** P3.
- **Status:** Open — documentation/fixture differences confirmed; product intent unknown.
- **Source evidence:** Public [support](index.md) and [privacy](privacy.md) pages describe iPhone, while Android integration exists. Privacy text does not describe WebView/geocoding or staging paths. [install_android_emulator.ps1](../demo/screenshot_seed/install_android_emulator.ps1) emits schema 3 and overwrites emulator preferences; its README describes current payloads.
- **Potential impact:** Platform/data-flow expectations may be unclear; screenshot fixtures rely on migration rather than directly representing schema 4.
- **Confirmation level:** Text and script contents are statically confirmed. Intentional iPhone-only publication and fixture compatibility remain unverified; this is not a legal compliance assessment.
- **Next step:** Ask the product owner to define supported/public platform scope and have maintainers validate synthetic fixture migration. Support/privacy pages and the seed script were left unchanged in Phase 1.
