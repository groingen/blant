import Foundation
import WidgetKit
import AppIntents
import AppKit

struct WidgetPageIntent: AppIntent {
    static var title: LocalizedStringResource = "Перелистнуть виджет"
    @Parameter(title: "Раздел") var section: String
    @Parameter(title: "Размер") var size: String
    @Parameter(title: "Направление") var step: Int
    @Parameter(title: "Строк на странице") var rows: Int
    init() { section = "tasks"; size = "small"; step = 0; rows = 1 }
    init(section: String, size: String, step: Int, rows: Int) {
        self.section = section; self.size = size; self.step = step; self.rows = rows
    }
    static func key(_ section: String, _ size: String) -> String { "page.\(section).\(size)" }
    static func lastPage(count: Int, rows: Int) -> Int { max(0, count - 1) / max(1, rows) }
    func perform() async throws -> some IntentResult {
        guard ["tasks", "calendar"].contains(section), ["small", "medium", "large"].contains(size), step == 1 || step == -1 else { return .result() }
        let defaults = UserDefaults(suiteName: WidgetSnapshot.group)
        let key = Self.key(section, size)
        let maximum = section == "tasks" ? Self.lastPage(count: WidgetSnapshot.read().tasks.count, rows: rows) : 366
        let current = max(0, min(maximum, defaults?.integer(forKey: key) ?? 0))
        defaults?.set(max(0, min(maximum, current + step)), forKey: key)
        return .result()
    }
}

struct PendingWidgetTask: Codable {
    var listID: String; var taskID: String; var account: String? = nil
    static var directory: URL? { WidgetSnapshot.container?.appendingPathComponent("PendingTasks", isDirectory: true) }
    func enqueue(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(UUID().uuidString + ".json"), options: .atomic)
    }
    static func read(in directory: URL) -> [(URL, Self)] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url), let task = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
            return (url, task)
        }
    }
}

struct CompleteWidgetTask: AppIntent {
    static var title: LocalizedStringResource = "Выполнить задачу"
    @Parameter(title: "Список") var listID: String
    @Parameter(title: "Задача") var taskID: String
    @Parameter(title: "Аккаунт") var account: String
    init() { listID = ""; taskID = ""; account = "" }
    init(listID: String, taskID: String, account: String) { self.listID = listID; self.taskID = taskID; self.account = account }
    @MainActor func perform() async throws -> some IntentResult {
        guard !listID.isEmpty, !taskID.isEmpty, let directory = PendingWidgetTask.directory else { throw BriefError.message("Общее хранилище недоступно.") }
        guard !account.isEmpty, WidgetSnapshot.read().account == account else { throw BriefError.message("Обновите виджет после смены аккаунта Google.") }
        try PendingWidgetTask(listID: listID, taskID: taskID, account: account).enqueue(in: directory)
        if NSRunningApplication.runningApplications(withBundleIdentifier: "ru.briefing.desktop").isEmpty {
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "ru.briefing.desktop") else { throw BriefError.message("Откройте blant для синхронизации.") }
            let config = NSWorkspace.OpenConfiguration(); config.activates = true
            try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
        return .result()
    }
}

struct WidgetSnapshot: Codable {
    struct TaskItem: Codable, Equatable { var title: String; var date: Date?; var time: String?; var id: String? = nil; var listID: String? = nil
        var identity: String { (listID ?? "") + "/" + (id ?? title) }
    }
    struct EventItem: Codable, Equatable { var title: String; var start: Date; var end: Date; var allDay: Bool; var location: String? = nil }
    var tasks: [TaskItem] = []
    var events: [EventItem] = []
    var photos: [String] = []
    var updated: Date = Date()
    var account: String?
    var selectedPhoto: String?
    var pendingCount: Int?
    static let group = "CK94FG9MS6.ru.briefing.shared"
    static var container: URL? {
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }
    static func read() -> Self {
        guard let url = container?.appendingPathComponent("snapshot.json") else { NSLog("Briefing widgets: shared container unavailable"); return .init(updated: .distantPast) }
        do {
            let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            NSLog("Briefing widgets: loaded tasks=%ld events=%ld photos=%ld", value.tasks.count, value.events.count, value.photos.count)
            return value
        } catch { NSLog("Briefing widgets: snapshot read failed: %@", error.localizedDescription); return .init(updated: .distantPast) }
    }
    func photo(at index: Int) -> String? {
        if let selectedPhoto, photos.contains(selectedPhoto) { return selectedPhoto }
        guard !photos.isEmpty else { return nil }
        return photos[((index % photos.count) + photos.count) % photos.count]
    }

    static func validPhotoName(_ file: String) -> Bool {
        file == URL(fileURLWithPath: file).lastPathComponent && file.hasSuffix(".jpg")
    }
}

actor WidgetPublisher {
    private var revision = 0
    private var current: WidgetSnapshot?
    private var snapshotURL: URL? { WidgetSnapshot.container?.appendingPathComponent("snapshot.json") }
    private var defaults: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.group) }
    private var photosDirty = true
    private var tasksDirty = false

    private func write(_ snapshot: WidgetSnapshot) throws {
        guard let snapshotURL else { throw BriefError.message("Хранилище виджетов недоступно.") }
        try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: snapshotURL.path)
        current = snapshot
    }

    func publish(revision: Int, account: String, tasks: [BriefTask], events: [BriefEvent], times: [String: String], pendingCount: Int, photosChanged: Bool, reloadTasks: Bool) {
        photosDirty = photosDirty || photosChanged
        tasksDirty = tasksDirty || reloadTasks
        guard revision > self.revision, let directory = WidgetSnapshot.container else { return }
        self.revision = revision
        let old = current ?? WidgetSnapshot.read()
        let sameAccount = old.account == nil || old.account == account
        do {
            let taskItems = tasks.filter { !$0.isDone }.map {
                WidgetSnapshot.TaskItem(title: $0.title, date: $0.dueDate, time: times[$0.scheduleKey], id: $0.id, listID: $0.listID)
            }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            let eventItems = events.map {
                WidgetSnapshot.EventItem(title: $0.title, start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay, location: $0.location)
            }.sorted { $0.start < $1.start }
            var value = WidgetSnapshot(tasks: taskItems, events: eventItems, photos: sameAccount ? old.photos : [], account: account, selectedPhoto: sameAccount ? old.selectedPhoto : nil, pendingCount: pendingCount)
            if photosDirty || current == nil || !sameAccount {
                value.photos = try copyPhotos(to: directory)
                photosDirty = false
            }
            if sameAccount, value.selectedPhoto == nil, let legacy = defaults?.string(forKey: "widgetPhoto"), value.photos.contains(legacy) {
                value.selectedPhoto = legacy
            }
            if let selected = value.selectedPhoto, !value.photos.contains(selected) { value.selectedPhoto = nil }
            let reloadTasks = tasksDirty || old.tasks != value.tasks || old.pendingCount != value.pendingCount || old.account != account
            let reloadCalendar = old.events != value.events || old.account != account
            let reloadPhotos = old.photos != value.photos || old.selectedPhoto != value.selectedPhoto || old.account != account
            if reloadTasks || reloadCalendar || reloadPhotos || current == nil { try write(value) }
            if reloadTasks { WidgetCenter.shared.reloadTimelines(ofKind: "ru.briefing.tasks"); tasksDirty = false }
            if reloadCalendar { WidgetCenter.shared.reloadTimelines(ofKind: "ru.briefing.calendar") }
            if reloadPhotos { WidgetCenter.shared.reloadTimelines(ofKind: "ru.briefing.photos") }
        } catch { NSLog("Briefing widget snapshot: %@", error.localizedDescription); photosDirty = true }
    }

    func choosePhoto(_ file: String, account: String) throws {
        guard WidgetSnapshot.validPhotoName(file), let directory = WidgetSnapshot.container else {
            throw BriefError.message("Фотография недоступна виджету.")
        }
        var snapshot = current ?? WidgetSnapshot.read()
        guard snapshot.account == account else { throw BriefError.message("Виджет ещё обновляется. Попробуйте снова.") }
        let target = directory.appendingPathComponent("Photos", isDirectory: true)
        if !snapshot.photos.contains(file) || !FileManager.default.fileExists(atPath: target.appendingPathComponent(file).path) {
            snapshot.photos = try copyPhotos(to: directory)
        }
        guard snapshot.photos.contains(file) else { throw BriefError.message("Файл фотографии не найден.") }
        snapshot.selectedPhoto = file
        try write(snapshot)
        defaults?.set(file, forKey: "widgetPhoto")
        WidgetCenter.shared.reloadTimelines(ofKind: "ru.briefing.photos")
    }

    private func copyPhotos(to directory: URL) throws -> [String] {
        let fileManager = FileManager.default
        let source = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Briefing/SelectedPhotos")
        let target = directory.appendingPathComponent("Photos", isDirectory: true)
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let photos = ((try? fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []).filter { WidgetSnapshot.validPhotoName($0.lastPathComponent) }
        var available: [String] = []
        for file in photos {
            let name = file.lastPathComponent
            let destination = target.appendingPathComponent(name)
            do {
                if !fileManager.fileExists(atPath: destination.path) { try fileManager.copyItem(at: file, to: destination) }
                available.append(name)
            } catch { NSLog("Briefing: couldn't copy photo for widget: %@", error.localizedDescription) }
        }
        let names = Set(available)
        for old in try fileManager.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) where !names.contains(old.lastPathComponent) { try? fileManager.removeItem(at: old) }
        return available.sorted()
    }

    func clear(revision: Int, removePhotos: Bool) {
        guard revision > self.revision else { return }
        self.revision = revision
        current = nil
        photosDirty = true
        guard let directory = WidgetSnapshot.container else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("snapshot.json"))
        if removePhotos {
            defaults?.removeObject(forKey: "widgetPhoto")
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("Photos"))
            let local = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Briefing/SelectedPhotos")
            try? FileManager.default.removeItem(at: local)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
