# Repository agent instructions

## 1. Scope and objectives

Cruise Planner is a local-first Flutter application for cruise details, itineraries, excursions, travel logistics, documents, optional WebDAV synchronization, and native Android/iOS share intake. Preserve reliable persistence, consistent UI, and robust offline behavior. Stability takes priority over elegance.

This is the canonical repository instruction file. Implementation details and evidence belong in [docs/architecture/](docs/architecture/overview.md); known findings belong in the [technical backlog](docs/technical-backlog.md). Existing deviations do not authorize further deviations or unsolicited repairs.

## 2. Mandatory execution restrictions

- Never execute Flutter or Dart commands, regardless of SDK availability. This includes analysis, formatting, dependency resolution, generation, tests, runs, and builds, whether invoked directly or through scripts, alternate shells, subprocesses, or another tool.
- Do not use Gradle, Xcode, helper scripts, or CI triggers to bypass that restriction by invoking Flutter or Dart indirectly.
- Do not install dependencies.
- Do not stage, commit, push, switch branches, or change Git configuration. Suggest an English commit message in the report instead.
- Work exclusively inside the repository/project directory (`cruise_app` in this workspace). Never write outside it. Create or move files only when necessary for the authorized task.
- Respect the branch, scope, file allowlist, and additional restrictions of the current authorized task. Temporary task restrictions belong in the task prompt, not in this permanent instruction file. Authorization to implement a specific task does not permit unrelated changes or override permanent execution restrictions.
- Human maintainer commands in the README, architecture documentation, historical reports, or CI files do not grant execution permission to coding agents.

### Offline diagnostic data

- Never access live production data or remote WebDAV storage. Local offline backup copies may be inspected only with explicit authorization, using read-only operations within the approved data scope.
- An analysis or review task must never modify, delete, restore, or upload offline backup evidence. Data restoration requires a separate explicit authorization; it is not permitted by analysis or inspection approval.
- Never include real personal travel data, credentials, production documents, or backup payloads in repository files, commits, logs, or diagnostic reports. Redact sensitive diagnostic output.
- Regression tests must use synthetic or appropriately anonymized fixtures.

## 3. Operating modes and communication

| Mode | Allowed work | Boundary |
| --- | --- | --- |
| Analysis | Read-only investigation and evidence-based reporting. | No file modifications. |
| Implementation | Modifications within an explicitly authorized scope. | No unrelated fixes, cleanup, or scope expansion. |
| Review | Read-only inspection and findings. | No automatic fixes. |

An analysis or review request never implicitly authorizes implementation. Use conservative solutions when uncertain; separate verified source facts, user reports, assumptions, and unverified runtime risks. Do not make claims about unseen code or claim a runtime reproduction from static inspection.

Communicate with the user in German. Write technical/agent prompts, source code, code comments, and commit messages in English. Use precise technical language. User-visible application strings remain localized through the established localization system.

## 4. Focused changes

- Keep changes minimal and limited to the concrete problem. Preserve existing patterns, architecture, and data flows.
- Do not perform unnecessary refactorings, silent API changes, silent behavior changes, or cleanup that changes behavior.
- Avoid unnecessary dependencies and broad dependency upgrades without a clear, explicitly scoped reason; the execution restrictions still apply.
- Reuse existing services/helpers instead of duplicating logic or creating parallel flows.
- Inspect obvious callers and related serialization, persistence, and localization surfaces when affected. Include relevant tests and documentation in the authorized implementation scope.

## 5. Architectural invariants

- Keep screens/widgets focused on presentation, form interaction, and navigation. Do not introduce business logic into widgets.
- Business logic belongs in stores, services, models, extensions, or clearly bounded helpers. Keep domain models simple and coherent.
- Prefer IDs in navigation; screens resolve current data through the store rather than passing complete domain objects.
- **Current implementation.** Multiple `CruiseStore` instances have independent snapshots and notifications. Keep existing load and reconciliation safeguards on legacy paths until their explicitly authorized replacements are validated. Never assume cross-instance notifications.
- **Approved target.** The application composition root owns one writable `CruiseStore`, one writable `DocumentStore` and one shared Sync Coordinator. Inject them explicitly. Screens must never create or dispose these authorities. Apply targeted commands to current full records, including hidden tombstones. Keep filtered projections read-only.
- **Transition.** Never introduce parallel writable authorities, dual writes or independent writable fallbacks. Require the approved [integrity contracts and activation gates](docs/architecture/implementation-plan.md) and their validation before activating replacement persistence or synchronization. Never expose incomplete implementations to production data. Retire reload workarounds only after all affected consumers use validated reactive publication and reconciliation.
- Services encapsulate IO and platform-specific operations. Preserve the existing UI structure unless the authorized task requires a change.

See [overview](docs/architecture/overview.md) for the source map, navigation, and known deviations.

## 6. Persistence and model safeguards

- For model or persisted-data changes, inspect `toMap`/`toJson`, `fromMap`/`fromJson`, `copyWith`, equality (including Equatable), serialization, and backward compatibility together.
- Change SharedPreferences/JSON structures compatibly. If an authorized change cannot be compatible, implement an explicit migration. Keep JSON stable, consistent, and understandable.
- Preserve schema validation, migration behavior, entity identities, timestamps, tombstones, and reference integrity. Do not infer the payload schema from a storage-key suffix.
- Do not introduce an additional persistence authority or silently change existing data flows.
- The target stores versioned cruise and document JSON in immutable generations with a shared commit pointer and recoverable intent. Commit both domains and pending work together before reporting success. Verify filesystem durability on each target platform before activation. Preserve the last known good state. Reclaim only proven obsolete generations independently of document deletion.
- Reject incomplete, duplicate, corrupt or incompatible state as a save base. Never reset it to empty or save a partially decoded collection. After local cutover, allow legacy domain preferences only as read-only migration or recovery inputs. Never fall back automatically to older state.

See [persistence and sync](docs/architecture/persistence-and-sync.md).

## 7. Document safeguards

- `DocumentStore` is the local metadata authority; `DocumentFileStore` is the local file authority.
- Remote/WebDAV behavior belongs only in `DocumentRemoteStore` or dedicated sync/remote services. Never add remote logic to either local store.
- Keep document metadata compatible. Do not introduce a second metadata structure. Prefer relative paths and avoid unnecessary absolute paths.
- Treat document content as immutable where the established architecture does so; preserve the existing metadata/lifecycle operations.
- Preserve all five document owner types: Cruise, Excursion, TravelItem, PortCall, and SeaDay.
- Reuse the established import pipeline, deduplication, and linking behavior. Do not create another import path or owner-specific workaround when existing services apply.
- Evaluate the last active reference across all cruises and all five owner types, including descendants of deleted parents. Distinguish active, historical and unresolved references. Coordinate imports, links, final-unlink soft deletion or pending review, owner deletion and sync obligations in one recoverable local commit.
- Preserve identifiable, ordered lifecycle decisions and deletion tombstones permanently, including across explicit restoration. Retain originals for at least 365 days from confirmed deletion. Unknown confirmation dates prohibit removal. Expiry alone never authorizes it. Keep irreversible document cleanup disabled for the initial architecture release. Any later activation requires separate approval and validated cross-device protection through removal and recovery.

See [documents](docs/architecture/documents.md).

## 8. Native share-intake safeguards

- Preserve native share intake; do not reintroduce a third-party intake plugin when the native bridge approach is established.
- Keep Android/iOS behind the same Flutter-side abstraction where possible. Keep native bridges thin and `ShareIntakeService` the central Flutter intake/pending-queue layer.
- Do not duplicate pending-queue business logic. Reuse Flutter review, assignment, import, and linking flows across targets.
- Acknowledge assignments only after all requested local operations, including both parts of a combined URL and PDF assignment, are durably committed. Make replay idempotent. Native intake bridges and extensions must never write the authoritative state files.
- Keep the iOS Share Extension native and lightweight, exchanging data through App Group/shared resources. Do not add unnecessary Flutter UI to the extension. The main app owns pending review, assignment, and import; preserve robust, system-compatible handoff.
- Encapsulate Android share intents in platform code, normalize payloads for Flutter, and do not put UI logic in native intake bridges.

See [native share and snapshots](docs/architecture/native-share-and-snapshots.md) for existing transport buffers, platform capture code, and known deviations.

## 9. Synchronization safeguards

Before any authorized sync change, account for local-only changes, remote-only changes, both sides changed, and deletion versus modification.

- Preserve implemented newer-wins, tie and fallback rules unless an explicitly authorized change applies an approved replacement contract. Review validator, backup, timing, baseline and retry changes explicitly. Resolve cruises and children independently. Absence alone never proves deletion. Retain cruise tombstones until explicitly approved otherwise. Preserve legitimate document unlinks and evaluate document lifecycle decisions separately. Protect conflicting versions when no reliable baseline exists.
- Under the target contract, perform network IO on immutable revisioned snapshots outside the local commit boundary. Apply acknowledgments and baselines through that boundary, preserving intervening edits and durable pending work. Reconcile remote configuration changes explicitly.
- Validate compatibility and conditional write requirements for every remote mutation. Verify exact backups before overwrite. Never prune remote backups automatically. Deployment requires proven server-side exclusion of incompatible writers and a separately approved production migration procedure.
- Do not silently change ETag/timestamp handling, backup-before-overwrite behavior, baseline handling, reconciliation, or trigger/timing behavior.
- Merge logic must not lose data. Preserve offline-safe, robust behavior and existing remote backups.
- A suspected defect requires an explicitly scoped investigation/change; do not repair it incidentally outside the current authorized scope.

## 10. UI and localization safeguards

- Keep UI simple and free of business logic. Do not change its structure unnecessarily.
- Target views observe committed cruise and document changes, including metadata-only updates. Preserve drafts and unrelated concurrent edits. Save only changed fields, require the user's explicit choice on same-field conflicts and never resurrect a deleted entity from a draft. Preserve current immediate creation and cancellation behavior for the initial release.
- Do not hardcode user-facing Flutter text; use `AppLocalizations`. Add new strings to all relevant ARB files.
- ARBs are the source of truth. Generator execution is an external human maintainer responsibility because coding agents may not execute Flutter/Dart. Do not hand-patch generated files as a permanent workaround; report any required regeneration explicitly.
- Preserve valid text encoding; do not introduce mojibake.
- Add debug/status UI only when necessary and temporary. Remove or reduce temporary diagnostics after successful verification within the authorized scope.
- Native UI also needs a deliberate localization approach; the native extension cannot directly consume Flutter localization widgets. Do not treat this limitation as permission for additional unlocalized text.

See [overview](docs/architecture/overview.md) and [validation](docs/architecture/validation.md).

## 11. Native platform safeguards

- Keep Android changes minimal. Prefer a targeted cause-level plugin/toolchain fix over broad Gradle workarounds.
- Treat iOS changes cautiously. Preserve Share Extension separation from Runner, App Groups, URL/handoff mechanisms, and build/signing setup.
- Do not patch generated files as a permanent solution. Pod/Xcode/build workarounds must be deterministic and source-controlled if explicitly authorized.
- These rules do not authorize native, signing, or CI changes outside the task scope or any prohibited command execution.

## 12. Logging safeguards

Critical processes must log understandable decisions and selected states. Avoid unnecessary `print` statements in final code. After successful verification, remove or reduce temporary debug output within the authorized scope. Existing debug output is not a template for new permanent diagnostics.

## 13. Validation and reporting

Use the [implementation packages](docs/architecture/implementation-plan.md#implementation-packages) as planning units. Require explicit scope, branch and file allowlist before implementation. One authorization may cover several phases with their dependencies and acceptance criteria intact. Keep code, tests and relevant documentation together in one reviewable change where practical. Update the phase tracker briefly and link evidence once. Avoid separate documentation stages and repeated requests for an already authorized step.

For confirmed critical production corrections, including P1 data-integrity fixes, follow the [bug-fix skill](.agents/skills/bug-fix/SKILL.md). Use focused regression-first evidence where practical. Require observed defect-specific RED or an explicitly approved alternative and separate explicit Stage B authorization. Require actual maintainer-run GREEN, analyzer evidence, independent architectural review and Stage C assessment for closure. Package approval cannot bypass these gates. Write contract tests alongside new components without artificial RED. Preserve meaningful assertions, select cases by risk and parameterize equivalent inputs.

Intermediate states need not compile, build or be usable. Maintain architectural quality and isolation from production data and production WebDAV throughout. Avoid temporary compatibility layers, UI or persistence solely for intermediate builds. Use [compilable integration milestones](docs/architecture/validation.md#intermediate-and-release-validation) for maintainer checks. Record unavailable checks as pending. Implementation completion proves no runtime behavior. Full application builds, manual functional tests, real-device and multi-device sync testing follow P18 implementation. Require full automated validation, analyzer checks, builds, platform acceptance and independent review before release. Preserve every activation gate.

Use only permitted static/read-only validation. Inspect Git status and diffs, and explicitly read newly created untracked files because a normal Git diff omits their contents. Check links, documented paths/symbols, and consistency against source. Preserve existing user changes and historical reports unless their modification is explicitly requested.

Report changed files, behavior/documentation changes, evidence, validation actually performed, remaining risks, and checks left to human maintainers. Never report tests, analysis, generation, builds, or device behavior as successful when they were not run. Analysis/review results stay in the conversation unless a report file is explicitly requested. Finish implementation reports with a precise suggested English commit message. Never commit.

## 14. Architecture references

- [Approved Target Architecture 2.0](docs/architecture/target-architecture.md)
- [Implementation plan, dependencies and migration gates](docs/architecture/implementation-plan.md)

- [Overview and source map](docs/architecture/overview.md)
- [Persistence, migration, and cruise synchronization](docs/architecture/persistence-and-sync.md)
- [Documents, linking, and lifecycle](docs/architecture/documents.md)
- [Native share intake and PDF snapshots](docs/architecture/native-share-and-snapshots.md)
- [Validation, tests, and build infrastructure](docs/architecture/validation.md)
- [Technical backlog](docs/technical-backlog.md)
