import Darwin
import Foundation

@main
struct RaveBSDTestRunner {
    static var passed = 0
    static var failed = 0

    static func expect(_ condition: Bool, _ label: String) {
        if condition {
            passed += 1
            print("  PASS: \(label)")
        } else {
            failed += 1
            print("  FAIL: \(label)")
        }
    }

    @MainActor static func main() async {
        print("Running RaveBSD Swift regression & safety suite...")

        do { try await testEngineLifecycle() } catch { expect(false, "isolated engine lifecycle: \(error)") }
        testReleaseContract()
        testSemverComparison()
        testPortFallbackWhenBusy()
        testRouteInference()

        print("Summary: \(passed) passed, \(failed) failed.")
        if failed > 0 { exit(1) }
    }

    static func testSemverComparison() {
        expect(UpdateChecker.isNewer("2.1.0", than: "2.0.0"), "2.1.0 > 2.0.0")
        expect(UpdateChecker.isNewer("2.10.0", than: "2.9.0"), "numeric 2.10.0 > 2.9.0")
        expect(UpdateChecker.isNewer("v2.2.0", than: "2.1.9"), "strips v prefix")
        expect(!UpdateChecker.isNewer("2.1.0", than: "2.1.0"), "equal versions are not newer")
        expect(!UpdateChecker.isNewer("2.0.9", than: "2.1.0"), "older patch is not newer")
    }

    static func testPortFallbackWhenBusy() {
        // Bind a real socket on an ephemeral loopback port, then prove pickAvailablePort skips it.
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        expect(fd >= 0, "opened test TCP socket")
        defer { if fd >= 0 { Darwin.close(fd) } }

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
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        let occupiedPort = Int(UInt16(bigEndian: addr.sin_port))
        _ = Darwin.listen(fd, 1)
        expect(bound == 0 && occupiedPort > 0, "bound occupied test loopback port \(occupiedPort)")

        let chosen = RaveEngineManager.pickAvailablePort(preferred: occupiedPort)
        expect(chosen != occupiedPort && chosen > 0, "pickAvailablePort avoids busy port \(occupiedPort) -> \(chosen)")
    }

    static func testReleaseContract() {
        let version = "2.3.0", tag = "v2.3.0", base = UpdateChecker.repoURL.absoluteString
        let name = "RaveBSD-2.3.0-universal.zip"
        let asset: [String: Any] = ["name": name, "state": "uploaded", "size": 20,
            "browser_download_url": "\(base)/releases/download/\(tag)/\(name)", "digest": "sha256:" + String(repeating: "a", count: 64)]
        let valid: [String: Any] = ["tag_name": tag,"html_url": "\(base)/releases/tag/\(tag)", "draft": false, "prerelease": false, "assets": [asset]]
        func eval(_ patch: [String: Any]) -> AppUpdateInfo {
            let r = valid.merging(patch) { _, rhs in rhs }
            return UpdateChecker.evaluate(try! JSONSerialization.data(withJSONObject: r), current: "2.2.1")
        }
        let good = eval([:])
        expect(good.updateAvailable && good.latestVersion == version && good.releaseURL.absoluteString == valid["html_url"] as? String, "exact stable release page, version, universal ZIP and digest")
        for (name,patch): (String,[String:Any]) in [("draft",["draft":true]), ("preview",["prerelease":true]), ("wrong repo",["html_url":"https://example.invalid/release"]),
             ("no assets",["assets":[]]), ("ambiguous assets",["assets":[asset,asset]])] {
            expect(!eval(patch).updateAvailable, "manual update rejects \(name)")
        }
        for (key,value): (String,Any) in [("name","RaveBSD-2.3.0-windows-x64.zip"),("state","new"),("size",0),("digest","sha256:abc"),("browser_download_url","https://example.invalid/wrong.zip")] {
            let wrong = asset.merging([key:value]) { _,rhs in rhs }
            expect(!eval(["assets":[wrong]]).updateAvailable, "manual update rejects wrong \(key)")
        }
        for tag in ["3.0.0-rc.2","3.not.a.version","3.0.0.7","vv3.0.0","03.0.0"] {
            expect(!UpdateChecker.isNewer(tag, than: "2.2.1"), "reject non-stable tag \(tag)")
        }
    }

    @MainActor static func testEngineLifecycle() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RaveBSD-fixture-" + UUID().uuidString)
        let src = root.appendingPathComponent("engine/src")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        guard let nodePath = ProcessInfo.processInfo.environment["RAVE_TEST_NODE"], fm.isExecutableFile(atPath: nodePath) else {
            expect(false, "supply the isolated engine fixture Node runtime via test_swift.sh"); return
        }
        let engine = RaveEngineManager(fixture: .init(root: root, node: URL(fileURLWithPath: nodePath), timeout: 1.8))
        defer { engine.stop() }
        let script = #"""
        const fs = require('node:fs'); const http = require('node:http');
        const mode = fs.readFileSync('../mode','utf8');
        if (mode === 'stubborn') process.on('SIGTERM', () => {});
        fs.writeFileSync('../pid', String(process.pid));
        let server = http.createServer((req,res)=>{
          if (mode === 'redirect' && req.url === '/health') { res.writeHead(302,{Location:'/other'}); return res.end(''); }
          res.writeHead(200, {'X-RaveBSD-Launch-ID': mode === 'wrong' ? 'old-process' : process.env.RAVE_DESKTOP_LAUNCH_ID});
          res.end('ok');
        });
        server.listen(Number(process.env.PORT), '127.0.0.1', () => {
          if (mode === 'exit') setTimeout(()=>process.exit(19),1250);
        });
        """#
        try script.write(to: src.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
        func mode(_ value: String) throws { try value.write(to: root.appendingPathComponent("mode"), atomically:true, encoding:.utf8) }
        try mode("exit")
        await engine.start()
        expect(engine.health.isRunning, "real child listener confirms its own launch")
        for _ in 0..<45 {
            if case .failed = engine.health { break }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        if case .failed = engine.health { expect(true, "unexpected child exit invalidates ready state") } else { expect(false, "unexpected child exit invalidates ready state") }
        for value in ["wrong","redirect"] {
            try mode(value); await engine.restart()
            if case .failed = engine.health { expect(true, "reject \(value) loopback response") } else { expect(false, "reject \(value) loopback response") }
        }
        try mode("wrong")
        let older = Task { await engine.restart() }
        try await Task.sleep(nanoseconds: 300_000_000)
        try mode("fresh")
        await engine.restart()
        await older.value
        expect(engine.health.isRunning, "late completion from replaced child cannot overwrite current readiness")
        try mode("stubborn")
        await engine.restart()
        expect(engine.health.isRunning, "stubborn test child ready")
        let oldPID = Int32(try String(contentsOf: root.appendingPathComponent("pid"), encoding: .utf8))!
        try mode("fresh")
        let start = ProcessInfo.processInfo.systemUptime
        let replacing = Task { @MainActor in await engine.restart() }
        try await Task.sleep(nanoseconds: 80_000_000)
        let heartbeat = ProcessInfo.processInfo.systemUptime - start
        print("stubborn restart main-actor heartbeat ms: \(heartbeat * 1000)")
        expect(heartbeat < 0.6, "UI processes a heartbeat during stubborn child retirement")
        await replacing.value
        expect(kill(oldPID, 0) != 0 && errno == ESRCH && engine.health.isRunning,
               "replace only after stubborn old child exits; new launch receipt is current")
        engine.stop()
        try await Task.sleep(nanoseconds: 250_000_000)
        expect(engine.health == .idle, "intentional stop leaves idle state")
        try mode("stubborn")
        await engine.start()
        let quitPID = Int32(try String(contentsOf: root.appendingPathComponent("pid"), encoding: .utf8))!
        let quiesce = Task { @MainActor in await engine.prepareForQuit() }
        try await Task.sleep(nanoseconds: 80_000_000)
        await engine.restart()
        await quiesce.value
        expect(engine.health == .idle && kill(quitPID, 0) != 0 && errno == ESRCH,
               "quit drains exact child and rejects a late restart while waiting")
        let oldCache = root.appendingPathComponent("chromium-123")
        try fm.createDirectory(at: oldCache, withIntermediateDirectories: true)
        let manifest = root.appendingPathComponent("browsers.json")
        try #"{"browsers":[{"name":"chromium","revision":"123"}]}"#.write(to: manifest, atomically: true, encoding: .utf8)
        expect(!AppPaths.hasChromiumBinary(in: root, manifest: manifest), "empty browser revision folder is not an installed browser")
        #if arch(arm64)
        let platform = "chrome-mac-arm64"
        #else
        let platform = "chrome-mac-x64"
        #endif
        let exe = oldCache.appendingPathComponent("\(platform)/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        try fm.createDirectory(at: exe.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture-not-executed".utf8).write(to: exe)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        expect(AppPaths.hasChromiumBinary(in: root, manifest: manifest), "exact declared Chromium revision has a launchable file")
        try #"{"browsers":[{"name":"chromium","revision":"124"}]}"#.write(to: manifest, atomically: true, encoding: .utf8)
        expect(!AppPaths.hasChromiumBinary(in: root, manifest: manifest), "old executable browser revision does not satisfy a newer manifest")
    }

    static func testRouteInference() {
        expect(NavSection.from(webPath: "/") == .discover, "root maps to discover")
        expect(NavSection.from(webPath: "/results?q=dune") == .discover, "results maps to discover")
        expect(NavSection.from(webPath: "/shelf") == .shelf, "shelf maps to shelf")
        expect(NavSection.from(webPath: "/shelf/stats") == .stats, "stats maps to stats")
        expect(NavSection.from(webPath: "/settings") == .settings, "settings maps to settings")
        expect(NavSection.from(webPath: "/settings-export") == .discover, "unrelated path is not a settings route")
        expect(NavSection.from(webPath: "/shelf/stats-archive") == .shelf, "separate shelf route does not highlight stats")
        expect(NavSection.from(webPath: "/admin") == .admin, "admin maps to admin")
    }
}
