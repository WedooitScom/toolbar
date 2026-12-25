import Foundation

/// Ville choisie dans les réglages. Aucune ville n'est supposée et la position du Mac n'est jamais lue.
struct WeatherPlace: Codable, Equatable, Sendable, Identifiable {
    var id: Int
    var name: String
    /// Région et pays, pour distinguer les homonymes.
    var detail: String
    var latitude: Double
    var longitude: Double
}

struct WeatherReport: Equatable, Sendable {
    struct Hour: Equatable, Sendable {
        var date: Date
        var temperature: Double
        var condition: WeatherCondition
    }
    struct Day: Equatable, Sendable {
        var date: Date
        var low: Double
        var high: Double
        var condition: WeatherCondition
    }

    var temperature: Double
    var feelsLike: Double
    var condition: WeatherCondition
    var hours: [Hour]
    /// Le premier jour est aujourd'hui, dans le fuseau de la ville.
    var days: [Day]
    var timeZone: TimeZone
    var readAt: Date

    static let maximumAge: TimeInterval = 3 * 3600
}

/// Code météo WMO, tel que documenté par Open-Meteo.
struct WeatherCondition: Equatable, Sendable {
    var code: Int
    var isDay = true

    var label: String {
        switch code {
        case 0: "Ciel dégagé"
        case 1: "Plutôt dégagé"
        case 2: "Partiellement nuageux"
        case 3: "Couvert"
        case 45, 48: "Brouillard"
        case 51, 53, 55: "Bruine"
        case 56, 57: "Bruine verglaçante"
        case 61: "Pluie faible"
        case 63: "Pluie"
        case 65: "Forte pluie"
        case 66, 67: "Pluie verglaçante"
        case 71: "Neige faible"
        case 73: "Neige"
        case 75: "Forte neige"
        case 77: "Neige en grains"
        case 80, 81: "Averses"
        case 82: "Fortes averses"
        case 85, 86: "Averses de neige"
        case 95: "Orage"
        case 96, 99: "Orage et grêle"
        default: "Conditions inconnues"
        }
    }

    var symbol: String {
        switch code {
        case 0, 1: isDay ? "sun.max" : "moon.stars"
        case 2: isDay ? "cloud.sun" : "cloud.moon"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51, 53, 55: "cloud.drizzle"
        case 56, 57, 66, 67: "cloud.sleet"
        case 61, 63, 80, 81: "cloud.rain"
        case 65, 82: "cloud.heavyrain"
        case 71, 73, 75, 77, 85, 86: "cloud.snow"
        case 95, 96, 99: "cloud.bolt.rain"
        default: "questionmark"
        }
    }
}

/// Un échec n'efface pas un relevé encore récent.
struct WeatherState: Equatable, Sendable {
    var place: WeatherPlace?
    var report: WeatherReport?
    var failure: String?
}
