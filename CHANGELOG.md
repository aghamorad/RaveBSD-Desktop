# Changelog

## 2.2.0 (2026-12-21)

- First public desktop release: native universal macOS app and portable Windows x64 launcher.
- Bundle Node.js 24.24.0 with pinned official archive checksums and runtime notices.
- The Mac update check points to the public project. Updates are installed manually rather than executing replacement code from inside the app.
- Windows starts the bundled engine on a free loopback port, opens the default browser and keeps user data in LocalAppData.
- The public distribution retains the upstream engine from IdleEndeavor/RaveBSD at 1ce8cc3, current at release preparation.
