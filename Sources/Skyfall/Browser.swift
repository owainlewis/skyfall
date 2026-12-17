import AppKit

/// A visit is always a validated HTTPS host. Searches have fixed destinations.
enum BrowserCommand: Equatable {
    enum Site: String {
        case google = "www.google.com"
        case youtube = "www.youtube.com"
    }

    case open
    case calendar(CalendarDraft)
    case visit(String)
    case search(String, Site?)

    var description: String {
        switch self {
        case .calendar(let draft): return draft.description
        case .open: return "Open browser"
        case .visit(let host): return "Open https://" + host
        case .search(let query, let site): return "Search \(site?.rawValue ?? "the web") for “\(query)”"
        }
    }

    private static let domain = try! NSRegularExpression(
        pattern: #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"#)
    private static let sites = ["google": "google.com", "youtube": "youtube.com", "you tube": "youtube.com"]
    private static let destinations = [
        "open a new browser tab and go to ", "open a new tab and go to ",
        "open new browser tab and go to ", "open new tab and go to ",
        "go to ", "visit ", "navigate to ",
    ]
    private static let searches: [(String, Site?)] = [
        ("search youtube for ", .youtube), ("search google for ", .google), ("search for ", nil),
    ]

    static func parse(_ words: String, original: String) throws -> BrowserCommand? {
        switch words {
        case "open browser", "open my browser", "open the browser", "open a browser",
            "open web browser", "open my web browser", "open default browser", "launch browser":
            return .open
        case "search for", "search youtube for", "search google for":
            throw Failure("Say what to search for, for example “Search for jazz”.")
        default: break
        }
        for (prefix, site) in searches where words.hasPrefix(prefix) {
            let query = original.split(separator: " ").dropFirst(prefix.split(separator: " ").count)
                .joined(separator: " ")
            guard !query.isEmpty else { throw Failure("Include a search phrase.") }
            return .search(query, site)
        }
        let host: String
        if let prefix = destinations.first(where: { words.hasPrefix($0) }) {
            host = String(words.dropFirst(prefix.count))
        } else if words.hasPrefix("open ") {
            var name = String(words.dropFirst(5))
            for suffix in [" in a new browser tab", " in a new tab"] where name.hasSuffix(suffix) {
                name.removeLast(suffix.count)
                break
            }
            guard sites[name] != nil || name.contains(".") || name.contains(" dot ") else { return nil }
            host = name
        } else {
            return nil
        }
        let name =
            sites[host]
            ?? host.replacingOccurrences(of: " dot ", with: ".")
            .replacingOccurrences(of: "you tube.", with: "youtube.")
        return try visitHost(name)
    }

    static func visitHost(_ name: String) throws -> BrowserCommand {
        guard Commands.safe(name, limit: 253), !name.hasSuffix(".local"), !name.hasSuffix(".localhost"),
            domain.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        else { throw Failure("Use a single website name, for example “Go to youtube.com”.") }
        return .visit(name)
    }

    func destination(previous: Site?) -> (url: URL?, site: Site?) {
        switch self {
        case .calendar(let draft): return (draft.url, nil)
        case .open: return (nil, nil)
        case .visit(let host):
            let youtube = host == "youtube.com" || host.hasSuffix(".youtube.com")
            return (URL(string: "https://" + host), youtube ? .youtube : nil)
        case .search(let query, let requested):
            let site = requested ?? previous ?? .google
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = site.rawValue
            parts.path = site == .youtube ? "/results" : "/search"
            parts.queryItems = [URLQueryItem(name: site == .youtube ? "search_query" : "q", value: query)]
            // Form decoders treat a literal plus as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            return (parts.url, site)
        }
    }

    @MainActor static func installedBrowser(_ name: String) -> URL? {
        guard let application = try? Desktop.application(name) else { return nil }
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).first {
            $0.standardizedFileURL.path.caseInsensitiveCompare(application.standardizedFileURL.path)
                == .orderedSame
        }
    }

    @MainActor static func openDefault(_ destination: URL?, browser selected: URL?) async throws -> Target {
        let workspace = NSWorkspace.shared
        guard
            let browser = selected ?? workspace.urlForApplication(toOpen: URL(string: "https://example.com")!)
        else {
            throw Failure("Set a default web browser in System Settings.")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let app: NSRunningApplication
        if let destination {
            guard destination.scheme == "https", destination.host != nil else {
                throw Failure("Invalid website.")
            }
            app = try await workspace.open([destination], withApplicationAt: browser, configuration: config)
        } else {
            app = try await workspace.openApplication(at: browser, configuration: config)
        }
        return Target(pid: app.processIdentifier, name: app.localizedName ?? "Browser")
    }
}
