import Foundation

// One outstanding request per connection. Ephemeral threads never share turn context.
@MainActor final class Terra: Planner {
    static let model = "gpt-6.1-terra"
    var destination: String { "Codex · GPT-6.1 Terra (cloud)" }
    private let writer = DispatchQueue(label: "org.skyfall.codex.writer")
    private var process: Process?
    private var stdin: FileHandle?
    private var continuation: CheckedContinuation<String, Error>?
    private var request: PlanRequest?
    private var token = UUID()
    private var thread: String?
    private var answer: String?
    private var directory: URL?
    private var serial = 0
    private var expected: Int?
    private var ready = false
    private var disabledServers: Set<String> = []

    nonisolated private static func inventory(_ executable: String) async throws -> Set<String> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "SKYFALL_API_KEY")
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        process.arguments = [
            "--disable", "apps", "--disable", "plugins", "--disable", "hooks", "mcp", "list", "--json",
        ]
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        struct Entry: Decodable { let name: String }
        guard process.terminationStatus == 0,
            let list = try? JSONDecoder().decode([Entry].self, from: data),
            list.allSatisfy({ $0.name.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil })
        else { throw Failure("Cannot isolate Codex tools. Check codex mcp list.") }
        return Set(list.map(\.name))
    }

    static func verifyTools(_ result: JSON, disabled: Set<String>) throws {
        guard let servers = result["data"] as? [JSON],
            result["nextCursor"] == nil || result["nextCursor"] is NSNull,
            servers.allSatisfy({ server in
                guard let name = server["name"] as? String, disabled.contains(name),
                    let tools = server["tools"] as? JSON, tools.isEmpty
                else { return false }
                return (server["runtimeStatus"] as? String ?? "disabled") == "disabled"
            })
        else { throw Failure("Codex has external tools available. No screenshot sent.") }
    }

    func plan(_ request: PlanRequest) async throws -> String {
        try Task.checkCancellation()
        if continuation != nil { close() }
        let id = UUID()
        token = id
        var executable = ""
        if !ready {
            executable = try Self.locate()
            let servers = try await Self.inventory(executable)
            guard token == id else { throw CancellationError() }
            try Task.checkCancellation()
            disabledServers = servers
        }
        self.request = request
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                do {
                    if ready { try startThread() } else { try connect(executable) }
                } catch { close(error) }
            }
        } onCancel: {
            Task { @MainActor in if self.token == id { self.close() } }
        }
    }

    private static func locate() throws -> String {
        let home = NSHomeDirectory()
        let locations = [
            home + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
        ]
        guard let executable = locations.first(where: FileManager.default.isExecutableFile) else {
            throw Failure("Install Codex CLI and sign in with codex login.")
        }
        return executable
    }

    private func connect(_ executable: String) throws {
        let process = Process()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Skyfall-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        directory = folder
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = folder
        let disabled = [
            "shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "computer_use",
            "browser_use", "multi_agent", "image_generation", "view_image", "code_mode",
        ]
        process.arguments =
            [
                "app-server", "--stdio", "-c", "web_search=\"disabled\"",
                "-c", "history.persistence=\"none\"",
            ] + disabled.flatMap { ["--disable", $0] }
            + disabledServers.flatMap { ["-c", "mcp_servers.\($0).enabled=false"] }
        let output = Pipe()
        let input = Pipe()
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "SKYFALL_API_KEY")
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        process.environment = env
        try process.run()
        self.process = process
        stdin = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let bytes = reader.availableData
                if bytes.isEmpty { break }
                buffer.append(bytes)
                if buffer.count > 24_000_000 { break }
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.process === process else { return }
                        do { try self.receive(line) } catch { self.close(error) }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                if self?.process === process {
                    self?.close(Failure("Codex disconnected. Check CLI version and login."))
                }
            }
        }
        try send("initialize", ["clientInfo": ["name": "skyfall", "title": "Skyfall", "version": "1.0.0"]])
    }

    private func send(_ method: String, _ params: JSON, notify: Bool = false, ignore: Bool = false) throws {
        var message: JSON = ["method": method, "params": params]
        if !notify {
            serial += 1
            message["id"] = serial
            if !ignore { expected = serial }
        }
        let data = try JSONSerialization.data(withJSONObject: message) + Data([10])
        guard let stdin else { throw Failure("Codex offline.") }
        writer.async { [weak self] in
            do { try stdin.write(contentsOf: data) } catch {
                DispatchQueue.main.async { [weak self] in
                    if self?.stdin === stdin { self?.close(Failure("Codex write failed.")) }
                }
            }
        }
    }

    private func startThread() throws {
        try send(
            "thread/start",
            [
                "model": Self.model, "modelProvider": "openai", "ephemeral": true,
                "sandbox": "read-only", "approvalPolicy": "never", "baseInstructions": PlanRequest.rules,
                "developerInstructions": PlanRequest.rules, "config": ["model_reasoning_effort": "low"],
            ])
    }

    func receive(_ line: Data) throws {
        let invalid = Failure("Unexpected Codex reply. Check CLI version, login and Terra access.")
        guard let json = try JSONSerialization.jsonObject(with: line) as? JSON else { throw invalid }
        if let method = json["method"] as? String {
            guard json["id"] == nil else { throw Failure("Blocked a Codex tool or approval request.") }
            guard let params = json["params"] as? JSON, let thread, params["threadId"] as? String == thread
            else { return }
            if method == "item/started" || method == "item/completed" {
                guard let item = params["item"] as? JSON, let type = item["type"] as? String,
                    ["userMessage", "agentMessage", "reasoning"].contains(type)
                else {
                    throw Failure("Blocked an unexpected Codex action.")
                }
                if method == "item/completed", type == "agentMessage",
                    (item["phase"] as? String ?? "final_answer") == "final_answer"
                {
                    guard answer == nil, let text = item["text"] as? String else { throw invalid }
                    answer = text
                }
            } else if method == "turn/completed" {
                guard (params["turn"] as? JSON)?["status"] as? String == "completed", let answer else {
                    throw invalid
                }
                try send("thread/unsubscribe", ["threadId": thread], ignore: true)
                self.thread = nil
                self.answer = nil
                continuation?.resume(returning: answer)
                continuation = nil
            }
            return
        }
        guard let id = json["id"] as? Int, id == expected else { return }
        expected = nil
        guard let result = json["result"] as? JSON else { throw invalid }
        if !ready {
            ready = true
            try send("initialized", [:], notify: true)
            try startThread()
        } else if thread == nil {
            guard result["model"] as? String == Self.model, result["modelProvider"] as? String == "openai",
                result["approvalPolicy"] as? String == "never",
                (result["sandbox"] as? JSON)?["type"] as? String == "readOnly",
                let details = result["thread"] as? JSON, details["ephemeral"] as? Bool == true,
                let id = details["id"] as? String
            else { throw invalid }
            thread = id
            try send("mcpServerStatus/list", ["threadId": id, "detail": "toolsAndAuthOnly"])
        } else if let request, let id = thread {
            try Self.verifyTools(result, disabled: disabledServers)
            let input: [JSON] = [
                ["type": "text", "text": request.prompt, "text_elements": []],
                ["type": "image", "url": request.imageURL],
            ]
            try send("turn/start", ["threadId": id, "input": input, "effort": "low"])
            self.request = nil
        } else if result["turn"] == nil {
            throw invalid
        }
    }

    func close(_ error: Error = CancellationError()) {
        ready = false
        thread = nil
        request = nil
        answer = nil
        expected = nil
        try? stdin?.close()
        stdin = nil
        if process?.isRunning == true { process?.terminate() }
        process = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
