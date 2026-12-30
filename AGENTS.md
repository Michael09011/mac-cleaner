# MacClean development
- Stable main; develop for alpha; feature branches for distinct work.
- Native Swift/SwiftUI; no network or third-party services; no sudo, privacy/security changes or paid CI.
- Never include user scans, home paths, credentials, model files, conversation histories, system logs, or actual user data in commits or artifacts.
- Keep destructive actions locked until explicitly authorized, separately tested in synthetic integration and real-device approval. No rm -rf or arbitrary paths. Reject symlinks, hard-link ambiguity, changed metadata, mount crossing, protected paths, permission failure, running related apps and unsupported restore. No auto-delete of Git/source, credentials, histories, models, Docker volumes.
- Test with CleanChecks only in generated private fixtures. Keep no-overwrite recovery and audit trail. Do not call Docker daemon remotely or launch untrusted code.
- Manual macOS CI, standard arm64 runner, cancel duplicates, no paid minutes without approval. Private alpha until reviewed. Artifacts go to user's Library, source only to GitHub.
