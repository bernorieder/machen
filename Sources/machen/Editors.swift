import SwiftUI

struct EditorHeader: View {
    let title: String
    let canSave: Bool
    let saving: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack {
            // Locked while saving, so a save that finishes later can't close whatever was opened next
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
                .disabled(saving)
            Spacer()
            Text(title).font(.headline)
            Spacer()
            if saving { ProgressView().controlSize(.small) }
            Button("Save", action: onSave)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave || saving)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// Puts the cursor in a field when its editor opens, so typing can start right away.
private struct FocusOnAppear: ViewModifier {
    let enabled: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onAppear {
                // On the next turn of the run loop: right away the field isn't in the window yet
                if enabled { DispatchQueue.main.async { focused = true } }
            }
    }
}

extension View {
    func focusOnAppear(_ enabled: Bool = true) -> some View {
        modifier(FocusOnAppear(enabled: enabled))
    }
}

/// Notes over several lines and paragraphs, left-aligned, with web and mail links that open on a
/// click. It grows with its text up to a limit, then scrolls.
struct NotesField: View {
    @Binding var text: String
    @ViewState private var height: CGFloat = 0

    var body: some View {
        NotesTextView(text: $text, height: $height)
            .frame(height: min(max(height, Layout.Notes.minHeight), Layout.Notes.maxHeight))
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Notes")
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// From AppKit: SwiftUI's text fields give Return to the Save button and don't open links.
struct NotesTextView: NSViewRepresentable {
    @Binding var text: String
    /// The height its text needs, for `NotesField` to size it.
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = LayoutReportingScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let textView = NSTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textColor = .labelColor
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.setAccessibilityLabel("Notes")
        textView.string = text
        textView.delegate = context.coordinator
        scroll.documentView = textView
        scroll.onLayout = { [weak coordinator = context.coordinator] in coordinator?.measure() }
        context.coordinator.textView = textView
        context.coordinator.linkify()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView, textView.string != text else { return }
        textView.string = text
        context.coordinator.linkify()
        context.coordinator.measure()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NotesTextView
        weak var textView: NSTextView?
        private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

        init(_ parent: NotesTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            linkify()
            measure()
        }

        /// Tab moves on to the next field, as in the rest of the form, instead of typing a tab.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                textView.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
            default:
                return false
            }
            return true
        }

        /// Marks the web and mail addresses in the text as links (the text itself stays plain).
        func linkify() {
            guard let textView, let storage = textView.textStorage else { return }
            let all = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.removeAttribute(.link, range: all)
            for match in Self.detector?.matches(in: storage.string, range: all) ?? [] {
                if let url = match.url { storage.addAttribute(.link, value: url, range: match.range) }
            }
            storage.endEditing()
            // Typing right after a link doesn't extend it
            textView.typingAttributes.removeValue(forKey: .link)
        }

        /// Reports the height the text needs at the current width.
        func measure() {
            guard let textView, let container = textView.textContainer, let layout = textView.layoutManager else { return }
            layout.ensureLayout(for: container)
            let needed = ceil(layout.usedRect(for: container).height)
            // Not during a view update
            DispatchQueue.main.async { [self] in
                if abs(parent.height - needed) > 0.5 { parent.height = needed }
            }
        }
    }

    /// Tells when its width may have changed, which changes how high the text is.
    final class LayoutReportingScrollView: NSScrollView {
        var onLayout: (() -> Void)?

        override func layout() {
            super.layout()
            onLayout?()
        }
    }
}

/// Inline confirmation (alerts and dialogs tend to dismiss menu bar windows). Give it an `.id`
/// that changes with what it deletes, so a pending confirmation doesn't carry over.
struct DeleteRow: View {
    let label: String
    /// The question asked before deleting, naming what goes.
    let prompt: String
    var disabled = false
    let onDelete: () -> Void
    @ViewState private var confirming = false

    var body: some View {
        if confirming {
            HStack {
                Text(prompt)
                Spacer()
                Button("Cancel") { confirming = false }
                Button("Delete", role: .destructive, action: onDelete)
                    .disabled(disabled)
            }
        } else {
            Button(label, role: .destructive) { confirming = true }
                .disabled(disabled)
        }
    }
}

/// Picker items grouped by account, under the accounts' names when there are several.
struct AccountSections<Item: Identifiable, Row: View>: View {
    let groups: [AccountGroup<Item>]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ForEach(groups) { group in
            if groups.count > 1 {
                Section(group.name) { ForEach(group.items, content: row) }
            } else {
                ForEach(group.items, content: row)
            }
        }
    }
}

struct EventEditor: View {
    @EnvironmentObject private var store: Store
    @ViewState private var draft: EventDraft
    @ViewState private var saving = false
    @ViewState private var error: String?
    /// For an occurrence of a recurring event: change just it, or the whole series.
    @ViewState private var scope = EditScope.thisEvent
    private let original: EventDraft
    let onClose: () -> Void

    init(draft: EventDraft, onClose: @escaping () -> Void) {
        _draft = ViewState(wrappedValue: draft)
        original = draft
        self.onClose = onClose
    }

    private var editsSeries: Bool { draft.isRecurring && scope == .allEvents }
    /// Google moves only whole series to another calendar, not single occurrences.
    private var canChangeCalendar: Bool { draft.isNew || !draft.isRecurring || editsSeries }

    var body: some View {
        VStack(spacing: 0) {
            EditorHeader(title: draft.isNew ? "New Event" : "Edit Event",
                         canSave: !draft.title.trimmingCharacters(in: .whitespaces).isEmpty,
                         saving: saving, onCancel: onClose, onSave: save)
            Divider()
            Form {
                if draft.isRecurring && !draft.isNew {
                    Section {
                        Picker("Apply changes to", selection: $scope) {
                            ForEach(EditScope.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    } footer: {
                        Text(editsSeries
                             ? "Changes the whole series. A new time moves every event by the same amount; to move the series to other days, use Google Calendar."
                             : "This is a repeating event. Changes apply only to this one.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Title", text: $draft.title, prompt: Text("Event title"))
                        .focusOnAppear(draft.isNew)
                    Picker("Calendar", selection: $draft.calendarID) {
                        AccountSections(groups: store.calendarChoices(for: draft)) { cal in
                            Text(cal.name).tag(cal.id)
                        }
                    }
                    .disabled(!canChangeCalendar)
                    .help(canChangeCalendar ? "" : "To move a repeating event, choose All events: Google moves whole series only.")
                    if let url = draft.meetingURL {
                        LabeledContent("Video call") {
                            Button("Join") { NSWorkspace.shared.open(url) }
                                .help(url.absoluteString)
                        }
                    }
                }
                Section {
                    Toggle("All day", isOn: $draft.isAllDay)
                    DatePicker("Starts", selection: startBinding, displayedComponents: components)
                        .datePickerStyle(.field)
                    DatePicker("Ends", selection: $draft.end,
                               in: (draft.isAllDay ? draft.start.startOfDay : draft.start)...,
                               displayedComponents: components)
                        .datePickerStyle(.field)
                }
                Section {
                    TextField("Location", text: $draft.location, prompt: Text("Optional"))
                    NotesField(text: $draft.notes)
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
                if !draft.isNew {
                    Section {
                        DeleteRow(label: editsSeries ? "Delete All Events" : "Delete Event",
                                  prompt: editsSeries ? "Delete every event in this series?" : "Delete this event?",
                                  disabled: saving, onDelete: delete)
                            .id(scope)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .preference(key: UnsavedChangesKey.self, value: draft != original)
        .onChange(of: scope) { _, newScope in
            // A single occurrence can't change calendar, so undo a pending move
            if newScope == .thisEvent, let original = draft.originalCalendarID {
                draft.calendarID = original
            }
        }
        .onChange(of: draft.isAllDay) { _, allDay in
            // An all-day event's end is its last day; a timed event's end is the exact time it ends
            if allDay {
                // 22:00 to midnight stays on its first day
                draft.end = max(draft.start.startOfDay, draft.end.addingTimeInterval(-1).startOfDay)
            } else {
                // Give it a sensible slot: 9:00 on the first day, one hour, ending on the last day
                if draft.start == draft.start.startOfDay {
                    draft.start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: draft.start) ?? draft.start
                }
                let timeOfDay = draft.start.timeIntervalSince(draft.start.startOfDay)
                draft.end = draft.end.startOfDay.addingTimeInterval(timeOfDay + 3600)
            }
        }
    }

    private var components: DatePickerComponents {
        draft.isAllDay ? [.date] : [.date, .hourAndMinute]
    }

    /// Moving the start keeps the event's duration.
    private var startBinding: Binding<Date> {
        Binding {
            draft.start
        } set: { newValue in
            let delta = newValue.timeIntervalSince(draft.start)
            draft.start = newValue
            draft.end = draft.end.addingTimeInterval(delta)
        }
    }

    private func save() {
        saving = true
        error = nil
        Task {
            do {
                try await store.save(draft, scope: editsSeries ? .allEvents : .thisEvent)
                onClose()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }

    private func delete() {
        saving = true
        Task {
            do {
                try await store.deleteEvent(draft, scope: editsSeries ? .allEvents : .thisEvent)
                onClose()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }
}

/// A new task list. Lists without open tasks aren't shown, so saving goes on to its first task.
struct TaskListEditor: View {
    @EnvironmentObject private var store: Store
    @ViewState private var title = ""
    @ViewState private var accountID: String
    @ViewState private var saving = false
    @ViewState private var error: String?
    let onClose: () -> Void
    let onCreated: (TaskListInfo) -> Void

    init(accountID: String, onClose: @escaping () -> Void, onCreated: @escaping (TaskListInfo) -> Void) {
        _accountID = ViewState(wrappedValue: accountID)
        self.onClose = onClose
        self.onCreated = onCreated
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            EditorHeader(title: "New List", canSave: !trimmedTitle.isEmpty, saving: saving,
                         onCancel: onClose, onSave: save)
            Divider()
            Form {
                Section {
                    TextField("Name", text: $title, prompt: Text("List name"))
                        .focusOnAppear()
                    if store.taskListAccounts.count > 1 {
                        Picker("Account", selection: $accountID) {
                            ForEach(store.taskListAccounts) { Text($0.name).tag($0.id) }
                        }
                    }
                } footer: {
                    Text("After saving, add the list's first task. machen shows lists that have open tasks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
            }
            .formStyle(.grouped)
        }
        .preference(key: UnsavedChangesKey.self, value: !trimmedTitle.isEmpty)
    }

    private func save() {
        saving = true
        error = nil
        Task {
            do {
                onCreated(try await store.createTaskList(titled: trimmedTitle, in: accountID))
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }
}

struct TaskEditor: View {
    @EnvironmentObject private var store: Store
    @ViewState private var draft: TaskDraft
    @ViewState private var saving = false
    @ViewState private var error: String?
    private let original: TaskDraft
    let onClose: () -> Void
    /// Switches the popover to another task editor (used for "Add Subtask").
    let onOpen: (TaskDraft) -> Void

    init(draft: TaskDraft, onClose: @escaping () -> Void, onOpen: @escaping (TaskDraft) -> Void) {
        _draft = ViewState(wrappedValue: draft)
        original = draft
        self.onClose = onClose
        self.onOpen = onOpen
    }

    private var title: String {
        if draft.isSubtask { return draft.isNew ? "New Subtask" : "Edit Subtask" }
        return draft.isNew ? "New Task" : "Edit Task"
    }

    private var hasSubtasks: Bool {
        draft.taskID.map { id in
            store.tasks.contains { $0.listID == store.currentID(draft.homeListID) && $0.parentID == store.currentID(id) }
        } ?? false
    }

    private var parentTitle: String {
        let parent = store.tasks.first {
            $0.listID == store.currentID(draft.listID) && $0.taskID == draft.parentID.map(store.currentID)
        }
        return parent.map { $0.title.isEmpty ? "(No title)" : $0.title } ?? "Another task"
    }

    var body: some View {
        VStack(spacing: 0) {
            EditorHeader(title: title,
                         canSave: !draft.title.trimmingCharacters(in: .whitespaces).isEmpty,
                         saving: saving, onCancel: onClose, onSave: save)
            Divider()
            Form {
                Section {
                    TextField("Title", text: $draft.title, prompt: Text(draft.isSubtask ? "Subtask title" : "Task title"))
                        .focusOnAppear(draft.isNew)
                    if draft.isSubtask {
                        LabeledContent("Subtask of", value: parentTitle)
                    } else {
                        Picker("List", selection: $draft.listID) {
                            AccountSections(groups: store.taskListChoices(for: draft)) { list in
                                Text(list.title).tag(list.id)
                            }
                        }
                        if draft.isMoving && hasSubtasks {
                            Text("Its subtasks move with it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Toggle("Due date", isOn: $draft.hasDue)
                    if draft.hasDue {
                        DatePicker("Due", selection: $draft.due, displayedComponents: [.date])
                            .datePickerStyle(.field)
                    }
                }
                Section {
                    NotesField(text: $draft.notes)
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.caption)
                }
                if !draft.isNew && !draft.isSubtask {
                    Section {
                        Button(action: addSubtask) { Label("Add Subtask", systemImage: "plus") }
                            .disabled(saving)
                    }
                }
                if !draft.isNew {
                    Section {
                        Button(hasSubtasks ? "Mark Completed (with Subtasks)" : "Mark Completed", action: complete)
                            .disabled(saving)
                        DeleteRow(label: "Delete Task",
                                  prompt: hasSubtasks ? "Delete this task and its subtasks?" : "Delete this task?",
                                  disabled: saving, onDelete: delete)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .preference(key: UnsavedChangesKey.self, value: draft != original)
    }

    private func save() {
        saving = true
        error = nil
        Task {
            do {
                try await store.save(draft)
                onClose()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }

    /// Saves pending edits first, so they aren't lost, then completes the task.
    private func complete() {
        guard let taskID = draft.taskID else { return }
        saving = true
        error = nil
        Task {
            do {
                let savedID = draft != original ? try await store.save(draft) ?? taskID : taskID
                await store.complete(listID: draft.listID, taskID: savedID)
                onClose()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }

    /// Saves pending edits to the parent first, so they aren't lost when the editor switches.
    private func addSubtask() {
        guard let taskID = draft.taskID else { return }
        guard draft != original else { return onOpen(TaskDraft(subtaskOf: taskID, listID: draft.listID)) }
        saving = true
        error = nil
        Task {
            do {
                let savedID = try await store.save(draft) ?? taskID
                onOpen(TaskDraft(subtaskOf: savedID, listID: draft.listID))
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }

    private func delete() {
        saving = true
        Task {
            do {
                try await store.deleteTask(draft)
                onClose()
            } catch {
                self.error = error.localizedDescription
            }
            saving = false
        }
    }
}
