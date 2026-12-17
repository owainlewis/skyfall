import AppKit

/// The desktop chat owns Computer Use and observes Chrome. Skyfall only exchanges
/// pending requests and bounded receipts. It never runs a command from the chat.
@MainActor final class ComputerUse: ObservableObject {
    private struct Request {
        let id = UUID().uuidString
        let words: String
        let expires: ContinuousClock.Instant
        var claimed = false
    }
    @Published private(set) var connected = false
    @Published private(set) var ended = false
    @Published private(set) var status = "Paste the setup message into Codex desktop and send it once."
    @Published private(set) var tab: String?
    @Published private var request: Request?
    @Published private(set) var voice: Realtime?
    @Published var input = ""
    var busy: Bool { request != nil }
    private var channel: DesktopChannel?
    private var worker: Task<Void, Never>?
    private let limit = ContinuousClock.now.advanced(by: .seconds(600))
    private var expires = ContinuousClock.now.advanced(by: .seconds(120))
    private var acceptSpeech = false
    var sessionID: UUID? { channel?.id }

    nonisolated static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 100
            && value.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0)
                    || (97...122).contains($0) || $0 == 45 || $0 == 95
            }
    }

    func start() {
        guard channel == nil, !ended else { return }
        do { channel = try DesktopChannel(host: true) } catch {
            stop(error.localizedDescription)
            return
        }
        worker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func tick() {
        expire(.now)
        do { try channel?.respond { self.handle($0) } } catch {
            stop("Codex disconnected. Start a new session.")
        }
    }

    private func expire(_ now: ContinuousClock.Instant) {
        guard !ended else { return }
        if let request, now >= request.expires {
            stop(
                request.claimed
                    ? "Result unknown. Check Chrome before retrying." : "Codex didn’t collect the request.")
        } else if now >= limit || (!busy && now >= expires) {
            stop("Codex session expired. Reconnect to continue.")
        }
    }

    func stop(_ message: String = "Disconnected. Stop any in-flight action in Codex.") {
        worker?.cancel()
        worker = nil
        channel = nil
        request = nil
        connected = false
        ended = true
        tab = nil
        mute()
        status = message
    }

    func mute() {
        voice?.stop()
        voice = nil
        acceptSpeech = false
    }

    func toggleVoice() {
        if voice != nil {
            if busy { stop() } else { mute() }
            return
        }
        guard connected, !busy, let key = Realtime.key() else { return }
        startVoice(Realtime(), key: key)
    }

    func startVoice(_ session: Realtime, key: String?) {
        voice = session
        session.onFailure = { [weak self] reason in
            self?.mute()
            self?.status = reason
        }
        session.onSpeech = { [weak self] in self?.acceptSpeech = self?.busy == false }
        session.onTranscript = { [weak self, weak session] words in
            guard let self, let session, self.voice === session, self.acceptSpeech else { return }
            self.acceptSpeech = false
            _ = self.submit(words)
        }
        if let key { session.start(key: key) }
    }

    @discardableResult func submit(_ words: String, now: ContinuousClock.Instant = .now) -> Bool {
        expire(now)
        guard connected, !busy else { return false }
        guard Commands.safe(words) else {
            status = "Use one short Chrome request."
            return false
        }
        acceptSpeech = false
        request = Request(words: words, expires: now.advanced(by: .seconds(60)))
        input = ""
        status = "Waiting for Codex · " + words
        return true
    }

    func handle(_ args: [String], now: ContinuousClock.Instant = .now) -> String {
        expire(now)
        guard !ended else { return "stop" }
        if args == ["next"] {
            guard request?.claimed != true else { return "stop" }
            if !connected {
                connected = true
                status = "Ready. Try “Go to google.com”."
            }
            expires = now.advanced(by: .seconds(35))
            guard let request else { return "waiting" }
            let data = ["id": request.id, "request": request.words, "tab": tab ?? "new"]
            guard let json = try? JSONEncoder().encode(data) else { return "stop" }
            return String(decoding: json, as: UTF8.self)
        }
        guard let request, args.count >= 2, args[1] == request.id else { return "stop" }
        if args == ["claim", request.id], !request.claimed {
            self.request?.claimed = true
            status = "Codex working · " + request.words
            return "ready"
        }
        guard request.claimed, args.count == 4, args[0] == "done", Self.validID(args[2]),
            tab == nil || args[2] == tab
        else { return "stop" }
        let results = [
            "visited": "Page opened", "searched": "Search results loaded", "typed": "Search text entered",
            "down": "Scrolled down", "up": "Scrolled up", "closed": "Tab closed",
            "blocked": "Couldn’t verify this request. Check Chrome.",
        ]
        guard let message = results[args[3]], args[2] != "new" || args[3] == "blocked",
            tab != nil || ["visited", "searched", "blocked"].contains(args[3])
        else { return "stop" }
        tab = args[3] == "closed" || args[2] == "new" ? nil : args[2]
        self.request = nil
        expires = now.advanced(by: .seconds(35))
        status = "Codex · " + message
        return "accepted"
    }
}
