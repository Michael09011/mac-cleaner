# Third-party notices and research

MacClean is original Swift/SwiftUI source under Apache-2.0. No third-party runtime code, assets, scripts, UI artwork, package dependencies, telemetry or updater are bundled. Apple SDK/system frameworks (Foundation, AppKit, SwiftUI, CryptoKit, IOKit, Darwin) are OS-provided; no SDK redistributed.

Research, not copied code:
- [Mole CLI](https://github.com/tw93/Mole), [license](https://github.com/tw93/Mole/blob/main/LICENSE): current GPL-3.0 text. Reviewed dry-run and protected-path principles; separate commercial GUI not imported.
- [Pearcleaner](https://github.com/alienator88/Pearcleaner): source-available fair-code non-monetization terms, not suitable for Apache-only redistribution; no code imported.
- [OnyX / Maintenance](https://www.titanium-software.fr/en/applications.html), [vendor license](https://www.titanium-software.fr/en/license.html): freeware distributed under vendor terms; no verified open-source grant, no code imported.
- [AppCleaner](https://freemacsoft.net/appcleaner/): freeware binary and associated-file concept; no verified source license, no code imported.
- [GrandPerspective](https://github.com/mfcarroll/grandperspective): GPL-2.0 repository fork, visual disk analysis reference only; no code or layout copied.
- [Stats](https://github.com/exelban/stats): MIT, system monitoring reference; no code imported. Reuse later requires attribution and examination of exact dependency licenses.

Apple references: [FileManager](https://developer.apple.com/documentation/foundation/filemanager), [SwiftUI](https://developer.apple.com/documentation/swiftui), [CryptoKit](https://developer.apple.com/documentation/cryptokit), [IOKit](https://developer.apple.com/documentation/iokit). Filesystem C APIs supplied by macOS (lstat, openat, fstatat, renameatx_np). Do not import GPL or restricted code into Apache distribution without separate review.
