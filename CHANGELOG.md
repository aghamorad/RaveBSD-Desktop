# Changelog

## 2.2.2 (private QA candidate, 2026-12-26)
- Preserve reviewed shelf files and complete audio chapters; verify archives before extraction.
- Correct stale page updates, visible error states, zero-space reporting and incomplete search status.
- Bind startup readiness and releases to the actual desktop package; no automatic executable installation.
- Target-device acceptance and release gates remain pending.

## 2.2.1 (2026-12-21)

- Read the current monitor labels for all three monitored libraries.
- Refresh approved mirror status on startup and every 30 minutes. On failure, use recent known statuses for up to two hours, then fall back to the built-in order. The monitor cannot add new destinations.
- Keep the reviewed engine active on Mac even if an earlier install left an overlay behind, without changing or removing any user data.

## 2.2.0 (2026-12-21)

- First public desktop release: native universal macOS app and portable Windows x64 launcher.
- Bundle Node.js 24.24.0 with pinned official archive checksums and runtime notices.
- The Mac update check points to the public project. Updates are installed manually rather than executing replacement code from inside the app.
- Windows starts the bundled engine on a free loopback port, opens the default browser and keeps user data in LocalAppData.
- The public distribution retains the upstream engine from IdleEndeavor/RaveBSD at 1ce8cc3, current at release preparation.
