import AppKit
import Combine

struct WebApp: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var url: URL

    init(id: UUID = UUID(), name: String, url: URL) {
        self.id = id
        self.name = name
        self.url = url
    }
}

@MainActor
final class HubModel: ObservableObject {
    @Published private(set) var apps: [WebApp]
    @Published private(set) var selectedID: UUID?
    @Published private(set) var icons: [UUID: NSImage] = [:]
    @Published var showingAddSheet = false

    private var sessions: [UUID: WebSession] = [:]

    private static let supportDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hub", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("icons"), withIntermediateDirectories: true)
        return dir
    }()
    private static var appsFile: URL { supportDir.appendingPathComponent("apps.json") }
    private static func iconFile(_ id: UUID) -> URL { supportDir.appendingPathComponent("icons/\(id.uuidString).png") }

    static let defaultApps: [WebApp] = [
        WebApp(name: "YouTube", url: URL(string: "https://www.youtube.com")!),
        WebApp(name: "Netflix", url: URL(string: "https://www.netflix.com")!),
    ]

    init() {
        if let data = try? Data(contentsOf: Self.appsFile),
           let saved = try? JSONDecoder().decode([WebApp].self, from: data) {
            apps = saved
        } else {
            apps = Self.defaultApps
        }
        for app in apps {
            if let image = NSImage(contentsOf: Self.iconFile(app.id)) { icons[app.id] = image }
        }
        selectedID = apps.first?.id
    }

    var currentSession: WebSession? { selectedID.map(session(for:)) }

    func session(for id: UUID) -> WebSession {
        if let existing = sessions[id] { return existing }
        let app = apps.first { $0.id == id }!
        let session = WebSession(app: app) { [weak self] image in self?.setIcon(image, for: id) }
        sessions[id] = session
        return session
    }

    func select(_ id: UUID) {
        guard apps.contains(where: { $0.id == id }) else { return }
        selectedID = id
    }

    func add(name: String, url: URL) {
        let app = WebApp(name: name, url: url)
        apps.append(app)
        save()
        select(app.id)
    }

    func remove(_ id: UUID) {
        sessions[id]?.tearDown()
        sessions[id] = nil
        icons[id] = nil
        try? FileManager.default.removeItem(at: Self.iconFile(id))
        apps.removeAll { $0.id == id }
        if selectedID == id { selectedID = apps.first?.id }
        save()
    }

    func move(_ id: UUID, by offset: Int) {
        guard let from = apps.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard apps.indices.contains(to) else { return }
        apps.swapAt(from, to)
        save()
    }

    private func setIcon(_ image: NSImage, for id: UUID) {
        icons[id] = image
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: Self.iconFile(id))
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(apps) else { return }
        try? data.write(to: Self.appsFile, options: .atomic)
    }
}
