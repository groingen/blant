import Foundation

@_silgen_name("BlantWriteSnapshot")
private func blantWriteSnapshot(_ path: UnsafePointer<CChar>, _ data: UnsafeRawPointer?, _ count: Int32) -> UnsafeMutablePointer<CChar>?
@_silgen_name("BlantFree")
private func blantFreeSnapshotError(_ input: UnsafeMutablePointer<CChar>)

@_silgen_name("BlantOutboxDecision")
private func blantOutboxDecision(_ value: UnsafePointer<CChar>) -> Int32

private struct OutboxDecision: Encodable {
    let action: String
    let entries: [GoogleChange]
    var change: GoogleChange? = nil
    var tasks = false
    var now: Double = 0

    func run() -> Int {
        guard let data = try? JSONEncoder().encode(self) else { return -2 }
        return Int(String(decoding: data, as: UTF8.self).withCString { blantOutboxDecision($0) })
    }
}

enum SyncFeed: Hashable { case tasks, calendar, mail }

struct GoogleChange: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case createTask, editTask, taskStatus, createEvent, editEvent }
    enum Delivery: String, Codable { case queued, sending, uncertain, blocked }

    let id: UUID
    let kind: Kind
    var collection: String
    var itemID: String
    var task: BriefTask?
    var event: BriefEvent?
    var fields: Set<String>
    var updateTime: Bool = false
    var time: String?
    var delivery: Delivery = .queued
    var failure: String?
    var attempts = 0
    var retryAt: Date?

    var feed: SyncFeed { task == nil ? .calendar : .tasks }
    var title: String { task?.title ?? event?.title ?? "" }
    var needsReview: Bool { delivery == .uncertain || delivery == .blocked }
    var key: String { collection + "/" + itemID }
    static let localTaskPrefix = "briefing-local-"

    static func task(_ value: BriefTask, isNew: Bool, fields: Set<String>, updateTime: Bool = false, time: String? = nil, id: UUID = UUID()) -> Self {
        var value = value
        if isNew { value.id = localTaskPrefix + id.uuidString }
        return .init(id: id, kind: isNew ? .createTask : fields == ["status"] ? .taskStatus : .editTask, collection: value.listID,
                     itemID: value.id, task: value, fields: fields, updateTime: updateTime, time: time)
    }
    static func event(_ value: BriefEvent, isNew: Bool, fields: Set<String>) -> Self {
        let id = UUID()
        var value = value
        if isNew { value.id = id.uuidString.lowercased().replacingOccurrences(of: "-", with: "") }
        return .init(id: id, kind: isNew ? .createEvent : .editEvent, collection: value.calendarID, itemID: value.id, event: value, fields: fields)
    }

    func failureStatus(for error: Error) -> Delivery {
        if error is GoogleBeforeSend { return .queued }
        if let url = error as? URLError,
           [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost].contains(url.code) { return .queued }
        if let http = error as? GoogleHTTPError {
            if http.throttled || http.status == 401 { return .queued }
            if (400..<500).contains(http.status) && http.status != 408 { return .blocked }
        }
        if kind == .createTask { return .uncertain }
        if error is URLError || (error as? GoogleHTTPError).map({ $0.status == 408 || $0.status >= 500 }) == true { return .queued }
        return .blocked
    }

    func apply(to tasks: inout [BriefTask]) {
        guard var value = task else { return }
        value.listID = collection
        if let index = tasks.firstIndex(where: { $0.listID == collection && $0.id == itemID }) {
            if kind == .createTask { tasks[index] = value; return }
            if fields.contains("title") { tasks[index].title = value.title }
            if fields.contains("notes") { tasks[index].notes = value.notes }
            if fields.contains("due") { tasks[index].due = value.due }
            if fields.contains("status") { tasks[index].status = value.status }
        } else if kind == .createTask {
            tasks.append(value)
        }
    }

    func apply(to events: inout [BriefEvent]) {
        guard var value = event else { return }
        value.calendarID = collection
        if let index = events.firstIndex(where: { $0.calendarID == collection && $0.id == itemID }) {
            if kind == .createEvent { return }
            if fields.contains("summary") { events[index].summary = value.summary }
            if fields.contains("description") { events[index].description = value.description }
            if fields.contains("location") { events[index].location = value.location }
            if fields.contains("start") { events[index].start = value.start }
            if fields.contains("end") { events[index].end = value.end }
        } else if kind == .createEvent {
            events.append(value)
        }
    }
}

struct CalendarWindow: Codable {
    var from: Date
    var to: Date
    var events: [BriefEvent]
    var parents: [String]
    var fetchedAt: Date?

    init(from: Date, to: Date, events: [BriefEvent], fetchedAt: Date? = nil) {
        self.from = from; self.to = to; self.events = events; parents = events.map(\.calendarID)
        self.fetchedAt = fetchedAt
    }

    var restoredEvents: [BriefEvent] {
        zip(events, parents).map { event, calendar in var event = event; event.calendarID = calendar; return event }
    }
}

struct GoogleSyncState: Codable {
    var lists: [TaskList] = []
    var tasks: [BriefTask] = []
    var taskParents: [String] = []
    var calendars: [CalendarInfo] = []
    var windows: [CalendarWindow] = []
    var mail: [BriefMail] = []
    var changes: [GoogleChange] = []
    var times: [String: String] = [:]
    var syncedAt: Date?
    var revision = 0
    var taskAliases: [String: String] = [:]
    var taskVersion = 0
    var eventVersion = 0

    var remoteTasks: [BriefTask] {
        zip(tasks, taskParents).map { task, list in var task = task; task.listID = list; return task }
    }

    mutating func replaceTasks(_ values: [BriefTask]) {
        tasks = values
        taskParents = values.map(\.listID)
    }

    var displayedTasks: [BriefTask] {
        var result = remoteTasks
        for change in changes { change.apply(to: &result) }
        return result
    }

    func calendarWindow(covering range: DateInterval) -> CalendarWindow? {
        windows.first { $0.from == range.start && $0.to == range.end }
            ?? windows.first { $0.from <= range.start && $0.to >= range.end }
    }

    mutating func cacheCalendarMonth(_ month: CalendarWindow, keeping protected: Set<Date>) {
        windows.removeAll { $0.from == month.from && $0.to == month.to }
        windows.insert(month, at: 0)
        for index in windows.indices.reversed() where index >= 6 && !protected.contains(windows[index].from) {
            windows.remove(at: index)
        }
    }

    func events(in ranges: [DateInterval]) -> [BriefEvent] {
        var seen: Set<String> = []
        var result = ranges.flatMap { range -> [BriefEvent] in
            guard let window = calendarWindow(covering: range) else { return [] }
            let events = window.restoredEvents
            if window.from == range.start && window.to == range.end { return events }
            return events.filter { $0.startDate < range.end && $0.endDate > range.start }
        }.filter { seen.insert($0.calendarID + "/" + $0.id).inserted }
        for change in changes { change.apply(to: &result) }
        return result
    }

    var displayedTimes: [String: String] {
        var result = times
        for change in changes where change.updateTime { result[change.key] = change.time }
        return result
    }

    mutating func enqueue(_ change: GoogleChange) {
        if !changes.isEmpty && change.kind == .taskStatus,
           OutboxDecision(action: "enqueue", entries: changes, change: change).run() == 0 { return }
        changes.append(change)
    }

    func next(_ feed: SyncFeed, now: Date = Date()) -> GoogleChange? {
        guard !changes.isEmpty, feed != .mail else { return nil }
        let index = OutboxDecision(action: "next", entries: changes, tasks: feed == .tasks, now: now.timeIntervalSinceReferenceDate).run()
        return changes.indices.contains(index) ? changes[index] : nil
    }

    mutating func confirm(_ change: GoogleChange, task: BriefTask? = nil, event: BriefEvent? = nil) {
        if let task {
            taskVersion += 1
            var values = remoteTasks
            values.removeAll { $0.listID == task.listID && $0.id == task.id }
            values.append(task)
            replaceTasks(values)
            if change.itemID != task.id {
                taskAliases[change.key] = task.id
                for index in changes.indices where changes[index].feed == .tasks && changes[index].collection == change.collection {
                    if changes[index].itemID == change.itemID {
                        changes[index].itemID = task.id; changes[index].task?.id = task.id
                    }
                    if changes[index].task?.parent == change.itemID { changes[index].task?.parent = task.id }
                }
            }
            if change.updateTime { times[task.scheduleKey] = change.time }
        }
        if let event {
            eventVersion += 1
            windows = windows.map { window in
                var values = window.restoredEvents
                values.removeAll { $0.calendarID == event.calendarID && $0.id == event.id }
                if event.startDate < window.to && event.endDate > window.from { values.append(event) }
                return CalendarWindow(from: window.from, to: window.to, events: values, fetchedAt: window.fetchedAt)
            }
        }
        changes.removeAll { $0.id == change.id }
    }

    mutating func discard(_ change: GoogleChange) {
        changes.removeAll { candidate in
            candidate.id == change.id || OutboxDecision(action: "discard", entries: [candidate], change: change).run() == 1
        }
    }

}

actor GoogleSyncDisk {
    let root: URL
    private var loaded: [String: GoogleSyncState] = [:]

    init(root: URL) { self.root = root }

    private func url(_ account: String) -> URL { root.appendingPathComponent("Sync/\(account).json") }

    func legacy() -> Cache? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("cache.json")) else { return nil }
        var cache = try? JSONDecoder().decode(Cache.self, from: data)
        if var value = cache {
            for index in value.tasks.indices { value.tasks[index].listID = value.taskParents?[String(index)] ?? "" }
            for index in value.events.indices { value.events[index].calendarID = value.eventParents?[String(index)] ?? "" }
            cache = value
        }
        return cache
    }

    func load(_ account: String) throws -> GoogleSyncState {
        if let value = loaded[account] { return value }
        let file = url(account)
        var value = GoogleSyncState()
        do {
            value = try JSONDecoder().decode(GoogleSyncState.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return value
        }
        for index in value.changes.indices where value.changes[index].delivery == .sending {
            value.changes[index].delivery = .uncertain
        }
        loaded[account] = value
        return value
    }

    func update(_ account: String, _ change: (inout GoogleSyncState) -> Void) throws -> GoogleSyncState {
        var state = try load(account)
        change(&state)
        state.revision += 1
        let file = url(account)
        let data = try JSONEncoder().encode(state)
        guard let length = Int32(exactly: data.count) else { throw BriefError.message("Слишком большой файл синхронизации.") }
        if let message = file.path.withCString({ path in
            data.withUnsafeBytes { blantWriteSnapshot(path, $0.baseAddress, length) }
        }) {
            defer { blantFreeSnapshotError(message) }
            throw BriefError.message("Не удалось записать кэш: \(String(cString: message))")
        }
        loaded[account] = state
        return state
    }

    func removeLegacy() { try? FileManager.default.removeItem(at: root.appendingPathComponent("cache.json")) }

    func clearDownloaded(_ account: String) throws {
        _ = try update(account) { state in
            state.lists = []; state.tasks = []; state.taskParents = []; state.calendars = []; state.windows = []
            state.mail = []; state.syncedAt = nil; state.times = [:]
            state.taskVersion += 1; state.eventVersion += 1
        }
    }
}
