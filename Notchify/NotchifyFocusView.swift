import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class NotchifyFocus: ObservableObject {
    static let shared = NotchifyFocus()
    @Published var cycle: FocusCycle {
        didSet {
            if let data = try? JSONEncoder().encode(cycle) {
                UserDefaults.standard.set(data, forKey: "notchify.focus")
            }
        }
    }
    @Published private(set) var now = Date()
    @Published private(set) var completion: String?
    private var clock: Timer?

    private init() {
        cycle = UserDefaults.standard.data(forKey: "notchify.focus")
            .flatMap { try? JSONDecoder().decode(FocusCycle.self, from: $0) } ?? FocusCycle()
        tick()
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        now = Date()
        var next = cycle
        guard next.reconcile(at: now) else { return }
        completion = "\(cycle.phase.rawValue) complete"
        cycle = next
        guard UserDefaults.standard.object(forKey: "notchify.focusAlerts") as? Bool != false else { return }
        let content = UNMutableNotificationContent()
        content.title = completion ?? "Pomodoro complete"
        content.body = "\(cycle.phase.rawValue) is ready to start."
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil
        ))
    }

    var countdown: String {
        let seconds = Int(ceil(cycle.remaining(at: now)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    func toggle() {
        tick()
        completion = nil
        if cycle.deadline != nil {
            cycle.pause(at: now)
        } else {
            cycle.start(at: now)
            if UserDefaults.standard.object(forKey: "notchify.focusAlerts") as? Bool != false {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
            }
        }
    }

    func skip() { tick(); cycle.skip(); completion = nil }
    func reset() { tick(); cycle.reset(); completion = nil }
}

struct NotchifyFocusCountdown: View {
    @ObservedObject private var timer = NotchifyFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let openFocus: () -> Void

    private var running: Bool { timer.cycle.deadline != nil }
    private var remainingFraction: Double {
        timer.cycle.remainingFraction(at: timer.now)
    }
    private var tint: Color { timer.cycle.phase == .focus ? .orange : .mint }

    var body: some View {
        Group {
            if running {
                Button(action: openFocus) {
                    HStack(spacing: 5) {
                        ZStack {
                            Circle().strokeBorder(tint.opacity(0.23), lineWidth: 1.1)
                            Circle()
                                .inset(by: 0.55)
                                .trim(from: 0, to: remainingFraction)
                                .stroke(tint, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(reduceMotion ? nil : .linear(duration: 0.24), value: remainingFraction)
                            Image(systemName: "timer")
                                .font(.system(size: 7, weight: .semibold))
                        }
                        .frame(width: 14, height: 14)

                        Text(timer.countdown)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: timer.countdown)
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .frame(minHeight: 22)
                    .background(.black, in: Capsule())
                    .overlay { Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 1) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Focus timer")
                .accessibilityValue("\(timer.cycle.phase.rawValue), \(timer.countdown) remaining")
                .help("Open Focus")
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.85, anchor: .leading)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.29, dampingFraction: 0.79), value: running)
    }
}

enum BuddyMood: String {
    case calm = "Calm", greeting = "Greeting", listening = "Listening", thinking = "Thinking"
    case enjoyingMusic = "Enjoying music"
    case attention = "Needs attention", done = "Done", napping = "Napping", error = "Error"
}

struct BuddyEyeMotion {
    let openness: Double
    let verticalOffset: Double

    init(time: Double, pointerDepth: Double, mood: BuddyMood, reduceMotion: Bool) {
        let resting = mood == .napping || mood == .greeting || mood == .done
        if resting || reduceMotion {
            openness = resting ? 0 : 1
            verticalOffset = 0
            return
        }

        let cycle = time.truncatingRemainder(dividingBy: 13.8)
        let phase = cycle >= 10 ? cycle - 10 : cycle >= 4.4 ? cycle - 4.4 : cycle
        let progress = phase < 0.12 ? 1 - phase / 0.12 : min(1, max(0, (phase - 0.155) / 0.18))
        openness = progress * progress * (3 - 2 * progress)

        let depth = min(1, max(0, pointerDepth))
        let glance = (depth - 0.5) * 1.4
        let drift = 0.35 * sin(time * 1.3)
        verticalOffset = min(1.2, max(-1.2, glance + drift))
    }
}

struct BuddyMusicMotion {
    let verticalOffset: Double
    let tilt: Double
    let noteProgress: Double?

    init(time: Double, reduceMotion: Bool) {
        let phase = time * 2 * Double.pi / 1.6
        verticalOffset = reduceMotion ? 0 : cos(phase * 2) * 1.1
        tilt = reduceMotion ? 0 : sin(phase) * 6
        let cycle = time.truncatingRemainder(dividingBy: 1.6)
        noteProgress = !reduceMotion && cycle > 0.45 && cycle < 1.4
            ? (cycle - 0.45) / 0.95 : nil
    }
}

struct BuddyPose: VectorArithmetic {
    private var values: SIMD8<Double>

    var eyeHeight: Double { values[0] }
    var lidCurve: Double { values[1] }
    var mouthCurve: Double { values[2] }
    var mouthWidth: Double { values[3] }
    var mouthOpening: Double { values[4] }
    var blush: Double { values[5] }
    var sparkle: Double { values[6] }
    var warmth: Double { values[7] }

    init(_ mood: BuddyMood) {
        switch mood {
        case .calm:      values = .init(6.2, 0.5, 3.2, 6.4, 0, 0.47, 0, 0)
        case .greeting:  values = .init(0, -5, 5.8, 8.2, 0, 0.82, 0, 0)
        case .listening: values = .init(6.4, 0.5, 0, 3.4, 3.0, 0.48, 0, 0)
        case .enjoyingMusic: values = .init(4.6, -2.8, 6.8, 8.5, 0, 0.66, 0, 0)
        case .thinking:  values = .init(4.3, 0, 0.5, 4.6, 0, 0.17, 0, 0)
        case .attention: values = .init(7.8, 0.6, 0, 3.8, 3.9, 0.25, 0, 0)
        case .done:      values = .init(0, -5, 6.5, 8.6, 0, 0.85, 1, 0)
        case .napping:   values = .init(0, 4, 2, 3.4, 0, 0.25, 0, 0)
        case .error:     values = .init(4.8, 1.8, -3, 5.5, 0, 0.22, 0, 1)
        }
    }

    private init(values: SIMD8<Double>) { self.values = values }
    static let zero = Self(values: .zero)
    static func + (lhs: Self, rhs: Self) -> Self { Self(values: lhs.values + rhs.values) }
    static func - (lhs: Self, rhs: Self) -> Self { Self(values: lhs.values - rhs.values) }
    mutating func scale(by rhs: Double) { values *= rhs }
    var magnitudeSquared: Double { (values * values).sum() }
}

struct BuddyFace: View, Animatable {
    let mood: BuddyMood
    let time: Double
    let pointerDepth: Double
    let reduceMotion: Bool
    var pose: BuddyPose

    nonisolated var animatableData: BuddyPose {
        get { pose }
        set { pose = newValue }
    }

    var body: some View {
        // Blinks contract both eyes together. The interpolated pose controls their expression.
        let motion = BuddyEyeMotion(time: time, pointerDepth: pointerDepth, mood: .calm, reduceMotion: reduceMotion)
        let gaze = motion.verticalOffset * min(1, pose.eyeHeight / 5)
        let eyeHeight = pose.eyeHeight * motion.openness
        let color = Color(red: 0.88 + 0.12 * pose.warmth,
                          green: 0.99 - 0.19 * pose.warmth,
                          blue: 0.94 - 0.23 * pose.warmth)

        let enjoysMusic = mood == .enjoyingMusic
        let musicMotion = BuddyMusicMotion(time: time, reduceMotion: reduceMotion || !enjoysMusic)

        Canvas { canvas, size in
            let x = size.width / 2
            let y = size.height / 2
            let eyeY = y - 3.4 + gaze
            let stroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)

            if enjoysMusic {
                let mint = Color(red: 0.46, green: 0.91, blue: 0.76)
                var headband = Path()
                let padCenter = 12.4
                headband.move(to: CGPoint(x: x - padCenter, y: y + 0.5))
                headband.addCurve(to: CGPoint(x: x, y: y - 10.5),
                                  control1: CGPoint(x: x - padCenter, y: y - 7.2),
                                  control2: CGPoint(x: x - 7.5, y: y - 10.5))
                headband.addCurve(to: CGPoint(x: x + padCenter, y: y + 0.5),
                                  control1: CGPoint(x: x + 7.5, y: y - 10.5),
                                  control2: CGPoint(x: x + padCenter, y: y - 7.2))
                canvas.stroke(headband, with: .color(mint), style: stroke)
                for side in [-1.0, 1.0] {
                    let pad = CGRect(x: x + side * padCenter - 1.6, y: y - 1.6, width: 3.2, height: 6.8)
                    canvas.fill(Path(roundedRect: pad, cornerRadius: 1.6), with: .color(mint))
                }
            }

            for side in [-1.0, 1.0] {
                let eyeX = x + side * 5.4
                let eyeWidth = enjoysMusic ? 3.6 : 4.5
                let lidBlend = min(1, max(0, eyeHeight / 2.4))
                let height = max(1.3, eyeHeight)
                let eye = CGRect(x: eyeX - eyeWidth / 2, y: eyeY - height / 2,
                                 width: eyeWidth, height: height)
                canvas.fill(Path(roundedRect: eye, cornerRadius: eyeWidth / 2), with: .color(color.opacity(lidBlend)))

                var lid = Path()
                lid.move(to: CGPoint(x: eyeX - eyeWidth / 2, y: eyeY))
                lid.addQuadCurve(to: CGPoint(x: eyeX + eyeWidth / 2, y: eyeY),
                                 control: CGPoint(x: eyeX, y: eyeY + pose.lidCurve))
                canvas.stroke(lid, with: .color(color.opacity(1 - lidBlend)), style: stroke)

                let cheekX = x + side * 8.4
                let cheek = CGRect(x: cheekX - 3.1, y: y - 1.2, width: 6.2, height: 5)
                canvas.fill(Path(ellipseIn: cheek), with: .radialGradient(
                    Gradient(colors: [Color(red: 1, green: 0.47, blue: 0.58).opacity(pose.blush), .clear]),
                    center: CGPoint(x: cheekX, y: y + 1.1), startRadius: 0, endRadius: 3.1
                ))

                if pose.sparkle > 0 {
                    let center = CGPoint(x: x + side * 11.7, y: y - 6.7 + side * 0.8)
                    var sparkle = Path()
                    sparkle.move(to: CGPoint(x: center.x - 1.4, y: center.y))
                    sparkle.addLine(to: CGPoint(x: center.x + 1.4, y: center.y))
                    sparkle.move(to: CGPoint(x: center.x, y: center.y - 1.4))
                    sparkle.addLine(to: CGPoint(x: center.x, y: center.y + 1.4))
                    canvas.stroke(sparkle, with: .color(.yellow.opacity(pose.sparkle)),
                                  style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
                }
            }

            let mouthY = y + 3.5
            let halfWidth = pose.mouthWidth / 2
            let openingBlend = min(1, max(0, pose.mouthOpening / 2.6))
            var mouth = Path()
            mouth.move(to: CGPoint(x: x - halfWidth, y: mouthY))
            mouth.addQuadCurve(to: CGPoint(x: x + halfWidth, y: mouthY),
                               control: CGPoint(x: x, y: mouthY + pose.mouthCurve))
            canvas.stroke(mouth, with: .color(color.opacity(1 - openingBlend)), style: stroke)

            if openingBlend > 0 {
                let pulse = mood == .listening && !reduceMotion ? sin(time * 4.6) * 0.45 : 0
                let height = max(0.8, pose.mouthOpening + pulse)
                let ring = CGRect(x: x - halfWidth, y: mouthY - height / 2,
                                  width: pose.mouthWidth, height: height)
                canvas.stroke(Path(ellipseIn: ring), with: .color(color.opacity(openingBlend)), style: stroke)
            }

            if let progress = musicMotion.noteProgress {
                let note = Text("♪")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(Color.mint.opacity(sin(.pi * progress)))
                canvas.draw(note, at: CGPoint(x: x + 6.5 + 8.7 * progress,
                                               y: mouthY + 5.8 - 4.4 * progress))
            }
        }
        .frame(width: enjoysMusic ? 36 : 31, height: 24)
        .rotationEffect(.degrees(musicMotion.tilt))
        .offset(y: musicMotion.verticalOffset)
        .accessibilityLabel("Buddy: \(mood.rawValue)")
    }
}

struct NotchifyBuddy: View {
    var activity: BuddyMood?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 1.0 / 45)) { context in
            let pointer = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(pointer) }?.frame ?? .zero
            let depth = screen.maxY - pointer.y
            let near = abs(pointer.x - screen.midX) < 150 && depth < 100
            let idle = CGEventSource.secondsSinceLastEventType(
                .combinedSessionState, eventType: CGEventType(rawValue: UInt32.max) ?? .null
            )
            let mood = activity ?? (idle >= 120 ? .napping : near ? .greeting : .calm)
            BuddyFace(
                mood: mood,
                time: context.date.timeIntervalSinceReferenceDate,
                pointerDepth: depth / 500,
                reduceMotion: reduceMotion,
                pose: BuddyPose(mood)
            )
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: mood)
        }
    }
}

enum BuddyReminder: String, CaseIterable {
    case water = "How about a sip of water?"
    case eyes = "Give your eyes a moment to rest."
    case stretch = "Time for a quick stretch?"

    var icon: String {
        switch self {
        case .water: "drop"
        case .eyes: "eye"
        case .stretch: "figure.cooldown"
        }
    }
}

struct BuddyReminderMessage: View {
    let reminder: BuddyReminder
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Label(reminder.rawValue, systemImage: reminder.icon)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 20, height: 23)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Buddy reminder")
            .help("Dismiss reminder")
        }
        .foregroundStyle(.white)
    }
}

struct NotchifyFocusStrip<Center: View>: View {
    @ObservedObject private var timer = NotchifyFocus.shared
    @ObservedObject private var notes = NotchifyNotes.shared

    var showBuddy: Bool
    var enjoysMusic = false
    var height: CGFloat = 24
    var slotWidth: CGFloat = 32
    var balancesBuddy = true
    @ViewBuilder var center: () -> Center

    private var mood: BuddyMood? {
        if notes.recording { return .listening }
        if notes.error != nil { return .error }
        let focusRecentlyCompleted = timer.completion != nil
            && timer.cycle.history.last.map { timer.now.timeIntervalSince($0.endedAt) < 12 } == true
        return focusRecentlyCompleted ? .done : enjoysMusic ? .enjoyingMusic : nil
    }

    var body: some View {
        HStack(spacing: 0) {
            if showBuddy {
                NotchifyBuddy(activity: mood)
                    .scaleEffect(min(1, max(0, height / 24)))
                    .frame(width: slotWidth, height: height, alignment: balancesBuddy ? .center : .leading)
            }
            center()
            if showBuddy && balancesBuddy {
                Color.clear.frame(width: slotWidth)
            }
        }
        .foregroundStyle(.white)
    }
}
