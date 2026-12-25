import AppKit

/// Surveille le compteur de changements d'un presse-papiers, toutes les 0,5 s, sur une file à faible priorité.
/// Le contenu n'est lu, sur le fil principal, qu'après un changement.
final class ClipboardMonitor: @unchecked Sendable {
    static let interval: DispatchTimeInterval = .milliseconds(500)

    // `NSPasteboard` n'est lu ici que pour son compteur ; le contenu l'est sur le fil principal.
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "com.nicolasdeloyer.toolbar.clipboard", qos: .utility)
    private var timer: DispatchSourceTimer?
    /// Accédé seulement depuis `queue`.
    private var lastCount: Int
    private let onChange: @MainActor (NSPasteboard) -> Void

    init(pasteboard: NSPasteboard = .general, onChange: @escaping @MainActor (NSPasteboard) -> Void) {
        self.pasteboard = pasteboard
        self.onChange = onChange
        // Ce qui était déjà copié avant le lancement n'est pas repris.
        lastCount = pasteboard.changeCount
    }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    deinit { timer?.cancel() }

    private func check() {
        let count = pasteboard.changeCount
        guard count != lastCount else { return }
        lastCount = count
        let pasteboard = pasteboard
        let onChange = onChange
        DispatchQueue.main.async {
            MainActor.assumeIsolated { onChange(pasteboard) }
        }
    }
}
