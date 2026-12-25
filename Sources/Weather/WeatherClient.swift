import Foundation

enum WeatherError: Error, Equatable {
    case network(String)
    case server(String)
    case unreadable

    var message: String {
        switch self {
        case .network(let detail): String(localized: "Réseau indisponible : \(detail)")
        case .server(let reason): String(localized: "Erreur Open-Meteo : \(reason)")
        case .unreadable: String(localized: "Réponse Open-Meteo illisible.")
        }
    }
}

private struct WeatherFailure: Decodable { var reason: String? }

/// Open-Meteo : sans clé, usage non commercial, données CC BY 4.0.
struct WeatherClient: Sendable {
    var send: HTTPSend = HTTP.send

    func search(_ name: String) async throws -> [WeatherPlace] {
        struct Reply: Decodable {
            struct Place: Decodable {
                var id: Int
                var name: String
                var latitude: Double
                var longitude: Double
                var admin1: String?
                var country: String?
            }
            /// Absent quand rien ne correspond.
            var results: [Place]?
        }
        let reply = try await get("https://geocoding-api.open-meteo.com/v1/search", [
            ("name", name), ("count", "6"), ("language", AppLanguage.isEnglish ? "en" : "fr"), ("format", "json"),
        ], as: Reply.self)
        return (reply.results ?? []).map {
            WeatherPlace(id: $0.id, name: $0.name, detail: [$0.admin1, $0.country].compactMap { $0 }.joined(separator: ", "),
                         latitude: $0.latitude, longitude: $0.longitude)
        }
    }

    func report(for place: WeatherPlace, now: Date = .now) async throws -> WeatherReport {
        struct Reply: Decodable {
            struct Current: Decodable {
                var temperature_2m: Double
                var apparent_temperature: Double
                var weather_code: Int
                var is_day: Int
            }
            struct Hourly: Decodable {
                var time: [Double]
                var temperature_2m: [Double]
                var weather_code: [Int]
                var is_day: [Int]
            }
            struct Daily: Decodable {
                var time: [Double]
                var weather_code: [Int]
                var temperature_2m_max: [Double]
                var temperature_2m_min: [Double]
            }
            var timezone: String
            var current: Current
            var hourly: Hourly
            var daily: Daily
        }
        // Deux décimales, soit environ 1 km : assez pour la météo, sans envoyer plus précis.
        func coordinate(_ value: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value) }
        let reply = try await get("https://api.open-meteo.com/v1/forecast", [
            ("latitude", coordinate(place.latitude)), ("longitude", coordinate(place.longitude)),
            ("current", "temperature_2m,apparent_temperature,weather_code,is_day"),
            ("hourly", "temperature_2m,weather_code,is_day"), ("forecast_hours", "6"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min"), ("forecast_days", "4"),
            ("timezone", "auto"), ("timeformat", "unixtime"),
        ], as: Reply.self)
        let (hourly, daily) = (reply.hourly, reply.daily)
        guard let timeZone = TimeZone(identifier: reply.timezone), !daily.time.isEmpty,
              Set([hourly.time.count, hourly.temperature_2m.count, hourly.weather_code.count, hourly.is_day.count]).count == 1,
              Set([daily.time.count, daily.weather_code.count, daily.temperature_2m_max.count, daily.temperature_2m_min.count]).count == 1
        else { throw WeatherError.unreadable }
        return WeatherReport(
            temperature: reply.current.temperature_2m, feelsLike: reply.current.apparent_temperature,
            condition: .init(code: reply.current.weather_code, isDay: reply.current.is_day == 1),
            hours: hourly.time.indices.map {
                .init(date: Date(timeIntervalSince1970: hourly.time[$0]), temperature: hourly.temperature_2m[$0],
                      condition: .init(code: hourly.weather_code[$0], isDay: hourly.is_day[$0] == 1))
            },
            days: daily.time.indices.map {
                .init(date: Date(timeIntervalSince1970: daily.time[$0]), low: daily.temperature_2m_min[$0],
                      high: daily.temperature_2m_max[$0], condition: .init(code: daily.weather_code[$0]))
            },
            timeZone: timeZone, readAt: now)
    }

    private func get<Value: Decodable>(_ address: String, _ items: [(String, String)], as type: Value.Type) async throws -> Value {
        var request = URLRequest(url: URL(string: "\(address)?\(HTTP.query(items))")!)
        request.timeoutInterval = 20
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) } catch { throw WeatherError.network(error.localizedDescription) }
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw WeatherError.server((try? JSONDecoder().decode(WeatherFailure.self, from: data))?.reason ?? String(localized: "sans détail"))
        }
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw WeatherError.unreadable }
        return value
    }
}
