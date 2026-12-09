# Cleanup design

## Product scope

Pina cleans the Mac and user-selected external disks. Rules must work for any user: never embed a personal disk UUID, volume name, project name, archive location or account identity. There is no archive/restore feature and no agent-environment recovery workflow.

## Supported cleanup

- Known application caches: existing catalog plus CapCut cache and Akiflow/Astrology update downloads. Recheck application state at execution.
- Generated project directories, including custom `.next-*` output directories with recognizable Next contents.
- `node_modules` with a sibling package manifest and lockfile; Composer `vendor` with composer.json and composer.lock. Never treat every directory called `vendor` as a dependency directory.
- All project candidates require a readable Git worktree and no tracked files beneath the target, both at discovery and execution. Projects without Git are currently excluded.
- External selection is session-only and opt-in. Support writable local volumes identified through macOS resource values, including HDDs and SSDs. No formatting or filesystem conversion. An external selection only scans project build/dependency rules; it does not guess application cache locations on arbitrary backup disks.

## Deletion and measurements

Show exact paths and allocated size before confirmation. Dependencies are labelled as requiring reinstall and excluded from menu-bar quick cleanup. Reinstallation can require internet and compatible tools; do not describe dependency removal as having no functional effect.

Before deleting, verify directory/volume identity, path components, Git protection and tree readability. Refuse nested volumes. Check open files with lsof; non-empty diagnostics or unexpected status block deletion. No symlink traversal. Recheck the selected root between child removals. Missing AppleDouble sidecars can disappear during removal on external filesystems: an already-absent child is not an error; remaining failures are reported.

Count hard links by device plus inode. Measure free-space changes on the selected volume, not always the internal drive. Allocation on exFAT and shared blocks on APFS mean allocated sizes are not exact savings. If the disk disappears, report that the result cannot be verified.

## Boundaries and follow-up

Do not add blanket deletion of virtual machines, databases, chats, sessions, model weights, arbitrary temporary folders, or project source files. Shared package stores need package-manager-aware cleanup; do not delete the pnpm store wholesale. App-managed uv runtimes need their own cache command and environment checks before adding a rule. Electron shared caches need a reliable owner/process policy before adding them.

The checks are conservative snapshots, not a filesystem transaction. Keep producing applications closed during cleanup; do not modify or unmount a target concurrently. Large external scans and lsof checks may take time. Unreadable or unrecognized candidates are excluded, so an empty result does not imply the disk has no large files. The Spazio view remains a separate read-only browser.

## Validation

`swift test` uses disposable fixtures for manifest/lockfile requirements, Git changes after discovery, root replacement, symlink containment, source preservation and files in use. Manual release checks should additionally cover a physical external volume, unplugging/remounting, read-only volumes, permissions, nested mounts and exFAT AppleDouble behavior. No release or installation is performed by the tests.
