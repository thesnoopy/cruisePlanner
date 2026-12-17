---
name: bug-fix
description: Implement a specific Cruise Planner bug fix only after explicit user authorization. Analysis reports, backlog entries, suspected defects, and review findings alone do not activate implementation.
---

# Bug fix

## Authority and boundaries

Read repository-root [AGENTS.md](../../../AGENTS.md) and the current task before editing. This instruction-only skill grants no additional permissions and never overrides permanent repository restrictions. Verify explicit implementation authorization for the specific defect, approved scope, branch, acceptance criteria, and authorized files. Preserve existing user changes. A request to analyze or review, or invocation of this skill without a specific authorized fix, is not implementation permission.

Never execute Flutter or Dart commands, including analysis, formatting, dependency resolution, generation, tests, runs, or builds, directly or indirectly through scripts, subprocesses, Gradle, Xcode, or CI. Do not install dependencies, stage, commit, push, switch branches, or change Git configuration. Work exclusively inside the repository. Provide prohibited validation commands only as instructions for the human maintainer; never execute them.

Never access live production data or remote WebDAV storage. Local offline diagnostics require explicit authorization, read-only inspection within the approved data scope, and redacted output. Never modify, delete, restore, or upload diagnostic evidence under this workflow. Do not place personal travel data, credentials, production documents, or backup payloads in repository files, logs, or reports. Tests must use synthetic or appropriately anonymized fixtures.

## Reference routing

Paths below are relative to this skill directory. Read the relevant architecture and verify the affected source; do not duplicate architecture descriptions or repair known deviations incidentally.

| Concern | Reference |
| --- | --- |
| Source map, UI, models, store ownership, localization | [Architecture overview](../../../docs/architecture/overview.md) |
| Serialization, migration, cruise merge, baselines and reconciliation | [Persistence and synchronization](../../../docs/architecture/persistence-and-sync.md) |
| Document authorities, all owner types, import/linking and lifecycle | [Documents](../../../docs/architecture/documents.md) |
| Native bridges, pending queue, iOS extension and capture | [Native share and snapshots](../../../docs/architecture/native-share-and-snapshots.md) |
| Existing regression coverage and human-maintainer commands | [Validation](../../../docs/architecture/validation.md) |
| Related evidence and scope context, never implementation authority | [Technical backlog](../../../docs/technical-backlog.md) |

## Implementation workflow

1. Identify the approved analysis or equivalent defect evidence, scope, acceptance criteria, and authorized files. Inspect Git status, current branch, and existing changes read-only. If required work falls outside authorization, prepare a concrete scope proposal and stop before that work.
2. Verify that evidence supports the proposed correction. If the underlying cause remains materially uncertain, stop and recommend further read-only analysis; do not implement a speculative fix.
3. Inspect existing coverage and define observable acceptance criteria. Select regressions by risk, parameterize equivalent inputs and preserve meaningful assertions. Determine whether the critical stages below apply before changing tests or production code.
4. For ordinary authorized fixes, implement the smallest correction with focused coverage and relevant documentation in the same scope. Reuse existing architecture and services. Avoid unrelated cleanup, refactoring, silent API/behavior changes, and dependency changes.
5. Inspect affected callers and, as applicable, persistence, serialization/deserialization, `copyWith`, equality, localization, synchronization, and lifecycle behavior. Preserve compatibility, identities, timestamps, tombstones, reference integrity, legitimate deletion, and existing store load/reconciliation behavior. Follow the referenced domain safeguards, including all five document owner types and native intake separation.
6. For sync changes, account for local-only, remote-only, concurrent, and delete-versus-edit scenarios. Preserve the affected subsystem's conflict, tie/fallback, baseline, ETag, backup, reconciliation, and trigger/timing semantics unless a particular change is explicitly approved. Do not transfer cruise merge semantics to document sync without evidence.
7. Keep user-facing Flutter strings in all relevant ARBs through `AppLocalizations`. Leave generator execution to the maintainer and report required regeneration; never hand-patch generated files as a workaround. Keep technical instructions, code, comments, and the suggested commit message in English.
8. Perform only permitted static/read-only validation: inspect source and callers, paths/symbols and links, Git status and diffs, and whitespace errors. Explicitly read new untracked files because ordinary Git diffs omit them. Check the allowlist and preserve unrelated changes.
9. Give exact human-only commands for focused checks when due, with synthetic conditions and expected outcomes. Link the [maintainer procedure](../../../docs/architecture/validation.md#external-human-maintainer-procedure) for shared commands and identify required generation. Follow the [validation schedule](../../../docs/architecture/validation.md#intermediate-and-release-validation). Intermediate states may be non-compiling. Record blocked checks and the next compilable milestone. Never add temporary compatibility layers for build continuity.
10. Review the final diff for unrelated changes, regressions and data-integrity risks. Distinguish implementation progress from externally verified resolution.

## Critical data-integrity fixes: staged gates

Apply these stages to confirmed critical production corrections, including P1 data loss, persistence, migration and synchronization integrity fixes. Package approval alone never authorizes Stage B. Group related regressions for one cause. New architecture components receive contract tests alongside implementation without artificial RED. Preserve mandatory old-behavior evidence and apply these stages to any critical correction within a mixed package.

### Stage A - Regression test

- Reuse applicable defect-specific evidence or create a focused regression using synthetic or appropriately anonymized fixtures within the authorized test-file scope. Capture old behavior while the affected path is compilable. Do not modify production implementation code.
- If reproduction is practical and evidence is missing, provide the exact human-maintainer test command and expected defect-specific failure. Wait for the actual result before advancing the correction. Never run it yourself.
- Verify that the result demonstrates the intended defect. Missing results, unexpected passes, compilation, setup and unrelated failures do not count as RED.
- If regression-first evidence is impractical, document the specific obstacle, alternative evidence, acceptance criteria and residual risk. Obtain explicit approval before substitution. Preserve mandatory architecture acceptance scenarios, including reproduction of both TB-001 patterns. Permanent execution and data restrictions always apply.

### Stage B - Corrective implementation

- Proceed only after verified defect-specific RED or the explicitly approved Stage A alternative and separate explicit user authorization for Stage B.
- Implement the approved minimal correction. Preserve legitimate deletion behavior, compatibility, entity identity, reference integrity, and unrelated functionality.
- Preserve regression assertions across API changes. Include relevant documentation with the correction within the allowlist.
- Perform permitted static checks. Schedule maintainer validation and independent architectural review at a meaningful compilable milestone. Leave closure pending until evidence is available. Continue other authorized work only within its dependencies and gates.

### Stage C - Final validation

- Assess actual maintainer-supplied focused GREEN, full suite and analyzer results and independent architectural review against acceptance criteria for the tested revision. Account for any approved alternative and remaining gaps. Reuse matching milestone evidence.
- Investigate remaining failures only within the authorized scope. Do not automatically fix unrelated findings; retain the execution restrictions at every stage.
- Do not claim successful resolution until the required validation is complete. Distinguish externally reported results from checks personally performed.
- Do not automatically restore production data, deploy, publish, commit, or push. Data restoration requires separate authorization and is outside this fixing workflow.

## Required report

Report concisely in German in the conversation unless a report file is explicitly authorized. Include the approved scope, cause and evidence, changed files, regression coverage, checks performed and remaining risks. State the current stage, next maintainer checks, pending review and any missing authorization. Cite the relevant gate without requesting approval twice. Link existing results. Suggest an English commit message for the coherent implementation, tests and documentation change. Never commit.
