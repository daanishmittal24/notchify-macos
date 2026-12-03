import Foundation

@main
struct BuddyMotionChecks {
    static func main() {
        let open = BuddyEyeMotion(time: 2, pointerDepth: 0.5, mood: .calm, reduceMotion: false)
        let closing = BuddyEyeMotion(time: 0.08, pointerDepth: 0.5, mood: .calm, reduceMotion: false)
        let closed = BuddyEyeMotion(time: 0.14, pointerDepth: 0.5, mood: .calm, reduceMotion: false)
        let opening = BuddyEyeMotion(time: 0.20, pointerDepth: 0.5, mood: .calm, reduceMotion: false)
        precondition(open.openness == 1 && closed.openness < 0.01)
        precondition((0..<1).contains(closing.openness) && (0..<1).contains(opening.openness))
        let up = BuddyEyeMotion(time: 2, pointerDepth: 0, mood: .thinking, reduceMotion: false)
        let down = BuddyEyeMotion(time: 2, pointerDepth: 1, mood: .thinking, reduceMotion: false)
        precondition(up.verticalOffset < down.verticalOffset)
        precondition(abs(up.verticalOffset) <= 1.2 && abs(down.verticalOffset) <= 1.2)
        let reduced = BuddyEyeMotion(time: 0.14, pointerDepth: 1, mood: .calm, reduceMotion: true)
        precondition(reduced.openness == 1 && reduced.verticalOffset == 0)
        let sleep = BuddyEyeMotion(time: 3, pointerDepth: 1, mood: .napping, reduceMotion: false)
        precondition(sleep.openness == 0 && sleep.verticalOffset == 0)
        let afterBlink = BuddyEyeMotion(time: 0.29, pointerDepth: 0.5, mood: .calm, reduceMotion: false)
        precondition(afterBlink.openness < 1, "Reopening should ease out more slowly than closing")
        precondition(BuddyEyeMotion(time: 0.36, pointerDepth: 0.5, mood: .calm, reduceMotion: false).openness == 1)
        let calm = BuddyPose(.calm)
        let smile = BuddyPose(.greeting)
        var difference = smile - calm
        difference.scale(by: 0.5)
        let halfway = calm + difference
        precondition(halfway.eyeHeight < calm.eyeHeight && halfway.eyeHeight > smile.eyeHeight)
        precondition(halfway.mouthCurve > calm.mouthCurve && halfway.mouthCurve < smile.mouthCurve)
        precondition(BuddyPose(.attention).eyeHeight > calm.eyeHeight)
        precondition(BuddyPose(.listening).mouthOpening > 0 && calm.mouthOpening == 0)
        let music = BuddyPose(.enjoyingMusic)
        precondition(music.eyeHeight > 0 && music.mouthCurve > calm.mouthCurve && music.mouthOpening == 0)
        let musicBlink = BuddyEyeMotion(time: 0.14, pointerDepth: 0.5, mood: .enjoyingMusic, reduceMotion: false)
        let musicOpen = BuddyEyeMotion(time: 0.5, pointerDepth: 0.5, mood: .enjoyingMusic, reduceMotion: false)
        precondition(musicBlink.openness == 0 && musicOpen.openness == 1)
        let musicIdle = BuddyMusicMotion(time: 0, reduceMotion: false)
        let musicNod = BuddyMusicMotion(time: 0.25, reduceMotion: false)
        precondition(musicNod.verticalOffset != musicIdle.verticalOffset)
        precondition(abs(musicNod.verticalOffset) <= 1.5 && abs(musicNod.tilt) <= 7)
        precondition(musicIdle.noteProgress == nil)
        let floatingNote = BuddyMusicMotion(time: 0.96, reduceMotion: false).noteProgress
        precondition(floatingNote.map { (0.5..<0.6).contains($0) } == true)
        let reducedMusic = BuddyMusicMotion(time: 0.25, reduceMotion: true)
        precondition(reducedMusic.verticalOffset == 0 && reducedMusic.tilt == 0 && reducedMusic.noteProgress == nil)
        print("Buddy motion checks passed")
    }
}
