import AppKit
import Combine
import Foundation
import UserNotifications

@MainActor
final class NotchifyAgents: ObservableObject {
    static let shared = NotchifyAgents()

    struct Action: Identifiable {
        let id = UUID()
        let title: String
        let perform: () -> Void
    }

    struct Card: Identifiable {
        let id: String
        let provider: String
        let session: String
        let title: String
        let detail: String
        let mood: BuddyMood
        var actions: [Action] = []
        let updatedAt = Date()
    }

    @Published private(set) var cards: [String: Card] = [:]
    struct RecentChat: Identifiable {
        let id: String
        let title: String
    }

    @Published private(set) var recentChats: [RecentChat] = []
    @Published private(set) var existingReply: String?
    @Published private(set) var previewStatus: String?
    @Published private(set) var codexRunning = false
    @Published private(set) var message: String?
    @Published private(set) var thread: String?
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var partial = Data()
    private var nextID = 0
    private var callbacks: [Int: ([String: Any]) -> Void] = [:]
    private var requestThreads: [String: String] = [:]
    private var threadModels: [String: String] = [:]
    private var fileChanges: [String: [String: String]] = [:]
    private var finalMessages: [String: String] = [:]
    private var streamingItemIDs: [String: String] = [:]
    private var loadingPreview: Set<String> = []
    private var previewedThread: String?
    private var turnThreads: Set<String> = []
    private var hookTimer: Timer?
    private var hookFiles: [String: URL] = [:]

    private var hookDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Notchify/Claude", isDirectory: true)
    }

    var mood: BuddyMood? {
        for state in [BuddyMood.attention, .error, .thinking, .done] {
            if cards.values.contains(where: {
                $0.mood == state && (state != .done || Date().timeIntervalSince($0.updatedAt) < 12)
            }) { return state }
        }
        return nil
    }

    private init() {
        if UserDefaults.standard.bool(forKey: "notchify.claudeEnabled") { startHooks() }
    }

    private func add(_ card: Card, alert: Bool = false) {
        if alert, cards[card.id] == nil, Bundle.main.bundleIdentifier != nil,
           UserDefaults.standard.object(forKey: "notchify.agentAlerts") as? Bool != false {
            let content = UNMutableNotificationContent()
            content.title = "\(card.provider): \(card.title)"
            UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: card.id, content: content, trigger: nil
            ))
        }
        cards[card.id] = card
    }

    func connectCodex() {
        guard process == nil else { return }
        let candidates = [
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            NSHomeDirectory() + "/.local/bin/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        ]
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map { String($0) + "/codex" }
        guard let binary = (inherited + candidates).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            message = "Install the Codex CLI to connect."
            return
        }
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server", "--listen", "stdio://"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let generation = UUID()
        connection = generation
        stdout.fileHandleForReading.readabilityHandler = { [weak self] reader in
            let data = reader.availableData
            DispatchQueue.main.async {
                guard let self, self.connection == generation else { return }
                if data.isEmpty { self.disconnect() } else { self.receive(data) }
            }
        }
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                if self?.connection == generation { self?.disconnect() }
            }
        }
        do {
            try process.run()
            self.process = process
            input = stdin.fileHandleForWriting
            output = stdout.fileHandleForReading
            message = "Connecting to Codex…"
            call("initialize", ["clientInfo": ["name": "notchify", "version": "0.1.0"],
                                "capabilities": ["experimentalApi": true]]) { [weak self] result in
                guard let self else { return }
                if result["error"] != nil {
                    let failure = self.message
                    self.disconnect()
                    self.message = failure ?? "Codex could not initialize"
                    return
                }
                self.send(["method": "initialized"])
                guard self.connection == generation else { return }
                self.codexRunning = true
                self.message = "Codex connected"
                self.loadRecentChats()
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.connection == generation, !self.codexRunning else { return }
                self.disconnect()
                self.message = "Codex did not complete its startup handshake."
            }
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            message = error.localizedDescription
        }
    }

    private var connection: UUID?

    func disconnect() {
        connection = nil
        output?.readabilityHandler = nil
        output = nil
        try? input?.close()
        input = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
        partial.removeAll()
        callbacks.removeAll()
        requestThreads.removeAll()
        threadModels.removeAll()
        fileChanges.removeAll()
        finalMessages.removeAll()
        streamingItemIDs.removeAll()
        loadingPreview.removeAll()
        previewedThread = nil
        recentChats.removeAll()
        existingReply = nil
        previewStatus = nil
        turnThreads.removeAll()
        cards = cards.filter { $0.value.provider != "Codex" }
        thread = nil
        codexRunning = false
        message = "Codex disconnected"
    }

    func loadRecentChats() {
        guard codexRunning else { return }
        call("thread/list", ["limit": 25, "sourceKinds": ["cli", "vscode", "appServer", "unknown"],
                             "useStateDbOnly": true]) { [weak self] result in
            guard let self, let payload = result["result"] as? [String: Any],
                  let data = payload["data"] as? [[String: Any]] else { return }
            self.recentChats = data.compactMap { entry in
                guard let id = entry["id"] as? String else { return nil }
                let title = [entry["name"], entry["preview"]].compactMap { $0 as? String }
                    .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                return RecentChat(id: id, title: title.map { String($0.prefix(90)) } ?? "Untitled Codex chat")
            }
        }
    }

    func clearReplyPreview() {
        previewedThread = nil
        existingReply = nil
        previewStatus = nil
    }

    func showLatestReply(in id: String) {
        guard codexRunning else { return }
        if previewedThread != id {
            previewedThread = id
            existingReply = nil
            previewStatus = "Loading reply…"
        }
        guard loadingPreview.insert(id).inserted else { return }
        call("thread/turns/list", ["threadId": id, "limit": 5, "sortDirection": "desc",
                                  "itemsView": "full"], reportError: false) { [weak self] result in
            guard let self else { return }
            if let payload = result["result"] as? [String: Any], let turns = payload["data"] as? [[String: Any]] {
                self.finishReplyPreview(id, turns: turns)
            } else {
                self.call("thread/read", ["threadId": id, "includeTurns": true], reportError: false) { [weak self] result in
                    let payload = result["result"] as? [String: Any]
                    let thread = payload?["thread"] as? [String: Any]
                    let turns = (thread?["turns"] as? [[String: Any]]).map { Array($0.suffix(5).reversed()) }
                    self?.finishReplyPreview(id, turns: turns)
                }
            }
        }
    }

    private func finishReplyPreview(_ id: String, turns: [[String: Any]]?) {
        loadingPreview.remove(id)
        guard previewedThread == id else { return }
        guard let turns else {
            previewStatus = "Codex could not read this chat."
            return
        }
        let reply = turns.lazy.compactMap { turn in
            (turn["items"] as? [[String: Any]])?.reversed().lazy.compactMap { item -> String? in
                guard item["type"] as? String == "agentMessage", let text = item["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return text
            }.first
        }.first
        if reply != existingReply { existingReply = reply }
        previewStatus = reply == nil ? "No saved assistant reply yet." : nil
    }

    func openThread(resume id: String?, directory: String) {
        guard codexRunning else { return }
        var params: [String: Any] = ["cwd": directory, "approvalPolicy": "on-request"]
        if let id, !id.isEmpty { params["threadId"] = id }
        call(params["threadId"] == nil ? "thread/start" : "thread/resume", params) { [weak self] result in
            guard let self,
                  let response = result["result"] as? [String: Any],
                  let info = response["thread"] as? [String: Any],
                  let id = info["id"] as? String else { return }
            self.threadModels[id] = response["model"] as? String
            self.thread = id
        }
    }

    func prompt(_ text: String, in session: String? = nil, plan: Bool = false) {
        guard let id = session ?? thread,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !turnThreads.contains(id) else { return }
        if plan, threadModels[id] == nil {
            message = "Codex did not report a model for Plan mode."
            return
        }
        var params: [String: Any] = [
            "threadId": id,
            "input": [["type": "text", "text": text, "text_elements": []]]
        ]
        if let model = threadModels[id] {
            params["collaborationMode"] = [
                "mode": plan ? "plan" : "default",
                "settings": ["model": model, "reasoning_effort": NSNull(), "developer_instructions": NSNull()]
            ]
        }
        turnThreads.insert(id)
        call("turn/start", params) { [weak self] result in
            if result["error"] != nil { self?.turnThreads.remove(id) }
        }
    }

    private func call(_ method: String, _ params: [String: Any], reportError: Bool = true, completion: @escaping ([String: Any]) -> Void) {
        nextID += 1
        callbacks[nextID] = { [weak self] response in
            if reportError, let error = response["error"] as? [String: Any] {
                self?.message = error["message"] as? String
            }
            completion(response)
        }
        send(["id": nextID, "method": method, "params": params])
    }

    private func send(_ object: [String: Any]) {
        guard let input, var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(10)
        do { try input.write(contentsOf: data) } catch { disconnect() }
    }

    private func receive(_ data: Data) {
        partial.append(data)
        while let newline = partial.firstIndex(of: 10) {
            let line = Data(partial[..<newline])
            partial.removeSubrange(...newline)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                handle(object)
            }
        }
    }

    private func handle(_ object: [String: Any]) {
        guard let method = object["method"] as? String else {
            if let id = object["id"] as? Int { callbacks.removeValue(forKey: id)?(object) }
            return
        }
        let params = object["params"] as? [String: Any] ?? [:]
        let session = params["threadId"] as? String ?? "Codex"
        if let id = object["id"], let key = requestKey(id) {
            guard requestThreads[key] == nil else { return }
            requestThreads[key] = session
            handleRequest(id, method: method, params: params, session: session, key: key)
            return
        }
        switch method {
        case "serverRequest/resolved":
            if let id = params["requestId"], let key = requestKey(id) {
                cards.removeValue(forKey: key)
                requestThreads.removeValue(forKey: key)
            }
        case "turn/started":
            turnThreads.insert(session)
            finalMessages.removeValue(forKey: session)
            streamingItemIDs.removeValue(forKey: session)
            fileChanges.removeValue(forKey: session)
            cards.removeValue(forKey: "plan-\(session)")
            add(Card(id: "codex-\(session)", provider: "Codex", session: session, title: "Working", detail: "", mood: .thinking))
        case "item/agentMessage/delta":
            guard let item = params["itemId"] as? String,
                  let delta = params["delta"] as? String, !delta.isEmpty,
                  turnThreads.contains(session) else { return }
            if streamingItemIDs[session] != item {
                streamingItemIDs[session] = item
                finalMessages[session] = ""
            }
            finalMessages[session, default: ""].append(delta)
            add(Card(id: "codex-\(session)", provider: "Codex", session: session,
                     title: "Replying", detail: finalMessages[session] ?? "", mood: .thinking))
        case "turn/completed":
            turnThreads.remove(session)
            streamingItemIDs.removeValue(forKey: session)
            fileChanges.removeValue(forKey: session)
            let obsolete = requestThreads.filter { $0.value == session }.keys
            for key in obsolete { cards.removeValue(forKey: key); requestThreads.removeValue(forKey: key) }
            let turn = params["turn"] as? [String: Any]
            let status = turn?["status"] as? String
            let detail = (turn?["error"] as? [String: Any])?["message"] as? String
                ?? finalMessages[session] ?? ""
            finalMessages.removeValue(forKey: session)
            let planID = "plan-\(session)"
            if let draft = cards[planID] {
                cards.removeValue(forKey: planID)
                if status == "completed" {
                    add(Card(id: planID, provider: "Codex", session: session, title: "Review plan",
                             detail: draft.detail, mood: .attention,
                             actions: [Action(title: "Approve plan") { [weak self] in
                                 self?.prompt("I approve this plan. Please implement it.", in: session)
                             }]), alert: true)
                }
            }
            add(Card(id: "codex-\(session)", provider: "Codex", session: session,
                     title: status == "failed" ? "Failed" : status == "interrupted" ? "Interrupted" : "Turn complete",
                     detail: detail, mood: status == "failed" ? .error : .done))
        case "item/started":
            guard let item = params["item"] as? [String: Any],
                  item["type"] as? String == "fileChange",
                  let id = item["id"] as? String else { return }
            let changes = (item["changes"] as? [[String: Any]] ?? []).compactMap { change -> String? in
                guard let path = change["path"] as? String else { return nil }
                return [path, change["diff"] as? String].compactMap { $0 }.joined(separator: "\n")
            }
            fileChanges[session, default: [:]][id] = changes.joined(separator: "\n\n")
        case "item/completed":
            guard let item = params["item"] as? [String: Any],
                  let type = item["type"] as? String, let text = item["text"] as? String else { return }
            if type == "plan" {
                add(Card(id: "plan-\(session)", provider: "Codex", session: session, title: "Draft plan",
                         detail: text, mood: .thinking))
            } else if type == "agentMessage", !text.isEmpty {
                streamingItemIDs[session] = item["id"] as? String
                finalMessages[session] = text
                add(Card(id: "codex-\(session)", provider: "Codex", session: session,
                         title: "Replying", detail: text, mood: .thinking))
            }
        case "turn/plan/updated":
            let items = (params["plan"] as? [[String: Any]] ?? []).compactMap { $0["step"] as? String }
            let detail = items.map { "• " + $0 }.joined(separator: "\n")
            if finalMessages[session]?.isEmpty != false {
                add(Card(id: "codex-\(session)", provider: "Codex", session: session, title: "Working", detail: detail, mood: .thinking))
            }
        default: break
        }
    }

    private func requestKey(_ id: Any) -> String? {
        guard id is String || id is Int,
              let bytes = try? JSONSerialization.data(withJSONObject: id, options: [.fragmentsAllowed]) else { return nil }
        return "codex-request-" + String(decoding: bytes, as: UTF8.self)
    }

    private func handleRequest(_ id: Any, method: String, params: [String: Any], session: String, key: String) {
        let generation = connection
        let reply: ([String: Any]) -> Void = { [weak self] result in
            guard let self, self.connection == generation,
                  self.requestThreads.removeValue(forKey: key) != nil else { return }
            self.cards.removeValue(forKey: key)
            self.send(["id": id, "result": result])
        }
        var title = "Approval requested"
        var actions: [Action] = []
        var detail = [params["command"], params["reason"], params["cwd"], params["grantRoot"]]
            .compactMap { $0 as? String }.joined(separator: "\n")
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            if let itemID = params["itemId"] as? String, let changes = fileChanges[session]?[itemID], !changes.isEmpty {
                detail = [detail, changes].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            if let network = params["networkApprovalContext"] as? [String: Any], let host = network["host"] as? String {
                detail = [detail, "Network host: " + host].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            let decisions = (params["availableDecisions"] as? [Any])?.compactMap { $0 as? String }
                ?? ["accept", "decline", "cancel"]
            actions = [("Allow once", "accept"), ("Deny", "decline"), ("Cancel", "cancel")]
                .filter { decisions.contains($0.1) }
                .map { label, value in Action(title: label) { reply(["decision": value]) } }
        case "item/tool/requestUserInput":
            title = "Answer Codex"
            let questions = params["questions"] as? [[String: Any]] ?? []
            guard !questions.isEmpty, questions.allSatisfy({ question in
                guard question["isSecret"] as? Bool != true,
                      let options = question["options"] as? [[String: Any]], !options.isEmpty else { return false }
                return options.allSatisfy { $0["label"] is String }
            }) else {
                requestThreads.removeValue(forKey: key)
                send(["id": id, "error": ["code": -32602, "message": "Notchify supports multiple-choice questions with visible options"]])
                message = "Codex asked a question requiring an unsupported answer format."
                return
            }
            actions = questionActions(questions, answers: [:], key: key) { choices in
                reply(["answers": choices.mapValues { ["answers": [$0]] }])
            }
            detail = questions.first?["question"] as? String ?? ""
        case "item/permissions/requestApproval":
            actions = [Action(title: "Allow for this turn") { reply(["permissions": params["permissions"] ?? [:], "scope": "turn"]) },
                       Action(title: "Deny") { reply(["permissions": [:], "scope": "turn"]) }]
            if let permissions = params["permissions"], let data = try? JSONSerialization.data(withJSONObject: permissions, options: [.prettyPrinted]) {
                detail = [detail, String(decoding: data, as: UTF8.self)].filter { !$0.isEmpty }.joined(separator: "\n")
            }
        default:
            requestThreads.removeValue(forKey: key)
            send(["id": id, "error": ["code": -32601, "message": "Unsupported request"]])
            return
        }
        add(Card(id: key, provider: "Codex", session: session, title: title, detail: detail, mood: .attention, actions: actions), alert: true)
    }

    private func questionActions(_ questions: [[String: Any]], answers: [String: String], key: String,
                                 complete: @escaping ([String: String]) -> Void) -> [Action] {
        guard let question = questions.first,
              let id = question["id"] as? String ?? question["question"] as? String,
              let options = question["options"] as? [[String: Any]],
              question["multiSelect"] as? Bool != true else { return [] }
        return options.compactMap { option in
            guard let label = option["label"] as? String else { return nil }
            return Action(title: label) { [weak self] in
                guard let self, var card = self.cards[key] else { return }
                var next = answers
                next[id] = label
                let remaining = Array(questions.dropFirst())
                if remaining.isEmpty {
                    complete(next)
                } else {
                    card = Card(id: key, provider: card.provider, session: card.session, title: card.title,
                                detail: remaining.first?["question"] as? String ?? "", mood: .attention,
                                actions: self.questionActions(remaining, answers: next, key: key, complete: complete))
                    self.add(card)
                }
            }
        }
    }

    func requestPlanChanges(_ text: String, in session: String) {
        guard cards["plan-\(session)"]?.mood == .attention,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        prompt("Please revise the plan with these changes: " + text, in: session, plan: true)
    }

    func enableClaude() {
        do {
            try startHookSetup()
            UserDefaults.standard.set(true, forKey: "notchify.claudeEnabled")
            startHooks()
            message = "Claude hooks enabled. Open or restart a Claude Code session."
        } catch {
            message = "Claude setup: \(error.localizedDescription)"
        }
    }

    private func startHooks() {
        guard hookTimer == nil else { return }
        pollHooks()
        hookTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollHooks() }
        }
    }

    private func startHookSetup() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: hookDirectory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        let helper = hookDirectory.appendingPathComponent("notchify-hook.py")
        try Self.hookScript.write(to: helper, atomically: true, encoding: .utf8)
        let config = manager.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        try manager.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        var settings: [String: Any] = [:]
        if manager.fileExists(atPath: config.path) {
            let bytes = try Data(contentsOf: config)
            guard let existing = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            settings = existing
            let backup = config.appendingPathExtension("notchify-backup")
            if !manager.fileExists(atPath: backup.path) { try bytes.write(to: backup, options: .withoutOverwriting) }
        }
        let escaped = helper.path.replacingOccurrences(of: "'", with: "'\\''")
        let command = "/usr/bin/python3 '\(escaped)'"
        guard settings["hooks"] == nil || settings["hooks"] is [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in ["UserPromptSubmit", "PermissionRequest", "PreToolUse", "Stop", "SessionEnd"] {
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var entries = hooks[event] as? [[String: Any]] ?? []
            let exists = entries.contains { entry in
                (entry["hooks"] as? [[String: Any]])?.contains { $0["command"] as? String == command } == true
            }
            if exists { continue }
            var entry: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": 45]]]
            if event == "PreToolUse" { entry["matcher"] = "AskUserQuestion" }
            entries.append(entry)
            hooks[event] = entries
        }
        settings["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]).write(to: config, options: .atomic)
    }

    private func pollHooks() {
        let manager = FileManager.default
        try? Data().write(to: hookDirectory.appendingPathComponent("heartbeat"), options: .atomic)
        let urls = (try? manager.contentsOfDirectory(at: hookDirectory, includingPropertiesForKeys: nil)) ?? []
        let active = Set(urls.filter { $0.pathExtension == "request" })
        for (key, url) in hookFiles where !active.contains(url) {
            hookFiles.removeValue(forKey: key)
            cards.removeValue(forKey: key)
        }
        for url in active {
            let key = url.deletingPathExtension().lastPathComponent
            guard hookFiles[key] == nil, let data = try? Data(contentsOf: url),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let kind = event["hook_event_name"] as? String,
                  let session = event["session_id"] as? String else { continue }
            let statusID = "claude-\(session)"
            switch kind {
            case "UserPromptSubmit", "Stop", "SessionEnd":
                if kind == "SessionEnd" { cards.removeValue(forKey: statusID) }
                else {
                    add(Card(id: statusID, provider: "Claude Code", session: session,
                             title: kind == "Stop" ? "Turn complete" : "Working", detail: "",
                             mood: kind == "Stop" ? .done : .thinking))
                }
                try? manager.removeItem(at: url)
            case "PermissionRequest", "PreToolUse":
                hookFiles[key] = url
                let tool = event["tool_name"] as? String ?? "Tool"
                let input = event["tool_input"] as? [String: Any] ?? [:]
                let reply: ([String: Any]) -> Void = { [weak self] decision in
                    guard let self, self.hookFiles[key] == url, manager.fileExists(atPath: url.path),
                          let value = try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": decision]) else { return }
                    do {
                        try value.write(to: url.deletingPathExtension().appendingPathExtension("response"), options: .atomic)
                        self.cards.removeValue(forKey: key)
                    } catch {
                        self.message = error.localizedDescription
                    }
                }
                var actions: [Action] = []
                var detail = ""
                if let data = try? JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted]) {
                    detail = String(decoding: data, as: UTF8.self)
                }
                if kind == "PreToolUse", tool == "AskUserQuestion" {
                    let questions = input["questions"] as? [[String: Any]] ?? []
                    detail = questions.first?["question"] as? String ?? ""
                    if !questions.contains(where: { $0["multiSelect"] as? Bool == true }) {
                        actions = questionActions(questions, answers: [:], key: key) { answers in
                            var updated = input
                            updated["answers"] = answers
                            reply(["hookEventName": kind, "permissionDecision": "allow", "updatedInput": updated])
                        }
                    }
                } else if kind == "PreToolUse" {
                    try? manager.removeItem(at: url)
                    continue
                } else if tool == "AskUserQuestion" {
                    // The native prompt owns unsupported or unanswered questions.
                    try? manager.removeItem(at: url)
                    continue
                } else {
                    if tool == "ExitPlanMode", let plan = input["plan"] as? String { detail = plan }
                    actions = [("Allow once", "allow"), ("Deny", "deny")].map { label, value in
                        Action(title: tool == "ExitPlanMode" && value == "allow" ? "Approve plan" : label) {
                            var decision: [String: Any] = ["behavior": value]
                            if tool == "ExitPlanMode", value == "allow" {
                                decision["updatedInput"] = input
                            }
                            reply(["hookEventName": kind, "decision": decision])
                        }
                    }
                }
                add(Card(id: key, provider: "Claude Code", session: session, title: tool, detail: detail,
                         mood: .attention, actions: actions), alert: true)
            default: try? manager.removeItem(at: url)
            }
        }
    }

    private static let hookScript = """
    import json, os, pathlib, sys, time, uuid

    try:
        event = json.load(sys.stdin)
        folder = pathlib.Path(__file__).parent
        heartbeat = folder / 'heartbeat'
        if time.time() - heartbeat.stat().st_mtime > 3:
            sys.exit(0)
        kind = event.get('hook_event_name')
        tool = event.get('tool_name')
        if (kind == 'PreToolUse' and tool != 'AskUserQuestion') or (kind == 'PermissionRequest' and tool == 'AskUserQuestion'):
            sys.exit(0)
        fields = ('hook_event_name', 'session_id', 'tool_name', 'tool_input')
        event = {key: event[key] for key in fields if key in event}
        stem = str(uuid.uuid4())
        request = folder / (stem + '.request')
        temp = folder / (stem + '.tmp')
        response = folder / (stem + '.response')
        os.umask(0o077)
        temp.write_text(json.dumps(event))
        temp.replace(request)
        if kind in ('PermissionRequest', 'PreToolUse'):
            try:
                until = time.monotonic() + 40
                while time.monotonic() < until and request.exists():
                    if time.time() - heartbeat.stat().st_mtime > 3:
                        break
                    if response.exists():
                        print(response.read_text())
                        break
                    time.sleep(0.15)
            finally:
                request.unlink(missing_ok=True)
                response.unlink(missing_ok=True)
    except (OSError, ValueError):
        pass
    """
}

#if NOTCHIFY_PROTOCOL_TESTS
extension NotchifyAgents {
    func openFixture(_ output: FileHandle) {
        connection = UUID()
        input = output
        codexRunning = true
    }

    func receiveFixture(_ data: Data) {
        receive(data)
    }
}
#endif
