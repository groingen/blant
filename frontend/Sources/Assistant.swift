import Foundation

@_silgen_name("BlantParseCommand")
private func blantParseCommand(_ title: UnsafePointer<CChar>, _ kind: UnsafePointer<CChar>, _ zone: UnsafePointer<CChar>, _ seconds: Int64, _ offset: Int32) -> UnsafeMutablePointer<CChar>
@_silgen_name("BlantFree")
private func blantFreeCommand(_ value: UnsafeMutablePointer<CChar>)

enum CommandParser {
    static let help = "Я понимаю команды:\n• Задача: купить билеты завтра\n• Событие: встреча завтра в 15:00\n• Выполни задачу: купить билеты\n• Переименуй задачу: старое название | новое\n• Переименуй событие: старое название | новое\n• Мой день\n\nДля события без указанной длительности ставлю 1 час. Перед записью покажу результат. Свободный ИИ-чат пока не подключён."
    static func parse(_ input: String, now: Date = Date(), tasks: [BriefTask] = [], events: [BriefEvent] = []) throws -> AssistantAction {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = raw.lowercased()
        if ["помощь", "привет", "что ты умеешь", "что ты умеешь?"].contains(lower) { return .reply(help) }
        if lower == "мой день" || (lower == "blant" || lower == "брифинг") {
            let dayEvents = events.filter { Calendar.current.isDate($0.startDate, inSameDayAs: now) }
            let active = tasks.filter { !$0.isDone && ($0.dueDate == nil || $0.dueDate! <= Calendar.current.startOfDay(for: now)) }
            return .reply("На сегодня: \(dayEvents.count) событий и \(active.count) задач без срока или со сроком до сегодня.\n\n" + dayEvents.map { "\($0.isAllDay ? "Весь день" : Dates.label($0.startDate, "HH:mm")) · \($0.title)" }.joined(separator: "\n") + (active.isEmpty ? "" : "\n\nЗадачи:\n" + active.prefix(12).map { "• \($0.title)" }.joined(separator: "\n")))
        }
        for (prefix, kind) in [("выполни задачу:", "complete_task"), ("переименуй задачу:", "rename_task"), ("переименуй событие:", "rename_event")] {
            if lower.hasPrefix(prefix) {
                let rest = String(raw.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                let parts = rest.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                guard let name = parts.first, !name.isEmpty else { throw BriefError.message("Укажите точное название после двоеточия.") }
                var a = AssistantAction.reply(""); a.kind = kind
                if kind == "rename_event" {
                    let found = events.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
                    guard found.count == 1 else { throw BriefError.message("Нужно одно событие с точным названием. Найдено: \(found.count). Выберите событие в календаре.") }
                    a.targetID = found[0].calendarID + "|" + found[0].id
                } else {
                    let found = tasks.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame && !$0.isDone }
                    guard found.count == 1 else { throw BriefError.message("Нужна одна незавершённая задача с точным названием. Найдено: \(found.count). Выберите задачу в списке.") }
                    a.targetID = found[0].listID + "|" + found[0].id
                }
                if kind.hasPrefix("rename") { guard parts.count == 2, !parts[1].isEmpty else { throw BriefError.message("Формат: старое название | новое название") }; a.title = parts[1] }
                else { a.title = name }
                return a
            }
        }
        let prefixes = [("задача:", "create_task"), ("добавь задачу ", "create_task"), ("создай задачу ", "create_task"), ("событие:", "create_event"), ("добавь событие ", "create_event"), ("создай событие ", "create_event")]
        guard let (prefix, kind) = prefixes.first(where: { lower.hasPrefix($0.0) }) else { return .reply(help) }
        struct Parsed: Decodable { let Title: String; let Date: String; let End: String; let Error: String }
        let title = String(raw.dropFirst(prefix.count))
        let zone = TimeZone.current
        let result = title.withCString { title in
            kind.withCString { kind in
                zone.identifier.withCString {
                    blantParseCommand(title, kind, $0, Int64(now.timeIntervalSince1970), Int32(zone.secondsFromGMT(for: now)))
                }
            }
        }
        defer { blantFreeCommand(result) }
        let parsed = try JSONDecoder().decode(Parsed.self, from: Data(bytes: result, count: strlen(result)))
        guard parsed.Error.isEmpty else { throw BriefError.message(parsed.Error) }
        var action = AssistantAction.reply("")
        action.kind = kind; action.title = parsed.Title; action.date = parsed.Date; action.end = parsed.End
        return action
    }
}
