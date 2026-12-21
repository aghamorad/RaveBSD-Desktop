import AppKit
import SwiftUI

struct EngineUpdatesView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var copiedLogs = false

    private var engine: RaveEngineManager { state.engineManager }
    private var upstream: UpstreamSync { state.upstreamSync }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                engineHealthSection
                macAppUpdateSection
                upstreamBookSourcesSection
                storageAndBrowserSection
                diagnosticsSection
                creditsSection
            }
            .padding(24)
            .frame(maxWidth: 840, alignment: .leading)
        }
    }

    // MARK: - 1. Engine Health

    private var engineHealthSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 11, height: 11)
                    .shadow(color: statusColor.opacity(0.6), radius: 5)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Book Engine")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(engineSummaryLine)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Text(engine.origin.rawValue)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(engine.origin == .bundled ? Theme.mint : Theme.orchid)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill((engine.origin == .bundled ? Theme.mint : Theme.orchid).opacity(0.16)))
            }

            HStack(spacing: 12) {
                metricBadge(title: "PORT", value: "\(engine.port)", tint: Theme.accent)
                metricBadge(title: "NODE", value: engine.activeNodeVersion.isEmpty ? "Bundled v24" : engine.activeNodeVersion, tint: Theme.mint)
                metricBadge(title: "COMMIT", value: engine.activeEngineCommit.isEmpty ? "Verified" : String(engine.activeEngineCommit.prefix(7)), tint: Theme.gold)
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    Task { await engine.restart() }
                } label: {
                    Label("Restart Engine", systemImage: "arrow.clockwise")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.accent, prominent: true, foreground: .black))

                if engine.origin == .upstreamOverlay {
                    Button {
                        Haptics.tap()
                        Task { await engine.restoreBundledAndRestart() }
                    } label: {
                        Label("Restore Built-In Engine", systemImage: "shield.checkered")
                    }
                    .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.coral, prominent: false))
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).fill(Theme.cardFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.75))
    }

    // MARK: - 2. Mac App Releases

    private var macAppUpdateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("RaveBSD Mac App")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text("Installed version v\(UpdateChecker.currentVersion) · Checks GitHub Releases")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    Haptics.tap()
                    Task { await state.checkForAppUpdatesManually() }
                } label: {
                    Label("Check for Updates", systemImage: "sparkles")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.gold, prominent: false))
            }

            if let info = state.pendingUpdate, info.updateAvailable {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("RaveBSD v\(info.latestVersion) is ready")
                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.gold)
                        Text("Download the updated app from GitHub Releases.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("View Release", destination: UpdateChecker.releasesURL)
                        .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.gold, prominent: true, foreground: .black))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.gold.opacity(0.10)))
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).fill(Theme.cardFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.75))
    }

    // MARK: - 3. Upstream Book Sources (IdleEndeavor/RaveBSD)

    private var upstreamBookSourcesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Upstream Book Sources")
                        .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    Text(upstream.state.statusMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if upstream.state.checking || upstream.state.syncing {
                    ProgressView().controlSize(.small)
                }
            }

            if !upstream.state.remoteMessage.isEmpty {
                Text("Latest upstream note: \(upstream.state.remoteMessage)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    Task {
                        let ok = await upstream.syncAndVerify(using: engine)
                        if ok {
                            state.banner = "Updated book sources and verified live health."
                        }
                    }
                } label: {
                    Label(upstream.state.syncing ? "Testing & Updating…" : "Update Book Sources", systemImage: "arrow.down.circle")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.mint, prominent: true, foreground: .black))
                .disabled(upstream.state.syncing)

                Button {
                    Haptics.tap()
                    Task { await upstream.refreshStatus(activeCommit: engine.activeEngineCommit) }
                } label: {
                    Text("Check Upstream")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.accent, prominent: false))
                .disabled(upstream.state.checking || upstream.state.syncing)
            }

            Text("Updates are tested in isolation with npm test and a live /health probe first. If anything fails, your working built-in engine stays untouched.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).fill(Theme.cardFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.75))
    }

    // MARK: - 4. Folders & Verification Browser

    private var storageAndBrowserSection: some View {
        let browserReady = AppPaths.hasChromiumBinary(in: AppPaths.resolveBrowserPath())
        return VStack(alignment: .leading, spacing: 12) {
            Text("Folders & Verification Browser")
                .font(.system(size: 15.5, weight: .bold, design: .rounded))

            pathRow(label: "Downloads", path: AppPaths.downloadsRoot.path) {
                NSWorkspace.shared.open(AppPaths.downloadsRoot)
            }
            pathRow(label: "Library Data", path: AppPaths.dataDir.path) {
                NSWorkspace.shared.open(AppPaths.dataDir)
            }
            pathRow(
                label: "Verification Browser",
                path: browserReady ? "Installed (\(AppPaths.resolveBrowserPath().path))" : "Not installed yet (optional — only needed for Anna's Archive checks)"
            ) {
                NSWorkspace.shared.open(AppPaths.resolveBrowserPath())
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).fill(Theme.cardFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.75))
    }

    // MARK: - 5. Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Engine Log")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Spacer()
                Button {
                    let text = engine.recentLogs.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copiedLogs = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedLogs = false }
                } label: {
                    Label(copiedLogs ? "Copied" : "Copy Log", systemImage: copiedLogs ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.accent, prominent: false))
            }

            ScrollView {
                Text(engine.recentLogs.isEmpty ? "No engine messages yet." : engine.recentLogs.suffix(30).joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(height: 118)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(colorScheme == .dark ? 0.35 : 0.06)))
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).fill(Theme.cardFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.75))
    }

    // MARK: - 6. Credits

    private var creditsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Credits")
                .font(.system(size: 15.5, weight: .bold, design: .rounded))
            Text("RaveBSD's Reading Room UI, bookshelf/cassette design, and multi-library search engine are based on RaveBookSearch (ravebooksearch.com) and IdleEndeavor/RaveBSD (Unlicense). Native macOS Liquid Glass shell and self-contained runtime Made by Morad.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button {
                    if let u = URL(string: "https://ravebooksearch.com/") { NSWorkspace.shared.open(u) }
                } label: {
                    Label("Visit ravebooksearch.com", systemImage: "arrow.up.right")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.accent, prominent: false))

                Button {
                    if let u = URL(string: "https://github.com/IdleEndeavor/RaveBSD") { NSWorkspace.shared.open(u) }
                } label: {
                    Label("Upstream GitHub", systemImage: "arrow.up.right")
                }
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.orchid, prominent: false))
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).fill(Theme.cardFill(colorScheme)))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.75))
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch engine.health {
        case .running: return Theme.mint
        case .starting, .recovering: return Theme.gold
        case .idle: return .secondary
        case .failed: return Theme.danger
        }
    }

    private var engineSummaryLine: String {
        switch engine.health {
        case .running(let p): return "Listening safely on loopback 127.0.0.1:\(p)"
        case .starting: return "Starting local book server…"
        case .recovering(let msg): return msg
        case .idle: return "Engine is stopped."
        case .failed(let msg): return msg
        }
    }

    private func metricBadge(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.metric(14, weight: .bold))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.10)))
    }

    private func pathRow(label: String, path: String, openAction: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                Text(path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button("Reveal", action: openAction)
                .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.accent, prominent: false))
        }
    }
}
