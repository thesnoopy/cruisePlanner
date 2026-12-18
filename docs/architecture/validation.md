# Validation, tests, and build infrastructure

## Evidence boundary and authority

The inventory describes source and configuration. Reported maintainer runs are identified separately. No Flutter/Dart, generator, test, build, dependency-installation, device, CI, or remote WebDAV operation was executed during Phase 1. [AGENTS.md](../../AGENTS.md) is authoritative for agents.

Human commands below are documentation for maintainers. They are never permission for a coding agent to execute them, including through another shell, script, subprocess, build tool, or CI trigger.

The documentation-only scope of Phase 1 is historical task context, not a permanent restriction on implementation. Future explicitly authorized implementation tasks may modify application code, tests, and other relevant files within their approved scope and file allowlist, subject to all permanent agent restrictions. Architecture documentation and the technical backlog do not independently authorize changes.

## Existing implementation: test inventory

The table lists selected tests under `test/`. There are no `integration_test/`, `test_driver/`, `test/helpers/`, or `test/fixtures/` directories in the inspected repository.

| Source | Statically observed coverage |
| --- | --- |
| [app_sync_service_test.dart](../../test/app_sync_service_test.dart) | Stage/progress behavior, joined syncs, failure sanitization, merge regressions, cruise document references, edits during sync, persistence, and follow-up sync. Mixes service and widget tests. |
| [cruise_sync_refresh_test.dart](../../test/cruise_sync_refresh_test.dart) | Home refresh after manual/start/resume sync, navigation to new cruises, and missing/deleted/corrupt cruise handling. |
| [sync_progress_screen_test.dart](../../test/sync_progress_screen_test.dart) | Progress remains active until the future completes; failure/result UI. |
| [cruise_location_migration_test.dart](../../test/cruise_location_migration_test.dart) | Migration, deterministic identities, reopening, newer-schema rejection, references, tombstones, and location merge cases. |
| [cruise_location_webdav_test.dart](../../test/cruise_location_webdav_test.dart) | Real transport against a loopback server: schema checks, ETags, conditional PUT, backup fallback, and concurrent remote changes. |
| [p03_cruise_preference_presence_test.dart](../../test/p03_cruise_preference_presence_test.dart) | Preference presence, failed loads and mutations, baseline compatibility and full app sync against loopback WebDAV. |
| [p03_cruise_json_structure_test.dart](../../test/p03_cruise_json_structure_test.dart) | Schema and collection rejection, legacy migration, intentional empties and sync side effects across preferences, baselines and loopback WebDAV. |
| [p03_codec_integrity_test.dart](../../test/p03_codec_integrity_test.dart) | Shared index and stop scopes, migration, reconciliation, serialization, payment history, timestamp precision and all seven travel types. |
| [tb003_document_corruption_test.dart](../../test/tb003_document_corruption_test.dart) | Local collection validation and exact preference preservation on rejected saves. |
| [tb004_unsafe_cleanup_test.dart](../../test/tb004_unsafe_cleanup_test.dart) | Full sync and standalone cleanup with synthetic files, tombstones and stale plans. |
| [p03_remote_document_corruption_test.dart](../../test/p03_remote_document_corruption_test.dart) | Local and remote identity and original path checks, outgoing writes, remote metadata validation, resource presence, dependent actions, partial completion and original preservation through full sync and standalone phases. |
| [cruise_location_selector_test.dart](../../test/cruise_location_selector_test.dart) | Selection/creation/cancellation in the shared picker. |
| [sea_day_document_support_test.dart](../../test/sea_day_document_support_test.dart) | Sea-day serialization, linking/unlinking, deletion, and detail UI. |
| [url_document_service_test.dart](../../test/url_document_service_test.dart) | Snapshot/link-only metadata and linking, invalid URLs, fake-controller UI, and section reloads. |
| [share_intake_payload_test.dart](../../test/share_intake_payload_test.dart) | URL/text normalization and extraction. |
| [pending_share_assignment_screen_test.dart](../../test/pending_share_assignment_screen_test.dart) | URL link-only/snapshot assignment interaction using fakes. |
| [temporal_list_item_test.dart](../../test/temporal_list_item_test.dart) | Past/current/upcoming and scroll-target rules. |
| [chronological_list_screens_test.dart](../../test/chronological_list_screens_test.dart) | List presentation and scroll behavior across route/excursion/travel. |
| [p03_nullable_model_contract_test.dart](../../test/p03_nullable_model_contract_test.dart) | Explicit clears, legacy controls, `FieldChange`, equality, serialization and unrelated fields across 12 models. |
| [p03_editor_nullable_mutation_test.dart](../../test/p03_editor_nullable_mutation_test.dart) | Actual saves through the cruise, port call, hotel and excursion editors with mocked preferences and secure storage. |
| [widget_test.dart](../../test/widget_test.dart) | Empty placeholder; no root-app smoke coverage. |

Test files contain their own helpers, including fake settings, in-memory WebDAV, injected runners and controllers, and temporary PDF files. The cruise and document WebDAV suites exercise production clients against isolated loopback servers. The cruise suite uses `_DavServer`, `_LoopbackHttpOverrides` and the migration test's `legacyLocationPayload`. The document suite uses synthetic files, mocked SharedPreferences and scripted HTTP responses. These tests cover component integration. Native device and live-server behavior remain unverified.

### Package C local commands

**Package C, P06 and P07 are Completed for the isolated implementation scope.** Independent architecture review accepted the corrected working tree based on `87c0095`.

The maintainer reported **92 passing command and persistence tests** in the initial run and **90 passing existing regression tests**. After both review corrections and the addition of eleven tests, the maintainer confirmed that all command and persistence tests passed again and that the final `flutter analyze` reported no issues.

The [document tests](../../test/commands/document_commands_test.dart) cover both resolved findings. A delayed import cannot recreate a newer unlink or acknowledge a rejected assignment. Identical content must pass the same provenance checks in either import order. The suite also covers [targeted edits](../../test/commands/targeted_commands_test.dart) and [assignment recovery](../../test/persistence/assignment_recovery_test.dart).

The [legacy regression gates](implementation-plan.md#regression-gates) still apply before replacing active writers. All [activation and retirement requirements](implementation-plan.md#activation-and-retirement) remain in force.

Maintainers can run these checks in an isolated checkout.

```powershell
flutter test test/commands test/persistence --reporter expanded
flutter test test/p03_codec_integrity_test.dart test/tb003_document_corruption_test.dart test/tb004_unsafe_cleanup_test.dart test/sea_day_document_support_test.dart test/url_document_service_test.dart test/share_intake_payload_test.dart test/pending_share_assignment_screen_test.dart
flutter analyze
```

### Package B local persistence

**Completed for the isolated implementation scope.** Independent architecture review accepted the corrected Package B implementation (P04 and P05), based on `a179755` on `fix/TB-001-multi-device-sync-data-loss`. The maintainer confirmed **53 persistence contract tests passed**, **244 existing regression tests passed** and **Flutter analyzer reported no issues**. The original compiler error in the legacy baseline literal and the staged-original and PDF receipt integrity findings are resolved.

- [Generation tests](../../test/persistence/generation_protocol_test.dart) inject interruption after filesystem mutations, partial writes and storage exhaustion. They exercise restart, mixed or incomplete pairs, invalid versions with matching checksums, pointer rollback, concurrent writers, reader pins, pending work, staged bytes, receipts and interrupted reclamation.
- Additional publication cases cover missing, shortened and same-length corrupted files, verified destination reuse, restricted reads on both sides of the pointer switch, idempotent retry, URL-only receipts and historical PDF receipts after file loss.
- [Migration tests](../../test/persistence/legacy_migration_test.dart) use [synthetic fixtures](../../test/persistence/fixtures.dart), temporary directories and mocked preferences. They cover interrupted conversion, key precedence, historical representations, baseline ambiguity, owner links, tombstones, original integrity, changing inputs and repeat requests after newer commits.

Maintainers can repeat the focused checks from the repository root in an isolated environment.

```powershell
flutter test test/persistence --reporter expanded
flutter test test/p03_codec_integrity_test.dart test/p03_cruise_json_structure_test.dart test/p03_cruise_preference_presence_test.dart test/cruise_location_migration_test.dart test/tb003_document_corruption_test.dart test/sea_day_document_support_test.dart
flutter analyze
```

**Activation remains blocked.** Before local production activation, assess [inventory performance](../technical-backlog.md#tb-021-local-commit-cost-for-large-original-inventories), resolve unacceptable costs and correct [unrelated inventory mismatches blocking cruise reads](../technical-backlog.md#tb-022-unrelated-original-mismatch-can-block-cruise-recovery) with passing regression tests. Integration still requires exclusive writer ownership, legacy writer exclusion, installation and migration evidence and the applicable [regression gates](implementation-plan.md#regression-gates). After P18 implementation and before P10 activation, verify actual private directory mappings, protection while locked, same-filesystem replacement and directory durability, process termination, disk exhaustion, physical path aliases and partial OS restore on Android, iOS and iPadOS. Synthetic interruptions cannot prove platform durability. All release and production migration gates remain in force.

### Package A codec integrity

The maintainer reported **230 passing tests and 50 expected defect-specific failures** on the Stage A working tree based on `cd78c3b`. There were no unexpected fixture or compilation failures. Independent review accepted that RED evidence.

Stage B retains the regression assertions and adds controls for payment omissions, timestamp precision and rejected store replacement. The app sync and sea-day fixtures now use synthetic SHA-256 values. The second cruise in the publication fixture has distinct location IDs and matching references.

**Stage C accepted.** Package A, P03 and P03.8 are **Completed**. The maintainer confirmed that the focused regressions, integration tests and full suite below all passed and that `flutter analyze` reported no issues. Independent production architecture review accepted the implementation. The [URL host validation follow-up](../technical-backlog.md#tb-019-import-and-file-transfer-integrity) belongs to Package C. TB-001 remains open.

```sh
flutter test test/p03_codec_integrity_test.dart test/p03_cruise_json_structure_test.dart test/p03_remote_document_corruption_test.dart --reporter expanded
flutter test test/app_sync_service_test.dart test/sea_day_document_support_test.dart test/cruise_location_migration_test.dart test/cruise_location_webdav_test.dart test/tb003_document_corruption_test.dart
flutter test
flutter analyze
```

### Cruise JSON structure and schema

[Stage C accepted P03.7](implementation-plan.md#cruise-json-validation) at `9612231`. The maintainer reported the following overlapping runs. Independent architecture review accepted the implementation with [two findings for remaining P03 work](../technical-backlog.md#p037-review-findings).

| Check | Result |
| --- | --- |
| Stage A | 54 expected defect-specific failures and 56 passing controls, including all compatibility controls |
| Stage B | All 110 unchanged regression tests passed |
| Integration tests | 122 passed |
| Full suite | 517 passed |
| `flutter analyze` | No issues found |

The [synthetic tests](../../test/p03_cruise_json_structure_test.dart) check exact preference values, stored and visible records, the index, recovery after a valid reload, remote requests and bytes, backup attempts, revoked upload permission and failed sync signals. An injected document runner detects unintended execution. Controls include v1–v3 migration, both bare baseline interpretations, v4 round-trips and empty collections. These results establish neither exhaustive historical compatibility nor the cause of TB-001.

Maintainers can rerun the focused suite with `flutter test test/p03_cruise_json_structure_test.dart --reporter expanded`.

### Cruise preference and baseline presence

[Stage C accepted P03.6](implementation-plan.md#cruise-preference-validation) at `63e9c40`. The maintainer reported the following results. Focused runs overlap the full suite.

| Check | Result |
| --- | --- |
| Stage A after correcting the loopback PROPFIND path | 25 expected failures and 23 passing controls |
| Stage B with unchanged assertions | All 48 regression tests passed |
| Integration tests | 192 passed |
| Full suite | 407 passed |
| `flutter analyze` | No issues found |
| Independent architecture review | Accepted |

The [synthetic cases](../../test/p03_cruise_preference_presence_test.dart) compare exact mocked preference values, stored and visible cruises, index lookups, remote payloads, backups, request history and completion signals. A pending document soft deletion makes an unintended metadata PUT observable. Controls cover initial absence, explicit empty collections, current-key precedence, historical baselines and independent inserts and updates. Concurrent writers, crash recovery and the historical TB-001 incident remain outside this evidence.

Maintainers can rerun the focused suite locally with `flutter test test/p03_cruise_preference_presence_test.dart --reporter expanded`.

### Document identity and original paths

[Stage C accepted P03.5](implementation-plan.md#document-path-validation) on the Stage B working tree based on `8861032`. The maintainer reported 13 expected RED failures and 92 passing controls. Stage B kept all 105 cases and assertions and added ten focused checks. All **115 focused tests** passed. The maintainer also reported **34 passing P03.1 and TB-004 regressions**, **359 passing full-suite tests** and “No issues found!” from `flutter analyze`. Focused counts overlap the full suite.

The [fixture](../../test/p03_remote_document_corruption_test.dart#L1135) resolves the supplied relative path and compares original bytes by path before and after execution. It checks stored metadata, transfer attempts and acknowledgments separately. Cases include foreign paths with no owner row, contradictory extensions, tombstones, mixed batches and invalid rereads. Controls cover valid transfers, shared owners, historical IDs and separators, link-only documents and snapshots. Independent review at P03.5 confirmed the only changes to the [app sync](../../test/app_sync_service_test.dart#L1170) and [sea day](../../test/sea_day_document_support_test.dart#L218) fixtures were the approved path literals.

The maintainer observed a `MissingPluginException` during `UrlDocumentService` tests despite the passing suite. [TB-012](../technical-backlog.md#tb-012-document-sync-and-native-regression-coverage-gaps) tracks test isolation for background synchronization.

Human maintainers can repeat the accepted checks with synthetic data, temporary originals, mocked preferences and isolated loopback WebDAV.

```powershell
flutter test test/p03_remote_document_corruption_test.dart --reporter expanded
flutter test test/tb003_document_corruption_test.dart test/tb004_unsafe_cleanup_test.dart
flutter test
flutter analyze
```

#### Physical collision release gate

**Pending and mandatory before production activation.** Run the [physical collision scenarios](target-architecture.md#physical-document-path-collisions) on actual iOS and Android devices and isolated instances of each supported WebDAV configuration. Record the OS, filesystem, server and client versions, the synthetic ID pairs and the resources each resolves to. Include a local-only ID paired with a remote-only ID that aliases it on the destination. Verify that collisions leave both originals and metadata unchanged and produce no successful action. Verify distinct resources still transfer independently. The 115 tests establish logical validation only.

### Remote document metadata

[Stage C accepted P03.4](implementation-plan.md#tb-003-remote-validation) on the working tree based on `fba8323`. The maintainer observed 42 expected failures and 20 passing controls across 62 Stage A cases. Stage B retained those cases and added 25 checks. All 87 passed, including the groups whose names describe their original RED expectations. The independent architectural review accepted the correction within P03.4.

The suite compares original files, stored metadata, transfer attempts, completed IDs and skipped phases. It distinguishes an initially absent resource from an empty collection that later disappears. It also checks misleading transport descriptions, failed upload rereads before local deletion and retention of confirmed work when a later reread fails. A server committing a PUT before losing its response remains a [separate unverified risk](../technical-backlog.md#tb-018-document-scheduling-and-cross-resource-sync-recovery).

The maintainer also reported 34 passing local corruption and cleanup tests, 79 passing focused integration tests, 91 passing nullable model and editor tests and 331 passing full-suite tests. `flutter analyze` reported “No issues found!” The focused runs overlap the full suite.

Human maintainers can repeat the checks with synthetic fixtures and no production WebDAV configuration.

```powershell
flutter test test/p03_remote_document_corruption_test.dart
flutter test test/tb003_document_corruption_test.dart test/tb004_unsafe_cleanup_test.dart
flutter test test/app_sync_service_test.dart test/cruise_location_webdav_test.dart test/cruise_sync_refresh_test.dart test/sync_progress_screen_test.dart test/url_document_service_test.dart test/sea_day_document_support_test.dart
flutter test test/p03_nullable_model_contract_test.dart test/p03_editor_nullable_mutation_test.dart
flutter test
flutter analyze
```

### Nullable mutations and editor saves

[Stage C accepted P03.3](implementation-plan.md#nullable-field-validation) for the working tree based on `c1369a2`. The maintainer observed 34 defect-specific failures and 38 passing controls before correction. After migration, 77 model tests and 14 editor tests passed. The full suite passed all 244 tests and the analyzer reported “No issues found”. The independent architectural review accepted this scope.

To repeat the checks, a human maintainer can run the following commands with synthetic fixtures and no production WebDAV configuration.

```sh
flutter test test/p03_nullable_model_contract_test.dart
flutter test test/p03_editor_nullable_mutation_test.dart
flutter test
flutter analyze
```

The save tests inspect persisted data, including hidden tombstones, undisplayed hotel fields, precise amounts and payment history. Rejected edits must leave the stored payload unchanged. Model coverage includes all seven travel subtypes. Direct editor coverage for the other six travel subtypes and sea days remains pending, as does full concurrent-write validation.

[P06 acceptance](#package-c-local-commands) covers the [approved payment rules](target-architecture.md#excursion-payment-editing) at command level. P10 still requires editor tests. Cover clearing without a plan, confirmation and cancellation for an unpaid plan, blocking after a payment, safe correction of a mistaken status and a payment recorded between confirmation and save. Check localized messages, preserved history and stored results after reload.

## Architecture 2.0 regression review

Follow the [regression gates](implementation-plan.md#regression-gates) and [bug-fix skill](../../.agents/skills/bug-fix/SKILL.md) for confirmed critical corrections. [P01 and P02](implementation-plan.md#tb-004-validation) established cleanup containment. Continue to exercise full sync and standalone cleanup with synthetic doubles. Preserve required old-behavior evidence before changing the affected API. Compilation errors, fixture failures and skipped tests never demonstrate a defect.

Preserve meaningful regression assertions. Do not delete, skip or weaken tests to accommodate migration. Where a legacy expectation conflicts with an approved contract, document the conflict and obtain explicit scope for adapting that assertion while preserving its underlying guarantee.

| Current assertion | Required review |
| --- | --- |
| [Sea-day detach](../../test/sea_day_document_support_test.dart#L108) expects an active record after the sole unlink. | Preserve the accepted P07 guarantees during integration. Verify soft deletion or protected pending review, retained bytes, idempotency and continued active use when another owner exists. |
| [Deleted excursion](../../test/app_sync_service_test.dart#L413) is omitted from the full merge. | P11 must retain its tombstone while showing only the active excursion. |
| [Repeated unchanged sync](../../test/cruise_location_webdav_test.dart#L53) expects another PUT and new ETag. | P12–P14 must verify unchanged resources produce no overwrite or backup. Keep fresh-validator checks for real changes. |
| [Sync stages](../../test/app_sync_service_test.dart#L34), [publication](../../test/app_sync_service_test.dart#L472) and [joined stores](../../test/app_sync_service_test.dart#L924) depend on legacy sequencing or ownership. | Preserve progress, complete indexes, shared input, durable completion, failure reporting and follow-up coverage with one coordinator and independent callers. |
| [Local migration](../../test/cruise_location_migration_test.dart#L86), [baseline](../../test/app_sync_service_test.dart#L873) and [remote creation](../../test/cruise_location_webdav_test.dart#L114) assert legacy destinations. | Preserve legacy fixtures, one-time conversion, complete links, conditional creation and compatibility checks. Assert new committed destinations and unchanged legacy inputs where applicable. |
| [URL section](../../test/url_document_service_test.dart#L297) asserts exact manual reload counts. | Verify reactive snapshot visibility and correct owner without navigation reloads. |

Write contract tests alongside new codecs, ownership, recovery, scheduling, transport, discovery and migration components. No artificial failing predecessor is required. Select tests by loss potential, changed boundaries and gaps in existing evidence. Parameterize equivalent inputs with identifiable cases and positive controls. Keep distinct failure mechanisms observable, including interruptions at every commit boundary. Compare committed state, visible projections, recovered state, pending work, transfers and acknowledgments independently where applicable. Test counts are historical evidence, never quotas.

## Intermediate and release validation

| When | Evidence and responsibility |
| --- | --- |
| During an authorized package | Agents inspect source, tests and diffs statically. Intermediate states may fail to compile or build. Keep production data and production WebDAV unreachable. Record the reason for unavailable checks and the next suitable milestone. |
| At a compilable integration milestone | Maintainers run affected regressions, component and integration tests and applicable analyzer checks in isolation. Examples include codecs with migration, commands with scheduling, injected UI and integrated transport. Combine related checks across packages when useful. Investigate failures before relying on the affected result. Independent architecture review may cover a coherent integrated change. |
| Critical correction closure | Stage C requires actual focused GREEN, full suite and analyzer results, plus independent architectural review against the corrected revision. Reuse matching milestone evidence. If checks must wait, keep the correction open. Respect all earlier evidence and approval gates. |
| After P18 implementation | Maintainers run the full automated suite and analyzer on the release candidate, complete application builds, manual functional tests, real-device tests on Android, iOS and iPadOS and multi-device sync in isolated environments. Include upgrade, interruption, recovery, server compatibility, physical path collisions and cleanup containment. |
| Release eligibility | Independently review [all applicable acceptance scenarios](target-architecture.md#12-acceptance-and-regression-requirements), [P18 evidence](implementation-plan.md#engineering-reviews) and activation prerequisites including platform durability. Missing or failed mandatory checks block release. Revalidate affected evidence after changes. Production migration and restoration each require separate approval. |

For new evidence, keep one concise record here per meaningful milestone. Identify packages and phases, revision, checks and environment, observed results and source, independent review, and pending or failed items with their next checkpoint. Separate static findings from maintainer observations. Link the record from the [phase tracker](implementation-plan.md#phase-tracking) and relevant backlog items instead of repeating logs. Update relevant documentation with the implementation and incorporate later evidence when supplied. No separate documentation stage is required.

[iOS RunnerTests](../../ios/RunnerTests/RunnerTests.swift) and [macOS RunnerTests](../../macos/RunnerTests/RunnerTests.swift) have empty `testExample()` bodies. No Android native test suite was found under the application source tree.

## Existing implementation: build configuration and scripts

[codemagic.yaml](../../codemagic.yaml) defines:

| Workflow | Configured behavior |
| --- | --- |
| `ios_prep_unsigned` | Clean, dependency resolution, analysis, unsigned iOS build, then Android release APK build. The step named optional Android has no conditional guard in this YAML. |
| `ios_testflight_ready` | Clean/dependencies, apply signing profiles, build IPA, publish to TestFlight/Internal Testers. |
| `ios_testflight_fallback` | Fetch/create signing files, apply profiles, build IPA, publish to TestFlight using configured environment variables. |

All three select Flutter `stable`, not an exact SDK revision. No workflow runs tests; only the unsigned workflow explicitly runs analysis. External triggers, environment groups, credentials, signing profiles (including the extension), and actual workflow outcomes cannot be inferred from YAML alone.

[android/app/build.gradle.kts](../../android/app/build.gradle.kts) uses Java/Kotlin 17 settings and Flutter-derived SDK/version values. Its release build currently uses the debug signing configuration. [ios/Podfile](../../ios/Podfile) uses a source-controlled CocoaPods setup and Flutter helpers. These build paths can indirectly invoke Flutter and must not be used by agents to bypass the execution ban.

[analysis_options.yaml](../../analysis_options.yaml) includes `flutter_lints`. No additional GitHub/GitLab/Azure/Jenkins pipeline or general standalone validation script was found in the repository.

[demo/screenshot_seed/README.md](../../demo/screenshot_seed/README.md) describes demo fixtures. `install_android_emulator.ps1` generates files even with `GenerateOnly`; its installation path uses ADB to overwrite emulator preferences and copy documents. It currently emits schema 3, not the current schema 4. It is a mutating demo utility, not a read-only validator, and was not executed.

## Mandatory validation safeguards for agents

- Use read-only inspection, source searches, link/path/symbol checks, and JSON parsing in memory where relevant.
- Inspect `git status` and `git diff`; explicitly inspect untracked new documents because a normal diff does not include them. `git diff --check` alone does not validate untracked content.
- Check the current task's authorized file allowlist. Preserve historical reports/diff artifacts and public support/privacy pages unless their modification is explicitly authorized; preserve unrelated user changes.
- Do not run Flutter/Dart, install dependencies, trigger builds/CI, or access live production data or remote WebDAV storage. Do not stage or commit. Offline diagnostics are subject to the safeguards below.
- Report checks actually performed separately from tests/generation/builds left to maintainers. Do not infer compilation, test success, or correct device behavior from static inspection.

### Offline diagnostic data safeguards

Only explicitly authorized local offline backup copies may be inspected, read-only and within the approved data scope. Analysis and review tasks must never modify, delete, restore, or upload this evidence. Restoration requires separate explicit authorization. Never include real personal travel data, credentials, production documents, or backup payloads in repository files, commits, logs, or diagnostic reports; redact sensitive output. Regression fixtures must be synthetic or appropriately anonymized. These rules do not permit live production data or remote WebDAV access; [AGENTS.md](../../AGENTS.md#offline-diagnostic-data) remains authoritative.

## External human maintainer procedure

Use the SDK constraint in [pubspec.yaml](../../pubspec.yaml) and required platform toolchains. Perform runtime validation only in a separately authorized development environment with synthetic or appropriately anonymized fixtures, not production WebDAV. Permission to inspect offline evidence read-only does not authorize loading or restoring it into an application or test environment.

ARB files are the localization source of truth. Generated files are checked in, and `lib/l10n.yaml` is present without a root counterpart; automatic configuration discovery remains unverified. A human maintainer can explicitly select the paths:

```sh
flutter pub get
flutter gen-l10n --arb-dir=lib/l10n --template-arb-file=app_de.arb --output-dir=lib/l10n
flutter analyze
flutter test
```

These commands were not executed by the agent during Phase 1, and no generated files were hand-edited in that phase. Generation may change files and must be reviewed by the maintainer. Platform builds and signing validation require their own authorized scope, and existing TestFlight workflows are publishing operations, not harmless validation commands.

## Known deviations

Tests are absent from CI and native tests are placeholders. The [document regressions](#remote-document-metadata) leave multi-device conflicts, ambiguous writes and restart recovery open. Snapshot controller/import fakes do not validate native capture. The ARB key mismatch and inconsistent historical generated-file practices need a maintained policy (TB-009). SDK selection is not pinned, and Android release signing remains debug-based (TB-013/TB-014).

## Unverified risks and future recommendations

A green build would not establish document lifecycle safety or multi-device consistency. Preserve TB-004 containment, P03.4 read protection, P03.5 logical path validation, P03.6 preference checks and P03.7 cruise JSON validation throughout the remaining integrity and recovery batches. Assign an external maintainer for generator/test/build/device validation before claiming runtime correctness. Historical Phase 1 scope: CI, signing, tests, and fixtures were left unchanged.

Historical `docs/*_result.md` reports and `.diff` artifacts preserve prior task states and their then-current validation status. They may retain the former instruction filename and older schema details; consult current architecture/source for the present implementation. They are intentionally unchanged.
