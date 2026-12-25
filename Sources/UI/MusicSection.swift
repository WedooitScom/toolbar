import SwiftUI

/// Lecture, enceinte et radios favorites. La recherche est ici car la languette ne reçoit pas le clavier.
struct MusicSection: View {
    @Bindable var music: MusicModel
    @AppStorage(KefClient.hostKey) private var host = ""
    @State private var query = ""
    @State private var results: [RadioStation] = []
    @State private var message: String?
    @State private var isSearching = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var favorites: RadioFavorites { music.favorites }

    var body: some View {
        Section("Musique") {
            Toggle("Afficher le morceau dans la barre de menus", isOn: $music.showsBadge)
            Toggle("Ne jouer que sur une sortie à la fois", isOn: $music.isExclusive)
        }
        Section("Enceintes KEF") {
            TextField("Adresse IP", text: $host, prompt: Text(KefClient.defaultHost))
        }
        Section("Radios favorites") {
            ForEach(favorites.stations) { station in
                HStack {
                    name(station)
                    Spacer()
                    button("chevron.up", "Monter \(station.title)") { favorites.move(station, by: -1) }
                        .disabled(station == favorites.stations.first)
                    button("chevron.down", "Descendre \(station.title)") { favorites.move(station, by: 1) }
                        .disabled(station == favorites.stations.last)
                    button("trash", "Supprimer \(station.title)") { favorites.toggle(station) }
                }
            }
            HStack {
                TextField("Rechercher une radio", text: $query).onSubmit(search)
                Button("Rechercher", action: search).disabled(trimmed.isEmpty || isSearching)
            }
            ForEach(results) { station in
                HStack {
                    name(station)
                    Spacer()
                    button(favorites.contains(station) ? "star.fill" : "star",
                           favorites.contains(station) ? "Retirer \(station.title)" : "Ajouter \(station.title)") {
                        favorites.toggle(station)
                    }
                }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
    }

    private func name(_ station: RadioStation) -> some View {
        let outputs = [station.stream == nil ? nil : MusicOutput.mac.title, station.airableID == nil ? nil : MusicOutput.kef.title]
        return VStack(alignment: .leading) {
            Text(station.title)
            Text(outputs.compactMap(\.self).formatted(.list(type: .and).locale(Format.locale))).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func button(_ symbol: String, _ label: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }

    private func search() {
        guard !trimmed.isEmpty, !isSearching else { return }
        isSearching = true
        message = nil
        Task {
            // Un annuaire absent n'empêche pas de se servir de l'autre.
            async let speaker = try? KefClient.configured().searchRadios(trimmed)
            async let browser = try? RadioBrowserClient().search(trimmed)
            let (onSpeaker, onMac) = await (speaker, browser)
            results = RadioSearch.merge(speaker: onSpeaker ?? [], browser: onMac ?? [])
            message = switch (onSpeaker, onMac) {
            case (nil, nil): String(localized: "Recherche impossible. Vérifiez la connexion.")
            case (nil, _): String(localized: "Enceinte injoignable : radios du Mac seulement.")
            case (_, nil): String(localized: "Annuaire Radio Browser injoignable : radios de l’enceinte seulement.")
            default: results.isEmpty ? String(localized: "Aucune radio trouvée.") : nil
            }
            isSearching = false
        }
    }
}
