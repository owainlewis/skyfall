import Foundation

/// No model turn. The only RPC that reads business data is a fixed, paginated list of my issues.
enum ConnectedLinear {
    struct Issue: Decodable {
        struct Priority: Decodable { let value: Int }
        let id, title, url, status, statusType: String
        let dueDate: String?
        let priority: Priority?
    }
    struct Page: Decodable {
        let issues: [Issue]
        let hasNextPage: Bool
        let cursor: String?
    }
    static func decode(_ data: Data) throws -> Page {
        let page = try JSONDecoder().decode(Page.self, from: data)
        guard !page.hasNextPage || page.cursor?.isEmpty == false else {
            throw Failure("Incomplete Linear page.")
        }
        return page
    }

    static func read() async throws -> [Issue] {
        let executable = try Terra.locate()
        let deadline = ContinuousClock.now.advanced(by: .seconds(22))
        let servers = try await Terra.inventory(executable, until: deadline)
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = folder
        let off = [
            "plugins", "hooks", "shell_tool", "unified_exec", "multi_agent", "computer_use",
            "browser_use", "memories", "image_generation", "view_image",
        ]
        process.arguments =
            [
                "app-server", "--stdio", "--enable", "apps", "-c", "history.persistence=\"none\"",
                "-c", "web_search=\"disabled\"",
            ]
            + off.flatMap { ["--disable", $0] }
            + servers.map { "mcp_servers.\($0).enabled=false" }.flatMap { ["-c", $0] }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        process.environment = env
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }
        do {
            let failure = Failure("Connect Linear in Codex or add a personal key in Briefing settings.")
            var buffer = Data()
            func call(_ id: Int?, _ method: String, _ params: JSON) throws -> JSON {
                try Task.checkCancellation()
                var request: JSON = ["method": method, "params": params]
                request["id"] = id
                try input.fileHandleForWriting.write(
                    contentsOf: JSONSerialization.data(withJSONObject: request) + Data([10]))
                guard let id else { return [:] }
                while true {
                    try Task.checkCancellation()
                    if let end = buffer.firstIndex(of: 10) {
                        let data = Data(buffer[..<end])
                        buffer.removeSubrange(...end)
                        guard let reply = try JSONSerialization.jsonObject(with: data) as? JSON else {
                            throw failure
                        }
                        guard reply["id"] != nil else { continue }
                        guard reply["method"] == nil, reply["id"] as? Int == id,
                            let result = reply["result"] as? JSON
                        else { throw failure }
                        return result
                    }
                    let packet = try CodexPipe.read(output.fileHandleForReading, until: deadline)
                    guard !packet.isEmpty, buffer.count + packet.count < 4_000_000 else { throw failure }
                    buffer.append(packet)
                }
            }
            _ = try call(
                1, "initialize",
                [
                    "clientInfo": ["name": "skyfall", "version": "1.0.0"],
                    "capabilities": ["experimentalApi": true],
                ])
            _ = try call(nil, "initialized", [:])
            let result = try call(
                2, "thread/start",
                [
                    "sandbox": "read-only", "ephemeral": true,
                    "approvalPolicy": "on-request", "cwd": folder.path,
                ])
            guard let thread = result["thread"] as? JSON, thread["ephemeral"] as? Bool == true,
                (result["sandbox"] as? JSON)?["type"] as? String == "readOnly",
                let threadID = thread["id"] as? String
            else { throw failure }
            var issues = [Issue]()
            var args: JSON = [
                "assignee": "me", "limit": 200, "includeArchived": false,
                "fields": ["title", "url", "status", "statusType", "dueDate", "priority"],
            ]
            for pageID in 3...12 {
                let response = try call(
                    pageID, "mcpServer/tool/call",
                    [
                        "threadId": threadID, "server": "codex_apps",
                        "tool": "linear.list_issues", "arguments": args,
                    ])
                guard response["isError"] as? Bool == false,
                    let items = response["content"] as? [JSON],
                    let text = items.first?["text"] as? String
                else { throw failure }
                let page = try decode(Data(text.utf8))
                issues += page.issues
                if !page.hasNextPage { return issues }
                args["cursor"] = page.cursor
            }
            throw Failure("Too many issues. Add a personal key to filter in Linear.")
        }
    }
}
