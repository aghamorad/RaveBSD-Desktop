import Foundation

struct ProcessResult: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String
}

enum ProcessError: LocalizedError {
    case launchFailed(String)
    case timedOut(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .launchFailed(let msg): return "Could not run process: \(msg)"
        case .timedOut(let cmd): return "Command timed out: \(cmd)"
        case .cancelled: return "Cancelled."
        }
    }
}

private final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var killed = false

    func attach(_ p: Process) {
        lock.lock()
        let shouldKill = killed
        process = p
        lock.unlock()
        if shouldKill && p.isRunning { p.terminate() }
    }

    func terminateNow() {
        lock.lock()
        killed = true
        let p = process
        lock.unlock()
        if let p, p.isRunning {
            p.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }
    }
}

enum ProcessRunner {
    static func run(
        _ executable: String,
        _ arguments: [String],
        currentDirectory: URL? = nil,
        environment: [String: String]? = nil,
        timeout: TimeInterval = 30
    ) async throws -> ProcessResult {
        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: executable)
                    p.arguments = arguments
                    if let currentDirectory { p.currentDirectoryURL = currentDirectory }
                    var env = ProcessInfo.processInfo.environment
                    let basePath = env["PATH"] ?? "/usr/bin:/bin"
                    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/sbin:/sbin:\(basePath)"
                    if let environment {
                        for (k, v) in environment { env[k] = v }
                    }
                    p.environment = env

                    let outPipe = Pipe()
                    let errPipe = Pipe()
                    p.standardOutput = outPipe
                    p.standardError = errPipe
                    p.standardInput = FileHandle.nullDevice

                    var outData = Data()
                    var errData = Data()
                    let ioGroup = DispatchGroup()

                    ioGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                        ioGroup.leave()
                    }
                    ioGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        ioGroup.leave()
                    }

                    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                    var timedOut = false
                    timer.schedule(deadline: .now() + timeout)
                    timer.setEventHandler {
                        timedOut = true
                        box.terminateNow()
                    }
                    timer.resume()

                    do {
                        try p.run()
                        box.attach(p)
                        p.waitUntilExit()
                        timer.cancel()
                        // Bounded drain prevents pipe EOF deadlocks from child descendants.
                        if ioGroup.wait(timeout: .now() + 0.5) == .timedOut {
                            try? outPipe.fileHandleForReading.close()
                            try? errPipe.fileHandleForReading.close()
                        }
                        if Task.isCancelled {
                            cont.resume(throwing: ProcessError.cancelled)
                        } else if timedOut {
                            cont.resume(throwing: ProcessError.timedOut(executable))
                        } else {
                            let sOut = String(data: outData, encoding: .utf8) ?? ""
                            let sErr = String(data: errData, encoding: .utf8) ?? ""
                            cont.resume(returning: ProcessResult(exitCode: p.terminationStatus, stdout: sOut, stderr: sErr))
                        }
                    } catch {
                        timer.cancel()
                        cont.resume(throwing: ProcessError.launchFailed(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            box.terminateNow()
        }
    }
}
