import SwiftUI

struct WeatherDetail: View {
    let state: WeatherState
    let actions: PanelActions

    var body: some View {
        if let report = state.report {
            HStack(spacing: 12) {
                Image(systemName: report.condition.symbol).font(.system(size: 26)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(Format.temperature(report.temperature)).font(Theme.drawerNumber)
                    Text(report.condition.label)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Ressenti \(Format.temperature(report.feelsLike))")
                    if let today = report.days.first { range(today) }
                }
                .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
            }
            HStack(spacing: 0) {
                ForEach(report.hours, id: \.date) { hour in
                    VStack(spacing: 4) {
                        Text(Format.hour(hour.date, report.timeZone)).foregroundStyle(Theme.secondary)
                        Image(systemName: hour.condition.symbol).font(.system(size: 13)).frame(height: 16)
                            .accessibilityLabel(hour.condition.label)
                        Text(Format.temperature(hour.temperature))
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .font(Theme.drawerDetail)
            VStack(spacing: 4) {
                ForEach(report.days.dropFirst(), id: \.date) { day in
                    HStack {
                        Text(Format.weekday(day.date, report.timeZone))
                        Spacer()
                        Image(systemName: day.condition.symbol).font(.system(size: 12)).accessibilityLabel(day.condition.label)
                        range(day).frame(width: 76, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(Theme.drawerDetail)
            if let failure = state.failure {
                DrawerNote("Relevé à \(Format.time(report.readAt)). \(failure)").font(Theme.drawerDetail)
            }
            // Attribution exigée par la licence d'Open-Meteo.
            HStack(spacing: 4) {
                Link("Données Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
                Text(verbatim: "·")
                Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
            .font(Theme.drawerDetail).foregroundStyle(Theme.secondary).buttonStyle(.plain)
        } else if state.place == nil {
            DrawerNote("Aucune ville choisie.")
            DrawerButton(title: "Choisir une ville", action: { actions.openSettings(.panels) })
        } else if let failure = state.failure {
            DrawerNote(failure)
            DrawerButton(title: "Réessayer", action: actions.refresh)
        } else {
            DrawerNote("Chargement…")
        }
    }

    private func range(_ day: WeatherReport.Day) -> some View {
        Text("\(Format.temperature(day.low)) / \(Format.temperature(day.high))").monospacedDigit()
            .accessibilityLabel("Minimum \(Format.temperature(day.low)), maximum \(Format.temperature(day.high))")
    }
}
