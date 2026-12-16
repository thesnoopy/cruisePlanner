# Product backlog

PB identifiers are stable. These planned features are deferred beyond the [Target Architecture 2.0](architecture/target-architecture.md) integrity work. The [technical backlog](technical-backlog.md) tracks defects and release dependencies. Planning does not authorize implementation.

## PB-001 Document trash and restoration UI

**Priority:** P3  
**Status:** Planned

Allow users to inspect soft-deleted documents and explicitly restore eligible content during retention. Show whether restoration is available and explain missing content or unresolved conflicts.

**Dependency.** Validate the [document lifecycle](architecture/target-architecture.md#112-deletion-and-restoration) across all five owner types, including offline use, before exposing restoration.

**Acceptance criteria**

- An eligible document can be restored to a valid owner after verifying the original content. Preserve its identity and deletion history.
- Opening the trash or reconnecting an old device never restores a document implicitly. A confirmed restoration survives restart and subsequent sync.
- Display the minimum 365-day retention from the confirmed decision without implying automatic deletion at expiry.

## PB-002 User-friendly document filenames

**Priority:** P3  
**Status:** Planned

Use the current document title as the user-visible filename when opening, sharing or exporting a document. Keep stable internal identity and storage paths independent of the editable title. The internal `original.<ext>` filename may remain unchanged.

**Acceptance criteria**

- Derive a platform-safe name from the current title. Preserve the original extension, provide a fallback for an unusable title and handle duplicate names without overwriting another file.
- Verify opening, sharing and exporting on supported platforms. If temporary copies are needed, keep them available for the handoff and clean them up safely after completion, cancellation or interruption.
- Renaming a title leaves the document ID, original bytes, SHA-256, owner links and remote file identity intact. Synchronize metadata without uploading unchanged content again.
