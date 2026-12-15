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
3. Inspect existing regression coverage and define focused additional tests and observable acceptance criteria. Determine whether the critical data-integrity stages below apply before changing tests or production code.
4. For ordinary authorized fixes, implement the smallest correction and focused regression coverage within scope. Reuse existing architecture and services. Avoid unrelated cleanup, refactoring, silent API/behavior changes, and dependency changes. Update documentation only when relevant and authorized.
5. Inspect affected callers and, as applicable, persistence, serialization/deserialization, `copyWith`, equality, localization, synchronization, and lifecycle behavior. Preserve compatibility, identities, timestamps, tombstones, reference integrity, legitimate deletion, and existing store load/reconciliation behavior. Follow the referenced domain safeguards, including all five document owner types and native intake separation.
6. For sync changes, account for local-only, remote-only, concurrent, and delete-versus-edit scenarios. Preserve the affected subsystem's conflict, tie/fallback, baseline, ETag, backup, reconciliation, and trigger/timing semantics unless a particular change is explicitly approved. Do not transfer cruise merge semantics to document sync without evidence.
7. Keep user-facing Flutter strings in all relevant ARBs through `AppLocalizations`. Leave generator execution to the maintainer and report required regeneration; never hand-patch generated files as a workaround. Keep technical instructions, code, comments, and the suggested commit message in English.
8. Perform only permitted static/read-only validation: inspect source and callers, paths/symbols and links, Git status and diffs, and whitespace errors. Explicitly read new untracked files because ordinary Git diffs omit them. Check the allowlist and preserve unrelated changes.
9. Provide exact maintainer commands for the actual changed test paths, targeted regressions, full tests, analysis, and any required generation. Use the validation reference and label every command as human-only. Replace any illustrative paths or placeholders before reporting; do not prescribe unrelated builds or publishing workflows. Specify synthetic/local test conditions and expected results.
10. Review the final diff for unrelated changes, regressions, and data-integrity risks. Deliver the report, then stop for external validation and review. Written tests and static checks do not establish successful resolution.

## Critical data-integrity fixes: staged gates

For P1 issues involving potential data loss, persistence corruption, migration, or synchronization integrity, use the following stages instead of proceeding directly through implementation. Record the current stage and evidence needed to advance. Neither elapsed time nor a passing result alone supplies missing authorization.

### Stage A - Regression test

- Create a focused regression test using synthetic or appropriately anonymized fixtures, within the authorized test-file scope. Do not modify production implementation code.
- Provide the exact human-maintainer test command and expected defect-specific failure. Stop and wait for the actual result; never run it yourself.
- Inspect the supplied result and verify that the failure demonstrates the intended defect, rather than a setup, compilation, or unrelated assertion problem. If the result is missing, unexpectedly passes, or fails for another reason, remain in Stage A and clarify the evidence within scope.

### Stage B - Corrective implementation

- Proceed only after Stage A establishes the intended failing regression and the user separately authorizes Stage B. A general initial fix authorization does not bypass this gate.
- Implement the approved minimal correction. Preserve legitimate deletion behavior, compatibility, entity identity, reference integrity, and unrelated functionality.
- Do not weaken regression assertions merely to obtain passing tests.
- Perform permitted static checks; provide exact targeted and full validation commands for the human maintainer. Stop for actual test/analyzer results and independent review.

### Stage C - Final validation

- Review actual maintainer-supplied test and analyzer results and independent review findings against acceptance criteria. Identify the code revision/results being assessed and any gaps.
- Investigate remaining failures only within the authorized scope. Do not automatically fix unrelated findings; retain the execution restrictions at every stage.
- Do not claim successful resolution until the required validation is complete. Distinguish externally reported results from checks personally performed.
- Do not automatically restore production data, deploy, publish, commit, or push. Data restoration requires separate authorization and is outside this fixing workflow.

If regression-first validation is impractical, explain the concrete obstacle, propose an alternative with acceptance criteria and residual risks, and obtain explicit approval before substituting it. Approval of an alternative never relaxes permanent execution or data-access restrictions.

## Required report

Return a German-language report in the conversation unless a separate report file is explicitly authorized. At each stopping point include these ten elements, marking pending or inapplicable items explicitly:

1. Approved defect and scope.
2. Root cause addressed and supporting evidence.
3. Changed files and implementation summary.
4. Regression tests added or updated; distinguish written from executed tests.
5. Architecture and data-integrity considerations.
6. Static checks actually performed and their results.
7. Exact human-maintainer validation commands and expected outcomes.
8. Remaining risks and unresolved questions.
9. Current stage, outstanding external validation/review, and required next authorization, if any. Cite the applicable stage gate when authorization is required; do not request already-satisfied authorization again.
10. Suggested English commit message when implementation is complete; never commit.
