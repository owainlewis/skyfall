import Foundation

enum BriefSource: String, CaseIterable, Hashable {
    case airtime = "Airtime"
    case linear = "Linear"
    case posthog = "PostHog"

    var operation: String {
        switch self {
        case .airtime: return "airtime.schedule"
        case .linear: return "linear.commitments"
        case .posthog: return "posthog.optins"
        }
    }

    var settings: URL {
        switch self {
        case .airtime: return URL(string: "https://useairtime.com/settings/agents")!
        case .linear: return URL(string: "https://linear.app/settings/account/security")!
        case .posthog: return URL(string: "https://eu.posthog.com/settings/user-api-keys")!
        }
    }
}

struct BriefDays {
    let today: String
    let yesterday: String
    let previous: String
    init(_ now: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        func day(_ offset: Int) -> String {
            format.string(from: calendar.date(byAdding: .day, value: offset, to: now)!)
        }
        today = day(0)
        yesterday = day(-1)
        previous = day(-8)
    }
}

/// Interpret only supported parts of the operations repository. A Markdown change
/// cannot add an HTTP destination, run code or grant a new kind of access.
struct BriefRules {
    static let defaults: Set<String> = [
        "run my morning briefing", "run the morning briefing", "give me my morning briefing",
        "give me a morning briefing", "run my morning brief", "my morning briefing", "morning briefing",
        "morning brief", "give me the morning brief", "what's on my plate today",
    ]
    let name: String
    let project: String?
    let dashboard: URL?
    let preferVideo: Bool
    let contentFirst: Bool
    let showBlockers: Bool
    let sources: [BriefSource]
    private let phrases: Set<String>

    static func normalized(_ words: String) -> String {
        words.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    func matches(_ words: String) -> Bool { phrases.contains(Self.normalized(words)) }

    init(business: String, daily: String, workflow: String?) throws {
        func section(_ text: String, _ title: String) -> [String] {
            let lines = text.components(separatedBy: .newlines).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            return Array(
                lines.drop(while: { $0 != "## " + title }).dropFirst()
                    .prefix(while: { !$0.hasPrefix("## ") }))
        }
        let morning = section(daily, "Every morning").joined(separator: " ").lowercased()
        guard let first = business.split(whereSeparator: \.isNewline).first, first.hasPrefix("# "),
            Commands.safe(String(first.dropFirst(2)), limit: 100),
            !morning.isEmpty, morning.contains("airtime") || morning.contains("linear")
        else { throw Failure("Check context/business.md and the Every morning section of daily-plan.") }
        name = String(first.dropFirst(2))
        let priorities = section(business, "Priorities").filter { $0.first?.isNumber == true }
        contentFirst = priorities.first?.lowercased().contains("content") == true
        preferVideo = priorities.contains { $0.lowercased().contains("youtube") }
        showBlockers = morning.contains("blocker")
        let pattern = #"https://eu\.posthog\.com/project/([0-9]{1,12})/dashboard/[0-9]{1,12}\)"#
        if let range = business.range(of: pattern, options: .regularExpression),
            let url = URL(string: String(business[range].dropLast()))
        {
            dashboard = url
            project = url.pathComponents[2]
        } else {
            dashboard = nil
            project = nil
        }
        var allowed = BriefSource.allCases.filter {
            $0 == .posthog || morning.contains($0.rawValue.lowercased())
        }
        var aliases = Self.defaults
        if let workflow {
            let bad = Failure("Check workflows/morning.md. Use Say and numbered Steps with supported reads.")
            var steps: [BriefSource] = []
            var phase = 0
            for raw in workflow.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
                if phase == 0 && line.hasPrefix("# ") {
                    phase = 1
                    continue
                }
                if phase == 1 && line == "## Say" {
                    phase = 2
                    continue
                }
                if phase == 2 && line == "## Steps" {
                    phase = 3
                    continue
                }
                if phase == 2 && line.hasPrefix("- ") {
                    let alias = Self.normalized(String(line.dropFirst(2)))
                    guard Commands.safe(alias, limit: 120), alias.contains(" "),
                        !["stop", "mute", "cancel", "never", "don't", "not", "no"].contains(where: {
                            alias.split(separator: " ").contains(Substring($0))
                        }),
                        (try? Commands.parse(alias)) == nil
                    else { throw bad }
                    aliases.insert(alias)
                    continue
                }
                let prefix = "\(steps.count + 1). "
                guard phase == 3, line.hasPrefix(prefix),
                    let step = allowed.first(where: { $0.operation == line.dropFirst(prefix.count) }),
                    !steps.contains(step)
                else { throw bad }
                steps.append(step)
            }
            guard !steps.isEmpty else { throw bad }
            allowed = steps
        }
        sources = allowed
        phrases = aliases
    }

    static var location: URL {
        if let path = UserDefaults.standard.string(forKey: "operationsPath") {
            return URL(fileURLWithPath: path)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let build = Bundle.main.bundleURL.deletingLastPathComponent()
        let sibling = build.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
            "operations")
        if build.lastPathComponent == ".build", FileManager.default.fileExists(atPath: sibling.path) {
            return sibling
        }
        return home.appendingPathComponent("Code/github/\(NSUserName())/operations")
    }

    static func load(at root: URL = location) throws -> BriefRules {
        let folder = root.resolvingSymlinksInPath()
        func read(_ path: String, optional: Bool = false) throws -> String? {
            let file = folder.appendingPathComponent(path).resolvingSymlinksInPath()
            if optional && !FileManager.default.fileExists(atPath: file.path) { return nil }
            guard file.path.hasPrefix(folder.path + "/"),
                let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                info.isRegularFile == true, let size = info.fileSize, size <= 128_000,
                let value = try? String(contentsOf: file, encoding: .utf8)
            else {
                throw Failure(
                    "Choose your operations folder in Briefing settings. Missing or invalid " + path)
            }
            return value
        }
        return try BriefRules(
            business: read("context/business.md") ?? "",
            daily: read(".agents/skills/daily-plan/SKILL.md") ?? "",
            workflow: read("workflows/morning.md", optional: true))
    }
}

struct BriefRow: Identifiable {
    let id: BriefSource
    let text: String
    let url: URL?
    var problem = false
}

struct MorningBrief {
    let name: String
    let summary: String
    let rows: [BriefRow]
}
