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

    static let categories = ["Video", "Müzik", "İletişim", "Üretkenlik", "Yapay zekâ", "Sosyal"]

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
        .init("Spotify", "https://open.spotify.com", "Müzik"),
        .init("YouTube Music", "https://music.youtube.com", "Müzik"),
        .init("Apple Music", "https://music.apple.com", "Müzik"),
        .init("SoundCloud", "https://soundcloud.com", "Müzik"),
        .init("Gmail", "https://mail.google.com", "İletişim"),
        .init("Outlook", "https://outlook.office.com/mail", "İletişim"),
        .init("Microsoft Teams", "https://teams.microsoft.com", "İletişim"),
        .init("Slack", "https://app.slack.com/client", "İletişim"),
        .init("WhatsApp", "https://web.whatsapp.com", "İletişim"),
        .init("Telegram", "https://web.telegram.org", "İletişim"),
        .init("Discord", "https://discord.com/app", "İletişim"),
        .init("Google Meet", "https://meet.google.com", "İletişim"),
        .init("Google Takvim", "https://calendar.google.com", "Üretkenlik"),
        .init("Google Drive", "https://drive.google.com", "Üretkenlik"),
        .init("Google Docs", "https://docs.google.com", "Üretkenlik"),
        .init("Notion", "https://www.notion.so", "Üretkenlik"),
        .init("Figma", "https://www.figma.com", "Üretkenlik"),
        .init("GitHub", "https://github.com", "Üretkenlik"),
        .init("Linear", "https://linear.app", "Üretkenlik"),
        .init("Trello", "https://trello.com", "Üretkenlik"),
        .init("ChatGPT", "https://chatgpt.com", "Yapay zekâ"),
        .init("Claude", "https://claude.ai", "Yapay zekâ"),
        .init("Gemini", "https://gemini.google.com", "Yapay zekâ"),
        .init("Perplexity", "https://www.perplexity.ai", "Yapay zekâ"),
        .init("X", "https://x.com", "Sosyal"),
        .init("Instagram", "https://www.instagram.com", "Sosyal"),
        .init("LinkedIn", "https://www.linkedin.com", "Sosyal"),
        .init("Reddit", "https://www.reddit.com", "Sosyal"),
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
            TextField("Ara", text: $query)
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
        .help(added ? "\(service.name) zaten ekli; tekrar eklenebilir" : service.url.absoluteString)
    }
}
