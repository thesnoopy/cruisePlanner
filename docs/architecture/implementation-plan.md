# Cruise Planner 2.0 implementation and migration plan

**Baseline** — `b9264d9`, branch `fix/TB-001-multi-device-sync-data-loss`, 2026-12-16. P00 covered documentation only. See [TB-004 validation](#tb-004-validation) for P01 and P02, [TB-003 local validation](#tb-003-local-validation) for P03.1, [TB-007 validation](#tb-007-validation) for P03.2, [nullable field validation](#nullable-field-validation) for P03.3, [TB-003 remote validation](#tb-003-remote-validation) for P03.4, [document path validation](#document-path-validation) for P03.5, [cruise preference validation](#cruise-preference-validation) for P03.6 and [cruise JSON validation](#cruise-json-validation) for P03.7.

[Target Architecture 2.0](target-architecture.md) defines the required outcomes and acceptance scenarios. This plan specifies ordering, implementation contracts and evidence. [AGENTS.md](../../AGENTS.md) governs execution. Neither a phase entry nor architectural approval authorizes changes, production access, migration or restoration. Each task needs an explicit scope and file allowlist.

## Approved directions

The product owner approved these directions for the initial architecture release. Later phases review mechanisms and evidence. Escalate demonstrated incompatibilities or necessary scope changes before proceeding.

| Area | Binding decision | Evidence due |
| --- | --- | --- |
| Local state | Immutable generations, one shared commit pointer and recoverable transaction intent. Safely retain and reclaim obsolete generations independently of document deletion. | P04–P05 recovery tests and platform-specific durability proof after P18 implementation, before activating the P10 cutover |
| Editing | Preserve unrelated concurrent changes. Require explicit user choice on same-field draft conflicts. Preserve existing immediate creation and cancellation behavior. | P06 and P10 command and editor tests |
| Reconciliation | Protect conflicting versions without a reliable baseline. Keep cruise tombstones until explicitly approved otherwise. Reconcile remote configuration changes explicitly. | P08, P11 and P15 |
| Document lifecycle | Order and identify decisions, retain permanent history and prohibit physical deletion when the confirmed date is unknown. Irreversible cleanup stays disabled throughout the initial release. | P01–P02 containment, P07 lifecycle, P18 release proof |
| Publication | Use conditional durable link reservations subject to concurrency and recovery validation. Never prune remote backups automatically. | P12 and P15 |
| Scheduling | Start with the retry and timeout settings below and validate them under load, outages and suspension. | P08 and P18 |
| Deployment | Prove server-side exclusion of incompatible writers. Obtain separate approval for the operational production migration procedure. | P16 and P18 |

**Scope exclusion.** The historical `feature/document-assistant` branch was experimental. Do not preserve its APIs, add adapters, plan a merge or integration, change branches or make it a release dependency. Preserve the existing production import, attachment, URL, PDF and native share flows. [PB-001 and PB-002](../product-backlog.md) remain deferred. Technical restoration and stable document identity remain required. TB-006 and TB-015 are separate native work unless a demonstrated dependency requires new authorization.

## Implementation packages

**Package A is Completed.** The [517 passing tests](validation.md#cruise-json-structure-and-schema) belong to the earlier P03.7 baseline. **Packages B and C are Completed for the isolated implementation scope.** Packages D–H remain pending. A package can cover multiple phases in one task with relevant tests and documentation. No package or follow-on work starts without explicit authorization.

| Package | Phases and shared outcome | Integration checks when compilable |
| --- | --- | --- |
| A | **Completed** · P03 including P03.8. [Shared model and codec contracts](#remaining-p03-work) for migration and sync. | Rejection without side effects and supported legacy round-trips. |
| B | **Completed** · P04–P05. [Isolated local generations and migration](persistence-and-sync.md#isolated-local-generations). | [Maintainer results and independent acceptance](validation.md#package-b-local-persistence) cover the isolated implementation. Local activation remains blocked. |
| C | **Completed** · P06–P07. Targeted commands and document lifecycle decisions share the full local state. | [Maintainer results and independent acceptance](validation.md#package-c-local-commands) cover the isolated implementation. Production activation remains blocked. |
| D | P08. Make scheduling and acknowledgments durable on P04. | Delayed fake IO, restart and intervening edits. |
| E | P09–P10. Wire shared authorities and reactive consumers together after B, C and D. Prepare exclusive local cutover. | Ownership, publication, drafts and payment interactions. |
| F | P11–P12. Reconcile against current state before conditional WebDAV writes and verified backups. | Both TB-001 patterns, conflicts, races and uncertain responses. |
| G | P13–P15. Build adaptive compression, transfer integrity and discovery on P12. Publication requires both. | Bounded transfers, incomplete discovery, reservations and failure recovery. |
| H | P16–P18. Implement migration and isolated rehearsal, prepare safe retirement and the release candidate. | Rehearse cutover and recovery, check writer reachability and prepare final acceptance. |

D can build on P04 independently of C. P13 and P14 share P12 as their prerequisite. P10 supplies integrated interfaces to P11 without activating them on real data. P16 supplies the isolated migration and recovery rehearsal for P17. The [activation rules](#activation-and-retirement) govern any retirement still awaiting proof.

## Phase tracking

Keep the phase IDs, prerequisites and acceptance criteria below. Dependencies require the earlier implementation outputs for integration. Explicit evidence gates still control corrections, activation, retirement and release. Preserve completed historical decisions. For new work mark **Implemented** when scoped code, tests, relevant documentation and static checks are complete. Record pending checks and link the [validation record](validation.md#intermediate-and-release-validation). Reserve **Completed** for reviewed acceptance against all applicable criteria. P18 implementation ends with release preparation. Runtime acceptance follows, and even successful acceptance grants no deployment authority.

| ID | Scope and related findings | Depends on | Status | Acceptance criteria |
| --- | --- | --- | --- | --- |
| P00 | Technical contracts, agent guidance and phase tracking for TB-001 and integrity dependencies | None | Documented | Instructions, current-state references, decision record, gates and phase dependencies agree. Static checks only. |
| P01 | TB-004 focused Stage A tests for unsafe cleanup, TB-012 coverage | P00 | Completed | The maintainer reproduced unsafe deletion in six cases. The soft-delete control passed. Stage B received separate approval. |
| P02 | TB-004, TB-018 disable destructive cleanup in planner and executor | P01 | Completed | Full sync and standalone phase 6 preserve originals and metadata even with a stale plan. Skipped deletions never count as completed. [Stage C accepted containment](#tb-004-validation). |
| P03 | TB-003, TB-005, TB-007, TB-019 strict codecs and model contracts | P02 | Completed | Invalid local and remote inputs cannot become save bases. Legacy fixtures round-trip. Equality and explicit clearing agree with serialization. |
| P03.1 | TB-003 local document metadata corruption protection | P02 | Completed | Invalid local metadata blocks mutations and retains the exact stored value. Valid and legacy records remain writable. [Stage C accepted the local correction](#tb-003-local-validation). |
| P03.2 | TB-007 cruise equality | P02 | Completed | Cruises differing only in `deckname` compare unequal, including a missing versus a populated name. [Stage C accepted the correction](#tb-007-validation). |
| P03.3 | TB-005 nullable model mutations and editor saves | P02 | Completed | [Stage C accepted](#nullable-field-validation) explicit clearing across 34 model fields, compatible legacy calls and the tested editor safeguards. |
| P03.4 | TB-003 remote document metadata corruption protection | P02 | Completed | [Stage C accepted](#tb-003-remote-validation) complete remote reads, explicit resource presence and invalidation of dependent actions after an untrusted reread. |
| P03.5 | TB-019, TB-003 document identity and original path integrity | P02 | Completed | [Stage C accepted](#document-path-validation) the shared logical path contract for local and remote reads and writes. The [physical collision gate](target-architecture.md#physical-document-path-collisions) remains open. |
| P03.6 | TB-001, TB-003, TB-005 cruise preference and baseline presence | P02 | Completed | [Stage C accepted](#cruise-preference-validation) strict key selection, write blocking after failed loads and validation before sync. |
| P03.7 | TB-001, TB-003 cruise JSON structure and schema validation | P03.6 | Completed | [Stage C accepted](#cruise-json-validation) shared validation before migration and model decoding. |
| P03.8 | Cruise and child identity uniqueness within A | P03.7 | Completed | Reject ambiguous identities before indexing, migration or writes. Preserve valid historical IDs and shared references. |
| P04 | TB-001, TB-003, TB-005, TB-018, TB-019 local commit infrastructure | P03 | Completed | Interruption at every boundary selects a consistent generation or blocks uncertain writes. Reclamation preserves recovery dependencies. |
| P05 | TB-001, TB-003, TB-005, TB-019 preferences migration | P04 | Completed | Repeatable migration preserves identities, original inventory, baselines, pending changes and unchanged source values. |
| P06 | TB-001, TB-005, TB-007 targeted commands | P04 | [Completed](validation.md#package-c-local-commands) | Independent edits survive, nullable clears work, stale targets fail and root edits preserve hidden children. Enforce the [payment editing rules](target-architecture.md#excursion-payment-editing) on current state. |
| P07 | TB-004, TB-005, TB-017–TB-019 document lifecycle, imports and assignment | P06 | [Completed](validation.md#package-c-local-commands) | Five owners share final-unlink rules. Concurrent imports deduplicate safely. Interrupted assignments replay once. Retention and explicit restoration preserve history. |
| P08 | TB-001, TB-005, TB-018 durable sync coordinator | P04 | Pending | Single flight, bounded retries, restart, manual join and revision-aware acknowledgments work with delayed fake IO. |
| P09 | TB-005, TB-017–TB-019 composition root and consumer migration | P05, P07, P08 | Pending | Every consumer uses the same injected authorities. No independent writable fallbacks or screen-owned disposal in the replacement path. |
| P10 | TB-001, TB-005, TB-017–TB-019 reactive UI and exclusive local cutover | P09 | Pending | Platform durability verified. Both stores publish consistently, drafts and back-stack views survive updates, legacy writers and timers disconnected. Verify localized payment confirmation, blocking and correction flows. |
| P11 | TB-001, TB-002, TB-005, TB-017, TB-018 cruise and document reconciliation | P10 | Pending | Both loss patterns prevented in both directions and nested paths. Legitimate deletes and unlinks survive. Repeated merges converge. |
| P12 | TB-001–TB-003, TB-018 protected WebDAV adapter and backups | P11 | Pending | Conditional writes, exact prior bytes, race detection, cancellation and safe refusal on missing guarantees verified. |
| P13 | TB-018, TB-019 adaptive compression and transfer integrity | P12 | Pending | Bounded original and GZIP transfers verify decoded length and hash, preserve good copies and reuse unchanged originals. |
| P14 | TB-001, TB-012, TB-018 manifest and per-cruise discovery | P12 | Pending | Only changed or uncertain resources transfer. Partial listings, incompatible schemas and missing manifests never trigger unsafe writes. |
| P15 | TB-001, TB-002, TB-004, TB-017–TB-019 cross-resource publication | P13, P14 | Pending | Link reservations survive races and replay. No unverified new reference, premature deletion or redundant confirmed transfer. |
| P16 | TB-001–TB-004, TB-018, TB-019 remote migration and cutover rehearsal | P15 | Pending | Concurrent starts, interruptions, stale writers and offline upgrades preserve one authority, exact backups and unsynced changes on isolated systems. |
| P17 | TB-001, TB-005, TB-010, TB-018 retire obsolete writers | P16 | Pending | Static reachability and runtime ownership checks show no legacy writer. Upgrade and recovery readers still work. |
| P18 | All applicable P1 gates and TB-012 full acceptance | P17 | Pending | Functional, platform, multi-device, recovery and protocol evidence reviewed independently. Release blockers cleared or release withheld. |

## TB-004 validation

The assessment covers the P01 and P02 working tree changes based on `0f00442`. The maintainer supplied the following results for the [synthetic regression suite](../../test/tb004_unsafe_cleanup_test.dart) and related checks.

| Checkpoint | Observed result |
| --- | --- |
| P01 · Stage A RED | All 6 regression cases failed at the preservation assertion. Both full sync and standalone phase 6 removed local and remote originals and metadata. The single soft-delete control passed. |
| P02 · Stage B GREEN | Before the lint-only edit, 7 tests passed in the regression suite, 51 in the focused integration run and 119 in the full suite. |
| P02 · Final checks | After the test-only `use_null_aware_elements` correction, all 7 regression tests passed again. The final analyzer reported “No issues found”. |
| P02 · Independent review | No findings within the two reviewed production files, the [cleanup planner](../../lib/services/documents/document_cleanup_planning_service.dart) and [sync executor](../../lib/services/documents/document_sync_execution_service.dart). |

**Stage C decision.** P01 and P02 meet the containment criteria for [TB-004](../technical-backlog.md#tb-004-hard-delete-reference-safety-and-stale-cleanup-plans). The planner produces no candidates. The executor independently skips supplied candidates and reports zero completed hard deletes. Phase 5 still propagates soft deletes. Safe physical deletion remains deferred to separately approved work. The P18 platform and multi-device gates remain open.

## TB-003 local validation

P03.1 covers the working tree based on `aad495a`, including [DocumentStore](../../lib/store/document_store.dart#L113) and the [regression suite](../../test/tb003_document_corruption_test.dart). The maintainer reported the following results using synthetic records and mocked SharedPreferences for the local regressions.

| Checkpoint | Observed result |
| --- | --- |
| Stage A RED | 22 expected failures across 11 corrupt inputs exercised through both single and batch saves. All 5 positive controls passed. |
| Stage B GREEN | All 27 unchanged regression tests passed, including rejection and exact preservation of the original preference after reload. |
| Integration and analysis | 92 focused integration tests and 146 full-suite tests passed. `flutter analyze` reported “No issues found”. |
| Independent review | The review found no architectural concerns within the submitted production diff. |

**Stage C decision.** P03.1 is complete. Static comparison confirmed [legacy deletion flag compatibility](documents.md#local-metadata-validation). The three other mutation paths share the validated reader. Their corruption handling was checked statically. P03 remains open. [TB-003](../technical-backlog.md#tb-003-corrupt-local-document-metadata-can-become-an-empty-save-base) is partially resolved. At this checkpoint remote validation, replacement JSON persistence and preferences migration were pending. [P03.4](#tb-003-remote-validation) subsequently completed remote read protection.

## TB-007 validation

P03.2 covers the working tree based on `13766b6`. The maintainer reported the following results for the [synthetic equality tests](../../test/tb007_cruise_equality_test.dart) and full validation.

| Checkpoint | Observed result |
| --- | --- |
| Stage A RED | Both expected comparisons failed with IDs and timestamps held constant. Two different names compared equal, as did `null` and a populated name. All 5 positive controls passed. |
| Stage B GREEN | All 7 unchanged regression tests passed. The controls cover equal values and hash codes, map round-trips and `copyWith` for a populated name. |
| Full suite and analysis | 153 tests passed. `flutter analyze` reported “No issues found”. |
| Independent review | Approved. The production diff added only `deckname` to [Cruise.props](../../lib/models/cruise.dart#L149). |

**Stage C decision.** P03.2 is complete and [TB-007](../technical-backlog.md#tb-007-cruisedeckname-missing-from-equality-properties) is resolved. P03 remains open. Serialization, deserialization and nullable field semantics are unchanged.

## Nullable field validation

P03.3 covers the working tree based on `c1369a2`. Editors passed `null` for deliberately emptied fields. Legacy `copyWith` retained their previous values. The maintainer reported the following results with synthetic data.

| Checkpoint | Observed result |
| --- | --- |
| Stage A RED | 34 expected field-specific failures and 38 passing positive controls. |
| Stage B GREEN | All 77 [model tests](../../test/p03_nullable_model_contract_test.dart) passed. The 34 regressions now use typed changes, the 38 controls remain and 5 new tests cover the shared contract. All 14 [editor integration tests](../../test/p03_editor_nullable_mutation_test.dart) passed. |
| Full suite and analysis | 244 tests passed. `flutter analyze` reported “No issues found”. |
| Independent architectural review | The architect accepted the production diff and reviewed [FieldChange](../../lib/models/field_change.dart) and both test files in full. The migration preserved the original assertions, legacy null semantics, equality, serialization round-trips and unrelated fields. |

**Stage C decision.** P03.3 is complete. The reviewed save paths preserve untouched numeric precision, reject invalid and non-finite numeric input, and protect hidden cruise tombstones, undisplayed hotel fields and recorded payment details in the tested scenarios. Blocking removal of an unpaid plan is accepted temporarily. [P06 and P10](#composition-and-editing) own the remaining payment behavior and editor coverage. [TB-005](../technical-backlog.md#tb-005-multiple-cruisestore-instances-and-stale-stateconcurrent-write-risks) remains open for concurrent writes and ownership. P03 remains open until the remaining strict codec, remote input and legacy round-trip criteria are met.

## TB-003 remote validation

P03.4 covers the working tree based on `fba8323` on `fix/TB-001-multi-device-sync-data-loss`. Git inspection confirmed seven modified production files and one new [regression suite](../../test/p03_remote_document_corruption_test.dart). The maintainer reported the following results with synthetic metadata, isolated files, mocked preferences and a loopback WebDAV server.

| Checkpoint | Observed result |
| --- | --- |
| Stage A RED | Of 62 tests, 42 failed as expected and 20 controls passed. Failures included a stale local soft delete after the upload metadata reread failed. |
| Stage B GREEN | All 87 remote regressions passed, including the original 62 cases and 25 additional checks. |
| Focused validation | 34 local corruption and cleanup tests, 79 integration tests and 91 nullable model and editor compatibility tests passed. |
| Full suite and analysis | 331 tests passed. `flutter analyze` reported “No issues found!” |
| Independent architectural review | Accepted the submitted correction within P03.4. The [ambiguous PUT acknowledgment risk](../technical-backlog.md#tb-018-document-scheduling-and-cross-resource-sync-recovery) requires separate investigation. |

**Stage C decision.** P03.4 is complete. [Remote metadata validation](documents.md#remote-metadata-validation) preserves confirmed absence separately from an empty collection. [Execution](documents.md#execution-after-a-metadata-reread) blocks dependent work after an untrusted reread and retains earlier confirmations. TB-004 containment remains in force. TB-003 stays partially resolved pending recoverable persistence and migration. These results establish no device, production recovery, concurrent-write or release guarantees.

## Document path validation

**Stage C decision.** P03.5 is **Completed** for the Stage B working tree based on `8861032`. A syntactically relative path could point at another identity's original, allowing replacement or publication of the wrong bytes. The [shared path contract](documents.md#document-identity-and-original-paths) now rejects the affected collection before use. P03.4 plan invalidation and TB-004 cleanup containment remain in force.

| Evidence | Accepted result |
| --- | --- |
| Maintainer Stage A | 13 expected failures and 92 passing controls across 105 tests. |
| Maintainer Stage B | [115 focused tests](validation.md#document-identity-and-original-paths), 34 P03.1 and TB-004 regressions and 359 full-suite tests passed. `flutter analyze` reported “No issues found!” |
| Independent architectural review | Accepted the complete diff including `DocumentOriginalPath`, outgoing validation before batch entries can be hidden, historical compatibility, preserved assertions and both separately authorized fixture literals. |

**Release boundary.** Logical path integrity is established within this scope. [Physical collision protection](target-architecture.md#physical-document-path-collisions) across combined local and remote records still blocks production activation. TB-003 and TB-019 remain partially resolved. TB-001 remains open.

## Cruise preference validation

**Stage C decision.** P03.6 is **Completed** at `63e9c40`. The maintainer reported 25 expected failures and 23 passing controls before the correction. All 48 [regressions](../../test/p03_cruise_preference_presence_test.dart) then passed. The [validation record](validation.md#cruise-preference-and-baseline-presence) includes the integration, full-suite and analyzer results. Independent architecture review accepted the change.

The [preference readers](persistence-and-sync.md#cruise-preference-and-baseline-presence) reject invalid selected values before they can authorize a fallback or sync. The fix preserves existing merge rules. Concurrent writers, interrupted commits and missing previously stored data remain open risks. TB-001 remains open and its historical cause is unknown.

## Cruise JSON validation

**Stage C decision.** P03.7 is **Completed** at `9612231`. Independent architecture review accepted the correction. The [maintainer results](validation.md#cruise-json-structure-and-schema) establish defect-specific RED and GREEN for the [shared decoder](persistence-and-sync.md#cruise-json-structure-and-schema). Preserve intentional empty lists and the tested legacy formats. Historical coverage is incomplete. TB-001 remains open.

## Remaining P03 work

**Stage C decision.** Package A, P03 and P03.8 are **Completed** based on [maintainer validation and independent production architecture review](validation.md#package-a-codec-integrity). TB-001 remains open. Its cause is still unknown.

| Evidence or risk | Required disposition |
| --- | --- |
| **A · P03.8**. The [store index](../../lib/store/cruise_store.dart#L651) spans cruises and child types. | [Snapshot validation](persistence-and-sync.md#cruise-json-structure-and-schema) checks the shared scope including tombstones, with separate stop IDs per excursion. Preserve deterministic migrated IDs, historical IDs, shared links and corresponding IDs across snapshots. UUID generation is unchanged. |
| **A · Payment decoding**. [Silent defaults](../technical-backlog.md#p037-review-findings) can change a plan on resave. | Reject unsupported supplied mode, trigger and cash currency preference before tolerant decoding. Keep valid omissions, nullable values and existing payment-method checks according to schema. Test payment history round-trips. C/P06 and E/P10 retain command and editor decisions. |
| **A · Replacement prerequisites**. Tolerant readers can hide malformed fields. | Close remaining schema-specific type, timestamp, deletion, reference and document metadata gaps where a value could be lost or misinterpreted. Validate declared size, hash representation, logical paths and provenance according to the supported format. Check references within the payload and preserve unresolved external links. Keep serialization, equality, copying and explicit clearing consistent. |
| **B, C and F · State and files**. A codec cannot prove cross-store consistency or file contents. | B/P04–P05 verifies generations, inventory, original hashes, owner graph and migration. C/P07 verifies actual bytes before import reuse and applies lifecycle rules. F/P11 reconciles references across revisions. |
| **F–H · Transport**. [TB-019](../technical-backlog.md#tb-019-import-and-file-transfer-integrity) identifies unchecked bytes. | F/P12 protects writes and backups. G/P13 verifies staged original and GZIP transfers by decoded length and SHA-256 before replacement or acknowledgment. G/P14–P15 validates discovery, combined paths and publication. H/P16 rehearses migration. [Physical collision proof](validation.md#physical-collision-release-gate) remains mandatory after P18 implementation. |
| **Deferred maintenance**. The travel factory and validator currently agree. | A covers the seven supported types with shared fixtures. Revisit consolidation under [TB-003](../technical-backlog.md#p037-review-findings) when the supported set changes. Avoid speculative abstractions or parallel validation in retiring writers. |

Retain Package A coverage of local, baseline and remote inputs plus outgoing serialization at shared boundaries. Invalid input must block dependent saves, uploads and acknowledgments without replacing evidence or publishing partial state. Verify supported legacy migration and round-trips, intentional empties and valid changes. Reuse existing controls. Apply the [regression gates](#regression-gates) to confirmed critical corrections. Implement new envelope and transfer checks with their owning packages.

## Source evidence

The [technical backlog](../technical-backlog.md) distinguishes reported losses from verified source conditions. Static findings below support test design. The initiating device, baseline and event order for [TB-001](../technical-backlog.md#tb-001-multi-device-itinerary-and-excursion-loss) remain unknown.

| Baseline evidence | Consequence for implementation |
| --- | --- |
| [CruiseStore](../../lib/store/cruise_store.dart#L603) replaces aggregates and lists. Its [visible projection](../../lib/store/cruise_store.dart#L774) filters children. [Cruise attachment](../../lib/services/documents/document_attachment_service.dart#L38) writes that projection back. | Exercise independent stale writers and hidden tombstones offline. Static inventory found 31 CruiseStore construction sites across 18 production files and 10 DocumentStore calls. These counts describe source sites only. |
| Before P03.3 the cruise editor could reuse a stale record and nullable edits could retain cleared values. The [current editor](../../lib/screens/details/cruise_edit_screen.dart#L88) reloads the full active record and preserves hidden children. | Retain [P03.3 coverage](#nullable-field-validation). Test deletion and concurrent writes across all command and editor paths. |
| [Aggregate](../../lib/sync/cruise_sync_service.dart#L139) and [child](../../lib/sync/cruise_sync_service.dart#L351) shortcuts can accept missing or older records. [Baseline save](../../lib/sync/cruise_sync_service.dart#L63) precedes [document work](../../lib/sync/app_sync_service.dart#L164) and [local application](../../lib/store/cruise_store.dart#L725). | Reproduce both merge levels and interrupt each acknowledgment boundary. A valid location graph alone cannot establish completeness. |
| Before P03.1 local corruption could become an empty save base. Before P03.4 remote reads could also yield partial collections. Both readers now use [DocumentRecord.decodeCollection](../../lib/models/documents/document_record.dart#L229). [Full sync](../../lib/services/documents/document_sync_execution_service.dart#L59) checks rereads against one analysis. [Remote writes](../../lib/services/documents/document_remote_store.dart#L63) remain unconditional. | Preserve [plan invalidation](../../lib/services/documents/document_sync_execution_service.dart#L547) and [phase 6 containment](../../lib/services/documents/document_sync_execution_service.dart#L291). Replanning after confirmations and conditional publication remain future work. |
| [Import](../../lib/services/documents/document_import_service.dart#L255) can reuse an unchecked hash. [Assignment](../../lib/services/documents/cruise_document_section_service.dart#L97) follows metadata persistence. [URL and PDF assignment](../../lib/screens/share/pending_share_assignment_screen.dart#L210) spans separate operations. | Verify bytes and make assignment recovery independent of screen lifetime. |

[Dependencies](../../pubspec.yaml) and [locked versions](../../pubspec.lock) support a small Flutter composition root. Start with `path_provider` 2.1.6, `crypto` 3.0.7, `uuid` 4.5.3, `equatable` 2.0.8 and legacy `shared_preferences` 2.5.5. Validate `webdav_client` 1.2.2 before relying on its streaming, cancellation or multistatus behavior. Evaluate the existing `http` 1.6.0 dependency if necessary. Direct use of transitive Dio or XML packages would require an explicit dependency decision. No dependency change is authorized here.

## Regression gates

Package letters and defect stages are independent. Use [read-only analysis](../../.agents/skills/bug-analysis/SKILL.md) for uncertain causes. For confirmed critical corrections to existing production behavior follow the [bug-fix stages](../../.agents/skills/bug-fix/SKILL.md#critical-data-integrity-fixes-staged-gates). Capture focused old-code evidence at a compilable point before replacing the affected path. Require defect-specific RED where practical or an explicitly approved alternative, then separate Stage B authorization. Stage C assesses actual maintainer results and independent architectural review. A package never bypasses these gates.

Develop new component contracts alongside implementation under package authorization. No artificial RED or separate legacy patch is required. Preserve valid assertions across API changes. The scenarios below guide risk-based coverage and identify prior evidence. Group related checks at [integration milestones](validation.md#intermediate-and-release-validation). Preserve mandatory old-behavior evidence, especially both TB-001 loss patterns, even if the old entry points will disappear before P11.

| First affected work | Regression evidence and scenarios |
| --- | --- |
| P01 → P02, TB-004 | [Reproduced](#tb-004-validation) with both deletion flags set and a live owner, a restore and relink after planning, or unverified retention and cross-device safety. Maintainers can rerun both paths with `flutter test test/tb004_unsafe_cleanup_test.dart`. |
| P03.1, TB-003 local | [Reproduced and validated](#tb-003-local-validation) for malformed, duplicate and individually invalid local records. |
| P03.2, TB-007 | [Reproduced and validated](#tb-007-validation) with only the deck name changed. |
| P03.3, TB-005 | [Reproduced and validated](#nullable-field-validation) explicit clears for 34 model fields. Preserve the original assertions when moving to targeted commands. |
| P03.4, TB-003 remote | [Reproduced and validated](#tb-003-remote-validation) unsafe follow-on mutations after invalid reads. Retain the [remote regressions](validation.md#remote-document-metadata) for independent phases, failed rereads and partial success. |
| P03.5, TB-019 and TB-003 | [Reproduced and validated](#document-path-validation) cross-identity path claims. Preserve the path-based fixture, byte comparisons, mutation checks and acknowledgment assertions. |
| P03.6, TB-001, TB-003 and TB-005 | [Reproduced and validated](#cruise-preference-validation) unsafe fallback and writes after invalid reads. Retain exact preference, remote payload, transfer and acknowledgment checks. |
| P03.7, TB-001 and TB-003 | [Reproduced and validated](#cruise-json-validation) acceptance of malformed cruise JSON. Retain rejection, migration, upload permission and acknowledgment checks across all three inputs. |
| P04–P06, TB-005 | Interleave two offline cruise writers and two document read-modify-write operations. Check persisted independent edits, failed persistence and filtered attachment dropping a hidden tombstone. |
| P06–P10, TB-005 | A stale editor overwrites untouched fields or revives a deleted entity. Reproduce before replacing the relevant editor or command. |
| P07, TB-017 and TB-019 | Final child detach misses soft deletion, deleted parents retain misleading active counts, missing originals pass hash reuse, or assignment interruption leaves untracked work. |
| P08, TB-001 and TB-018 | Pause after baseline save, fail secondary work, dispose the initiating screen and restart. Detect stale local state, lost obligations or missing document follow-up. |
| P11, TB-001 and TB-018 | Reproduce missing routes, excursions and locations, then older children and lost document links. Reverse sides and force nested resolution. Show one-sided tombstones triggering ordinary transfers. |
| P12–P15, TB-002, TB-019 and TB-018 | Race two metadata writers, interrupt a PUT acknowledgment, supply wrong download bytes, delay an upload and fail metadata publication. Detect overwrite, invalid acceptance or link-before-content publication. |

Preserve positive controls for valid newer edits, legitimate tombstones, shared references, unlink, unchanged data, progress and sanitized errors. See [existing assertions needing review](validation.md#architecture-20-regression-review). For every batch compare committed state, visible projections, transfer history and pending work as applicable.

## Implementation contracts

The following mechanisms implement the approved directions. API names, field layouts, version numbers and measurement limits are proposals for engineering review.

### Composition and editing

In P09, build the dependency graph in [main.dart](../../lib/main.dart) and a small bootstrap under `lib/app/`. Create local IO, recovery and a shared commit coordinator first, then the two stores, services and one Sync Coordinator. Inject required interfaces through constructors and expose view dependencies through a typed Flutter scope. Keep mutable authority out of global service locators and avoid a new state framework. Resolve the current store/cleanup construction cycle with a pure reference evaluator operating on the proposed full state.

Use the [consumer map](overview.md#existing-implementation-entry-and-navigation) to migrate Home, Hub, details, lists and editors by domain, then location selection, the five document sections, assignment, URL capture, sync progress and settings. Include service factories and fallback constructors. Only the root disposes authorities. Preserve the existing native intake initialization and queue ownership.

P06 commands address cruise ID, child type and ID, or a typed owner plus document ID. Separate create, update and delete. Reuse [`FieldChange<T>`](../../lib/models/field_change.dart) for unchanged, set and explicit clear operations. Apply to current full records, validate live parents and targets, and make repeated requests idempotent. Scope full replacement to initialization, migration or recovery. Test all seven travel subtypes, stop IDs, location references, ship fields and date ranges. Keep price, currency and payment plan consistent. Payment parts lack stable IDs, so treat competing plan edits as a group until a finer contract is reviewed.

P06 must enforce the [payment editing contract](target-architecture.md#excursion-payment-editing) against the current payment group. Allow clearing a price without a plan. Require explicit confirmation to remove a price and unpaid plan together. Recheck for recorded payments before applying confirmation and block destructive removal if any exist. Support an explicit, safe correction of a mistaken payment status. Test all paths, including a payment recorded after confirmation and preservation of payment history.

P10 editors compare normalized original, draft and latest values per field and pass `FieldChange` values to P06 commands. Preserve untouched current values and accept identical edits once. For divergent edits show a localized choice, then revalidate against the current revision. Preserve input on notifications and reject saves to deleted entities. Keep immediate creation and cancellation unchanged. Populate both stores and indexes before notifying either via `ChangeNotifier`. Test metadata-only updates and open and covered routes. Replace reloads only when those observations work. Maintain German and English ARBs through the [maintainer procedure](validation.md#external-human-maintainer-procedure).

P10 must present localized confirmation, cancellation, blocked removal and deliberate status correction for excursion payments. Add [editor regressions](validation.md#nullable-mutations-and-editor-saves) for the approved decisions and verify that cancellation, stale confirmations and rejected edits leave stored history intact.

### Local commit and recovery

P03–P05 introduce strict codecs and a serialized commit boundary under `lib/persistence/`. Use private persistent Application Support on iOS/iPadOS and private internal application files on Android. Verify actual mappings. Preserve existing original locations through [DocumentFileStore](../../lib/services/documents/document_file_store.dart) and validated relative paths. Keep uncompressed originals outside generation reclamation.

| Proposed artifact | Contents and authority |
| --- | --- |
| `state/<generation>/cruises.json` | Uncompressed complete cruises, domain and storage versions, commit ID and revision, per-cruise revisions, acknowledged baselines, validators, link operations and pending work by remote identity |
| `state/<generation>/documents.json` | Same commit ID and revision, own storage and schema versions, metadata, permanent decisions, document revision, acknowledged metadata and ETag, verified files, pending operations and assignment receipts |
| Recovery pointer, previous pointer and intent | Generation identities, expected hashes, predecessor, transaction ID, affected revisions, link and lifecycle changes, staged paths, assignment and pending operation IDs. Technical recovery information only. |

Start review with storage version 1 for each file, recovery version 1, cruise schema 5, document schema 1 and protocol 2. Compare versions independently. Validate complete raw shapes, supported types, uniqueness, timestamps, paths, hashes and references before invoking tolerant model readers. Validate serialization, copying and equality together.

1. Prepare immutable file staging and hashes outside the critical section. Under the local writer, resolve current records again, check revisions and compute the proposed state including pending work.
2. Persist recoverable intent. Write both files in a fresh generation, flush, reopen and verify hashes, matching revisions and references. Publish verified immutable originals at stable paths without overwriting a good copy.
3. Preserve the prior confirmed pointer. Durably replace the shared pointer on the same filesystem and verify it before publishing success. Independent file replacements cannot establish a shared commit. A failed or uncertain switch requires recovery before further dependent writes.
4. Before pointer publication, retain the previous confirmed state and resolve staged work from intent. After publication, validate the entire selected generation and complete outstanding receipts idempotently. Never combine files across generations. If pointer order or integrity is ambiguous, preserve evidence and block unsafe writes. Never silently roll back acknowledged edits or initialize empty on failure.
5. After verified commit and recovery, protect current, last known good, reader-pinned and intent-referenced generations. Reclaim only positively identified obsolete generation directories under the private state root. Recheck eligibility under the writer, tolerate interruption and retry safely. Never reclaim unknown files, originals, pending staging, legacy sources or backups through this path.

Generations trade extra writes and peak space for recoverability. Test low space, concurrent readers, interrupted reclamation, rename and directory durability, process termination, device lock and partial OS restore. A successful file flush alone is insufficient proof. Require platform evidence after P18 implementation before activating the P10 cutover. Separately scope a minimal platform adapter only if evidence shows a need.

### Preferences migration

Read [legacy keys and schemas](persistence-and-sync.md#existing-implementation-storage-authorities) only after checking for a committed generation and unfinished intent. Freeze legacy writes during conversion. Use each v1 fallback only on verified primary absence. Preserve malformed primaries for recovery. Distinguish verified first installation from missing prior data. Reuse [deterministic location migration](../../lib/sync/cruise_persistence_migration.dart#L287). Preserve the historical [bare v3 baseline list](../../lib/sync/cruise_sync_service.dart#L48) interpretation separately from general bare lists treated as v1. Preserve original timestamps and deterministic legacy defaults.

Account for all five legacy keys. Validate selected inputs, owner links, hashes, sizes, URL provenance and original inventory. Preserve missing-file records as unresolved. Keep legacy validator hints untrusted. Reconstruct pending work conservatively, including local differences and possibly advanced baselines. Protect ambiguous histories. Verify the complete generation against the sources before recording completion. Repeat only unfinished steps. Preserve legacy inputs read-only and never overwrite a newer generation. Leave unrelated settings and the native intake boundary intact.

### Document lifecycle and assignment

In P07, keep the [production pipeline](documents.md#existing-implementation-responsibilities-and-storage). Stage and hash bytes, verify active hash matches against actual originals and recheck deduplication and owner liveness at commit. Commit metadata, link, lifecycle decision or review, assignment receipt and pending work together. Two identical concurrent imports must retain both owners. Unknown files remain recoverable.

Evaluate final active use across all five owner types and all cruises after each detach or owner deletion. Preserve historical links and protect unresolved use. A record without a known unlink may represent an interrupted import. Record decision ID, predecessors, origin, type, confirmation time and retention boundary. Order by causal history. Keep incomparable delete, relink or restore decisions protected until reconciled. A verified explicit restore references the superseded decision, live owner and matching bytes. Test retention immediately before and at 365 days, unknown dates, clock uncertainty, replay and offline return. Never restart retention on retry.

Keep [ShareIntakeService](../../lib/services/share/share_intake_service.dart) as the sole pending queue. Consider additive stable item and assignment IDs with compatible legacy decoding because indexes shift. Record PDF and link completion separately when both were requested. Remove the queue item only after all durable receipts exist. On replay complete missing work or acknowledgment without duplicating effects. Preserve [native boundaries](native-share-and-snapshots.md).

### Scheduling and acknowledgments

P08 replaces instance timers and static in-flight state with one coordinator. Persist per-resource revision, acknowledged baseline and validator, pending operations, verified file identity, retry count, next attempt, failure category, uncertain writes and retention reviews. Coalesce obsolete revisions while retaining unlink, restore and assignment decisions. Keep pending work through disposal, restart and suspension. Trigger on commit, startup after recovery, resume, manual request and optionally connectivity recovery. Manual requests join or accelerate scheduled work.

Initial settings for validation are a 1 s debounce with 10 s maximum delay, one sync run, up to two concurrent file transfers, six retries after 5 s, 15 s, 45 s, 2 min, 5 min and 15 min with ±20% jitter. Start with the [existing timeouts](../../lib/sync/webdav_client_factory.dart) of 30 s connect and 120 s send/receive, plus a bounded size-dependent overall deadline. Cancel or invalidate late operations. After exhaustion retain pending work for a later trigger. Authentication, configuration and compatibility failures need action. Report skipped, pending, partial, blocked, failed and complete states without sensitive payloads.

Capture immutable local snapshot S, baseline B, remote identity, protocol epoch and revisions. Perform all network IO outside the commit boundary. Stream large files and move expensive encoding or compression off the UI isolate as measured. Allow local commands to commit while remote IO stalls. Persist an operation identity and expected content before a remote write. On acknowledgment A, reconcile changes since S against the latest local state under the same local writer. Commit the exact acknowledged A as baseline with the reconciled state, validator and remaining pending work. Acknowledge only the revisions actually covered. Replan only outstanding dependencies. A secondary failure cannot discard a confirmed cruise result.

After ambiguous responses or termination, reread and verify before retrying. Never infer success from a timeout. Bind results to the remote identity and epoch. On configuration change, suspend old work, isolate its obligations, invalidate delayed results and reconcile explicitly before publishing to a new target. Clearing credentials or going offline never proves absence of remote obligations.

### Merge and publication

P11 resolves each cruise root, excursion, travel item, route item, location and identifiable stop independently, even on one-sided aggregate changes. Compare baseline, local and remote by ID. Preserve valid disjoint changes. Missing records retain known content or protected recovery evidence, including baseline-only records. Detect regressions against known versions, preserve ambiguous edits under clock skew and validate location references. Never infer deletion from disappearance.

For genuine cruise conflicts, preserve newer-wins for comparable timestamps, including deletion time versus active update time. Review ties against the [existing fallback rules](persistence-and-sync.md#existing-implementation-conflict-rules). With a reliable baseline, retain disjoint fields and initially prefer remote on unresolved equal-time same-field sync ties, subject to explicit rule review. Without reliable ancestry, protect conflicting versions. Editor choices follow the separate explicit-choice rule. Compare document membership per owner against the baseline. Preserve legitimate unlinks and use identifiable operations to distinguish relinking. Never union ID lists blindly.

Reconcile documents separately by ID, original hash, acknowledged metadata, pending changes and ordered decisions. Merge independent metadata edits. Protect incompatible same-ID bytes and concurrent unresolved decisions. Never transfer a one-sided tombstone as ordinary content. Repair missing local or remote bytes only from verified originals.

P15 verifies remote bytes, conditionally publishes active metadata with a durable reservation for the operation, owner and lifecycle revision, then conditionally publishes the dependent cruise link. Confirm that resource before completing the reservation. A concurrent delete must observe reservations and re-evaluate all references. For unlink, confirm all affected cruise changes before destructive propagation. Resolve interrupted reservations against actual resource and operation state. Never release by timeout alone or while a delayed writer may still publish. Prove fencing or keep the decision blocked. Replan after each confirmation and continue independent work. Measure contention on shared metadata.

### Transport and discovery

P12–P14 use the [approved layout](target-architecture.md#7-remote-persistence-and-compression). Share typed transport, backup and cancellation operations while retaining document IO boundaries. Verify strong ETags against actual bytes. Use `If-None-Match: *` for creation and `If-Match` for replacement. Before overwrite, condition source COPY on its validator with `Overwrite: F`, or conditionally create a unique backup from exact downloaded bytes. Verify backup size and hash before mutating the source. Keep per-cruise backups under `old/cruises/<uuid>/` and metadata backups under `old/`. Preserve legacy representations. On 412 reread and reconcile. Skip unchanged writes and redundant backups. Block unsafe writes if validation, backup or server guarantees fail.

Encode remote domain JSON at GZIP level 6. Keep manifest and barrier readable. Preserve unchanged legacy originals in place. For new documents measure actual savings, initially testing a 10% threshold and 16 KiB minimum trial size. Skip JPEG, PNG and ZIP by default. Measure PDFs. Record remote path and encoding separately from original size, extension and SHA-256. Stage downloads and enforce encoded, decoded, time and memory limits before publication. Trial decoded ceilings of 32 MiB per cruise, 64 MiB for metadata and 512 MiB per document require compatibility and device review. Reject unsafe paths, unknown encodings, truncation, excessive output and mismatches without replacing good bytes.

Keep `index.json` protocol-only. Bind operations to validated migration status, epoch and versions. Discover `cruises/<uuid>.json.gz` via `PROPFIND` with `Depth: 1`. Inspect per-entry status, pagination, duplicate paths, filename identity and validators. Recheck missing known resources individually. Incomplete discovery blocks completeness-dependent decisions. Distinguish confirmed absence from authentication, transport and parse failures. A missing manifest after migration requires recovery. Reject incompatible mutations including retries and independent document operations. Local editing remains available with a localized update notice.

### Remote migration and cutover

P16 is an isolated rehearsal only. [Historical source evidence](target-architecture.md#9-legacy-remote-migration-and-old-client-barrier) shows `d80239d` accepted a higher-schema cruise list and could reach document cleanup. `dedeb8c` added schema rejection. Actual distribution remains unknown. Neither beta status nor a raised schema proves writer exclusion.

1. Inspect manifest, migration history and known resources. Bootstrap only on confirmed first use. Claim migration conditionally with a unique ID and epoch. Competing clients wait or resume a proven recoverable operation. Never take over by elapsed time alone.
2. Enforce server-side exclusion across incompatible clients, retired credentials and in-flight writes, including file deletion. Verify effective fencing before trusting a frozen source snapshot. Keep protection after activation. Recheck all source validators after acquiring protection.
3. Validate legacy cruises, document metadata, lifecycle decisions, owner graph and file inventory. Preserve verified exact backups before replacement or retirement. Stage per-cruise envelopes and `documents/metadata/documents.json.gz` conditionally. Map unchanged files in place. Compare prior staging and preserve newer resources on resume.
4. Verify completeness, hashes, identities, pending changes, references and source stability. On unexpected changes stop or reconcile under protection. Install the raised-schema `cruises.json` barrier conditionally. Retire legacy document writes. Keep ordinary writers blocked throughout staging.
5. Publish `complete` last via manifest compare-and-swap. Only then allow compatible writers on the new resources. Reconcile upgrading devices' local edits and legacy baselines against those resources, including old offline devices. Reject stale in-flight work and later legacy writes. Never fall back to retired files.

Persist migration progress and expected validators between steps. Rehearse termination before and after each request. Before staging, abort without changing source data. During staging or after the barrier, keep the fence and resume verified steps. After activation preserve new writes through forward recovery. Any production intervention requires separate authorization.

## Activation and retirement

Intermediate states may be disconnected, non-compiling and unusable. Keep them coherent and reviewable without temporary adapters, UI or persistence for build continuity. Throughout A–H isolate all entry points from production data, credentials and WebDAV. Use synthetic fixtures, injected transports and isolated test systems only. Preparing a transition in code never satisfies its activation gate.

| Boundary | Required transition and rollback limit |
| --- | --- |
| P01–P02 | Contain unsafe cleanup first. Later rollback must preserve this protection. |
| P03–P09 | Develop against isolated fixtures and injected transports. Keep replacement writers inactive against real data. Do not dual-write or start a second scheduler. A partial application path may remain disconnected. |
| P09–P10 | Integrate local migration, both authorities, targeted commands, lifecycle, durable pending state and consumer wiring together in isolation. Disconnect legacy writers and timers before switching. Require contract and platform validation before activation. Remove reload workarounds only after reactive and reconciliation evidence. After a new confirmed commit, recover forward without preferences fallback. |
| P11–P16 | Keep production endpoints and credentials unreachable from unfinished sync, including startup, resume, manual, retry and standalone paths. Use isolated synthetic systems only. P10 local integration never enables remote deployment. |
| Retirement in P17 | Check callers and prove recovery before removing obsolete public upserts, public full replacement, static scheduling and legacy remote writers. If proof is pending, keep obsolete writers disconnected and record the outstanding removal. P18 can prepare the candidate with a single reachable writer per domain. P17 acceptance remains open. Preserve migration readers and protected evidence. Review the unused [CruiseRepository](../../lib/data/cruise_repository.dart) separately within authorized scope. |
| After P18 implementation | Require the full [acceptance matrix](target-architecture.md#12-acceptance-and-regression-requirements), clearance of [release blockers](target-architecture.md#131-dependencies-and-release-blockers) and independent review. Resolve open retirement work within explicit scope and revalidate the resulting candidate. Only then assess release eligibility. |

## Engineering reviews

| Priority and deadline | Outstanding technical work and owner |
| --- | --- |
| Blocking before local activation | Architect and platform maintainers verify pointer and directory durability, generation retention, disk exhaustion, protected storage, partial OS restore and recovery on Android, iOS and iPadOS. Review legacy decoding, ambiguous baselines and noncanonical IDs without silently rekeying. |
| Blocking before local activation | Assess [inventory cost](../technical-backlog.md#tb-021-local-commit-cost-for-large-original-inventories) and resolve unacceptable costs. Resolve [read-only recovery failures](../technical-backlog.md#tb-022-unrelated-original-mismatch-can-block-cruise-recovery) with passing regression coverage. |
| Blocking before remote integration | Architect reviews exact schemas, operations, timestamp ties, causal ordering, reservation contention and recovery, remote identity changes and discovery completeness. Verify transport capabilities and limits against representative synthetic workloads. |
| Blocking before deployment | Operator and release owner document supported clients and server capabilities, demonstrate effective exclusion of incompatible and delayed writers and submit the operational migration, stop conditions and recovery procedure for separate approval. |
| Before release | Maintainers validate retry budgets, transfer limits, localized conflicts, offline status and resource use. Review any uncovered impact on native intake separately. |

After P18 implementation, maintainers run the [human validation procedure](validation.md#external-human-maintainer-procedure) and controlled upgrade, restart and interruption tests. Use independent installations A and B editing concurrently, plus C returning after an extended offline interval with stale baselines and unsynced work. Delay uploads, drop acknowledgments, relink during deletion, restart each device and repeat unchanged cycles. Compare full records, tombstones, original hashes, baselines, pending work, transfer counts and visible projections. Require convergence without redundant transfers or silent resurrection. Prove cleanup remains disabled even after retention expires. Any unverified mandatory gate blocks release.

Production migration and any later restoration are separate decisions. Keep originals and backups untouched. Real data restoration remains outside this plan.
