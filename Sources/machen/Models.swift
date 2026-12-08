import Foundation

// MARK: - Calendars and task lists

/// A calendar of one account.
struct CalendarInfo: Codable, Identifiable, Hashable {
    let accountID: String
    /// The calendar's id at its provider. The same calendar can belong to two accounts (a shared
    /// calendar, or a holiday calendar), so this alone isn't unique in machen.
    let remoteID: String
    let name: String
    let color: String?
    let canEdit: Bool
    let isPrimary: Bool
    /// Shown unless chosen otherwise in Settings (Google's "selected").
    let shownByDefault: Bool
    /// Minutes before the start at which to notify, for events that use the calendar's defaults.
    let defaultReminderMinutes: [Int]

    var id: String { accountID + "/" + remoteID }
}

/// A task list of one account.
struct TaskListInfo: Codable, Identifiable, Hashable {
    let accountID: String
    /// The list's id at its provider.
    let remoteID: String
    let title: String

    var id: String { accountID + "/" + remoteID }
}

/// Finds video call links in an event's text.
enum MeetingLink {
    /// Hosts of video call services whose links count as meeting links in a location or description.
    static let hosts = ["meet.google.com", "zoom.us", "zoom.com", "teams.microsoft.com", "teams.live.com",
                        "webex.com", "whereby.com", "gotomeeting.com", "meet.jit.si", "facetime.apple.com"]

    /// One detector for all events; creating one per text is comparatively slow.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func firstLink(in text: String) -> URL? {
        guard let detector else { return nil }
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.lazy.compactMap(\.url).first { url in
            guard let host = url.host?.lowercased(), url.scheme == "https" || url.scheme == "http" else { return false }
            return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

/// Google Calendar keeps descriptions written in its web app, and many invitations, as HTML.
/// machen edits notes as plain text, so these are turned into readable text first.
enum HTMLText {
    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    /// Tags that mark a text as HTML. A lone "<" or "a < b" in plain text doesn't count.
    private static let markup = regex(#"<(br|p|div|span|a|b|i|u|strong|em|ul|ol|li|font|h[1-6]|table|tr|td|html|body)\b[^>]*>|</(p|div|span|a|b|i|u|strong|em|ul|ol|li|font|h[1-6]|table|tr|td)>"#)
    private static let anchor = regex(#"<a\b[^>]*?href\s*=\s*["']([^"']*)["'][^>]*>(.*?)</a>"#)
    /// A paragraph starts and ends with a new line, which leaves a blank line between two.
    private static let lineBreak = regex(#"<br\s*/?>|<p\b[^>]*>|</(p|div|li|h[1-6]|tr)>"#)
    private static let listItem = regex(#"<li\b[^>]*>"#)
    private static let tag = regex(#"<[^>]+>"#)
    private static let numericEntity = regex(#"&#(x?)([0-9a-f]+);"#)
    private static let blankLines = regex(#"\n[ \t]*\n(?:[ \t]*\n)+"#)
    /// &amp; comes last, so "&amp;lt;" turns into "&lt;" and not "<".
    private static let namedEntities = [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                        ("&apos;", "'"), ("&amp;", "&")]

    static func isHTML(_ text: String) -> Bool {
        markup.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The text without its markup: line breaks and paragraphs become new lines, list items get a
    /// bullet, and a link keeps its address after its text unless the text is an address itself.
    /// Plain text comes back unchanged.
    static func plain(_ text: String) -> String {
        guard isHTML(text) else { return text }
        var s = replacing(anchor, in: text) { groups in
            let href = decodeEntities(groups[1]), label = decodeEntities(strip(groups[2]))
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return href }
            // Google wraps links in a redirect, but shows the real address as the text
            if trimmed.contains("://") || trimmed.hasPrefix("www.") || href.isEmpty || href.hasPrefix("mailto:") {
                return trimmed
            }
            return "\(trimmed) (\(href))"
        }
        s = lineBreak.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "\n")
        s = listItem.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "• ")
        s = decodeEntities(strip(s))
        s = blankLines.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func strip(_ s: String) -> String {
        tag.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
    }

    private static func decodeEntities(_ s: String) -> String {
        var s = replacing(numericEntity, in: s) { groups in
            let value = UInt32(groups[2], radix: groups[1].isEmpty ? 10 : 16)
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        for (entity, character) in namedEntities {
            s = s.replacingOccurrences(of: entity, with: character, options: .caseInsensitive)
        }
        return s
    }

    /// `s` with each match of `regex` replaced by what `make` returns for its capture groups
    /// (group 0 is the whole match; a group that didn't take part is empty).
    private static func replacing(_ regex: NSRegularExpression, in s: String, with make: ([String]) -> String) -> String {
        var result = ""
        var rest = s.startIndex
        for match in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let whole = Range(match.range, in: s) else { continue }
            let groups = (0..<match.numberOfRanges).map { i in Range(match.range(at: i), in: s).map { String(s[$0]) } ?? "" }
            result += s[rest..<whole.lowerBound] + make(groups)
            rest = whole.upperBound
        }
        return result + s[rest...]
    }
}

// MARK: - Events and tasks

struct CalendarEvent: Identifiable, Hashable, Codable {
    /// The event's id at its provider.
    let eventID: String
    /// The `CalendarInfo.id` of its calendar.
    let calendarID: String
    let accountID: String
    let title: String
    let start: Date
    /// Exclusive end; for all-day events this is midnight of the day after the last day.
    let end: Date
    let isAllDay: Bool
    let location: String
    let notes: String
    let color: String?
    let canEdit: Bool
    let declined: Bool
    let link: URL?
    /// Video call link, if any.
    let meetingURL: URL?
    /// For an occurrence of a recurring event: the id of the series.
    let recurringEventID: String?
    /// Minutes before the start at which to show a notification (the event's popup reminders).
    let reminderMinutes: [Int]

    var id: String { calendarID + "/" + eventID }
    /// The title as shown; an untitled event reads "(No title)", as in Google Calendar.
    var displayTitle: String { title.isEmpty ? "(No title)" : title }

    /// All-day events longer than one day, or timed events lasting 24 hours or more.
    /// (An overnight timed event, say 22:00–06:00, doesn't count.)
    var isMultiDay: Bool {
        isAllDay ? end > start.adding(days: 1) : end.timeIntervalSince(start) >= 24 * 3600
    }

    /// All-day events first, then by start time. Ties follow the calendar order from Settings
    /// (`calendarRank`: calendar id → position), then the title.
    static func order(calendarRank: [String: Int]) -> (CalendarEvent, CalendarEvent) -> Bool {
        { a, b in
            if a.isAllDay != b.isAllDay { return a.isAllDay }
            if a.start != b.start { return a.start < b.start }
            let ra = calendarRank[a.calendarID] ?? .max, rb = calendarRank[b.calendarID] ?? .max
            if ra != rb { return ra < rb }
            return a.title.localizedCompare(b.title) == .orderedAscending
        }
    }
}

/// The order of calendars and task lists that the user drags into place in Settings.
enum CustomOrder {
    /// `items` sorted by their position in `order`; items missing from it keep their original
    /// order and come after the others (for example a newly added calendar).
    static func apply<T>(_ order: [String], to items: [T], id: (T) -> String) -> [T] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return items.enumerated().sorted { a, b in
            let ra = rank[id(a.element)] ?? .max, rb = rank[id(b.element)] ?? .max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// `ids` with `dragged` moved into `target`'s place: before it when moving up, after it when
    /// moving down. Nil when either id is missing or they're the same.
    static func move(_ dragged: String, onto target: String, in ids: [String]) -> [String]? {
        guard dragged != target, let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: target) else {
            return nil
        }
        var result = ids
        result.remove(at: from)
        result.insert(dragged, at: to)
        return result
    }
}

struct TaskItem: Identifiable, Hashable, Codable {
    /// The task's id at its provider.
    let taskID: String
    /// The `TaskListInfo.id` of its list.
    let listID: String
    let accountID: String
    let title: String
    let notes: String
    let due: Date?
    /// Google's order among the tasks with the same parent: strings of digits that sort as text.
    /// A new task made in machen has "" until Google has it, which sorts first, where Google puts it.
    var position: String
    /// For a subtask: its parent's `taskID`.
    let parentID: String?
    /// Set by `arranged` when the task is shown indented below its parent.
    var isSubtask = false
    /// When it was completed; nil while it's open.
    var completed: Date? = nil

    var id: String { listID + "/" + taskID }
    private var parentKey: String? { parentID.map { listID + "/" + $0 } }

    /// Top-level tasks sorted by due date or in Google's order, each followed by its subtasks in
    /// Google's order. A subtask whose parent isn't among `items` is treated as top-level.
    static func arranged(_ items: [TaskItem], by sort: TaskSort = .dueDate) -> [TaskItem] {
        let ids = Set(items.map(\.id))
        let hasParent = { (t: TaskItem) in t.parentKey.map(ids.contains) ?? false }
        let children = Dictionary(grouping: items.filter(hasParent)) { $0.parentKey! }
        let roots = items.filter { !hasParent($0) }
        return roots.sorted(by: sort == .dueDate ? order : { $0.position < $1.position }).flatMap { item in
            // It may have been a subtask in an earlier arrangement, before its parent went
            var root = item
            root.isSubtask = false
            return [root] + (children[root.id] ?? []).sorted { $0.position < $1.position }.map { child in
                var c = child
                c.isSubtask = true
                return c
            }
        }
    }

    /// Keeps only the tasks of an `arranged` list that `keep` accepts, such as dated ones. A
    /// parent it doesn't accept stays when one of its subtasks is kept, so the subtask keeps its context.
    static func filtered(_ arranged: [TaskItem], keeping keep: (TaskItem) -> Bool) -> [TaskItem] {
        var result: [TaskItem] = []
        var block: [TaskItem] = []
        func flush() {
            guard let root = block.first else { return }
            let keptSubtasks = block.dropFirst().filter(keep)
            if keep(root) || !keptSubtasks.isEmpty {
                result.append(root)
                result += keptSubtasks
            }
            block = []
        }
        for task in arranged {
            if !task.isSubtask { flush() }
            block.append(task)
        }
        flush()
        return result
    }

    /// By due date ascending, undated tasks last, then Google's own order.
    static func order(_ a: TaskItem, _ b: TaskItem) -> Bool {
        switch (a.due, b.due) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.position < b.position
        }
    }

    /// `tasks` with one task moved among the tasks that share its list and parent, to just after
    /// `previousID` (or first, when nil), as Google's move does. Those tasks get new positions in
    /// their new order; Google's own replace them at the next sync.
    static func reordered(_ tasks: [TaskItem], moving taskID: String, in listID: String,
                          after previousID: String?) -> [TaskItem] {
        guard let moving = tasks.first(where: { $0.listID == listID && $0.taskID == taskID }) else { return tasks }
        let isSibling = { (t: TaskItem) in t.listID == listID && t.parentID == moving.parentID }
        var order = tasks.filter(isSibling).sorted { $0.position < $1.position }.map(\.taskID)
        order.removeAll { $0 == taskID }
        let index = previousID.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        // A previous task that isn't there any more: leave the order as it is
        if previousID != nil && index == 0 { return tasks }
        order.insert(taskID, at: index)
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return tasks.map { t in
            guard isSibling(t), let r = rank[t.taskID] else { return t }
            var copy = t
            copy.position = String(format: "%020d", (r + 1) * 1000)
            return copy
        }
    }
}

// MARK: - Editable drafts

struct EventDraft: Equatable, Codable {
    /// The editable values, as they were when an existing event was opened.
    struct Values: Equatable, Codable {
        var title: String
        var isAllDay: Bool
        var start: Date
        var end: Date
        var location: String
        var notes: String
    }

    var eventID: String?
    /// The id a new event gets at Google. machen chooses it, so sending the event again after an
    /// answer got lost can't create it twice. Lowercase hex, which Google allows.
    var newEventID = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    /// The `CalendarInfo.id` to save it in.
    var calendarID: String
    /// Where an existing event lives now; differs from `calendarID` when it's being moved.
    var originalCalendarID: String?
    /// For an occurrence of a recurring event: the id of its series.
    var recurringEventID: String?
    /// An existing event's values before editing, so only what changed is sent to Google.
    var original: Values?
    /// Video call link of an existing event (not editable here).
    var meetingURL: URL?
    var title = ""
    var isAllDay = false
    var start: Date
    /// Exact end for timed events; the last day (inclusive) for all-day events.
    var end: Date
    var location = ""
    var notes = ""

    var isNew: Bool { eventID == nil }

    init(calendarID: String, day: Date) {
        self.calendarID = calendarID
        let now = Date()
        if Calendar.current.isDate(day, inSameDayAs: now) {
            let nextHour = Calendar.current.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
            start = nextHour
        } else {
            start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        }
        end = start.addingTimeInterval(3600)
    }

    var isRecurring: Bool { recurringEventID != nil }
    var isMoving: Bool { originalCalendarID.map { $0 != calendarID } ?? false }
    var values: Values { Values(title: title, isAllDay: isAllDay, start: start, end: end, location: location, notes: notes) }
    /// Whether the date, time, length or all-day setting changed (always true for a new event).
    var timesChanged: Bool {
        guard let original else { return true }
        return original.isAllDay != isAllDay || original.start != start || original.end != end
    }

    init(_ e: CalendarEvent) {
        eventID = e.eventID
        calendarID = e.calendarID
        originalCalendarID = e.calendarID
        recurringEventID = e.recurringEventID
        meetingURL = e.meetingURL
        title = e.title
        isAllDay = e.isAllDay
        start = e.start
        end = e.isAllDay ? max(e.start, e.end.adding(days: -1)) : e.end
        location = e.location
        // Left as it is at Google unless it's edited, which saves it as plain text
        notes = HTMLText.plain(e.notes)
        original = values
    }
}

struct TaskDraft: Equatable, Codable {
    var taskID: String?
    /// The `TaskListInfo.id` of the list to save it in.
    var listID: String
    /// Where an existing task lives now; differs from `listID` when it's being moved.
    var originalListID: String?
    /// Set for subtasks; Google Tasks allows only one level of nesting.
    var parentID: String?
    var title = ""
    var notes = ""
    var hasDue = false
    var due: Date

    var isNew: Bool { taskID == nil }
    var isSubtask: Bool { parentID != nil }
    var isMoving: Bool { originalListID.map { $0 != listID } ?? false }
    /// The list it's in until it's saved.
    var homeListID: String { originalListID ?? listID }
    /// Distinguishes editors so SwiftUI doesn't reuse one draft's state for another.
    var editorID: String { taskID ?? "new/\(listID)/\(parentID ?? "")" }

    init(listID: String, day: Date) {
        self.listID = listID
        due = day
    }

    init(subtaskOf parentID: String, listID: String) {
        self.listID = listID
        self.parentID = parentID
        due = Date().startOfDay
    }

    init(_ t: TaskItem) {
        taskID = t.taskID
        listID = t.listID
        originalListID = t.listID
        parentID = t.parentID
        title = t.title
        notes = t.notes
        hasDue = t.due != nil
        due = t.due ?? Date().startOfDay
    }
}

/// Which events an edit to an occurrence of a recurring event applies to.
enum EditScope: String, CaseIterable, Identifiable, Codable {
    case thisEvent, allEvents

    var id: String { rawValue }
    var label: String {
        switch self {
        case .thisEvent: "This event"
        case .allEvents: "All events"
        }
    }
}

/// Applying an edit of one occurrence to its whole recurring series. Only the time of day and
/// the length can change: moving the series' first event to another day would leave its repeat
/// rule (for example "every Monday") pointing at the old weekday.
enum SeriesShift {
    enum Refusal: LocalizedError {
        case otherDay, allDayChange

        var errorDescription: String? {
            switch self {
            case .otherDay:
                "A whole repeating series can't be moved to other days from machen, because its repeat rule would keep the old day. Change only the time, choose This event, or edit the series in Google Calendar."
            case .allDayChange:
                "A whole repeating series can't be switched between all-day and timed from machen. Choose This event, or edit the series in Google Calendar."
            }
        }
    }

    /// Checks that an edit of an occurrence can be applied to its whole series.
    static func check(original: EventDraft.Values, edited: EventDraft.Values) throws {
        if original.isAllDay != edited.isAllDay { throw Refusal.allDayChange }
        if !Calendar.current.isDate(original.start, inSameDayAs: edited.start) { throw Refusal.otherDay }
    }

    /// New start and end of a timed series: its first event moves by as much as the occurrence
    /// did, and takes the occurrence's new length. Working with the time difference (rather than
    /// a local time of day) keeps the series in its own time zone.
    static func timed(seriesStart: Date, occurrenceStart: Date, editedStart: Date, editedEnd: Date) -> (start: Date, end: Date) {
        let start = seriesStart.addingTimeInterval(editedStart.timeIntervalSince(occurrenceStart))
        return (start, start.addingTimeInterval(max(editedEnd.timeIntervalSince(editedStart), 0)))
    }

    /// New first and last day (inclusive) of an all-day series: same start day, new length in days.
    static func allDay(seriesStart: Date, editedStart: Date, editedEnd: Date) -> (start: Date, end: Date) {
        let days = Calendar.current.dateComponents([.day], from: editedStart.startOfDay, to: editedEnd.startOfDay).day ?? 0
        return (seriesStart.startOfDay, seriesStart.startOfDay.adding(days: max(days, 0)))
    }
}
