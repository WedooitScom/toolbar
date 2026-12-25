import Foundation

enum Format {
    /// Deux lettres au plus.
    static func initials(_ name: String) -> String {
        name.split { !$0.isLetter && !$0.isNumber }.prefix(2).compactMap(\.first).map { $0.uppercased() }.joined()
    }

    /// Celle de la langue affichée : français hors de l'app (tests).
    static let locale = AppLanguage.locale

    /// 1 234 567 → « 1,23 M ».
    static func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(locale))
    }

    static func full(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// 0,732 → « 73 % ». Une part infime n'est pas arrondie à zéro.
    static func percent(_ share: Double?) -> String {
        guard let share else { return "—" }
        if share > 0, share < 0.01 { return String(localized: "< 1\u{202F}%") }
        return String(localized: "\(Int((share * 100).rounded()))\u{202F}%")
    }

    /// « dans 3 h 47 », « dans 2 j 1 h », « dans 12 min ».
    static func delay(until date: Date, from now: Date) -> String {
        let minutes = max(Int((date.timeIntervalSince(now) / 60).rounded(.up)), 1)
        let (days, hours) = (minutes / 1440, minutes % 1440 / 60)
        if days > 0 { return hours > 0 ? String(localized: "dans \(days) j \(hours) h") : String(localized: "dans \(days) j") }
        if hours > 0 { return String(localized: "dans \(hours) h \(String(format: "%02d", minutes % 60))") }
        return String(localized: "dans \(minutes) min")
    }

    /// « à l’instant », « il y a 12 min », « il y a 3 h », « il y a 2 j ».
    static func ago(_ date: Date, from now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return String(localized: "à l’instant") }
        if minutes < 60 { return String(localized: "il y a \(minutes) min") }
        let hours = minutes / 60
        if hours < 24 { return String(localized: "il y a \(hours) h") }
        return String(localized: "il y a \(hours / 24) j")
    }

    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        date.formatted(style(calendar).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// « Aujourd’hui à 14:30 », « Demain, toute la journée », « lun. 21 déc. à 09:00 ».
    static func when(_ event: AgendaEvent, now: Date = .now, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: event.start)).day
        let day = switch days {
        case 0: String(localized: "Aujourd’hui")
        case 1: String(localized: "Demain")
        default: event.start.formatted(style(calendar).weekday(.abbreviated).day().month(.abbreviated))
        }
        return event.isAllDay ? String(localized: "\(day), toute la journée") : String(localized: "\(day) à \(time(event.start, calendar: calendar))")
    }

    /// Sous la jauge : l'heure pour aujourd'hui, sinon le jour (une heure seule laisserait croire à aujourd'hui).
    static func shortWhen(_ event: AgendaEvent, now: Date = .now, calendar: Calendar = .current) -> String {
        if !calendar.isDate(event.start, inSameDayAs: now) {
            return event.start.formatted(style(calendar).weekday(.abbreviated).day())
        }
        return event.isAllDay ? String(localized: "Jour") : time(event.start, calendar: calendar)
    }

    /// Échéance d'une tâche : « Aujourd’hui 14:30 », « Hier », « Demain », « lun. 21 déc. ».
    static func due(_ task: TaskItem, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let due = task.due else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day
        let day = switch days {
        case 0: String(localized: "Aujourd’hui")
        case 1: String(localized: "Demain")
        case -1: String(localized: "Hier")
        default: due.formatted(style(calendar).weekday(.abbreviated).day().month(.abbreviated))
        }
        return task.dueHasTime ? "\(day) \(time(due, calendar: calendar))" : day
    }

    /// Réception d'un mail : « 14:05 », « hier », « 12 déc. », « 12 déc. 2025 ».
    static func received(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day
        if days == 0 { return time(date, calendar: calendar) }
        if days == 1 { return String(localized: "hier") }
        let style = style(calendar).day().month(.abbreviated)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    /// « −3° », arrondi au degré.
    static func temperature(_ value: Double) -> String {
        let degrees = Int(value.rounded())
        return degrees < 0 ? "−\(-degrees)°" : "\(degrees)°"
    }

    static func hour(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return String(localized: "\(calendar.component(.hour, from: date)) h")
    }

    static func weekday(_ date: Date, _ timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return date.formatted(style(calendar).weekday(.wide)).capitalized(with: locale)
    }

    private static func style(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}
