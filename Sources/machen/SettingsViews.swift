import SwiftUI
import ServiceManagement

struct SignInView: View {
    @EnvironmentObject private var auth: GoogleAuth
    @EnvironmentObject private var accounts: Accounts
    @ViewState private var error: String?

    /// Accounts whose session expired, when none is signed in.
    private var signedOut: [AccountState] { accounts.states.filter { !$0.isActive } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 36, height: 36)
                Text("machen").font(.title2.bold())
            }
            Text("Connect your Google account to see your upcoming events and open tasks. You can add more accounts later in Settings → Sources.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let account = signedOut.first {
                Text("The Google session of \(account.name) expired. Please sign in again.")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !auth.hasBundledClient {
                Text("This build has no Google client built in. You need an OAuth client of type “Desktop app” from Google Cloud Console, with the Google Calendar API and Google Tasks API enabled. The README walks through it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("Client ID", text: $auth.clientID)
                    .textFieldStyle(.roundedBorder)
                SecureField("Client secret", text: $auth.clientSecret)
                    .textFieldStyle(.roundedBorder)
            }

            if auth.isSigningIn {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in in your browser…").font(.callout)
                    Spacer()
                    Button("Cancel") { auth.cancelSignIn() }
                }
            } else {
                Button("Sign in with Google") {
                    error = nil
                    Task {
                        do {
                            // An expired account is offered first in the browser
                            try await accounts.signInToGoogle(renewing: signedOut.first?.id)
                        } catch is CancellationError {
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!auth.canSignIn)
            }

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            Spacer()
            HStack {
                if !auth.hasBundledClient {
                    Link("Open Google Cloud Console",
                         destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                        .font(.caption)
                }
                Spacer()
                Button("Quit machen") { NSApp.terminate(nil) }
                    .controlSize(.small)
            }
        }
        .padding(16)
    }
}

/// The three pages of Settings.
enum SettingsPanel: String, CaseIterable, Identifiable {
    case general, sources, styling

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

struct SettingsView: View {
    @EnvironmentObject private var auth: GoogleAuth
    @EnvironmentObject private var accounts: Accounts
    @EnvironmentObject private var store: Store
    @ViewState private var panel: SettingsPanel
    /// Read when Settings appears (querying it on every redraw would be wasteful).
    @ViewState private var launchStatus = SMAppService.Status.notRegistered
    @ViewState private var launchError: String?
    @ViewState private var signInError: String?
    @ViewState private var deletingCompleted = false
    @ViewState private var deleteCompletedError: String?
    let onClose: () -> Void

    init(panel: SettingsPanel = .general, onClose: @escaping () -> Void) {
        _panel = ViewState(wrappedValue: panel)
        self.onClose = onClose
    }

    /// "Version 1.0 (1)" from the app bundle; "Development build" when run without one (`swift run`).
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else { return "Development build" }
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(version) (\($0))" } ?? "Version \(version)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Settings").font(.headline)
                Spacer()
                Color.clear.frame(width: 50, height: 1)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            Picker("Settings page", selection: $panel) {
                ForEach(SettingsPanel.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, 18)
            .padding(.bottom, 8)
            switch panel {
            case .general: general
            case .sources: sources
            case .styling: styling
            }
        }
        .onAppear { launchStatus = SMAppService.mainApp.status }
        // Signing in happens in the browser, which closes the panel: come back to it here
        .preference(key: UnsavedChangesKey.self, value: auth.isSigningIn)
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = error.localizedDescription
        }
        launchStatus = SMAppService.mainApp.status
    }

    // MARK: General: what's shown, app behaviour, links

    private var general: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("machen").font(.headline)
                        Text(Self.versionText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            Section("Show") {
                // Value on the right, next to the arrows, like the menus below
                LabeledContent("Days of events") {
                    HStack(spacing: 6) {
                        Text(store.eventDays == 1 ? "1 day" : "\(store.eventDays) days")
                            .foregroundStyle(.primary)
                        Stepper("Days of events", value: $store.eventDays, in: Store.eventDayRange)
                            .labelsHidden()
                    }
                }
                Picker("Multi-day events", selection: $store.multiDayMode) {
                    ForEach(MultiDayMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Tasks", selection: $store.taskFilter) {
                    ForEach(TaskFilter.allCases) { Text($0.label).tag($0) }
                }
                Picker("Sort tasks by", selection: $store.taskSort) {
                    ForEach(TaskSort.allCases) { Text($0.label).tag($0) }
                }
                if store.taskSort == .myOrder {
                    Text("Drag tasks in the list to reorder them. Google Tasks shows the same order under My order.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("App") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchStatus == .enabled || launchStatus == .requiresApproval },
                    set: setLaunchAtLogin))
                if launchStatus == .requiresApproval {
                    HStack {
                        Text("macOS needs your approval in System Settings → Login Items.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open") { SMAppService.openSystemSettingsLoginItems() }
                            .controlSize(.small)
                    }
                }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
                // There are none while events are hidden
                Toggle("Event notifications", isOn: Binding(
                    get: { store.notificationsEnabled && store.shownItems.includesEvents },
                    set: { store.notificationsEnabled = $0 }))
                    .help("Shows the popup reminders you set in Google Calendar, for the calendars shown in machen")
                    .disabled(!store.shownItems.includesEvents)
                if !store.shownItems.includesEvents {
                    Text("Off while machen shows only tasks (see Sources).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if store.notificationsEnabled && store.shownItems.includesEvents && store.notificationsBlocked {
                    HStack {
                        Text("Notifications are turned off for machen in System Settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open") {
                            let id = Bundle.main.bundleIdentifier ?? ""
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
                        }
                        .controlSize(.small)
                    }
                }
            }
            Section("Links") {
                Link("Google Calendar", destination: URL(string: "https://calendar.google.com")!)
                Link("Google Tasks", destination: URL(string: "https://tasks.google.com")!)
                Link("machen on GitHub", destination: URL(string: "https://github.com/bernorieder/machen")!)
            }
            Section("Credits") {
                Link("Fist icon: Font Awesome Free (CC BY 4.0)",
                     destination: URL(string: "https://fontawesome.com/license/free")!)
            }
            Section {
                Button("Quit machen") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Sources: accounts; which calendars and task lists, their order and list colours

    private func signIn(renewing accountID: String? = nil) {
        signInError = nil
        Task {
            do {
                try await accounts.signInToGoogle(renewing: accountID)
            } catch is CancellationError {
            } catch {
                signInError = error.localizedDescription
            }
        }
    }

    /// The account a calendar or list belongs to, shown below its name when there are several.
    private func accountName(_ accountID: String) -> String? {
        accounts.states.count > 1 ? accounts.state(accountID)?.name : nil
    }

    private var sources: some View {
        Form {
            Section("Accounts") {
                ForEach(accounts.states) { account in
                    AccountRow(account: account, busy: auth.isSigningIn,
                               onSignIn: { signIn(renewing: account.id) },
                               onRemove: { accounts.remove(account.id) })
                }
                if auth.isSigningIn {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Finish signing in in your browser…")
                        Spacer()
                        Button("Cancel") { auth.cancelSignIn() }
                    }
                } else {
                    Button { signIn() } label: { Label("Add Google Account", systemImage: "plus") }
                }
                if let signInError {
                    Text(signInError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            Section {
                Picker("Show", selection: $store.shownItems) {
                    ForEach(ShownItems.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if store.shownItems.includesEvents {
                Section {
                    let calendars = store.calendars
                    ForEach(Array(calendars.enumerated()), id: \.element.id) { index, cal in
                        ReorderRow(id: cal.id, onDrop: { store.moveCalendar($0, onto: cal.id) },
                                   onMoveUp: index > 0 ? { store.moveCalendar(cal.id, onto: calendars[index - 1].id) } : nil,
                                   onMoveDown: index < calendars.count - 1
                                       ? { store.moveCalendar(cal.id, onto: calendars[index + 1].id) } : nil) {
                            // The calendar's colour comes from Google Calendar. The padding lines it up
                            // with the list colours below, which are menus with a little padding of their own.
                            Image(nsImage: ListPalette.swatch(cal.color ?? "#888888"))
                                .padding(.horizontal, 3)
                                .accessibilityHidden(true)
                            Toggle(isOn: Binding(get: { store.isShown(cal) }, set: { store.setShown(cal, $0) })) {
                                SourceLabel(name: cal.name, account: accountName(cal.accountID))
                            }
                        }
                    }
                } header: {
                    Text("Calendars")
                } footer: {
                    Text("Drag to reorder. Events at the same time follow this order.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if store.shownItems.includesTasks {
                Section {
                    let lists = store.taskLists
                    ForEach(Array(lists.enumerated()), id: \.element.id) { index, list in
                        ReorderRow(id: list.id, onDrop: { store.moveTaskList($0, onto: list.id) },
                                   onMoveUp: index > 0 ? { store.moveTaskList(list.id, onto: lists[index - 1].id) } : nil,
                                   onMoveDown: index < lists.count - 1
                                       ? { store.moveTaskList(list.id, onto: lists[index + 1].id) } : nil) {
                            Menu {
                                ForEach(ListPalette.colors, id: \.hex) { color in
                                    Button {
                                        store.setColor(color.hex, for: list)
                                    } label: {
                                        Label { Text(color.name) } icon: { Image(nsImage: ListPalette.swatch(color.hex)) }
                                    }
                                }
                            } label: {
                                Image(nsImage: ListPalette.swatch(store.colorHex(for: list)))
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("Choose colour")
                            .accessibilityLabel("Colour of \(list.title)")
                            Toggle(isOn: Binding(get: { store.isShown(list) }, set: { store.setShown(list, $0) })) {
                                SourceLabel(name: list.title, account: accountName(list.accountID))
                            }
                        }
                    }
                } header: {
                    Text("Task lists")
                } footer: {
                    Text("Drag to reorder the lists in the main screen. Click a dot to change a list's colour.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Show completed tasks", isOn: $store.showsCompletedTasks)
                    if store.showsCompletedTasks {
                        let count = store.deletableCompletedTasks.count
                        HStack {
                            DeleteRow(label: count == 1 ? "Delete 1 Completed Task" : "Delete \(count) Completed Tasks",
                                      prompt: count == 1 ? "Delete it for good?" : "Delete all \(count) for good?",
                                      disabled: count == 0 || deletingCompleted, onDelete: deleteCompleted)
                                .id(count)
                            if deletingCompleted { ProgressView().controlSize(.small) }
                        }
                        if let deleteCompletedError {
                            Text(deleteCompletedError)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        }
                    }
                } footer: {
                    Text(store.showsCompletedTasks
                         ? "They show under each list's open tasks. Deleting them removes the completed tasks of the lists above from Google Tasks too, and can't be undone."
                         : "Shows them under each list's open tasks, with a button here to delete them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func deleteCompleted() {
        deletingCompleted = true
        deleteCompletedError = nil
        Task {
            do {
                try await store.deleteCompletedTasks()
            } catch {
                deleteCompletedError = error.localizedDescription
            }
            deletingCompleted = false
        }
    }

    // MARK: Styling: menu bar icon, text sizes and spacing

    private var styling: some View {
        Form {
            Section {
                Picker("Menu bar icon", selection: $store.menuBarIcon) {
                    ForEach(MenuBarIcon.choices, id: \.symbol) { choice in
                        Label { Text(choice.name) } icon: { MenuBarIcon.image(choice.symbol) }
                            .tag(choice.symbol)
                    }
                }
            }
            Section("Text size") {
                Picker("Headings", selection: $store.headingTextSize) {
                    ForEach(TextSize.allCases) { Text($0.label).tag($0) }
                }
                .help("EVENTS and TASKS, day headings and list names")
                Picker("Item names", selection: $store.nameTextSize) {
                    ForEach(TextSize.allCases) { Text($0.label).tag($0) }
                }
                .help("Event and task titles")
                Picker("Item details", selection: $store.detailTextSize) {
                    ForEach(TextSize.allCases) { Text($0.label).tag($0) }
                }
                .help("Times, places, notes, due dates, and subtasks")
            }
            Section("Panel") {
                Picker("Height", selection: $store.panelHeight) {
                    ForEach(PanelHeight.allCases) { Text($0.label).tag($0) }
                }
                Picker("Spacing", selection: $store.density) {
                    ForEach(RowDensity.allCases) { Text($0.label).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// An account in Settings → Sources, with buttons to sign in to it again and to remove it.
struct AccountRow: View {
    let account: AccountState
    /// Signing in to an account is under way.
    let busy: Bool
    let onSignIn: () -> Void
    let onRemove: () -> Void
    /// Inline confirmation (alerts and dialogs tend to dismiss menu bar windows).
    @ViewState private var confirming = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.crop.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(account.isActive || confirming ? Color.secondary : Color.orange)
            }
            Spacer()
            Group {
                if confirming {
                    Button("Cancel") { confirming = false }
                    Button("Remove", role: .destructive, action: onRemove)
                } else {
                    if !account.isActive {
                        Button("Sign In Again", action: onSignIn)
                            .disabled(busy)
                    }
                    Button("Remove") { confirming = true }
                        .help("Signs machen out of this account and removes its calendars and task lists")
                }
            }
            .controlSize(.small)
        }
    }

    private var status: String {
        if confirming { return "Remove this account from machen?" }
        return account.isActive ? "Google" : "Signed out"
    }
}

/// A calendar's or task list's name, with its account below when there are several accounts.
struct SourceLabel: View {
    let name: String
    let account: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
            if let account {
                Text(account)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }
}

/// A Settings row with a drag handle. Dropping another row of the same section onto it moves
/// that row into this one's place.
struct ReorderRow<Content: View>: View {
    let id: String
    let onDrop: (_ draggedID: String) -> Void
    /// Offered as accessibility actions, since dragging isn't possible with VoiceOver.
    let onMoveUp: (() -> Void)?
    let onMoveDown: (() -> Void)?
    let content: Content
    @ViewState private var isTargeted = false

    init(id: String, onDrop: @escaping (_ draggedID: String) -> Void, onMoveUp: (() -> Void)? = nil,
         onMoveDown: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.id = id
        self.onDrop = onDrop
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help("Drag to reorder")
            content
        }
        .contentShape(Rectangle())
        .draggable(id)
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first else { return false }
            onDrop(dragged)
            return true
        } isTargeted: { isTargeted = $0 }
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.accentColor.opacity(isTargeted ? 0.18 : 0))
                .padding(-4)
        )
        .accessibilityActions {
            if let onMoveUp { Button("Move up", action: onMoveUp) }
            if let onMoveDown { Button("Move down", action: onMoveDown) }
        }
    }
}
