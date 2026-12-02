import Foundation

struct FocusCycle: Codable {
    enum Phase: String, Codable {
        case focus = "Focus"
        case shortBreak = "Short break"
        case longBreak = "Long break"
    }

    struct Session: Codable {
        let phase: Phase
        let endedAt: Date
    }

    var focusMinutes = 25
    var shortMinutes = 5
    var longMinutes = 15
    private(set) var phase = Phase.focus
    private(set) var deadline: Date?
    private(set) var pausedSeconds: TimeInterval?
    private(set) var history: [Session] = []

    var duration: TimeInterval {
        let minutes: Int
        switch phase {
        case .focus: minutes = focusMinutes
        case .shortBreak: minutes = shortMinutes
        case .longBreak: minutes = longMinutes
        }
        return Double(max(1, min(180, minutes))) * 60
    }

    func remaining(at now: Date) -> TimeInterval {
        if let deadline { return max(0, deadline.timeIntervalSince(now)) }
        return pausedSeconds ?? duration
    }

    func remainingFraction(at now: Date) -> Double {
        min(1, max(0, remaining(at: now) / duration))
    }

    mutating func start(at now: Date) {
        guard deadline == nil else { return }
        deadline = now.addingTimeInterval(remaining(at: now))
        pausedSeconds = nil
    }

    mutating func pause(at now: Date) {
        guard deadline != nil, !reconcile(at: now) else { return }
        pausedSeconds = remaining(at: now)
        deadline = nil
    }

    mutating func reset() {
        deadline = nil
        pausedSeconds = nil
    }

    mutating func skip() {
        phase = phase == .focus ? .shortBreak : .focus
        reset()
    }

    mutating func reconcile(at now: Date) -> Bool {
        guard let deadline, now >= deadline else { return false }
        history.append(Session(phase: phase, endedAt: deadline))
        if phase == .focus {
            let count = history.filter { $0.phase == .focus }.count
            phase = count.isMultiple(of: 4) ? .longBreak : .shortBreak
        } else {
            phase = .focus
        }
        reset()
        return true
    }
}
