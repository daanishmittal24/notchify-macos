import Foundation

@main
struct PlaybackClockChecks {
    static func main() {
        let start = Date(timeIntervalSince1970: 100)
        var playing = PlaybackState(bundleIdentifier: "test", isPlaying: true, currentTime: 20, lastUpdated: start)
        let later = start.addingTimeInterval(4)
        var update = playing
        update.isShuffled = true
        update.synchronizeClock(from: playing, position: nil, at: later, trackChanged: false)
        precondition(update.currentTime == 20 && update.lastUpdated == start)
        update.isPlaying = false
        update.synchronizeClock(from: playing, position: nil, at: later, trackChanged: false)
        precondition(update.currentTime == 24 && update.lastUpdated == later)
        playing = update
        update.isPlaying = true
        let resume = later.addingTimeInterval(9)
        update.synchronizeClock(from: playing, position: nil, at: resume, trackChanged: false)
        precondition(update.currentTime == 24 && update.lastUpdated == resume)
        update.synchronizeClock(from: playing, position: 9, at: resume, trackChanged: false)
        precondition(update.currentTime == 9 && update.lastUpdated == resume)
        update.synchronizeClock(from: playing, position: nil, at: resume, trackChanged: true)
        precondition(update.currentTime == 0)
        print("Playback clock checks passed")
    }
}
