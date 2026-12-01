import AppKit
import SwiftUI

// With Hub as the default browser, links clicked anywhere (Teams, Outlook, Slack, Hub's own pages) come here: a link
// whose host belongs to one of Hub's web services opens in that service, everything else goes to a real browser.
@MainActor
final class LinkRouter {
    static let shared = LinkRouter()
    weak var model: HubModel? { didSet { flush() } }
    private var waiting: [URL] = []

    // Opens a link that left a page or came from another app.
    func open(_ url: URL) {
        guard let model else { return waiting.append(url) }
        if let item = Self.service(for: url, in: model.apps) {
            model.bringForward(item.id)
            model.session(for: item).webView.load(URLRequest(url: url))
        } else {
            openInBrowser(url)
        }
    }

    func openInBrowser(_ url: URL) {
        guard let browser = Self.browser else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: config)
    }

    private func flush() {
        let urls = waiting
        waiting = []
        urls.forEach(open)
    }

    // Only the service's own host or its subdomains: a shared parent domain is not enough (docs.google.com is not Gmail).
    static func service(for url: URL, in apps: [HubItem]) -> HubItem? {
        guard let host = url.host?.lowercased(), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        func serviceHost(_ item: HubItem) -> String? {
            item.webURL?.host?.lowercased().replacingOccurrences(of: "www.", with: "", options: .anchored)
        }
        let bare = host.replacingOccurrences(of: "www.", with: "", options: .anchored)
        let matches = apps.filter { item in
            guard let own = serviceHost(item) else { return false }
            return bare == own || bare.hasSuffix("." + own)
        }
        // Several services on one host (two boards of one tracker): prefer the one whose start path the link continues.
        return matches.max { lhs, rhs in
            (lhs.webURL.map { url.path.hasPrefix($0.path) ? $0.path.count : -1 } ?? -1)
                < (rhs.webURL.map { url.path.hasPrefix($0.path) ? $0.path.count : -1 } ?? -1)
        }
    }

    // Browsers that can take the links Hub doesn't keep, Hub itself excluded.
    static var browsers: [(id: String, name: String)] {
        let probe = URL(string: "https://example.com")!
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { url in
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, id != own, seen.insert(id).inserted else { return nil }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
            return (id, name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static var browser: URL? {
        let chosen = UserDefaults.standard.string(forKey: SettingsKey.linkBrowser) ?? ""
        for id in [chosen, "com.google.Chrome", "com.apple.Safari"] where !id.isEmpty {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        return nil
    }

    static var isDefaultBrowser: Bool {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
        return Bundle(url: handler)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    // macOS asks the user to confirm the change.
    static func makeDefaultBrowser() async {
        let hub = Bundle.main.bundleURL
        for scheme in ["http", "https"] {
            try? await NSWorkspace.shared.setDefaultApplication(at: hub, toOpenURLsWithScheme: scheme)
        }
    }

    static func restoreBrowser() async {
        guard let browser else { return }
        for scheme in ["http", "https"] {
            try? await NSWorkspace.shared.setDefaultApplication(at: browser, toOpenURLsWithScheme: scheme)
        }
    }
}

struct LinkSettings: View {
    @EnvironmentObject private var model: HubModel
    @AppStorage(SettingsKey.linkBrowser) private var linkBrowser = "com.google.Chrome"
    @ViewState private var isDefault = LinkRouter.isDefaultBrowser

    var body: some View {
        Section("Links") {
            LabeledContent("Open links in Unipane") {
                if isDefault {
                    HStack {
                        Label("Unipane is the default browser", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Button("Undo") { Task { await LinkRouter.restoreBrowser(); refresh() } }
                    }
                } else {
                    Button("Make Unipane the default browser") { Task { await LinkRouter.makeDefaultBrowser(); refresh() } }
                }
            }
            Picker("Other links open in", selection: $linkBrowser) {
                ForEach(LinkRouter.browsers, id: \.id) { Text($0.name).tag($0.id) }
            }
            Note("Links to a service in your sidebar (Jira, Azure DevOps, Notion…) open in that service, wherever you click them: Teams, Outlook or a page in Unipane. Everything else opens in the browser above.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        // The confirmation dialog answers after the call returns; read the result a moment later too.
        isDefault = LinkRouter.isDefaultBrowser
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { isDefault = LinkRouter.isDefaultBrowser }
    }
}
