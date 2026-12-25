import Foundation

struct MailSummary: Equatable, Sendable {
    struct Message: Equatable, Sendable {
        var subject: String
        var sender: String
        var date: Date?
        /// Conversation dans Gmail.
        var link: URL?
    }
    var unread: Int
    /// Derniers non lus, du plus récent au plus ancien.
    var messages: [Message] = []
    /// Dernier reçu, seulement s'il n'y a aucun non-lu. nil si la boîte de réception est vide.
    var latest: Message?
    var link: URL?
}

struct GmailLabel: Decodable, Sendable {
    var messagesUnread: Int?
}

struct GmailProfile: Decodable, Sendable {
    var emailAddress: String?
}

struct GmailMessageList: Decodable, Sendable {
    struct Item: Decodable, Sendable { var id: String }
    /// Absent quand la boîte est vide.
    var messages: [Item]?
}

struct GmailMessage: Decodable, Sendable {
    struct Header: Decodable, Sendable {
        var name: String
        var value: String
    }
    struct Payload: Decodable, Sendable { var headers: [Header]? }
    var threadId: String?
    /// Millisecondes depuis 1970, en texte.
    var internalDate: String?
    var payload: Payload?

    func summary(_ links: GoogleLinks?) -> MailSummary.Message {
        func header(_ name: String) -> String {
            payload?.headers?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return .init(subject: header("Subject"), sender: Self.displayName(header("From")),
                     date: internalDate.flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) },
                     link: links?.conversation(threadId))
    }

    /// `"Camille Martin" <camille@example.com>` → « Camille Martin ».
    static func displayName(_ from: String) -> String {
        guard let bracket = from.lastIndex(of: "<") else { return from }
        let name = from[..<bracket].trimmingCharacters(in: CharacterSet(charactersIn: "\"").union(.whitespaces))
        return name.isEmpty ? from[bracket...].trimmingCharacters(in: CharacterSet(charactersIn: "<>")) : name
    }
}

struct GmailClient: Sendable {
    private static let base = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me")!
    private static let messageCount = 5
    private static let parallelRequests = 3
    let session: GoogleSession

    func summary() async throws -> MailSummary {
        let label = try await session.get(Self.base.appending(path: "labels/INBOX"), as: GmailLabel.self)
        guard let unread = label.messagesUnread else { throw GoogleError.unreadableResponse }
        let links = GoogleLinks(account: await session.account())

        let messages = try await messages(["INBOX", "UNREAD"], limit: Self.messageCount, links)
        let latest = messages.isEmpty ? try await self.messages(["INBOX"], limit: 1, links).first : nil
        return MailSummary(unread: unread, messages: messages, latest: latest, link: links?.inbox)
    }

    private func messages(_ labels: [String], limit: Int, _ links: GoogleLinks?) async throws -> [MailSummary.Message] {
        // `labelIds` et non `q`, interdit avec le scope gmail.metadata.
        let list = try await session.get(
            Self.base.appending(path: "messages").appending(
                queryItems: labels.map { .init(name: "labelIds", value: $0) } + [.init(name: "maxResults", value: String(limit))]),
            as: GmailMessageList.self)
        var ids = (list.messages ?? []).prefix(limit).map(\.id)[...]
        return try await withThrowingTaskGroup(of: MailSummary.Message?.self) { group in
            func addNext() {
                guard let id = ids.popFirst() else { return }
                group.addTask { try await message(id, links) }
            }
            for _ in 0..<Self.parallelRequests { addNext() }
            var found: [MailSummary.Message] = []
            while let message = try await group.next() {
                if let message { found.append(message) }
                addNext()
            }
            return found.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        }
    }

    /// nil si le message a été supprimé depuis la liste.
    private func message(_ id: String, _ links: GoogleLinks?) async throws -> MailSummary.Message? {
        let url = Self.base.appending(path: "messages").appending(path: id).appending(queryItems: [
            .init(name: "format", value: "metadata"),
            .init(name: "metadataHeaders", value: "Subject"),
            .init(name: "metadataHeaders", value: "From"),
            .init(name: "fields", value: "threadId,internalDate,payload/headers"),
        ])
        do {
            return try await session.get(url, as: GmailMessage.self).summary(links)
        } catch GoogleError.server(status: 404, _) {
            return nil
        }
    }
}
