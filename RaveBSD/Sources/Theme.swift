import AppKit
import SwiftUI

/// Midnight Jewel Study palette & Hovering Multi-Sheet Liquid Glass geometry.
/// Preserves RaveBSD's deep plum-obsidian ground and jewel-prism accents.
enum Theme {
    static let accent = Color(red: 0.180, green: 0.902, blue: 0.965)      // #2EE6F6 prism cyan
    static let gold = Color(red: 1.000, green: 0.835, blue: 0.290)        // #FFD54A candle gold
    static let mint = Color(red: 0.369, green: 0.918, blue: 0.706)        // #5EEAB4 mint healthy
    static let orchid = Color(red: 0.839, green: 0.561, blue: 0.878)      // #D68FE0 prism orchid
    static let coral = Color(red: 1.000, green: 0.541, blue: 0.396)       // #FF8A65 attention
    static let danger = Color(red: 1.000, green: 0.302, blue: 0.369)      // #FF4D5E error/destructive

    static let sidebarWidth: CGFloat = 256
    static let panelCorner: CGFloat = 28
    static let cardCorner: CGFloat = 18
    static let controlCorner: CGFloat = 12

    static let brandGradient = LinearGradient(
        colors: [accent, Color(red: 0.48, green: 0.34, blue: 0.96)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func metric(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    static func sidebarGround(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.078, green: 0.063, blue: 0.106).opacity(0.86)
            : Color(red: 0.953, green: 0.945, blue: 0.976).opacity(0.88)
    }

    static func stageGround(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.055, green: 0.047, blue: 0.075).opacity(0.90)
            : Color(red: 0.980, green: 0.976, blue: 0.992).opacity(0.92)
    }

    static func cardFill(_ scheme: ColorScheme, highlighted: Bool = false) -> Color {
        if highlighted { return accent.opacity(0.14) }
        return scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045)
    }

    static func cardStroke(_ scheme: ColorScheme, highlighted: Bool = false) -> Color {
        if highlighted { return accent.opacity(0.55) }
        return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }
}

// MARK: - macOS 26/27 Liquid Glass Helpers (macOS 13–15 Fallback)

extension View {
    @ViewBuilder
    func raveGlassChrome<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
            } else {
                self.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
            }
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    if let tint {
                        shape.fill(tint.opacity(0.10))
                    }
                }
                .overlay {
                    shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                }
        }
    }
}

struct RaveGlassGroup<Content: View>: View {
    var spacing: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

struct RaveCapsuleButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent
    var prominent: Bool = true
    var foreground: Color = .black
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(prominent ? foreground : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                if prominent {
                    Capsule().fill(
                        LinearGradient(
                            colors: [tint.opacity(0.96), tint.opacity(0.80)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                } else {
                    Capsule().fill(Color.primary.opacity(0.07))
                }
            }
            .raveGlassChrome(
                in: Capsule(),
                tint: prominent ? tint.opacity(0.35) : nil,
                interactive: true
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Transparent Hovering Liquid Glass Window Accessor

struct HoveringGlassWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> AccessorView { AccessorView() }
    func updateNSView(_ nsView: AccessorView, context: Context) {
        nsView.configureIfAttached()
    }

    final class AccessorView: NSView {
        private weak var observedWindow: NSWindow?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureIfAttached()
        }

        deinit {
            for token in observers { NotificationCenter.default.removeObserver(token) }
        }

        func configureIfAttached() {
            if observedWindow === window && (window != nil || observers.isEmpty) { return }
            for token in observers { NotificationCenter.default.removeObserver(token) }
            observers.removeAll()
            observedWindow = window
            guard let window else { return }
            installObservers(for: window)
            applyChrome(to: window)
            // AppKit sometimes attaches titlebar materials one layout turn later.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                if let frame = window.contentView?.superview { self.clearTitlebarChrome(in: frame) }
            }
        }

        private func installObservers(for window: NSWindow) {
            guard observers.isEmpty else { return }
            let nc = NotificationCenter.default
            observers.append(nc.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    window.isOpaque = true
                    window.backgroundColor = NSColor(red: 0.055, green: 0.047, blue: 0.078, alpha: 1.0)
                }
            })
            observers.append(nc.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.applyChrome(to: window)
                }
            })
            observers.append(nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.applyChrome(to: window)
                }
            })
        }

        private func applyChrome(to window: NSWindow) {
            let isFullScreen = window.styleMask.contains(.fullScreen)
            window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = false
            window.isRestorable = false
            window.standardWindowButton(.zoomButton)?.isEnabled = true
            window.standardWindowButton(.zoomButton)?.isHidden = false

            if !isFullScreen {
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
            }

            if let themeFrame = window.contentView?.superview {
                clearTitlebarChrome(in: themeFrame)
            }
        }

        private func clearTitlebarChrome(in themeFrame: NSView) {
            for subview in themeFrame.subviews {
                let className = NSStringFromClass(type(of: subview))
                if className.contains("TitlebarContainer") {
                    subview.wantsLayer = true
                    subview.layer?.backgroundColor = NSColor.clear.cgColor
                    for child in subview.subviews {
                        let childClass = NSStringFromClass(type(of: child))
                        if child is NSVisualEffectView || childClass.contains("Backdrop") || childClass.contains("Background") {
                            child.isHidden = true
                        } else if childClass.contains("TitlebarView") {
                            child.wantsLayer = true
                            child.layer?.backgroundColor = NSColor.clear.cgColor
                            for grand in child.subviews where grand is NSVisualEffectView {
                                grand.isHidden = true
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Only the spare header space drags the window. Controls and WebKit keep their mouse events.
struct HeaderDragArea: NSViewRepresentable {
    final class Surface: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ nsView: Surface, context: Context) {}
}

struct BrandPrismMark: View {
    var size: CGFloat = 30

    var body: some View {
        Group {
            if let img = AppPaths.bundleIconImage() {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                    )
            } else {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(Theme.brandGradient)
                    .frame(width: size, height: size)
                    .overlay(
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: size * 0.48, weight: .bold))
                            .foregroundStyle(.white)
                    )
            }
        }
    }
}

enum Haptics {
    static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}
