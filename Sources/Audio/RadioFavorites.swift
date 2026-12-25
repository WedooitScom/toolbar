import Foundation
import Observation

/// Radios favorites de Toolbar, mémorisées sur ce Mac et communes à toutes les sources audio.
@MainActor @Observable
final class RadioFavorites {
    static let key = "radioFavorites"
    static let initial = RadioCatalog.stations.map(\.station)

    private(set) var stations: [RadioStation] {
        didSet { defaults.encode(stations, forKey: Self.key) }
    }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Une liste vidée par l'utilisateur reste vide.
        stations = defaults.decoded([RadioStation].self, forKey: Self.key)?.map(RadioCatalog.completed) ?? Self.initial
    }

    /// Liste reçue d'un autre Mac.
    func reload() {
        let saved = defaults.decoded([RadioStation].self, forKey: Self.key)?.map(RadioCatalog.completed) ?? Self.initial
        if saved != stations { stations = saved }
    }

    func contains(_ station: RadioStation) -> Bool { stations.contains { $0.isSame(as: station) } }

    func toggle(_ station: RadioStation) {
        if contains(station) { stations.removeAll { $0.isSame(as: station) } } else { stations.append(RadioCatalog.completed(station)) }
    }

    /// Déplace d'un cran ; sans effet au bord de la liste.
    func move(_ station: RadioStation, by step: Int) {
        guard let index = stations.firstIndex(where: { $0.isSame(as: station) }),
              stations.indices.contains(index + step) else { return }
        stations.swapAt(index, index + step)
    }
}
