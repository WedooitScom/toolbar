import Foundation
import ServiceManagement
import Testing
@testable import ToolbarKit

/// Aucun appel au vrai service : rien n'est enregistré sur ce Mac.
@MainActor
private final class FakeLoginService: LoginService {
    var status = SMAppService.Status.notRegistered
    var afterRegister = SMAppService.Status.enabled
    var failure: (any Error)?
    func register() throws {
        status = afterRegister
        if let failure { throw failure }
    }
    func unregister() throws {
        if let failure { throw failure }
        status = .notRegistered
    }
}

@MainActor
struct LoginItemTests {
    private let service = FakeLoginService()

    @Test func offUntilAskedThenReversible() {
        let item = LoginItem(service: service)
        #expect(!item.isOn)
        item.set(true)
        #expect(item.isOn && service.status == .enabled)
        item.set(false)
        #expect(!item.isOn && service.status == .notRegistered)
    }

    @Test func approvalIsNotAnError() {
        service.afterRegister = .requiresApproval
        service.failure = CocoaError(.userCancelled)
        let item = LoginItem(service: service)
        item.set(true)
        #expect(item.status == .requiresApproval && item.isOn && item.problem == nil)
    }

    @Test func failureLeavesTheRealState() {
        service.afterRegister = .notFound
        service.failure = CocoaError(.featureUnsupported)
        let item = LoginItem(service: service)
        item.set(true)
        #expect(!item.isOn && item.problem != nil)
    }

    @Test func changesMadeInSystemSettingsAreRead() {
        let item = LoginItem(service: service)
        service.status = .enabled
        #expect(!item.isOn)
        item.refresh()
        #expect(item.isOn)
    }
}
