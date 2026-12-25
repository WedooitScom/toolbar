import Foundation

struct AgendaEvent: Equatable, Sendable {
    var title: String
    var start: Date
    /// Fin exclusive.
    var end: Date
    var isAllDay: Bool
    /// Page de l'événement dans Google Agenda.
    var link: URL?
    /// Visioconférence.
    var meeting: URL?
    /// Identifiant Google, pour les rappels.
    var id: String?
}

struct AgendaSummary: Equatable, Sendable {
    /// Événement horaire en cours, ou à défaut événement sur la journée en cours.
    var current: AgendaEvent?
    /// Prochains événements, du plus proche au plus lointain.
    var upcoming: [AgendaEvent] = []
    var link: URL?
    /// Événements horaires pas encore terminés, sans limite de nombre : candidats aux rappels.
    var timed: [AgendaEvent] = []

    var next: AgendaEvent? { upcoming.first }

    init(current: AgendaEvent? = nil, upcoming: [AgendaEvent] = [], link: URL? = nil, timed: [AgendaEvent] = []) {
        (self.current, self.upcoming, self.link, self.timed) = (current, upcoming, link, timed)
    }

    init(events: [AgendaEvent], now: Date, link: URL? = nil) {
        self.link = link
        timed = events.filter { !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }
        let ongoing = events.filter { $0.start <= now && $0.end > now }
        current = ongoing.last { !$0.isAllDay } ?? ongoing.first
        upcoming = Array(events.filter { $0.start > now }.sorted { $0.start < $1.start }.prefix(5))
    }
}

struct CalendarEventList: Decodable, Sendable {
    struct Moment: Decodable, Sendable {
        var date: String?
        var dateTime: String?
    }
    struct Attendee: Decodable, Sendable {
        enum CodingKeys: String, CodingKey {
            case isSelf = "self"
            case responseStatus
        }
        var isSelf: Bool?
        var responseStatus: String?
    }
    struct Conference: Decodable, Sendable {
        struct EntryPoint: Decodable, Sendable {
            var entryPointType: String?
            var uri: String?
        }
        var entryPoints: [EntryPoint]?
    }
    struct Item: Decodable, Sendable {
        var id: String?
        var status: String?
        var summary: String?
        var eventType: String?
        var start: Moment?
        var end: Moment?
        var attendees: [Attendee]?
        var htmlLink: String?
        var hangoutLink: String?
        var conferenceData: Conference?
    }
    var items: [Item]?

    /// Écarte les événements annulés, déclinés, et les lieux de travail, qui ne sont pas des rendez-vous.
    func events(calendar: Calendar, links: GoogleLinks? = nil) -> [AgendaEvent] {
        (items ?? []).compactMap { item in
            guard item.status != "cancelled", item.eventType != "workingLocation",
                  !(item.attendees ?? []).contains(where: { $0.isSelf == true && $0.responseStatus == "declined" }),
                  let start = item.start.flatMap({ Self.date($0, calendar) }),
                  let end = item.end.flatMap({ Self.date($0, calendar) }) else { return nil }
            let video = (item.conferenceData?.entryPoints ?? []).filter { $0.entryPointType == "video" }.map(\.uri)
            let title = item.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return AgendaEvent(title: title, start: start, end: end, isAllDay: item.start?.date != nil, link: links?.event(item.htmlLink),
                               meeting: GoogleLinks.meeting([item.hangoutLink] + video, links: links), id: item.id)
        }
    }

    private static func date(_ moment: Moment, _ calendar: Calendar) -> Date? {
        if let text = moment.dateTime { return UsageLineParser.date(text) }
        // Une date sans heure désigne un jour local, pas minuit UTC.
        guard let parts = moment.date?.split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

struct CalendarClient: Sendable {
    let session: GoogleSession

    func summary(now: Date = .now, calendar: Calendar = .current) async throws -> AgendaSummary {
        // `timeMin` porte sur la fin des événements : ceux en cours sont donc inclus.
        let url = URL(string: "https://www.googleapis.com/calendar/v3/calendars/primary/events")!.appending(queryItems: [
            .init(name: "timeMin", value: now.formatted(.iso8601)),
            .init(name: "singleEvents", value: "true"),
            .init(name: "orderBy", value: "startTime"),
            .init(name: "maxResults", value: "50"),
            .init(name: "fields", value: "items(id,status,summary,eventType,start,end,attendees(self,responseStatus),"
                + "htmlLink,hangoutLink,conferenceData(entryPoints(entryPointType,uri)))"),
        ])
        let list = try await session.get(url, as: CalendarEventList.self)
        let links = GoogleLinks(account: await session.account())
        return AgendaSummary(events: list.events(calendar: calendar, links: links), now: now, link: links?.agenda)
    }
}
