import Observation
import ServiceManagement

/// Service système, remplacé dans les tests.
@MainActor
protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

struct MainAppLoginService: LoginService {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Ouverture de Toolbar avec la session. macOS détient le réglage : rien n'est mémorisé ici.
@MainActor @Observable
final class LoginItem {
    private(set) var status: SMAppService.Status
    private(set) var problem: String?
    @ObservationIgnored private let service: any LoginService

    init(service: any LoginService = MainAppLoginService()) {
        self.service = service
        status = service.status
    }

    /// Demandé, même si macOS attend encore l'accord de l'utilisateur.
    var isOn: Bool { status == .enabled || status == .requiresApproval }

    /// L'utilisateur a pu changer le réglage dans Réglages Système.
    func refresh() { status = service.status }

    func set(_ isOn: Bool) {
        problem = nil
        do {
            if isOn { try service.register() } else { try service.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        refresh()
        // L'attente d'un accord a déjà son propre message.
        if status == .requiresApproval { problem = nil }
    }
}
