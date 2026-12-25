import AppKit
import Observation
import UserNotifications

/// Volet que la languette ouvre au clic sur une notification.
enum NotificationTarget: String, Sendable {
    case claude, codex, agenda

    var item: TabItem {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .agenda: .agenda
        }
    }
}

enum NotificationPermission: Equatable, Sendable {
    /// Jamais demandée : aucune notification tant que l'utilisateur ne l'a pas activée dans Réglages.
    case notDetermined
    case denied
    case authorized
}

/// Centre de notifications du système, remplacé dans les tests : aucun essai n'en envoie de vraie.
@MainActor
protocol Notifier: AnyObject {
    func permission() async -> NotificationPermission
    /// Affiche la demande du système. Appelée seulement depuis un interrupteur des Réglages.
    func requestPermission() async -> Bool
    /// `date` nil : tout de suite.
    func post(id: String, title: String, body: String, target: NotificationTarget, at date: Date?)
    func cancel(ids: [String])
}

final class SystemNotifier: Notifier {
    private var center: UNUserNotificationCenter { .current() }

    func permission() async -> NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorized, .provisional: .authorized
        default: .denied
        }
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(id: String, title: String, body: String, target: NotificationTarget, at date: Date?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = [Self.targetKey: target.rawValue]
        let trigger = date.map { date in
            UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second], from: date), repeats: false)
        }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func cancel(ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    nonisolated static let targetKey = "target"
    nonisolated static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.nicolasdeloyer.toolbar")!
}

/// Réception des clics sur les notifications. Une seule instance, délégué du centre système.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let open: @MainActor (NotificationTarget) -> Void

    init(open: @escaping @MainActor (NotificationTarget) -> Void) {
        self.open = open
    }

    /// Toolbar n'a pas de fenêtre au premier plan : la bannière s'affiche quand même.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let raw = response.notification.request.content.userInfo[SystemNotifier.targetKey] as? String,
              let target = NotificationTarget(rawValue: raw) else { return }
        await open(target)
    }
}

/// Autorisation de notifier, telle que les Réglages l'affichent.
@MainActor @Observable
final class NotificationAccess {
    private(set) var permission = NotificationPermission.notDetermined
    @ObservationIgnored let notifier: any Notifier

    init(notifier: any Notifier) {
        self.notifier = notifier
    }

    var isAuthorized: Bool { permission == .authorized }

    /// L'utilisateur a pu changer l'autorisation dans Réglages Système.
    func refresh() async {
        permission = await notifier.permission()
    }

    /// Ne demande que si macOS n'a encore rien enregistré : un refus se change dans Réglages Système.
    func requestIfNeeded() async {
        await refresh()
        guard permission == .notDetermined else { return }
        _ = await notifier.requestPermission()
        await refresh()
    }
}
