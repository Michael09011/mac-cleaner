# MacClean

A free, open-source macOS storage inspector and developer environment cleaner, written in native Swift and SwiftUI for Apple Silicon.

[Download the current alpha](https://github.com/Michael09011/mac-cleaner/releases/tag/v0.1.1-alpha) · [Source and build instructions](https://github.com/Michael09011/mac-cleaner/tree/develop) · [Safety and limitations](https://github.com/Michael09011/mac-cleaner/blob/develop/docs/SAFETY.md)

**Alpha / pre-release** — currently verified on an Apple M1 using synthetic files. Selected cache cleanup moves files to Trash after explicit review and supports non-overwriting restoration. No permanent deletion, administrator privileges, telemetry, external server, or account.

The current version targets macOS 14+ ARM64; other macOS versions and real user-cache behavior remain unverified. The app is ad-hoc signed, not notarized. Do not disable macOS security protections.

## Features
- Local cache, logs, developer and AI storage inspection
- Selected, allowlisted cache cleanup with a reversible Trash workflow
- Bounded duplicate-file and large-file analysis
- App and startup inventory, system monitoring, Korean / English / Japanese main UI

Development happens on `develop`. This main branch is reserved for stable versions; the current alpha is available under Releases and the tagged source. No stable release yet.

Apache-2.0 · see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
