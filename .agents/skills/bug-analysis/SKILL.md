---
name: bug-analysis
description: Investigate Cruise Planner defects, unexpected behavior, exceptions, regressions, inconsistent state, sync problems, or potential data loss in read-only Analysis mode. Does not implement fixes.
---

# Bug analysis

## Authority and boundaries

Read repository-root [AGENTS.md](../../../AGENTS.md) and the current task before investigating. This instruction-only skill grants no additional permissions and never overrides permanent repository restrictions. Respect the approved scope, branch, and file allowlist; preserve existing user changes.

Operate exclusively in Analysis mode. Do not modify source, tests, configuration, backlog, or documentation. Return findings in the conversation; a separate report file requires explicit authorization for that deliverable only, not for implementation.

Never execute Flutter or Dart commands, directly or indirectly through scripts, subprocesses, Gradle, Xcode, or CI. Do not install dependencies, stage, commit, push, switch branches, or change Git configuration. Work inside the repository and use only permitted read-only inspection. Human-maintainer commands in documentation are not agent execution permission.

Never access live production data or remote WebDAV storage. Inspect local offline diagnostic copies only with explicit authorization, read-only and within the approved data scope. Never modify, delete, restore, or upload that evidence. Redact sensitive output; never place personal travel data, credentials, production documents, or backup payloads in repository files, logs, or reports. Use synthetic or appropriately anonymized examples for proposed regressions.

## Reference routing

Paths below are relative to this skill directory. Read only the documentation relevant to the defect, then verify the affected source; documentation and backlog entries are context, not proof of runtime behavior or permission to fix findings.

| Concern | Reference |
| --- | --- |
| Source map, UI, models, state ownership, localization | [Architecture overview](../../../docs/architecture/overview.md) |
| Persistence, schemas, migration, cruise merge and reconciliation | [Persistence and synchronization](../../../docs/architecture/persistence-and-sync.md) |
| Document metadata, files, owners, import/linking, deletion and sync | [Documents](../../../docs/architecture/documents.md) |
| Android/iOS intake, queues, handoff and PDF capture | [Native share and snapshots](../../../docs/architecture/native-share-and-snapshots.md) |
| Existing coverage, permitted checks and external validation | [Validation](../../../docs/architecture/validation.md) |
| Related findings and outstanding evidence | [Technical backlog](../../../docs/technical-backlog.md) |

## Investigation workflow

1. Establish the reported symptom, expected and actual behavior, affected version, environment, and reproduction conditions where known. Mark unknowns explicitly; ask for missing information when it materially limits investigation while continuing independent permitted inspection.
2. Inventory available evidence, missing information, and related backlog entries. Inspect Git status and the current branch read-only to understand existing changes and task constraints.
3. Read the relevant architecture references and source. Trace the affected flow across UI, models, stores, services, persistence, synchronization, and native components as applicable. Inspect callers and boundaries instead of attributing a visible symptom immediately to its screen.
4. Inspect relevant Git history and existing tests when useful. Treat test source as intended coverage, not an executed result. Do not execute reproduction steps; document steps and expected observations for external validation.
5. Where the cause is uncertain, compare plausible hypotheses against supporting and contradictory evidence. Identify the smallest discriminating check. Avoid speculative failure chains or defensive changes without a credible risk.
6. Keep these evidence categories distinct in the report: user-reported observations; verified source facts; verified diagnostic evidence; probable explanations; unconfirmed hypotheses; runtime behavior requiring external validation. Record provenance and scope for diagnostic evidence. Static inspection is never a runtime reproduction.
7. Identify a root cause only where evidence permits. State confidence and remaining uncertainty; never promote an unconfirmed hypothesis to a confirmed cause.
8. Distinguish a demonstrated defect from an integrity risk, a required replacement contract and optional maintenance. Identify the relevant [package](../../../docs/architecture/implementation-plan.md#implementation-packages) where applicable. Propose the smallest justified correction, affected files and observable acceptance criteria. Prefer focused regression-first evidence for confirmed critical defects where practical. Recommend contract coverage for new components without artificial RED. Reuse coverage and group equivalent variants. Propose tests without writing them.
9. Deliver the report and stop. Request explicit implementation authorization for the concrete proposed scope before any fix or test changes. Never transition implicitly to Implementation mode or invoke a fixing workflow merely because a defect was found. If implementation is already separately authorized, preserve that authorization but end this Analysis-only workflow; any implementation must follow its approved scope and applicable stage gates.

## Data integrity investigations

For persistence, migration, synchronization, or potential data loss, examine the following where applicable and mark items that remain unverified:

- Entity identities and collection membership; distinguish missing records, physical removal, and soft-deleted records/tombstones.
- Actual schema versions and migration behavior; inspect serialization/deserialization, `copyWith`, equality (including Equatable), and backward compatibility together. Do not infer the schema from storage-key suffixes.
- Persisted local data versus rendered UI state, stale snapshots, multiple `CruiseStore` instances, and concurrent mutations. Do not assume cross-instance notifications.
- Baselines and three-way merge where implemented; local-only changes, remote-only changes, changes on both sides, and deletion versus modification.
- Timestamp ordering, newer-wins rules and tie/fallback behavior, ETags, backup-before-overwrite semantics, reconciliation, and repeated sync cycles. Verify which rules apply to the affected subsystem; cruise and document sync semantics differ.
- Referential integrity and the document lifecycle, including all five owner types, linking/unlinking, soft deletion, and hard cleanup under the established local metadata/file and remote authorities.

For authorized offline comparisons, compare identities, membership, lifecycle metadata, and relevant fields within the approved scope. File sizes alone do not establish data loss or its cause. Report redacted conclusions and evidence limits, never raw sensitive payloads. Inspection approval never authorizes restoration or loading evidence into a running application.

## Required report

Report concisely in German. Include impact, relevant source locations and evidence, reproduction status, likely cause and uncertainty. Explain any competing explanations that affect the decision. State the proposed scope, risks, focused checks, pending runtime evidence and next authorization boundary. Link existing evidence instead of repeating it.
