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

    static func main() {
        print("Running RaveBSD Swift regression & safety suite...")

        testSemverComparison()
        testPortFallbackWhenBusy()
        testResilientUpstreamPatcher()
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

    static func testResilientUpstreamPatcher() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ravebsd-patch-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("src"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("public/js"), withIntermediateDirectories: true)

        let origServer = "server.listen(PORT, () => {\n  console.log('hi');\n});\n"
        let origBrowser = "if (!ctx) ctx = await launchBoth(pw, args, false);\n"
        let origSearch = "<button>Magnet link</button><button>Magnet link</button>"

        let serverURL = tmp.appendingPathComponent("src/server.js")
        let browserURL = tmp.appendingPathComponent("src/browser.js")
        let searchURL = tmp.appendingPathComponent("public/js/search.js")

        try? origServer.write(to: serverURL, atomically: true, encoding: .utf8)
        try? origBrowser.write(to: browserURL, atomically: true, encoding: .utf8)
        try? origSearch.write(to: searchURL, atomically: true, encoding: .utf8)

        do {
            try UpstreamSync.applyResilientSafetyPatches(in: tmp)
            try UpstreamSync.applyResilientSafetyPatches(in: tmp) // second run must be idempotent!
            let patchedServer = (try? String(contentsOf: serverURL, encoding: .utf8)) ?? ""
            let patchedBrowser = (try? String(contentsOf: browserURL, encoding: .utf8)) ?? ""
            let patchedSearch = (try? String(contentsOf: searchURL, encoding: .utf8)) ?? ""
            expect(patchedServer.contains("'127.0.0.1'"), "binds loopback 127.0.0.1")
            expect(patchedBrowser.contains("refusing unsandboxed launch"), "blocks unsandboxed browser fallback")
            expect(patchedSearch.contains("Open in torrent app"), "updates magnet label cleanly")
        } catch {
            expect(false, "resilient patcher threw unexpectedly: \(error)")
        }
    }

    static func testRouteInference() {
        expect(NavSection.from(webPath: "/") == .discover, "root maps to discover")
        expect(NavSection.from(webPath: "/results?q=dune") == .discover, "results maps to discover")
        expect(NavSection.from(webPath: "/shelf") == .shelf, "shelf maps to shelf")
        expect(NavSection.from(webPath: "/shelf/stats") == .stats, "stats maps to stats")
        expect(NavSection.from(webPath: "/settings") == .settings, "settings maps to settings")
        expect(NavSection.from(webPath: "/admin") == .admin, "admin maps to admin")
    }
}
