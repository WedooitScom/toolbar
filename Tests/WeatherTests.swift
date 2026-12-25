import Foundation
import Testing
@testable import ToolbarKit

private func reply(_ status: Int, _ body: String, _ check: @escaping @Sendable (URL) -> Void = { _ in }) -> WeatherClient {
    WeatherClient { request in
        check(request.url!)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

struct WeatherTests {
    private let place = WeatherPlace(id: 1, name: "Test", detail: "", latitude: 48.85341, longitude: -2.3488)
    /// Forme réelle de la réponse, valeurs fictives.
    private let forecast = #"""
        {"latitude":48.85,"timezone":"Europe/Paris","current":{"time":1797706800,"interval":900,"temperature_2m":10.4,
        "apparent_temperature":6.7,"weather_code":3,"is_day":0},"hourly":{"time":[1797706800,1797710400],
        "temperature_2m":[10.4,-0.6],"weather_code":[3,61],"is_day":[0,1]},"daily":{"time":[1797634800,1797721200],
        "weather_code":[80,0],"temperature_2m_max":[12.0,9.5],"temperature_2m_min":[8.3,-2.5]}}
        """#

    @Test func readsForecast() async throws {
        let report = try await reply(200, forecast) { url in
            let items = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
            #expect(url.host() == "api.open-meteo.com" && url.scheme == "https")
            #expect(items["latitude"] == "48.85" && items["longitude"] == "-2.35")
            #expect(items["current"] == "temperature_2m,apparent_temperature,weather_code,is_day")
            #expect(items["timezone"] == "auto" && items["timeformat"] == "unixtime")
        }.report(for: place)
        #expect(report.temperature == 10.4)
        #expect(report.feelsLike == 6.7)
        #expect(report.condition == .init(code: 3, isDay: false))
        #expect(report.hours.map(\.condition.code) == [3, 61])
        #expect(report.days[1] == .init(date: Date(timeIntervalSince1970: 1_797_721_200), low: -2.5, high: 9.5, condition: .init(code: 0)))
        #expect(Format.weekday(report.days[0].date, report.timeZone) == "Samedi")
        #expect(Format.hour(report.hours[0].date, report.timeZone) == "20 h")
        #expect(Format.temperature(report.hours[1].temperature) == "−1°")
        #expect(Format.temperature(-0.4) == "0°")
    }

    @Test func errorsAreExplained() async {
        await #expect(throws: WeatherError.server("Latitude invalide")) {
            try await reply(400, #"{"reason":"Latitude invalide","error":true}"#).report(for: place)
        }
        await #expect(throws: WeatherError.unreadable) { try await reply(200, "{}").report(for: place) }
        // Séries de longueurs différentes : rien n'est deviné.
        let uneven = reply(200, forecast.replacingOccurrences(of: "[80,0]", with: "[80]"))
        await #expect(throws: WeatherError.unreadable) { try await uneven.report(for: place) }
        let offline = WeatherClient(send: { _ in throw URLError(.notConnectedToInternet) })
        await #expect(throws: WeatherError.self) { try await offline.report(for: place) }
    }

    @Test func searchesPlaces() async throws {
        let found = try await reply(200, #"{"results":[{"id":7,"name":"Été","latitude":1.5,"longitude":2,"admin1":"Nord","country":"Pays"}]}"#) {
            #expect($0.absoluteString.contains("name=%C3%89t%C3%A9%20%26%20co"))
        }.search("Été & co")
        #expect(found == [WeatherPlace(id: 7, name: "Été", detail: "Nord, Pays", latitude: 1.5, longitude: 2)])
        #expect(try await reply(200, #"{"generationtime_ms":0.04}"#).search("zzz").isEmpty)
    }

    @Test func everyDocumentedCodeHasALabel() {
        for code in [0, 1, 2, 3, 45, 48, 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 99] {
            #expect(WeatherCondition(code: code).label != "Conditions inconnues")
            #expect(WeatherCondition(code: code).symbol != "questionmark")
        }
        #expect(WeatherCondition(code: 12).label == "Conditions inconnues")
    }
}
