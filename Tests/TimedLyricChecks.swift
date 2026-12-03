import Foundation

@main
struct TimedLyricChecks {
    static func main() {
        let metadata = LyricsMetadata(title: "Signal (feat. Lani)", artist: "Mira, Lani")
        precondition(metadata.title == "Signal")
        precondition(metadata.artistQueries == ["Mira, Lani", "Mira"])
        precondition(metadata.matches(title: "Signal", artist: "Mira & Lani"))
        precondition(metadata.matches(title: "Signal (Official Video)", artist: "Mira"))
        precondition(!metadata.matches(title: "Signal (Live)", artist: "Mira"))
        precondition(!metadata.matches(title: "Signal", artist: "Lani"))
        let lyrics = TimedLyric.parse("""
        [ar:Test artist]
        [offset:+100]
        [00:01.5][00:04.50]Hello again
        [00:07.125]<00:07.125>One <00:07.600>two <00:08.000>three<00:08.700>
        [00:09.00]
        """)
        precondition(lyrics.count == 4)
        precondition(abs(lyrics[0].time - 1.6) < 0.0001 && lyrics[0].words.isEmpty)
        precondition(abs(lyrics[1].time - 4.6) < 0.0001 && lyrics[1].text == "Hello again")
        precondition(lyrics[2].text == "One two three")
        precondition(lyrics[2].words.map(\.text) == ["One ", "two ", "three"])
        precondition(abs(lyrics[2].words[2].time - 8.1) < 0.0001)
        precondition(lyrics[3].text.isEmpty, "Timed empty lines clear stale lyrics over instrumental sections")
        precondition(TimedLyric.active(in: lyrics, at: 1) == nil)
        precondition(TimedLyric.active(in: lyrics, at: 7.9)?.text == "One two three")
        precondition(TimedLyric.active(in: lyrics, at: 10)?.text == "")
        print("Timed lyric checks passed")
    }
}
