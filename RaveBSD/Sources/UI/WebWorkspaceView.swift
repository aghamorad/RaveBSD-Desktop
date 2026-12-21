import AppKit
import SwiftUI
import WebKit

struct WebWorkspaceView: NSViewRepresentable {
    let baseURL: URL
    @EnvironmentObject var state: AppState

    func makeCoordinator() -> Coordinator {
        Coordinator(state: state)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let contentController = WKUserContentController()
        contentController.add(context.coordinator, name: "ravebsd")
        contentController.addUserScript(WKUserScript(
            source: Self.nativeBridgeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        config.userContentController = contentController
        config.applicationNameForUserAgent = "RaveBSDMacShell/2.1"

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = true

        context.coordinator.webView = webView
        context.coordinator.loadedPort = baseURL.port
        webView.load(URLRequest(url: baseURL))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.state = state

        if context.coordinator.loadedPort != baseURL.port {
            context.coordinator.loadedPort = baseURL.port
            webView.load(URLRequest(url: baseURL))
        }

        if let path = state.requestedWebPath, path != context.coordinator.lastAppliedPath {
            context.coordinator.lastAppliedPath = path
            let escaped = path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let js = "if (window.__raveNavigate) { window.__raveNavigate('\(escaped)'); } else { location.pathname = '\(escaped)'; }"
            webView.evaluateJavaScript(js, completionHandler: nil)
            Task { @MainActor in
                state.requestedWebPath = nil
            }
        }

        if context.coordinator.lastReloadNonce != state.reloadNonce {
            context.coordinator.lastReloadNonce = state.reloadNonce
            webView.reload()
        }

        if let action = state.historyAction, context.coordinator.lastHistoryAction != action {
            context.coordinator.lastHistoryAction = action
            switch action {
            case .back:
                if webView.canGoBack { webView.goBack() }
            case .forward:
                if webView.canGoForward { webView.goForward() }
            }
        }
    }

    // Injected at document-start so any upstream version of RaveBSD integrates
    // seamlessly inside RaveBSD.app's Hovering Multi-Sheet Liquid Glass stage.
    private static let nativeBridgeScript = """
    (() => {
      if (window.__RAVEBSD_NATIVE_INIT__) return;
      window.__RAVEBSD_NATIVE_INIT__ = true;
      window.__RAVEBSD_NATIVE__ = true;

      const style = document.createElement('style');
      style.id = 'ravebsd-native-shell-css';
      style.textContent = `
        #topnav, .topnav, #tabbar, .tabbar { display: none !important; }
        html, body { background: transparent !important; }
        #bg { opacity: 0.72 !important; }
        main.page { padding-top: 26px !important; padding-bottom: 48px !important; }
      `;
      const mountStyle = () => {
        if (document.head && !document.getElementById('ravebsd-native-shell-css')) {
          document.head.appendChild(style);
        }
      };
      if (document.head) mountStyle();
      else document.addEventListener('DOMContentLoaded', mountStyle, { once: true });

      const post = (payload) => {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ravebsd) {
            window.webkit.messageHandlers.ravebsd.postMessage(payload);
          }
        } catch (_) {}
      };

      const reportRoute = () => post({ type: 'route', path: location.pathname });

      const origPush = history.pushState.bind(history);
      history.pushState = function (...args) {
        const res = origPush(...args);
        reportRoute();
        return res;
      };
      const origReplace = history.replaceState.bind(history);
      history.replaceState = function (...args) {
        const res = origReplace(...args);
        reportRoute();
        return res;
      };
      window.addEventListener('popstate', reportRoute);

      window.__raveNavigate = (targetPath) => {
        if (!targetPath) return;
        if (location.pathname !== targetPath) {
          origPush(null, '', targetPath);
          window.dispatchEvent(new PopStateEvent('popstate'));
        }
      };

      // Observe SSE /api/status responses for sidebar badges without polling
      const origFetch = window.fetch.bind(window);
      window.fetch = async (...args) => {
        const resp = await origFetch(...args);
        try {
          const url = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url) || '';
          if (url.includes('/api/status')) {
            resp.clone().json().then(s => {
              if (s && typeof s === 'object') {
                post({ type: 'status', active: Number(s.active || 0), attention: Number(s.attention || 0) });
              }
            }).catch(() => {});
          }
        } catch (_) {}
        return resp;
      };
    })();
    """

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
        var state: AppState
        weak var webView: WKWebView?
        var loadedPort: Int?
        var lastAppliedPath: String?
        var lastReloadNonce: Int = 0
        var lastHistoryAction: AppState.HistoryAction?

        init(state: AppState) {
            self.state = state
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any],
                  let type = body["type"] as? String else { return }
            Task { @MainActor in
                switch type {
                case "route":
                    if let path = body["path"] as? String {
                        lastAppliedPath = path
                        state.syncSectionFromWeb(path: path)
                    }
                    syncNavigationHistory()
                case "status":
                    state.activeDownloadsCount = (body["active"] as? Int) ?? 0
                    state.attentionCount = (body["attention"] as? Int) ?? 0
                default:
                    break
                }
            }
        }

        @MainActor
        private func syncNavigationHistory() {
            state.canGoBack = webView?.canGoBack ?? false
            state.canGoForward = webView?.canGoForward ?? false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                syncNavigationHistory()
                if let path = webView.url?.path {
                    lastAppliedPath = path
                    state.syncSectionFromWeb(path: path)
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else {
                decisionHandler(.cancel)
                return
            }
            if url.scheme == "magnet" {
                NSWorkspace.shared.open(url)
                Task { @MainActor in
                    state.banner = "Sent magnet link to your default torrent app."
                }
                decisionHandler(.cancel)
                return
            }
            if url.host == "127.0.0.1" {
                decisionHandler(.allow)
                return
            }
            if ["http", "https"].contains(url.scheme ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url,
               ["http", "https", "magnet"].contains(url.scheme ?? "") {
                NSWorkspace.shared.open(url)
            }
            return nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
            if disposition.lowercased().contains("attachment") || !response.canShowMIMEType {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            Task { @MainActor in
                let panel = NSSavePanel()
                panel.directoryURL = AppPaths.downloadsRoot
                panel.nameFieldStringValue = suggestedFilename
                panel.canCreateDirectories = true
                let result = panel.runModal()
                completionHandler(result == .OK ? panel.url : nil)
            }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            Task { @MainActor in
                state.banner = "Download could not finish: \(error.localizedDescription)"
            }
        }
    }
}
