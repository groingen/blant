import SwiftUI
import AVKit
import UniformTypeIdentifiers

struct PhotosView: View {
    @EnvironmentObject var store: BriefingStore
    @ObservedObject var auth: GoogleAuth
    @StateObject private var library = PhotosLibrary()
    @State private var operation: Task<Void, Never>?
    @State private var selected: SavedPhoto?
    @State private var pendingRemoval: SavedPhoto?
    @State private var connecting = false
    @State private var search = ""
    private var visiblePhotos: [SavedPhoto] { library.items.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 25) {
                    Image(systemName: "photo.stack.fill").font(.system(size: 66, weight: .light)).foregroundStyle(Theme.lavender).frame(width: 140, height: 140).background(Theme.lavender.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 13) {
                        Text("ВАША КОЛЛЕКЦИЯ").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(Theme.green)
                        Text("Моменты, которые рядом.").font(.system(size: 30, weight: .heavy))
                        Text("Выберите фото и видео в Google Photos. Они будут доступны здесь даже без интернета.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(4)
                        HStack {
                            if !auth.hasPhotosAccess {
                                Button(LocalizedStringKey(connecting ? "Ожидаю вход…" : "Подключить Google Photos")) {
                                    connecting = true
                                    operation = Task { do { try await auth.signIn(includePhotos: true) } catch { library.error = error.localizedDescription }; connecting = false }
                                }.buttonStyle(PrimaryButton()).disabled(!auth.hasClient || connecting || auth.authorizing || store.demo)
                            } else {
                                Button { operation = Task { await library.select(auth: auth) } } label: { Label("Выбрать фото и видео", systemImage: "plus") }.buttonStyle(PrimaryButton()).disabled(library.busy || store.demo)
                            }
                            if library.busy || connecting { Button("Отменить") { operation?.cancel(); if connecting { auth.cancelSignIn() } }.buttonStyle(SoftButton()) }
                        }
                    }; Spacer(minLength: 0)
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [Theme.blue.opacity(0.12), Theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12))
                if !auth.hasPhotosAccess {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ещё один шаг в вашем Google Cloud").font(.system(size: 15, weight: .bold))
                            Text("1. В Library включите Google Photos Picker API.\n2. В Google Auth Platform → Data access добавьте разрешение ниже.\n3. Нажмите «Подключить Google Photos» и войдите в тот же аккаунт.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(5)
                            Text("https://www.googleapis.com/auth/photospicker.mediaitems.readonly").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.green).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if store.demo { Text("Выбор личных фото доступен после выхода из демо и подключения Google.").font(.system(size: 12)).foregroundStyle(Theme.green) }
                if let error = library.error { Text(error).font(.system(size: 12)).foregroundStyle(.orange).textSelection(.enabled) }
                if !library.status.isEmpty { HStack { if library.busy { ProgressView().controlSize(.small) }; Text(library.status).font(.system(size: 12)).foregroundStyle(Theme.green) } }
                HStack { Text("Выбранные фото и видео").font(.system(size: 23, weight: .bold)); Spacer(); TextField("Поиск по имени", text: $search).textFieldStyle(.roundedBorder).frame(width: 230); Text("\(library.items.count)").foregroundStyle(Theme.muted) }
                if library.items.isEmpty {
                    VStack(spacing: 15) { Image(systemName: "photo.on.rectangle.angled").font(.system(size: 50, weight: .ultraLight)).foregroundStyle(Theme.green); Text("Здесь будут ваши фото и видео").font(.system(size: 18, weight: .semibold)) }.frame(maxWidth: .infinity).padding(.vertical, 50)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                        ForEach(visiblePhotos) { photo in
                            Button { selected = photo } label: {
                                VStack(alignment: .leading, spacing: 11) {
                                    if let image = library.image(photo) {
                                        Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                                            GeometryReader { geometry in
                                                Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                                            }
                                        }.clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    else { Color.clear.aspectRatio(1, contentMode: .fit).overlay { Image(systemName: "photo").foregroundStyle(Theme.muted) } }
                                }
                                .overlay {
                                    if photo.video {
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 30, weight: .medium))
                                            .foregroundStyle(.white, .black.opacity(0.65))
                                            .accessibilityHidden(true)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).padding(4).background(Theme.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                            }.buttonStyle(BriefingGlassStyle())
                                .accessibilityLabel(photo.video ? Text("Открыть видео") : Text("Открыть фотографию"))
                                .help(photo.video ? Text("Открыть видео") : Text("Открыть и увеличить"))
                                .contextMenu {
                                    if let url = photo.video ? PhotosLibrary.videoURL(photo) : PhotosLibrary.fileURL(photo) {
                                        Button("Скачать") { save(photo, from: url) }
                                        ShareLink("Поделиться", item: url)
                                    }
                                    if !photo.video {
                                        Button("Добавить на виджет") {
                                            Task {
                                                do {
                                                    try await store.chooseWidgetPhoto(photo.file)
                                                    library.error = nil
                                                    library.status = "Фото выбрано для виджета."
                                                } catch { library.error = error.localizedDescription }
                                            }
                                        }
                                    }
                                    Divider()
                                    Button("Удалить из галереи…", role: .destructive) { pendingRemoval = photo }
                                        .disabled(library.busy)
                                }
                        }
                    }
                }
            }.padding(.horizontal, 30).padding(.bottom, 30)
        }.sheet(item: $selected) { photo in
            PhotoZoom(photos: visiblePhotos, selected: photo, library: library) { selected = nil }
        }
        .galleryRemovalAlert($pendingRemoval) { photo in
            do { try library.remove(photo.id) }
            catch { library.error = error.localizedDescription }
        }
        .onDisappear { operation?.cancel(); if connecting { auth.cancelSignIn() } }
        .onChange(of: store.photoLibraryRevision) { _, _ in operation?.cancel(); selected = nil; pendingRemoval = nil; library.items = [] }
        .onChange(of: auth.connected) { _, connected in if !connected { operation?.cancel(); library.items = [] } }
    }
    private func save(_ photo: SavedPhoto, from source: URL) {
        let panel = NSSavePanel()
        let title = URL(fileURLWithPath: photo.title).deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = (title.isEmpty ? "Google Photos" : title) + "." + source.pathExtension
        panel.allowedContentTypes = photo.video ? [.mpeg4Movie] : [.jpeg]
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        Task {
            do {
                try await Task.detached(priority: .utility) {
                    let fm = FileManager.default
                    let temp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
                    defer { try? fm.removeItem(at: temp) }
                    let copy = temp.appendingPathComponent(destination.lastPathComponent)
                    try fm.copyItem(at: source, to: copy)
                    if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: copy) }
                    else { try fm.moveItem(at: copy, to: destination) }
                }.value
            } catch { library.error = error.localizedDescription }
        }
    }
}

private extension View {
    func galleryRemovalAlert(_ selection: Binding<SavedPhoto?>, remove: @escaping (SavedPhoto) -> Void) -> some View {
        alert("Удалить из галереи Blant?", isPresented: Binding(
            get: { selection.wrappedValue != nil },
            set: { if !$0 { selection.wrappedValue = nil } }
        ), presenting: selection.wrappedValue) { photo in
            Button("Отмена", role: .cancel) {}
            Button("В корзину", role: .destructive) { remove(photo) }
        } message: { photo in
            Text("\(photo.title) переместится в Корзину на Mac. Оригинал останется в Google Photos.")
        }
    }
}

struct PhotoZoom: View {
    @ObservedObject var library: PhotosLibrary
    var close: () -> Void
    @State private var photos: [SavedPhoto]
    @State private var currentID: String
    @State private var zoom: CGFloat = 1
    @State private var pendingRemoval: SavedPhoto?
    @State private var removalError: String?
    init(photos: [SavedPhoto], selected: SavedPhoto, library: PhotosLibrary, close: @escaping () -> Void) {
        self.library = library; self.close = close
        _photos = State(initialValue: photos)
        _currentID = State(initialValue: selected.id)
    }
    private var index: Int { photos.firstIndex { $0.id == currentID } ?? 0 }
    private var current: SavedPhoto? { photos.indices.contains(index) ? photos[index] : nil }
    private var size: CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1400, height: 1050)
        return CGSize(width: min(1275, screen.width - 48), height: min(975, screen.height - 60))
    }
    private func move(_ step: Int) {
        guard let next = SavedPhoto.adjacentIndex(index, step: step, count: photos.count) else { return }
        currentID = photos[next].id; zoom = 1
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(SoftButton()).accessibilityLabel("Предыдущий файл").keyboardShortcut(current?.video == true ? nil : KeyboardShortcut(.leftArrow, modifiers: [])).disabled(photos.count < 2)
                Text("\(photos.isEmpty ? 0 : index + 1) / \(photos.count)").monospacedDigit().frame(minWidth: 65)
                Button { move(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(SoftButton()).accessibilityLabel("Следующий файл").keyboardShortcut(current?.video == true ? nil : KeyboardShortcut(.rightArrow, modifiers: [])).disabled(photos.count < 2)
                if current?.video != true {
                    Divider().frame(height: 22)
                    Button { zoom = max(1, zoom - 0.5) } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(SoftButton()).accessibilityLabel("Уменьшить")
                    Text("\(Int(zoom * 100))% ").monospacedDigit().frame(width: 60)
                    Button { zoom = min(5, zoom + 0.5) } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(SoftButton()).accessibilityLabel("Увеличить")
                    Button("Сбросить") { zoom = 1 }.buttonStyle(SoftButton())
                }
                Spacer()
                if let current {
                    Button(role: .destructive) {
                        pendingRemoval = current
                    } label: { Image(systemName: "trash") }
                        .buttonStyle(SoftButton())
                        .help("Удалить из галереи…")
                        .accessibilityLabel("Удалить из галереи…")
                        .disabled(library.busy)
                }
                Button("Закрыть", action: close).buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
            }
            if let removalError { Text(removalError).font(.caption).foregroundStyle(Theme.muted) }
            if let current, current.video {
                if let url = PhotosLibrary.videoURL(current) {
                    GalleryVideo(url: url).id(currentID)
                } else {
                    VStack(spacing: 12) {
                        if let poster = library.image(current) {
                            Image(nsImage: poster).resizable().scaledToFit().frame(maxHeight: 420)
                        }
                        Text("Выберите это видео в Google Photos ещё раз, чтобы загрузить ролик.")
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let current, let image = library.image(current) {
                PhotoCanvas(image: image, zoom: $zoom).id(currentID).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Фотография недоступна").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(20).frame(width: size.width, height: size.height).background(Theme.canvas).foregroundStyle(Theme.ink)
            .galleryRemovalAlert($pendingRemoval) { photo in
                do {
                    guard try library.remove(photo.id) else { return }
                    let oldIndex = index
                    photos.removeAll { $0.id == photo.id }
                    if photos.isEmpty { close() }
                    else { currentID = photos[min(oldIndex, photos.count - 1)].id; zoom = 1 }
                    removalError = nil
                } catch { removalError = error.localizedDescription }
            }
    }
}

private struct GalleryVideo: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.updatesNowPlayingInfoCenter = false
        view.player = AVPlayer(url: url)
        view.player?.play()
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

private struct PhotoCanvas: NSViewRepresentable {
    let image: NSImage
    @Binding var zoom: CGFloat
    func makeNSView(context: Context) -> PhotoScrollView {
        let view = PhotoScrollView()
        view.picture.image = image
        view.onZoom = { value in DispatchQueue.main.async { zoom = value } }
        return view
    }
    func updateNSView(_ view: PhotoScrollView, context: Context) {
        if abs(view.magnification - zoom) > 0.001 { view.zoom(to: zoom) }
    }
}
