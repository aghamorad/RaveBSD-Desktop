import Darwin
import Foundation

@MainActor
final class RaveEngineManager: ObservableObject {
    @Published var health: EngineHealth = .idle
    @Published var port: Int = 18765
    @Published var origin: EngineOrigin = .bundled
    @Published var activeEngineDir: URL?
    @Published var activeNodePath: String = ""
    @Published var activeNodeVersion: String = ""
    @Published var activeEngineCommit: String = ""
    @Published var recentLogs: [String] = []
    @Published var recoveryNote: String?

    private var process: Process?
    private var outputPipe: Pipe?
    private var startupTask: Task<Void, Never>?
    private var intentionalStop = false
    private var fallbackAttempted = false

    var baseURL: URL? {
        guard case .running(let p) = health else { return nil }
        return URL(string: "http://127.0.0.1:\(p)")
    }

    func start() async {
        startupTask?.cancel()
        fallbackAttempted = false
        await bootEngine(preferOverlay: true)
    }

    func restart() async {
        startupTask?.cancel()
        terminateProcessOnly()
        fallbackAttempted = false
        await bootEngine(preferOverlay: true)
    }

    func restoreBundledAndRestart() async {
        startupTask?.cancel()
        terminateProcessOnly()
        fallbackAttempted = true
        Self.trashOverlayDirectory()
        recoveryNote = "Restored the built-in verified engine."
        await bootEngine(preferOverlay: false)
    }

    func stop() {
        intentionalStop = true
        startupTask?.cancel()
        terminateProcessOnly()
        health = .idle
    }

    // MARK: - Boot & Self-Healing

    private func bootEngine(preferOverlay: Bool) async {
        AppPaths.preparePersistentDirectories()
        intentionalStop = false
        health = .starting

        guard let nodeURL = AppPaths.resolveNodeExecutable() else {
            health = .failed("Node.js runtime was not found inside the app or system PATH.")
            appendLog("[error] No Node.js executable found.")
            return
        }
        activeNodePath = nodeURL.path
        if activeNodeVersion.isEmpty {
            if let ver = try? await ProcessRunner.run(nodeURL.path, ["--version"], timeout: 4), ver.exitCode == 0 {
                activeNodeVersion = ver.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let selection = selectEngineDirectory(preferOverlay: preferOverlay)
        guard let engineDir = selection.dir else {
            health = .failed("Built-in RaveBSD engine files are missing from the app bundle.")
            appendLog("[error] Missing engine/src/server.js in bundle.")
            return
        }

        origin = selection.origin
        activeEngineDir = engineDir
        activeEngineCommit = selection.commit

        let chosenPort = Self.pickAvailablePort(preferred: 18765)
        port = chosenPort

        do {
            try launchProcess(nodeURL: nodeURL, engineDir: engineDir, port: chosenPort)
        } catch {
            appendLog("[error] Spawn failed: \(error.localizedDescription)")
            if origin == .upstreamOverlay && !fallbackAttempted {
                await fallbackToBundled(reason: "Updated engine failed to spawn")
                return
            }
            health = .failed(error.localizedDescription)
            return
        }

        let booted = await waitForHealth(port: chosenPort, timeoutSeconds: 12)
        if booted {
            health = .running(port: chosenPort)
            appendLog("[ready] RaveBSD listening on http://127.0.0.1:\(chosenPort) (\(origin.rawValue))")
        } else if origin == .upstreamOverlay && !fallbackAttempted {
            await fallbackToBundled(reason: "Updated engine did not answer health check")
        } else if case .recovering = health {
            // Recovery already triggered
        } else {
            health = .failed("Engine did not become ready within 12 seconds.")
        }
    }

    private func fallbackToBundled(reason: String) async {
        fallbackAttempted = true
        appendLog("[recover] \(reason); switching to built-in verified engine.")
        health = .recovering("Switching to built-in verified engine…")
        recoveryNote = "\(reason). RaveBSD automatically switched back to its verified built-in engine so your library stays available."
        terminateProcessOnly()
        Self.trashOverlayDirectory()
        await bootEngine(preferOverlay: false)
    }

    private func selectEngineDirectory(preferOverlay: Bool) -> (dir: URL?, origin: EngineOrigin, commit: String) {
        let fm = FileManager.default
        if preferOverlay {
            let overlay = AppPaths.overlayEngineDir
            let serverJS = overlay.appendingPathComponent("src/server.js")
            let verifiedStamp = overlay.appendingPathComponent(".ravebsd-verified")
            if fm.fileExists(atPath: serverJS.path),
               fm.fileExists(atPath: verifiedStamp.path) {
                let meta = Self.readOverlayMetadata()
                return (overlay, .upstreamOverlay, meta?.commit ?? "")
            }
        }
        return (AppPaths.bundledEngineDir, .bundled, AppPaths.bundledEngineCommit())
    }

    private func launchProcess(nodeURL: URL, engineDir: URL, port: Int) throws {
        terminateProcessOnly()

        let task = Process()
        task.executableURL = nodeURL
        task.arguments = ["src/server.js"]
        task.currentDirectoryURL = engineDir

        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/sbin:/sbin:\(basePath)"
        env["PORT"] = "\(port)"
        env["DATA_DIR"] = AppPaths.dataDir.path
        env["BOOKS_DIR"] = AppPaths.ebooksDir.path
        env["AUDIOBOOKS_DIR"] = AppPaths.audiobooksDir.path
        env["PLAYWRIGHT_BROWSERS_PATH"] = AppPaths.resolveBrowserPath().path
        if !activeEngineCommit.isEmpty {
            env["BUILD_ID"] = activeEngineCommit
        }
        task.environment = env

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice

        let logURL = AppPaths.engineLogURL
        FileManager.default.createFile(atPath: logURL.path, contents: nil)

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            if let fh = try? FileHandle(forWritingTo: logURL) {
                fh.seekToEndOfFile()
                fh.write(data)
                try? fh.close()
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                for line in chunk.split(whereSeparator: \.isNewline) {
                    self.appendLog(String(line))
                }
            }
        }

        task.terminationHandler = { [weak self] finished in
            let code = finished.terminationStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.outputPipe?.fileHandleForReading.readabilityHandler = nil
                guard !self.intentionalStop else { return }
                self.appendLog("[exit] Engine exited with code \(code)")
                if self.origin == .upstreamOverlay && !self.fallbackAttempted {
                    await self.fallbackToBundled(reason: "Updated engine exited unexpectedly (\(code))")
                } else if self.health.isRunning {
                    self.health = .failed("The book engine stopped unexpectedly (code \(code)). Click Restart Engine to start it again.")
                }
            }
        }

        try task.run()
        self.process = task
        self.outputPipe = pipe
    }

    private func terminateProcessOnly() {
        intentionalStop = true
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        if let p = process, p.isRunning {
            p.terminate()
            let deadline = Date().addingTimeInterval(1.2)
            while p.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if p.isRunning {
                kill(p.processIdentifier, SIGKILL)
            }
        }
        process = nil
    }

    private func waitForHealth(port: Int, timeoutSeconds: Double) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if Task.isCancelled { return false }
            if let p = process, !p.isRunning { return false }
            var req = URLRequest(url: url)
            req.timeoutInterval = 1.0
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                return true
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
        }
        return false
    }

    private func appendLog(_ line: String) {
        recentLogs.append(line)
        if recentLogs.count > 200 {
            recentLogs.removeFirst(recentLogs.count - 200)
        }
    }

    // MARK: - Helpers & Testable Primitives

    nonisolated static func pickAvailablePort(preferred: Int = 18765) -> Int {
        if canBindLoopback(port: UInt16(clamping: preferred)) {
            return preferred
        }
        return findEphemeralLoopbackPort() ?? preferred
    }

    nonisolated static func canBindLoopback(port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var yes: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    nonisolated static func findEphemeralLoopbackPort() -> Int? {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return nil }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        guard ok == 0 else { return nil }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    static func readOverlayMetadata() -> OverlayMetadata? {
        guard let data = try? Data(contentsOf: AppPaths.overlayMetadataURL) else { return nil }
        return try? JSONDecoder().decode(OverlayMetadata.self, from: data)
    }

    static func trashOverlayDirectory() {
        let fm = FileManager.default
        if fm.fileExists(atPath: AppPaths.overlayEngineDir.path) {
            try? fm.trashItem(at: AppPaths.overlayEngineDir, resultingItemURL: nil)
        }
        if fm.fileExists(atPath: AppPaths.overlayMetadataURL.path) {
            try? fm.trashItem(at: AppPaths.overlayMetadataURL, resultingItemURL: nil)
        }
    }
}
