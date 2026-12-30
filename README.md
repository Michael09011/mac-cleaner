# MacClean

Free, local-first macOS maintenance and development storage inspector. **0.1.1-alpha**. Native Swift + SwiftUI; ARM64 first; macOS 14+ compilation target (older releases not yet tested).

## What works
- Dashboard with logical volume capacity/free space, chip and physical memory.
- Explicit read-only scans of known user caches/logs, browser caches, Trash size; developer caches (npm, pnpm, Yarn, pip, uv, Gradle, Maven, Homebrew, Electron, Xcode). No recursive cleaning.
- AI storage inventory (Codex, Claude Code, LM Studio, Ollama, Codex project storage and stale runtime candidates); models, history and credentials protected.
- User-selected folder analysis: bounded largest-file sample, old-file filter, project/build directory markers, optional SHA-256 duplicate comparison. Skips links and selected protected names; hard links counted once per target. Totals are logical size, not recoverable allocation; overlapping categories must not be summed.
- Application bundles, exact bundle-id related paths for review; launch agent/daemon plist inventory.
- Hardware, memory estimate, sampled CPU utilization, 1-minute load internally, swap, pressure where available, battery percentage and cycle count when reported, optional process list. Unknown stays unknown.
- Native navigation, Korean/English/Japanese main UI, light/dark/system, cancellable background scans, progress, search, selection and explicitly approved Trash plan. Technical target labels/reasons currently English.
- No dependencies, network requests, account, telemetry, sudo, Full Disk Access prompts, auto-start or privileged helper.

## Alpha safety gate
0.1.1-alpha enables a narrow **reversible, selected-file Trash workflow**. Select a fully scanned supported cache, review the exact files and sizes (regular files older than 24 hours, up to 2,000 per plan), then explicitly confirm. Only npm, pnpm, Yarn, pip, uv, Electron, electron-builder, Homebrew and listed browser cache roots are eligible. Related executable and open-file checks run before processing; unknown checks, stale metadata, hard links, symlinks, cross-volume moves and permission errors block files. The independent journal is stored locally. Restore is exclusive, never overwrites an existing path and requires the Trash item and original parent to still exist. Cancel stops subsequent files. Actual reclaimed space is not guaranteed until the user empties Trash using Finder. The app does not permanently delete files or empty Trash. No real user cache has been moved in testing. See docs/SAFETY.md and docs/TESTING.md.

## Pending
Broader safe cache/log/temp cleanup; production process/open-file detection on different OS versions; Trash/TCC behavior on actual user data; batch restore and complete persistent success/failure history; complete app uninstall dependency analysis; Docker local-daemon inventory/prune; login-item management; full old/duplicate indexing; APFS physical/shared clone sizes; continuous monitoring graphs, complete technical-string localization. Never treat scan totals as guaranteed reclaimable bytes. No public release.

## Build
Command Line Tools with a macOS SDK and Swift 5.9+ (tested with Swift 6.4.2; Xcode app not required on tested host).
```sh
swift build --product MacClean
swift run CleanChecks
bash scripts/package.sh
```
Outputs are under dist/. No installation, Gatekeeper changes or sudo needed for compilation. DMG is ad-hoc signed, not notarized, for private alpha testing. Do not disable OS protections to launch it.

License: Apache-2.0. See THIRD_PARTY_NOTICES.md.
