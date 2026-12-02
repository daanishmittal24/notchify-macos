import AppKit
import ApplicationServices
import AVFoundation
import Speech
import SwiftUI

struct NotchifyNote: Codable, Identifiable {
    var id = UUID()
    var createdAt = Date()
    var text: String
    let original: String
    var exported = false
    var exportError: String?
}

@MainActor
final class NotchifyNotes: ObservableObject {
    static let shared = NotchifyNotes()
    @Published private(set) var notes: [NotchifyNote] = []
    @Published private(set) var recording = false
    @Published private(set) var error: String?
    @Published var shortcut = UserDefaults.standard.string(forKey: "notchify.captureShortcut") ?? "Fn" {
        didSet { UserDefaults.standard.set(shortcut, forKey: "notchify.captureShortcut") }
    }
    @Published var mirror = UserDefaults.standard.bool(forKey: "notchify.mirrorNotes") {
        didSet { UserDefaults.standard.set(mirror, forKey: "notchify.mirrorNotes") }
    }

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var activeCapture: UUID?
    private var held = false
    private var lastText = ""
    private var monitors: [Any] = []
    private var window: NSWindow?
    private var exports: Set<UUID> = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: "notchify.notes") {
            notes = (try? JSONDecoder().decode([NotchifyNote].self, from: data)) ?? []
        }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor in self?.handle(event) }
            return event
        }) { monitors.append(monitor) }
    }

    func dismissError() { error = nil }

    func enableGlobalShortcut() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            error = "Allow notchify-macos in Accessibility to capture outside the notch."
        } else {
            error = nil
        }
    }

    private func handle(_ event: NSEvent) {
        if shortcut == "Fn", event.type == .flagsChanged, event.keyCode == 63 {
            setHeld(event.modifierFlags.contains(.function))
        } else if shortcut == "F8", event.keyCode == 100,
                  event.type == .keyUp || (event.type == .keyDown && !event.isARepeat) {
            setHeld(event.type == .keyDown)
        }
    }

    private func setHeld(_ pressed: Bool) {
        guard held != pressed else { return }
        held = pressed
        if pressed { begin() } else { stop() }
    }

    func toggle() {
        if activeCapture != nil { stop() } else { begin() }
    }

    func begin() {
        guard UserDefaults.standard.object(forKey: "notchify.voiceCapture") as? Bool != false,
              activeCapture == nil else { return }
        let id = UUID()
        activeCapture = id
        lastText = ""
        error = nil
        Task { [self] in
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard activeCapture == id else { return }
            guard speech == .authorized, microphone else {
                finish(id, message: "Enable microphone and speech recognition in System Settings.")
                return
            }
            guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
                finish(id, message: "Speech recognition is unavailable.")
                return
            }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                finish(id, message: "No microphone input is available.")
                return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request.shouldReportPartialResults = true
            self.recognizer = recognizer
            self.request = request
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            recording = true
            recognition = recognizer.recognitionTask(with: request) { [weak self = self] result, failure in
                Task { @MainActor in
                    guard let self, self.activeCapture == id else { return }
                    if let result { self.lastText = result.bestTranscription.formattedString }
                    if result?.isFinal == true || failure != nil {
                        self.finish(id, message: self.lastText.isEmpty ? failure?.localizedDescription : nil)
                    }
                }
            }
            do { try engine.start() } catch { finish(id, message: error.localizedDescription) }
        }
    }

    func stop() {
        guard let id = activeCapture else { return }
        guard recording else { finish(id); return }
        endAudio()
        Task {
            try? await Task.sleep(for: .seconds(2))
            finish(id)
        }
    }

    private func endAudio() {
        guard recording else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recording = false
    }

    private func finish(_ id: UUID, message: String? = nil) {
        guard activeCapture == id else { return }
        activeCapture = nil
        endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
        error = message
        let text = lastText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let note = NotchifyNote(text: text, original: text)
        notes.insert(note, at: 0)
        persist()
        if mirror { export(note.id) }
    }

    func edit(_ id: UUID, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[index].text = text
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(notes) {
            UserDefaults.standard.set(data, forKey: "notchify.notes")
        }
    }

    func export(_ id: UUID) {
        guard let note = notes.first(where: { $0.id == id }), !note.exported,
              exports.insert(id).inserted else { return }
        let stamp = note.createdAt.formatted(date: .abbreviated, time: .standard)
        let title = "Notchify — \(stamp) [\(id.uuidString)]"
        let body = note.original.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "<br>")
        Task {
            let failure = Self.copyToAppleNotes(title: title, body: body)
            exports.remove(id)
            if let index = notes.firstIndex(where: { $0.id == id }) {
                notes[index].exported = failure == nil
                notes[index].exportError = failure
                persist()
            }
        }
    }

    private static func copyToAppleNotes(title: String, body: String) -> String? {
        func quote(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let script = """
        tell application id "com.apple.Notes"
            set targetAccount to default account
            if not (exists folder "Notchify" of targetAccount) then
                make new folder at targetAccount with properties {name:"Notchify"}
            end if
            set targetFolder to folder "Notchify" of targetAccount
            if not (exists note \(quote(title)) of targetFolder) then
                make new note at targetFolder with properties {name:\(quote(title)), body:\(quote("<h1>" + title + "</h1>" + body))}
            end if
        end tell
        """
        var failure: NSDictionary?
        guard let appleScript = NSAppleScript(source: script) else { return "Apple Notes export failed." }
        _ = appleScript.executeAndReturnError(&failure)
        return failure.map { $0[NSAppleScript.errorMessage] as? String ?? "Apple Notes export failed." }
    }

    func openWindow() {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: NotchifyNotesWindow()))
            panel.title = "Notchify Notes"
            panel.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            panel.isReleasedWhenClosed = false
            panel.setContentSize(NSSize(width: 570, height: 440))
            panel.center()
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct NotchifyNotesWindow: View {
    @ObservedObject private var store = NotchifyNotes.shared
    private var queryState = SwiftUI.State<String>(initialValue: "")
    private var query: String {
        get { queryState.wrappedValue }
        nonmutating set { queryState.wrappedValue = newValue }
    }
    private var selectionState = SwiftUI.State<UUID?>(initialValue: nil)
    private var selection: UUID? {
        get { selectionState.wrappedValue }
        nonmutating set { selectionState.wrappedValue = newValue }
    }

    var body: some View {
        HSplitView {
            VStack {
                TextField("Search notes", text: queryState.projectedValue)
                List(selection: selectionState.projectedValue) {
                    ForEach(store.notes.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }) { note in
                        VStack(alignment: .leading) {
                            Text(note.text).lineLimit(1)
                            Text(note.createdAt.formatted()).font(.caption).foregroundStyle(.secondary)
                        }.tag(note.id)
                    }
                }
            }.padding().frame(minWidth: 200)
            if let note = store.notes.first(where: { $0.id == selection }) {
                VStack(alignment: .leading) {
                    Text(note.createdAt.formatted()).foregroundStyle(.secondary)
                    TextEditor(text: Binding(get: { note.text }, set: { store.edit(note.id, text: $0) }))
                    if let failure = note.exportError {
                        Text(failure).foregroundStyle(.orange)
                        Button("Retry Apple Notes export") { store.export(note.id) }
                    }
                }.padding().frame(minWidth: 260)
            } else {
                ContentUnavailableView("Select a note", systemImage: "note.text")
            }
        }
    }
}
