import SwiftUI

struct CatalogService: Identifiable, Hashable {
    let name: String
    let url: URL
    let category: String
    var id: String { url.absoluteString }
    var domain: String { url.host ?? "" }
    var iconURL: URL { URL(string: "https://www.google.com/s2/favicons?sz=128&domain=\(domain)")! }

    init(_ name: String, _ url: String, _ category: String) {
        self.name = name
        self.url = URL(string: url)!
        self.category = category
    }

    static let categories = ["Video", "Music", "Communication", "Productivity", "AI", "Social"]

    static let all: [CatalogService] = [
        .init("YouTube", "https://www.youtube.com", "Video"),
        .init("Netflix", "https://www.netflix.com", "Video"),
        .init("Prime Video", "https://www.primevideo.com", "Video"),
        .init("Disney+", "https://www.disneyplus.com", "Video"),
        .init("HBO Max", "https://www.hbomax.com", "Video"),
        .init("Apple TV", "https://tv.apple.com", "Video"),
        .init("Twitch", "https://www.twitch.tv", "Video"),
        .init("Exxen", "https://www.exxen.com", "Video"),
        .init("puhutv", "https://puhutv.com", "Video"),
        .init("tabii", "https://www.tabii.com", "Video"),
        .init("Spotify", "https://open.spotify.com", "Music"),
        .init("YouTube Music", "https://music.youtube.com", "Music"),
        .init("Apple Music", "https://music.apple.com", "Music"),
        .init("SoundCloud", "https://soundcloud.com", "Music"),
        .init("Gmail", "https://mail.google.com", "Communication"),
        .init("Outlook", "https://outlook.office.com/mail", "Communication"),
        .init("Microsoft Teams", "https://teams.microsoft.com", "Communication"),
        .init("Slack", "https://app.slack.com/client", "Communication"),
        .init("WhatsApp", "https://web.whatsapp.com", "Communication"),
        .init("Telegram", "https://web.telegram.org", "Communication"),
        .init("Discord", "https://discord.com/app", "Communication"),
        .init("Google Meet", "https://meet.google.com", "Communication"),
        .init("Google Calendar", "https://calendar.google.com", "Productivity"),
        .init("Google Drive", "https://drive.google.com", "Productivity"),
        .init("Google Docs", "https://docs.google.com", "Productivity"),
        .init("Notion", "https://www.notion.so", "Productivity"),
        .init("Figma", "https://www.figma.com", "Productivity"),
        .init("GitHub", "https://github.com", "Productivity"),
        .init("Linear", "https://linear.app", "Productivity"),
        .init("Trello", "https://trello.com", "Productivity"),
        .init("ChatGPT", "https://chatgpt.com", "AI"),
        .init("Claude", "https://claude.ai", "AI"),
        .init("Gemini", "https://gemini.google.com", "AI"),
        .init("Perplexity", "https://www.perplexity.ai", "AI"),
        .init("X", "https://x.com", "Social"),
        .init("Instagram", "https://www.instagram.com", "Social"),
        .init("LinkedIn", "https://www.linkedin.com", "Social"),
        .init("Reddit", "https://www.reddit.com", "Social"),
    ]
}

struct WebServicePicker: View {
    let onPick: (HubItem, URL?) -> Void
    @EnvironmentObject private var model: HubModel
    @ViewState private var query = ""

    private var addedHosts: Set<String> {
        Set(model.apps.compactMap { $0.webURL?.host })
    }

    private func services(in category: String) -> [CatalogService] {
        CatalogService.all.filter {
            $0.category == category && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(CatalogService.categories, id: \.self) { category in
                        let items = services(in: category)
                        if !items.isEmpty {
                            Text(category).font(.headline).foregroundStyle(.secondary)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                                ForEach(items) { service in
                                    ServiceTile(service: service, added: addedHosts.contains(service.domain)) {
                                        onPick(HubItem(name: service.name, kind: .web(url: service.url)), service.iconURL)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }
}

private struct ServiceTile: View {
    let service: CatalogService
    let added: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                AsyncImage(url: service.iconURL) { image in
                    image.resizable().interpolation(.high).scaledToFit()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                        .overlay(Text(service.name.prefix(1)).font(.headline))
                }
                .frame(width: 32, height: 32)
                .clipShape(.rect(cornerRadius: 8))
                Text(service.name).font(.caption).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
            .overlay(alignment: .topTrailing) {
                if added {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).padding(4)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(added ? "\(service.name) is already added; you can add it again" : service.url.absoluteString)
    }
}
