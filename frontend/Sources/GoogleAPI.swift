import Foundation
import CryptoKit

@_silgen_name("BlantGoogleRequest")
private func blantGoogleRequest(_ input: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>
@_silgen_name("BlantFree")
private func blantFree(_ input: UnsafeMutablePointer<CChar>)
@_silgen_name("BlantPrepareVideo")
private func blantPrepareVideo(_ input: UnsafePointer<CChar>)
@_silgen_name("BlantCancelVideo")
private func blantCancelVideo(_ input: UnsafePointer<CChar>)

enum GoGoogle {
    struct Result: Decodable, Sendable {
        let status: Int
        let data: Data?
        let error: String?
        let unsent: Bool?
    }

    private static let queue = DispatchQueue(label: "blant.google", qos: .utility, attributes: .concurrent)

    static func send(url: URL, method: String, token: String, body: [String: Any]? = nil, items: String? = nil, batch: [URL]? = nil, form: [String: String]? = nil, videoFile: URL? = nil) async throws -> Result {
        var request: [String: Any] = ["url": url.absoluteString, "method": method, "token": token]
        request["body"] = body
        request["form"] = form
        request["items"] = items
        request["batch"] = batch?.map(\.absoluteString)
        request["videoFile"] = videoFile?.path
        let payload = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        guard let path = videoFile?.path else { return try await perform(payload) }
        path.withCString { blantPrepareVideo($0) }
        return try await withTaskCancellationHandler {
            let result = try await perform(payload)
            try Task.checkCancellation()
            return result
        } onCancel: {
            path.withCString { blantCancelVideo($0) }
        }
    }

    private static func perform(_ payload: String) async throws -> Result {
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Swift.Result {
                    let result = payload.withCString { blantGoogleRequest($0) }
                    defer { blantFree(result) }
                    return try JSONDecoder().decode(Result.self, from: Data(bytes: result, count: strlen(result)))
                })
            }
        }
    }
}

struct GoogleHTTPError: LocalizedError {
    let status: Int
    let message: String
    let reasons: [String]
    var errorDescription: String? { "Google API (\(status)): \(message)" }
    var throttled: Bool {
        status == 429 || (status == 403 && reasons.contains { ["rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded"].contains($0) })
    }
}

struct GoogleBeforeSend: LocalizedError {
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}

actor GoogleAPI {
    private let authorize: @Sendable (Bool) async throws -> String
    private let transport: URLSession?

    init(auth: GoogleAuth, session: UUID) {
        authorize = { force in try await auth.accessToken(for: session, force: force) }
        transport = nil
    }

    init(transport: URLSession, authorize: @escaping @Sendable (Bool) async throws -> String) {
        self.transport = transport
        self.authorize = authorize
    }
    func request(_ base: String, query: [String: String] = [:], method: String = "GET", body: [String: Any]? = nil, retry: Bool = true, items: String? = nil, batch: [URL]? = nil) async throws -> Data {
        guard let u = URL(string: base), u.scheme == "https", ["www.googleapis.com", "gmail.googleapis.com", "photospicker.googleapis.com"].contains(u.host ?? "") else { throw BriefError.message("Недопустимый адрес API.") }
        var components = URLComponents(url: u, resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        let token: String
        do {
            try Task.checkCancellation()
            token = try await authorize(!retry)
            try Task.checkCancellation()
        } catch { throw GoogleBeforeSend(underlying: error) }

        let data: Data
        let status: Int
        if let transport {
            var req = URLRequest(url: components.url!)
            req.httpMethod = method
            req.timeoutInterval = 30
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let body {
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let response = try await transport.data(for: req)
            data = response.0
            status = (response.1 as? HTTPURLResponse)?.statusCode ?? 0
        } else {
            let response = try await GoGoogle.send(url: components.url!, method: method, token: token, body: body, items: items, batch: batch)
            if let error = response.error {
                if response.unsent == true { throw GoogleBeforeSend(underlying: BriefError.message(error)) }
                throw URLError(.networkConnectionLost, userInfo: [NSLocalizedDescriptionKey: error])
            }
            data = response.data ?? Data()
            status = response.status
        }
        if status == 401 && retry { return try await request(base, query: query, method: method, body: body, retry: false, items: items, batch: batch) }
        guard (200..<300).contains(status) else {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let details = object?["error"] as? [String: Any]
            let reasons = (details?["errors"] as? [[String: Any]])?.compactMap { $0["reason"] as? String } ?? []
            throw GoogleHTTPError(status: status, message: details?["message"] as? String ?? "Не удалось выполнить запрос.", reasons: reasons)
        }
        return data
    }
    func pages<T: Decodable>(_ base: String, key: String = "items", query: [String: String] = [:], as type: T.Type) async throws -> [T] {
        if transport == nil {
            return try JSONDecoder().decode([T].self, from: await request(base, query: query, items: key))
        }
        var all: [T] = []; var next: String?; var visited: Set<String> = []
        repeat {
            var q = query; q["pageToken"] = next
            let data = try await request(base, query: q)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            if let items = object[key] as? [[String: Any]] { all += try JSONDecoder().decode([T].self, from: JSONSerialization.data(withJSONObject: items)) }
            next = object["nextPageToken"] as? String
            if let token = next { guard visited.insert(token).inserted else { throw BriefError.message("Google повторил страницу данных. Обновите ещё раз.") } }
        } while next != nil
        return all
    }
    private func listPages<T: Decodable>(_ urls: [String], query: [String: String], as type: T.Type) async throws -> [[T]] {
        if urls.isEmpty { return [] }
        if transport != nil {
            var result: [[T]] = []
            for url in urls { result.append(try await pages(url, query: query, as: type)) }
            return result
        }
        let targets = urls.compactMap { url -> URL? in
            var parts = URLComponents(string: url)
            parts?.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            return parts?.url
        }
        guard targets.count == urls.count, let first = urls.first else { throw BriefError.message("Некорректный адрес списка.") }
        let data = try await request(first, items: "items", batch: targets)
        let result = try JSONDecoder().decode([[T]].self, from: data)
        guard result.count == urls.count else { throw BriefError.message("Google вернул неполные данные.") }
        return result
    }

    func taskLists() async throws -> [TaskList] { try await pages("https://www.googleapis.com/tasks/v1/users/@me/lists", query: ["maxResults": "100"], as: TaskList.self) }
    func tasks(_ lists: [TaskList]) async throws -> [BriefTask] {
        let pages = try await listPages(lists.map { "https://www.googleapis.com/tasks/v1/lists/\(escapedPath($0.id))/tasks" },
                                        query: ["maxResults": "100", "showCompleted": "true", "showHidden": "true", "showDeleted": "false"], as: BriefTask.self)
        return zip(lists, pages).flatMap { list, tasks in
            tasks.map { task in var task = task; task.listID = list.id; return task }
        }
    }
    func calendars() async throws -> [CalendarInfo] { try await pages("https://www.googleapis.com/calendar/v3/users/me/calendarList", as: CalendarInfo.self) }
    func events(_ calendars: [CalendarInfo], from: Date, to: Date) async throws -> [BriefEvent] {
        let pages = try await listPages(calendars.map { "https://www.googleapis.com/calendar/v3/calendars/\(escapedPath($0.id))/events" },
                                        query: ["singleEvents": "true", "orderBy": "startTime", "maxResults": "2500", "timeMin": Dates.iso(from), "timeMax": Dates.iso(to), "fields": "nextPageToken,items(id,summary,description,location,start,end)"], as: BriefEvent.self)
        return zip(calendars, pages).flatMap { calendar, events in
            events.map { event in var event = event; event.calendarID = calendar.id; return (event.startDate, event) }
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
    func inbox(query: String = "", page: String? = nil) async throws -> ([BriefMail], String?) {
        var q = ["maxResults": "30", "q": query.isEmpty ? "in:inbox" : query]
        q["pageToken"] = page
        let data = try await request("https://gmail.googleapis.com/gmail/v1/users/me/messages", query: q)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let ids = (object["messages"] as? [[String: String]] ?? []).compactMap { $0["id"] }
        let messages = try await withThrowingTaskGroup(of: [BriefMail].self) { group in
            let workers = min(8, ids.count)
            for offset in 0..<workers {
                group.addTask {
                    var values: [BriefMail] = []
                    for index in stride(from: offset, to: ids.count, by: workers) {
                        do { values.append(try await self.message(ids[index], full: false)) }
                        catch let error as GoogleHTTPError where error.status == 404 { continue }
                    }
                    return values
                }
            }
            var values: [BriefMail] = []
            for try await entries in group { values += entries }
            return values
        }
        return (messages.sorted { $0.date > $1.date }, object["nextPageToken"] as? String)
    }
    func message(_ id: String, full: Bool = true) async throws -> BriefMail {
        var query = ["format": full ? "full" : "metadata"]
        if !full { query["fields"] = "id,snippet,internalDate,labelIds,payload(headers)" }
        let data = try await request("https://gmail.googleapis.com/gmail/v1/users/me/messages/\(escapedPath(id))", query: query)
        return try JSONDecoder().decode(BriefMail.self, from: data)
    }
    func markRead(_ id: String) async throws { _ = try await request("https://gmail.googleapis.com/gmail/v1/users/me/messages/\(escapedPath(id))/modify", method: "POST", body: ["removeLabelIds": ["UNREAD"]]) }
    struct MailProfile: Decodable { let emailAddress: String; let historyId: String? }

    func mailProfile() async throws -> MailProfile {
        let data = try await request("https://gmail.googleapis.com/gmail/v1/users/me/profile")
        return try JSONDecoder().decode(MailProfile.self, from: data)
    }

    func accountKey() async throws -> String {
        let email = try await mailProfile().emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { throw BriefError.message("Не удалось определить аккаунт Google.") }
        return SHA256.hash(data: Data(email.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func sendTask(_ change: GoogleChange) async throws -> BriefTask {
        guard let task = change.task else { throw GoogleBeforeSend(underlying: BriefError.message("В очереди нет данных задачи.")) }
        let isNew = change.kind == .createTask
        let fields = change.fields
        var body: [String: Any] = [:]
        if isNew || fields.contains("title") { body["title"] = task.title }
        if isNew || fields.contains("notes") { body["notes"] = task.notes ?? "" }
        if (!isNew && fields.contains("due")) || (isNew && task.due != nil) { body["due"] = task.due.map { $0 as Any } ?? NSNull() }
        if isNew || fields.contains("status") {
            body["status"] = task.status ?? "needsAction"
            if !isNew && !task.isDone { body["completed"] = NSNull() }
        }
        let root = "https://www.googleapis.com/tasks/v1/lists/\(escapedPath(change.collection))/tasks"
        let target = root + (isNew ? "" : "/\(escapedPath(change.itemID))")
        let query = isNew ? task.parent.map { ["parent": $0] } ?? [:] : [:]
        let data = try await request(target, query: query, method: isNew ? "POST" : body.isEmpty ? "GET" : "PATCH", body: body.isEmpty ? nil : body)
        var saved = try JSONDecoder().decode(BriefTask.self, from: data)
        saved.listID = change.collection
        return saved
    }

    func sendEvent(_ change: GoogleChange) async throws -> BriefEvent {
        guard let event = change.event else { throw GoogleBeforeSend(underlying: BriefError.message("В очереди нет данных события.")) }
        let isNew = change.kind == .createEvent
        let fields = change.fields
        let encoder = JSONEncoder()
        var body: [String: Any] = [:]
        if isNew { body["id"] = change.itemID }
        if isNew || fields.contains("summary") { body["summary"] = event.title }
        if isNew || fields.contains("description") { body["description"] = event.description ?? "" }
        if isNew || fields.contains("location") { body["location"] = event.location ?? "" }
        if isNew || fields.contains("start") { body["start"] = try JSONSerialization.jsonObject(with: encoder.encode(event.start)) }
        if isNew || fields.contains("end") { body["end"] = try JSONSerialization.jsonObject(with: encoder.encode(event.end)) }
        let root = "https://www.googleapis.com/calendar/v3/calendars/\(escapedPath(change.collection))/events"
        let target = root + "/\(escapedPath(change.itemID))"
        let data: Data
        do {
            data = try await request(isNew ? root : target, method: isNew ? "POST" : "PATCH", body: body)
        } catch let error as GoogleHTTPError where isNew && error.status == 409 {
            data = try await request(target)
        }
        var saved = try JSONDecoder().decode(BriefEvent.self, from: data)
        saved.calendarID = change.collection
        return saved
    }
}
