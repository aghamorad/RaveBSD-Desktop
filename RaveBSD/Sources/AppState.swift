import Combine
import Foundation

@MainActor
final class AppState: ObservableObject {
    @Published var selectedSection: NavSection = .discover
    @Published var activeDownloadsCount: Int = 0
    @Published var attentionCount: Int = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var banner: String?
    @Published var pendingUpdate: AppUpdateInfo?
    @Published var showUpdateAlert: Bool = false
    @Published var tourStep: Int? = nil

    let engineManager = RaveEngineManager()
    let upstreamSync = UpstreamSync()

    /// Incremented to tell WebWorkspaceView to navigate or reload.
    @Published var requestedWebPath: String? = nil
    @Published var reloadNonce: Int = 0
    @Published var historyAction: HistoryAction? = nil

    enum HistoryAction: Equatable {
        case back(Int)
        case forward(Int)
    }

    private var historySeq = 0
    private var started = false
    private var cancellables = Set<AnyCancellable>()

    init() {
        engineManager.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        upstreamSync.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func bootIfNeeded() async {
        guard !started else { return }
        started = true
        await engineManager.start()
        if let note = engineManager.recoveryNote {
            banner = note
        }
        await upstreamSync.refreshStatus(activeCommit: engineManager.activeEngineCommit)
        let info = await UpdateChecker.check()
        if info.updateAvailable {
            pendingUpdate = info
            showUpdateAlert = true
        }
    }

    func select(_ section: NavSection) {
        Haptics.tap()
        selectedSection = section
        if let path = section.webPath {
            requestedWebPath = path
        }
    }

    func syncSectionFromWeb(path: String) {
        let inferred = NavSection.from(webPath: path)
        if selectedSection != .engine && selectedSection != inferred {
            selectedSection = inferred
        }
    }

    func triggerReload() {
        Haptics.tap()
        if selectedSection == .engine {
            Task {
                await upstreamSync.refreshStatus(activeCommit: engineManager.activeEngineCommit)
            }
        } else {
            reloadNonce &+= 1
        }
    }

    func goBack() {
        historySeq &+= 1
        historyAction = .back(historySeq)
    }

    func goForward() {
        historySeq &+= 1
        historyAction = .forward(historySeq)
    }

    func checkForAppUpdatesManually() async {
        banner = "Checking GitHub for RaveBSD updates…"
        let info = await UpdateChecker.check()
        await upstreamSync.refreshStatus(activeCommit: engineManager.activeEngineCommit)
        if info.updateAvailable {
            pendingUpdate = info
            showUpdateAlert = true
            banner = nil
        } else {
            pendingUpdate = nil
            showUpdateAlert = false
            banner = info.summary
        }
    }
}
