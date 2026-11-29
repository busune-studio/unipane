import AppKit
import WebKit

enum WebEngine {
    // Google blocks sign-in from embedded web views; appending Safari's own UA suffix makes requests match Safari.
    static let safariVersion: String = {
        let info = Bundle(path: "/Applications/Safari.app")?.infoDictionary
        return info?["CFBundleShortVersionString"] as? String ?? "18.0"
    }()

    static let dataStore = WKWebsiteDataStore.default()

    static func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = dataStore
        config.applicationNameForUserAgent = "Version/\(safariVersion) Safari/605.1.15"
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Private WebKit preference Safari uses; picture in picture is off for embedded web views otherwise.
        if config.preferences.responds(to: NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")) {
            config.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        return config
    }

    static func baseDomain(_ host: String?) -> String? {
        guard let host else { return nil }
        let parts = host.split(separator: ".")
        return parts.suffix(2).joined(separator: ".")
    }
}

@MainActor
final class WebSession: NSObject, ObservableObject {
    let name: String
    let homeURL: URL
    let webView: WKWebView

    @Published private(set) var title = ""
    @Published private(set) var url: URL?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false

    private var observations: [NSKeyValueObservation] = []
    private var popups: [PopupWindow] = []
    private let onIcon: (NSImage) -> Void
    private var iconFetched = false

    init(name: String, homeURL: URL, onIcon: @escaping (NSImage) -> Void) {
        self.name = name
        self.homeURL = homeURL
        self.onIcon = onIcon
        webView = WKWebView(frame: .zero, configuration: WebEngine.makeConfiguration())
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.isInspectable = true
        observe()
        webView.load(URLRequest(url: homeURL))
    }

    private enum PiPAction: String { case enter, exit, toggle }

    // Uses the standard Picture-in-Picture API; WebKit's private toggle ignores pages that are being switched away from.
    // Netflix keeps its <video> inside shadow roots, so the search walks them too.
    private func pictureInPicture(_ action: PiPAction) {
        let js = """
        if (document.pictureInPictureElement) {
          if (action !== 'enter') await document.exitPictureInPicture();
          return 'active';
        }
        if (action === 'exit') return 'none';
        const videos = [];
        const walk = (root) => {
          root.querySelectorAll('video').forEach(v => videos.push(v));
          root.querySelectorAll('*').forEach(el => { if (el.shadowRoot) walk(el.shadowRoot); });
        };
        walk(document);
        const playing = videos.find(v => !v.paused && !v.ended && !v.muted);
        const target = playing ?? (action === 'toggle'
          ? videos.sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0]
          : null);
        if (!target) return 'no-video:' + videos.length;
        target.disablePictureInPicture = false;
        await target.requestPictureInPicture();
        return 'entered';
        """
        webView.callAsyncJavaScript(js, arguments: ["action": action.rawValue], in: nil, in: .page)
    }

    func togglePictureInPicture() { pictureInPicture(.toggle) }

    func enterPictureInPictureIfPlaying() { pictureInPicture(.enter) }

    func exitPictureInPictureIfActive() { pictureInPicture(.exit) }

    private func observe() {
        let refresh: (WKWebView) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.syncState() }
        }
        observations = [
            webView.observe(\.title) { view, _ in refresh(view) },
            webView.observe(\.url) { view, _ in refresh(view) },
            webView.observe(\.canGoBack) { view, _ in refresh(view) },
            webView.observe(\.canGoForward) { view, _ in refresh(view) },
            webView.observe(\.isLoading) { view, _ in refresh(view) },
        ]
        syncState()
    }

    private func syncState() {
        title = webView.title ?? ""
        url = webView.url
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }

    func goHome() { webView.load(URLRequest(url: homeURL)) }

    func copyURL() {
        guard let url = webView.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    func openExternally() {
        if let url = webView.url { NSWorkspace.shared.open(url) }
    }

    func tearDown() {
        observations.removeAll()
        popups.forEach { $0.close() }
        webView.stopLoading()
        webView.removeFromSuperview()
    }

    fileprivate func popupClosed(_ popup: PopupWindow) { popups.removeAll { $0 === popup } }

    private func isSameSite(_ url: URL?) -> Bool {
        WebEngine.baseDomain(url?.host) == WebEngine.baseDomain(homeURL.host)
            || WebEngine.baseDomain(url?.host) == WebEngine.baseDomain(webView.url?.host)
    }

    private func fetchIcon() {
        guard !iconFetched else { return }
        iconFetched = true
        let script = """
        (() => {
          const pick = (sel) => { const l = document.querySelector(sel); return l ? l.href : null; };
          return pick('link[rel="apple-touch-icon"]') || pick('link[rel~="icon"][sizes]') || pick('link[rel~="icon"]')
            || (location.origin + '/favicon.ico');
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            guard let href = result as? String, let iconURL = URL(string: href) else { return }
            Task { @MainActor in
                guard let (data, _) = try? await URLSession.shared.data(from: iconURL),
                      let image = NSImage(data: data), image.isValid else { return }
                self?.onIcon(image)
            }
        }
    }
}

extension WebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return decisionHandler(.allow) }
        if !["http", "https", "about", "blob", "data", "javascript"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { fetchIcon() }
}

extension WebSession: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let isPlainLink = action.navigationType == .linkActivated && windowFeatures.width == nil
        if isPlainLink, let url = action.request.url {
            if isSameSite(url) { webView.load(action.request) } else { NSWorkspace.shared.open(url) }
            return nil
        }
        // OAuth popups need a real window built from WebKit's configuration so window.opener keeps working.
        let popup = PopupWindow(configuration: configuration, features: windowFeatures, owner: self)
        popups.append(popup)
        popup.show()
        return popup.webView
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? name
        alert.informativeText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host ?? name
        alert.informativeText = message
        alert.addButton(withTitle: "Tamam")
        alert.addButton(withTitle: "Vazgeç")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }
}

@MainActor
final class PopupWindow: NSObject, WKUIDelegate, NSWindowDelegate {
    let webView: WKWebView
    private let window: NSWindow
    private weak var owner: WebSession?

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, owner: WebSession) {
        self.owner = owner
        let width = features.width?.doubleValue ?? 520
        let height = features.height?.doubleValue ?? 680
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.delegate = self
        webView.uiDelegate = self
        webView.isInspectable = true
        window.title = owner.name
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window.close() }

    func webViewDidClose(_ webView: WKWebView) { window.close() }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(action.request)
        return nil
    }

    func windowWillClose(_ notification: Notification) { owner?.popupClosed(self) }
}
