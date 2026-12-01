import AppKit
import UserNotifications
import WebKit

struct WebNotification {
    var jsID: Int
    var title: String
    var body: String
    var tag: String
    var isClose: Bool
}

// Embedded WebKit has no working Notification API, so pages get a stand-in that forwards to Hub,
// which posts real macOS notifications. Permission always reads as granted.
enum WebNotificationBridge {
    static let handlerName = "hubNotification"

    static let script = """
    (() => {
      const handler = window.webkit?.messageHandlers?.hubNotification;
      if (!handler) return;
      const live = new Map();
      let next = 1;
      class HubNotification extends EventTarget {
        constructor(title, options = {}) {
          super();
          this.title = String(title ?? '');
          this.body = String(options.body ?? '');
          this.tag = String(options.tag ?? '');
          this.icon = options.icon ?? '';
          this.data = options.data;
          this.onclick = null; this.onshow = null; this.onclose = null; this.onerror = null;
          this._id = next++;
          live.set(this._id, this);
          handler.postMessage({ type: 'show', id: this._id, title: this.title, body: this.body, tag: this.tag });
          setTimeout(() => { const event = new Event('show'); this.onshow?.(event); this.dispatchEvent(event); });
        }
        close() {
          if (!live.delete(this._id)) return;
          handler.postMessage({ type: 'close', id: this._id, tag: this.tag });
          const event = new Event('close'); this.onclose?.(event); this.dispatchEvent(event);
        }
        static get permission() { return 'granted'; }
        static requestPermission(callback) { callback?.('granted'); return Promise.resolve('granted'); }
      }
      Object.defineProperty(window, 'Notification', { value: HubNotification, writable: true, configurable: true });
      window.__hubNotificationClick = (id) => {
        const notification = live.get(id);
        if (!notification) return;
        window.focus();
        const event = new Event('click', { cancelable: true });
        notification.onclick?.(event);
        notification.dispatchEvent(event);
      };
      if (window.ServiceWorkerRegistration) {
        ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
          new HubNotification(title, options);
          return Promise.resolve();
        };
        ServiceWorkerRegistration.prototype.getNotifications = function () { return Promise.resolve([...live.values()]); };
      }
      const query = navigator.permissions?.query?.bind(navigator.permissions);
      if (query) {
        navigator.permissions.query = (descriptor) => descriptor?.name === 'notifications'
          ? Promise.resolve({ name: 'notifications', state: 'granted', onchange: null, addEventListener() {}, removeEventListener() {} })
          : query(descriptor);
      }
    })();
    """

    static func parse(_ body: Any) -> WebNotification? {
        guard let info = body as? [String: Any], let type = info["type"] as? String,
              let id = (info["id"] as? NSNumber)?.intValue else { return nil }
        return WebNotification(jsID: id, title: info["title"] as? String ?? "", body: info["body"] as? String ?? "",
                               tag: info["tag"] as? String ?? "", isClose: type == "close")
    }
}

// The content controller retains its handlers strongly; this keeps the session free to deallocate.
final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    private let receive: (Any) -> Void

    init(_ receive: @escaping (Any) -> Void) { self.receive = receive }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        receive(message.body)
    }
}

@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    weak var model: HubModel?
    private var authorized: Bool?

    override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "focusDone", actions: [
                UNNotificationAction(identifier: "skipBreak", title: "Skip break"),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: "breakDone", actions: [
                UNNotificationAction(identifier: "startFocus", title: "Start focus"),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: "task", actions: [
                UNNotificationAction(identifier: "done", title: "Mark as done"),
                UNNotificationAction(identifier: "snooze", title: "Remind me in 10 minutes"),
            ], intentIdentifiers: []),
        ])
    }

    private var held: [String] = []

    func downloadFinished(_ file: URL) {
        let content = UNMutableNotificationContent()
        content.title = "Downloaded"
        content.body = file.lastPathComponent
        content.threadIdentifier = "downloads"
        content.userInfo = ["file": file.path]
        Task {
            guard await authorize() else { return }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "download-" + UUID().uuidString, content: content, trigger: nil))
        }
    }

    func focusPhaseChanged(from: FocusTimer.Phase, to: FocusTimer.Phase, timer: FocusTimer) {
        let content = UNMutableNotificationContent()
        content.sound = .default
        content.threadIdentifier = "focus"
        content.userInfo = ["focus": true]
        switch (from, to) {
        case (.focus, .shortBreak), (.focus, .longBreak):
            let minutes = Int(timer.duration(of: to) / 60)
            content.title = "Focus session done"
            content.body = "Take a \(minutes) minute break."
            if !held.isEmpty {
                let counts = Dictionary(grouping: held, by: { $0 }).map { "\($0.value.count) from \($0.key)" }.sorted()
                content.body += " While you were focused: " + counts.joined(separator: ", ") + "."
            }
            content.categoryIdentifier = "focusDone"
            held = []
        case (.shortBreak, .idle), (.longBreak, .idle):
            content.title = "Break's over"
            content.body = "Ready for the next focus session?"
            content.categoryIdentifier = "breakDone"
        case (.focus, .idle):
            // Stopped by hand: deliver what was held without a fuss.
            guard !held.isEmpty else { return }
            content.title = "While you were focused"
            content.body = Dictionary(grouping: held, by: { $0 }).map { "\($0.value.count) from \($0.key)" }.sorted().joined(separator: ", ")
            content.sound = nil
            held = []
        default:
            return
        }
        Task {
            guard await authorize() else { return }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "focus-" + UUID().uuidString, content: content, trigger: nil))
        }
    }

    private func authorize() async -> Bool {
        if authorized == nil {
            authorized = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
        return authorized == true
    }

    // Reminders are rebuilt from the task list on every change: drop all pending ones, schedule the open tasks still ahead.
    func syncTaskReminders(_ tasks: [PlanTask]) {
        let now = Date()
        let requests = tasks.compactMap { task -> UNNotificationRequest? in
            guard !task.isDone, let due = task.due, due > now else { return nil }
            let content = UNMutableNotificationContent()
            content.title = task.title
            content.subtitle = "Reminder · " + due.formatted(date: .omitted, time: .shortened)
            content.sound = .default
            content.categoryIdentifier = "task"
            content.threadIdentifier = "today"
            content.userInfo = ["task": task.id.uuidString]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: due)
            return UNNotificationRequest(identifier: "task-" + task.id.uuidString, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("task-") }
            center.removePendingNotificationRequests(withIdentifiers: pending)
            guard !requests.isEmpty, await authorize() else { return }
            for request in requests { try? await center.add(request) }
        }
    }

    func post(_ note: WebNotification, from item: HubItem, iconFile: URL) {
        let center = UNUserNotificationCenter.current()
        let identifier = "\(item.id.uuidString)|\(note.tag.isEmpty ? String(note.jsID) : note.tag)"
        if note.isClose {
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
            return
        }
        guard UserDefaults.standard.bool(forKey: SettingsKey.webNotifications), item.notificationsOn else { return }
        if model?.focusSilencing == true {
            held.append(item.name)
            return
        }
        model?.pet.notice()

        let content = UNMutableNotificationContent()
        content.title = note.title.isEmpty ? item.name : note.title
        if !note.title.isEmpty { content.subtitle = item.name }
        content.body = note.body
        content.sound = .default
        content.threadIdentifier = item.id.uuidString
        content.userInfo = ["app": item.id.uuidString, "js": note.jsID]
        // The system moves attachment files into its own store, so hand it a copy of the icon.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        if (try? FileManager.default.copyItem(at: iconFile, to: copy)) != nil,
           let attachment = try? UNNotificationAttachment(identifier: "icon", url: copy) {
            content.attachments = [attachment]
        }

        Task {
            guard await authorize() else { return }
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let app = notification.request.content.userInfo["app"] as? String
        let info = notification.request.content.userInfo
        if info["task"] != nil || info["focus"] != nil || info["file"] != nil {
            completionHandler([.banner, .list, .sound])
            return
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // The page is already in front of the user; the notification would only repeat it.
                let visible = NSApp.isActive && self.model?.selectedID?.uuidString == app
                completionHandler(visible ? [] : [.banner, .list, .sound])
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let task = (info["task"] as? String).flatMap(UUID.init(uuidString:)) {
            let action = response.actionIdentifier
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.model?.handleTaskReminder(task, action: action)
                    completionHandler()
                }
            }
            return
        }
        if let path = info["file"] as? String {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            completionHandler()
            return
        }
        if info["focus"] != nil {
            let action = response.actionIdentifier
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.model?.handleFocusAction(action)
                    completionHandler()
                }
            }
            return
        }
        let app = (info["app"] as? String).flatMap(UUID.init(uuidString:))
        let js = (info["js"] as? NSNumber)?.intValue
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let app { self.model?.openFromNotification(app, jsID: js) }
                completionHandler()
            }
        }
    }
}
