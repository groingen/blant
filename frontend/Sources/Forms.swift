import SwiftUI
import AppKit
import UniformTypeIdentifiers
import WidgetKit

struct AssistantView: View {
    @EnvironmentObject var store: BriefingStore
    @AppStorage(AppearancePreset.key) private var appearance = AppearancePreset.custom
    @State private var input = ""
    var actionCaption: String {
        guard let a = store.pendingAction else { return "" }
        switch a.kind { case "create_task": return "Новая задача"; case "create_event": return "Новое событие · 1 час"; case "complete_task": return "Завершить задачу"; case "rename_task": return "Новое название задачи"; default: return "Новое название события" }
    }
    var body: some View {
        let isBlack = appearance == .black
        let assistantBubble = isBlack ? Color(white: 0.20) : Theme.canvas
        let userBubble = isBlack ? Color(white: 0.25) : Theme.green.opacity(0.09)
        let composerFill = isBlack ? Color(white: 0.12) : Theme.surface
        let prompt: LocalizedStringKey = "Например: Задача: купить билеты завтра"
        VStack(spacing: 17) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.system(size: 21)).foregroundStyle(Theme.green).frame(width: 43, height: 43).background(Theme.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) { Text("Помощник blant").font(.system(size: 14, weight: .semibold)); Text("Команды на русском · без API-ключа · работает локально").font(.system(size: 10)).foregroundStyle(Theme.muted) }
                Spacer(); Button("Что умеет") { store.sendCommand("Помощь") }.buttonStyle(SoftButton())
            }
            Card {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            ForEach(store.messages) { message in
                                HStack(alignment: .top, spacing: 10) {
                                    if message.isUser { Spacer(minLength: 65) }
                                    else { Image(systemName: "sparkle").foregroundStyle(Theme.green).padding(.top, 13) }
                                    Text(message.text).font(.system(size: 13)).lineSpacing(5).textSelection(.enabled)
                                        .padding(15)
                                        .background(message.isUser ? userBubble : assistantBubble, in: RoundedRectangle(cornerRadius: 14))
                                        .frame(maxWidth: 650, alignment: .leading)
                                    if !message.isUser { Spacer(minLength: 30) }
                                }.id(message.id)
                            }
                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(.vertical, 4)
                    }.onChange(of: store.messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                }
            }.frame(maxHeight: .infinity)
            if let action = store.pendingAction {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { Label(actionCaption, systemImage: action.kind.contains("event") ? "calendar" : "checkmark.circle").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.green); Spacer(); Button { store.pendingAction = nil } label: { Image(systemName: "xmark") }.buttonStyle(BriefingGlassStyle()).foregroundStyle(Theme.muted) }
                        Text(action.title).font(.system(size: 16, weight: .semibold))
                        HStack(spacing: 18) {
                            if !action.date.isEmpty { Text(action.kind == "create_event" ? Dates.parse(action.date).map { Dates.label($0, "d MMMM, HH:mm") } ?? action.date : action.date).font(.system(size: 12)).foregroundStyle(Theme.muted) }
                            if action.kind == "create_task" { Picker("Список", selection: $store.selectedList) { ForEach(store.lists) { Text($0.title).tag($0.id) } }.frame(maxWidth: 260) }
                            if action.kind == "create_event" { Picker("Календарь", selection: $store.selectedCalendar) { ForEach(store.writableCalendars) { Text($0.summary).tag($0.id) } }.frame(maxWidth: 310) }
                            Spacer(); Button(store.demo ? "Выполнить в демо" : "Сохранить в Google") { Task { await store.confirmAction() } }.buttonStyle(PrimaryButton()).disabled(store.busy || (!store.demo && !store.auth.connected) || (action.kind == "create_task" && store.selectedList.isEmpty) || (action.kind == "create_event" && store.selectedCalendar.isEmpty))
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                TextField(prompt, text: $input, prompt: Text(prompt).foregroundColor(Theme.muted))
                    .textFieldStyle(.plain).font(.system(size: 13)).onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 15, weight: .semibold)).frame(width: 17, height: 18) }.buttonStyle(PrimaryButton()).disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.busy)
            }.padding(13).background(composerFill, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
            Text("Это локальный командный помощник. Подписка ChatGPT и доступ к этому чату в приложение не переносятся.").font(.system(size: 9)).foregroundStyle(Theme.muted)
        }.foregroundStyle(Theme.ink).padding(.horizontal, 30).padding(.bottom, 22)
    }
    func send() { guard !store.busy else { return }; store.sendCommand(input); input = "" }
}
struct EditorView: View {
    @AppStorage(AppearancePreset.key) private var appearance = AppearancePreset.custom
    @EnvironmentObject var store: BriefingStore
    @Environment(\.dismiss) var dismiss
    let selection: EditorSelection
    var closeWindow: (() -> Void)? = nil
    @State private var title = ""
    @State private var notes = ""
    @State private var location = ""
    @State private var parent = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var hasTime = false
    @State private var taskTime = Date()
    @State private var allDay = false
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(3600)
    @State private var localError: String?
    var isNew: Bool { selection.task == nil && selection.event == nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 23) {
            HStack { VStack(alignment: .leading, spacing: 7) { Text(LocalizedStringKey(selection.eventMode ? (isNew ? "Новое событие" : "Изменить событие") : (isNew ? "Новая задача" : "Изменить задачу"))).font(.system(size: 25, weight: .bold)); Text(store.demo ? "Изменения останутся в демо" : "Будет сохранено в вашем Google").font(.system(size: 12)).foregroundStyle(Theme.muted) }; Spacer(); Image(systemName: selection.eventMode ? "calendar" : "checkmark.circle").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.green) }
            VStack(alignment: .leading, spacing: 16) {
                TextField("Название", text: $title).textFieldStyle(.roundedBorder).font(.system(size: 16))
                if selection.eventMode {
                    Picker("Календарь", selection: $parent) { ForEach(store.writableCalendars) { Text($0.summary).tag($0.id) } }.disabled(!isNew)
                    Toggle("Весь день", isOn: $allDay).toggleStyle(.checkbox)
                    DatePicker("Начало", selection: $start, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                    DatePicker(allDay ? "Последний день" : "Окончание", selection: $end, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                    TextField("Место (необязательно)", text: $location).textFieldStyle(.roundedBorder)
                    Text("Часовой пояс: \(TimeZone.current.identifier)").font(.system(size: 10)).foregroundStyle(Theme.muted)
                } else {
                    Picker("Список", selection: $parent) { ForEach(store.lists) { Text($0.title).tag($0.id) } }.disabled(!isNew || selection.parentTask != nil)
                    if let parentTask = selection.parentTask { Label(parentTask.title, systemImage: "arrow.turn.down.right").foregroundStyle(Theme.blue) }
                    Toggle("Срок задачи", isOn: $hasDue).toggleStyle(.checkbox)
                    HStack {
                        Button("Сегодня") { due = Date(); hasDue = true }.buttonStyle(SoftButton())
                        Button("Завтра") { due = Calendar.current.date(byAdding: .day, value: 1, to: Date())!; hasDue = true }.buttonStyle(SoftButton())
                    }
                    if hasDue {
                        DatePicker("Дата", selection: $due, displayedComponents: [.date])
                        Toggle("Время в blant", isOn: $hasTime).toggleStyle(.checkbox)
                        if hasTime { DatePicker("Время", selection: $taskTime, displayedComponents: [.hourAndMinute]) }
                        Text("Google синхронизирует дату; время хранится на этом Mac.").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                }
                Text("Заметка").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
                TextEditor(text: $notes).font(.system(size: 12)).frame(height: 90).padding(7).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
            }.font(.system(size: 12))
            if let localError { Text(localError).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack { Button("Отмена") { close() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction); Spacer(); if store.busy { ProgressView().controlSize(.small) }; Button("Сохранить") { Task { await save() } }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parent.isEmpty || store.busy) }
        }.padding(30).frame(width: 540).background(Theme.surface).foregroundStyle(Theme.ink).tint(Theme.green)
            .preferredColorScheme(appearance.colorScheme).onAppear(perform: load)
            .onChange(of: store.selectedList) { _, value in
                if isNew, !selection.eventMode, selection.parentTask == nil, parent.isEmpty { parent = value }
            }
            .onChange(of: store.selectedCalendar) { _, value in
                if isNew, selection.eventMode, parent.isEmpty { parent = value }
            }
    }
    func load() {
        if let t = selection.task {
            title = t.title; notes = t.notes ?? ""; parent = t.listID; hasDue = t.due != nil; due = t.dueDate ?? Date()
            if let time = store.taskTimes[t.scheduleKey] {
                let parts = time.split(separator: ":").compactMap { Int($0) }
                if parts.count == 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: due) { taskTime = date; hasTime = true }
            }
        }
        else if let e = selection.event { title = e.title; notes = e.description ?? ""; parent = e.calendarID; location = e.location ?? ""; allDay = e.isAllDay; start = e.startDate; end = allDay ? Calendar.current.date(byAdding: .day, value: -1, to: e.endDate)! : e.endDate }
        else if selection.eventMode { parent = store.selectedCalendar; start = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: store.selectedDay)!; end = start.addingTimeInterval(3600) }
        else { parent = selection.parentTask?.listID ?? (store.selectedList.isEmpty ? store.lists.first?.id ?? "" : store.selectedList) }
    }
    func save() async {
        localError = nil
        do {
            if selection.eventMode {
                let eventStart = allDay ? EventTime(date: Dates.dayString(start)) : EventTime(dateTime: Dates.iso(start), timeZone: TimeZone.current.identifier)
                let eventEnd = allDay ? EventTime(date: Dates.dayString(Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end))!)) : EventTime(dateTime: Dates.iso(end), timeZone: TimeZone.current.identifier)
                guard !allDay || Calendar.current.startOfDay(for: end) >= Calendar.current.startOfDay(for: start) else { throw BriefError.message("Последний день должен быть не раньше первого.") }
                try await store.saveEvent(.init(id: selection.event?.id ?? "", summary: title.trimmingCharacters(in: .whitespacesAndNewlines), description: notes, location: location, start: eventStart, end: eventEnd, calendarID: parent), isNew: isNew)
            } else {
                try await store.saveTask(.init(id: selection.task?.id ?? "", title: title.trimmingCharacters(in: .whitespacesAndNewlines), notes: notes, status: selection.task?.status ?? "needsAction", due: hasDue ? Dates.taskDue(due) : nil, parent: selection.task?.parent ?? selection.parentTask?.id, listID: parent), isNew: isNew, time: hasDue && hasTime ? Dates.label(taskTime, "HH:mm") : nil, updateTime: true)
            }
            close()
        } catch { localError = error.localizedDescription }
    }
    func close() { if let closeWindow { closeWindow() } else { dismiss() } }
}
enum BackgroundSettings {
    static var imageURL: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Briefing/background.png") }
}
struct SettingsView: View {
    @EnvironmentObject var store: BriefingStore
    @ObservedObject var auth: GoogleAuth
    @Environment(\.dismiss) var dismiss
    @State private var error: String?
    @State private var imported = false
    @State private var confirmDisconnect = false
    @AppStorage(AppearancePreset.key) private var appearance = AppearancePreset.custom
    @AppStorage("themeRed") private var themeRed = 0.12
    @AppStorage("themeGreen") private var themeGreen = 0.20
    @AppStorage("themeBlue") private var themeBlue = 0.17
    @AppStorage("backgroundBlur") private var backgroundBlur = 0
    @AppStorage("customBackground") private var customBackground = false
    @AppStorage("backgroundRevision") private var backgroundRevision = 0
    @AppStorage("appLanguage") private var language = "ru"
    @AppStorage("glassOpacity", store: UserDefaults(suiteName: WidgetSnapshot.group)) private var glassOpacity = 0.55
    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack { VStack(alignment: .leading, spacing: 7) { Text("Подключение Google").font(.system(size: 25, weight: .bold)); Text("Задачи, календарь и Gmail — в одном приложении").font(.system(size: 12)).foregroundStyle(Theme.muted) }; Spacer(); Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.muted) }.buttonStyle(BriefingGlassStyle()) }
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("ВНЕШНИЙ ВИД").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Theme.green)
                        Picker("Пресет оформления", selection: $appearance) {
                            ForEach(AppearancePreset.allCases, id: \.self) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }.pickerStyle(.segmented)
                        Picker("Язык / Language", selection: $language) { Text("Русский").tag("ru"); Text("English").tag("en") }
                        if appearance == .custom {
                            ColorPicker("Цвет темы", selection: Binding(get: { Color(red: themeRed, green: themeGreen, blue: themeBlue) }, set: { value in
                                guard let color = NSColor(value).usingColorSpace(.sRGB) else { return }
                                themeRed = color.redComponent; themeGreen = color.greenComponent; themeBlue = color.blueComponent
                            }), supportsOpacity: false)
                            HStack {
                                Button("Выбрать фотографию фона…") { chooseBackground() }.buttonStyle(SoftButton())
                                if customBackground { Button("Убрать фотографию") { customBackground = false }.buttonStyle(SoftButton()) }
                            }
                            if customBackground {
                                HStack { Text("Размытие"); Picker("Размытие", selection: $backgroundBlur) { ForEach(0..<5) { Text("\($0 + 1)").tag($0) } }.pickerStyle(.segmented).labelsHidden() }
                            }
                        }
                    }.padding(16).briefingGlass(radius: 16)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ПРОЗРАЧНОСТЬ СТЕКЛА").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Theme.green)
                        HStack { Text("Прозрачнее"); Slider(value: $glassOpacity, in: 0...1); Text("Плотнее") }.font(.system(size: 11))
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading).briefingGlass(radius: 16)
                    HStack { Image(systemName: auth.connected ? "checkmark.seal.fill" : "person.crop.circle.badge.plus").font(.system(size: 30)).foregroundStyle(Theme.green); VStack(alignment: .leading, spacing: 6) { Text(auth.connected ? "Google подключён" : auth.hasClient ? "OAuth-клиент готов" : "Настройте доступ один раз").font(.system(size: 16, weight: .semibold)); Text(auth.connected ? "Автообновление раз в минуту, пока blant открыт." : "Пароль Google приложению не передаётся.").font(.system(size: 11)).foregroundStyle(Theme.muted) }; Spacer() }.padding(18).background(Theme.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 14) {
                        Text("1. Создайте проект Google Cloud").font(.system(size: 13, weight: .semibold))
                        Text("Откройте Google Cloud Console и создайте отдельный проект, например Briefing. В APIs & Services → Library включите Google Tasks API, Google Calendar API и Gmail API.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(4)
                        Link("Открыть Google Cloud Console ↗", destination: URL(string: "https://console.cloud.google.com/projectcreate")!).font(.system(size: 11))
                        Text("2. Настройте Google Auth Platform").font(.system(size: 13, weight: .semibold))
                        Text("В Branding заполните название приложения и email. В Audience выберите External и добавьте свой Google email в Test users. В Data Access добавьте разрешения: tasks, calendar.events, calendar.calendarlist.readonly и gmail.modify. Для личного тестирования публикация приложения не нужна.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(4)
                        Text("3. Создайте Desktop app и скачайте JSON").font(.system(size: 13, weight: .semibold))
                        Text("Google Auth Platform → Clients → Create client → Desktop app. Скачайте JSON и импортируйте кнопкой ниже. Нужен именно Desktop app, а не Web application.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(4)
                        Text("4. Войдите и разрешите все три сервиса").font(.system(size: 13, weight: .semibold))
                        Text("Браузер откроется только для авторизации. После входа вернитесь в blant. Если Google покажет предупреждение тестового приложения, продолжайте только для собственного проекта. В режиме Testing Google может завершать доступ через 7 дней — тогда потребуется повторный вход.").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(4)
                    }
                    HStack(spacing: 12) {
                        Button { importJSON() } label: { Label(auth.hasClient ? "Заменить OAuth JSON" : "Импортировать OAuth JSON", systemImage: "square.and.arrow.down") }.buttonStyle(SoftButton()).disabled(auth.authorizing || auth.connected)
                        if !auth.connected { Button(auth.authorizing ? "Ожидаю вход…" : "Войти в Google") { Task { do { if store.demo { store.leaveDemo() }; try await auth.signIn() } catch { self.error = error.localizedDescription } } }.buttonStyle(PrimaryButton()).disabled(!auth.hasClient || auth.authorizing) }
                        if auth.authorizing { Button("Отменить") { auth.cancelSignIn() }.buttonStyle(BriefingGlassStyle()).font(.system(size: 11)) }
                    }
                    if imported { Label("JSON импортирован. Теперь нажмите «Войти в Google».", systemImage: "checkmark.circle").font(.system(size: 11)).foregroundStyle(Theme.green) }
                    if let error { Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    Divider()
                    Text("GOOGLE PHOTOS").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Theme.green)
                    Text("Фотографии подключаются отдельно в разделе Google Photos. В вашем проекте включите Google Photos Picker API и добавьте в Data access разрешение photospicker.mediaitems.readonly. Затем в разделе Photos нажмите «Подключить Google Photos». JSON менять не нужно. Выбранные снимки сохраняются на Mac; полной синхронизации фототеки Google не предоставляет.").font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(4)
                    Text("ДАННЫЕ И ПОМОЩНИК").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(Theme.muted)
                    Text("Токены и настройки OAuth хранятся в Связке ключей macOS. Локальный кэш задач, событий и заголовков писем — в Application Support/Briefing. При отключении Google кэш удаляется. Неотправленные изменения сохраняются на этом Mac и отправляются после входа в тот же аккаунт. Помощник понимает локальные команды; данные не отправляются в ИИ-сервисы.").font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(4)
                    Text("Gmail: чтение и отметка прочитанным. Отправка, вложения и уведомления пока не добавлены. Синхронизация работает при запущенном приложении; при закрытии окна приложение остаётся в Dock.").font(.system(size: 11)).foregroundStyle(Theme.muted).lineSpacing(4)
                    HStack { Link("Документация Google OAuth ↗", destination: URL(string: "https://developers.google.com/identity/protocols/oauth2/native-app")!).font(.system(size: 10)); Spacer(); if auth.connected { Button("Отключить Google…") { confirmDisconnect = true }.buttonStyle(BriefingGlassStyle()).foregroundStyle(.red).font(.system(size: 11)) } else { Button(store.demo ? "Выйти из демо" : "Посмотреть демо") { if store.demo { store.leaveDemo() } else { store.showDemo(); dismiss() } }.buttonStyle(SoftButton()) } }
                }.padding(.trailing, 8)
            }
            HStack { Text("blant \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.system(size: 10)).foregroundStyle(Theme.muted); Spacer(); Button("Готово") { dismiss() }.buttonStyle(PrimaryButton()) }
        }.padding(30).frame(width: 690, height: 740).briefingGlass(radius: 24, dark: true).overlay(RoundedRectangle(cornerRadius: 24).stroke(Theme.line)).foregroundStyle(Theme.ink).tint(nil as Color?)
        .preferredColorScheme(appearance.colorScheme)
        .onChange(of: glassOpacity) { _, _ in WidgetCenter.shared.reloadAllTimelines() }
        .confirmationDialog("Отключить Google и удалить локальный кэш?", isPresented: $confirmDisconnect) { Button("Отключить", role: .destructive) { store.disconnect(); imported = false }; Button("Отмена", role: .cancel) {} } message: { Text("Неотправленные изменения останутся на этом Mac до входа в тот же аккаунт. Данные на серверах Google сохранятся. Для полного отзыва разрешений используйте настройки Google Account → Security → Third-party connections.") }
    }
    func importJSON() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { let data = try Data(contentsOf: url); try auth.importClient(data); imported = true; error = nil } catch { self.error = error.localizedDescription }
    }
    func chooseBackground() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let image = NSImage(contentsOf: url), let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) else { throw BriefError.message("Не удалось открыть фотографию.") }
            try FileManager.default.createDirectory(at: BackgroundSettings.imageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: BackgroundSettings.imageURL, options: .atomic)
            customBackground = true; backgroundRevision += 1; error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct SyncDeliveryView: View {
    @EnvironmentObject private var store: BriefingStore
    @Environment(\.dismiss) private var dismiss
    @State private var retry: GoogleChange?
    @State private var discard: GoogleChange?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Синхронизация Google").font(.title2.weight(.semibold))
                Spacer()
                Button("Готово") { dismiss() }.buttonStyle(SoftButton()).keyboardShortcut(.cancelAction)
            }
            ForEach([SyncFeed.tasks, .calendar, .mail], id: \.self) { feed in
                if let problem = store.syncProblems[feed] {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    if store.changes.isEmpty { Text("Очередь пуста").foregroundStyle(.secondary).padding(.vertical, 12) }
                    ForEach(store.changes) { change in row(change) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Обновить данные Google") { Task { await store.sync(force: true) } }
                .buttonStyle(SoftButton()).disabled(store.syncing)
        }.padding(24).frame(width: 560, height: 425)
            .confirmationDialog("Повторить отправку?", isPresented: Binding(get: { retry != nil }, set: { if !$0 { retry = nil } }), presenting: retry) { change in
                Button("Отправить снова") { Task { await store.resolve(change) } }
            } message: { _ in
                Text("Если Google уже создал задачу, повторная отправка создаст копию.")
            }
            .confirmationDialog("Убрать изменение из очереди?", isPresented: Binding(get: { discard != nil }, set: { if !$0 { discard = nil } }), presenting: discard) { change in
                Button("Убрать", role: .destructive) { Task { await store.resolve(change, discard: true) } }
            } message: { _ in
                Text("Связанные локальные изменения новой записи тоже будут убраны.")
            }
    }

    private func row(_ change: GoogleChange) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(change.title).font(.subheadline.weight(.semibold))
            Text(status(change)).font(.caption).foregroundStyle(change.needsReview ? .orange : .secondary)
            if change.needsReview {
                HStack {
                    if change.delivery == .uncertain {
                        Button("Сверить с Google") { Task { await store.refreshDeliveryTasks() } }.buttonStyle(SoftButton())
                        let matches = store.matchingTasks(change)
                        if !matches.isEmpty {
                            Menu("Привязать к задаче") {
                                ForEach(matches) { task in
                                    Button(candidateTitle(task)) { Task { await store.resolve(change, as: task) } }
                                }
                            }
                        }
                    }
                    Button("Повторить") {
                        if change.delivery == .uncertain { retry = change }
                        else { Task { await store.resolve(change) } }
                    }.buttonStyle(SoftButton())
                    Button("Убрать") { discard = change }.buttonStyle(SoftButton())
                }.font(.caption)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).briefingGlass(radius: 12)
    }

    private func candidateTitle(_ task: BriefTask) -> String {
        let due = task.dueDate.map { Dates.label($0) } ?? "без срока"
        let notes = task.notes.flatMap { $0.isEmpty ? nil : String($0.prefix(45)) } ?? ""
        return [task.title, due, notes, String(task.id.suffix(6))].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func status(_ change: GoogleChange) -> String {
        switch change.delivery {
        case .queued: return "Ожидает отправки"
        case .sending: return "Отправляется"
        case .uncertain: return "Проверьте отправку. Google мог уже создать задачу."
        case .blocked: return change.failure ?? "Google не принял изменение."
        }
    }
}
