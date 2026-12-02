import AppKit
import ApplicationServices
import SwiftUI
import UserNotifications

@MainActor
final class NotchifyDesktop: ObservableObject {
    static let shared = NotchifyDesktop()

    enum Source: String, CaseIterable, Identifiable, Sendable {
        case chatGPT = "ChatGPT", claude = "Claude"
        var id: String { rawValue }
        var bundle: String { self == .chatGPT ? "com.openai.chat" : "com.anthropic.claudefordesktop" }
    }

    enum Status: String, Sendable {
        case unknown = "Status unavailable", ready = "Ready", working = "Working"
        case done = "Done", attention = "Needs attention"
    }

    @Published private(set) var statuses: [Source: Status] = [:]
    @Published private(set) var enabled = Set<String>(UserDefaults.standard.stringArray(forKey: "notchify.desktop") ?? [])
    private var timer: Timer?
    private var refreshPending = false
    private var scanning = false
    private var configurationVersion = 0
    private var recentlyCompleted: [Source: Date] = [:]
    private var observers: [Source: Observation] = [:]

    private struct Observation {
        let process: pid_t
        let observer: AXObserver
    }

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func set(_ source: Source, enabled active: Bool) {
        if active {
            enabled.insert(source.id)
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        } else {
            enabled.remove(source.id)
        }
        if !active {
            statuses[source] = nil
            recentlyCompleted[source] = nil
        }
        configurationVersion += 1
        UserDefaults.standard.set(Array(enabled), forKey: "notchify.desktop")
        refresh()
    }

    func open(_ source: Source) {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundle).first {
            app.activate()
        } else if let url = installedApplication(source) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else if let url = URL(string: source == .chatGPT ? "https://chatgpt.com/" : "https://claude.ai/") {
            NSWorkspace.shared.open(url)
        }
    }

    func installedApplication(_ source: Source) -> URL? {
        if let registered = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundle) {
            return registered
        }
        let name = source.rawValue + ".app"
        let defaults = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        return defaults.map { $0.appendingPathComponent(name) }
            .first { Bundle(url: $0)?.bundleIdentifier == source.bundle }
    }

    private func refresh() {
        let sources = Source.allCases.filter { enabled.contains($0.id) }
        let trusted = !sources.isEmpty && AXIsProcessTrusted()
        var processes: [Source: pid_t] = [:]
        if trusted {
            for source in sources {
                processes[source] = NSRunningApplication.runningApplications(withBundleIdentifier: source.bundle)
                    .first?.processIdentifier
            }
        }
        updateObservers(processes)

        guard !scanning else {
            refreshPending = true
            return
        }
        guard !sources.isEmpty else { return }
        scanning = true
        let version = configurationVersion
        let targets = processes
        Task {
            let detected = await Task.detached(priority: .utility) {
                targets.mapValues { Self.detect(process: $0) }
            }.value
            scanning = false
            if version == configurationVersion {
                publish(Dictionary(uniqueKeysWithValues: sources.map { ($0, detected[$0] ?? .unknown) }))
            }
            if refreshPending {
                refreshPending = false
                refresh()
            }
        }
    }

    private func updateObservers(_ processes: [Source: pid_t]) {
        for source in Source.allCases {
            if let observation = observers[source] {
                if processes[source] == observation.process { continue }
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observation.observer), .commonModes)
                observers[source] = nil
            }
            guard let process = processes[source] else { continue }
            var observer: AXObserver?
            let result = AXObserverCreate(process, { _, _, _, _ in
                Task { @MainActor in NotchifyDesktop.shared.refresh() }
            }, &observer)
            guard result == .success, let observer else { continue }
            let app = AXUIElementCreateApplication(process)
            for event in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
                          kAXFocusedUIElementChangedNotification] {
                AXObserverAddNotification(observer, app, event as CFString, nil)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            observers[source] = Observation(process: process, observer: observer)
        }
    }

    private func publish(_ detected: [Source: Status]) {
        var latest: [Source: Status] = [:]
        let now = Date()
        for (source, current) in detected {
            let previous = statuses[source]
            if current == .ready && previous == .working {
                recentlyCompleted[source] = now
            } else if current != .ready {
                recentlyCompleted[source] = nil
            }
            let isRecent = recentlyCompleted[source].map { now.timeIntervalSince($0) < 10 } ?? false
            let next = current == .ready && isRecent ? .done : current
            if next == .attention, previous != next,
               UserDefaults.standard.object(forKey: "notchify.agentAlerts") as? Bool != false {
                let content = UNMutableNotificationContent()
                content.title = "\(source.rawValue) needs attention"
                UNUserNotificationCenter.current().add(UNNotificationRequest(
                    identifier: UUID().uuidString, content: content, trigger: nil
                ))
            }
            latest[source] = next
        }
        if latest != statuses { statuses = latest }
    }

    nonisolated private static func detect(process: pid_t) -> Status {
        let app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, 0.15)
        // Avoid app-level chat state guesses when the conversation window is unavailable.
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return .unknown }
        let end = ProcessInfo.processInfo.systemUptime + 0.35
        var queue = Array(windows.prefix(2))
        var labels = Set<String>()
        var index = 0
        while index < min(queue.count, 160), ProcessInfo.processInfo.systemUptime < end {
            let item = queue[index]
            index += 1
            if attribute(item, kAXRoleAttribute) as? String == kAXButtonRole {
                for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute] {
                    if let label = attribute(item, key) as? String { labels.insert(label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
            }
            if let children = attribute(item, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(max(0, 160 - queue.count)))
            }
        }
        return classify(labels: labels)
    }

    nonisolated static func classify(labels: Set<String>) -> Status {
        if !labels.isDisjoint(with: ["allow once", "deny permission", "approve plan", "allow this action"]) { return .attention }
        if !labels.isDisjoint(with: ["stop generating", "stop response", "stop streaming", "stop generating response", "stop-generation-button"]) { return .working }
        if !labels.isDisjoint(with: ["send message", "send prompt", "send-button"]) { return .ready }
        return .unknown
    }

    nonisolated private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success ? value : nil
    }
}
