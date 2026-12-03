//
//  ContentView.swift
//  NotchifyApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect

private struct NotchShellBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

@MainActor
struct ContentView: View {
    @EnvironmentObject var vm: NotchifyViewModel
    @ObservedObject var webcamManager = WebcamManager.shared

    @ObservedObject var coordinator = NotchifyViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var brightnessManager = BrightnessManager.shared
    @ObservedObject var volumeManager = VolumeManager.shared
    @State private var hoverTask: Task<Void, Never>?
    @State private var hoverHapticTask: Task<Void, Never>?
    @State private var isHovering: Bool = false
    @State private var anyDropDebounceTask: Task<Void, Never>?

    @State private var gestureProgress: CGFloat = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var haptics: Bool = false

    @Namespace var albumArtNamespace

    @Default(.useMusicVisualizer) var useMusicVisualizer

    @Default(.showNotHumanFace) var showNotHumanFace
    @Default(.showBuddyDuringPlayback) private var showBuddyDuringPlayback
    private let compactMusicBuddyWidth: CGFloat = 38
    @AppStorage("notchify.showMusic") private var showMusic = true
    @AppStorage("notchify.showFocus") private var showFocus = true
    @AppStorage("notchify.showFocusCountdown") private var showFocusCountdown = true
    @AppStorage("notchify.buddyReminders") private var buddyRemindersEnabled = true
    @State private var buddyReminder: BuddyReminder?
    @AppStorage("notchify.buddyMinimumMinutes") private var buddyMinimumMinutes = 25
    @AppStorage("notchify.buddyMaximumMinutes") private var buddyMaximumMinutes = 35
    @AppStorage("notchify.buddyDisplaySeconds") private var buddyDisplaySeconds = 24

    private var buddyReminderSchedule: [Int] {
        guard runsBuddyReminders else { return [] }
        let minimum = min(180, max(1, buddyMinimumMinutes))
        return [minimum, max(minimum, min(180, buddyMaximumMinutes)), min(60, max(5, buddyDisplaySeconds))]
    }

    // Shared interactive spring for movement/resizing to avoid conflicting animations
    private var animationSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.87)
    }

    private let extendedHoverPadding: CGFloat = 30
    private let zeroHeightHoverPadding: CGFloat = 10

    private var topCornerRadius: CGFloat {
       ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.top
                : cornerRadiusInsets.closed.top
    }

    private var currentNotchShape: NotchShape {
        NotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.bottom
                : cornerRadiusInsets.closed.bottom
        )
    }

    private var showsCompactMusic: Bool {
        showMusic && vm.notchState == .closed && !vm.hideOnClosed
            && (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled
    }

    private var showsMusicBuddy: Bool { showNotHumanFace && showBuddyDuringPlayback }
    private var showsInlineSystemHUD: Bool {
        vm.notchState == .closed && coordinator.sneakPeek.show && Defaults[.inlineHUD]
            && coordinator.sneakPeek.type != .music && coordinator.sneakPeek.type != .battery
    }
    private var musicBuddyLeadingWidth: CGFloat {
        showsCompactMusic && showsMusicBuddy && !showsInlineSystemHUD ? compactMusicBuddyWidth : 0
    }
    private var buddyEnjoysMusic: Bool { showMusic && musicManager.isPlaying }

    private var showsIdleBuddy: Bool {
        showNotHumanFace && vm.notchState == .closed && !vm.hideOnClosed
            && vm.effectiveClosedNotchHeight > 0 && !showsCompactMusic
            && !coordinator.firstLaunch && !coordinator.sneakPeek.show
            && !coordinator.expandingView.show
    }

    private var runsBuddyReminders: Bool {
        buddyRemindersEnabled && showNotHumanFace && !musicManager.isPlaying
    }

    private var canShowBuddyReminder: Bool {
        runsBuddyReminders && (showsIdleBuddy || vm.notchState == .open) && musicManager.isPlayerIdle
            && !NotchifyNotes.shared.recording
    }

    private var canDeliverBuddyReminder: Bool {
        let pointerIsOnDisplay = !Defaults[.showOnAllDisplays]
            || getScreenFrame(vm.screenUUID)?.contains(NSEvent.mouseLocation) == true
        let idle = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState, eventType: CGEventType(rawValue: UInt32.max) ?? .null
        )
        return canShowBuddyReminder && pointerIsOnDisplay && idle < 120
    }

    private func runBuddyReminders() async {
        buddyReminder = nil
        let schedule = buddyReminderSchedule
        guard schedule.count == 3 else { return }
        var last: BuddyReminder?
        do {
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(Int.random(in: schedule[0]...schedule[1]) * 60))
                while !canDeliverBuddyReminder {
                    try await Task.sleep(for: .seconds(30))
                }
                try Task.checkCancellation()
                let reminder = BuddyReminder.allCases.filter { $0 != last }.randomElement()
                buddyReminder = reminder
                last = reminder
                try await Task.sleep(for: .seconds(schedule[2]))
                buddyReminder = nil
            }
        } catch {
            // Changing the preference cancels this task and clears the bubble.
        }
    }

    private var buddyReminderBubble: some View {
        Group {
            if let buddyReminder, runsBuddyReminders && showsIdleBuddy && musicManager.isPlayerIdle {
                BuddyReminderMessage(reminder: buddyReminder) { self.buddyReminder = nil }
                    .padding(.leading, 9)
                    .padding(.trailing, 4)
                    .fixedSize()
                    .background(alignment: .trailing) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.black)
                            .frame(width: 7, height: 7)
                            .rotationEffect(.degrees(45))
                            .offset(x: 2)
                    }
                    .background(.black, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.14)) }
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: buddyReminder)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: showsIdleBuddy)
    }

    private var showsSongPreview: Bool {
        showMusic && vm.notchState == .closed && !vm.hideOnClosed
            && coordinator.sneakPeek.show && coordinator.sneakPeek.type == .music
            && Defaults[.sneakPeekStyles] == .standard
    }

    private var computedChinWidth: CGFloat {
        var chinWidth: CGFloat = vm.closedNotchSize.width

        if coordinator.expandingView.type == .battery && coordinator.expandingView.show
            && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
        {
            chinWidth = 640
        } else if showsCompactMusic {
            chinWidth += 2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20
            chinWidth += musicBuddyLeadingWidth
        } else if vm.notchState == .closed && !vm.hideOnClosed {
            chinWidth += showNotHumanFace ? 64 : 0
        }

        return chinWidth
    }

    var body: some View {
        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            let scaleFactor = 1.0 + gestureProgress * 0.01
            return max(0.6, scaleFactor)
        }()
        
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                let mainLayout = NotchLayout()
                    .frame(alignment: .top)
                    .padding(
                        .horizontal,
                        vm.notchState == .open
                        ? Defaults[.cornerRadiusScaling]
                        ? (cornerRadiusInsets.opened.top) : (cornerRadiusInsets.opened.bottom)
                        : cornerRadiusInsets.closed.bottom
                    )
                    .padding([.horizontal, .bottom], vm.notchState == .open ? 12 : 0)
                    .frame(height: vm.notchState == .open ? vm.notchSize.height : nil, alignment: .top)
                    .background(.black)
                    .clipShape(currentNotchShape)
                    .shadow(
                        color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                            ? .black.opacity(0.7) : .clear, radius: Defaults[.cornerRadiusScaling] ? 6 : 4
                    )
                    .padding(
                        .bottom,
                        vm.effectiveClosedNotchHeight == 0 ? 10 : 0
                    )
                
                mainLayout
                    .anchorPreference(key: NotchShellBounds.self, value: .bounds) { $0 }
                    .contentShape(Rectangle())
                    // The wrapper grows on the left. Keep the artwork and trailing visualizer anchored.
                    .offset(x: -musicBuddyLeadingWidth / 2)
                    .animation(animationSpring, value: vm.notchState)
                    .animation(animationSpring, value: vm.notchSize.height)
                    .animation(animationSpring, value: showsCompactMusic)
                    .animation(animationSpring, value: showsMusicBuddy)
                    .animation(animationSpring, value: showNotHumanFace)
                    .animation(reduceMotion ? nil : .smooth, value: gestureProgress)
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onTapGesture {
                        if vm.notchState == .closed { doOpen() }
                    }
                    .conditionalModifier(Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .down) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    .conditionalModifier(Defaults[.closeGestureEnabled] && Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .up) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .onAppear {
                        _ = NotchifyNotes.shared
                        _ = NotchifyFocus.shared
                        Task {
                            try? await Task.sleep(for: .seconds(1))
                            await MainActor.run {
                                if coordinator.firstLaunch {
                                    withAnimation(vm.animation) {
                                        doOpen()
                                    }
                                }
                            }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        if vm.notchState == .open && !isHovering && !vm.isBatteryPopoverActive {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if self.vm.notchState == .open && !self.isHovering && !self.vm.isBatteryPopoverActive && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: vm.notchState) { _, newState in
                        if newState == .closed && isHovering {
                            withAnimation {
                                isHovering = false
                            }
                        }
                    }
                    .onChange(of: vm.isBatteryPopoverActive) {
                        if !vm.isBatteryPopoverActive && !isHovering && vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if !self.vm.isBatteryPopoverActive && !self.isHovering && self.vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .sensoryFeedback(.alignment, trigger: haptics)
                    .contextMenu {
                        Button("Settings") {
                            SettingsWindowController.shared.showWindow()
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        //                    Button("Edit") { // Doesnt work....
                        //                        let dn = DynamicNotch(content: EditPanelView())
                        //                        dn.toggle()
                        //                    }
                        //                    .keyboardShortcut("E", modifiers: .command)
                    }
                if vm.chinHeight > 0 {
                    Rectangle()
                        .fill(Color.black.opacity(0.01))
                        .frame(width: computedChinWidth, height: vm.chinHeight)
                        .offset(x: -musicBuddyLeadingWidth / 2)
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: windowSize.width, maxHeight: windowSize.height, alignment: .top)
        .overlayPreferenceValue(NotchShellBounds.self) { bounds in
            if vm.notchState == .closed && !vm.hideOnClosed
                && vm.effectiveClosedNotchHeight > 0 && !coordinator.firstLaunch, let bounds {
                GeometryReader { proxy in
                    let shell = proxy[bounds]
                    HStack(spacing: 8) {
                        buddyReminderBubble
                        if showFocus && showFocusCountdown {
                            NotchifyFocusCountdown {
                                hoverTask?.cancel()
                                vm.trackPanelHover(true)
                                vm.panelTab = .home
                                doOpen()
                            }
                        }
                    }
                    .frame(width: max(0, shell.minX - 8), height: vm.effectiveClosedNotchHeight, alignment: .trailing)
                    .padding(.top, shell.minY)
                }
            }
        }
        .onDisappear { hoverHapticTask?.cancel() }
        .task(id: buddyReminderSchedule) { await runBuddyReminders() }
        .compositingGroup()
        .scaleEffect(
            x: reduceMotion ? 1 : gestureScale,
            y: reduceMotion ? 1 : gestureScale,
            anchor: .top
        )
        .animation(reduceMotion ? nil : .smooth, value: gestureProgress)
        .background(dragDetector)
        .environmentObject(vm)
        .onChange(of: vm.anyDropZoneTargeting) { _, isTargeted in
            anyDropDebounceTask?.cancel()

            if isTargeted {
                vm.openShelfForDrag()
                return
            }

            anyDropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }

                if vm.dropEvent {
                    vm.dropEvent = false
                    return
                }

                vm.dropEvent = false
                if !SharingStateManager.shared.preventNotchClose {
                    vm.close()
                }
            }
        }
    }

    @ViewBuilder
    func NotchLayout() -> some View {
        VStack(alignment: .leading, spacing: vm.notchState == .open && vm.panelTab == .shelf ? 0 : nil) {
            VStack(alignment: .leading) {
                if coordinator.firstLaunch {
                    Spacer()
                    HelloAnimation().frame(
                        width: getClosedNotchSize().width,
                        height: 80
                    ).onAppear(perform: {
                        vm.closeHello()
                    })
                    .padding(.top, 40)
                    Spacer()
                } else {
                    if coordinator.expandingView.type == .battery && coordinator.expandingView.show
                        && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
                    {
                        HStack(spacing: 0) {
                            HStack {
                                Text(batteryModel.statusText)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                            }

                            Rectangle()
                                .fill(.black)
                                .frame(width: vm.closedNotchSize.width + 10)

                            HStack {
                                NotchifyBatteryView(
                                    batteryWidth: 30,
                                    isCharging: batteryModel.isCharging,
                                    isInLowPowerMode: batteryModel.isInLowPowerMode,
                                    isPluggedIn: batteryModel.isPluggedIn,
                                    levelBattery: batteryModel.levelBattery,
                                    isForNotification: true
                                )
                            }
                            .frame(width: 76, alignment: .trailing)
                        }
                        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
                      } else if showsInlineSystemHUD {
                          InlineHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon, hoverAnimation: $isHovering, gestureProgress: $gestureProgress)
                              .allowsHitTesting(!coordinator.sneakPeek.isPreview)
                              .transition(.opacity)
                      } else if showsCompactMusic {
                          NotchifyFocusStrip(showBuddy: showsMusicBuddy, enjoysMusic: buddyEnjoysMusic,
                                               height: vm.effectiveClosedNotchHeight,
                                               slotWidth: compactMusicBuddyWidth, balancesBuddy: false) {
                              MusicLiveActivity()
                          }
                          .frame(height: vm.effectiveClosedNotchHeight)
                          .transition(reduceMotion ? .identity : .opacity)
                      } else if vm.notchState == .closed && !vm.hideOnClosed && vm.effectiveClosedNotchHeight > 0 {
                          NotchifyFocusStrip(showBuddy: showNotHumanFace, enjoysMusic: showsMusicBuddy && buddyEnjoysMusic,
                                               height: vm.effectiveClosedNotchHeight) {
                              Color.clear.frame(width: vm.closedNotchSize.width)
                          }
                          .frame(height: vm.effectiveClosedNotchHeight)
                          .transition(reduceMotion ? .identity : .opacity)
                       } else if vm.notchState == .open {
                           Color.clear.frame(height: max(24, vm.effectiveClosedNotchHeight))
                       } else {
                           Rectangle().fill(.clear).frame(width: vm.closedNotchSize.width - 20, height: vm.effectiveClosedNotchHeight)
                       }

                      if coordinator.sneakPeek.show {
                          if (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && !Defaults[.inlineHUD] && vm.notchState == .closed {
                              SystemEventIndicatorModifier(
                                  eventType: $coordinator.sneakPeek.type,
                                  value: $coordinator.sneakPeek.value,
                                  icon: $coordinator.sneakPeek.icon,
                                  sendEventBack: { newVal in
                                      guard !coordinator.sneakPeek.isPreview else { return }
                                      switch coordinator.sneakPeek.type {
                                      case .volume:
                                          VolumeManager.shared.setAbsolute(Float32(newVal))
                                      case .brightness:
                                          BrightnessManager.shared.setAbsolute(value: Float32(newVal))
                                      default:
                                          break
                                      }
                                  }
                              )
                              .allowsHitTesting(!coordinator.sneakPeek.isPreview)
                              .padding(.bottom, 10)
                              .padding(.leading, 4)
                              .padding(.trailing, 8)
                          }
                          else if coordinator.sneakPeek.type == .music && showsSongPreview {
                              Label {
                                  Text([musicManager.songTitle, musicManager.artistName]
                                      .filter { !$0.isEmpty }.joined(separator: " · "))
                                      .lineLimit(1)
                                      .contentTransition(.opacity)
                              } icon: {
                                  Image(systemName: "music.note")
                              }
                              .font(.caption.weight(.medium))
                              .foregroundStyle(.white.opacity(0.82))
                              .frame(width: vm.closedNotchSize.width)
                              .padding(.bottom, 8)
                              .transition(reduceMotion ? .identity : .opacity)
                              .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: musicManager.songTitle)
                          }
                      }
                  }
              }
              .conditionalModifier(coordinator.sneakPeek.show && coordinator.sneakPeek.type != .music && vm.notchState == .closed) { view in
                  view.fixedSize()
              }
              .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: showsSongPreview)
              .zIndex(2)
            if vm.notchState == .open {
                NotchifyPanel(
                    albumArtNamespace: albumArtNamespace,
                    showsBuddy: showNotHumanFace,
                    buddyEnjoysMusic: buddyEnjoysMusic,
                    buddyReminder: runsBuddyReminders ? buddyReminder : nil,
                    dismissBuddyReminder: { buddyReminder = nil }
                )
                .transition(reduceMotion ? .identity : .asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.23).delay(0.05)),
                    removal: .opacity.animation(.easeOut(duration: 0.12))
                ))
                .zIndex(1)
                .allowsHitTesting(vm.notchState == .open)
                .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
            }
        }
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
    }

    @ViewBuilder
    func MusicLiveActivity() -> some View {
        HStack {
            Group {
                if musicManager.usingAppIconForArtwork || musicManager.albumArt === defaultImage {
                    Image(systemName: "music.note")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityLabel("Now playing artwork")
                } else {
                    Image(nsImage: musicManager.albumArt)
                        .resizable()
                        .scaledToFill()
                }
            }
                .clipped()
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.closed)
                )
                .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                .frame(
                    width: max(0, vm.effectiveClosedNotchHeight - 12),
                    height: max(0, vm.effectiveClosedNotchHeight - 12)
                )

            Rectangle()
                .fill(.black)
                .overlay(
                    HStack(alignment: .top) {
                        if coordinator.expandingView.show
                            && coordinator.expandingView.type == .music
                        {
                            MarqueeText(
                                .constant(musicManager.songTitle),
                                textColor: Defaults[.coloredSpectrogram]
                                    ? Color(nsColor: musicManager.avgColor) : Color.gray,
                                minDuration: 0.4,
                                frameWidth: 100
                            )
                            .opacity(
                                (coordinator.expandingView.show
                                    && Defaults[.sneakPeekStyles] == .inline)
                                    ? 1 : 0
                            )
                            Spacer(minLength: vm.closedNotchSize.width)
                            // Song Artist
                            Text(musicManager.artistName)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(
                                    Defaults[.coloredSpectrogram]
                                        ? Color(nsColor: musicManager.avgColor)
                                        : Color.gray
                                )
                                .opacity(
                                    (coordinator.expandingView.show
                                        && coordinator.expandingView.type == .music
                                        && Defaults[.sneakPeekStyles] == .inline)
                                        ? 1 : 0
                                )
                        }
                    }
                )
                .frame(
                    width: (coordinator.expandingView.show
                        && coordinator.expandingView.type == .music
                        && Defaults[.sneakPeekStyles] == .inline)
                        ? 380
                        : vm.closedNotchSize.width
                            + -cornerRadiusInsets.closed.top
                )

            HStack {
                if useMusicVisualizer {
                    Rectangle()
                        .fill(
                            Defaults[.coloredSpectrogram]
                                ? Color(nsColor: musicManager.avgColor).gradient
                                : Color.gray.gradient
                        )
                        .frame(width: 50, alignment: .center)
                        .matchedGeometryEffect(id: "spectrum", in: albumArtNamespace)
                        .mask {
                            AudioSpectrumView(isPlaying: $musicManager.isPlaying)
                                .frame(width: 16, height: 12)
                        }
                } else {
                    LottieAnimationContainer()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(
                width: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                        + gestureProgress / 2
                ),
                height: max(
                    0,
                    vm.effectiveClosedNotchHeight - 12
                ),
                alignment: .center
            )
        }
        .frame(
            height: vm.effectiveClosedNotchHeight,
            alignment: .center
        )
    }

    @ViewBuilder
    var dragDetector: some View {
        if Defaults[.notchifyShelf] && vm.notchState == .closed {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
            vm.dropEvent = true
            ShelfStateViewModel.shared.load(providers)
            return true
        }
        } else {
            EmptyView()
        }
    }

    private func doOpen() {
        withAnimation(animationSpring) {
            vm.open()
        }
    }

    private func playHoverHaptics() {
        guard hoverHapticTask == nil else { return }
        let feedback = NSHapticFeedbackManager.defaultPerformer
        feedback.perform(.levelChange, performanceTime: .now)
        hoverHapticTask = Task {
            for delay in [75, 90] {
                do { try await Task.sleep(for: .milliseconds(delay)) }
                catch { return }
                guard !Task.isCancelled, Defaults[.enableHaptics] else { return }
                feedback.perform(.levelChange, performanceTime: .now)
            }
        }
    }

    // MARK: - Hover Management

    private func handleHover(_ hovering: Bool) {
        hoverTask?.cancel()
        if hovering || vm.notchState == .closed { vm.trackPanelHover(hovering) }
        
        if hovering {
            withAnimation(animationSpring) {
                isHovering = true
            }
            
            if vm.notchState == .closed && Defaults[.enableHaptics] {
                playHoverHaptics()
            }
            
            guard vm.notchState == .closed,
                  (!coordinator.sneakPeek.show || coordinator.sneakPeek.type == .music),
                  Defaults[.openNotchOnHover] else { return }
            
            hoverTask = Task {
                try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    guard self.vm.notchState == .closed,
                          self.isHovering,
                          (!self.coordinator.sneakPeek.show || self.coordinator.sneakPeek.type == .music) else { return }
                    
                    self.doOpen()
                }
            }
        } else {
            hoverHapticTask?.cancel()
            hoverHapticTask = nil
            hoverTask = Task {
                do {
                    while vm.notchState == .open && vm.isMouseHovering() {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    try Task.checkCancellation()
                    vm.trackPanelHover(false)
                    try await Task.sleep(for: .milliseconds(160))
                    try Task.checkCancellation()
                    if vm.notchState == .open && vm.isMouseHovering() {
                        handleHover(false)
                        return
                    }
                    withAnimation(animationSpring) {
                        isHovering = false
                        if vm.notchState == .open && !vm.isBatteryPopoverActive
                            && !SharingStateManager.shared.preventNotchClose {
                            vm.close()
                        }
                    }
                } catch {
                    // Reentering the notch cancels a pending collapse.
                }
            }
        }
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .closed else { return }

        if phase == .ended {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * 20
        }

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .open && !vm.isHoveringCalendar else { return }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * -20
        }

        if phase == .ended {
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
        }

        if translation > Defaults[.gestureSensitivity] {
            withAnimation(animationSpring) {
                isHovering = false
            }
            if !SharingStateManager.shared.preventNotchClose { 
                gestureProgress = .zero
                vm.close()
            }

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }
}

struct FullScreenDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: () -> Void

    func dropEntered(info _: DropInfo) {
        isTargeted = true
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info _: DropInfo) -> Bool {
        isTargeted = false
        onDrop()
        return true
    }

}

struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        return false
    }
}

#Preview {
    let vm = NotchifyViewModel()
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: vm.notchSize.width, height: vm.notchSize.height)
}
