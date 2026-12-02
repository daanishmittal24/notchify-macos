import Foundation

@main
struct FocusChecks {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 10_000)
        var timer = FocusCycle()
        timer.start(at: start)
        precondition(timer.remainingFraction(at: start) == 1)
        precondition(timer.remainingFraction(at: start.addingTimeInterval(750)) == 0.5)
        precondition(timer.remainingFraction(at: start.addingTimeInterval(1501)) == 0)
        timer.pause(at: start.addingTimeInterval(60))
        precondition(timer.remaining(at: start.addingTimeInterval(500)) == 1440)
        timer.start(at: start.addingTimeInterval(500))
        let copy = try JSONDecoder().decode(FocusCycle.self, from: JSONEncoder().encode(timer))
        timer = copy
        precondition(timer.reconcile(at: start.addingTimeInterval(1940)))
        precondition(!timer.reconcile(at: start.addingTimeInterval(1940)))
        for _ in 0..<3 {
            timer.skip()
            timer.start(at: start)
            precondition(timer.reconcile(at: start.addingTimeInterval(1500)))
        }
        precondition(timer.phase == .longBreak && timer.history.count == 4)
        print("Focus checks passed")
    }
}
