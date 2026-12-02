//
//  PlaybackState.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import Foundation

enum RepeatMode: Int, Codable {
    case off = 1
    case one = 2
    case all = 3
}

struct PlaybackState {
    var bundleIdentifier: String
    var isPlaying: Bool = false
    var title: String = "I'm Handsome"
    var artist: String = "Me"
    var album: String = "Self Love"
    var currentTime: Double = 0
    var duration: Double = 0
    var playbackRate: Double = 1
    var isShuffled: Bool = false
    var repeatMode: RepeatMode = .off
    var lastUpdated: Date = Date.distantPast
    var artwork: Data?
    var volume: Double = 0.5
    var isFavorite: Bool = false

    mutating func synchronizeClock(from previous: PlaybackState, position: Double?, at date: Date, trackChanged: Bool) {
        if let position, position.isFinite, position >= 0 {
            currentTime = position
            lastUpdated = date
        } else if trackChanged {
            currentTime = 0
            lastUpdated = date
        } else if previous.isPlaying != isPlaying || previous.playbackRate != playbackRate {
            let elapsed = previous.isPlaying && previous.lastUpdated != .distantPast
                ? max(0, date.timeIntervalSince(previous.lastUpdated)) * previous.playbackRate : 0
            currentTime = previous.currentTime + elapsed
            lastUpdated = date
        } else {
            currentTime = previous.currentTime
            lastUpdated = previous.lastUpdated
        }
    }

}

extension PlaybackState: Equatable {
    static func == (lhs: PlaybackState, rhs: PlaybackState) -> Bool {
        return lhs.bundleIdentifier == rhs.bundleIdentifier
            && lhs.isPlaying == rhs.isPlaying
            && lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && lhs.album == rhs.album
            && lhs.currentTime == rhs.currentTime
            && lhs.duration == rhs.duration
            && lhs.playbackRate == rhs.playbackRate
            && lhs.volume == rhs.volume
            && lhs.isShuffled == rhs.isShuffled
            && lhs.repeatMode == rhs.repeatMode
            && lhs.artwork == rhs.artwork
            && lhs.isFavorite == rhs.isFavorite
    }
}
