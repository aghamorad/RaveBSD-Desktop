import Foundation

@MainActor
final class UpstreamSync: ObservableObject {
    @Published var state = UpstreamState()

    func refreshStatus(activeCommit: String) async {
        state.localCommit = activeCommit
        guard !state.checking else { return }
        state.remoteCommit = ""
        state.remoteMessage = ""
        state.remoteDate = ""
        state.updateAvailable = false
        state.checking = true
        defer { state.checking = false }

        guard let url = URL(string: "https://api.github.com/repos/\(AppPaths.upstreamRepoSlug)/commits/HEAD") else {
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("RaveBSD-Desktop/\(UpdateChecker.currentVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sha = obj["sha"] as? String, sha.count == 40,
                  sha.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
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
            if sha == activeCommit {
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

    // Advisory only. Updated code ships in a reviewed desktop release.
}
