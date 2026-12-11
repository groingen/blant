import Foundation
import AppKit

@main struct Tests {
    @MainActor static func main() async throws {
        var count = 0
        func check(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
            guard try condition() else { throw BriefError.message("FAIL: \(label)") }; count += 1; print("PASS \(label)")
        }
        func rejects(_ input: String) throws { do { _ = try CommandParser.parse(input); throw BriefError.message("FAIL: accepted \(input)") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects \(input.prefix(90))") } }
        let now = Dates.day("2026-11-10")!
        let task = try CommandParser.parse("Задача: купить билеты завтра", now: now)
        try check(task.kind == "create_task" && task.title == "купить билеты" && task.date == "2026-11-11", "Russian tomorrow task")
        let event = try CommandParser.parse("Событие: встреча завтра в 15:30", now: now)
        try check(event.kind == "create_event" && event.title == "встреча", "event intent")
        try check(Dates.parse(event.end)!.timeIntervalSince(Dates.parse(event.date)!) == 3600, "event one-hour duration")
        try check(Calendar.current.component(.hour, from: Dates.parse(event.date)!) == 15, "local event hour")
        let explicit = try CommandParser.parse("Задача: отчёт 31.12.2026", now: now)
        try check(explicit.date == "2026-12-31" && explicit.title == "отчёт", "explicit Russian date")
        let afterTomorrow = try CommandParser.parse("Задача: отдых послезавтра", now: now)
        try check(afterTomorrow.date == "2026-11-12", "day after tomorrow")
        let noDue = try CommandParser.parse("Задача: позвонить маме", now: now)
        try check(noDue.date.isEmpty, "no invented task due date")
        let shortHour = try CommandParser.parse("Событие: обед сегодня в 13", now: now)
        try check(Calendar.current.component(.hour, from: Dates.parse(shortHour.date)!) == 13, "whole-hour input")
        try rejects("Событие: встреча завтра")
        try rejects("Событие: встреча завтра в 25:00")
        try rejects("Событие: встреча завтра в 15:9")
        try rejects("Событие: встреча завтра в 15:900")
        try rejects("Событие: встреча завтра в 15:90")
        try rejects("Задача: покупка завтра в 15:00")
        try rejects("Задача: покупка завтра в 15:9")
        try rejects("Задача: ")
        try rejects("Задача: отчёт 2026-02-31")
        try rejects("Задача: отчёт 31.02.2026")
        try rejects("Задача: " + String(repeating: "а", count: 1025))
        try check(try CommandParser.parse("отправь все мои письма").kind == "reply", "unknown command does not act")
        try check(Dates.day("2026-02-30") == nil && Dates.day("2024-02-29") != nil, "strict calendar dates")
        try check(Dates.parse("2026-11-10T15:00:00+03:00") == Dates.parse("2026-11-10T12:00:00.000Z"), "RFC3339 offsets and fractions")
        try check(String(data: Data(base64URL: Data("Привет /? +".utf8).base64URL)!, encoding: .utf8) == "Привет /? +", "Gmail base64url unicode")
        let taskData = Data(#"{"id":"t1","title":"Test","status":"needsAction","due":"2026-11-10T00:00:00.000Z"}"#.utf8)
        let decodedTask = try JSONDecoder().decode(BriefTask.self, from: taskData)
        try check(decodedTask.listID.isEmpty && decodedTask.dueDate == now, "Google task wire format has no listID")
        let eventData = Data(#"{"id":"e1","summary":"All day","start":{"date":"2026-11-10"},"end":{"date":"2026-11-11"}}"#.utf8)
        let decodedEvent = try JSONDecoder().decode(BriefEvent.self, from: eventData)
        try check(decodedEvent.calendarID.isEmpty && decodedEvent.isAllDay && decodedEvent.endDate > decodedEvent.startDate, "Google all-day exclusive end")
        let multipart = MailPart(mimeType: "multipart/mixed", parts: [.init(mimeType: "multipart/alternative", parts: [.init(mimeType: "text/html", body: .init(data: Data("<p>HTML</p>".utf8).base64URL)), .init(mimeType: "text/plain", body: .init(data: Data("Plain body".utf8).base64URL))]), .init(mimeType: "application/pdf", filename: "file.pdf", body: .init(attachmentId: "a1"))])
        try check(multipart.bodyText(preferred: "text/plain") == "Plain body" && multipart.attachments == ["file.pdf"], "nested MIME mail and attachments")
        let legacyWidget = try JSONDecoder().decode(WidgetSnapshot.TaskItem.self, from: Data(#"{"title":"Old task","date":null,"time":null}"#.utf8))
        try check(legacyWidget.id == nil && legacyWidget.listID == nil, "older widget data remains readable")
        let widgetTestDir = FileManager.default.temporaryDirectory.appendingPathComponent("briefing-widget-test-" + UUID().uuidString)
        try PendingWidgetTask(listID: "list", taskID: "task").enqueue(in: widgetTestDir)
        let queuedWidgetTasks = PendingWidgetTask.read(in: widgetTestDir)
        try check(queuedWidgetTasks.count == 1 && queuedWidgetTasks[0].1.listID == "list" && queuedWidgetTasks[0].1.taskID == "task", "widget completion is queued with task identity")
        try FileManager.default.removeItem(at: widgetTestDir)
        let noisyMail = MailPart(mimeType: "text/plain", body: .init(data: Data("Привет &zwnj;&zwnj;&#8204;&#x200C;мир".utf8).base64URL))
        try check(noisyMail.readablePlainText == "Привет мир" && multipart.bodyText(preferred: "text/html") == "<p>HTML</p>", "mail hides zero-width entity padding and finds HTML")
        let client = try GoogleClient.load(Data(#"{"installed":{"client_id":"123.apps.googleusercontent.com","client_secret":"example"}}"#.utf8))
        try check(client.client_id == "123.apps.googleusercontent.com", "Desktop OAuth import")
        do { _ = try GoogleClient.load(Data(#"{"web":{"client_id":"123.apps.googleusercontent.com"}}"#.utf8)); throw BriefError.message("FAIL: accepted Web OAuth") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects Web OAuth") }
        let form = String(data: GoogleAuth.form(["code": "a+b /?&=", "name": "тест"]), encoding: .utf8)!
        let parsedForm = URLComponents(string: "http://localhost/?" + form)!.queryItems!
        try check(parsedForm.first(where: { $0.name == "code" })?.value == "a+b /?&=", "OAuth form percent encoding")
        let store = BriefingStore(loadSavedCredentials: false); store.showDemo()
        let parentTask = store.activeTasks[0]
        try await store.saveTask(.init(id: "", title: "Подзадача", status: "needsAction", due: Dates.taskDue(now), parent: parentTask.id, listID: parentTask.listID), isNew: true, time: "14:30", updateTime: true)
        let child = store.tasks.first { $0.title == "Подзадача" }!
        try check(child.parent == parentTask.id && store.taskTimes[child.scheduleKey] == "14:30", "subtask preserves Google parent and local time")
        let childRoundTrip = try JSONDecoder().decode(BriefTask.self, from: JSONEncoder().encode(child))
        try check(childRoundTrip.parent == parentTask.id, "subtask parent survives cache encoding")
        do { try await store.saveTask(.init(id: "", title: "Bad", parent: "unknown", listID: parentTask.listID), isNew: true); throw BriefError.message("FAIL: unknown parent accepted") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects nonexistent subtask parent") }
        store.tasks.removeAll { $0.id == child.id }
        try check(store.demo && store.activeTasks.count == 3 && store.events.count == 3, "demo isolated initial state")
        let before = store.tasks.count
        store.sendCommand("Задача: тест завтра")
        try check(store.tasks.count == before && store.pendingAction != nil, "assistant preview cannot write")
        await store.confirmAction()
        try check(store.tasks.count == before + 1 && store.pendingAction == nil, "explicit task confirmation")
        store.sendCommand("Выполни задачу: тест")
        await store.confirmAction()
        try check(store.tasks.first(where: { $0.title == "тест" })?.isDone == true, "assistant complete task")
        store.sendCommand("Переименуй задачу: Записаться на тренировку | Йога")
        await store.confirmAction()
        try check(store.tasks.contains(where: { $0.title == "Йога" }), "assistant rename task")
        let eventCount = store.events.count
        store.sendCommand("Событие: проверка завтра в 12:00"); await store.confirmAction()
        try check(store.events.count == eventCount + 1, "assistant create calendar event")
        store.sendCommand("Переименуй событие: проверка | Новая встреча"); await store.confirmAction()
        try check(store.events.contains(where: { $0.title == "Новая встреча" }), "assistant rename calendar event")
        let dupe = BriefTask(id: "dupe", title: "Йога", status: "needsAction", listID: "demo"); store.tasks.append(dupe)
        do { _ = try CommandParser.parse("Выполни задачу: Йога", tasks: store.tasks); throw BriefError.message("FAIL: ambiguous target accepted") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects duplicate titles") }
        do { try await store.saveEvent(.init(id: "", summary: "Bad", start: .init(dateTime: "2026-11-11T12:00:00Z"), end: .init(dateTime: "2026-11-11T11:00:00Z"), calendarID: "demo"), isNew: true); throw BriefError.message("FAIL: reverse interval accepted") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects reverse event range") }
        var cachedTask = decodedTask; cachedTask.listID = "parent"
        let cache = Cache(lists: [], tasks: [cachedTask], calendars: [], events: [decodedEvent], mail: [], taskParents: ["0": "parent"], eventParents: ["0": "calendar"])
        let restored = try JSONDecoder().decode(Cache.self, from: JSONEncoder().encode(cache))
        try check(restored.taskParents?["0"] == "parent" && restored.eventParents?["0"] == "calendar", "cache retains Google parent identifiers")
        let session = try JSONDecoder().decode(PickingSession.self, from: Data(#"{"id":"session1","pickerUri":"https://photos.google.com/picker/test","mediaItemsSet":false,"pollingConfig":{"pollInterval":"3.5s","timeoutIn":"600s"}}"#.utf8))
        try check(session.id == "session1" && PickingSession.seconds(session.pollingConfig?.pollInterval, fallback: 5) == 3.5, "Photos session and fractional polling interval")
        try check(PickingSession.seconds("nans", fallback: 5) == 5 && PickingSession.seconds("-1s", fallback: 5) == 5, "Photos invalid polling intervals")
        let picked = try JSONDecoder().decode(PickedPhoto.self, from: Data(#"{"id":"photo1","type":"PHOTO","mediaFile":{"baseUrl":"https://lh3.googleusercontent.com/picked","mimeType":"image/jpeg","filename":"test.jpg"}}"#.utf8))
        try check(picked.mediaFile.filename == "test.jpg", "Photos nested mediaFile wire format")
        try check(try PhotosLibrary.contentURL(picked.mediaFile.baseUrl).absoluteString == "https://lh3.googleusercontent.com/picked=w1600-h1600", "Photos authenticated image endpoint")
        let legacyVideo = try JSONDecoder().decode(SavedPhoto.self, from: Data(#"{"id":"video","title":"clip.mp4","file":"poster.jpg","video":true}"#.utf8))
        try check(legacyVideo.video && legacyVideo.videoFile == nil
                  && (try PhotosLibrary.contentURL(picked.mediaFile.baseUrl, video: true)).absoluteString.hasSuffix("=dv")
                  && (try PhotosLibrary.contentURL(picked.mediaFile.baseUrl, poster: true)).absoluteString.hasSuffix("=w1600-h1600-no"),
                  "legacy video previews load and picker uses separate poster and video URLs")
        let galleryRoot = FileManager.default.temporaryDirectory.appendingPathComponent("blant-gallery-" + UUID().uuidString)
        let testTrash = galleryRoot.appendingPathComponent("TestTrash")
        try FileManager.default.createDirectory(at: testTrash, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: galleryRoot) }
        let testPhoto = SavedPhoto(id: "photo", title: "Test picture", file: "photo.jpg", video: false)
        let testVideo = SavedPhoto(id: "movie", title: "Test movie", file: "poster.jpg", video: true, videoFile: "movie.mp4")
        let testIndex = galleryRoot.appendingPathComponent("index.json")
        try JSONEncoder().encode([testPhoto, testVideo]).write(to: testIndex)
        for file in ["photo.jpg", "poster.jpg", "movie.mp4"] { try Data([1]).write(to: galleryRoot.appendingPathComponent(file)) }
        let gallery = PhotosLibrary(directory: galleryRoot)
        func testMove(_ file: URL) throws -> URL {
            let destination = testTrash.appendingPathComponent(file.lastPathComponent)
            try FileManager.default.moveItem(at: file, to: destination)
            return destination
        }
        do {
            try gallery.remove(testVideo.id) { file in
                if file.pathExtension == "mp4" { throw CocoaError(.fileWriteNoPermission) }
                return try testMove(file)
            }
            throw BriefError.message("FAIL: removal should fail if the video cannot be moved")
        } catch is CocoaError {
            try check(gallery.items.count == 2 && FileManager.default.fileExists(atPath: galleryRoot.appendingPathComponent(testVideo.file).path),
                      "failed video removal restores the poster and keeps the gallery entry")
        }
        try gallery.remove(testVideo.id, trash: testMove)
        try check(PhotosLibrary(directory: galleryRoot).items.map(\.id) == [testPhoto.id]
                  && (try FileManager.default.contentsOfDirectory(atPath: testTrash.path)).sorted() == ["movie.mp4", "poster.jpg"],
                  "video and poster move together and removal survives reopening the gallery")
        try gallery.remove(testPhoto.id, trash: testMove)
        try check(PhotosLibrary(directory: galleryRoot).items.isEmpty && FileManager.default.fileExists(atPath: testTrash.appendingPathComponent("photo.jpg").path),
                  "removing the final photo empties the gallery and preserves the trashed file")
        do { _ = try PhotosLibrary.contentURL("https://googleusercontent.com.evil.example/image"); throw BriefError.message("FAIL: unsafe image host accepted") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects unsafe image host") }
        do { _ = try PhotosLibrary.contentURL("http://lh3.googleusercontent.com/image"); throw BriefError.message("FAIL: insecure image URL accepted") } catch BriefError.message(let s) where !s.hasPrefix("FAIL:") { count += 1; print("PASS rejects insecure image URL") }
        let saved = SavedPhoto(id: "x", title: "x", file: "../secret.jpg", video: false)
        try check(PhotosLibrary.fileURL(saved) == nil, "Photos cache blocks path traversal")
        try check(!GoogleAuth(loadSavedCredentials: false).hasPhotosAccess, "Photos requires explicit additional consent")
        try check(SavedPhoto.adjacentIndex(0, step: -1, count: 6) == 5, "first photo wraps backward to last")
        try check(SavedPhoto.adjacentIndex(5, step: 1, count: 6) == 0, "last photo wraps forward to first")
        try check(SavedPhoto.adjacentIndex(0, step: -1, count: 1) == 0 && SavedPhoto.adjacentIndex(0, step: 1, count: 1) == 0, "single photo cycles to itself")
        try check(SavedPhoto.adjacentIndex(0, step: 1, count: 0) == nil, "empty photo list cannot navigate")
        try check(WidgetPageIntent.lastPage(count: 0, rows: 3) == 0 && WidgetPageIntent.lastPage(count: 7, rows: 3) == 2
                  && WidgetPageIntent.lastPage(count: 6, rows: 3) == 1, "widget page boundaries after completion")
        let oldPhotos = WidgetSnapshot(photos: ["one.jpg", "two.jpg"], selectedPhoto: "two.jpg")
        let pinnedPhotos = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(oldPhotos))
        try check(pinnedPhotos.photo(at: 0) == "two.jpg" && pinnedPhotos.photo(at: 3) == "two.jpg"
                  && WidgetSnapshot(photos: ["one.jpg"], selectedPhoto: "missing.jpg").photo(at: 0) == "one.jpg",
                  "widget photo selection persists and falls back if removed")
        let syncRoot = FileManager.default.temporaryDirectory.appendingPathComponent("briefing-sync-test-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: syncRoot) }
        let disk = GoogleSyncDisk(root: syncRoot)
        let offline = GoogleChange.task(.init(id: "", title: "Offline", status: "needsAction", due: Dates.taskDue(now), listID: "home"),
                                        isNew: true, fields: [], updateTime: true, time: "12:30")
        let nested = GoogleChange.task(.init(id: "", title: "Child", parent: offline.itemID, listID: "home"), isNew: true, fields: [])
        var remoteEvent = decodedEvent
        remoteEvent.calendarID = "primary"
        let eventChange = GoogleChange.event(remoteEvent, isNew: true, fields: [])
        _ = try await disk.update("accountA") {
            $0.windows = [.init(from: now, to: now.addingTimeInterval(86400 * 3), events: [])]
            $0.enqueue(offline); $0.enqueue(nested); $0.enqueue(eventChange)
        }
        let restarted = GoogleSyncDisk(root: syncRoot)
        let restoredQueue = try await restarted.load("accountA")
        let otherAccount = try await restarted.load("accountB")
        try check(restoredQueue.displayedTasks.count == 2 && restoredQueue.displayedTimes[offline.key] == "12:30"
                  && restoredQueue.events(in: [DateInterval(start: now, duration: 86400)]).first?.id == eventChange.itemID && otherAccount.changes.isEmpty,
                  "offline tasks and events survive restart and stay in their original account")
        let month = Calendar.current.dateInterval(of: .month, for: now)!
        let adjacent = Calendar.current.dateInterval(of: .month, for: month.end)!
        var calendarCache = GoogleSyncState()
        calendarCache.windows = [CalendarWindow(from: month.start, to: adjacent.end, events: [remoteEvent])]
        try check(calendarCache.events(in: [month]).first?.id == remoteEvent.id
                  && calendarCache.events(in: [adjacent]).isEmpty,
                  "legacy calendar cache covers adjacent months without leaking events outside the selected month")
        calendarCache.cacheCalendarMonth(.init(from: month.start, to: month.end, events: [], fetchedAt: now), keeping: [month.start])
        try check(calendarCache.events(in: [month]).isEmpty && calendarCache.calendarWindow(covering: adjacent) != nil,
                  "new month supersedes old data while keeping another month available")
        _ = try await restarted.update("accountA") { $0.changes[0].delivery = .sending }
        let interrupted = GoogleSyncDisk(root: syncRoot)
        let uncertain = try await interrupted.load("accountA")
        try check(uncertain.changes[0].delivery == .uncertain && uncertain.next(.tasks) == nil && uncertain.next(.calendar)?.id == eventChange.id,
                  "a lost task response pauses only that task and its subtask")
        try check(offline.failureStatus(for: URLError(.timedOut)) == .uncertain
                  && offline.failureStatus(for: URLError(.notConnectedToInternet)) == .queued
                  && eventChange.failureStatus(for: URLError(.timedOut)) == .queued,
                  "only repeat requests whose delivery is safe")
        let confirmed = BriefTask(id: "remote1", title: "Offline", status: "needsAction", listID: "home")
        let updatedQueue = try await interrupted.update("accountA") { $0.confirm(offline, task: confirmed) }
        try check(updatedQueue.changes.count == 2 && updatedQueue.next(.tasks)?.task?.parent == confirmed.id
                  && updatedQueue.displayedTimes[confirmed.scheduleKey] == "12:30" && updatedQueue.taskAliases[offline.key] == confirmed.id,
                  "confirming a new task preserves its child and local time without duplicate rows")
        var completed = confirmed
        completed.status = "completed"
        let completion = GoogleChange.task(completed, isNew: false, fields: ["status"])
        let onScreen = try await interrupted.update("accountA") {
            $0.enqueue(completion); $0.enqueue(completion)
            $0.replaceTasks([confirmed])
        }
        try check(onScreen.changes.filter { $0.kind == .taskStatus }.count == 1
                  && onScreen.displayedTasks.first { $0.id == confirmed.id }?.isDone == true,
                  "stale Google read cannot undo queued widget completion")
        let mockConfig = URLSessionConfiguration.ephemeral
        mockConfig.protocolClasses = [CalendarConflictProtocol.self]
        let api = GoogleAPI(transport: URLSession(configuration: mockConfig), authorize: { _ in "test-token" })
        let cloudEvent = try await api.sendEvent(eventChange)
        try check(cloudEvent.id == eventChange.itemID && cloudEvent.calendarID == "primary",
                  "retrying a Calendar create reconciles the same ID after a conflict")
        let mailConfig = URLSessionConfiguration.ephemeral
        mailConfig.protocolClasses = [GmailPageProtocol.self]
        let mailAPI = GoogleAPI(transport: URLSession(configuration: mailConfig), authorize: { _ in "test-token" })
        let (mailPage, nextMail) = try await mailAPI.inbox(query: "checking")
        try check(mailPage.map(\.id) == ["surviving"] && nextMail == "next", "a deleted email leaves the rest of the Gmail page readable")
        _ = NSApplication.shared
        let viewport = PhotoScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        viewport.layoutSubtreeIfNeeded()
        for (amount, anchor) in [(CGFloat(2), NSPoint(x: 200, y: 180)), (CGFloat(3), NSPoint(x: 600, y: 420))] {
            let documentPoint = viewport.picture.convert(anchor, from: viewport)
            viewport.zoom(to: amount, at: anchor)
            let result = viewport.convert(documentPoint, from: viewport.picture)
            try check(abs(result.x - anchor.x) < 1 && abs(result.y - anchor.y) < 1, "photo zoom preserves cursor anchor at \(amount)x")
        }
        viewport.zoom(to: 1)
        try check(viewport.magnification == 1 && viewport.picture.frame.size == viewport.contentView.frame.size, "photo reset returns complete fitted canvas")
        print("\(count) checks passed. Live Google authorization still requires user credentials.")
    }
}

private final class GmailPageProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "gmail.googleapis.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let status: Int
        let payload: String
        switch url.lastPathComponent {
        case "messages":
            status = 200
            payload = #"{"messages":[{"id":"gone"},{"id":"surviving"}],"nextPageToken":"next"}"#
        case "surviving":
            status = 200
            payload = #"{"id":"surviving","snippet":"Hello","internalDate":"1000"}"#
        default:
            status = 404
            payload = #"{"error":{"message":"Message was deleted"}}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class CalendarConflictProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var postedID: String?

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "www.googleapis.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let method = request.httpMethod
        let status: Int
        let bytes: Data
        if method == "POST" {
            let body = request.httpBody ?? streamBody()
            let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            Self.lock.withLock { Self.postedID = object?["id"] as? String }
            status = 409
            bytes = Data()
        } else if method == "GET", Self.lock.withLock({ Self.postedID }) == url.lastPathComponent {
            status = 200
            let id = url.lastPathComponent
            bytes = Data(#"{"id":"\#(id)","summary":"Offline event","start":{"date":"2026-11-10"},"end":{"date":"2026-11-11"}}"#.utf8)
        } else {
            status = 400
            bytes = Data()
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    private func streamBody() -> Data {
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return bytes }
            bytes.append(contentsOf: buffer.prefix(count))
        }
    }
}
