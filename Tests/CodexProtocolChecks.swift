import Foundation

// The app's rendering types are unnecessary for the command-line protocol fixture.
enum BuddyMood { case attention, error, thinking, done }

@main
struct CodexProtocolChecks {
    @MainActor
    static func main() throws {
        let client = NotchifyAgents.shared
        let transcript = Pipe()
        client.openFixture(transcript.fileHandleForWriting)
        defer { client.disconnect() }

        try feed([
            "id": 7, "method": "item/commandExecution/requestApproval",
            "params": ["threadId": "work", "command": "example",
                       "availableDecisions": ["accept", ["acceptWithExecpolicyAmendment": [:]], "decline"]]
        ], to: client)
        try feed([
            "id": "7", "method": "item/fileChange/requestApproval", "params": ["threadId": "work"]
        ], to: client)
        precondition(client.cards.count == 2)
        let command = client.cards.values.first { $0.detail == "example" }!
        precondition(command.actions.map(\.title) == ["Allow once", "Deny"])
        try feed([
            "method": "serverRequest/resolved", "params": ["threadId": "work", "requestId": 7]
        ], to: client)
        command.actions[0].perform()
        precondition(client.cards.count == 1)
        let file = client.cards.values.first!
        file.actions.first { $0.title == "Deny" }!.perform()

        try feed([
            "id": "question", "method": "item/tool/requestUserInput",
            "params": ["threadId": "work", "questions": [
                ["id": "first", "question": "First choice?", "options": [["label": "A"]]],
                ["id": "second", "question": "Second choice?", "options": [["label": "B"]]]
            ]]
        ], to: client)
        client.cards.values.first?.actions.first?.perform()
        precondition(client.cards.values.first?.detail == "Second choice?")
        client.cards.values.first?.actions.first?.perform()
        precondition(client.cards.isEmpty)

        client.openThread(resume: nil, directory: "/tmp")
        try feed(["id": 1, "result": ["thread": ["id": "work"], "model": "fixture-model"]], to: client)
        client.prompt("Make a plan", plan: true)
        try feed(["method": "turn/started", "params": ["threadId": "work"]], to: client)
        try feed([
            "method": "item/completed", "params": ["threadId": "work", "item": ["type": "plan", "text": "One step"]]
        ], to: client)
        precondition(client.cards["plan-work"]?.actions.isEmpty == true)
        try feed(["method": "turn/completed", "params": ["threadId": "work", "turn": ["status": "completed"]]], to: client)
        client.cards["plan-work"]?.actions.first?.perform()
        try feed(["method": "turn/started", "params": ["threadId": "work", "turn": ["id": "turn-live"]]], to: client)
        try feed(["method": "item/agentMessage/delta", "params": ["threadId": "work", "turnId": "turn-live", "itemId": "reply", "delta": "Hello "]], to: client)
        try feed(["method": "item/agentMessage/delta", "params": ["threadId": "work", "turnId": "turn-live", "itemId": "reply", "delta": "world"]], to: client)
        precondition(client.cards["codex-work"]?.detail == "Hello world")
        try feed(["method": "turn/completed", "params": ["threadId": "work", "turn": ["status": "completed"]]], to: client)
        precondition(client.cards["codex-work"]?.detail == "Hello world")
        client.loadRecentChats()
        try feed(["id": 4, "result": ["data": [["id": "existing", "name": "Desktop chat"]]]], to: client)
        precondition(client.recentChats.first?.title == "Desktop chat")
        client.showLatestReply(in: "existing")
        try feed(["id": 5, "result": ["data": [["items": [
            ["type": "userMessage", "text": "Ignore me"],
            ["type": "agentMessage", "text": "Existing reply"]
        ]]]]], to: client)
        precondition(client.existingReply == "Existing reply")
        client.disconnect()
        let data = transcript.fileHandleForReading.readDataToEndOfFile()
        let frames = try data.split(separator: 10).map {
            try JSONSerialization.jsonObject(with: Data($0)) as! [String: Any]
        }
        precondition(frames.count == 7)
        precondition(frames[0]["id"] as? String == "7")
        precondition((frames[0]["result"] as? [String: String])?["decision"] == "decline")
        precondition(frames[1]["id"] as? String == "question")
        let result = frames[1]["result"] as! [String: [String: [String: [String]]]]
        precondition(result["answers"]?["first"]?["answers"] == ["A"])
        precondition(result["answers"]?["second"]?["answers"] == ["B"])
        let planned = frames[3]["params"] as! [String: Any]
        let plannedMode = planned["collaborationMode"] as! [String: Any]
        precondition(plannedMode["mode"] as? String == "plan")
        precondition((planned["input"] as? [[String: Any]])?.first?["text_elements"] != nil)
        let approved = frames[4]["params"] as! [String: Any]
        precondition(approved["threadId"] as? String == "work")
        precondition((approved["collaborationMode"] as? [String: Any])?["mode"] as? String == "default")
        print("Codex protocol checks passed")
    }

    @MainActor
    private static func feed(_ object: [String: Any], to client: NotchifyAgents) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(10)
        let split = data.count / 2
        client.receiveFixture(Data(data.prefix(split)))
        client.receiveFixture(Data(data.dropFirst(split)))
    }
}
