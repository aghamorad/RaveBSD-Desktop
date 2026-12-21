import Foundation

enum UpstreamSyncError: LocalizedError {
    case missingNode
    case missingBundledEngine
    case downloadFailed
    case validationFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingNode: return "Node.js runtime is unavailable."
        case .missingBundledEngine: return "Bundled engine template is unavailable."
        case .downloadFailed: return "Could not download the latest book sources from GitHub."
        case .validationFailed(let detail): return "The upstream engine update did not pass safety checks (\(detail)). Your working engine is untouched."
        }
    }
}

@MainActor
final class UpstreamSync: ObservableObject {
    @Published var state = UpstreamState()

    func refreshStatus(activeCommit: String) async {
        state.localCommit = activeCommit
        state.checking = true
        defer { state.checking = false }

        guard let url = URL(string: "https://api.github.com/repos/\(AppPaths.upstreamRepoSlug)/commits/HEAD") else {
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("RaveBSD-Mac/2.1", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sha = obj["sha"] as? String else {
                state.statusMessage = "Could not reach upstream GitHub right now."
                return
            }
            let commitObj = obj["commit"] as? [String: Any]
            let msg = (commitObj?["message"] as? String ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let authorObj = commitObj?["author"] as? [String: Any]
            let date = (authorObj?["date"] as? String ?? "")

            state.remoteCommit = sha
            state.remoteMessage = msg
            state.remoteDate = date
            let shortRemote = String(sha.prefix(7))
            let shortLocal = String(activeCommit.prefix(7))
            if !activeCommit.isEmpty && (sha.hasPrefix(activeCommit) || activeCommit.hasPrefix(shortRemote)) {
                state.updateAvailable = false
                state.statusMessage = "Book sources are up to date (\(shortLocal))."
            } else {
                state.updateAvailable = true
                state.statusMessage = "New book-source commit available on GitHub (\(shortRemote))."
            }
        } catch {
            state.statusMessage = "Could not check upstream book sources offline."
        }
    }

    /// Downloads IdleEndeavor/RaveBSD main tarball, applies resilient safety patches,
    /// copies bundled node_modules, runs syntax + unit tests + live /health smoke check,
    /// and atomically activates the verified overlay without touching the bundled fallback.
    func syncAndVerify(using engineManager: RaveEngineManager) async -> Bool {
        guard let nodeURL = AppPaths.resolveNodeExecutable() else {
            state.statusMessage = UpstreamSyncError.missingNode.localizedDescription
            return false
        }
        guard let bundledDir = AppPaths.bundledEngineDir else {
            state.statusMessage = UpstreamSyncError.missingBundledEngine.localizedDescription
            return false
        }

        state.syncing = true
        state.statusMessage = "Downloading latest RaveBSD book sources from GitHub…"
        defer { state.syncing = false }

        let fm = FileManager.default
        let stageRoot = fm.temporaryDirectory.appendingPathComponent("RaveBSD-Upstream-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.trashItem(at: stageRoot, resultingItemURL: nil) }

        do {
            try fm.createDirectory(at: stageRoot, withIntermediateDirectories: true)
            let tgzURL = stageRoot.appendingPathComponent("upstream.tar.gz")
            let extractDir = stageRoot.appendingPathComponent("src", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

            let tarballURL = URL(string: "https://codeload.github.com/\(AppPaths.upstreamRepoSlug)/tar.gz/refs/heads/main")!
            let (tmp, resp) = try await URLSession.shared.download(for: URLRequest(url: tarballURL, timeoutInterval: 60))
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw UpstreamSyncError.downloadFailed
            }
            try fm.moveItem(at: tmp, to: tgzURL)

            let untar = try await ProcessRunner.run("/usr/bin/tar", ["-xzf", tgzURL.path, "--strip-components=1", "-C", extractDir.path], timeout: 30)
            guard untar.exitCode == 0,
                  fm.fileExists(atPath: extractDir.appendingPathComponent("src/server.js").path) else {
                throw UpstreamSyncError.downloadFailed
            }

            state.statusMessage = "Applying local safety & loopback guards…"
            try Self.applyResilientSafetyPatches(in: extractDir)

            let bundledModules = bundledDir.appendingPathComponent("node_modules", isDirectory: true)
            let stagedModules = extractDir.appendingPathComponent("node_modules", isDirectory: true)
            if fm.fileExists(atPath: bundledModules.path) && !fm.fileExists(atPath: stagedModules.path) {
                try fm.copyItem(at: bundledModules, to: stagedModules)
            }

            state.statusMessage = "Running automated engine tests…"
            let pkgTests = [
                "test/syntax.test.mjs", "test/sources.test.mjs", "test/rename.test.mjs",
                "test/slum.test.mjs", "test/netguard.test.mjs", "test/zip.test.mjs",
                "test/persist.test.mjs", "test/torrents.test.mjs", "test/access.test.mjs"
            ]
            for testFile in pkgTests where fm.fileExists(atPath: extractDir.appendingPathComponent(testFile).path) {
                let res = try await ProcessRunner.run(nodeURL.path, [testFile], currentDirectory: extractDir, timeout: 25)
                if res.exitCode != 0 {
                    throw UpstreamSyncError.validationFailed("\(testFile) exited \(res.exitCode)")
                }
            }

            state.statusMessage = "Smoke-testing live /health endpoint…"
            let smokeOK = await Self.smokeTestEngine(nodeURL: nodeURL, engineDir: extractDir)
            guard smokeOK else {
                throw UpstreamSyncError.validationFailed("live /health check failed")
            }

            let commitSHA = state.remoteCommit.isEmpty ? "upstream-main" : state.remoteCommit
            try fm.createDirectory(at: AppPaths.appSupportRoot, withIntermediateDirectories: true)
            let stamp = extractDir.appendingPathComponent(".ravebsd-verified")
            try "\(commitSHA)\n".write(to: stamp, atomically: true, encoding: .utf8)

            let target = AppPaths.overlayEngineDir
            if fm.fileExists(atPath: target.path) {
                try fm.trashItem(at: target, resultingItemURL: nil)
            }
            try fm.moveItem(at: extractDir, to: target)

            let pkgVer = Self.readPackageVersion(at: target) ?? "2.0.0"
            let meta = OverlayMetadata(commit: commitSHA, updatedAt: ISO8601DateFormatter().string(from: Date()), engineVersion: pkgVer)
            if let metaData = try? JSONEncoder().encode(meta) {
                try metaData.write(to: AppPaths.overlayMetadataURL, options: .atomic)
            }

            state.localCommit = commitSHA
            state.updateAvailable = false
            state.statusMessage = "Updated book sources to \(String(commitSHA.prefix(7))) and verified."
            await engineManager.restart()
            return true
        } catch {
            state.statusMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Resilient Safety Patcher (Idempotent)

    nonisolated static func applyResilientSafetyPatches(in root: URL) throws {
        // 1. Bind loopback 127.0.0.1 in src/server.js (idempotent)
        let serverFile = root.appendingPathComponent("src/server.js")
        var server = try String(contentsOf: serverFile, encoding: .utf8)
        if !server.contains("'127.0.0.1'") && !server.contains("\"127.0.0.1\"") {
            if server.contains("server.listen(PORT, () => {") {
                server = server.replacingOccurrences(of: "server.listen(PORT, () => {", with: "server.listen(PORT, '127.0.0.1', () => {")
                try server.write(to: serverFile, atomically: true, encoding: .utf8)
            } else {
                throw UpstreamSyncError.validationFailed("server.listen loopback anchor missing")
            }
        }

        // 2. Refuse unsandboxed Chromium fallback in src/browser.js (idempotent)
        let browserFile = root.appendingPathComponent("src/browser.js")
        if FileManager.default.fileExists(atPath: browserFile.path) {
            var browser = try String(contentsOf: browserFile, encoding: .utf8)
            if browser.contains("if (!ctx) ctx = await launchBoth(pw, args, false);") {
                browser = browser.replacingOccurrences(
                    of: "if (!ctx) ctx = await launchBoth(pw, args, false);",
                    with: "if (!ctx) throw new Error('Background browser sandbox unavailable; refusing unsandboxed launch.');"
                )
            }
            if browser.contains("so it runs without it. In Docker") {
                browser = browser.replacingOccurrences(
                    of: "The background browser cannot use its sandbox here, so it runs without it. In Docker, run the container with security_opt seccomp=seccomp-chromium.json (as compose.yaml does).",
                    with: "The background browser cannot use its sandbox here; browser features are disabled."
                )
            }
            try browser.write(to: browserFile, atomically: true, encoding: .utf8)
        }

        // 3. Direct magnet handoff + clear button labels in public/js/search.js (best-effort)
        let searchFile = root.appendingPathComponent("public/js/search.js")
        if FileManager.default.fileExists(atPath: searchFile.path) {
            var search = try String(contentsOf: searchFile, encoding: .utf8)
            search = search.replacingOccurrences(
                of: "if (r && r.magnet) copy(r.magnet, 'Magnet link copied'); else toast('No magnet link for this one yet');",
                with: "if (r && r.magnet) window.location.href = r.magnet; else toast('No magnet link for this one yet');"
            )
            search = search.replacingOccurrences(of: ">Magnet link</button>", with: ">Open in torrent app</button>")
            try search.write(to: searchFile, atomically: true, encoding: .utf8)
        }
    }

    private static func smokeTestEngine(nodeURL: URL, engineDir: URL) async -> Bool {
        let tempPort = RaveEngineManager.findEphemeralLoopbackPort() ?? 19876
        let smokeData = FileManager.default.temporaryDirectory
            .appendingPathComponent("RaveBSD-Smoke-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: smokeData, withIntermediateDirectories: true)
        defer { try? FileManager.default.trashItem(at: smokeData, resultingItemURL: nil) }

        let proc = Process()
        proc.executableURL = nodeURL
        proc.arguments = ["src/server.js"]
        proc.currentDirectoryURL = engineDir
        var env = ProcessInfo.processInfo.environment
        env["PORT"] = "\(tempPort)"
        env["DATA_DIR"] = smokeData.path
        env["BOOKS_DIR"] = smokeData.appendingPathComponent("books").path
        env["AUDIOBOOKS_DIR"] = smokeData.appendingPathComponent("audiobooks").path
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return false
        }
        defer {
            if proc.isRunning { proc.terminate() }
        }

        guard let url = URL(string: "http://127.0.0.1:\(tempPort)/health") else { return false }
        for _ in 0..<25 {
            if !proc.isRunning { return false }
            var req = URLRequest(url: url)
            req.timeoutInterval = 0.8
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                return true
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return false
    }

    private static func readPackageVersion(at dir: URL) -> String? {
        let pkg = dir.appendingPathComponent("package.json")
        guard let data = try? Data(contentsOf: pkg),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["version"] as? String
    }
}
