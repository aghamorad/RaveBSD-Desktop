import AppKit
import Foundation

enum AppPaths {
    static let upstreamRepoSlug = "IdleEndeavor/RaveBSD"

    static var appSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("RaveBSD", isDirectory: true)
    }

    static var dataDir: URL {
        appSupportRoot.appendingPathComponent("runtime-data", isDirectory: true)
    }

    static var overlayEngineDir: URL {
        appSupportRoot.appendingPathComponent("engine-overlay", isDirectory: true)
    }

    static var overlayMetadataURL: URL {
        appSupportRoot.appendingPathComponent("engine-overlay.json")
    }

    static var logsDir: URL {
        let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return lib.appendingPathComponent("Logs/RaveBSD", isDirectory: true)
    }

    static var engineLogURL: URL {
        logsDir.appendingPathComponent("engine.log")
    }

    static var downloadsRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/RaveBSD", isDirectory: true)
    }

    static var ebooksDir: URL {
        downloadsRoot.appendingPathComponent("eBooks", isDirectory: true)
    }

    static var audiobooksDir: URL {
        downloadsRoot.appendingPathComponent("Audiobooks", isDirectory: true)
    }

    static var bundledEngineDir: URL? {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("engine", isDirectory: true),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("src/server.js").path) {
            return res
        }
        guard Bundle.main.bundleURL.pathExtension.lowercased() != "app" else { return nil }
        // Development checkout fallback when running raw binary from source tree
        let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if FileManager.default.fileExists(atPath: dev.appendingPathComponent("src/server.js").path) {
            return dev
        }
        return nil
    }

    static var bundledNodeExecutable: URL? {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("runtime/node"),
           FileManager.default.isExecutableFile(atPath: res.path) {
            return res
        }
        return nil
    }

    /// Resolves Node.js in order: bundled standalone binary inside RaveBSD.app,
    /// then standard Homebrew / system / NVM locations. Never relies on agent-private caches.
    static func resolveNodeExecutable() -> URL? {
        if let bundled = bundledNodeExecutable {
            return bundled
        }
        guard Bundle.main.bundleURL.pathExtension.lowercased() != "app" else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates: [URL] = [
            URL(fileURLWithPath: "/opt/homebrew/bin/node"),
            URL(fileURLWithPath: "/usr/local/bin/node"),
            home.appendingPathComponent(".local/bin/node"),
            URL(fileURLWithPath: "/usr/bin/node"),
        ]
        for url in candidates where FileManager.default.isExecutableFile(atPath: url.path) {
            return url
        }
        // Check NVM installations if present
        let nvmVersions = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        if let dirs = try? FileManager.default.contentsOfDirectory(at: nvmVersions, includingPropertiesForKeys: nil) {
            for dir in dirs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                let bin = dir.appendingPathComponent("bin/node")
                if FileManager.default.isExecutableFile(atPath: bin.path) {
                    return bin
                }
            }
        }
        return nil
    }

    static func resolveBrowserPath() -> URL {
        appSupportRoot.appendingPathComponent("browser", isDirectory: true)
    }

    static func hasChromiumBinary(in dir: URL, manifest: URL? = nil) -> Bool {
        guard let source = manifest ?? bundledEngineDir?.appendingPathComponent("node_modules/playwright-core/browsers.json"),
              let data = try? Data(contentsOf: source),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["browsers"] as? [[String: Any]],
              let revision = list.first(where: { $0["name"] as? String == "chromium" })?["revision"] as? String,
              !revision.isEmpty, revision.utf8.allSatisfy({ (48...57).contains($0) }) else { return false }
        #if arch(arm64)
        let platform = "chrome-mac-arm64"
        #else
        let platform = "chrome-mac-x64"
        #endif
        let exe = dir.appendingPathComponent("chromium-\(revision)/\(platform)/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        return (try? exe.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && FileManager.default.isExecutableFile(atPath: exe.path)
    }

    /// Ensures persistent local folders exist.
    static func preparePersistentDirectories() {
        let fm = FileManager.default
        for dir in [appSupportRoot, dataDir, logsDir, downloadsRoot, ebooksDir, audiobooksDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dataDir.path)
    }

    static func bundleIconImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon-1024", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") {
            return NSImage(contentsOf: url)
        }
        return nil
    }

    static func bundledEngineCommit() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "RaveBSDEngineCommit") as? String) ?? ""
    }

    static func appSourceCommit() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "RaveBSDSourceCommit") as? String) ?? ""
    }
}
