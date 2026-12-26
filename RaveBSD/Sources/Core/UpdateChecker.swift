import Foundation

struct AppUpdateInfo: Sendable {
    let updateAvailable: Bool
    let currentVersion: String
    let latestVersion: String
    let releaseURL: URL
    let summary: String
}

enum UpdateChecker {
    static let repoURL = URL(string: "https://github.com/aghamorad/RaveBSD-Desktop")!
    static let releasesURL = repoURL.appendingPathComponent("releases/latest")
    private static let api = URL(string: "https://api.github.com/repos/aghamorad/RaveBSD-Desktop/releases/latest")!

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.2.2"
    }

    private struct Release: Decodable {
        let tag_name: String, html_url: String, draft: Bool, prerelease: Bool, assets: [Asset]
    }
    private struct Asset: Decodable {
        let name: String, state: String, browser_download_url: String
        let size: Int
        let digest: String?
    }

    static func check() async -> AppUpdateInfo {
        let current = currentVersion
        var req = URLRequest(url: api, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("RaveBSD/\(current)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        if let (bytes, response) = try? await session.data(for: req),
           let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == api {
            return evaluate(bytes, current: current)
        }
        // A redirect or a release tag alone does not establish a shippable Mac asset.
        return unavailable(current)
    }

    static func evaluate(_ data: Data, current: String) -> AppUpdateInfo {
        guard let r = try? JSONDecoder().decode(Release.self, from: data),
              !r.draft, !r.prerelease, r.tag_name.hasPrefix("v"),
              versionParts(current) != nil else { return unavailable(current) }
        let version = String(r.tag_name.dropFirst())
        guard versionParts(version) != nil else { return unavailable(current) }
        let page = repoURL.appendingPathComponent("releases/tag/\(r.tag_name)")
        guard page.absoluteString == r.html_url else { return unavailable(current) }
        guard isNewer(version, than: current) else {
            return AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: version,
                                 releaseURL: page, summary: "No newer stable release (installed v\(current)).")
        }
        // This is a manual download. Never install an archive or imply that local bytes were hashed.
        let name = "RaveBSD-\(version)-universal.zip"
        let exactURL = repoURL.appendingPathComponent("releases/download/\(r.tag_name)/\(name)")
        let assets = r.assets.filter { $0.name == name }
        guard assets.count == 1, let a = assets.first, a.state == "uploaded", a.size > 0,
              a.browser_download_url == exactURL.absoluteString,
              let hash = a.digest, hash.count == 71, hash.hasPrefix("sha256:"),
              hash.dropFirst(7).utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return unavailable(current)
        }
        return AppUpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: version,
                             releaseURL: page, summary: "Universal macOS ZIP listed for v\(version).")
    }

    private static func unavailable(_ current: String) -> AppUpdateInfo {
        AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                      releaseURL: releasesURL, summary: "Could not verify a stable Mac release. Your installed app was not changed.")
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let raw = candidate.hasPrefix("v") ? String(candidate.dropFirst()) : candidate
        guard let a = versionParts(raw), let b = versionParts(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    private static func versionParts(_ s: String) -> [Int]? {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var result: [Int] = []
        for p in parts {
            guard !p.isEmpty, (p.count == 1 || p.first != "0"), p.utf8.allSatisfy({ (48...57).contains($0) }),
                  let n = Int(p) else { return nil }
            result.append(n)
        }
        return result
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
