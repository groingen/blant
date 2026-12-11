import SwiftUI
import Combine
import AppKit
import WebKit
import UniformTypeIdentifiers

enum AppearancePreset: String, CaseIterable {
    case custom, white, black

    static let key = "appearancePreset"
    static var current: Self { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .custom }
    var colorScheme: ColorScheme { self == .white ? .light : .dark }
    var title: LocalizedStringKey {
        switch self {
        case .custom: "Своя тема"
        case .white: "Чисто белый"
        case .black: "Чисто тёмный"
        }
    }

    func color(_ custom: Color, white: Color, black: Color) -> Color {
        switch self {
        case .custom: custom
        case .white: white
        case .black: black
        }
    }
}
enum Theme {
    static var ink: Color { AppearancePreset.current.color(Color(red: 0.96, green: 0.98, blue: 0.96), white: .black, black: .white) }
    static var muted: Color { AppearancePreset.current.color(Color(red: 0.64, green: 0.70, blue: 0.66), white: Color(white: 0.32), black: Color(white: 0.70)) }
    static var green: Color { AppearancePreset.current.color(Color(red: 0.85, green: 0.73, blue: 0.47), white: Color(white: 0.19), black: Color(white: 0.92)) }
    static var blue: Color { AppearancePreset.current.color(Color(red: 0.40, green: 0.73, blue: 0.80), white: Color(white: 0.34), black: Color(white: 0.75)) }
    static var lavender: Color { AppearancePreset.current.color(Color(red: 0.68, green: 0.61, blue: 0.85), white: Color(white: 0.29), black: Color(white: 0.81)) }
    static var base: Color {
        let defaults = UserDefaults.standard
        let custom = Color(red: 0.035 + (defaults.object(forKey: "themeRed") as? Double ?? 0.12) * 0.30,
                           green: 0.035 + (defaults.object(forKey: "themeGreen") as? Double ?? 0.20) * 0.30,
                           blue: 0.035 + (defaults.object(forKey: "themeBlue") as? Double ?? 0.17) * 0.30)
        return AppearancePreset.current.color(custom, white: .white, black: .black)
    }
    static var canvas: Color { AppearancePreset.current.color(base.opacity(0.35), white: .white, black: Color(white: 0.04)) }
    static var surface: Color { AppearancePreset.current.color(base.opacity(0.40), white: Color(white: 0.96), black: Color(white: 0.09)) }
    static var sidebar: Color { AppearancePreset.current.color(base.opacity(0.42), white: Color(white: 0.98), black: Color(white: 0.04)) }
    static var line: Color { AppearancePreset.current.color(Color(red: 0.72, green: 0.78, blue: 0.80).opacity(0.24), white: .black.opacity(0.13), black: .white.opacity(0.18)) }
}
struct Card<Content: View>: View {
    @AppStorage("glassOpacity", store: UserDefaults(suiteName: WidgetSnapshot.group)) private var glassOpacity = 0.55
    @ViewBuilder var content: Content
    var body: some View { content.padding(22).briefingGlass().overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line, lineWidth: 0.7)) }
}
struct PrimaryButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(BriefingGlassStyle())
    }
}
struct SoftButton: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Button(configuration).buttonStyle(BriefingGlassStyle()) }
}
enum SectionTab: String, CaseIterable {
    case overview = "Мой день", tasks = "Задачи", calendar = "Календарь", mail = "Почта", photos = "Google Photos", assistant = "Помощник"
    var icon: String { switch self { case .overview: return "house.fill"; case .tasks: return "checkmark.circle"; case .calendar: return "calendar"; case .mail: return "envelope"; case .photos: return "photo.on.rectangle.angled"; case .assistant: return "sparkles" } }
    var subtitle: String { switch self { case .overview: return "Ваш день. В вашем ритме."; case .tasks: return "Меньше держать в голове. Больше успевать."; case .calendar: return "Планы, встречи и время для себя"; case .mail: return "Ваш Gmail внутри blant"; case .photos: return "Выбранные моменты — рядом с вашими планами"; case .assistant: return "Превратите мысль в следующий шаг" } }
}
struct EditorSelection: Identifiable {
    let id = UUID(); var task: BriefTask?; var event: BriefEvent?; var eventMode = false; var parentTask: BriefTask?
}
struct RootView: View {
    @EnvironmentObject var store: BriefingStore
    @ObservedObject var auth: GoogleAuth
    @State private var tab = SectionTab.overview
    @State private var history: [SectionTab] = []
    @State private var returning = false
    @State private var completing: Set<String> = []
    @StateObject private var music = MusicBrowser()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("appLanguage") private var language = "ru"
    @AppStorage(AppearancePreset.key) private var appearance = AppearancePreset.custom
    @AppStorage("themeRed") private var themeRed = 0.12
    @AppStorage("themeGreen") private var themeGreen = 0.20
    @AppStorage("themeBlue") private var themeBlue = 0.17
    @AppStorage("backgroundBlur") private var backgroundBlur = 0
    @AppStorage("customBackground") private var customBackground = false
    @AppStorage("backgroundRevision") private var backgroundRevision = 0
    @State private var settings = false
    @State private var wallpaper: NSImage?
    private static let emblem = Bundle.main.url(forResource: "Emblem-lines", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    @State private var delivery = false
    @State private var editor: EditorSelection?
    @State private var search = ""
    @State private var showCompleted = false
    @State private var selectedMail: BriefMail?
    @State private var loadingMail = false
    @State private var mailReadError: String?
    @State private var mailSelection = UUID()
    @Environment(\.scenePhase) private var phase
    var canEdit: Bool { store.demo || auth.connected }
    var body: some View {
        GeometryReader { geometry in
            let _ = themeRed + themeGreen + themeBlue
            let scale = min(1, geometry.size.width / 1060, geometry.size.height / 880)
            let width = geometry.size.width / scale
            let height = geometry.size.height / scale
            workspace(width: width, height: height)
                .frame(width: width, height: height)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .clipped()
        }.frame(minWidth: 640, minHeight: 460).background(WindowChrome()).ignoresSafeArea(.container, edges: .top)
    }
    func workspace(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 0) {
        ZStack(alignment: .top) {
        HStack(spacing: 0) {
            sidebar.frame(width: 222)
            Rectangle().fill(Theme.line).frame(width: 1)
            VStack(spacing: 0) {
                header
                if store.demo { banner("ДЕМО-РЕЖИМ · Пример данных. Изменения не отправляются в Google.", icon: "eye", color: Theme.green) { store.leaveDemo() } }
                else if !auth.connected { banner("Подключите Google, чтобы видеть свои задачи, события и письма.", icon: "link", color: Theme.blue) { settings = true } }
                if let notice = store.notice { banner(notice, icon: "checkmark.circle", color: Theme.blue) { store.notice = nil } }
                Group {
                    switch tab {
                    case .overview: overview
                    case .tasks: tasksView
                    case .calendar: calendarView
                    case .mail: mailView
                    case .photos: PhotosView(auth: auth)
                    case .assistant: AssistantView().environmentObject(store)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.background { Theme.canvas }
        }.opacity(music.expanded ? 0 : 1).allowsHitTesting(!music.expanded).accessibilityHidden(music.expanded)
        VStack(spacing: 0) {
            if music.expanded {
                HStack {
                    Text("Яндекс Музыка").font(.headline)
                    Spacer()
                    Button { music.expanded = false } label: { Label("Закрыть музыку", systemImage: "xmark") }
                        .buttonStyle(SoftButton()).keyboardShortcut(.cancelAction).accessibilityIdentifier("music.close")
                }.padding(.horizontal, 20).frame(height: 54).background(Theme.sidebar)
            }
            if music.opened {
                MusicPage(browser: music).frame(width: width, height: music.expanded ? max(0, height - 130) : 0).clipped()
            }
        }.frame(width: width, height: music.expanded ? height - 76 : 0, alignment: .top).clipped().opacity(music.expanded ? 1 : 0).allowsHitTesting(music.expanded).accessibilityHidden(!music.expanded)
        }.frame(width: width, height: height - 76).clipped()
        MusicDock(browser: music)
            .frame(width: width, height: 76).clipped()
        }
        .background {
            GeometryReader { geometry in
                ZStack {
                    Theme.base
                    if appearance == .custom, customBackground, let image = wallpaper {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped().blur(radius: CGFloat(backgroundBlur) * 5).id(backgroundRevision)
                        Color.black.opacity(0.46)
                        Theme.base.opacity(0.2)
                    }
                }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }
        }
        .foregroundStyle(Theme.ink).tint(nil as Color?).preferredColorScheme(appearance.colorScheme)
        .background(BackSwipe(back: goBack, escape: { guard music.expanded else { return false }; music.expanded = false; return true }))
        .onChange(of: tab) { old, _ in
            if returning { returning = false } else { history.append(old) }
            search = ""; selectedMail = nil
        }
        .sheet(isPresented: $delivery) { SyncDeliveryView().environmentObject(store) }
        .sheet(isPresented: $settings) { SettingsView(auth: auth).environmentObject(store) }
        .sheet(item: $editor) { selection in EditorView(selection: selection).environmentObject(store) }
        .alert("Не удалось выполнить действие", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("Понятно") { store.error = nil } } message: { Text(store.error ?? "") }
        .task(id: customBackground ? backgroundRevision : -1) {
            let url = BackgroundSettings.imageURL
            let loaded = customBackground ? await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value : nil
            if !Task.isCancelled { wallpaper = loaded }
        }
        .task {
            if let url = AppDelegate.pendingURL { openSection(url) }
            if ProcessInfo.processInfo.arguments.contains("--demo") { store.showDemo() }
            store.start()
        }
        .onChange(of: phase) { _, value in if value == .active { Task { await store.sync() } } }
        .onChange(of: auth.connected) { _, value in if value && store.demo { store.leaveDemo() } }
        .onChange(of: auth.sessionID) { _, _ in resetMailSelection() }
        .onReceive(NotificationCenter.default.publisher(for: .openBriefingSettings)) { _ in settings = true }
        .onReceive(NotificationCenter.default.publisher(for: .init("briefing.photos.changed"))) { _ in store.publishWidgets(photosChanged: true) }
        .onReceive(NotificationCenter.default.publisher(for: .init("briefing.openSection"))) { notification in if let url = notification.object as? URL { openSection(url) } }
    }
    func openSection(_ url: URL) {
        guard url.scheme == "briefing" else { return }
        AppDelegate.pendingURL = nil
        music.expanded = false
        switch url.host { case "tasks": tab = .tasks; case "calendar": tab = .calendar; case "photos": tab = .photos; default: tab = .overview }
    }
    var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                if let emblem = Self.emblem {
                    Image(nsImage: emblem).renderingMode(.template).resizable().scaledToFit().foregroundStyle(Theme.green).frame(width: 57, height: 51).accessibilityLabel("blant")
                }
                VStack(alignment: .leading, spacing: 3) { Text("blant").font(.system(size: 24, weight: .medium, design: .serif)); Text("ЛИЧНАЯ ЛЕТОПИСЬ").font(.system(size: 8, weight: .semibold)).tracking(1.5).foregroundStyle(Theme.muted) }
            }.padding(.top, 26).padding(.bottom, 38).padding(.horizontal, 21)
            Text("ПРОСТРАНСТВО").font(.system(size: 9, weight: .semibold)).tracking(1.8).foregroundStyle(Theme.muted).padding(.horizontal, 25).padding(.bottom, 13)
            ForEach(SectionTab.allCases, id: \.self) { item in
                Button { tab = item } label: {
                    HStack(spacing: 13) {
                        Image(systemName: item.icon).font(.system(size: 18, weight: .medium)).frame(width: 23)
                        Text(LocalizedStringKey(item.rawValue)).font(.system(size: 13, weight: tab == item ? .semibold : .medium))
                        Spacer()
                        if item == .tasks && !store.activeTasks.isEmpty { Text("\(store.activeTasks.count)").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(Theme.green.opacity(0.09), in: Capsule()) }
                    }.foregroundStyle(.primary).padding(.horizontal, 13).padding(.vertical, 13).contentShape(Rectangle())
                }.buttonStyle(BriefingGlassStyle(strongerOutline: appearance == .white))
                    .padding(.horizontal, 13).padding(.bottom, 6).accessibilityIdentifier("nav.\(item)")
            }
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) { Circle().fill(auth.connected ? Theme.green : Theme.muted).frame(width: 6, height: 6); Text(LocalizedStringKey(store.demo ? "Демо-пространство" : auth.connected ? "Google подключён" : "Google не подключён")).font(.system(size: 11, weight: .medium)) }
                Text(store.syncDate.map { "Обновлено в " + Dates.label($0, "HH:mm") } ?? "Подключите один аккаунт\nдля трёх сервисов").font(.system(size: 10)).foregroundStyle(Theme.muted).lineSpacing(4)
                Button { settings = true } label: { Label("Настройки", systemImage: "slider.horizontal.3").font(.system(size: 12)) }.buttonStyle(SoftButton()).foregroundStyle(Theme.muted)
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading).briefingGlass(radius: 14, dark: true).padding(16)
            Text("Собрано для спокойного дня").font(.system(size: 9)).foregroundStyle(Theme.muted).padding(.horizontal, 25).padding(.bottom, 22)
        }.background(Theme.sidebar)
    }
    var header: some View {
        HStack(alignment: .center) {
            if tab != .overview {
                Button(action: goBack) { Image(systemName: "chevron.left") }.buttonStyle(SoftButton()).help("Назад").keyboardShortcut("[", modifiers: .command)
                Button { tab = .overview } label: { Label("Мой день", systemImage: "house") }.buttonStyle(SoftButton())
            }
            VStack(alignment: .leading, spacing: 7) { Text(LocalizedStringKey(tab.rawValue)).font(.system(size: 26, weight: .medium, design: .serif)); Text(LocalizedStringKey(tab.subtitle)).font(.system(size: 12)).foregroundStyle(Theme.muted) }
            Spacer()
            if !store.changes.isEmpty || !store.syncProblems.isEmpty {
                Button {
                    delivery = true
                } label: {
                    Label(store.changes.contains(where: \.needsReview) || !store.syncProblems.isEmpty ? "Проверить синхронизацию" : "Ожидает отправки",
                          systemImage: store.changes.contains(where: \.needsReview) || !store.syncProblems.isEmpty ? "exclamationmark.circle" : "arrow.triangle.2.circlepath")
                }.buttonStyle(SoftButton()).font(.system(size: 11))
            }
            if store.syncing { ProgressView().controlSize(.small); Text("Обновление").font(.system(size: 11)).foregroundStyle(Theme.muted) }
            Button { Task { await store.sync(force: true) } } label: { Image(systemName: "arrow.clockwise").font(.system(size: 14)) }.buttonStyle(SoftButton()).disabled(store.syncing || !auth.connected || store.demo).help("Обновить данные Google").accessibilityLabel("Обновить данные Google")
            Button { settings = true } label: { Image(systemName: auth.connected ? "person.crop.circle.fill" : "person.crop.circle.badge.plus").font(.system(size: 28)).foregroundStyle(Theme.green) }.buttonStyle(BriefingGlassStyle()).help("Аккаунт и настройки")
        }.padding(.horizontal, 30).padding(.vertical, 23)
    }
    func goBack() {
        if selectedMail != nil { selectedMail = nil; return }
        guard let previous = history.popLast() else { if tab != .overview { tab = .overview }; return }
        if previous != tab { returning = true; tab = previous }
    }
    func banner(_ text: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        HStack { Label(text, systemImage: icon).font(.system(size: 11)); Spacer(); Button(store.demo ? "Выйти из демо" : store.notice != nil ? "Скрыть" : "Подключить", action: action).buttonStyle(BriefingGlassStyle()).font(.system(size: 11, weight: .semibold)) }.foregroundStyle(color).padding(.horizontal, 18).padding(.vertical, 12).background(color.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 30).padding(.bottom, 14)
    }
    var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 22) {
                    NaturePlate(name: "Forest")
                    VStack(spacing: 12) {
                        Text(Dates.label(Date(), "EEEE, d MMMM").uppercased())
                            .font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Theme.green)
                        Text("Летопись вашего дня").font(.system(size: 34, weight: .medium, design: .serif))
                            .multilineTextAlignment(.center)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { overviewActions }
                            VStack(spacing: 8) { overviewActions }
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 16)
                    NaturePlate(name: "Mountains")
                }.padding(16).frame(maxWidth: .infinity).briefingGlass()
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.line, lineWidth: 0.8).allowsHitTesting(false))
                HStack(spacing: 16) {
                    statCard("Задачи", value: "\(store.activeTasks.count)", caption: "ждут вашего внимания", icon: "checkmark.circle.fill", color: Theme.green, target: .tasks)
                    statCard("Календарь", value: "\(store.events.filter { Calendar.current.isDateInToday($0.startDate) }.count)", caption: "событий сегодня", icon: "calendar", color: Theme.blue, target: .calendar)
                    statCard("Почта", value: "\(store.mail.filter(\.unread).count)", caption: "непрочитанных в загрузке", icon: "envelope.fill", color: Theme.lavender, target: .mail)
                }
                HStack(spacing: 12) {
                    ForEach([SectionTab.tasks, .calendar, .mail, .photos, .assistant], id: \.self) { destination in
                        Button { tab = destination } label: {
                            HStack(spacing: 10) {
                                Image(systemName: destination.icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.ink)
                                Text(LocalizedStringKey(destination.rawValue)).font(.system(size: 11, weight: .semibold)).lineLimit(1); Spacer(minLength: 0)
                            }.frame(maxWidth: .infinity, minHeight: 30)
                        }.buttonStyle(BriefingGlassStyle())
                    }
                }
                if !auth.connected && !store.demo {
                    Card {
                        HStack(spacing: 20) {
                            Image(systemName: "link.circle.fill").font(.system(size: 37)).foregroundStyle(Theme.green)
                            VStack(alignment: .leading, spacing: 7) { Text("Ваш Google. Ваше пространство.").font(.system(size: 17, weight: .semibold)); Text("Один вход — задачи, календарь и почта внутри приложения.\nВ настройках есть пошаговая инструкция подключения.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(4) }
                            Spacer()
                            VStack(spacing: 10) { Button("Подключить Google") { settings = true }.buttonStyle(PrimaryButton()); Button("Посмотреть демо") { store.showDemo() }.buttonStyle(BriefingGlassStyle()).font(.system(size: 11)).foregroundStyle(Theme.green) }
                        }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 2), alignment: .center, spacing: 16) {
                    Card {
                        VStack(alignment: .leading, spacing: 17) {
                            sectionHeading("Ближайшие задачи", action: "Все задачи") { tab = .tasks }
                            if store.activeTasks.isEmpty { empty("Можно выдохнуть", detail: "Здесь появятся ваши задачи", icon: "checkmark.circle") }
                            ForEach(store.activeTasks.prefix(4)) { task in taskRow(task, compact: true) }
                        }.frame(maxWidth: .infinity, minHeight: 208, alignment: .topLeading)
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 17) {
                            sectionHeading("Сегодня в календаре", action: "Календарь") { tab = .calendar; store.selectDay(Date()) }
                            let today = store.events.filter { Calendar.current.isDateInToday($0.startDate) }
                            if today.isEmpty { empty("Время для ваших планов", detail: "На сегодня событий нет", icon: "calendar") }
                            ForEach(today.prefix(4)) { event in eventRow(event) }
                        }.frame(maxWidth: .infinity, minHeight: 208, alignment: .topLeading)
                    }
                }
            }.padding(.horizontal, 30).padding(.bottom, 28)
        }
    }
    @ViewBuilder private var overviewActions: some View {
        Button { editor = .init(eventMode: false) } label: { Label("Добавить задачу", systemImage: "plus") }
            .buttonStyle(PrimaryButton()).disabled(!canEdit || store.lists.isEmpty)
        Button { tab = .assistant } label: { Label("Открыть помощника", systemImage: "sparkles") }
            .buttonStyle(SoftButton())
    }
    func statCard(_ title: String, value: String, caption: String, icon: String, color: Color, target: SectionTab) -> some View {
        Button { tab = target } label: {
            Card {
                VStack(alignment: .leading, spacing: 15) {
                    HStack { Image(systemName: icon).font(.system(size: 17)).foregroundStyle(color).frame(width: 35, height: 35).background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10)); Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .medium)); Spacer(); Image(systemName: "arrow.up.right").foregroundStyle(Theme.muted).font(.system(size: 10)) }
                    HStack(alignment: .firstTextBaseline, spacing: 10) { Text(value).font(.system(size: 30, weight: .semibold, design: .rounded)); Text(LocalizedStringKey(caption)).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(2) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.buttonStyle(BriefingGlassStyle())
    }
    func sectionHeading(_ title: String, action: String, perform: @escaping () -> Void) -> some View { HStack { Image(systemName: "leaf").foregroundStyle(Theme.green).font(.system(size: 13)); Text(LocalizedStringKey(title)).font(.system(size: 17, weight: .medium, design: .serif)); Spacer(); Button(LocalizedStringKey(action), action: perform).buttonStyle(SoftButton()).font(.system(size: 10)).foregroundStyle(Theme.green) } }
    func empty(_ title: String, detail: String, icon: String) -> some View {
        VStack(spacing: 10) { Image(systemName: icon).font(.system(size: 28, weight: .light)).foregroundStyle(Theme.green.opacity(0.5)); Text(LocalizedStringKey(title)).font(.system(size: 13, weight: .medium)); Text(LocalizedStringKey(detail)).font(.system(size: 11)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).padding(.vertical, 30)
    }
    func taskRow(_ task: BriefTask, compact: Bool = false) -> some View {
        let finishing = completing.contains(task.scheduleKey)
        let checked = task.isDone || finishing
        return HStack(alignment: .top, spacing: 12) {
            Button { complete(task) } label: { Image(systemName: checked ? "checkmark.circle.fill" : "circle").font(.system(size: 19, weight: .light)).foregroundStyle(checked ? Theme.green : Theme.muted.opacity(0.5)).contentTransition(.symbolEffect(.replace)) }.buttonStyle(BriefingGlassStyle()).disabled(store.busy || finishing || !canEdit).accessibilityLabel(checked ? "Вернуть задачу" : "Выполнить задачу")
            Button { editor = .init(task: task) } label: {
                VStack(alignment: .leading, spacing: 6) { Text(task.title).font(.system(size: 12, weight: .medium)).foregroundStyle(checked ? Theme.muted : Theme.ink).overlay(alignment: .leading) { GeometryReader { g in Rectangle().fill(Theme.green).frame(width: checked ? g.size.width : 0, height: 1).position(x: checked ? g.size.width / 2 : 0, y: g.size.height / 2) }.allowsHitTesting(false) }.frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) { if let due = task.dueDate { Label(Dates.label(due), systemImage: "calendar").foregroundStyle(due < Calendar.current.startOfDay(for: Date()) && !task.isDone ? Color.orange : Theme.muted) }; if !compact { Text(store.lists.first(where: { $0.id == task.listID })?.title ?? "") } }.font(.system(size: 10)).foregroundStyle(Theme.muted)
                    if !compact, let notes = task.notes, !notes.isEmpty { Text(notes).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(2) }
                    if let time = store.taskTimes[task.scheduleKey], task.due != nil { Label(time, systemImage: "clock").font(.system(size: 10)).foregroundStyle(Theme.green) }
                    if let parent = task.parent { Label(store.tasks.first(where: { $0.id == parent && $0.listID == task.listID })?.title ?? "Подзадача", systemImage: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(Theme.blue).lineLimit(1) }
                }.contentShape(Rectangle())
            }.buttonStyle(BriefingGlassStyle())
            if !compact && task.parent == nil && !checked { Button { editor = .init(parentTask: task) } label: { Image(systemName: "plus").foregroundStyle(Theme.muted) }.buttonStyle(SoftButton()).help("Добавить подзадачу").disabled(!canEdit) }
        }.padding(.vertical, 9).padding(.leading, task.parent == nil ? 0 : 22)
            .opacity(finishing ? 0.55 : 1)
            .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .move(edge: .trailing))))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: checked)
    }
    func complete(_ task: BriefTask) {
        guard !completing.contains(task.scheduleKey) else { return }
        Task {
            if !task.isDone {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { _ = completing.insert(task.scheduleKey) }
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 500))
            }
            await store.toggle(task)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { _ = completing.remove(task.scheduleKey) }
        }
    }
    var tasksView: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                Picker("Список", selection: $store.selectedList) { Text("Все списки").tag(""); ForEach(store.lists) { Text($0.title).tag($0.id) } }.frame(maxWidth: 260)
                TextField("Найти задачу", text: $search).textFieldStyle(.roundedBorder)
                Toggle("Завершённые", isOn: $showCompleted).toggleStyle(.checkbox).font(.system(size: 11))
                Button { editor = .init(eventMode: false) } label: { Label("Задача", systemImage: "plus") }.buttonStyle(PrimaryButton()).disabled(!canEdit || store.lists.isEmpty)
            }
            ScrollView {
                Card {
                    VStack(alignment: .leading, spacing: 3) {
                        let filtered = store.tasks.filter { (store.selectedList.isEmpty || $0.listID == store.selectedList) && (showCompleted || !$0.isDone) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)) }.sorted { if $0.isDone != $1.isDone { return !$0.isDone }; return ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
                        HStack { Text("ВАШИ ЗАДАЧИ").font(.system(size: 10, weight: .semibold)).tracking(1.5).foregroundStyle(Theme.muted); Spacer(); Text("\(filtered.count)").font(.system(size: 11)).foregroundStyle(Theme.muted) }.padding(.bottom, 15)
                        if filtered.isEmpty { empty("Пока здесь пусто", detail: canEdit ? "Добавьте задачу или выберите другой список" : "Подключите Google или откройте демо", icon: "checkmark.circle") }
                        ForEach(filtered) { task in taskRow(task); if task.id != filtered.last?.id { Divider().overlay(Theme.line) } }
                    }.animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: store.tasks.map { $0.id + ($0.status ?? "") })
                }
            }
        }.padding(.horizontal, 30).padding(.bottom, 25)
    }
    func eventRow(_ event: BriefEvent) -> some View {
        Button { if store.writableCalendars.contains(where: { $0.id == event.calendarID }) { editor = .init(event: event, eventMode: true) } } label: {
            HStack(alignment: .top, spacing: 13) {
                Text(event.isAllDay ? "ДЕНЬ" : Dates.label(event.startDate, "HH:mm")).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.muted).frame(width: 46, alignment: .leading)
                RoundedRectangle(cornerRadius: 2).fill(Theme.green).frame(width: 3, height: 37)
                VStack(alignment: .leading, spacing: 6) { Text(event.title).font(.system(size: 12, weight: .medium)); Text(event.location.flatMap { $0.isEmpty ? nil : $0 } ?? (store.calendars.first(where: { $0.id == event.calendarID })?.summary ?? "")).font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(1) }
                Spacer(minLength: 0)
            }.padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(BriefingGlassStyle())
    }
    var calendarView: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 17) {
                Card { MonthView(selected: store.selectedDay, events: store.events, select: store.selectDay) }
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("КАЛЕНДАРИ").font(.system(size: 10, weight: .semibold)).tracking(1.5).foregroundStyle(Theme.muted)
                        ForEach(store.calendars) { c in HStack { Circle().fill(Theme.green).frame(width: 7, height: 7); Text(c.summary).font(.system(size: 11)); Spacer(); if !c.writable { Image(systemName: "lock").font(.system(size: 9)).foregroundStyle(Theme.muted) } } }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(width: 300)
            Card {
                VStack(alignment: .leading, spacing: 20) {
                    HStack { VStack(alignment: .leading, spacing: 5) { Text(Dates.label(store.selectedDay, "d MMMM")).font(.system(size: 23, weight: .semibold)); Text(Dates.label(store.selectedDay, "EEEE").capitalized).font(.system(size: 11)).foregroundStyle(Theme.muted) }; Spacer(); Button { store.selectDay(Date()) } label: { Text("Сегодня") }.buttonStyle(SoftButton()); Button { editor = .init(eventMode: true) } label: { Image(systemName: "plus") }.buttonStyle(PrimaryButton()).disabled(!canEdit || store.writableCalendars.isEmpty) }
                    Divider()
                    ScrollView {
                        let events = store.dayEvents
                        if events.isEmpty {
                            if store.loadingCalendar { ProgressView("Загружаю расписание…").frame(maxWidth: .infinity).padding(.vertical, 30) }
                            else if let problem = store.syncProblems[.calendar] { Text(problem).foregroundStyle(Theme.muted) }
                            else { empty("День открыт для планов", detail: "Добавьте событие кнопкой +", icon: "calendar.badge.plus") }
                        }
                        ForEach(events) { event in eventRow(event); Divider() }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(.horizontal, 30).padding(.bottom, 26)
    }
    private func resetMailSelection() {
        mailSelection = UUID()
        selectedMail = nil
        mailReadError = nil
        loadingMail = false
    }

    private func searchInbox() {
        guard !store.mailSearching else { return }
        resetMailSelection()
        Task { await store.searchMail() }
    }

    var mailView: some View {
        VStack(spacing: 15) {
            HStack {
                TextField("Поиск Gmail: отправитель, тема или запрос from:…", text: $store.mailQuery).textFieldStyle(.roundedBorder).onSubmit(searchInbox)
                Button("Найти", action: searchInbox).buttonStyle(SoftButton()).disabled(store.mailSearching || store.demo || !auth.connected)
            }
            HSplitView {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        if store.mailSearching { ProgressView().controlSize(.small).padding() }
                        if let problem = store.syncProblems[.mail] { Text(problem).font(.system(size: 11)).foregroundStyle(Theme.muted).padding(10) }
                        else if store.mail.isEmpty && !store.mailSearching { empty("Писем пока нет", detail: "Подключите Gmail или измените поиск", icon: "envelope") }
                        ForEach(store.mail) { message in
                            Button {
                                let selection = UUID(); mailSelection = selection; selectedMail = nil; mailReadError = nil; loadingMail = true
                                Task {
                                    let result: Result<BriefMail, Error>
                                    do { result = .success(try await store.openMail(message)) }
                                    catch { result = .failure(error) }
                                    guard mailSelection == selection else { return }
                                    switch result {
                                    case .success(let full): selectedMail = full
                                    case .failure(let error): mailReadError = error.localizedDescription
                                    }
                                    loadingMail = false
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack { if message.unread { Circle().fill(Theme.blue).frame(width: 6, height: 6) }; Text(message.sender).lineLimit(1).font(.system(size: 11, weight: message.unread ? .bold : .medium)); Spacer(); Text(Dates.label(message.date, "d MMM")).font(.system(size: 9)).foregroundStyle(Theme.muted) }
                                    Text(message.subject).font(.system(size: 12, weight: message.unread ? .semibold : .regular)).lineLimit(2)
                                    Text(message.snippet ?? "").font(.system(size: 10)).foregroundStyle(Theme.muted).lineLimit(2)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(selectedMail?.id == message.id ? Theme.green.opacity(0.08) : Theme.surface, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
                            }.buttonStyle(BriefingGlassStyle())
                        }
                        if store.nextMailPage != nil { Button("Загрузить ещё 30 писем") { Task { await store.searchMail(more: true) } }.buttonStyle(SoftButton()).disabled(store.mailSearching) }
                    }.padding(.trailing, 10)
                }.frame(minWidth: 270, idealWidth: 310, maxWidth: 370)
                Card {
                    Group {
                        if loadingMail { VStack(spacing: 13) { ProgressView(); Text("Загружаю письмо…").font(.system(size: 12)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
                        else if let selectedMail { MailDetailView(message: selectedMail) }
                        else if let mailReadError { Text(mailReadError).foregroundStyle(Theme.muted).textSelection(.enabled) }
                        else { empty("Выберите письмо", detail: "Оно откроется здесь, внутри приложения", icon: "envelope.open").frame(maxHeight: .infinity) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.padding(.leading, 12).frame(minWidth: 340)
            }
        }.padding(.horizontal, 30).padding(.bottom, 25)
    }
}
struct MonthView: View {
    var selected: Date; var events: [BriefEvent]; var select: (Date) -> Void
    var month: Date { Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: selected))! }
    var days: [Date?] {
        var cal = Calendar.current; cal.firstWeekday = 2
        let offset = (cal.component(.weekday, from: month) + 5) % 7
        let count = cal.range(of: .day, in: .month, for: month)!.count
        return Array(repeating: nil, count: offset) + (0..<count).map { cal.date(byAdding: .day, value: $0, to: month) }
    }
    var body: some View {
        let days = days
        let cal = Calendar.current
        let bounds = events.map { ($0.startDate, $0.endDate) }
        VStack(spacing: 20) {
            HStack { Text(Dates.label(month, "LLLL yyyy").capitalized).font(.system(size: 14, weight: .semibold)); Spacer(); Button { select(Calendar.current.date(byAdding: .month, value: -1, to: month)!) } label: { Image(systemName: "chevron.left") }; Button { select(Calendar.current.date(byAdding: .month, value: 1, to: month)!) } label: { Image(systemName: "chevron.right") } }.buttonStyle(BriefingGlassStyle())
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 7) {
                ForEach(["П", "В", "С", "Ч", "П", "С", "В"].indices, id: \.self) { i in Text(["П", "В", "С", "Ч", "П", "С", "В"][i]).font(.system(size: 10)).foregroundStyle(Theme.muted).frame(height: 20) }
                ForEach(days.indices, id: \.self) { i in
                    if let date = days[i] {
                        let active = Calendar.current.isDate(date, inSameDayAs: selected)
                        let nextDay = cal.date(byAdding: .day, value: 1, to: date)!
                        let hasEvents = bounds.contains { $0.0 < nextDay && $0.1 > date }
                        Button { select(date) } label: {
                            VStack(spacing: 3) { Text("\(cal.component(.day, from: date))").font(.system(size: 11, weight: active || cal.isDateInToday(date) ? .bold : .regular)); Circle().fill(hasEvents ? (active ? Theme.sidebar : Theme.green) : .clear).frame(width: 3, height: 3) }.frame(maxWidth: .infinity).frame(height: 29).foregroundStyle(active ? Theme.sidebar : cal.isDateInToday(date) ? Theme.green : Theme.ink).background(active ? Theme.green : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(BriefingGlassStyle())
                    } else { Color.clear.frame(height: 29) }
                }
            }
        }
    }
}
struct MailDetailView: View {
    let message: BriefMail
    var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                Text(message.subject).font(.system(size: 21, weight: .semibold)).textSelection(.enabled)
                VStack(alignment: .leading, spacing: 7) { Text(message.sender).font(.system(size: 11, weight: .medium)); Text(Dates.label(message.date, "d MMMM yyyy, HH:mm")).font(.system(size: 10)).foregroundStyle(Theme.muted); let to = message.payload?.header("To") ?? ""; if !to.isEmpty { Text("Кому: " + to).font(.system(size: 10)).foregroundStyle(Theme.muted) } }.textSelection(.enabled)
                Divider()
                if let html = message.payload?.bodyText(preferred: "text/html"), !html.isEmpty {
                    MailHTMLView(html: html).clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    ScrollView { Text(message.payload?.readablePlainText ?? message.snippet ?? "Текст письма отсутствует.").font(.system(size: 13)).lineSpacing(6).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: .infinity)
                }
                if let attachments = message.payload?.attachments, !attachments.isEmpty { Divider(); Label("Вложения: " + attachments.joined(separator: ", "), systemImage: "paperclip").font(.system(size: 11)).foregroundStyle(Theme.muted); Text("Скачивание вложений пока не добавлено.").font(.system(size: 10)).foregroundStyle(Theme.muted) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct MailHTMLView: NSViewRepresentable {
    let html: String
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        let prefix = """
        <!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'"><meta name="viewport" content="width=device-width, initial-scale=1"><style>body { margin: 16px; color: #202020; background: white; font: 14px -apple-system, sans-serif; overflow-wrap: anywhere; } img, table { max-width: 100%; } img:not([src^="data:"]) { display: none !important; }</style></head><body>
        """
        view.loadHTMLString(prefix + html + "</body></html>", baseURL: nil)
    }
    final class Coordinator: NSObject, WKNavigationDelegate {
        var html: String?
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated {
                if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
                decisionHandler(.cancel)
            } else { decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel) }
        }
    }
}
extension Notification.Name { static let openBriefingSettings = Notification.Name("openBriefingSettings") }
