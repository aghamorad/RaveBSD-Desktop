import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var sidebarPillNamespace
    @State private var showMoreApps = false

    private static let tourDoneKey = "ravebsd.tourDone.v2"

    var body: some View {
        RaveGlassGroup(spacing: 14) {
            HStack(spacing: 14) {
                sidebarSheet
                workspaceSheet
            }
            .padding(6)
        }
        .ignoresSafeArea(.all, edges: .top)
        .background(HoveringGlassWindowAccessor().allowsHitTesting(false))
        .frame(minWidth: 1080, minHeight: 740)
        .overlayPreferenceValue(TourTargetPreferenceKey.self) { anchors in
            GuidedTourOverlay(anchors: anchors, stepIndex: $state.tourStep) {
                UserDefaults.standard.set(true, forKey: Self.tourDoneKey)
            }
        }
        .alert("A new update is ready", isPresented: $state.showUpdateAlert, presenting: state.pendingUpdate) { info in
            Button("Later", role: .cancel) {}
            Button("View Release") { NSWorkspace.shared.open(UpdateChecker.releasesURL) }
        } message: { info in
            Text("RaveBSD v\(info.latestVersion) is ready (\(info.summary)). Download the updated app from GitHub Releases.")
        }
        .task {
            await state.bootIfNeeded()
            if !UserDefaults.standard.bool(forKey: Self.tourDoneKey) {
                try? await Task.sleep(nanoseconds: 450_000_000)
                withAnimation(.easeOut(duration: 0.2)) {
                    state.tourStep = 0
                }
            }
        }
    }

    // MARK: - Left Floating Glass Sidebar Sheet

    private var sidebarSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 11) {
                BrandPrismMark(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("RaveBSD")
                        .font(.system(size: 16.5, weight: .bold, design: .rounded))
                    engineStatusPill
                        .tourTarget(.engineStatus)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 38)

            VStack(spacing: 5) {
                ForEach(NavSection.allCases) { section in
                    sidebarRow(for: section)
                }
            }
            .tourTarget(.sidebar)

            Spacer(minLength: 8)

            Button {
                Haptics.tap()
                AppPaths.preparePersistentDirectories()
                NSWorkspace.shared.open(AppPaths.downloadsRoot)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.gold)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Open Downloads")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        Text("~/Downloads/RaveBSD")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.cardFill(colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardStroke(colorScheme), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .tourTarget(.downloads)

            Divider().opacity(0.28)

            HStack(spacing: 6) {
                BrandPrismMark(size: 14)
                    .opacity(0.9)
                Text("Made by Morad")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Button("More Apps") {
                    showMoreApps.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .popover(isPresented: $showMoreApps, arrowEdge: .top) {
                    moreAppsPopover
                }
            }
            .padding(.bottom, 4)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(width: Theme.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                .fill(Theme.sidebarGround(colorScheme))
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
        .raveGlassChrome(in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.35), lineWidth: 0.75)
        )
    }

    private func sidebarRow(for section: NavSection) -> some View {
        let isSelected = state.selectedSection == section
        let badgeValue: Int = {
            if section == .shelf { return state.activeDownloadsCount }
            if section == .admin { return state.attentionCount }
            if section == .engine && ((state.pendingUpdate?.updateAvailable == true) || state.upstreamSync.state.updateAvailable) {
                return 1
            }
            return 0
        }()

        return Button {
            if reduceMotion {
                state.select(section)
            } else {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                    state.select(section)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13.5, weight: isSelected ? .bold : .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    .frame(width: 20)

                Text(section.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? .primary : .secondary)

                Spacer(minLength: 4)

                if badgeValue > 0 {
                    Text("\(badgeValue)")
                        .font(Theme.metric(10.5, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(section == .shelf ? Theme.gold : Theme.coral))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .contentShape(Rectangle())
            .background {
                if isSelected {
                    Capsule()
                        .fill(Theme.accent.opacity(colorScheme == .dark ? 0.18 : 0.22))
                        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 0.7))
                        .matchedGeometryEffect(id: "sidebarActivePill", in: sidebarPillNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var engineStatusPill: some View {
        let dotColor: Color = {
            switch state.engineManager.health {
            case .running: return Theme.mint
            case .starting, .recovering: return Theme.gold
            case .idle: return .secondary
            case .failed: return Theme.danger
            }
        }()

        return Button {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                state.select(.engine)
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                Text(state.engineManager.health.label)
                    .font(Theme.metric(10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Floating Glass Workspace Sheet

    private var workspaceSheet: some View {
        VStack(spacing: 0) {
            integratedHeader
            Divider().opacity(0.30)

            if let banner = state.banner {
                bannerStrip(banner, tint: Theme.accent)
                Divider().opacity(0.25)
            }

            stageContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .tourTarget(.stage)
        }
        .frame(minWidth: 660, maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                .fill(Theme.stageGround(colorScheme))
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
        .raveGlassChrome(in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.35), lineWidth: 0.75)
        )
    }

    private var integratedHeader: some View {
        HStack(spacing: 10) {
            if state.selectedSection != .engine {
                HStack(spacing: 4) {
                    headerIconButton("chevron.left", disabled: !state.canGoBack, help: "Back (⌘[)") {
                        state.goBack()
                    }
                    headerIconButton("chevron.right", disabled: !state.canGoForward, help: "Forward (⌘])") {
                        state.goForward()
                    }
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(state.selectedSection.title)
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                Text(state.selectedSection.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let info = state.pendingUpdate, info.updateAvailable {
                Button {
                    state.showUpdateAlert = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11))
                        Text("Update v\(info.latestVersion)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.gold))
                }
                .buttonStyle(.plain)
            }

            Button {
                Haptics.tap()
                withAnimation(.easeOut(duration: 0.2)) {
                    state.tourStep = 0
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "safari")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Guide")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.45), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .tourTarget(.guideTrigger)
            .help("Take the interactive tour")

            headerIconButton("arrow.clockwise", disabled: false, help: "Reload (⌘R)") {
                state.triggerReload()
            }

            if let url = state.engineManager.baseURL {
                headerIconButton("safari.fill", disabled: false, help: "Open in Default Browser") {
                    NSWorkspace.shared.open(url)
                }
            }

            headerIconButton("arrow.up.left.and.arrow.down.right", disabled: false, help: "Toggle Full Screen") {
                NSApp.keyWindow?.toggleFullScreen(nil)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var stageContent: some View {
        if state.selectedSection == .engine {
            EngineUpdatesView()
                .transition(.opacity.combined(with: .offset(y: 4)))
        } else if let url = state.engineManager.baseURL {
            WebWorkspaceView(baseURL: url)
                .transition(.opacity)
        } else {
            bootAndRecoveryStage
        }
    }

    private var bootAndRecoveryStage: some View {
        VStack(spacing: 18) {
            BrandPrismMark(size: 64)
            switch state.engineManager.health {
            case .failed(let message):
                Text("RaveBSD Needs a Quick Engine Reset")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                HStack(spacing: 10) {
                    Button("Restart Engine") {
                        Task { await state.engineManager.restart() }
                    }
                    .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.accent, prominent: true, foreground: .black))

                    Button("Restore Built-In Engine") {
                        Task { await state.engineManager.restoreBundledAndRestart() }
                    }
                    .buttonStyle(RaveCapsuleButtonStyle(tint: Theme.gold, prominent: false))
                }
            default:
                ProgressView()
                    .controlSize(.regular)
                Text("Warming up your reading room…")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Text("Starting RaveBSD's built-in Node engine safely on loopback.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func headerIconButton(_ symbol: String, disabled: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1.0)
        .help(help)
    }

    private func bannerStrip(_ text: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                state.banner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(tint.opacity(0.11))
    }

    // MARK: - More Apps by Morad (Public Repos Only)

    private var moreAppsPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("More Apps by Morad")
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
            moreAppLink("Housekeeper (macOS)", subtitle: "Safe Mac cleaner, uninstaller & VPN toolkit", url: "https://github.com/aghamorad/Housekeeper")
            moreAppLink("Housekeeper for Windows", subtitle: "Safe quarantine cleaner, Clean VPN & DNS helper", url: "https://github.com/aghamorad/Housekeeper-Windows")
            moreAppLink("RouteSweep", subtitle: "Find fast working VPN servers in seconds", url: "https://github.com/aghamorad/routesweep")
            moreAppLink("Bookbind", subtitle: "Combine loose audio tracks into chaptered M4B audiobooks", url: "https://github.com/aghamorad/bookbind")
            moreAppLink("Virastar", subtitle: "Persian writing, voice dictation & editing studio", url: "https://github.com/aghamorad/virastar")
            Divider().opacity(0.35)
            Button {
                if let u = URL(string: "https://ravebooksearch.com/") { NSWorkspace.shared.open(u) }
                showMoreApps = false
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("UI & engine based on RaveBookSearch").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        Text("ravebooksearch.com").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.accent)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 310)
    }

    private func moreAppLink(_ title: String, subtitle: String, url: String) -> some View {
        Button {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
            showMoreApps = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.accent)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }
}
