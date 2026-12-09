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
        // Private WebKit preference behind Safari's "Inspect Element": right-click opens Web Inspector (Network tab etc.).
        if config.preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) {
            config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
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
    private let onIcon: (NSImage, Bool) -> Void
    private var iconForced = false
    private let onBadge: (String?) -> Void
    private var iconFetched = false
    var onNotification: ((WebNotification) -> Void)?

    init(name: String, homeURL: URL, onIcon: @escaping (NSImage, Bool) -> Void, onBadge: @escaping (String?) -> Void) {
        self.name = name
        self.homeURL = homeURL
        self.onIcon = onIcon
        self.onBadge = onBadge
        webView = WKWebView(frame: .zero, configuration: WebEngine.makeConfiguration())
        super.init()
        let controller = webView.configuration.userContentController
        controller.add(ScriptMessageProxy { [weak self] body in
            MainActor.assumeIsolated {
                guard let note = WebNotificationBridge.parse(body) else { return }
                self?.onNotification?(note)
            }
        }, name: WebNotificationBridge.handlerName)
        controller.addUserScript(WKUserScript(source: WebNotificationBridge.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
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
    // Netflix keeps its <video> inside shadow roots, so the search walks them too. When the standard API refuses
    // (WebKit can be left in a stale state after a page was hidden mid-transition), WebKit's own presentation mode is tried.
    private func pictureInPicture(_ action: PiPAction) {
        let js = """
        const videos = [];
        const walk = (root) => {
          root.querySelectorAll('video').forEach(v => videos.push(v));
          root.querySelectorAll('*').forEach(el => { if (el.shadowRoot) walk(el.shadowRoot); });
        };
        walk(document);
        const current = document.pictureInPictureElement ?? videos.find(v => v.webkitPresentationMode === 'picture-in-picture');
        if (current) {
          if (action === 'enter') return 'active';
          try { await document.exitPictureInPicture(); } catch (e) { current.webkitSetPresentationMode?.('inline'); }
          return 'exited';
        }
        if (action === 'exit') return 'none';
        const area = (v) => v.clientWidth * v.clientHeight;
        const playing = videos.filter(v => !v.paused && !v.ended && !v.muted).sort((a, b) => area(b) - area(a))[0];
        const target = playing ?? (action === 'toggle' ? videos.sort((a, b) => area(b) - area(a))[0] : null);
        if (!target) return 'no-video:' + videos.length;
        target.disablePictureInPicture = false;
        try {
          await target.requestPictureInPicture();
          return 'entered';
        } catch (e) {
          if (!target.webkitSupportsPresentationMode?.('picture-in-picture')) return 'failed:' + e.name;
          target.webkitSetPresentationMode('picture-in-picture');
          return 'fallback:' + e.name;
        }
        """
        webView.callAsyncJavaScript(js, arguments: ["action": action.rawValue], in: nil, in: .page) { result in
            if case .success(let value) = result, let text = value as? String, text.hasPrefix("failed") || text.hasPrefix("fallback") {
                NSLog("Picture in picture %@: %@", action.rawValue, text)
            }
        }
    }

    // A page whose content process stopped answering still shows its last frame but takes no clicks.
    func reloadIfUnresponsive() {
        guard !webView.isLoading else { return }
        var answered = false
        webView.evaluateJavaScript("1") { _, _ in answered = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, !answered, !self.webView.isLoading else { return }
            NSLog("%@ stopped responding; reloading", self.name)
            self.webView.reload()
        }
    }

    func togglePictureInPicture() { pictureInPicture(.toggle) }

    // Spotify's web player keeps its audio element outside the DOM, so time and buttons come from its data-testid markup.
    private static let mediaPrelude = """
    // Spotify keeps its audio outside the DOM; the only <video> there is the looping Canvas clip, so its clock is wrong.
    const spotify = !!document.querySelector('[data-testid="playback-position"]');
    const media = spotify ? [] : [...document.querySelectorAll('audio, video')];
    const el = media.find(m => !m.paused && !m.ended) ?? media.find(m => m.currentTime > 0 && isFinite(m.duration)) ?? null;
    const clock = (id) => {
      const text = document.querySelector(`[data-testid="${id}"]`)?.textContent?.trim();
      return text ? text.split(':').reduce((total, part) => total * 60 + Number(part), 0) : null;
    };
    const testid = (id) => document.querySelector(`[data-testid="${id}"]`);
    // Spotify reports nothing to mediaSession.playbackState; its own play button's label is the reliable state.
    const playLabel = testid('control-button-playpause')?.getAttribute('aria-label')?.toLocaleLowerCase();
    const buttonPlaying = ['pause', 'duraklat'].includes(playLabel) ? true : ['play', 'çal', 'oynat'].includes(playLabel) ? false : null;
    // Unknown UI language: fall back to the on-screen clock having moved in the last few seconds.
    const shown = clock('playback-position');
    if (window.__hubClockAt === undefined) { window.__hubClockPos = shown; window.__hubClockAt = 0; }
    if (shown !== window.__hubClockPos) { window.__hubClockPos = shown; window.__hubClockAt = Date.now(); }
    const ticking = spotify && Date.now() - window.__hubClockAt < 2500;
    const playing = buttonPlaying ?? (navigator.mediaSession?.playbackState === 'playing' || (el ? !el.paused : false) || ticking);
    // Spotify's sliders are React-controlled range inputs: set through the native setter, then announce the change.
    const range = (id) => document.querySelector(`[data-testid="${id}"] input[type="range"]`);
    const setRange = (input, value) => {
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, String(value));
      input.dispatchEvent(new Event('input', { bubbles: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
    };
    const checked = (button) => button ? button.getAttribute('aria-checked') : null;
    const likeButton = () => document.querySelector('[data-testid="now-playing-widget"] [data-testid="add-button"]');
    const click = (selectors) => {
      for (const selector of selectors) {
        const button = document.querySelector(selector);
        if (button) { button.click(); return true; }
      }
      return false;
    };
    """

    func nowPlaying(id: UUID, name: String) async -> NowPlaying? {
        let js = Self.mediaPrelude + """
        const session = navigator.mediaSession;
        const meta = session?.metadata;
        if (!meta || !meta.title) return null;
        const art = [...(meta.artwork ?? [])].sort((a, b) => (parseInt(b.sizes) || 0) - (parseInt(a.sizes) || 0))[0];
        return {
          title: meta.title, artist: meta.artist ?? '', artwork: art?.src ?? '',
          position: el ? el.currentTime : (clock('playback-position') ?? 0),
          duration: el && isFinite(el.duration) ? el.duration : (clock('playback-duration') ?? 0),
          playing,
          volume: el ? Math.round(el.volume * 100) : range('volume-bar') ? Math.round(Number(range('volume-bar').value) / Number(range('volume-bar').max || 1) * 100) : 100,
          adjustable: !!el || !!range('playback-progressbar'),
          shuffle: checked(testid('control-button-shuffle')),
          repeat: checked(testid('control-button-repeat')),
          liked: checked(likeButton()),
        };
        """
        guard let result = try? await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page),
              let info = result as? [String: Any], let title = info["title"] as? String else { return nil }
        let number = { (key: String) in (info[key] as? NSNumber)?.doubleValue ?? 0 }
        return NowPlaying(
            source: .web(id: id, name: name),
            title: title,
            artist: info["artist"] as? String ?? "",
            artworkURL: (info["artwork"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) },
            duration: number("duration"),
            position: number("position"),
            isPlaying: info["playing"] as? Bool ?? false,
            volume: number("volume"),
            canAdjust: info["adjustable"] as? Bool ?? false,
            shuffle: (info["shuffle"] as? String).map { $0 == "true" },
            repeatMode: (info["repeat"] as? String).map { $0 == "mixed" ? .one : $0 == "true" ? .all : .off },
            liked: (info["liked"] as? String).map { $0 == "true" }
        )
    }

    func isPlayingMedia() async -> Bool {
        let js = Self.mediaPrelude + """
        return !!document.pictureInPictureElement || navigator.mediaSession?.playbackState === 'playing' || playing;
        """
        let result = try? await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
        return result as? Bool ?? false
    }

    func perform(_ command: MediaCommand) async {
        let (action, value): (String, Double) = switch command {
        case .playPause: ("playpause", 0)
        case .next: ("next", 0)
        case .previous: ("previous", 0)
        case .seek(let seconds): ("seek", seconds)
        case .volume(let level): ("volume", level)
        case .setShuffle: ("shuffle", 0)
        case .setRepeat: ("repeat", 0)
        case .setLiked(let on): ("like", on ? 1 : 0)
        }
        let js = Self.mediaPrelude + """
        switch (action) {
          case 'playpause':
            if (!click(['[data-testid="control-button-playpause"]']) && el) { el.paused ? el.play() : el.pause(); }
            break;
          case 'next': click(['[data-testid="control-button-skip-forward"]']); break;
          case 'previous': click(['[data-testid="control-button-skip-back"]']); break;
          case 'seek':
            if (el) el.currentTime = value;
            else if (range('playback-progressbar')) setRange(range('playback-progressbar'), Math.round(value * 1000));
            break;
          case 'volume':
            if (el) el.volume = value / 100;
            else if (range('volume-bar')) setRange(range('volume-bar'), value / 100 * Number(range('volume-bar').max || 1));
            break;
          case 'shuffle': testid('control-button-shuffle')?.click(); break;
          case 'repeat': testid('control-button-repeat')?.click(); break;
          // Clicking a liked track's button opens Spotify's playlist menu instead of unliking, so only like.
          case 'like': if (value && checked(likeButton()) === 'false') likeButton().click(); break;
        }
        return true;
        """
        _ = try? await webView.callAsyncJavaScript(js, arguments: ["action": action, "value": value], in: nil, contentWorld: .page)
    }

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

    // Web apps put their unread count at the front of the title: "(3) WhatsApp", "(2) Chat | Microsoft Teams".
    // Only a leading count is used, so titles like "Concert (2019)" don't show a badge.
    static func badge(fromTitle title: String) -> String? {
        guard let range = title.range(of: #"^\s*\(\d+\)"#, options: .regularExpression),
              let count = Int(title[range].filter(\.isNumber)), count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    private func syncState() {
        let newTitle = webView.title ?? ""
        if newTitle != title { onBadge(Self.badge(fromTitle: newTitle)) }
        title = newTitle
        url = webView.url
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }

    func goHome() { webView.load(URLRequest(url: homeURL)) }

    // Removes cookies, storage and cache for this service's site (shared with any other service on the same domain), then reloads.
    func clearSiteData() async {
        let store = webView.configuration.websiteDataStore
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let domain = WebEngine.baseDomain(homeURL.host)
        let records = await store.dataRecords(ofTypes: types).filter { WebEngine.baseDomain($0.displayName) == domain }
        await store.removeData(ofTypes: types, for: records)
        webView.load(URLRequest(url: homeURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData))
    }

    func copyURL() {
        guard let url = webView.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    func openExternally() {
        if let url = webView.url { LinkRouter.shared.openInBrowser(url) }
    }

    func notificationClicked(_ jsID: Int) {
        webView.callAsyncJavaScript("window.__hubNotificationClick?.(id)", arguments: ["id": jsID], in: nil, in: .page)
    }

    func tearDown() {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: WebNotificationBridge.handlerName)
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

    // Asks the page for its icon the next time it finishes loading (or now, if it already has) and replaces the stored one.
    func reloadIcon() {
        iconForced = true
        iconFetched = false
        if !webView.isLoading { fetchIcon() }
    }

    // Static sources first: apple-touch-icon, then the largest manifest icon, then the largest rel=icon.
    // Gmail draws its unread count into rel=icon, so a count-looking icon URL is skipped.
    private func fetchIcon() {
        guard !iconFetched else { return }
        iconFetched = true
        let forced = iconForced
        iconForced = false
        let script = """
        const size = (s) => Math.max(0, ...String(s ?? '').split(/\\s+/).map(v => parseInt(v) || 0));
        const touch = document.querySelector('link[rel="apple-touch-icon"], link[rel="apple-touch-icon-precomposed"]');
        if (touch) return touch.href;
        const manifest = document.querySelector('link[rel="manifest"]');
        if (manifest) {
          try {
            const data = await (await fetch(manifest.href, { credentials: 'include' })).json();
            const icons = (data.icons ?? []).filter(i => !i.purpose || i.purpose.split(' ').includes('any'));
            const best = icons.sort((a, b) => size(b.sizes) - size(a.sizes))[0];
            if (best) return new URL(best.src, manifest.href).href;
          } catch (e) {}
        }
        const links = [...document.querySelectorAll('link[rel~="icon"]')].filter(l => !/unread|count/i.test(l.href));
        const best = links.sort((a, b) => size(b.sizes?.value) - size(a.sizes?.value))[0];
        return best ? best.href : location.origin + '/favicon.ico';
        """
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard case .success(let value) = result, let href = value as? String, let iconURL = URL(string: href) else { return }
            Task { @MainActor in
                guard let (data, _) = try? await URLSession.shared.data(from: iconURL),
                      let image = NSImage(data: data), image.isValid else { return }
                self?.onIcon(image, forced)
            }
        }
    }
}

extension WebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.shouldPerformDownload { return decisionHandler(.download) }
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return decisionHandler(.allow) }
        if !["http", "https", "about", "blob", "data", "javascript"].contains(scheme) {
            NSWorkspace.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        decisionHandler(disposition.hasPrefix("attachment") || !response.canShowMIMEType ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        DownloadCenter.shared.track(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        DownloadCenter.shared.track(download)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { fetchIcon() }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        NSLog("%@ content process ended; reloading", name)
        webView.reload()
    }
}

extension WebSession: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let isPlainLink = action.navigationType == .linkActivated && windowFeatures.width == nil
        if isPlainLink, let url = action.request.url {
            if isSameSite(url) { webView.load(action.request) } else { LinkRouter.shared.open(url) }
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
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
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

