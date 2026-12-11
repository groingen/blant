import Foundation
import AppKit

struct PickingSession: Decodable {
    var id: String
    var pickerUri: String?
    var mediaItemsSet: Bool?
    var expireTime: String?
    var pollingConfig: PollingConfig?
    struct PollingConfig: Decodable { var pollInterval: String?; var timeoutIn: String? }
    static func seconds(_ duration: String?, fallback: Double) -> Double {
        guard let duration, duration.hasSuffix("s"), let number = Double(duration.dropLast()), number.isFinite, number > 0 else { return fallback }
        return number
    }
}
struct PickedPhoto: Decodable {
    var id: String; var createTime: String?; var type: String?; var mediaFile: MediaFile
    struct MediaFile: Decodable {
        var baseUrl: String; var mimeType: String?; var filename: String?
        var mediaFileMetadata: Metadata?
        struct Metadata: Decodable {
            var videoMetadata: Video?
            struct Video: Decodable { var processingStatus: String? }
        }
    }

    var isVideo: Bool { type == "VIDEO" || mediaFile.mimeType?.hasPrefix("video/") == true }
}
struct SavedPhoto: Codable, Identifiable {
    var id: String; var title: String; var created: String?; var file: String; var video: Bool
    var videoFile: String?
    static func adjacentIndex(_ index: Int, step: Int, count: Int) -> Int? {
        guard count > 0 else { return nil }
        return ((index + step) % count + count) % count
    }
}
@MainActor final class PhotosLibrary: ObservableObject {
    @Published var items: [SavedPhoto] = []
    @Published var busy = false
    @Published var status = ""
    @Published var error: String?
    static var directory: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Briefing/SelectedPhotos", isDirectory: true) }
    private let root: URL
    init(loadSavedFiles: Bool = true, directory: URL? = nil) {
        root = directory ?? Self.directory
        guard loadSavedFiles else { return }
        if let data = try? Data(contentsOf: root.appendingPathComponent("index.json")), let saved = try? JSONDecoder().decode([SavedPhoto].self, from: data) {
            items = saved.filter { Self.fileURL($0, directory: root) != nil }
        }
    }
    static func fileURL(_ photo: SavedPhoto, directory: URL? = nil) -> URL? {
        guard photo.file == URL(fileURLWithPath: photo.file).lastPathComponent, photo.file.hasSuffix(".jpg") else { return nil }
        return (directory ?? Self.directory).appendingPathComponent(photo.file)
    }
    static func videoURL(_ photo: SavedPhoto, directory: URL? = nil) -> URL? {
        guard photo.video, let file = photo.videoFile, file.hasSuffix(".mp4"),
              file == URL(fileURLWithPath: file).lastPathComponent else { return nil }
        let url = (directory ?? Self.directory).appendingPathComponent(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    static func contentURL(_ base: String, video: Bool = false, poster: Bool = false) throws -> URL {
        let suffix = video ? "=dv" : poster ? "=w1600-h1600-no" : "=w1600-h1600"
        guard let url = URL(string: base + suffix), url.scheme == "https", let host = url.host,
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              host == "googleusercontent.com" || host.hasSuffix(".googleusercontent.com") else { throw BriefError.message("Google вернул неизвестный адрес медиафайла.") }
        return url
    }
    func image(_ photo: SavedPhoto) -> NSImage? { Self.fileURL(photo, directory: root).flatMap { NSImage(contentsOf: $0) } }
    private func persist(_ library: [SavedPhoto]) throws {
        let index = root.appendingPathComponent("index.json")
        try JSONEncoder().encode(library).write(to: index, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path)
        items = library
        NotificationCenter.default.post(name: .init("briefing.photos.changed"), object: nil)
    }

    @discardableResult
    func remove(_ id: String, trash: ((URL) throws -> URL)? = nil) throws -> Bool {
        guard !busy, let item = items.first(where: { $0.id == id }) else { return false }
        let files = [Self.fileURL(item, directory: root), Self.videoURL(item, directory: root)].compactMap { $0 }
        let manager = FileManager.default
        var moved: [(original: URL, trashed: URL)] = []
        do {
            for file in files where manager.fileExists(atPath: file.path) {
                if let trash {
                    moved.append((file, try trash(file)))
                } else {
                    var destination: NSURL?
                    try manager.trashItem(at: file, resultingItemURL: &destination)
                    if let destination { moved.append((file, destination as URL)) }
                }
            }
            try persist(items.filter { $0.id != id })
        } catch {
            for file in moved.reversed() { try? manager.moveItem(at: file.trashed, to: file.original) }
            throw error
        }
        error = nil
        status = ""
        return true
    }

    func select(auth: GoogleAuth) async {
        guard !busy else { return }; busy = true; error = nil
        defer { busy = false }
        let stamp = auth.sessionID
        let api = GoogleAPI(auth: auth, session: stamp)
        var sessionID: String?
        do {
            guard auth.hasPhotosAccess else { throw BriefError.message("Сначала подключите доступ к Google Photos кнопкой выше.") }
            status = "Открываю Google Photos…"
            let data = try await api.request("https://photospicker.googleapis.com/v1/sessions", method: "POST", body: [:])
            var session = try JSONDecoder().decode(PickingSession.self, from: data); sessionID = session.id
            guard let link = session.pickerUri.flatMap(URL.init(string:)), link.scheme == "https", link.host == "photos.google.com" else { throw BriefError.message("Google не вернул ссылку выбора фотографий.") }
            guard NSWorkspace.shared.open(link) else { throw BriefError.message("Не удалось открыть выбор фото в браузере.") }
            let timeout = min(PickingSession.seconds(session.pollingConfig?.timeoutIn, fallback: 600), 1800)
            let deadline = Date().addingTimeInterval(timeout)
            while session.mediaItemsSet != true {
                status = "Выберите фото и видео в Google Photos и нажмите «Готово»."
                guard Date() < deadline, session.expireTime.flatMap(Dates.parse).map({ $0 > Date() }) ?? true else { throw BriefError.message("Время выбора истекло. Откройте Google Photos ещё раз.") }
                let delay = min(max(1, PickingSession.seconds(session.pollingConfig?.pollInterval, fallback: 5)), max(1, deadline.timeIntervalSinceNow))
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                let data = try await api.request("https://photospicker.googleapis.com/v1/sessions/\(escapedPath(session.id))")
                session = try JSONDecoder().decode(PickingSession.self, from: data)
            }
            let picked = try await api.pages("https://photospicker.googleapis.com/v1/mediaItems", key: "mediaItems", query: ["sessionId": session.id, "pageSize": "100"], as: PickedPhoto.self)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var failed = 0; var added = 0; var firstFailure: String?
            for (index, photo) in picked.enumerated() {
                try Task.checkCancellation()
                guard auth.connected, auth.sessionID == stamp else { throw CancellationError() }
                status = "Загружаю \(index + 1) из \(picked.count)…"
                let existing = items.first(where: { $0.id == photo.id })
                if let existing, !photo.isVideo || Self.videoURL(existing, directory: root) != nil { continue }
                do {
                    try await importItem(photo, replacing: existing, auth: auth, stamp: stamp)
                    added += 1
                } catch is CancellationError { throw CancellationError() }
                catch { failed += 1; if firstFailure == nil { firstFailure = error.localizedDescription } }
            }
            status = "Загружено: \(added)." + (failed > 0 ? " Не удалось загрузить: \(failed)." : "")
            error = firstFailure
        } catch is CancellationError { status = "Выбор отменён." }
        catch { self.error = error.localizedDescription; status = "" }
        if let sessionID {
            let cleanup = Task { _ = try? await api.request("https://photospicker.googleapis.com/v1/sessions/\(escapedPath(sessionID))", method: "DELETE") }
            await cleanup.value
        }
    }

    private func importItem(_ picked: PickedPhoto, replacing existing: SavedPhoto?, auth: GoogleAuth, stamp: UUID) async throws {
        if picked.isVideo, let processing = picked.mediaFile.mediaFileMetadata?.videoMetadata?.processingStatus, processing != "READY" {
            throw BriefError.message("Google ещё обрабатывает один из роликов. Выберите его снова позже.")
        }
        let name = UUID().uuidString
        let poster = root.appendingPathComponent(name + ".jpg")
        let movie = picked.isVideo ? root.appendingPathComponent(name + ".mp4") : nil
        var saved = false
        defer {
            if !saved {
                try? FileManager.default.removeItem(at: poster)
                if let movie { try? FileManager.default.removeItem(at: movie) }
            }
        }
        let base = picked.mediaFile.baseUrl
        let result = try await fetchMedia(Self.contentURL(base, poster: picked.isVideo), auth: auth, stamp: stamp)
        guard result.status == 200, let bytes = result.data, let jpeg = await Task.detached(priority: .utility, operation: {
            NSBitmapImageRep(data: bytes)?.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        }).value else { throw BriefError.message("Не удалось загрузить изображение.") }
        try Task.checkCancellation()
        if let movie {
            let video = try await fetchMedia(Self.contentURL(base, video: true), to: movie, auth: auth, stamp: stamp)
            guard video.status == 200 else { throw BriefError.message(video.error ?? "Не удалось загрузить видео из Google Photos.") }
        }
        try Task.checkCancellation()
        guard auth.connected, auth.sessionID == stamp else { throw CancellationError() }
        try jpeg.write(to: poster, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: poster.path)
        let item = SavedPhoto(id: picked.id, title: picked.mediaFile.filename ?? "Google Photos", created: picked.createTime, file: poster.lastPathComponent, video: picked.isVideo, videoFile: movie?.lastPathComponent)
        var next = items
        if let index = next.firstIndex(where: { $0.id == item.id }) { next[index] = item }
        else { next.insert(item, at: 0) }
        try persist(next)
        saved = true
        if let existing, let file = Self.fileURL(existing, directory: root) { try? FileManager.default.removeItem(at: file) }
    }

    private func fetchMedia(_ url: URL, to file: URL? = nil, auth: GoogleAuth, stamp: UUID) async throws -> GoGoogle.Result {
        let token = try await auth.accessToken(for: stamp, force: false)
        let result = try await GoGoogle.send(url: url, method: "GET", token: token, videoFile: file)
        if result.status != 401 { return result }
        try Task.checkCancellation()
        let refreshed = try await auth.accessToken(for: stamp, force: true)
        return try await GoGoogle.send(url: url, method: "GET", token: refreshed, videoFile: file)
    }
}
