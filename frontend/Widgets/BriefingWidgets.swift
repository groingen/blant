import WidgetKit
import SwiftUI
import AppKit
import AppIntents

private extension View {
    // WidgetKit can archive these fills and strokes with the controls they decorate.
    func widgetGlass(in shape: some InsettableShape, density: Double) -> some View {
        let opacity = min(1, max(0, density))
        return background {
            shape.fill(LinearGradient(colors: [
                .white.opacity(0.13 + opacity * 0.14),
                .white.opacity(0.05 + opacity * 0.08)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
        }.overlay {
            shape.strokeBorder(.white.opacity(0.25), lineWidth: 0.6).allowsHitTesting(false)
        }
    }
}

struct BriefingEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var photo: String? = nil
    var page = 0
    var pending: [PendingWidgetTask] = []
}

struct BriefingProvider: TimelineProvider {
    let kind: String

    static func size(_ family: WidgetFamily) -> String {
        switch family {
        case .systemLarge: return "large"
        case .systemMedium: return "medium"
        default: return "small"
        }
    }

    func placeholder(in context: Context) -> BriefingEntry {
        .init(date: Date(), snapshot: .init(tasks: [.init(title: "Откройте blant", date: nil, time: nil)]))
    }

    private func entry(in context: Context) -> BriefingEntry {
        let snapshot = WidgetSnapshot.read()
        let now = Date()
        let key = WidgetPageIntent.key(kind, Self.size(context.family))
        let page = UserDefaults(suiteName: WidgetSnapshot.group)?.integer(forKey: key) ?? 0
        let pending = kind == "tasks" ? PendingWidgetTask.directory.map { PendingWidgetTask.read(in: $0).map(\.1) } ?? [] : []
        return BriefingEntry(date: now, snapshot: snapshot, photo: kind == "photos" ? snapshot.photo(at: Int(now.timeIntervalSince1970 / 900)) : nil,
                             page: max(0, page), pending: pending.filter { $0.account == snapshot.account || $0.account == nil })
    }

    func getSnapshot(in context: Context, completion: @escaping (BriefingEntry) -> Void) {
        completion(entry(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BriefingEntry>) -> Void) {
        let entry = entry(in: context)
        let start = entry.date
        if kind == "photos", entry.snapshot.selectedPhoto == nil, entry.snapshot.photos.count > 1 {
            let base = Int(start.timeIntervalSince1970 / 900)
            let entries = (0..<12).map { index in
                BriefingEntry(date: start.addingTimeInterval(Double(index) * 900), snapshot: entry.snapshot, photo: entry.snapshot.photo(at: base + index))
            }
            completion(Timeline(entries: entries, policy: .atEnd))
        } else if kind == "calendar" {
            let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: start)) ?? start.addingTimeInterval(86400)
            completion(Timeline(entries: [entry], policy: .after(midnight)))
        } else {
            completion(Timeline(entries: [entry], policy: .never))
        }
    }
}

struct BriefingWidgetView: View {
    var entry: BriefingEntry
    var kind: String
    @Environment(\.widgetFamily) var family
    @AppStorage("glassOpacity", store: UserDefaults(suiteName: WidgetSnapshot.group)) private var density = 0.55

    var body: some View {
        Group {
            switch kind {
            case "photos": photo
            case "tasks": taskPage
            default:
                VStack(spacing: 6) {
                    GeometryReader { geometry in
                        HStack(alignment: .top, spacing: 10) {
                            calendarDay(offset: entry.page)
                            if family != .systemSmall { calendarDay(offset: entry.page + 1) }
                        }.frame(width: geometry.size.width, height: geometry.size.height, alignment: .top).clipped()
                    }
                    footer(page: entry.page, lastPage: 366, rows: 1)
                }.padding(13)
            }
        }.containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.07, green: 0.12, blue: 0.09), Color(red: 0.12, green: 0.15, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }.widgetURL(URL(string: "briefing://" + kind))
    }

    private var taskPage: some View {
        GeometryReader { geometry in
            let rows = max(1, Int((geometry.size.height - 54) / 28))
            let lastPage = WidgetPageIntent.lastPage(count: entry.snapshot.tasks.count, rows: rows)
            let page = min(entry.page, lastPage)
            let pageTasks = Array(entry.snapshot.tasks.dropFirst(page * rows).prefix(rows))
            VStack(alignment: .leading, spacing: 6) {
                Label("Задачи", systemImage: "checkmark.circle")
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Color(red: 0.85, green: 0.73, blue: 0.47))
                    .frame(height: 16)
                if pageTasks.isEmpty {
                    Text(entry.snapshot.updated == .distantPast ? "Откройте blant, чтобы загрузить задачи." : "Все задачи выполнены")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(pageTasks, id: \.identity) { task in taskCard(task) }
                    }
                }
                Spacer(minLength: 0)
                footer(page: page, lastPage: lastPage, rows: rows)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.padding(12)
    }

    private func taskCard(_ task: WidgetSnapshot.TaskItem) -> some View {
        let pending = entry.pending.contains { $0.taskID == task.id && $0.listID == task.listID }
        return HStack(spacing: 5) {
            if let id = task.id, !id.isEmpty, let listID = task.listID, !listID.isEmpty, let account = entry.snapshot.account {
                Button(intent: CompleteWidgetTask(listID: listID, taskID: id, account: account)) {
                    Image(systemName: pending ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13))
                        .frame(width: 21, height: 24)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(pending).accessibilityLabel("Выполнить задачу \(task.title)")
            } else {
                Image(systemName: "circle").foregroundStyle(.secondary).frame(width: 21)
            }
            Text(task.title).lineLimit(1).strikethrough(pending)
                .foregroundStyle(pending ? .secondary : .primary)
                .animation(.easeInOut(duration: 0.25), value: pending)
            Spacer(minLength: 0)
            if let time = task.time { Text(time).font(.caption2).foregroundStyle(.secondary) }
        }.font(.caption).padding(.trailing, 6).frame(height: 24)
            .widgetGlass(in: RoundedRectangle(cornerRadius: 7), density: density)
    }

    private func footer(page: Int, lastPage: Int, rows: Int) -> some View {
        HStack(spacing: 5) {
            if kind == "tasks", (entry.snapshot.pendingCount ?? 0) > 0 {
                Image(systemName: "arrow.triangle.2.circlepath").accessibilityLabel("Задачи ожидают отправки")
            } else if entry.snapshot.updated != .distantPast {
                Text(entry.snapshot.updated, style: .time).font(.system(size: 9)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 1)
            pageButton("chevron.up", title: "Предыдущая страница", step: -1, rows: rows, enabled: page > 0)
            pageButton("chevron.down", title: "Следующая страница", step: 1, rows: rows, enabled: page < lastPage)
            if kind == "tasks", let url = URL(string: "briefing://new-task") {
                Link(destination: url) {
                    footerIcon("plus", enabled: true)
                }.buttonStyle(.plain).accessibilityLabel("Новая задача")
            }
        }.font(.caption2).frame(height: 24).layoutPriority(2)
    }

    private func pageButton(_ icon: String, title: String, step: Int, rows: Int, enabled: Bool) -> some View {
        Button(intent: WidgetPageIntent(section: kind, size: BriefingProvider.size(family), step: step, rows: rows)) {
            footerIcon(icon, enabled: enabled)
        }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title)
    }

    private func footerIcon(_ icon: String, enabled: Bool) -> some View {
        Image(systemName: icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 24)
            .widgetGlass(in: Capsule(), density: density)
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
    }

    func calendarDay(offset: Int) -> some View {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: entry.date)) ?? entry.date
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        let events = entry.snapshot.events.filter { $0.start < next && $0.end > day }
        return VStack(alignment: .leading, spacing: 6) {
            Text(offset == 0 ? "СЕГОДНЯ" : offset == 1 ? "ЗАВТРА" : Dates.label(day, "d MMM")).font(.system(size: 9, weight: .bold)).foregroundStyle(offset == 0 ? .red : .secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Dates.label(day, "d")).font(.system(size: family == .systemSmall ? 21 : 26, weight: .light))
                Text(Dates.label(day, "EEE").capitalized).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
            if events.isEmpty { Text("Нет событий").font(.caption2).foregroundStyle(.secondary) }
            ForEach(Array(events.prefix(family == .systemLarge ? 4 : 2).enumerated()), id: \.offset) { _, event in
                HStack(alignment: .top, spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.cyan.opacity(0.8)).frame(width: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.allDay ? "Весь день" : Dates.label(event.start, "HH:mm")).font(.system(size: 9, weight: .semibold))
                        Text(event.title).lineLimit(2).font(.system(size: 9, weight: .medium))
                        if family == .systemLarge, let location = event.location, !location.isEmpty { Text(location).lineLimit(1).font(.system(size: 9)).foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.fixedSize(horizontal: false, vertical: true).padding(4).background(Color.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    var photo: some View {
        GeometryReader { geometry in
            if let file = entry.photo, file == URL(fileURLWithPath: file).lastPathComponent, let url = WidgetSnapshot.container?.appendingPathComponent("Photos/" + file), let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    .overlay(ContainerRelativeShape().strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.12), .white.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2))
            } else { VStack { Image(systemName: "photo.on.rectangle").font(.largeTitle); Text("Выберите фото в blant").font(.caption) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
    }
}
struct BriefingWidget: Widget {
    var name = "tasks"; var title = "Задачи blant"; var detail = "Ближайшие задачи"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ru.briefing." + name, provider: BriefingProvider(kind: name)) { entry in BriefingWidgetView(entry: entry, kind: name) }
            .configurationDisplayName(title).description(detail).supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }
}
@main struct BriefingWidgets: WidgetBundle {
    var body: some Widget {
        BriefingWidget(name: "tasks", title: "Задачи blant", detail: "Ближайшие задачи и время")
        BriefingWidget(name: "calendar", title: "Расписание blant", detail: "События сегодняшнего дня")
        BriefingWidget(name: "photos", title: "Моменты blant", detail: "Выбранные снимки меняются примерно каждые 15 минут; частоту определяет macOS")
    }
}
