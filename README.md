# MacClean

Free, local-first macOS maintenance and development storage inspector. **0.1.0-alpha**. Native Swift + SwiftUI; ARM64 first; macOS 14+ compilation target (older releases not yet tested).

## What works
- Dashboard with logical volume capacity/free space, chip and physical memory.
- Explicit read-only scans of known user caches/logs, browser caches, Trash size; developer caches (npm, pnpm, Yarn, pip, uv, Gradle, Maven, Homebrew, Electron, Xcode). No recursive cleaning.
- AI storage inventory (Codex, Claude Code, LM Studio, Ollama, Codex project storage and stale runtime candidates); models, history and credentials protected.
- User-selected folder analysis: bounded largest-file sample, old-file filter, project/build directory markers, optional SHA-256 duplicate comparison. Skips links and selected protected names; hard links counted once per target. Totals are logical size, not recoverable allocation; overlapping categories must not be summed.
- Application bundles, exact bundle-id related paths for review; launch agent/daemon plist inventory.
- Hardware, memory estimate, sampled CPU utilization, 1-minute load internally, swap, pressure where available, battery percentage and cycle count when reported, optional process list. Unknown stays unknown.
- Native navigation, Korean/English/Japanese main UI, light/dark/system, cancellable background scans, progress, search, selection and review-only plan. Technical target labels/reasons currently English.
- No dependencies, network requests, account, telemetry, sudo, Full Disk Access prompts, auto-start or privileged helper.

## Alpha safety gate
**All live cleanup, removal, startup changes, Docker pruning and Trash emptying are disabled**, even after selection. The isolated executable tests no-overwrite quarantine/restore with synthetic files; do not confuse that with a production deletion engine. Protected or inaccessible data must not be treated as safe to delete. No actual user-file cleanup is tested. See docs/SAFETY.md and docs/TESTING.md.

## Pending
Production Trash transaction/recovery journal and open-file/process validation; complete app uninstall dependency analysis; Docker local-daemon object inventory; login items and management; full old/duplicate file indexing; precise APFS allocated/shared clone space; continuous monitoring graphs, additional battery health metrics; full technical-string localization. Do not treat candidate sizes as guaranteed reclaimed bytes. No public release yet.

## Build
Command Line Tools with a macOS SDK and Swift 5.9+ (tested with Swift 6.4.2; Xcode app not required on tested host).
```sh
swift build --product MacClean
swift run CleanChecks
bash scripts/package.sh
```
Outputs are under dist/. No installation, Gatekeeper changes or sudo needed for compilation. DMG is ad-hoc signed, not notarized, for private alpha testing. Do not disable OS protections to launch it.

License: Apache-2.0. See THIRD_PARTY_NOTICES.md.
