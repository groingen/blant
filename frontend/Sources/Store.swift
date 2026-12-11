import Foundation
import SwiftUI
import Combine
import Network

@MainActor final class BriefingStore: ObservableObject {
    let auth: GoogleAuth
    private var api: GoogleAPI { GoogleAPI(auth: auth, session: generation) }
    @Published var lists: [TaskList] = []
    @Published var tasks: [BriefTask] = []
    @Published var calendars: [CalendarInfo] = []
    @Published var events: [BriefEvent] = []
    @Published var mail: [BriefMail] = []
    @Published var syncDate: Date?
    @Published var syncing = false
    @Published var error: String?
    @Published var notice: String?
    @Published var demo = false
    @Published var nextMailPage: String?
    @Published var mailQuery = ""
    @Published var selectedDay = Calendar.current.startOfDay(for: Date())
    @Published var selectedList = ""
    @Published var selectedCalendar = ""
    @Published var messages = [ChatMessage(text: "Привет! Помогу собрать день и добавить планы. Напишите «Задача: купить билеты завтра» или «Событие: встреча завтра в 15:00». Перед записью покажу результат.", isUser: false)]
    @Published var pendingAction: AssistantAction?
    @Published var busy = false
    @Published var taskTimes = UserDefaults.standard.dictionary(forKey: "taskTimes") as? [String: String] ?? [:]
    private let disk = GoogleSyncDisk(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Briefing", isDirectory: true))
    private let monitor = NWPathMonitor()
    private var state = GoogleSyncState()
    private var account: String?
    private var lastAccount: String?
    @Published private(set) var photoLibraryRevision = 0
    private var generation: UUID { auth.sessionID }
    private var initialSession: UUID
    private var starting = false
    private var started = false
    private var online = true
    private var refreshing: [SyncFeed: UUID] = [:]
    private var drains: [SyncFeed: UUID] = [:]
    private var calendarLoads: [Date: UUID] = [:]
    private var calendarListLoad: Task<[CalendarInfo], Error>?
    private var calendarListCheckedAt = Date.distantPast
    @Published private(set) var loadingCalendar = false
    private var processingWidgetTasks = false
    private var nextRefresh = Date.distantPast
    private var profileRetry = Date.distantPast
    private var widgetRevision = 0
    private let widgetPublisher = WidgetPublisher()
    private var authChange: AnyCancellable?
    @Published private(set) var changes: [GoogleChange] = []
    @Published private(set) var syncProblems: [SyncFeed: String] = [:]
    @Published private(set) var mailSearching = false
    private var mailRequest = UUID()
    private var activeMailQuery = ""
    private var loadedOlderMail = false
    private var inboxHistoryID: String?

    init(loadSavedCredentials: Bool = true) {
        let auth = GoogleAuth(loadSavedCredentials: loadSavedCredentials)
        self.auth = auth
        initialSession = auth.sessionID
    }

    var activeTasks: [BriefTask] { tasks.filter { !$0.isDone } }
    var dayEvents: [BriefEvent] {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: selectedDay)!
        return events.compactMap { event -> (Date, BriefEvent)? in
            let start = event.startDate
            return start < end && event.endDate > selectedDay ? (start, event) : nil
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
    var writableCalendars: [CalendarInfo] { calendars.filter(\.writable) }

    func defaults() {
        if !lists.contains(where: { $0.id == selectedList }) { selectedList = lists.first?.id ?? "" }
        if !writableCalendars.contains(where: { $0.id == selectedCalendar }) { selectedCalendar = writableCalendars.first(where: { $0.primary == true })?.id ?? writableCalendars.first?.id ?? "" }
    }

    func start() {
        guard !started else { return }
        started = true
        authChange = auth.$sessionID.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.sessionChanged() }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let reachable = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let restored = !self.online && reachable
                self.online = reachable
                if restored {
                    self.profileRetry = .distantPast
                    await self.startNetwork()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "ru.briefing.network-path"))
        Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(3))
                if self == nil { break }
            }
        }
    }

    private func tick() {
        guard auth.connected, !demo else { return }
        if account == nil {
            if !starting && Date() >= profileRetry { Task { await startNetwork() } }
            return
        }
        Task { await processWidgetTasks() }
        kickDrain()
        if online && Date() >= nextRefresh { Task { await sync() } }
    }

    private func sessionChanged() {
        if let account { lastAccount = account }
        account = nil; state = .init(); changes = []; syncProblems = [:]; profileRetry = .distantPast
        refreshing = [:]; calendarLoads = [:]; syncing = false; loadingCalendar = false
        calendarListLoad?.cancel(); calendarListLoad = nil; calendarListCheckedAt = .distantPast
        mailRequest = UUID(); mailSearching = false; activeMailQuery = ""; loadedOlderMail = false; inboxHistoryID = nil
        if !demo { lists = []; tasks = []; calendars = []; events = []; mail = []; nextMailPage = nil; syncDate = nil; taskTimes = [:] }
        clearWidgets()
        Task { await startNetwork() }
    }

    private func startNetwork() async {
        await loadAccount()
        guard account != nil else { return }
        await processWidgetTasks()
        kickDrain()
        if online { await sync() }
    }

    private func loadAccount() async {
        guard !starting, account == nil, auth.connected, !demo, Date() >= profileRetry else { return }
        starting = true
        let stamp = generation
        defer { starting = false }
        do {
            let legacy = stamp == initialSession && auth.accountKey == nil ? await disk.legacy() : nil
            guard generation == stamp else { return }
            if let legacy {
                lists = legacy.lists; tasks = legacy.tasks; calendars = legacy.calendars; events = legacy.events
                mail = legacy.mail; syncDate = legacy.syncedAt; defaults()
            }
            let key: String
            if let known = auth.accountKey { key = known }
            else {
                guard online else { return }
                key = try await GoogleAPI(auth: auth, session: stamp).accountKey()
            }
            guard generation == stamp, auth.connected else { return }
            var restored = try await disk.load(key)
            if let legacy, restored.revision == 0 {
                let month = calendarRange(for: Date())
                let cal = Calendar.current
                let from = cal.date(byAdding: .month, value: -1, to: month.start)!
                let to = cal.date(byAdding: .month, value: 1, to: month.end)!
                let previousTimes = taskTimes
                restored = try await disk.update(key) { value in
                    value.lists = legacy.lists; value.replaceTasks(legacy.tasks); value.calendars = legacy.calendars
                    value.windows = [.init(from: from, to: to, events: legacy.events)]
                    value.mail = legacy.mail; value.syncedAt = legacy.syncedAt; value.times = previousTimes
                }
            }
            guard generation == stamp, auth.connected else { return }
            if auth.accountKey == nil { try auth.bindAccount(key, session: stamp) }
            if let lastAccount, lastAccount != key {
                await removePhotoLibrary()
                guard generation == stamp, auth.connected else { return }
            }
            lastAccount = key
            account = key
            mail = restored.mail
            apply(restored, account: key, stamp: stamp)
            await disk.removeLegacy()
            nextRefresh = .distantPast
        } catch {
            guard generation == stamp else { return }
            profileRetry = Date().addingTimeInterval(30)
            syncProblems[.tasks] = "Не удалось подготовить синхронизацию: \(error.localizedDescription)"
        }
    }

    private func apply(_ snapshot: GoogleSyncState, account key: String, stamp: UUID) {
        guard key == account, generation == stamp, snapshot.revision >= state.revision else { return }
        state = snapshot
        if lists != snapshot.lists { lists = snapshot.lists }
        if calendars != snapshot.calendars { calendars = snapshot.calendars }
        let visibleTasks = snapshot.displayedTasks
        let visibleEvents = snapshot.events(in: calendarRanges)
        let times = snapshot.displayedTimes
        let refreshWidgets = tasks != visibleTasks || events != visibleEvents || taskTimes != times || changes.count != snapshot.changes.count || widgetRevision == 0
        if tasks != visibleTasks { tasks = visibleTasks }
        if events != visibleEvents { events = visibleEvents }
        if changes != snapshot.changes { changes = snapshot.changes }
        if taskTimes != times { taskTimes = times }
        if syncDate != snapshot.syncedAt { syncDate = snapshot.syncedAt }
        defaults()
        if refreshWidgets { publishWidgets() }
    }

    func sync(force: Bool = false) async {
        guard !demo, auth.connected else { return }
        await loadAccount()
        guard online, account != nil else { return }
        nextRefresh = Date().addingTimeInterval(60)
        async let taskRefresh: Void = refresh(.tasks)
        async let calendarRefresh: Void = syncCalendar(force: force, refreshList: true)
        async let mailRefresh: Void = refresh(.mail)
        _ = await (taskRefresh, calendarRefresh, mailRefresh)
    }

    private func refresh(_ feed: SyncFeed) async {
        guard online, let key = account, auth.connected, !demo, refreshing[feed] == nil else { return }
        let stamp = generation
        let run = UUID()
        refreshing[feed] = run
        syncing = true
        let api = GoogleAPI(auth: auth, session: stamp)
        let queryRequest = mailRequest
        let taskVersion = state.taskVersion
        var mailResult: ([BriefMail], String?)?
        defer {
            if refreshing[feed] == run {
                refreshing[feed] = nil
                syncing = !refreshing.isEmpty || !calendarLoads.isEmpty
            }
        }
        do {
            let update: (inout GoogleSyncState) -> Void
            switch feed {
            case .tasks:
                let fetchedLists = try await api.taskLists()
                let fetchedTasks = try await api.tasks(fetchedLists)
                update = { value in
                    guard value.taskVersion == taskVersion else { return }
                    value.lists = fetchedLists; value.replaceTasks(fetchedTasks); value.syncedAt = Date()
                }
            case .calendar:
                return
            case .mail:
                guard activeMailQuery.isEmpty, !mailSearching else { return }
                let historyID = try await api.mailProfile().historyId
                if let historyID, inboxHistoryID == historyID { return }
                let result = try await api.inbox()
                guard generation == stamp, mailRequest == queryRequest else { return }
                mailResult = result
                update = { $0.mail = result.0 }
                inboxHistoryID = historyID
            }
            guard generation == stamp, account == key else { return }
            let saved = try await disk.update(key, update)
            guard generation == stamp, account == key else { return }
            apply(saved, account: key, stamp: stamp)
            if let mailResult, mailRequest == queryRequest, !mailSearching {
                if loadedOlderMail {
                    let latest = Set(mailResult.0.map(\.id))
                    mail = mailResult.0 + mail.filter { !latest.contains($0.id) }
                } else {
                    if mail != mailResult.0 { mail = mailResult.0 }
                    nextMailPage = mailResult.1
                }
            }
            syncProblems[feed] = nil
        } catch {
            guard generation == stamp, account == key, feed != .mail || queryRequest == mailRequest else { return }
            if feed == .mail { inboxHistoryID = nil }
            syncProblems[feed] = error.localizedDescription
        }
    }

    private func calendarRange(for date: Date) -> DateInterval {
        Calendar.current.dateInterval(of: .month, for: date)!
    }

    private var calendarRanges: [DateInterval] {
        let now = Date()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        var seen = Set<Date>()
        return [selectedDay, now, tomorrow].map(calendarRange).filter { seen.insert($0.start).inserted }
    }

    private func syncCalendar(force: Bool = false, refreshList: Bool = false) async {
        guard online, let key = account, auth.connected, !demo else { return }
        let stamp = generation
        let api = self.api
        let ranges = calendarRanges.filter { range in
            force || !state.windows.contains { $0.from == range.start && $0.to == range.end && ($0.fetchedAt?.timeIntervalSinceNow ?? -.infinity) > -60 }
        }
        guard !ranges.isEmpty else { return }
        loadingCalendar = state.calendarWindow(covering: calendarRange(for: selectedDay)) == nil
        do {
            // A cached calendar list lets month navigation start without an extra round trip.
            if calendarListCheckedAt == .distantPast && calendars.isEmpty ||
                refreshList && Date().timeIntervalSince(calendarListCheckedAt) > 600 {
                if calendarListLoad == nil {
                    calendarListLoad = Task {
                        defer { if generation == stamp { calendarListLoad = nil } }
                        let fetched = try await api.calendars()
                        guard generation == stamp, account == key else { throw CancellationError() }
                        let saved = try await disk.update(key) { $0.calendars = fetched }
                        apply(saved, account: key, stamp: stamp)
                        calendarListCheckedAt = Date()
                        return fetched
                    }
                }
                do { _ = try await calendarListLoad?.value }
                catch { if calendars.isEmpty { throw error } }
            }
            guard generation == stamp, account == key else { return }
            let readable = calendars.filter { $0.accessRole != "freeBusyReader" && $0.accessRole != "none" }
            await withTaskGroup(of: Void.self) { group in
                for range in ranges {
                    group.addTask { await self.loadCalendarMonth(range, calendars: readable, account: key, stamp: stamp, api: api) }
                }
            }
        } catch {
            guard generation == stamp else { return }
            syncProblems[.calendar] = error.localizedDescription
        }
        if generation == stamp {
            loadingCalendar = calendarLoads[calendarRange(for: selectedDay).start] != nil && state.calendarWindow(covering: calendarRange(for: selectedDay)) == nil
        }
    }

    private func loadCalendarMonth(_ range: DateInterval, calendars: [CalendarInfo], account key: String, stamp: UUID, api: GoogleAPI) async {
        guard generation == stamp, calendarLoads[range.start] == nil else { return }
        let run = UUID()
        let eventVersion = state.eventVersion
        calendarLoads[range.start] = run
        syncing = true
        defer {
            if calendarLoads[range.start] == run {
                calendarLoads[range.start] = nil
                syncing = !refreshing.isEmpty || !calendarLoads.isEmpty
            }
        }
        do {
            let events = try await api.events(calendars, from: range.start, to: range.end)
            guard generation == stamp, account == key else { return }
            let protected = Set(calendarRanges.map(\.start))
            let saved = try await disk.update(key) { value in
                guard value.eventVersion == eventVersion else { return }
                value.cacheCalendarMonth(.init(from: range.start, to: range.end, events: events, fetchedAt: Date()), keeping: protected)
                value.syncedAt = Date()
            }
            guard generation == stamp, account == key else { return }
            apply(saved, account: key, stamp: stamp)
            if calendarRange(for: selectedDay).start == range.start { syncProblems[.calendar] = nil; loadingCalendar = false }
        } catch {
            guard generation == stamp, calendarRange(for: selectedDay).start == range.start else { return }
            syncProblems[.calendar] = error.localizedDescription
            loadingCalendar = false
        }
    }

    func selectDay(_ date: Date) {
        let range = calendarRange(for: date)
        let changedMonth = range != calendarRange(for: selectedDay)
        selectedDay = Calendar.current.startOfDay(for: date)
        guard changedMonth, !demo else { return }
        events = state.events(in: calendarRanges)
        loadingCalendar = online && auth.connected && state.calendarWindow(covering: range) == nil
        Task { await syncCalendar() }
    }

    func searchMail(more: Bool = false) async {
        guard !demo, auth.connected, !mailSearching, !more || nextMailPage != nil else { return }
        let stamp = generation
        let query = more ? activeMailQuery : mailQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = UUID()
        mailSearching = true
        mailRequest = request
        defer { if mailRequest == request { mailSearching = false } }
        do {
            let (messages, next) = try await api.inbox(query: query, page: more ? nextMailPage : nil)
            guard generation == stamp, mailRequest == request else { return }
            if more {
                let ids = Set(mail.map(\.id))
                mail += messages.filter { !ids.contains($0.id) }
                loadedOlderMail = true
            } else {
                activeMailQuery = query
                loadedOlderMail = false
                inboxHistoryID = nil
                mail = messages
            }
            nextMailPage = next
            syncProblems[.mail] = nil
        } catch {
            if generation == stamp { syncProblems[.mail] = error.localizedDescription }
        }
    }

    func openMail(_ m: BriefMail) async throws -> BriefMail {
        if demo { return m }
        let stamp = generation
        let client = api
        let full = try await client.message(m.id)
        guard generation == stamp else { throw BriefError.message("Аккаунт отключён.") }
        if full.unread {
            Task {
                do { try await client.markRead(m.id) }
                catch { return }
                guard generation == stamp else { return }
                inboxHistoryID = nil
                if let index = mail.firstIndex(where: { $0.id == m.id }) {
                    mail[index].labelIds?.removeAll { $0 == "UNREAD" }
                }
            }
        }
        return full
    }
    func saveTask(_ task: BriefTask, isNew: Bool, time: String? = nil, updateTime: Bool = false, fields explicitFields: Set<String>? = nil) async throws {
        guard !busy else { throw BriefError.message("Дождитесь завершения локальной записи.") }
        guard !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, task.title.count <= 1024, (task.notes?.count ?? 0) <= 8192, lists.contains(where: { $0.id == task.listID }) else {
            throw BriefError.message("Проверьте название, заметку и список задач.")
        }
        if let parent = task.parent, isNew {
            guard tasks.contains(where: { $0.id == parent && $0.listID == task.listID && $0.parent == nil && !$0.isDone }) else { throw BriefError.message("Выберите активную основную задачу из этого списка.") }
        }
        if demo {
            var value = task
            if isNew { value.id = UUID().uuidString; tasks.append(value) }
            else if let index = tasks.firstIndex(where: { $0.scheduleKey == value.scheduleKey }) { tasks[index] = value }
            if updateTime { taskTimes[value.scheduleKey] = task.due == nil ? nil : time }
            return
        }
        var fields = explicitFields ?? []
        if explicitFields == nil, let old = tasks.first(where: { $0.scheduleKey == task.scheduleKey }) {
            if task.title != old.title { fields.insert("title") }
            if (task.notes ?? "") != (old.notes ?? "") { fields.insert("notes") }
            if task.dueDate != old.dueDate { fields.insert("due") }
        }
        if !isNew, fields.isEmpty, !updateTime { return }
        try await enqueue(.task(task, isNew: isNew, fields: fields, updateTime: updateTime, time: task.due == nil ? nil : time))
    }

    func toggle(_ task: BriefTask) async {
        var value = task
        value.status = task.isDone ? "needsAction" : "completed"
        do { try await saveTask(value, isNew: false, fields: ["status"]) }
        catch { self.error = error.localizedDescription }
    }

    func saveEvent(_ event: BriefEvent, isNew: Bool) async throws {
        guard !busy else { throw BriefError.message("Дождитесь завершения локальной записи.") }
        guard !event.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, event.endDate > event.startDate, writableCalendars.contains(where: { $0.id == event.calendarID }) else {
            throw BriefError.message("Проверьте название, календарь и время окончания.")
        }
        if demo {
            var value = event
            if isNew { value.id = UUID().uuidString; events.append(value) }
            else if let index = events.firstIndex(where: { $0.id == event.id && $0.calendarID == event.calendarID }) { events[index] = value }
            return
        }
        var fields: Set<String> = []
        if let old = events.first(where: { $0.id == event.id && $0.calendarID == event.calendarID }) {
            if event.title != old.title { fields.insert("summary") }
            if (event.description ?? "") != (old.description ?? "") { fields.insert("description") }
            if (event.location ?? "") != (old.location ?? "") { fields.insert("location") }
            if event.startDate != old.startDate || event.isAllDay != old.isAllDay { fields.insert("start") }
            if event.endDate != old.endDate || event.isAllDay != old.isAllDay { fields.insert("end") }
        }
        if !isNew, fields.isEmpty { return }
        try await enqueue(.event(event, isNew: isNew, fields: fields))
    }

    private func enqueue(_ change: GoogleChange) async throws {
        guard let key = account, auth.connected, auth.accountKey == key else {
            throw BriefError.message("Дождитесь, пока blant проверит подключение к аккаунту Google.")
        }
        let stamp = generation
        busy = true; defer { busy = false }
        let saved = try await disk.update(key) { $0.enqueue(change) }
        guard generation == stamp, account == key else { throw BriefError.message("Изменение сохранено в очереди предыдущего аккаунта.") }
        apply(saved, account: key, stamp: stamp)
        kickDrain()
    }

    func processWidgetTasks() async {
        guard !processingWidgetTasks, !demo, auth.connected, let key = account, auth.accountKey == key, let directory = PendingWidgetTask.directory else { return }
        processingWidgetTasks = true
        defer { processingWidgetTasks = false }
        let stamp = generation
        let pending = await Task.detached(priority: .utility) { PendingWidgetTask.read(in: directory) }.value
        guard generation == stamp, account == key else { return }
        var handled: [URL] = []
        var accepted: [GoogleChange] = []
        for (file, action) in pending where action.account == key || (action.account == nil && stamp == initialSession) {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
            if state.changes.contains(where: { $0.id == id }) { handled.append(file); continue }
            let actionKey = action.listID + "/" + action.taskID
            let taskID = state.taskAliases[actionKey] ?? action.taskID
            guard var task = tasks.first(where: { $0.id == taskID && $0.listID == action.listID }) else {
                if state.syncedAt != nil, !state.lists.isEmpty, !action.taskID.hasPrefix(GoogleChange.localTaskPrefix) { handled.append(file) }
                continue
            }
            if !task.isDone {
                task.status = "completed"
                accepted.append(.task(task, isNew: false, fields: ["status"], id: id))
            }
            handled.append(file)
        }
        guard !handled.isEmpty else { return }
        do {
            if !accepted.isEmpty {
                let saved = try await disk.update(key) { value in for change in accepted { value.enqueue(change) } }
                apply(saved, account: key, stamp: stamp)
            }
            await Task.detached(priority: .utility) { for file in handled { try? FileManager.default.removeItem(at: file) } }.value
            publishWidgets(reloadTasks: true)
            kickDrain()
        } catch {
            syncProblems[.tasks] = "Изменение из виджета осталось в очереди: \(error.localizedDescription)"
        }
    }

    private func kickDrain() {
        guard online, let key = account, auth.connected, auth.accountKey == key, !demo else { return }
        let stamp = generation
        for feed in [SyncFeed.tasks, .calendar] where drains[feed] == nil && state.next(feed) != nil {
            let run = UUID()
            drains[feed] = run
            Task { await drain(feed, key: key, stamp: stamp, run: run) }
        }
    }

    private func drain(_ feed: SyncFeed, key: String, stamp: UUID, run: UUID) async {
        defer {
            if drains[feed] == run { drains[feed] = nil }
            if generation == stamp { kickDrain() }
        }
        let api = GoogleAPI(auth: auth, session: stamp)
        while generation == stamp, account == key, auth.accountKey == key, online, let change = state.next(feed) {
            do {
                if change.kind == .createTask {
                    let armed = try await disk.update(key) { value in
                        if let index = value.changes.firstIndex(where: { $0.id == change.id }) { value.changes[index].delivery = .sending }
                    }
                    apply(armed, account: key, stamp: stamp)
                }
                guard online, generation == stamp else {
                    throw GoogleBeforeSend(underlying: URLError(.notConnectedToInternet))
                }
                let task: BriefTask?
                if change.kind == .editTask, change.fields.isEmpty {
                    task = state.remoteTasks.first { $0.listID == change.collection && $0.id == change.itemID }
                    if task == nil { throw BriefError.message("Задача была удалена в Google.") }
                } else {
                    task = feed == .tasks ? try await api.sendTask(change) : nil
                }
                let event = feed == .calendar ? try await api.sendEvent(change) : nil
                let saved = try await disk.update(key) { $0.confirm(change, task: task, event: event) }
                apply(saved, account: key, stamp: stamp)
            } catch {
                let status = change.failureStatus(for: error)
                let retry = Date().addingTimeInterval(min(60, pow(2, Double(min(6, change.attempts + 2)))))
                do {
                    let saved = try await disk.update(key) { value in
                        guard let index = value.changes.firstIndex(where: { $0.id == change.id }) else { return }
                        value.changes[index].delivery = status
                        value.changes[index].failure = error.localizedDescription
                        value.changes[index].attempts += 1
                        value.changes[index].retryAt = status == .queued ? retry : nil
                    }
                    apply(saved, account: key, stamp: stamp)
                } catch {
                    if generation == stamp {
                        syncProblems[feed] = "Очередь не записана на диск: \(error.localizedDescription)"
                    }
                    try? await Task.sleep(for: .seconds(5))
                    return
                }
            }
        }
    }

    func matchingTasks(_ change: GoogleChange) -> [BriefTask] {
        state.remoteTasks.filter { $0.listID == change.collection && $0.title == change.title }
    }

    func refreshDeliveryTasks() async {
        await refresh(.tasks)
    }

    func resolve(_ change: GoogleChange, as remote: BriefTask? = nil, discard: Bool = false) async {
        guard let key = account, auth.accountKey == key, changes.contains(where: { $0.id == change.id && $0.needsReview }) else { return }
        let stamp = generation
        do {
            let saved = try await disk.update(key) { value in
                guard let index = value.changes.firstIndex(where: { $0.id == change.id && $0.needsReview }) else { return }
                if let remote { value.confirm(change, task: remote) }
                else if discard { value.discard(change) }
                else {
                    value.changes[index].delivery = .queued
                    value.changes[index].failure = nil
                    value.changes[index].retryAt = nil
                    value.changes[index].attempts = 0
                }
            }
            apply(saved, account: key, stamp: stamp)
            kickDrain()
        } catch { self.error = error.localizedDescription }
    }
    func sendCommand(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        messages.append(.init(text: text, isUser: true)); pendingAction = nil
        do {
            let action = try CommandParser.parse(text, tasks: tasks, events: events)
            if action.kind == "reply" { messages.append(.init(text: action.reply, isUser: false)) }
            else { pendingAction = action; messages.append(.init(text: "Проверьте действие ниже. Оно выполнится после нажатия кнопки.", isUser: false)) }
        } catch { messages.append(.init(text: error.localizedDescription, isUser: false)) }
    }
    func confirmAction() async {
        guard let a = pendingAction else { return }
        do {
            switch a.kind {
            case "create_task":
                try await saveTask(.init(id: "", title: a.title, notes: a.notes, status: "needsAction", due: a.date.isEmpty ? nil : a.date + "T00:00:00.000Z", listID: selectedList), isNew: true)
            case "create_event":
                guard let start = Dates.parse(a.date), let end = Dates.parse(a.end) else { throw BriefError.message("Не удалось разобрать время события.") }
                try await saveEvent(.init(id: "", summary: a.title, start: .init(dateTime: Dates.iso(start)), end: .init(dateTime: Dates.iso(end)), calendarID: selectedCalendar), isNew: true)
            case "complete_task", "rename_task":
                guard var task = tasks.first(where: { $0.listID + "|" + $0.id == a.targetID }) else { throw BriefError.message("Задача уже изменилась. Повторите команду.") }
                if a.kind == "complete_task" { task.status = "completed" } else { task.title = a.title }
                try await saveTask(task, isNew: false, fields: a.kind == "complete_task" ? ["status"] : ["title"])
            case "rename_event":
                guard var event = events.first(where: { $0.calendarID + "|" + $0.id == a.targetID }) else { throw BriefError.message("Событие уже изменилось. Повторите команду.") }
                event.summary = a.title; try await saveEvent(event, isNew: false)
            default: throw BriefError.message("Неизвестная команда.")
            }
            pendingAction = nil; messages.append(.init(text: demo ? "Готово в демо-режиме. Google не изменён." : "Изменение записано. blant отправит его в Google.", isUser: false))
        } catch { self.error = error.localizedDescription }
    }
    func disconnect() {
        let key = account ?? auth.accountKey
        auth.signOut()
        demo = false; mailQuery = ""; pendingAction = nil
        messages = [.init(text: CommandParser.help, isUser: false)]
        Task {
            if let key { try? await disk.clearDownloaded(key) }
            await disk.removeLegacy()
        }
        Task { await removePhotoLibrary() }
    }
    func leaveDemo() {
        demo = false; lists = []; tasks = []; calendars = []; events = []; mail = []; pendingAction = nil; defaults()
        Task { await startNetwork() }
    }
    func showDemo() {
        guard !auth.connected else { return }; demo = true
        lists = [.init(id: "demo", title: "Личное"), .init(id: "work", title: "Работа")]
        tasks = [.init(id: "1", title: "Собрать идеи для нового проекта", notes: "Выписать три главных направления", status: "needsAction", due: Dates.taskDue(Date()), listID: "work"), .init(id: "2", title: "Записаться на тренировку", status: "needsAction", listID: "demo"), .init(id: "3", title: "Разобрать заметки за неделю", status: "needsAction", due: Dates.taskDue(Date().addingTimeInterval(86400)), listID: "demo"), .init(id: "4", title: "Подготовить материалы к встрече", status: "completed", listID: "work")]
        calendars = [.init(id: "demo", summary: "Мой календарь", accessRole: "owner", primary: true)]
        let day = Calendar.current.startOfDay(for: Date())
        events = [("Утренний фокус", 10), ("Обсуждение проекта", 14), ("Время для себя", 18)].enumerated().map { i, pair in let start = day.addingTimeInterval(Double(pair.1) * 3600); return BriefEvent(id: String(i), summary: pair.0, location: i == 1 ? "Переговорная / онлайн" : nil, start: .init(dateTime: Dates.iso(start)), end: .init(dateTime: Dates.iso(start.addingTimeInterval(3600))), calendarID: "demo") }
        mail = [("Анна", "Материалы к нашей встрече", "Привет! Собрала всё необходимое для обсуждения. Давай посмотрим вместе на встрече."), ("Команда", "План на эту неделю", "Короткий обзор задач и ближайших событий. Хорошей недели!"), ("Дизайн-дайджест", "Немного вдохновения", "Идеи, заметки и интересные находки для новых проектов.")].enumerated().map { i, p in BriefMail(id: String(i), snippet: p.2, internalDate: String(Int(Date().addingTimeInterval(Double(-i)*3600).timeIntervalSince1970*1000)), labelIds: i == 0 ? ["INBOX", "UNREAD"] : ["INBOX"], payload: .init(mimeType: "text/plain", headers: [.init(name: "From", value: p.0), .init(name: "Subject", value: p.1)], body: .init(data: Data(p.2.utf8).base64URL))) }
        defaults()
    }
    func publishWidgets(reloadTasks: Bool = false, photosChanged: Bool = false) {
        guard !demo, let account, auth.accountKey == account else { return }
        widgetRevision += 1
        let revision = widgetRevision
        let tasks = tasks, events = events, times = taskTimes, pendingCount = changes.filter { $0.feed == .tasks }.count
        Task {
            await widgetPublisher.publish(revision: revision, account: account, tasks: tasks, events: events, times: times, pendingCount: pendingCount, photosChanged: photosChanged, reloadTasks: reloadTasks)
        }
    }

    private func removePhotoLibrary() async {
        widgetRevision += 1
        let revision = widgetRevision
        await widgetPublisher.clear(revision: revision, removePhotos: true)
        photoLibraryRevision += 1
    }

    func chooseWidgetPhoto(_ file: String) async throws {
        guard let account, auth.connected, auth.accountKey == account, !demo else { throw BriefError.message("Сначала подключите Google.") }
        try await widgetPublisher.choosePhoto(file, account: account)
    }

    private func clearWidgets() {
        widgetRevision += 1
        let revision = widgetRevision
        Task { await widgetPublisher.clear(revision: revision, removePhotos: false) }
    }
}
