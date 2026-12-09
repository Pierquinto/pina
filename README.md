# Pina

Pina is a small native macOS app that keeps your Mac tidy, like a good cleaning lady: it scrubs away the gigabytes you do not need. It shows what is filling your disk and memory, and clears what can safely be regenerated.

Built with SwiftUI, no dependencies, no telemetry. The only network call is a daily check for a newer release on GitHub (see [Updates](#updates)). The interface is currently in Italian.

## What it does

- **Panoramica (Overview):** free disk space, memory pressure, swap, uptime and the apps using the most memory.
- **Pulizia (Clean up):** developer caches (npm, pnpm, Bun, Yarn, pip, uv, Composer, Xcode DerivedData, Playwright, node-gyp, Homebrew), app caches (Cursor, Claude, Codex, Spotify, Chrome, CapCut, Akiflow and Astrology, only while the app is closed) and build folders (`.next`, `.next-*`, `.astro`, `.nuxt`, `.svelte-kit`, `.turbo`, `.parcel-cache`), plus reinstallable Node and Composer dependencies. Dependencies are labelled explicitly and excluded from menu-bar quick cleanup. Every item shows its size, and nothing is deleted without a confirmation listing the exact paths.
- **External drives:** choose a writable local external drive or one of its folders in Pulizia → Disco esterno. Pina lists verified generated folders within that selection and measures free space on that volume. No drive name, UUID or personal directory is hard-coded.
- **Memoria (Memory):** shows memory pressure and the apps using the most RAM, flags apps left open without any window, and quits the ones you choose. No password needed.
- **Disinstalla (Uninstall):** removes an app together with the files it leaves in `~/Library`, moving everything to the Trash so it can be recovered.
- **Spazio (Space):** a read-only, drill-down map of the folders and files taking up space.
- **Menu bar indicator:** shows how much memory is in use and opens a panel with two quick actions. *Free memory*: pick which apps to quit, starting from those left open without windows, and see how much RAM came back. *Free space*: remove every cache and build folder that is safe to delete right now, after showing the exact list.

Folder sizes are measured natively on all CPU cores, so scans take a fraction of the time `du` would need. Pina keeps running in the menu bar when you close its window; quit it from the panel or with ⌘Q.

## Safety rules

- Automatic cleanup stays inside your home. External cleanup requires an explicit folder selection; it does not follow symbolic links or cross into nested volumes. The selected directory and volume identity are rechecked before deletion.
- It only removes caches and generated folders. Chats, sessions, databases and virtual machines are never on the list.
- App caches are locked while the app is running, including a fresh check before deletion. Open files or failures to check them block folder cleanup.
- Project cleanup requires a manifest and a readable Git repository with no tracked files in the candidate folder. Node and Composer dependencies also require a lockfile. Unknown or unverifiable folders are excluded, even when their names look disposable.
- Disk usage is an estimate, not a guarantee of reclaimed space: allocation blocks, hard links, APFS sharing and concurrent disk activity can change the result. The completion report uses the free-space change on the selected volume.
- Leftover files are matched only by exact bundle identifier or exact app name, never by partial text.
- Cache cleanup is permanent; uninstalling goes through the Trash.

## Install

Requires macOS 14 Sonoma or later on a Mac with Apple Silicon (M1 or later). Intel Macs can build it from source.

1. Download `Pina-<version>.zip` from the [latest release](https://github.com/Pierquinto/pina/releases/latest).
2. Double-click the zip to extract `Pina.app`.
3. Drag `Pina.app` into your `Applications` folder and open it.

The app is signed with a Developer ID and notarized by Apple, so it opens without security warnings.

Some features ask for permissions along the way:

- **Uninstall** may ask for your password when an app was installed by an administrator.
- To measure folders such as Mail or Safari data, give Pina Full Disk Access in System Settings → Privacy & Security. Without it those folders are simply skipped.

To remove Pina, drag it to the Trash.

## Updates

Once a day Pina asks GitHub whether a newer release exists. If there is one, a notice appears in the menu bar panel and in the sidebar, with a button that opens the release page. Nothing is downloaded or installed automatically: to update, download the new zip and replace `Pina.app`.

The check sends no data beyond the request itself and keeps no cookies. To turn it off:

```bash
defaults write app.pina.mac ControlloAggiornamenti -bool NO
```

Versions 0.1.0 and 0.2.0 do not include the check, so they have to be updated by hand once.

## Build from source

Requires macOS 14 or later and the Swift toolchain (the Xcode Command Line Tools are enough).

```bash
./build.sh
```

The app is installed in `~/Applications/Pina.app`. Set `BUNDLE_ID` to use your own identifier, and `DEST` to install elsewhere. To redraw the icon: `swift scripts/make-icon.swift`.

A local build is signed ad hoc, so the first launch may need right click → Open. To produce a signed and notarized zip, as in the releases, use `scripts/release.sh` with your own Developer ID certificate and notarytool profile (instructions at the top of the script).

Build folders are searched in common project locations in your home (`Development`, `Developer`, `Projects`, `Code`, `Sites`, `src`, `GitHub`) and in Codex and Cursor worktrees.

## Cleanup development

Run `swift test` to exercise disposable fixtures: tracked files, missing manifests and lockfiles, replaced directories, symlinks and open files. Tests do not clean real projects or external disks.

See [cleanup design](docs/cleanup.md) for the supported rules and current limitations. Pina is a general-purpose cleanup app; project archive/restore workflows and personal development-environment recovery are outside its scope.

## License

Pina is **source-available**, not open source in the OSI sense. It is released under the [PolyForm Noncommercial License 1.0.0](LICENSE.md): you can use, study, modify and share it for any noncommercial purpose. Selling it, bundling it in a paid product or using it commercially requires a separate commercial license from the author: [open an issue](https://github.com/Pierquinto/pina/issues) to ask for one.

Copyright (c) 2026 Pierquinto Manco.
