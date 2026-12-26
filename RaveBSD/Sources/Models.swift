import Foundation

enum NavSection: String, CaseIterable, Identifiable {
    case discover
    case shelf
    case stats
    case settings
    case admin
    case engine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .discover: return "Discover"
        case .shelf: return "Your Shelf"
        case .stats: return "Reading Stats"
        case .settings: return "Preferences"
        case .admin: return "Libraries & Admin"
        case .engine: return "Engine & Updates"
        }
    }

    var subtitle: String {
        switch self {
        case .discover: return "Search 13+ eBook and audiobook libraries at once"
        case .shelf: return "Active downloads, auto-renamed books, and device saves"
        case .stats: return "Reading counts and library disk usage on your Mac"
        case .settings: return "Theme, animations, and this device's preferences"
        case .admin: return "Library logins, mirror health, folders, qBittorrent, and VPN"
        case .engine: return "Built-in Node engine health, manual release checks, and recovery"
        }
    }

    var systemImage: String {
        switch self {
        case .discover: return "magnifyingglass"
        case .shelf: return "books.vertical"
        case .stats: return "chart.bar.xaxis"
        case .settings: return "slider.horizontal.3"
        case .admin: return "building.columns"
        case .engine: return "arrow.triangle.2.circlepath"
        }
    }

    var webPath: String? {
        switch self {
        case .discover: return "/"
        case .shelf: return "/shelf"
        case .stats: return "/shelf/stats"
        case .settings: return "/settings"
        case .admin: return "/admin"
        case .engine: return nil
        }
    }

    var shortcutCharacter: Character {
        switch self {
        case .discover: return "1"
        case .shelf: return "2"
        case .stats: return "3"
        case .settings: return "4"
        case .admin: return "5"
        case .engine: return "6"
        }
    }

    static func from(webPath: String) -> NavSection {
        let path = webPath.prefix { $0 != "?" && $0 != "#" }
        func route(_ name: String) -> Bool { path == name || path.hasPrefix(name + "/") }
        if route("/shelf/stats") { return .stats }
        if route("/shelf") { return .shelf }
        if route("/admin") { return .admin }
        if route("/settings") { return .settings }
        return .discover
    }
}

enum EngineHealth: Equatable {
    case idle
    case starting
    case running(port: Int)
    case recovering(String)
    case failed(String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .idle: return "Stopped"
        case .starting: return "Starting…"
        case .running(let port): return "Ready · :\(port)"
        case .recovering: return "Recovering…"
        case .failed: return "Needs Repair"
        }
    }
}

enum EngineOrigin: String, Equatable {
    case bundled = "Built-In Verified"
    case upstreamOverlay = "Updated Upstream"
}

struct UpstreamState: Equatable {
    var localCommit: String = ""
    var remoteCommit: String = ""
    var remoteDate: String = ""
    var remoteMessage: String = ""
    var checking: Bool = false
    var syncing: Bool = false
    var updateAvailable: Bool = false
    var statusMessage: String = "Built-in engine verified and ready."
}

struct OverlayMetadata: Codable {
    var commit: String
    var updatedAt: String
    var engineVersion: String
}
