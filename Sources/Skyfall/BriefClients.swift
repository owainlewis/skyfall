import Foundation

private final class NoBriefRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct BriefClients {
    typealias Transport = (URLRequest) async throws -> Data
    let send: Transport

    typealias LinearReader = () async throws -> [ConnectedLinear.Issue]
    let connectedLinear: LinearReader?
    init(connectedLinear: LinearReader? = nil, send: @escaping Transport = BriefClients.fetch) {
        self.connectedLinear = connectedLinear
        self.send = send
    }

    static func fetch(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoBriefRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401, 403: throw Failure("Access denied. Check the key and permissions.")
        case 429: throw Failure("Rate limited. Try again later.")
        default: throw Failure("Service unavailable. Try again.")
        }
        guard data.count <= 2_000_000 else { throw Failure("Response too large.") }
        return data
    }

    func run(
        _ rules: BriefRules, keys: [BriefSource: String] = [:], now: Date = Date(),
        lookup: ((BriefSource) async throws -> String?)? = nil
    ) async throws
        -> MorningBrief
    {
        let days = BriefDays(now)
        let rows = try await withThrowingTaskGroup(of: BriefRow.self) { group in
            for source in rules.sources {
                group.addTask {
                    try Task.checkCancellation()
                    do {
                        let credential = if let lookup { try await lookup(source) } else { keys[source] }
                        try Task.checkCancellation()
                        if source == .linear, credential == nil, let connectedLinear {
                            let issues = try await connectedLinear().filter {
                                ($0.id.hasPrefix("GRA-") || $0.id.hasPrefix("ENG-"))
                                    && !["completed", "canceled", "duplicate"].contains($0.statusType)
                            }.map {
                                LinearResponse.Issue(
                                    identifier: $0.id, title: $0.title, url: $0.url,
                                    state: .init(name: $0.status), dueDate: $0.dueDate,
                                    priority: $0.priority?.value ?? 0)
                            }
                            return try commitments(issues, days, rules)
                        }
                        guard let key = credential, Commands.safe(key, limit: 2048) else {
                            throw Failure("Connect in Briefing settings.")
                        }
                        switch source {
                        case .airtime: return try await airtime(key, days, rules)
                        case .linear: return try await linear(key, days, rules)
                        case .posthog: return try await posthog(key, days, rules)
                        }
                    } catch {
                        try Task.checkCancellation()
                        let reason = (error as? Failure)?.message ?? "Couldn’t verify current data."
                        return BriefRow(id: source, text: reason, url: nil, problem: true)
                    }
                }
            }
            var results: [BriefSource: BriefRow] = [:]
            for try await row in group { results[row.id] = row }
            return rules.sources.compactMap { results[$0] }
        }
        try Task.checkCancellation()
        var spoken = rows.filter { !$0.problem && $0.id != .posthog }
        if !rules.contentFirst { spoken.sort { $0.id == .linear && $1.id != .linear } }
        var parts = spoken.map(\.text)
        let missing = rows.filter(\.problem).map { $0.id.rawValue }
        if !missing.isEmpty { parts.append("I couldn’t check " + missing.joined(separator: ", ") + ".") }
        if parts.isEmpty { parts = ["Your metrics are in the panel."] }
        return MorningBrief(name: rules.name, summary: parts.joined(separator: " "), rows: rows)
    }

    private func post(_ url: URL, key: String, body: JSON) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            url.host == "useairtime.com" ? "application/json, text/event-stream" : "application/json",
            forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "Authorization")
        try Task.checkCancellation()
        return try await send(request)
    }

    private func mcp<T: Decodable>(_ name: String, _ args: JSON, key: String) async throws -> T {
        let data = try await post(
            URL(string: "https://useairtime.com/mcp")!, key: "Bearer " + key,
            body: [
                "jsonrpc": "2.0", "id": 1, "method": "tools/call",
                "params": ["name": name, "arguments": args] as JSON,
            ])
        let payload: Data
        if let raw = String(data: data, encoding: .utf8), raw.hasPrefix("event:") || raw.hasPrefix("data:") {
            let events = raw.components(separatedBy: .newlines).filter { $0.hasPrefix("data:") }
            guard events.count == 1 else { throw Failure("Ambiguous Airtime response.") }
            payload = Data(events[0].dropFirst(5).utf8)
        } else {
            payload = data
        }
        guard let envelope = try JSONSerialization.jsonObject(with: payload) as? JSON,
            envelope["error"] == nil, let result = envelope["result"] as? JSON,
            result["isError"] as? Bool != true, let content = result["content"] as? [JSON],
            let raw = content.first?["text"] as? String
        else { throw Failure("Couldn’t read the Airtime schedule.") }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: Data(raw.utf8))
    }

    private struct Item: Decodable {
        let id, title, status: String
        let platform, date, format: String?
    }
    private struct Day: Decodable {
        let date: String
        let posts: [Item]
        let openSlots: [String]
    }
    private struct Week: Decodable { let days: [Day] }
    private struct Writing: Decodable {
        let total: Int
        let items: [Item]
    }

    private func airtime(_ key: String, _ dates: BriefDays, _ rules: BriefRules) async throws -> BriefRow {
        async let week: Week = mcp("get_week", ["week_of": dates.today], key: key)
        async let drafts: Writing = mcp("list_items", ["status": "Writing", "limit": 200], key: key)
        let (schedule, writing) = try await (week, drafts)
        let calendar = URL(string: "https://useairtime.com/calendar")!
        guard let today = schedule.days.first(where: { $0.date == dates.today }),
            writing.total == writing.items.count
        else { throw Failure("Incomplete schedule or writing list.") }
        let upcoming = schedule.days.filter { $0.date > dates.today }.sorted { $0.date < $1.date }
        let slots = today.openSlots + upcoming.flatMap(\.openSlots)
        let channels = ["youtube", "instagram", "linkedin", "x", "substack", "email"]
        let unfinished: (Item) -> Bool = { !["Ready", "Published"].contains($0.status) }
        func rank(_ item: Item) -> Int {
            if let platform = item.platform, let position = slots.firstIndex(of: platform) { return position }
            return slots.count + (rules.preferVideo && item.platform == "youtube" ? 0 : 1)
        }
        let writingNow = writing.items.filter { $0.status == "Writing" && ($0.date ?? "") <= dates.today }
        let candidate =
            today.posts.first(where: unfinished)
            ?? writingNow.min(by: { rank($0) < rank($1) })
            ?? upcoming.flatMap(\.posts).first(where: unfinished)
        guard let item = candidate else {
            let slot = slots.first(where: channels.contains)
            return BriefRow(
                id: .airtime,
                text: slot.map { "Plan a piece for the open \($0) slot." }
                    ?? "No unfinished piece found this week.", url: calendar)
        }
        guard Commands.safe(item.title, limit: 1000), ComputerUse.validID(item.id) else {
            throw Failure("Check the Airtime board.")
        }
        let url: URL
        if let channel = item.platform, channels.contains(channel), channel != "x" {
            url = URL(string: "https://useairtime.com/\(channel == "email" ? "emails" : channel)/\(item.id)")!
        } else {
            url = calendar
        }
        let extra = item.format?.lowercased() == "reel" ? " Check the reel resources before posting." : ""
        return BriefRow(id: .airtime, text: "Finish \(item.title.prefix(110)) today." + extra, url: url)
    }

    private struct LinearResponse: Decodable {
        struct State: Decodable { let name: String }
        struct Issue: Decodable {
            let identifier, title, url: String
            let state: State
            let dueDate: String?
            let priority: Int
        }
        struct Page: Decodable { let hasNextPage: Bool }
        struct Issues: Decodable {
            let nodes: [Issue]
            let pageInfo: Page
        }
        struct Payload: Decodable { let issues: Issues }
        let data: Payload
    }

    private func linear(_ key: String, _ dates: BriefDays, _ rules: BriefRules) async throws -> BriefRow {
        let query = """
            query Morning($today: TimelessDateOrDuration!) {
              issues(first: 100, filter: {
                team: { key: { in: ["GRA","ENG"] } }
                assignee: { isMe: { eq: true } }
                state: { type: { nin: ["completed","canceled","duplicate"] } }
                or: [
                  { dueDate: { lte: $today } }
                  { team: { key: { eq: "GRA" } }, state: { name: { eq: "Review / Waiting" } } }
                  { priority: { eq: 1 } }
                ]
              }) {
                nodes { identifier title url priority dueDate state { name } }
                pageInfo { hasNextPage }
              }
            }
            """
        let data = try await post(
            URL(string: "https://api.linear.app/graphql")!, key: key,
            body: ["query": query, "variables": ["today": dates.today]])
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? JSON, envelope["errors"] == nil
        else { throw Failure("Linear rejected the query. Check team access.") }
        let issues = try JSONDecoder().decode(LinearResponse.self, from: data).data.issues
        guard !issues.pageInfo.hasNextPage else { throw Failure("Too many issues to check safely.") }
        return try commitments(issues.nodes, dates, rules)
    }

    private func commitments(_ nodes: [LinearResponse.Issue], _ dates: BriefDays, _ rules: BriefRules) throws
        -> BriefRow
    {
        func rank(_ i: LinearResponse.Issue) -> Int {
            if let due = i.dueDate, due <= dates.today { return 0 }
            if i.priority == 1 { return 1 }
            if i.identifier.hasPrefix("GRA-") && i.state.name == "Review / Waiting" { return 2 }
            return 3
        }
        let ordered = nodes.filter { rank($0) <= (rules.showBlockers ? 2 : 0) }.sorted {
            (rank($0), $0.dueDate ?? "", $0.identifier) < (rank($1), $1.dueDate ?? "", $1.identifier)
        }
        guard let issue = ordered.first else {
            return BriefRow(
                id: .linear, text: "No matching commitments in Linear.",
                url: URL(string: "https://linear.app/my-issues"))
        }
        guard let url = URL(string: issue.url), url.scheme == "https", url.host == "linear.app",
            url.user == nil, url.password == nil, Commands.safe(issue.title, limit: 1024)
        else { throw Failure("Check the Linear issue link.") }
        let label =
            rank(issue) == 0
            ? (issue.dueDate == dates.today ? "Due today" : "Overdue")
            : (rank(issue) == 1 ? "Urgent" : "Waiting for review")
        let extra = ordered.count > 1 ? " Plus \(ordered.count-1) more in Linear." : ""
        return BriefRow(id: .linear, text: "\(label), \(issue.title.prefix(100))." + extra, url: url)
    }

    private func posthog(_ key: String, _ dates: BriefDays, _ rules: BriefRules) async throws -> BriefRow {
        guard let project = rules.project,
            let url = URL(string: "https://eu.posthog.com/api/projects/\(project)/query/")
        else {
            throw Failure("Add the EU PostHog dashboard link to context/business.md.")
        }
        let sql = """
            SELECT toString(toDate(timestamp, 'Europe/London')) AS day,
              countIf(event = 'email_opt_in_submitted'), countIf(event = 'start_page_viewed')
            FROM events WHERE event IN ('email_opt_in_submitted', 'start_page_viewed')
            AND timestamp >= now() - INTERVAL 10 DAY
            AND toString(toDate(timestamp, 'Europe/London')) IN ('\(dates.yesterday)', '\(dates.previous)')
            GROUP BY day LIMIT 2
            """
        let data = try await post(
            url, key: "Bearer " + key, body: ["query": ["kind": "HogQLQuery", "query": sql]])
        guard let obj = try JSONSerialization.jsonObject(with: data) as? JSON,
            let rows = obj["results"] as? [[Any]], rows.count == 2
        else {
            throw Failure("Incomplete opt-in data. Comparison skipped.")
        }
        var values: [String: Int] = [:]
        for row in rows {
            guard row.count == 3, let date = row[0] as? String, let count = row[1] as? Int,
                let visits = row[2] as? Int, count >= 0, count > 0 || visits > 0
            else { throw Failure("Unverified opt-in count.") }
            values[date] = count
        }
        guard let a = values[dates.yesterday], let b = values[dates.previous] else {
            throw Failure("Missing comparison period.")
        }
        if a == 0 || b == 0 {
            return BriefRow(
                id: .posthog,
                text: "Observed opt-ins: \(a) yesterday, \(b) last week. Verify tracking before comparing.",
                url: rules.dashboard)
        }
        let delta = a - b
        return BriefRow(
            id: .posthog,
            text:
                "\(a) email opt-in submissions yesterday · \(delta > 0 ? "+" : "")\(delta) vs \(dates.previous)",
            url: rules.dashboard)
    }
}
