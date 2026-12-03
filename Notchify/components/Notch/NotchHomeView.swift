//
//  NotchHomeView.swift
//  Notchify
//
//  Created by Hugo Persson on 2024-08-18.
//  Modified by Harsh Vardhan Goswami & Richard Kunkli & Mustafa Ramadan
//

import Combine
import Defaults
import SwiftUI

// MARK: - Music Player Components

struct MusicPlayerView: View {
    @EnvironmentObject var vm: NotchifyViewModel
    let albumArtNamespace: Namespace.ID

    var body: some View {
        HStack {
            AlbumArtView(vm: vm, albumArtNamespace: albumArtNamespace).padding(.all, 5)
            MusicControlsView().drawingGroup().compositingGroup()
        }
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var vm: NotchifyViewModel
    let albumArtNamespace: Namespace.ID

    var body: some View {
        let cornerRadius = Defaults[.cornerRadiusScaling]
            ? MusicPlayerImageSizes.cornerRadiusInset.opened
            : MusicPlayerImageSizes.cornerRadiusInset.closed

        Button(action: musicManager.openMusicApp) {
            ZStack(alignment: .bottomTrailing) {
                artwork(cornerRadius: cornerRadius)
                    .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                    .overlay(glowOverlay(cornerRadius: cornerRadius))
                    .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                appIconOverlay
            }
        }
        .buttonStyle(.plain)
        // simple scale animation instead of custom PhaseAnimator
        .scaleEffect(musicManager.isPlaying ? 1.03 : 1.0)
        .animation(.spring(response: 0.4, dampingFraction: 0.75, blendDuration: 0), value: musicManager.isPlaying)
    }

    private func artwork(cornerRadius: CGFloat) -> some View {
        GeometryReader { geo in
            Image(nsImage: musicManager.albumArt)
                .resizable()
                .scaledToFill()
                .frame(width: geo.size.width, height: geo.size.width)
                .clipped()
                .cornerRadius(cornerRadius, antialiased: true)
                // keep a simple opacity transition when artwork updates
                .id(musicManager.albumArt) // ensure SwiftUI considers this a content change
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.28), value: musicManager.albumArt)
        }
        .aspectRatio(1, contentMode: .fit)
        .drawingGroup(opaque: false)
    }

    private func glowOverlay(cornerRadius: CGFloat) -> some View {
        Group {
            if Defaults[.lightingEffect] {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: musicManager.avgColor).opacity(musicManager.isPlaying ? 0.25 : 0.0))
                    .blur(radius: 24)
                    .scaleEffect(1.06)
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.25), value: musicManager.isPlaying)
            } else {
                EmptyView()
            }
        }
            }

    private var albumArtBackground: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .clipped()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: Defaults[.cornerRadiusScaling]
                        ? MusicPlayerImageSizes.cornerRadiusInset.opened
                        : MusicPlayerImageSizes.cornerRadiusInset.closed)
            )
            .aspectRatio(1, contentMode: .fit)
            .scaleEffect(x: 1.3, y: 1.4)
            .rotationEffect(.degrees(92))
            .blur(radius: 40)
            .opacity(musicManager.isPlaying ? 0.5 : 0)
    }

    private var albumArtButton: some View {
        ZStack {
            Button {
                musicManager.openMusicApp()
            } label: {
                ZStack(alignment:.bottomTrailing) {
                    albumArtImage
                    appIconOverlay
                }
            }
            .buttonStyle(PlainButtonStyle())
            .scaleEffect(musicManager.isPlaying ? 1 : 0.85)
            
            albumArtDarkOverlay
        }
    }

    private var albumArtDarkOverlay: some View {
        Rectangle()
            .aspectRatio(1, contentMode: .fit)
            .foregroundColor(Color.black)
            .opacity(musicManager.isPlaying ? 0 : 0.8)
            .blur(radius: 50)
    }
                

    private var albumArtImage: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .aspectRatio(1, contentMode: .fit)
            .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
        .clipped()
        .clipShape(
            RoundedRectangle(
                cornerRadius: Defaults[.cornerRadiusScaling]
                    ? MusicPlayerImageSizes.cornerRadiusInset.opened
                    : MusicPlayerImageSizes.cornerRadiusInset.closed)
        )
    }

    @ViewBuilder
    private var appIconOverlay: some View {
        if vm.notchState == .open && !musicManager.usingAppIconForArtwork {
            AppIcon(for: musicManager.bundleIdentifier ?? "com.apple.Music")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 30)
                .offset(x: 10, y: 10)
                .transition(.scale.combined(with: .opacity))
                .zIndex(2)
        }
    }
}

struct MusicControlsView: View {
    @ObservedObject var musicManager = MusicManager.shared
        @EnvironmentObject var vm: NotchifyViewModel
        @ObservedObject var webcamManager = WebcamManager.shared
    @State private var sliderValue: Double = 0
    @State private var dragging: Bool = false
    @State private var lastDragged: Date = .distantPast
    @Default(.enableLyrics) private var lyricsEnabled
    @State private var showPlainLyrics = false
    @Default(.useMusicVisualizer) private var showVisualizer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Default(.musicControlSlots) private var slotConfig
    @Default(.musicControlSlotLimit) private var slotLimit

    var body: some View {
        VStack(alignment: .leading) {
            songInfoAndSlider
            slotToolbar
                .offset(y: 6)
            if lyricsEnabled {
                lyricsRow
                    .font(.caption)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 17)
                    .padding(.leading, 5)
                    .onChange(of: musicManager.songTitle) { showPlainLyrics = false }
            }
        }
        .buttonStyle(PlainButtonStyle())
    }

    @ViewBuilder
    private var lyricsRow: some View {
        if !musicManager.syncedLyrics.isEmpty {
            NotchifyLiveLyrics()
        } else if musicManager.isFetchingLyrics {
            Text("Looking up lyrics…").foregroundStyle(.secondary)
        } else if !musicManager.currentLyrics.isEmpty {
            Button("Read unsynced lyrics") { showPlainLyrics = true }
                .foregroundStyle(.mint)
                .popover(isPresented: $showPlainLyrics, arrowEdge: .bottom) {
                    ScrollView {
                        Text(musicManager.currentLyrics)
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                    .frame(width: 320, height: 230)
                    .onAppear { SharingStateManager.shared.beginInteraction() }
                    .onDisappear { SharingStateManager.shared.endInteraction() }
                }
        } else if musicManager.lyricsLookupFailed {
            Button("Couldn’t load lyrics · Retry") { musicManager.retryLyricsLookup() }
                .foregroundStyle(.secondary)
        } else if !musicManager.songTitle.isEmpty {
            if musicManager.bundleIdentifier == "com.spotify.client" {
                Button("No LRCLIB match · Open Spotify", action: musicManager.openMusicApp)
                    .foregroundStyle(.secondary)
            } else {
                Text("Lyrics unavailable for this track").foregroundStyle(.secondary)
            }
        }
    }

    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 9) {
                    songInfo(width: max(0, geo.size.width - (showVisualizer ? 41 : 0)))
                    if showVisualizer { playbackSpectrum }
                }
                musicSlider
            }
        }
        .padding(.top, 10)
        .padding(.leading, 5)
    }

    private var playbackSpectrum: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !musicManager.isPlaying || reduceMotion)) { timeline in
            let active = musicManager.isPlaying && !reduceMotion
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    let wave = (1 + sin(time * (4 + Double(index) * 0.42) + Double(index) * 1.45)) / 2
                    Capsule()
                        .fill(musicManager.isPlaying ? Color.mint : Color.secondary.opacity(0.5))
                        .frame(width: 4, height: active ? 3 + wave * 14 : 4)
                }
            }
            .frame(width: 32, height: 20)
        }
        .accessibilityHidden(true)
    }

    private func songInfo(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MarqueeText(
                $musicManager.songTitle, font: .headline, nsFont: .headline, textColor: .white,
                frameWidth: width)
            MarqueeText(
                $musicManager.artistName,
                font: .headline,
                nsFont: .headline,
                textColor: Defaults[.playerColorTinting]
                    ? Color(nsColor: musicManager.avgColor)
                        .ensureMinimumBrightness(factor: 0.6) : .gray,
                frameWidth: width
            )
            .fontWeight(.medium)
        }
    }

    private var musicSlider: some View {
        TimelineView(.animation(minimumInterval: musicManager.playbackRate > 0 ? 0.1 : nil)) { timeline in
            MusicSliderView(
                sliderValue: $sliderValue,
                duration: $musicManager.songDuration,
                lastDragged: $lastDragged,
                color: musicManager.avgColor,
                dragging: $dragging,
                currentDate: timeline.date,
                timestampDate: musicManager.timestampDate,
                elapsedTime: musicManager.elapsedTime,
                playbackRate: musicManager.playbackRate,
                isPlaying: musicManager.isPlaying
            ) { newValue in
                MusicManager.shared.seek(to: newValue)
            }
            .padding(.top, 5)
            .frame(height: 36)
        }
    }

    private var slotToolbar: some View {
        let slots = activeSlots
        return HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                slotView(for: slot)
                    .frame(alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var activeSlots: [MusicControlButton] {
        let sanitizedLimit = min(
            max(slotLimit, MusicControlButton.minSlotCount),
            MusicControlButton.maxSlotCount
        )
        let padded = slotConfig.padded(to: sanitizedLimit, filler: .none)
        let result = Array(padded.prefix(sanitizedLimit))
        // If calendar and camera are both visible alongside music, hide the edge slots
        let shouldHideEdges = Defaults[.showCalendar] && Defaults[.showMirror] && webcamManager.cameraAvailable && vm.isCameraExpanded
        if shouldHideEdges && result.count >= 5 {
            return Array(result.dropFirst().dropLast())
        }

        return result
    }

    @ViewBuilder
    private func slotView(for slot: MusicControlButton) -> some View {
        switch slot {
        case .shuffle:
            HoverButton(icon: "shuffle", iconColor: musicManager.isShuffled ? .red : .white, scale: .medium) {
                MusicManager.shared.toggleShuffle()
            }
        case .previous:
            HoverButton(icon: "backward.fill", scale: .medium) {
                MusicManager.shared.previousTrack()
            }
        case .playPause:
            HoverButton(icon: musicManager.isPlaying ? "pause.fill" : "play.fill", scale: .large) {
                MusicManager.shared.togglePlay()
            }
        case .next:
            HoverButton(icon: "forward.fill", scale: .medium) {
                MusicManager.shared.nextTrack()
            }
        case .repeatMode:
            HoverButton(icon: repeatIcon, iconColor: repeatIconColor, scale: .medium) {
                MusicManager.shared.toggleRepeat()
            }
        case .volume:
            VolumeControlView()
        case .favorite:
            FavoriteControlButton()
        case .goBackward:
            HoverButton(icon: "gobackward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: -15)
            }
        case .goForward:
            HoverButton(icon: "goforward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: 15)
            }
        case .none:
            Color.clear.frame(height: 1)
        }
    }

    private var repeatIcon: String {
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatIconColor: Color {
        switch musicManager.repeatMode {
        case .off:
            return .white
        case .all, .one:
            return .red
        }
    }
}

struct FavoriteControlButton: View {
    @ObservedObject var musicManager = MusicManager.shared

    var body: some View {
        HoverButton(icon: iconName, iconColor: iconColor, scale: .medium) {
            MusicManager.shared.toggleFavoriteTrack()
        }
        .disabled(!musicManager.canFavoriteTrack)
        .opacity(musicManager.canFavoriteTrack ? 1 : 0.35)
    }

    private var iconName: String {
        musicManager.isFavoriteTrack ? "heart.fill" : "heart"
    }

    private var iconColor: Color {
        musicManager.isFavoriteTrack ? .red : .white
    }
}

private extension Array where Element == MusicControlButton {
    func padded(to length: Int, filler: MusicControlButton) -> [MusicControlButton] {
        if count >= length { return self }
        return self + Array(repeating: filler, count: length - count)
    }
}

// MARK: - Volume Control View

struct VolumeControlView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var volumeSliderValue: Double = 0.5
    @State private var dragging: Bool = false
    @State private var showVolumeSlider: Bool = false
    @State private var lastVolumeUpdateTime: Date = Date.distantPast
    @State private var volumeUpdateTask: Task<Void, Never>?
    private let volumeUpdateThrottle: Duration = .milliseconds(200)
    
    var body: some View {
        HStack(spacing: 4) {
            Button(action: {
                if musicManager.volumeControlSupported {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showVolumeSlider.toggle()
                    }
                }
            }) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(musicManager.volumeControlSupported ? .white : .gray)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!musicManager.volumeControlSupported)
            .frame(width: 24)

            if showVolumeSlider && musicManager.volumeControlSupported {
                CustomSlider(
                    value: $volumeSliderValue,
                    range: 0.0...1.0,
                    color: .white,
                    dragging: $dragging,
                    lastDragged: .constant(Date.distantPast),
                    onValueChange: { newValue in
                        MusicManager.shared.setVolume(to: newValue)
                    },
                    onDragChange: { newValue in
                        volumeUpdateTask?.cancel()
                        volumeUpdateTask = Task {
                            try? await Task.sleep(for: volumeUpdateThrottle)
                            if !Task.isCancelled {
                                MusicManager.shared.setVolume(to: newValue)
                            }
                        }
                    }
                )
                .frame(width: 48, height: 8)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .clipped()
        .onReceive(musicManager.$volume) { volume in
            if !dragging {
                volumeSliderValue = volume
            }
        }
        .onReceive(musicManager.$volumeControlSupported) { supported in
            if !supported {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVolumeSlider = false
                }
            }
        }
        .onDisappear {
            volumeUpdateTask?.cancel()
        }
    }
    
    
    private var volumeIcon: String {
        if !musicManager.volumeControlSupported {
            return "speaker.slash"
        } else if volumeSliderValue == 0 {
            return "speaker.slash.fill"
        } else if volumeSliderValue < 0.33 {
            return "speaker.1.fill"
        } else if volumeSliderValue < 0.66 {
            return "speaker.2.fill"
        } else {
            return "speaker.3.fill"
        }
    }
}

// MARK: - Main View

struct NotchHomeView: View {
    @EnvironmentObject var vm: NotchifyViewModel
    @ObservedObject var webcamManager = WebcamManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = NotchifyViewCoordinator.shared
    let albumArtNamespace: Namespace.ID
    var showMusic = true

    var body: some View {
        Group {
            if !coordinator.firstLaunch {
                mainContent
            }
        }
        // simplified: use a straightforward opacity transition
        .transition(.opacity)
    }

    private var shouldShowCamera: Bool {
        Defaults[.showMirror] && webcamManager.cameraAvailable && vm.isCameraExpanded
    }

    private var mainContent: some View {
        HStack(alignment: .top, spacing: (shouldShowCamera && Defaults[.showCalendar]) ? 10 : 15) {
            if showMusic {
                MusicPlayerView(albumArtNamespace: albumArtNamespace)
            }

            if Defaults[.showCalendar] {
                if showMusic {
                    Rectangle().fill(.white.opacity(0.12)).frame(width: 1, height: 100)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                CalendarView()
                    .frame(width: showMusic ? (shouldShowCamera ? 136 : 178) : nil)
                    .onHover { isHovering in
                        vm.isHoveringCalendar = isHovering
                    }
                    .environmentObject(vm)
                    .transition(.opacity)
            }

            if shouldShowCamera {
                CameraPreviewView(webcamManager: webcamManager)
                    .scaledToFit()
                    .opacity(vm.notchState == .closed ? 0 : 1)
                    .blur(radius: vm.notchState == .closed ? 20 : 0)
                    .animation(.interactiveSpring(response: 0.32, dampingFraction: 0.76, blendDuration: 0), value: shouldShowCamera)
            }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
        .blur(radius: vm.notchState == .closed ? 30 : 0)
    }
}

struct MusicSliderView: View {
    @Binding var sliderValue: Double
    @Binding var duration: Double
    @Binding var lastDragged: Date
    var color: NSColor
    @Binding var dragging: Bool
    let currentDate: Date
    let timestampDate: Date
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    var onValueChange: (Double) -> Void


    var body: some View {
        VStack {
            CustomSlider(
                value: $sliderValue,
                range: 0...duration,
                color: Defaults[.sliderColor] == SliderColorEnum.albumArt
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.8)
                    : Defaults[.sliderColor] == SliderColorEnum.accent ? .effectiveAccent : .white,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange
            )
            .frame(height: 10, alignment: .center)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer()
                Text(timeString(from: duration))
            }
            .fontWeight(.medium)
            .foregroundColor(
                Defaults[.playerColorTinting]
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.6) : .gray
            )
            .font(.caption)
        }
        .onChange(of: currentDate) {
           guard !dragging, timestampDate.timeIntervalSince(lastDragged) > -1 else { return }
            sliderValue = MusicManager.shared.estimatedPlaybackPosition(at: currentDate)
        }
    }

    func timeString(from seconds: Double) -> String {
        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var onDragChange: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = CGFloat(dragging ? 9 : 5)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                    .frame(height: height)

                Rectangle()
                    .fill(color)
                    .frame(width: filledTrackWidth, height: height)
            }
            .cornerRadius(height / 2)
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                        onDragChange?(value)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dragging)
        }
    }
}


private enum PanelLyricLayout {
    static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    static func measuredWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func chunks(of text: String, fitting maximum: CGFloat) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex {
            if text[start].isWhitespace {
                start = text.index(after: start)
                continue
            }
            var end = start
            var lastSpace: String.Index?
            while end < text.endIndex {
                let next = text.index(after: end)
                if end > start && measuredWidth(String(text[start..<next])) > maximum { break }
                if text[end].isWhitespace { lastSpace = end }
                end = next
            }
            if end < text.endIndex && !text[end].isWhitespace, let lastSpace {
                end = lastSpace
            }
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }

}

struct NotchifyLiveLyrics: View {
    @ObservedObject private var music = MusicManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 0.10, paused: !music.isPlaying)) { timeline in
                let elapsed = music.lyricPlaybackTime(at: timeline.date)
                let line = music.timedLyric(at: elapsed)
                let chunk = line.flatMap { activeChunk(in: $0, at: elapsed, width: geometry.size.width) }
                let text = line.map { lyric in chunk.map { String(lyric.text[$0]) } ?? lyric.text }
                ZStack(alignment: .leading) {
                    if let line, let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Group {
                            if line.words.isEmpty {
                                Text(text)
                            } else {
                                Text(highlighted(line: line, chunk: chunk, elapsed: elapsed))
                            }
                        }
                        .font(Font(PanelLyricLayout.font))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                        .accessibilityLabel(line.text)
                        .id(text)
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: text)
            }
        }
    }

    private func activeChunk(in line: TimedLyric, at elapsed: TimeInterval, width: CGFloat) -> Range<String.Index>? {
        guard width > 0, PanelLyricLayout.measuredWidth(line.text) > width else { return nil }
        let chunks = PanelLyricLayout.chunks(of: line.text, fitting: width)
        guard chunks.count > 1 else { return chunks.first }
        let nextLine = music.syncedLyrics.first { $0.time > line.time }?.time
        let end = nextLine ?? (music.songDuration > line.time ? music.songDuration : line.time + 4)
        let wordStarts = line.words.reduce(into: [(offset: Int, time: TimeInterval)]()) { starts, word in
            let offset = (starts.last?.offset ?? 0) + word.text.count
            starts.append((offset, word.time))
        }
        let timedStarts = chunks.dropFirst().compactMap { chunk in
            let offset = line.text.distance(from: line.text.startIndex, to: chunk.lowerBound)
            return wordStarts.first { $0.offset > offset }?.time
        }
        let useWordTimes = timedStarts.count == chunks.count - 1
            && zip([line.time] + timedStarts, timedStarts + [end]).allSatisfy { $0 < $1 }
        if useWordTimes {
            let index = timedStarts.lastIndex(where: { $0 <= elapsed }).map { $0 + 1 } ?? 0
            return chunks[index]
        }
        let progress = min(1, max(0, (elapsed - line.time) / (end - line.time)))
        return chunks[min(chunks.count - 1, Int(progress * Double(chunks.count)))]
    }

    private func highlighted(line: TimedLyric, chunk: Range<String.Index>?, elapsed: TimeInterval) -> AttributedString {
        let words = line.words
        let active = words.lastIndex(where: { $0.time <= elapsed })
        var result = AttributedString()
        for (index, word) in words.enumerated() {
            var fragment = AttributedString(word.text)
            fragment.foregroundColor = active == index ? .mint : active.map { index < $0 } == true ? .white : .white.opacity(0.56)
            result += fragment
        }
        guard let chunk else { return result }
        let start = line.text.distance(from: line.text.startIndex, to: chunk.lowerBound)
        let length = line.text.distance(from: chunk.lowerBound, to: chunk.upperBound)
        guard start + length <= result.characters.count else { return AttributedString(String(line.text[chunk])) }
        let lower = result.characters.index(result.startIndex, offsetBy: start)
        let upper = result.characters.index(lower, offsetBy: length)
        return AttributedString(result[lower..<upper])
    }
}
