//
//  MusicManager.swift
//  Notchify
//
//  Created by Harsh Vardhan  Goswami  on 03/08/24.
//
import AppKit
import Combine
import Defaults
import SwiftUI

let defaultImage: NSImage = .init(
    systemSymbolName: "heart.fill",
    accessibilityDescription: "Album Art"
)!

struct TimedWord: Equatable, Sendable {
    let time: TimeInterval
    let text: String
}

struct TimedLyric: Equatable, Sendable {
    let time: TimeInterval
    let text: String
    let words: [TimedWord]

    private static let lineTag = #/\[(\d+:\d{2}(?:\.\d{1,3})?)\]/#
    private static let wordTag = #/<(\d+:\d{2}(?:\.\d{1,3})?)>/#
    private static let offsetTag = #/\[offset:([+-]?\d+)\]/#

    static func parse(_ source: String) -> [TimedLyric] {
        let offset = source.firstMatch(of: offsetTag).flatMap { Double($0.1) }.map { $0 / 1_000 } ?? 0
        var lyrics: [TimedLyric] = []
        for row in source.split(whereSeparator: \.isNewline) {
            var rest = row.trimmingCharacters(in: .whitespaces)
            var times: [TimeInterval] = []
            while let tag = rest.prefixMatch(of: lineTag), let time = seconds(tag.1) {
                times.append(time)
                rest = String(rest[tag.range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            guard let first = times.first else { continue }
            let text = rest.replacing(wordTag, with: "")
            let tags = rest.matches(of: wordTag)
            for start in times {
                var words: [TimedWord] = []
                if let firstTag = tags.first {
                    let prefix = String(rest[..<firstTag.range.lowerBound])
                    if !prefix.isEmpty { words.append(TimedWord(time: max(0, start + offset), text: prefix)) }
                    for (index, tag) in tags.enumerated() {
                        let end = index + 1 < tags.count ? tags[index + 1].range.lowerBound : rest.endIndex
                        let value = String(rest[tag.range.upperBound..<end])
                        if let time = seconds(tag.1), !value.isEmpty {
                            words.append(TimedWord(time: max(0, time + start - first + offset), text: value))
                        }
                    }
                }
                lyrics.append(TimedLyric(time: max(0, start + offset), text: text, words: words))
            }
        }
        // Resolve equal timestamps in source order, keeping the last active line.
        return lyrics.sorted { $0.time < $1.time }
    }

    private static func seconds(_ value: Substring) -> TimeInterval? {
        let components = value.split(separator: ":", maxSplits: 1)
        guard components.count == 2, let minutes = Double(components[0]),
              let seconds = Double(components[1]), seconds < 60 else { return nil }
        return 60 * minutes + seconds
    }

    static func active(in lines: [TimedLyric], at elapsed: TimeInterval) -> TimedLyric? {
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if lines[middle].time <= elapsed {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower > 0 ? lines[lower - 1] : nil
    }


}

struct LyricsMetadata {
    let title: String
    let artist: String

    init(title: String, artist: String) {
        self.title = Self.cleanTitle(title)
        self.artist = artist.replacingOccurrences(of: #"\s+-\s+Topic$"#, with: "", options: .regularExpression)
    }

    var artistQueries: [String] {
        let primary = Self.primaryArtist(artist)
        return primary == artist ? [artist] : [artist, primary]
    }

    func matches(title candidateTitle: String, artist candidateArtist: String) -> Bool {
        guard Self.key(Self.cleanTitle(candidateTitle)) == Self.key(title) else { return false }
        return artist.isEmpty || Self.key(Self.primaryArtist(candidateArtist)) == Self.key(Self.primaryArtist(artist))
            || Self.key(candidateArtist) == Self.key(artist)
    }

    private static func cleanTitle(_ title: String) -> String {
        title.replacingOccurrences(
            of: #"(?:\s*[(\[](?:feat\.?\s+[^)\]]+|ft\.?\s+[^)\]]+|(?:official\s+)?(?:music\s+)?(?:video|audio|lyric video|lyrics))[)\]])+\s*$"#,
            with: "", options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func primaryArtist(_ artist: String) -> String {
        guard let delimiter = artist.range(of: #",\s+|;\s*|\s+(?:&|feat\.?|ft\.?)\s+"#,
                                           options: [.regularExpression, .caseInsensitive]) else { return artist }
        return String(artist[..<delimiter.lowerBound])
    }

    static func key(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

class MusicManager: ObservableObject {
    // MARK: - Properties
    static let shared = MusicManager()
    private var cancellables = Set<AnyCancellable>()
    private var controllerCancellables = Set<AnyCancellable>()
    private var debounceIdleTask: Task<Void, Never>?

    // Helper to check if macOS has removed support for NowPlayingController
    public private(set) var isNowPlayingDeprecated: Bool = false
    private let mediaChecker = MediaChecker()

    // Active controller
    private var activeController: (any MediaControllerProtocol)?

    // Published properties for UI
    @Published var songTitle: String = "I'm Handsome"
    @Published var artistName: String = "Me"
    @Published var albumArt: NSImage = defaultImage
    @Published var isPlaying = false
    @Published var album: String = "Self Love"
    @Published var isPlayerIdle: Bool = true
    @Published var animations: NotchifyAnimations = .init()
    @Published var avgColor: NSColor = .white
    @Published var bundleIdentifier: String? = nil
    @Published var songDuration: TimeInterval = 0
    @Published var elapsedTime: TimeInterval = 0
    @Published var timestampDate: Date = .init()
    @Published var playbackRate: Double = 1
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published var volume: Double = 0.5
    @Published var volumeControlSupported: Bool = true
    @ObservedObject var coordinator = NotchifyViewCoordinator.shared
    @Published var usingAppIconForArtwork: Bool = false
    @Published var currentLyrics: String = ""
    @Published var isFetchingLyrics: Bool = false
    @Published private(set) var syncedLyrics: [TimedLyric] = []
    @Published var canFavoriteTrack: Bool = false
    @Published var isFavoriteTrack: Bool = false

    private struct LyricsTrack: Equatable {
        let bundle: String
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
    }

    private struct LyricsSearchResult: Decodable {
        let trackName: String
        let artistName: String
        let duration: TimeInterval
        let albumName: String?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    @Published private(set) var lyricsLookupFailed = false

    private var latestLyricsTrack: LyricsTrack?
    private var lyricsTrack: LyricsTrack?
    private var lyricsTask: Task<Void, Never>?

    private var artworkData: Data? = nil

    // Store last values at the time artwork was changed
    private var lastArtworkTitle: String = "I'm Handsome"
    private var lastArtworkArtist: String = "Me"
    private var lastArtworkAlbum: String = "Self Love"
    private var lastArtworkBundleIdentifier: String? = nil

    @Published var isFlipping: Bool = false
    private var flipWorkItem: DispatchWorkItem?

    @Published var isTransitioning: Bool = false
    private var transitionWorkItem: DispatchWorkItem?

    // MARK: - Initialization
    init() {
        // Listen for changes to the default controller preference
        NotificationCenter.default.publisher(for: Notification.Name.mediaControllerChanged)
            .sink { [weak self] _ in
                self?.setActiveControllerBasedOnPreference()
            }
            .store(in: &cancellables)

        Defaults.publisher(.enableLyrics)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.fetchLyricsIfAvailable(for: self.latestLyricsTrack)
                }
            }
            .store(in: &cancellables)

        // Initialize deprecation check asynchronously
        Task { @MainActor in
            do {
                self.isNowPlayingDeprecated = try await self.mediaChecker.checkDeprecationStatus()
                print("Deprecation check completed: \(self.isNowPlayingDeprecated)")
            } catch {
                print("Failed to check deprecation status: \(error). Defaulting to false.")
                self.isNowPlayingDeprecated = false
            }
            
            // Initialize the active controller after deprecation check
            self.setActiveControllerBasedOnPreference()
        }
    }

    deinit {
        destroy()
    }
    
    public func destroy() {
        debounceIdleTask?.cancel()
        lyricsTask?.cancel()
        cancellables.removeAll()
        controllerCancellables.removeAll()
        flipWorkItem?.cancel()
        transitionWorkItem?.cancel()

        // Release active controller
        activeController = nil
    }

    // MARK: - Setup Methods
    private func createController(for type: MediaControllerType) -> (any MediaControllerProtocol)? {
        // Cleanup previous controller
        if activeController != nil {
            controllerCancellables.removeAll()
            activeController = nil
        }

        let newController: (any MediaControllerProtocol)?

        switch type {
        case .nowPlaying:
            // Only create NowPlayingController if not deprecated on this macOS version
            if !self.isNowPlayingDeprecated {
                newController = NowPlayingController()
            } else {
                return nil
            }
        case .appleMusic:
            newController = AppleMusicController()
        case .spotify:
            newController = SpotifyController()
        case .youtubeMusic:
            newController = YouTubeMusicController()
        }

        // Set up state observation for the new controller
        if let controller = newController {
            controller.playbackStatePublisher
                .receive(on: DispatchQueue.main)
                .sink { [weak self] state in
                    guard let self = self,
                          self.activeController === controller else { return }
                    self.updateFromPlaybackState(state)
                }
                .store(in: &controllerCancellables)
        }

        return newController
    }

    private func setActiveControllerBasedOnPreference() {
        let preferredType = Defaults[.mediaController]
        print("Preferred Media Controller: \(preferredType)")

        // If NowPlaying is deprecated but that's the preference, use Apple Music instead
        let controllerType = (self.isNowPlayingDeprecated && preferredType == .nowPlaying)
            ? .appleMusic
            : preferredType

        if let controller = createController(for: controllerType) {
            setActiveController(controller)
        } else if controllerType != .appleMusic, let fallbackController = createController(for: .appleMusic) {
            // Fallback to Apple Music if preferred controller couldn't be created
            setActiveController(fallbackController)
        }
    }

    private func setActiveController(_ controller: any MediaControllerProtocol) {
        // Cancel any existing flip animation
        flipWorkItem?.cancel()

        // Set new active controller
        activeController = controller
        
        self.canFavoriteTrack = controller.supportsFavorite

        // Get current state from active controller
        forceUpdate()
    }

    // MARK: - Update Methods
    @MainActor
    private func updateFromPlaybackState(_ state: PlaybackState) {
        // Check for playback state changes (playing/paused)
        if state.isPlaying != self.isPlaying {
            NSLog("Playback state changed: \(state.isPlaying ? "Playing" : "Paused")")
            withAnimation(.smooth) {
                self.isPlaying = state.isPlaying
                self.updateIdleState(state: state.isPlaying)
            }

            if state.isPlaying && !state.title.isEmpty && !state.artist.isEmpty {
                self.updateSneakPeek()
            }
        }

        // Check for changes in track metadata using last artwork change values
        let titleChanged = state.title != self.lastArtworkTitle
        let artistChanged = state.artist != self.lastArtworkArtist
        let albumChanged = state.album != self.lastArtworkAlbum
        let bundleChanged = state.bundleIdentifier != self.lastArtworkBundleIdentifier

        // Check for artwork changes
        let artworkChanged = state.artwork != nil && state.artwork != self.artworkData
        let hasContentChange = titleChanged || artistChanged || albumChanged || artworkChanged || bundleChanged

        // Handle artwork and visual transitions for changed content
        if hasContentChange {
            self.triggerFlipAnimation()

            if artworkChanged, let artwork = state.artwork {
                self.updateArtwork(artwork)
            } else if state.artwork == nil {
                // Try to use app icon if no artwork but track changed
                self.usingAppIconForArtwork = true
                self.updateAlbumArt(newAlbumArt: AppIconAsNSImage(for: state.bundleIdentifier) ?? defaultImage)
            }
            self.artworkData = state.artwork

            if artworkChanged || state.artwork == nil {
                // Update last artwork change values
                self.lastArtworkTitle = state.title
                self.lastArtworkArtist = state.artist
                self.lastArtworkAlbum = state.album
                self.lastArtworkBundleIdentifier = state.bundleIdentifier
            }

            // Only update sneak peek if there's actual content and something changed
            if !state.title.isEmpty && !state.artist.isEmpty && state.isPlaying {
                self.updateSneakPeek()
            }
        }

        latestLyricsTrack = state.title.isEmpty ? nil : LyricsTrack(
            bundle: state.bundleIdentifier, title: state.title, artist: state.artist,
            album: state.album, duration: state.duration.isFinite ? max(0, state.duration.rounded()) : 0
        )
        fetchLyricsIfAvailable(for: latestLyricsTrack)

        let timeChanged = state.currentTime != self.elapsedTime
        let durationChanged = state.duration != self.songDuration
        let playbackRateChanged = state.playbackRate != self.playbackRate
        let shuffleChanged = state.isShuffled != self.isShuffled
        let repeatModeChanged = state.repeatMode != self.repeatMode
        let volumeChanged = state.volume != self.volume
        
        if state.title != self.songTitle {
            self.songTitle = state.title
        }

        if state.artist != self.artistName {
            self.artistName = state.artist
        }

        if state.album != self.album {
            self.album = state.album
        }

        if timeChanged {
            self.elapsedTime = state.currentTime
        }

        if durationChanged {
            self.songDuration = state.duration
        }

        if playbackRateChanged {
            self.playbackRate = state.playbackRate
        }
        
        if shuffleChanged {
            self.isShuffled = state.isShuffled
        }

        if state.bundleIdentifier != self.bundleIdentifier {
            self.bundleIdentifier = state.bundleIdentifier
            // Update volume control support from active controller
            self.volumeControlSupported = activeController?.supportsVolumeControl ?? false
        }

        if repeatModeChanged {
            self.repeatMode = state.repeatMode
        }
        if state.isFavorite != self.isFavoriteTrack {
            self.isFavoriteTrack = state.isFavorite
        }
        
        if volumeChanged {
            self.volume = state.volume
        }
        
        self.timestampDate = state.lastUpdated
    }

    func toggleFavoriteTrack() {
        guard canFavoriteTrack else { return }
        // Toggle based on current state
        setFavorite(!isFavoriteTrack)
    }

    @MainActor
    private func toggleAppleMusicFavorite() async {
        let script = """
        tell application \"Music\"
            if it is running then
                try
                    set loved of current track to (not loved of current track)
                    return loved of current track
                on error
                    return false
                end try
            else
                return false
            end if
        end tell
        """

        if let result = try? await AppleScriptHelper.execute(script) {
            let loved = result.booleanValue
            self.isFavoriteTrack = loved
            self.forceUpdate()
        }
    }

    func setFavorite(_ favorite: Bool) {
        guard canFavoriteTrack else { return }
        guard let controller = activeController else { return }

        Task { @MainActor in
            await controller.setFavorite(favorite)
            try? await Task.sleep(for: .milliseconds(150))
            await controller.updatePlaybackInfo()
        }
    }

    /// Placeholder dislike function
    func dislikeCurrentTrack() {
        setFavorite(false)
    }

    // MARK: - Lyrics
    @MainActor
    private func fetchLyricsIfAvailable(for track: LyricsTrack?) {
        let enabledTrack = Defaults[.enableLyrics] ? track : nil
        guard lyricsTrack != enabledTrack else { return }
        lyricsTrack = enabledTrack
        lyricsTask?.cancel()
        lyricsTask = nil
        syncedLyrics = []
        currentLyrics = ""
        lyricsLookupFailed = false
        isFetchingLyrics = enabledTrack != nil
        guard let enabledTrack else { return }

        lyricsTask = Task { @MainActor [weak self] in
            let native = await Self.nativeLyrics(for: enabledTrack)
            guard !Task.isCancelled else { return }
            let nativeTimed = TimedLyric.parse(native)
            let hasNativeTiming = nativeTimed.contains { !$0.text.isEmpty }
            var match: (plain: String, lines: [TimedLyric])?
            if !hasNativeTiming {
                do {
                    do {
                        match = try await Self.lookupLyrics(for: enabledTrack)
                    } catch {
                        try await Task.sleep(for: .seconds(1))
                        match = try await Self.lookupLyrics(for: enabledTrack)
                    }
                } catch {
                    guard !Task.isCancelled, let self, self.lyricsTrack == enabledTrack else { return }
                    self.lyricsLookupFailed = true
                }
            }
            guard !Task.isCancelled, let self, self.lyricsTrack == enabledTrack else { return }
            if let match, !match.lines.isEmpty {
                self.syncedLyrics = match.lines
            } else {
                self.syncedLyrics = nativeTimed
            }
            let timedText = self.syncedLyrics.map(\.text).joined(separator: "\n")
            if !timedText.isEmpty {
                self.currentLyrics = timedText
            } else {
                self.currentLyrics = native.isEmpty ? match?.plain ?? "" : native
            }
            self.isFetchingLyrics = false
        }
    }

    @MainActor
    func retryLyricsLookup() {
        guard lyricsLookupFailed else { return }
        lyricsTrack = nil
        fetchLyricsIfAvailable(for: latestLyricsTrack)
    }

    @MainActor
    private static func nativeLyrics(for track: LyricsTrack) async -> String {
        guard track.bundle == "com.apple.Music" else { return "" }
        let script = """
        tell application "Music"
            if it is running then
                if player state is playing or player state is paused then
                    try
                        set trackLyrics to lyrics of current track
                        if trackLyrics is not missing value then return trackLyrics
                    end try
                end if
            end if
        end tell
        return ""
        """
        guard let result = try? await AppleScriptHelper.execute(script) else { return "" }
        return result.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func lookupLyrics(for track: LyricsTrack) async throws -> (plain: String, lines: [TimedLyric])? {
        let metadata = LyricsMetadata(title: track.title, artist: track.artist)
        var matching: [LyricsSearchResult] = []
        for (index, artist) in metadata.artistQueries.enumerated() {
            if index > 0 { try await Task.sleep(for: .milliseconds(300)) }
            var components = URLComponents(string: "https://lrclib.net/api/search")
            components?.queryItems = [URLQueryItem(name: "track_name", value: metadata.title)]
                + (artist.isEmpty ? [] : [URLQueryItem(name: "artist_name", value: artist)])
            guard let url = components?.url else { return nil }

            var request = URLRequest(url: url, timeoutInterval: 12)
            request.setValue("notchify-macos/2.8", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let candidates = try JSONDecoder().decode([LyricsSearchResult].self, from: data)
            matching += candidates.filter { metadata.matches(title: $0.trackName, artist: $0.artistName) }
            if matching.contains(where: {
                (track.duration == 0 || abs($0.duration - track.duration) <= 4)
                    && !($0.syncedLyrics ?? "").isEmpty
            }) { break }
        }
        let albumKey = LyricsMetadata.key(track.album)
        let closeDuration = matching.filter { track.duration == 0 || abs($0.duration - track.duration) <= 4 }
        let ranked = closeDuration.sorted {
            let lhsAlbum = !albumKey.isEmpty && LyricsMetadata.key($0.albumName ?? "") == albumKey
            let rhsAlbum = !albumKey.isEmpty && LyricsMetadata.key($1.albumName ?? "") == albumKey
            if lhsAlbum != rhsAlbum { return lhsAlbum }
            return abs($0.duration - track.duration) < abs($1.duration - track.duration)
        }
        for candidate in ranked {
            let lines = TimedLyric.parse(candidate.syncedLyrics ?? "")
            if lines.contains(where: { !$0.text.isEmpty }) { return (candidate.plainLyrics ?? "", lines) }
        }
        guard let plain = (ranked.isEmpty ? matching : ranked).compactMap(\.plainLyrics).first(where: { !$0.isEmpty }) else { return nil }
        return (plain, [])
    }

    func timedLyric(at elapsed: TimeInterval) -> TimedLyric? {
        TimedLyric.active(in: syncedLyrics, at: elapsed)
    }

    func lyricPlaybackTime(at date: Date) -> TimeInterval {
        estimatedPlaybackPosition(at: date)
    }

    func lyricLine(at elapsed: TimeInterval) -> String {
        syncedLyrics.isEmpty ? currentLyrics : timedLyric(at: elapsed)?.text ?? ""
    }

    private func triggerFlipAnimation() {
        // Cancel any existing animation
        flipWorkItem?.cancel()

        // Create a new animation
        let workItem = DispatchWorkItem { [weak self] in
            self?.isFlipping = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self?.isFlipping = false
            }
        }

        flipWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    private func updateArtwork(_ artworkData: Data) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            let artworkImage = NSImage(data: artworkData)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.artworkData == artworkData else { return }
                self.usingAppIconForArtwork = artworkImage == nil
                self.updateAlbumArt(newAlbumArt: artworkImage ?? defaultImage)
            }
        }
    }

    @MainActor
    private func updateIdleState(state: Bool) {
        if state {
            isPlayerIdle = false
            debounceIdleTask?.cancel()
        } else {
            debounceIdleTask?.cancel()
            debounceIdleTask = Task { [weak self] in
                guard let self = self else { return }
                do {
                    try await Task.sleep(for: .seconds(Defaults[.waitInterval]))
                } catch { return }
                withAnimation {
                    self.isPlayerIdle = !self.isPlaying
                }
            }
        }
    }

    private var workItem: DispatchWorkItem?

    func updateAlbumArt(newAlbumArt: NSImage) {
        workItem?.cancel()
        withAnimation(.smooth) {
            self.albumArt = newAlbumArt
            if Defaults[.coloredSpectrogram] {
                self.calculateAverageColor()
            }
        }
    }

    // MARK: - Playback Position Estimation
    public func estimatedPlaybackPosition(at date: Date = Date()) -> TimeInterval {
        let progresses = isPlaying && timestampDate != .distantPast
        let delta = progresses ? max(0, date.timeIntervalSince(timestampDate)) * playbackRate : 0
        let elapsed = max(0, elapsedTime + delta)
        return songDuration > 0 ? min(elapsed, songDuration) : elapsed
    }

    func calculateAverageColor() {
        albumArt.averageColor { [weak self] color in
            DispatchQueue.main.async {
                withAnimation(.smooth) {
                    self?.avgColor = color ?? .white
                }
            }
        }
    }

    private func updateSneakPeek() {
        if isPlaying && Defaults[.enableSneakPeek] {
            if Defaults[.sneakPeekStyles] == .standard {
                coordinator.toggleSneakPeek(status: true, type: .music, duration: 2)
            } else {
                coordinator.toggleExpandingView(status: true, type: .music)
            }
        }
    }

    // MARK: - Public Methods for controlling playback
    func playPause() {
        Task {
            await activeController?.togglePlay()
        }
    }

    func play() {
        Task {
            await activeController?.play()
        }
    }

    func pause() {
        Task {
            await activeController?.pause()
        }
    }

    func toggleShuffle() {
        Task {
            await activeController?.toggleShuffle()
        }
    }

    func toggleRepeat() {
        Task {
            await activeController?.toggleRepeat()
        }
    }
    
    func togglePlay() {
        Task {
            await activeController?.togglePlay()
        }
    }

    func nextTrack() {
        Task {
            await activeController?.nextTrack()
        }
    }

    func previousTrack() {
        Task {
            await activeController?.previousTrack()
        }
    }

    func seek(to position: TimeInterval) {
        Task {
            await activeController?.seek(to: position)
        }
    }
    func skip(seconds: TimeInterval) {
        let newPos = min(max(0, elapsedTime + seconds), songDuration)
        seek(to: newPos)
    }
    
    func setVolume(to level: Double) {
        if let controller = activeController {
            Task {
                await controller.setVolume(level)
            }
        }
    }
    func openMusicApp() {
        guard let bundleID = bundleIdentifier else {
            print("Error: appBundleIdentifier is nil")
            return
        }

        let workspace = NSWorkspace.shared
        if let appURL = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            let configuration = NSWorkspace.OpenConfiguration()
            workspace.openApplication(at: appURL, configuration: configuration) { (app, error) in
                if let error = error {
                    print("Failed to launch app with bundle ID: \(bundleID), error: \(error)")
                } else {
                    print("Launched app with bundle ID: \(bundleID)")
                }
            }
        } else {
            print("Failed to find app with bundle ID: \(bundleID)")
        }
    }

    func forceUpdate() {
        // Request immediate update from the active controller
        Task { [weak self] in
            if self?.activeController?.isActive() == true {
                if let youtubeController = self?.activeController as? YouTubeMusicController {
                    await youtubeController.pollPlaybackState()
                } else {
                    await self?.activeController?.updatePlaybackInfo()
                }
                // Sync volume after update
                await self?.syncVolumeFromActiveApp()
            }
        }
    }
    
    
    func syncVolumeFromActiveApp() async {
        guard let bundleID = bundleIdentifier, !bundleID.isEmpty else { return }
        
        var script: String?
        if bundleID == "com.apple.Music" {
            script = "tell application \"Music\" to get sound volume"
        } else if bundleID == "com.spotify.client" {
            script = "tell application \"Spotify\" to get sound volume"
        } else {
            // For unsupported apps, don't sync volume
            return
        }
        
        if let volumeScript = script,
           let result = try? await AppleScriptHelper.execute(volumeScript) {
            let volumeValue = result.int32Value
            let currentVolume = Double(volumeValue) / 100.0
            
            await MainActor.run {
                if abs(currentVolume - self.volume) > 0.01 {
                    self.volume = currentVolume
                }
            }
        }
    }
}
