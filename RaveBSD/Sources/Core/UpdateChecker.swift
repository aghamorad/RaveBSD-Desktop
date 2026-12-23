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
    static let releasesURL = URL(string: "https://github.com/aghamorad/RaveBSD-Desktop/releases/latest")!

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.2.1"
    }

    static func check() async -> AppUpdateInfo {
        let current = currentVersion
        guard let apiURL = URL(string: "https://api.github.com/repos/aghamorad/RaveBSD-Desktop/releases/latest") else {
            return AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                                 releaseURL: releasesURL, summary: "Running RaveBSD v\(current).")
        }

        var req = URLRequest(url: apiURL, timeoutInterval: 10)
        req.setValue("RaveBSD/\(current)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                if let fb = await checkViaRedirect(current: current) { return fb }
                return AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                                     releaseURL: releasesURL, summary: "Could not check GitHub right now (v\(current)).")
            }

            let rawTag = (obj["tag_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
            let html = (obj["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesURL
            let name = (obj["name"] as? String) ?? "RaveBSD v\(latest) is ready."

            if !latest.isEmpty && isNewer(latest, than: current) {
                return AppUpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                                     releaseURL: html, summary: name)
            }
            return AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                                 releaseURL: html, summary: "You are running the latest version (v\(current)).")
        } catch {
            if let fb = await checkViaRedirect(current: current) { return fb }
            return AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                                 releaseURL: releasesURL, summary: "Could not reach GitHub right now (v\(current)).")
        }
    }

    /// Zero-API-quota fallback when `api.github.com` returns HTTP 403/429.
    private static func checkViaRedirect(current: String) async -> AppUpdateInfo? {
        var headReq = URLRequest(url: releasesURL, timeoutInterval: 10)
        headReq.httpMethod = "HEAD"
        headReq.setValue("RaveBSD/\(current)", forHTTPHeaderField: "User-Agent")
        guard let (_, resp) = try? await URLSession.shared.data(for: headReq),
              let http = resp as? HTTPURLResponse, (200...399).contains(http.statusCode),
              let finalURL = http.url else { return nil }
        let comps = finalURL.pathComponents
        guard let idx = comps.firstIndex(of: "tag"), idx + 1 < comps.count else { return nil }
        let rawTag = comps[idx + 1]
        let latest = rawTag.hasPrefix("v") || rawTag.hasPrefix("V") ? String(rawTag.dropFirst()) : rawTag
        guard !latest.isEmpty else { return nil }
        if isNewer(latest, than: current) {
            return AppUpdateInfo(updateAvailable: true, currentVersion: current, latestVersion: latest,
                                 releaseURL: finalURL, summary: "RaveBSD v\(latest) is ready.")
        }
        return AppUpdateInfo(updateAvailable: false, currentVersion: current, latestVersion: current,
                             releaseURL: finalURL, summary: "You are running the latest version (v\(current)).")
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parseSemver(candidate)
        let b = parseSemver(current)
        for i in 0..<3 {
            if a[i] > b[i] { return true }
            if a[i] < b[i] { return false }
        }
        return false
    }

    private static func parseSemver(_ raw: String) -> [Int] {
        let stripped = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        let parts = stripped.split(separator: ".").compactMap { Int($0) }
        return [
            parts.indices.contains(0) ? parts[0] : 0,
            parts.indices.contains(1) ? parts[1] : 0,
            parts.indices.contains(2) ? parts[2] : 0,
        ]
    }
}
