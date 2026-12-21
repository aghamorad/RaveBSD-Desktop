# RaveBSD Desktop

A desktop distribution of [IdleEndeavor/RaveBSD](https://github.com/IdleEndeavor/RaveBSD), based on [RaveBookSearch](https://ravebooksearch.com/). It searches eBook and audiobook catalogs and keeps a local reading shelf. Desktop packaging and the native Mac shell by Morad Moazami. Use it only for material you have the right to access.

## Download and start

Get the ZIP for your platform from [GitHub Releases](https://github.com/aghamorad/RaveBSD-Desktop/releases/latest). Both packages include Node.js and run the book engine on your machine, bound to localhost.

| Platform | How to open | Settings and shelf |
| --- | --- | --- |
| macOS 13+, Apple silicon or Intel | Unzip the universal package, move `RaveBSD.app` to Applications and open it. | `~/Library/Application Support/RaveBSD/runtime-data` |
| Windows, 64-bit Intel/AMD | Extract the whole ZIP and double-click `Start RaveBSD.cmd`. It opens the reading room in your default browser. Keep its console open; press Ctrl+C to stop. | `%LOCALAPPDATA%\RaveBSD\runtime-data` |

macOS has a native SwiftUI shell with the embedded reading room. Windows is a portable browser-based build, not a native Windows UI or installer. No separate Node.js installation is needed. Some sources need the optional Chromium download on first launch. Availability of third-party catalogs varies. Keep this service bound to localhost.

The Mac ZIP is ad hoc signed, not notarized, so Gatekeeper can stop it. The Windows launcher is unsigned. Verify the official release and its checksums; don't disable system protections for this app.

**Updating:** Quit RaveBSD and replace the Mac app or extract the Windows ZIP into a new folder. Leave the data folder in place. The Mac app links to the public release rather than downloading and executing an update itself. If you used the older private Mac build, update manually once; this release uses the same Mac app identifier and Application Support location.

## Library updates

RaveBSD checks [SLUM](https://open-slum.org/) at startup and every 30 minutes while running. The monitor reports availability for Anna's Archive, Library Genesis, and Z-Library. It can reorder only trusted mirrors already in the app. A service outage does not add new domains or stop the engine: RaveBSD uses recent status for up to two hours and then falls back to the built-in order. Use **Settings → Libraries → Check now** to refresh manually.

New catalog endpoints, search adapter fixes and bundled dependency versions ship in app releases, not as unreviewed background updates. There is no guarantee that all third-party catalogs will be reachable from every network.

## Build and verify

Install the Node version in `runtime-node.txt`. On macOS, Xcode is required to compile the app.

- Both platforms: `npm ci --ignore-scripts` and `npm test`.
- macOS: `python3 script/check_harness.py`, `bash script/typecheck.sh`, `bash script/test_swift.sh`, then `bash script/package_release.sh`.
- Windows x64: from PowerShell, run `./script/package-windows.ps1`, then `./script/smoke-windows.ps1`. The GitHub Actions workflow runs those on Windows.

Source: [Unlicense](LICENSE). Bundled Node.js and Playwright ship with their own license notices.
