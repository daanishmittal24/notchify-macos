import AppKit
import Defaults
import EventKit
import SwiftUI
import UniformTypeIdentifiers

struct NotchifyPanel: View {
    @ObservedObject private var timer = NotchifyFocus.shared
    @ObservedObject private var notes = NotchifyNotes.shared
    @ObservedObject private var coordinator = NotchifyViewCoordinator.shared
    let albumArtNamespace: Namespace.ID
    let showsBuddy: Bool
    let buddyEnjoysMusic: Bool
    let buddyReminder: BuddyReminder?
    let dismissBuddyReminder: () -> Void
    @EnvironmentObject private var vm: NotchifyViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Default(.showCalendar) private var showCalendar
    @Default(.notchifyShelf) private var showShelf
    @AppStorage("notchify.showMusic") private var showMusic = true
    @AppStorage("notchify.showFocus") private var showFocus = true
    @AppStorage("notchify.showNotes") private var showNotes = true
    @AppStorage("notchify.showReminders") private var showReminders = true
    @AppStorage("notchify.showQuotes") private var showQuotes = true
    @AppStorage("notchify.voiceCapture") private var voiceCapture = true
    @State private var quoteOffset = 0
    @State private var showTimerSettings = false
    @State private var launchError: String?
    @ObservedObject private var battery = BatteryStatusViewModel.shared
    @Default(.showBatteryIndicator) private var showBattery
    @Default(.settingsIconInNotch) private var showSettings
    @AppStorage("notchify.showAppShortcuts") private var showAppShortcuts = true
    @AppStorage("notchify.pinnedApps") private var pinnedApps = "[\"com.apple.Music\",\"com.apple.Notes\",\"com.apple.reminders\",\"com.apple.Safari\"]"

    enum Tab: String, CaseIterable {
        case home = "Home", notes = "Notes", reminders = "Reminders", shelf = "Shelf"

        var icon: String {
            switch self {
            case .home: "house"
            case .notes: "note.text"
            case .reminders: "checklist"
            case .shelf: "tray"
            }
        }
    }

    private var tabs: [Tab] {
        [.home] + (showNotes ? [.notes] : [])
            + (showReminders ? [.reminders] : []) + (showShelf ? [.shelf] : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: vm.panelTab == .shelf ? 7 : 11) {
            HStack(spacing: 3) {
                ForEach(tabs, id: \.self) { tab in
                    Button {
                        if vm.panelTab != tab { playHaptic() }
                        vm.panelTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Label(tab.rawValue, systemImage: tab.icon)
                        }
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .foregroundStyle(vm.panelTab == tab ? .white : .secondary)
                        .background(.white.opacity(vm.panelTab == tab ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(vm.panelTab == tab ? .isSelected : [])
                }
                Spacer(minLength: 6)
                if coordinator.sneakPeek.show, let symbol = hudSymbol {
                    let level = min(1, max(0, coordinator.sneakPeek.value))
                    HStack(spacing: 6) {
                        Image(systemName: symbol)
                            .font(.caption.weight(.semibold))
                        Capsule()
                            .fill(.white.opacity(0.22))
                            .overlay(alignment: .leading) {
                                Capsule().fill(.white).frame(width: 26 * level)
                            }
                            .frame(width: 26, height: 3)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background { Capsule().fill(Color.white.opacity(0.1)) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(hudLevelLabel)
                    .accessibilityValue(Double(level).formatted(.percent.precision(.fractionLength(0))))
                }
                if showBattery {
                    NotchifyBatteryView(
                        batteryWidth: 23, isCharging: battery.isCharging,
                        isInLowPowerMode: battery.isInLowPowerMode, isPluggedIn: battery.isPluggedIn,
                        levelBattery: battery.levelBattery, maxCapacity: battery.maxCapacity,
                        timeToFullCharge: battery.timeToFullCharge
                    )
                }
                if showMirror {
                    toolbarButton("Camera", icon: "web.camera") {
                        vm.panelTab = .home
                        vm.toggleCameraPreview()
                    }
                }
                if showSettings {
                    toolbarButton("Settings", icon: "gearshape") { SettingsWindowController.shared.showWindow() }
                }
                toolbarButton("Close", icon: "xmark") { vm.close() }
            }
            Rectangle().fill(.white.opacity(0.11)).frame(height: 1)
            buddyAndQuoteRow
            Group {
                if let message = launchError ?? notes.error {
                    errorPage(message)
                } else if vm.panelTab == .home {
                    overview
                } else if vm.panelTab == .shelf {
                    ShelfView().frame(height: 142)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            switch vm.panelTab {
                            case .home, .shelf: EmptyView()
                            case .notes: notesPage
                            case .reminders: NotchifyRemindersPage()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 8)
            .id(vm.panelTab)
            .transition(reduceMotion ? .identity : .opacity)
        }
        .onChange(of: tabs, initial: true) { _, available in
            if !available.contains(vm.panelTab) { vm.panelTab = .home }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: vm.panelTab)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .background(NotchifyKeyboardAccess())
    }

    @Default(.showMirror) private var showMirror

    private var hudSymbol: String? {
        switch coordinator.sneakPeek.type {
        case .volume: volumeHUDSymbol(coordinator.sneakPeek.value, icon: coordinator.sneakPeek.icon)
        case .brightness: "sun.max"
        case .backlight: "keyboard"
        default: nil
        }
    }

    private var hudLevelLabel: String {
        switch coordinator.sneakPeek.type {
        case .brightness: "Display brightness"
        case .backlight: "Keyboard brightness"
        default: "Volume"
        }
    }

    private func playHaptic() {
        guard Defaults[.enableHaptics] else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func toolbarButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            playHaptic()
            action()
        } label: {
            Image(systemName: icon)
                .font(.callout.weight(.semibold))
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }

    private func errorPage(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Error", systemImage: "exclamationmark.circle")
                .font(.headline)
                .foregroundStyle(.orange)
            ScrollView { Text(message).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                .frame(maxHeight: 105)
            Button("OK") {
                if launchError != nil { launchError = nil } else { notes.dismissError() }
            }
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    private var appIDs: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(pinnedApps.utf8))) ?? []
    }

    private func setAppIDs(_ ids: [String]) {
        if let data = try? JSONEncoder().encode(ids) { pinnedApps = String(decoding: data, as: UTF8.self) }
    }

    private var appShortcuts: some View {
        LazyVGrid(columns: [GridItem(.fixed(31)), GridItem(.fixed(31))], spacing: 6) {
            ForEach(appIDs, id: \.self) { id in
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    let name = url.deletingPathExtension().lastPathComponent
                    Button {
                        playHaptic()
                        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                            if let error { Task { @MainActor in launchError = error.localizedDescription } }
                        }
                    } label: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable().scaledToFit().frame(width: 25, height: 25)
                            .frame(width: 31, height: 31)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(name)")
                    .help(name)
                    .contextMenu {
                        Button("Remove shortcut") { setAppIDs(appIDs.filter { $0 != id }) }
                    }
                }
            }
            if appIDs.count < 6 {
                toolbarButton("Add app shortcut", icon: "plus") { chooseApp() }
            }
        }
        .frame(width: 70)
    }

    private func chooseApp() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.application]
        picker.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        picker.prompt = "Add"
        SharingStateManager.shared.beginInteraction()
        NSApp.activate()
        picker.begin { response in
            defer { SharingStateManager.shared.endInteraction() }
            guard response == .OK, let url = picker.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
            if !appIDs.contains(id) && appIDs.count < 6 { setAppIDs(appIDs + [id]) }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showMusic || showCalendar || showMirror || showFocus || showAppShortcuts {
                HStack(alignment: .center, spacing: 16) {
                    if showMusic || showCalendar || showMirror {
                        NotchHomeView(albumArtNamespace: albumArtNamespace, showMusic: showMusic)
                            .frame(height: showMusic ? 132 : 112)
                    }
                    if showAppShortcuts {
                        if showMusic || showCalendar || showMirror {
                            Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 100)
                        }
                        appShortcuts
                    }
                    if showFocus {
                        if showMusic || showCalendar || showMirror || showAppShortcuts {
                            Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 100)
                        }
                        homeFocus
                            .frame(width: 126, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showNotes || showReminders {
                HStack(alignment: .top, spacing: 0) {
                    if showNotes {
                        shortcut(.notes, title: notes.recording ? "Recording…" : notes.notes.first?.text ?? "No captures yet",
                                 detail: notes.notes.first?.createdAt.formatted(date: .abbreviated, time: .shortened) ?? "Voice notes")
                    }
                    if showReminders {
                        NotchifyRemindersPage { playHaptic(); vm.panelTab = .reminders }
                    }

                }
                .padding(.vertical, 3)
                .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.11)).frame(height: 1) }
            }
            if !showMusic && !showCalendar && !showMirror && !showAppShortcuts && !showFocus && tabs.count == 1 && !showQuotes {
                Text("Choose features in Settings to customize Home.").foregroundStyle(.secondary)
            }
        }
    }

    private var homeFocus: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                Label(timer.cycle.phase.rawValue, systemImage: "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.mint)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button { playHaptic(); showTimerSettings.toggle() } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 23, height: 23)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Timer settings")
                .help("Timer settings")
                .popover(isPresented: $showTimerSettings, arrowEdge: .bottom) {
                    timerSettings
                        .onAppear { SharingStateManager.shared.beginInteraction() }
                        .onDisappear { SharingStateManager.shared.endInteraction() }
                }
            }

            Text(timer.countdown)
                .font(.system(size: 29, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            HStack(spacing: 9) {
                Button { playHaptic(); timer.toggle() } label: {
                    Image(systemName: timer.cycle.deadline == nil ? "play.fill" : "pause.fill")
                        .frame(width: 28, height: 26)
                        .background(.mint.opacity(0.16), in: RoundedRectangle(cornerRadius: 7))
                }
                .accessibilityLabel(timer.cycle.deadline != nil ? "Pause" : timer.cycle.pausedSeconds != nil ? "Resume" : "Start")
                Button { playHaptic(); timer.reset() } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 22, height: 26)
                }
                .accessibilityLabel("Reset timer")
                Button { playHaptic(); timer.skip() } label: {
                    Image(systemName: "forward.end.fill").frame(width: 22, height: 26)
                }
                .accessibilityLabel("Skip phase")
            }
            .font(.caption)
            .buttonStyle(.plain)
        }
    }

    private func shortcut(_ tab: Tab, title: String, detail: String) -> some View {
        Button { playHaptic(); vm.panelTab = tab } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label(tab.rawValue, systemImage: tab.icon)
                    .font(.caption.weight(.medium)).foregroundStyle(.mint)
                Text(title).font(.headline).monospacedDigit().lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var buddyMood: BuddyMood? {
        if notes.recording { return .listening }
        if notes.error != nil { return .error }
        return buddyEnjoysMusic ? .enjoyingMusic : nil
    }

    @ViewBuilder
    private var buddyAndQuoteRow: some View {
        if showsBuddy || (vm.panelTab == .home && showQuotes) {
            HStack(spacing: 10) {
                if showsBuddy {
                    NotchifyBuddy(activity: buddyMood)
                        .scaleEffect(1.55)
                        .frame(width: 54, height: 34)
                        .background(.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                if vm.panelTab == .home && showQuotes {
                    quoteCard.layoutPriority(1)
                } else {
                    Spacer(minLength: 0)
                }
                if showsBuddy, let buddyReminder {
                    BuddyReminderMessage(reminder: buddyReminder, dismiss: dismissBuddyReminder)
                        .padding(.leading, 8)
                        .padding(.trailing, 4)
                        .background(.white.opacity(0.09), in: Capsule())
                }
            }
            .padding(.horizontal, 3)
        }
    }

    private var quoteCard: some View {
        let quotes = [
            "Make the next step small enough to start.",
            "Give one thing your full attention.",
            "A quiet minute can change the pace of your day.",
            "Make a little progress you can come back to.",
            "Leave yourself a clear place to begin again.",
            "Take the break. The work will still be there."
        ]
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        let quote = quotes[(day + quoteOffset) % quotes.count]
        return HStack(spacing: 10) {
            Image(systemName: "quote.opening").foregroundStyle(.mint)
            Text(quote)
                .font(.system(.callout, design: .serif))
                .lineLimit(1)
                .contentTransition(.opacity)
                .id(quote)
                .transition(.opacity)
            Spacer()
            Button {
                playHaptic()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    quoteOffset = (quoteOffset + 1) % quotes.count
                }
            } label: {
                Image(systemName: "arrow.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next motivational quote")
            .help("Next quote")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private var timerSettings: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Timer settings").font(.headline)
            Stepper("Focus · \(timer.cycle.focusMinutes) min", value: $timer.cycle.focusMinutes, in: 1...180)
            Stepper("Short break · \(timer.cycle.shortMinutes) min", value: $timer.cycle.shortMinutes, in: 1...180)
            Stepper("Long break · \(timer.cycle.longMinutes) min", value: $timer.cycle.longMinutes, in: 1...180)
            if let completion = timer.completion { Text(completion).foregroundStyle(.mint) }
            Text("\(timer.cycle.history.filter { $0.phase == .focus }.count) completed focus sessions")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(15)
        .frame(width: 250)
    }

    private var notesPage: some View {
        Group {
            HStack {
                if voiceCapture {
                    Button(notes.recording ? "Finish recording" : "Record note") { notes.toggle() }
                }
                Button("Open Notes") { notes.openWindow() }
            }
            if voiceCapture {
                Picker("Hold to record", selection: $notes.shortcut) {
                    Text("Fn / Globe").tag("Fn")
                    Text("F8").tag("F8")
                }
                Button("Enable global shortcut") { notes.enableGlobalShortcut() }
                Toggle("Copy new captures to Apple Notes", isOn: $notes.mirror)
            }
            ForEach(notes.notes.prefix(3)) { note in
                VStack(alignment: .leading) {
                    Text(note.text).lineLimit(2)
                    Text(note.createdAt.formatted()).font(.caption).foregroundStyle(.secondary)
                    if let failure = note.exportError {
                        Text(failure).font(.caption).foregroundStyle(.orange)
                        Button("Retry export") { notes.export(note.id) }
                    }
                }
            }
        }
    }

}

private struct NotchifyRemindersPage: View {
    @State private var reminders: [ReminderSummary] = []
    @State private var status = EKEventStore.authorizationStatus(for: .reminder)
    @State private var refresh = 0
    @State private var loading = true
    @State private var requestingAccess = false

    var openPage: (() -> Void)? = nil

    @ViewBuilder
    private var homePreview: some View {
        if let openPage {
            Button(action: openPage) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Apple Reminders", systemImage: "checklist")
                        .font(.caption.weight(.medium)).foregroundStyle(.mint)
                    if status == .fullAccess, !reminders.isEmpty {
                        ForEach(reminders.prefix(3)) { reminder in
                            Label(reminder.title, systemImage: "circle")
                                .font(.caption).lineLimit(1)
                        }
                    } else {
                        Text(status == .fullAccess
                             ? (loading ? "Loading reminders…" : "No unfinished reminders")
                             : "Open Reminders to allow access")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    var body: some View {
        Group {
            if openPage != nil { homePreview } else { fullList }
        }
        .task(id: refresh) {
            status = EKEventStore.authorizationStatus(for: .reminder)
            guard status == .fullAccess else {
                reminders = []
                return
            }
            let current = await CalendarManager.shared.unfinishedReminders()
            guard !Task.isCancelled else { return }
            reminders = current
            loading = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in refresh += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh += 1 }
    }

    private var fullList: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Unfinished reminders").font(.headline)
                Spacer()
                Button("Open Reminders") {
                    NSWorkspace.shared.openApplication(
                        at: URL(fileURLWithPath: "/System/Applications/Reminders.app"),
                        configuration: NSWorkspace.OpenConfiguration()
                    )
                }
            }
            if status == .fullAccess {
                if loading {
                    ProgressView().controlSize(.small)
                } else if reminders.isEmpty {
                    Text("No unfinished reminders.").foregroundStyle(.secondary)
                }
                ForEach(reminders) { reminder in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "circle").foregroundStyle(.mint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(reminder.title)
                            Text(reminder.list).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let due = reminder.due {
                            Text(due.formatted(date: .abbreviated, time: reminder.isAllDay ? .omitted : .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                }
            } else if status == .notDetermined {
                Button("Allow Reminders access") {
                    requestingAccess = true
                    Task {
                        await CalendarManager.shared.checkReminderAuthorization()
                        requestingAccess = false
                        refresh += 1
                    }
                }
                .disabled(requestingAccess)
            } else {
                Text("Allow Notchify in System Settings → Privacy & Security → Reminders.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct NotchifyKeyboardAccess: NSViewRepresentable {
    final class AccessView: NSView {
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let panel = window as? NotchifySkyLightWindow, panel !== newWindow {
                panel.acceptsNotchifyKeyboardInput = false
                if panel.isKeyWindow { panel.resignKey() }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? NotchifySkyLightWindow)?.acceptsNotchifyKeyboardInput = true
        }
    }

    func makeNSView(context: Context) -> AccessView { AccessView() }
    func updateNSView(_ nsView: AccessView, context: Context) {}
}
