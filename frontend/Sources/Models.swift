import Foundation

struct TaskList: Codable, Equatable, Identifiable { var id: String; var title: String }
struct BriefTask: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var notes: String?
    var status: String?
    var due: String?
    var parent: String?
    var listID: String = ""
    enum CodingKeys: String, CodingKey { case id, title, notes, status, due, parent }
    var isDone: Bool { status == "completed" }
    var dueDate: Date? { due.flatMap { Dates.day(String($0.prefix(10))) } }
    var scheduleKey: String { listID + "/" + id }
}
struct CalendarInfo: Codable, Equatable, Identifiable {
    var id: String; var summary: String; var accessRole: String?; var primary: Bool?
    var writable: Bool { ["owner", "writer"].contains(accessRole ?? "") }
}
struct EventTime: Codable, Equatable { var dateTime: String?; var date: String?; var timeZone: String? }
struct BriefEvent: Codable, Equatable, Identifiable {
    var id: String; var summary: String?; var description: String?; var location: String?
    var start: EventTime; var end: EventTime; var calendarID: String = ""
    enum CodingKeys: String, CodingKey { case id, summary, description, location, start, end }
    var startDate: Date { start.dateTime.flatMap(Dates.parse) ?? start.date.flatMap(Dates.day) ?? .distantPast }
    var endDate: Date { end.dateTime.flatMap(Dates.parse) ?? end.date.flatMap(Dates.day) ?? startDate }
    var isAllDay: Bool { start.date != nil }
    var title: String { summary ?? "Без названия" }
}
struct MailHeader: Codable, Equatable { var name: String; var value: String }
struct MailBody: Codable, Equatable { var data: String?; var attachmentId: String? }
struct MailPart: Codable, Equatable {
    var mimeType: String?; var filename: String?; var headers: [MailHeader]?; var body: MailBody?; var parts: [MailPart]?
    func header(_ name: String) -> String { headers?.first { $0.name.lowercased() == name.lowercased() }?.value ?? "" }
    func bodyText(preferred: String) -> String? {
        if mimeType == preferred, let data = body?.data, let decoded = Data(base64URL: data), let s = String(data: decoded, encoding: .utf8) { return s }
        return parts?.compactMap { $0.bodyText(preferred: preferred) }.first
    }
    var readablePlainText: String? {
        guard var text = bodyText(preferred: "text/plain") else { return nil }
        for entity in ["&zwnj;", "&zwj;", "&#8204;", "&#8205;", "&#x200c;", "&#x200d;"] {
            text = text.replacingOccurrences(of: entity, with: "", options: .caseInsensitive)
        }
        return text
    }
    var attachments: [String] { (filename.flatMap { $0.isEmpty ? nil : [$0] } ?? []) + (parts ?? []).flatMap(\.attachments) }
}
struct BriefMail: Codable, Equatable, Identifiable {
    var id: String; var snippet: String?; var internalDate: String?; var labelIds: [String]?; var payload: MailPart?
    var subject: String { let s = payload?.header("Subject") ?? ""; return s.isEmpty ? "Без темы" : s }
    var sender: String { payload?.header("From") ?? "" }
    var unread: Bool { labelIds?.contains("UNREAD") == true }
    var date: Date { Date(timeIntervalSince1970: (Double(internalDate ?? "0") ?? 0) / 1000) }
}
struct Cache: Codable {
    var lists: [TaskList]; var tasks: [BriefTask]; var calendars: [CalendarInfo]; var events: [BriefEvent]; var mail: [BriefMail]; var syncedAt: Date?; var taskParents: [String: String]?; var eventParents: [String: String]?
}
struct ChatMessage: Identifiable { let id = UUID(); var text: String; var isUser: Bool }
struct AssistantAction: Codable, Equatable {
    var kind: String; var title: String; var notes: String; var date: String; var end: String; var targetID: String; var reply: String
    static func reply(_ text: String) -> Self { .init(kind: "reply", title: "", notes: "", date: "", end: "", targetID: "", reply: text) }
}
enum BriefError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}
enum Dates {
    private static let dateLock = NSLock()
    private static let isoFormatter = ISO8601DateFormatter()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    static func parse(_ s: String) -> Date? {
        dateLock.lock()
        defer { dateLock.unlock() }
        return fractionalFormatter.date(from: s) ?? isoFormatter.date(from: s)
    }
    static func iso(_ d: Date) -> String {
        dateLock.lock()
        defer { dateLock.unlock() }
        return isoFormatter.string(from: d)
    }
    static func day(_ s: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        guard let d = f.date(from: s), f.string(from: d) == s else { return nil }; return d
    }
    static func dayString(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }
    static func label(_ d: Date, _ format: String = "d MMMM") -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: UserDefaults.standard.string(forKey: "appLanguage") == "en" ? "en_US" : "ru_RU"); f.dateFormat = format; return f.string(from: d)
    }
    static func taskDue(_ d: Date) -> String { dayString(d) + "T00:00:00.000Z" }
}
extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(base64URL: String) {
        var s = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4); self.init(base64Encoded: s)
    }
}
func escapedPath(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
