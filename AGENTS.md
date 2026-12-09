# Pina

Native macOS SwiftUI cleanup app. Start with README.md and docs/cleanup.md.

- Keep cleanup generic for all users and disks. Do not introduce personal disk IDs, paths or project names.
- Project restoration, archive migration and agent environment recovery are outside product scope.
- Never classify data as disposable solely by directory name or size. Preserve source, tracked files, databases, sessions, virtual machines and models.
- External cleanup requires explicit selection, containment and volume checks. Do not expand automatic home cleanup to arbitrary volumes.
- Run `swift test` and `swift build` for cleanup changes. Use disposable fixtures; never run cleanup on the user's real data to test it.
- `build.sh` installs/replaces an app by default; use an explicit temporary DEST when preparing an artifact. Do not publish a release or change licensing without an explicit request.
