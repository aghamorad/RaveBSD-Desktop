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
    private var retirement: Task<Void, Never>?
    private var shuttingDown = false
    private var generation = UUID()
    private let fixture: Fixture?
    // Explicit isolated paths for offline lifecycle tests; no preferences or environment override.
    struct Fixture {
        let root: URL
        let node: URL
        let timeout: Double
        var engine: URL { root.appendingPathComponent("engine") }
    }
    init(fixture: Fixture? = nil) { self.fixture = fixture }

    var baseURL: URL? {
        guard case .running(let p) = health else { return nil }
        return URL(string: "http://127.0.0.1:\(p)")
    }

    func start() async {
        await bootEngine()
    }

    func restart() async { await bootEngine() }

    func restoreBundledAndRestart() async {
        recoveryNote = "Restarted the built-in engine. Existing library and older engine files were left untouched."
        await bootEngine()
    }

    func stop() {
        generation = UUID()
        retireCurrentProcess()
        health = .idle
    }

    func prepareForQuit() async {
        shuttingDown = true
        stop()
        await retirement?.value
    }

    private func bootEngine() async {
        guard !shuttingDown else { return }
        let id = UUID()
        generation = id
        retireCurrentProcess()
        if let retirement { await retirement.value }
        guard generation == id, !shuttingDown else { return }
        retirement = nil
        if fixture == nil { AppPaths.preparePersistentDirectories() }
        health = .starting
        guard let nodeURL = fixture?.node ?? AppPaths.resolveNodeExecutable(),
              let engineDir = fixture?.engine ?? AppPaths.bundledEngineDir else {
            health = .failed("The bundled engine or Node runtime is missing. Reinstall the complete app.")
            return
        }
        activeNodePath = nodeURL.path
        if activeNodeVersion.isEmpty {
            let ver = try? await ProcessRunner.run(nodeURL.path, ["--version"], timeout: 4)
            guard generation == id else { return }
            if let ver, ver.exitCode == 0 { activeNodeVersion = ver.stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        guard !Task.isCancelled else { stop(); return }
        origin = .bundled
        activeEngineDir = engineDir
        activeEngineCommit = AppPaths.bundledEngineCommit()
        let chosenPort = Self.pickAvailablePort(preferred: fixture == nil ? 18765 : (Self.findEphemeralLoopbackPort() ?? 18765))
        port = chosenPort
        do {
            try launchProcess(nodeURL: nodeURL, engineDir: engineDir, port: chosenPort, id: id)
        } catch {
            health = .failed(error.localizedDescription)
            return
        }
        let booted = await waitForHealth(port: chosenPort, id: id, timeoutSeconds: fixture?.timeout ?? 12)
        guard generation == id else { return }
        if booted, process?.isRunning == true {
            health = .running(port: chosenPort)
            appendLog("[ready] RaveBSD listening on local port \(chosenPort).")
        } else {
            retireCurrentProcess()
            if health == .starting { health = .failed("The local engine did not confirm startup. Click Restart Engine to try again.") }
        }
    }

    private func launchProcess(nodeURL: URL, engineDir: URL, port: Int, id: UUID) throws {
        let task = Process()
        task.executableURL = nodeURL
        task.arguments = ["src/server.js"]
        task.currentDirectoryURL = engineDir

        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/sbin:/sbin:\(basePath)"
        env["RAVE_DESKTOP_LAUNCH_ID"] = id.uuidString
        env["PUBLIC_INSTANCE"] = ""
        env["ALLOWED_HOSTS"] = ""
        env["TRUST_PROXY"] = ""
        env["PORT"] = "\(port)"
        env["DATA_DIR"] = (fixture?.root.appendingPathComponent("runtime-data") ?? AppPaths.dataDir).path
        env["BOOKS_DIR"] = (fixture?.root.appendingPathComponent("books") ?? AppPaths.ebooksDir).path
        env["AUDIOBOOKS_DIR"] = (fixture?.root.appendingPathComponent("audio") ?? AppPaths.audiobooksDir).path
        env["PLAYWRIGHT_BROWSERS_PATH"] = (fixture?.root.appendingPathComponent("browser") ?? AppPaths.resolveBrowserPath()).path
        if !activeEngineCommit.isEmpty {
            env["BUILD_ID"] = activeEngineCommit
        }
        task.environment = env

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice

        let logURL = fixture?.root.appendingPathComponent("engine.log") ?? AppPaths.engineLogURL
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
                guard let self, self.generation == id else { return }
                for line in chunk.split(whereSeparator: \.isNewline) {
                    self.appendLog(String(line))
                }
            }
        }

        task.terminationHandler = { [weak self] finished in
            let code = finished.terminationStatus
            Task { @MainActor [weak self] in
                guard let self, self.generation == id, self.process === finished else { return }
                self.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self.appendLog("[exit] Engine exited with code \(code)")
                self.health = .failed("The book engine stopped (code \(code)). Click Restart Engine to start it again.")
            }
        }

        try task.run()
        self.process = task
        self.outputPipe = pipe
    }

    /// Restart and quit share ownership of the same, already-launched child.
    /// No main-thread sleep; a later generation waits for this exact retirement.
    private func retireCurrentProcess() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        outputPipe = nil
        guard let old = process else { return }
        process = nil
        guard old.isRunning else { return }
        retirement = Task {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    let escalation = DispatchWorkItem {
                        if old.isRunning { kill(old.processIdentifier, SIGKILL) }
                    }
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2, execute: escalation)
                    if old.isRunning { old.terminate() }
                    old.waitUntilExit()
                    escalation.cancel()
                    done.resume()
                }
            }
        }
    }

    private func waitForHealth(port: Int, id: UUID, timeoutSeconds: Double) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            guard !Task.isCancelled, generation == id, process?.isRunning == true else { return false }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            req.timeoutInterval = 1.0
            if let (bytes, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse, http.url == url, http.statusCode == 200,
               http.value(forHTTPHeaderField: "X-RaveBSD-Launch-ID") == id.uuidString, bytes == Data("ok".utf8),
               generation == id, process?.isRunning == true { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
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

}
