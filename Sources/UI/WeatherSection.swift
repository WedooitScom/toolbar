import SwiftUI

/// Choix de la ville dans les réglages.
struct WeatherSection: View {
    let model: AppModel
    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var message: String?
    @State private var isSearching = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Section {
            if let place = model.panel.weather.place {
                LabeledContent("Ville") {
                    Text(place.detail.isEmpty ? place.name : "\(place.name), \(place.detail)")
                    Button("Retirer") { model.setWeatherPlace(nil) }
                }
            }
            HStack {
                TextField("Rechercher une ville", text: $query).onSubmit(search)
                Button("Rechercher", action: search).disabled(trimmed.count < 2 || isSearching)
            }
            ForEach(results) { place in
                HStack {
                    Text(place.name)
                    Text(place.detail).foregroundStyle(.secondary)
                    Spacer()
                    Button("Choisir") {
                        model.setWeatherPlace(place)
                        (query, results) = ("", [])
                    }
                }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        } header: {
            Text("Météo")
        } footer: {
            Text("La recherche et les coordonnées de la ville choisie sont envoyées à Open-Meteo.")
        }
    }

    private func search() {
        guard trimmed.count >= 2, !isSearching else { return }
        isSearching = true
        message = nil
        Task {
            do {
                results = try await WeatherClient().search(trimmed)
                if results.isEmpty { message = String(localized: "Aucune ville trouvée.") }
            } catch {
                results = []
                message = (error as? WeatherError)?.message ?? error.localizedDescription
            }
            isSearching = false
        }
    }
}
