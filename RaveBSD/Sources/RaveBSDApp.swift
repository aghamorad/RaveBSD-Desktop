import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var engineManager: RaveEngineManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private var quitPending = false

    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let engineManager else { return .terminateNow }
        if !quitPending {
            quitPending = true
            Task { @MainActor in
                await engineManager.prepareForQuit()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

}

@main
struct RaveBSDApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("RaveBSD", id: "main") {
            ContentView()
                .environmentObject(state)
                .onAppear {
                    appDelegate.engineManager = state.engineManager
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1220, height: 820)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About RaveBSD") {
                    let credits = NSAttributedString(string: "Reading Room UI & book engine based on ravebooksearch.com (IdleEndeavor/RaveBSD)\nmacOS Liquid Glass app Made by Morad")
                    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
                }
                Button("Check for Updates…") {
                    Task { await state.checkForAppUpdatesManually() }
                }
            }

            CommandMenu("Navigate") {
                ForEach(NavSection.allCases) { section in
                    Button(section.title) {
                        state.select(section)
                    }
                    .keyboardShortcut(KeyEquivalent(section.shortcutCharacter), modifiers: .command)
                }
                Divider()
                Button("Back") { state.goBack() }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!state.canGoBack)
                Button("Forward") { state.goForward() }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!state.canGoForward)
                Button("Reload") { state.triggerReload() }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("Open Downloads Folder") {
                    AppPaths.preparePersistentDirectories()
                    NSWorkspace.shared.open(AppPaths.downloadsRoot)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .help) {
                Button("Interactive Guided Tour") {
                    withAnimation(.easeOut(duration: 0.2)) {
                        state.tourStep = 0
                    }
                }
            }
        }
    }
}
