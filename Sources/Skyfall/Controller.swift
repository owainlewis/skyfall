import AppKit

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor
final class Controller: ObservableObject {
    @Published var focus = UUID()
    @Published var input = ""
    @Published var status = "Unmute once, then speak. Pause between commands."
    @Published var listening = false
    @Published var shortcutWarning = ""
    @Published private(set) var needsAccessibility = false
    var showAccessHelp: Bool {
        needsAccessibility && status.contains(Desktop.accessRequired.message)
    }
    func refreshPermissions(trusted: Bool = AXIsProcessTrusted()) {
        if needsAccessibility == trusted { needsAccessibility = !trusted }
    }
    var showPanel: () -> Void = {}
    var hidePanel: () -> Void = {}
    var endEditing: () -> Void = {}
    private(set) var operation = UUID()
    private var pending: Task<Void, Never>?

    lazy var speech: SpeechInput = systemSpeech()
    private var timer: Task<Void, Never>?
    @Published private(set) var recording = false
    @Published private(set) var preparing = false
    @Published private(set) var micOn = false
    var talkTitle: String { micOn ? "Mute" : "Unmute" }
    var micStatus: String {
        if !micOn { return "Mic off" }
        if reviewListening { return "Listening for approval" }
        if preparing { return "Starting…" }
        if recording { return "Listening" }
        if listening { return "Transcribing…" }
        if voiceReply.speaking { return "Speaking" }
        if briefing { return "Morning briefing" }
        if planning || openingBrowser { return "Working…" }
        return busy ? "Waiting for approval" : "Working…"
    }
    @Published var realtimeEnabled = false
    @Published private(set) var live: Realtime?
    private var voiceInvalidated = false
    private var voiceTarget: Target?
    private var voiceWindow: Window?
    private var voiceField: AXUIElement?
    private var speechFailures = 0
    private var interpreting: TextOffer?
    private var interactedDuringRequest = false
    private var speechTarget: Target?
    var listeningInFrontApp: Bool { listening && speechTarget == front() }
    private var pause: Task<Void, Never>?
    private var pausePhrase: String?
    private var heardDictation = false
    private var lastSound: ContinuousClock.Instant?
    private var lastSite: (Target, BrowserCommand.Site, ContinuousClock.Instant)?
    func clearSite() { lastSite = nil }
    var pauseDelay: Duration = .milliseconds(850)
    var openBrowser: (URL?, URL?) async throws -> Target = BrowserCommand.openDefault
    var installedBrowser: (String) -> URL? = BrowserCommand.installedBrowser
    private var selectedBrowser: (Target, URL)?
    private var sessionBrowser: URL? {
        guard let (target, url) = selectedBrowser, target == front() else { return nil }
        return url
    }
    @Published private(set) var openingBrowser = false

    @Published private(set) var browserSession: LiveBrowser?
    @Published private(set) var desktop: ComputerUse?
    @Published var briefSettings = false
    @Published var brief: MorningBrief?
    @Published private(set) var briefing = false
    var loadBriefRules: () throws -> BriefRules = { try BriefRules.load() }
    var customBriefTrigger: (String) -> Bool = { words in
        // Ordinary commands need no repo reads unless the user has defined aliases.
        guard
            FileManager.default.fileExists(
                atPath: BriefRules.location.appendingPathComponent("workflows/morning.md").path)
        else { return false }
        return (try? BriefRules.load().matches(words)) == true
    }
    var fetchBrief: (BriefRules) async throws -> MorningBrief = { rules in
        try await BriefClients(connectedLinear: ConnectedLinear.read).run(rules, lookup: BriefKeys.lookup)
    }

    func openBriefSettings() {
        stop()
        briefSettings = true
    }

    private func handleBrief(_ words: String) -> Bool {
        guard
            BriefRules.defaults.contains(BriefRules.normalized(words))
                || customBriefTrigger(words)
        else { return false }
        runBrief()
        return true
    }

    var calculator = CalculatorInput.Driver()
    @Published private(set) var runningLocal = false

    var closeWindow: (Window) async throws -> Void = AppControl.close
    var isSystemApp: (Target) -> Bool = {
        NSRunningApplication(processIdentifier: $0.pid)?.bundleURL?.path.hasPrefix("/System/Applications/")
            == true
    }
    private var changingApp = false

    private func handleDesktop(_ words: String, fromVoice: Bool = false, realtime: Bool = false) -> Bool {
        let target = front()
        let work: () async throws -> String
        func boundWindow() -> Window? { fromVoice ? voiceWindow : target.flatMap { try? currentWindow($0) } }
        let valid = !fromVoice || (!voiceInvalidated && voiceTarget == target)
        var changesApp = false
        var confirmClose = false
        if target.map(isCalculator) == true || CalculatorInput.explicitlyTargeted(words),
            let command = CalculatorInput.parse(words)
        {
            let original = boundWindow()
            work = { [self] in
                guard let target, isCalculator(target) else {
                    throw Failure("Bring Calculator to the front first.")
                }
                return try await calculator.run(command, on: target) {
                    self.front() == target && original != nil && (try? self.currentWindow(target)) == original
                }
            }
        } else if let name = AppControl.closeName(words) {
            let original = boundWindow()
            changesApp = true
            confirmClose =
                target.map { !isSystemApp($0) || !["Calendar", "Calculator"].contains($0.name) } ?? true
            work = { [self] in
                guard let target, let original,
                    AppControl.names(name).contains(target.name.lowercased())
                        || (AppControl.names(name).contains("apple " + target.name.lowercased())
                            && isSystemApp(target))
                else { throw Failure("Bring " + name + " to the front before closing it.") }
                guard front() == target, try currentWindow(target) == original else { throw Window.changed }
                if confirmClose {
                    try confirm(.closeWindow, target: target)
                    return ""
                }
                try await closeWindow(original)
                return "Closed the " + target.name + " window."
            }
        } else if realtime, (try? Commands.parse(words)) == .browser(.open) {
            changesApp = true
            work = { [self] in try await activateBrowser(nil) }
        } else if realtime, let name = AppControl.launchName(words) {
            changesApp = true
            work = { [self] in
                if let browser = installedBrowser(name) { return try await activateBrowser(browser) }
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Void, Error>) in
                    do {
                        try perform(.launch(name), nil, nil) { error in
                            if let error {
                                continuation.resume(throwing: error)
                            } else {
                                continuation.resume()
                            }
                        }
                    } catch { continuation.resume(throwing: error) }
                }
                return "Opened " + name
            }
        } else {
            return false
        }
        resetOperation()
        let id = operation
        brief = nil
        input = ""
        runningLocal = true
        status = "Working…"
        pending = Task { [weak self] in
            guard let self, self.operation == id, !Task.isCancelled else { return }
            let message: String
            do {
                guard valid, self.front() == target else { throw Window.changed }
                self.changingApp = changesApp && !confirmClose
                message = try await work()
            } catch { message = error.localizedDescription }
            guard self.operation == id, !Task.isCancelled else { return }
            self.changingApp = false
            if self.submission != nil { return }
            self.live?.localResult(message)
            await self.localReply(message, id: id)
        }
        return true
    }

    private func localReply(_ message: String, id: UUID) async {
        status = message
        if micOn && (live != nil || speakReplies) {
            live?.reporting(true)
            speak(message)
            repeat {
                try? await Task.sleep(for: .milliseconds(250))
                guard operation == id, !Task.isCancelled else { return }
            } while voiceReply.speaking
        }
        if live == nil && micOn { startListening(outcome: message) } else { resetOperation() }
    }

    func runBrief() {
        guard !briefing, desktop == nil, browserSession == nil, !briefSettings else { return }
        resetOperation()
        input = ""
        brief = nil
        briefing = true
        let id = operation
        status = "Checking your morning plan…"
        pending = Task { [weak self] in
            guard let self, self.operation == id else { return }
            let result: MorningBrief
            do { result = try await self.fetchBrief(self.loadBriefRules()) } catch {
                guard self.operation == id, !Task.isCancelled else { return }
                result = MorningBrief(name: "Morning briefing", summary: error.localizedDescription, rows: [])
            }
            guard self.operation == id, !Task.isCancelled else { return }
            self.brief = result
            await self.localReply(result.summary, id: id)
        }
    }

    func liveBrowser(planner: Planner? = nil) {
        // Only transfer an already-listening microphone. Never unmute on a mode change.
        let active = live.flatMap { !$0.textOnly && $0.phase == .listening && !busy ? $0 : nil }
        if active != nil { live = nil }
        stop()
        input = ""
        let browser = LiveBrowser(planner: planner)
        browser.onReady = { [weak self] in self?.showPanel() }
        browserSession = browser
        if let active { browser.startVoice(active, key: nil) }
    }

    func pairDesktop() {
        stop()
        input = ""
        desktop = ComputerUse()
    }

    func stop() {
        brief = nil
        briefSettings = false
        browserSession?.stop()
        browserSession = nil
        desktop?.stop()
        desktop = nil
        micOn = false
        live?.stop()
        live = nil
        voiceWindow = nil
        voiceField = nil
        voiceTarget = nil
        speechFailures = 0
        selectedBrowser = nil
        forget?.cancel()
        conversation = Conversation()
        lastSite = nil
        resetOperation()
        status = "Muted"
    }

    @Published private(set) var voiceReview: VoiceReview?
    @Published var reviewListening = false
    var replySpeaking: Bool { voiceReply.speaking }
    private func askByVoice(_ kind: VoiceReview.Kind, _ message: String) {
        guard micOn else { return }
        endVoiceReview()
        let review = VoiceReview(kind, operation: operation)
        voiceReview = review
        review.listen(self, prompt: message)
    }
    func cancelReview(_ message: String) { complete(message) }
    func endVoiceReview() {
        guard let old = voiceReview else { return }
        voiceReview = nil
        reviewListening = false
        voiceReply.stop()
        old.stop()
        live?.endReview()
    }
    private func resetOperation() {
        endVoiceReview()
        if briefing || runningLocal || voiceReply.speaking {
            live?.reporting(false)
            changingApp = false
            runningLocal = false
            briefing = false
        }
        voiceReply.stop()
        interpreting = nil
        interactedDuringRequest = false
        if launchReview != nil { launchReview = nil }
        operation = UUID()
        if planning { planning = false }
        if inserting { inserting = false }
        if review != nil { review = nil }
        if textOffer != nil { textOffer = nil }
        if browserReview != nil { browserReview = nil }
        if submission != nil { submission = nil }
        if sharing != nil { sharing = nil }
        if openingBrowser { openingBrowser = false }
        pause?.cancel()
        pause = nil
        pausePhrase = nil
        heardDictation = false
        lastSound = nil
        pending?.cancel()
        pending = nil
        timer?.cancel()
        timer = nil
        if listening { speech.cancel() }
        if preparing { preparing = false }
        if recording { recording = false }
        if listening { listening = false }
    }

    func emergencyStop() {
        if let browserSession, browserSession.ready {
            browserSession.halt()
        } else {
            stop()
        }
    }

    func hide() {
        emergencyStop()
        hidePanel()
    }

    func voice() {
        guard !briefSettings else { return }
        if let browserSession {
            browserSession.voiceShortcut()
            return
        }
        if let desktop {
            if desktop.voice != nil { desktop.toggleVoice() }
            return
        }
        if micOn || live != nil {
            stop()
            return
        }
        if realtimeEnabled {
            guard let key = Realtime.key() else {
                status = "Missing OpenAI key. Check your .env file."
                return
            }
            let session = Realtime()
            connect(session)
            session.start(key: key)
        } else {
            micOn = true
            startListening()
        }
    }

    func testMicrophone() {
        let session = Realtime()
        connect(session)
        status = "Speak now. Local only · 10 seconds"
        session.testMicrophone()
    }

    func sendText() {
        let words = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Commands.safe(words), !busy else { return }
        if let live, !live.textOnly || live.phase != .listening { return }
        if acceptLocal(words, fromVoice: false) { return }
        if let live {
            if live.submitText(words) { input = "" }
        } else if let key = Realtime.key() {
            let session = Realtime(textOnly: true)
            connect(session)
            input = ""
            session.start(key: key, firstText: words)
        }
    }
    private func acceptLocal(_ words: String, fromVoice: Bool) -> Bool {
        brief = nil
        return handleBrief(words) || handleDesktop(words, fromVoice: fromVoice, realtime: true)
    }

    func connect(_ session: Realtime) {
        stop()
        live = session
        micOn = !session.textOnly
        status = "Ask a question or tell me what to do."
        session.onFailure = { [weak self, weak session] reason in
            guard let self, let session, self.live === session else { return }
            self.stop()
            self.status = reason
        }
        session.onSpeech = { [weak self, weak session] in
            guard let self, let session, self.live === session else { return }
            self.resetOperation()
            self.voiceInvalidated = false
            self.voiceTarget = self.front()
            self.voiceWindow = self.voiceTarget.flatMap { try? self.currentWindow($0) }
            self.voiceField = self.voiceTarget.flatMap { target in
                self.isBrowser(target) ? try? self.focused(target) : nil
            }
            self.status = "Listening…"
        }
        session.handleLocal = { [weak self, weak session] words in
            guard let self, let session, self.live === session else { return false }
            return self.acceptLocal(words, fromVoice: true)
        }
        session.onReport = { [weak self, weak session] message in
            guard let self, let session, self.live === session else { return }
            self.status = message
            session.reporting(true)
            self.speak(message)
            guard self.voiceReply.speaking else {
                session.reporting(false)
                return
            }
            let id = self.operation
            self.pending = Task { [weak self, weak session] in
                repeat {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled, self?.operation == id, self?.live === session else { return }
                } while self?.voiceReply.speaking == true
                session?.reporting(false)
            }
        }
        session.onAction = { [weak self, weak session] raw, words, zone in
            guard let self, let session, self.live === session else { return }
            do { try self.routeVoice(raw, words: words, zone: zone) } catch { self.fail(error) }
        }
    }

    var isCalculator: (Target) -> Bool = CalculatorInput.accepts
    var isSearchField: (Target, AXUIElement) -> Bool = BrowserInput.emptySearch

    private func routeVoice(_ raw: String, words: String, zone: TimeZone) throws {
        guard !voiceInvalidated, voiceTarget == front() else { throw Window.changed }
        if let window = voiceWindow, try currentWindow(window.target) != window { throw Window.changed }
        let invalid = Failure("Unsupported voice action. Please try one command.")
        guard raw.utf8.count <= 4096,
            let fields = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)),
            fields.count == Proposal.fieldCount(raw)
        else { throw invalid }
        let transcript = words.lowercased().replacingOccurrences(of: "’", with: "'")
        let literal =
            fields["action"] == "type"
            && fields["text"].map {
                BrowserInput.explicitInsertion($0, in: words)
            } == true
        guard
            literal
                || transcript.range(
                    of: #"\b(?:not|no|never|don't|do not|cancel|stop|won't|shouldn't)\b"#,
                    options: .regularExpression) == nil
        else { throw Failure("No action taken.") }
        let heard = Commands.safe(words) && words != "…" && words != "Transcript unavailable"
        var prompt = words
        let proposal: Proposal
        switch fields["action"] {
        case "select_tab":
            guard fields.count == 2, let title = fields["title"], Commands.safe(title, limit: 150), heard,
                BrowserTabs.requested(title, in: words), let target = voiceTarget, isBrowser(target)
            else { throw invalid }
            dispatch(.switchTab(title), command: words, browser: sessionBrowser)
            return
        case "observe":
            guard heard, fields.count == 2, let instruction = fields["instruction"],
                Commands.safe(instruction)
            else { throw invalid }
            // Preserve the actual request across the model boundary. A generated
            // paraphrase can help resolve references but cannot change intent.
            if words != instruction {
                let request = ["currentRequest": words, "referenceHint": instruction]
                prompt = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
            }
            proposal = .observe
        case "type":
            guard fields.count == 2, let text = fields["text"], Commands.safe(text) else { throw invalid }
            if let target = voiceTarget, isCalculator(target) {
                // Recognized arithmetic was already consumed locally. A model
                // must never turn unmatched speech into Calculator key presses.
                throw Failure("Try “Insert one plus one” or “Calculate one plus one”.")
            }
            if heard, let window = voiceWindow, let field = voiceField,
                literal,
                isSearchField(window.target, field), try CFEqual(field, focused(window.target))
            {
                let binding = Approval(id: operation, window: window, focus: field, searchOnly: true)
                try deliver(.type(text), boundTo: binding)
                return
            }
            proposal = .act(.type(text))
        case "enter" where fields.count == 1: proposal = .act(.key(.enter))
        default:
            proposal = try Proposal.decodeText(raw, zone: zone)
            guard case .act(let proposed) = proposal else { throw invalid }
            if heard, let native = try? Commands.parse(words), matches(native, proposed) {
                if case .launch(let name) = proposed, let browser = installedBrowser(name) {
                    navigate(.open, original: words, browser: browser)
                } else {
                    dispatch(proposed, command: words, browser: sessionBrowser)
                }
                return
            }
            // Navigation must match the whole request. A model suggestion and an
            // active browser are insufficient evidence of intent or direction.
            if fields["action"] == "navigate" {
                throw Failure("Navigation didn’t match your request. No action taken.")
            }
        }
        let offer = TextOffer(id: operation, prompt: prompt, target: voiceTarget)
        let screen = voiceWindow.map { Sharing(id: operation, prompt: prompt, window: $0, planner: planner) }
        try present(proposal, offer: offer, screenOption: screen)
    }

    private func matches(_ native: Action, _ proposed: Action) -> Bool {
        switch (native, proposed) {
        case (.launch(let a), .launch(let b)):
            if a.caseInsensitiveCompare(b) == .orderedSame { return true }
            return a.caseInsensitiveCompare("Chrome") == .orderedSame && b == "Google Chrome"
        case (.browser(.search(let a, let site)), .browser(.search(let b, let destination))):
            let recent = lastSite.flatMap { $0.0 == front() && $0.2 > .now ? $0.1 : nil }
            return a.caseInsensitiveCompare(b) == .orderedSame && (site ?? recent ?? .google) == destination
        default: return native == proposed
        }
    }

    // Session intent is independent of each short recognition stream. A mute
    // invalidates both the active turn and any pending request to reopen audio.
    private func complete(_ message: String, browser: URL? = nil) {
        if let live {
            resetOperation()
            if let browser, let app = front() {
                selectedBrowser = (app, browser)
            } else if sessionBrowser == nil {
                selectedBrowser = nil
            }
            status = message
            live.finish(message)
        } else if micOn {
            startListening(browser: browser, outcome: message)
        } else {
            resetOperation()
            status = message
        }
    }

    func interrupted() {
        if briefing || changingApp { return }
        if live != nil { voiceInvalidated = true }
        guard busy, !preparing else { return }
        if let interpreting, interpreting.target == front() {
            interactedDuringRequest = true
            return
        }
        if recording && listeningInFrontApp && pausePhrase == nil { return }
        if live != nil {
            complete("Cancelled because the active target changed.")
        } else if micOn {
            complete("Ready in " + (front()?.name ?? "the active app"))
        } else {
            stop()
        }
    }

    private func startListening(browser: URL? = nil, outcome: String? = nil) {
        guard micOn else { return }
        resetOperation()
        if let browser, let active = front() {
            selectedBrowser = (active, browser)
        } else if sessionBrowser == nil {
            selectedBrowser = nil
        }
        let id = operation
        speechTarget = front()
        preparing = true
        listening = true
        status = outcome ?? "Say a command, then pause."
        pending = Task { [weak self] in
            guard let self, self.operation == id else { return }
            do {
                try await self.speech.start { [weak self] event in
                    guard let self, self.operation == id else { return }
                    switch event {
                    case .ready:
                        self.preparing = false
                        self.recording = true
                        self.timeout(id, seconds: 45)
                    case .sound:
                        if self.recording {
                            self.lastSound = .now
                            // Short utterances can produce no partial until the analyzer finalizes.
                            if self.pause == nil { self.finishOnQuiet(id) }
                        }
                    case .partial(let words):
                        if self.recording { self.heard(words, id: id) }
                    case .final(let words):
                        self.submitSpeech(words)
                    case .failed(let message):
                        if self.pausePhrase == nil && !self.recording && self.lastSound != nil {
                            self.startListening(
                                browser: self.sessionBrowser, outcome: "No words recognized. Listening…")
                        } else {
                            self.recoverSpeech(message)
                        }
                    }
                }
            } catch { if self.operation == id { self.fail(error) } }
        }
    }

    // Never replay an interrupted utterance. Discard its callbacks before reopening the stream.
    private func recoverSpeech(_ message: String) {
        guard micOn, !preparing, speechFailures < 3 else {
            fail(Failure(message + " Mic off. Unmute to retry."))
            return
        }
        resetOperation()
        let id = operation
        let delay = 100 << speechFailures
        speechFailures += 1
        status = "Speech interrupted. Reconnecting…"
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled, let self, self.operation == id, self.micOn else { return }
            self.startListening(browser: self.sessionBrowser, outcome: "Listening again. Please repeat that.")
        }
    }

    // A stable partial can request finalization. Only the final result can navigate.
    private func finishOnQuiet(_ id: UUID) {
        pause = Task { [weak self] in
            while let last = self?.lastSound {
                try? await Task.sleep(until: last.advanced(by: .milliseconds(1250)), clock: .continuous)
                guard !Task.isCancelled, let self, self.operation == id, self.recording else { return }
                guard last == self.lastSound else { continue }
                self.recording = false
                self.timeout(id, seconds: 6)
                self.speech.finish()
                return
            }
        }
    }

    private func heard(_ words: String, id: UUID) {
        let message = "“" + String(words.prefix(160)) + "”"
        if status != message { status = message }
        // Start endpoint detection independently of the command grammar.
        // Punctuation changes during silence should not extend the wait.
        let phrase = words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        guard phrase != pausePhrase else { return }
        pausePhrase = phrase
        if case .type = try? Commands.parse(words) { heardDictation = true }
        pause?.cancel()
        guard !phrase.isEmpty else { return }
        pause = Task { [weak self, pauseDelay] in
            try? await Task.sleep(for: pauseDelay)
            guard !Task.isCancelled, let self, self.operation == id, self.recording else { return }
            // The recognizer can stop emitting words while speech continues.
            // Bound the extension so a noisy room cannot keep the mic alive indefinitely.
            let limit = ContinuousClock.now.advanced(by: .seconds(2))
            while let last = self.lastSound {
                let deadline = min(limit, last.advanced(by: .milliseconds(600)))
                if deadline <= .now { break }
                try? await Task.sleep(until: deadline, clock: .continuous)
                guard !Task.isCancelled, self.operation == id, self.recording else { return }
            }
            self.recording = false
            self.status = "Finishing on-device transcription…"
            self.timeout(id, seconds: 6)
            self.speech.finish()
        }
    }

    private func browserFollowUp(_ action: Action?) -> Bool {
        switch action {
        case .browser, .scroll, .key(.closeTab), .key(.newTab), .key(.nextTab), .key(.previousTab):
            return true
        default: return false
        }
    }

    private func submitSpeech(_ words: String) {
        if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            startListening(browser: sessionBrowser)
            return
        }
        speechFailures = 0
        guard front() == speechTarget else {
            complete(Window.changed.message)
            return
        }
        let action = try? Commands.parse(words)
        input = words
        if heardDictation {
            guard case .type = action else {
                fail(Failure("Dictation changed. Review the text before running it."))
                return
            }
        }
        if let pausePhrase, browserFollowUp(try? Commands.parse(pausePhrase)), !browserFollowUp(action) {
            fail(Failure("The final words changed. Check the text before running it."))
            return
        }
        if case .launch(let name) = action, let browser = installedBrowser(name) {
            input = ""
            resetOperation()
            navigate(.open, original: words, browser: browser)
            return
        }
        submit(browser: sessionBrowser)
    }

    private func activateBrowser(_ selected: URL?) async throws -> String {
        let app = try await openBrowser(nil, selected)
        try Task.checkCancellation()
        for _ in 0..<60 where front() != app {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard front() == app else { throw Failure("Couldn’t verify browser activation.") }
        selectedBrowser = selected.map { (app, $0) }
        clearSite()
        return "Opened " + app.name
    }

    private func navigate(_ command: BrowserCommand, original: String, browser: URL? = nil) {
        let id = operation
        let selected: URL?
        if case .calendar(let draft) = command {
            do { try draft.validateTime() } catch {
                fail(error)
                return
            }
            if let name = draft.browser {
                guard let app = installedBrowser(name) else {
                    fail(Failure("Couldn’t find the requested browser. Try the default browser."))
                    return
                }
                selected = app
            } else {
                selected = nil
            }
        } else {
            selected = browser
        }
        let previous = lastSite.flatMap { $0.0 == front() && $0.2 > .now ? $0.1 : nil }
        let destination = command.destination(previous: previous)
        if command != .open && destination.url == nil {
            fail(Failure("Invalid website."))
            return
        }
        endEditing()
        guard operation == id else { return }
        openingBrowser = true
        status = "Opening browser…"
        timeout(id, seconds: 15)
        pending = Task {
            do {
                try Task.checkCancellation()
                let app = try await openBrowser(destination.url, selected)
                guard operation == id, !Task.isCancelled else { return }
                // Launch Services may complete just before the browser becomes active.
                if micOn || live != nil {
                    for _ in 0..<60 where front() != app {
                        try await Task.sleep(for: .milliseconds(50))
                        guard operation == id, !Task.isCancelled else { return }
                    }
                }
                remember(original, "Sent to " + app.name + ": " + command.description, in: app)
                lastSite = destination.site.map { (app, $0, .now.advanced(by: .seconds(120))) }
                let message: String
                if case .calendar = command {
                    message =
                        "Sent draft to " + app.name + ". Check the account and click Save in Google Calendar."
                } else if command == .open {
                    message = front() == app ? "Opened " + app.name : "Couldn’t verify browser activation."
                } else {
                    message = "Sent to " + app.name + " · " + command.description
                }
                complete(message, browser: front() == app ? selected : nil)
            } catch {
                if operation == id {
                    input = original
                    fail(error)
                }
            }
        }
    }

    @discardableResult
    func timeout(_ id: UUID, seconds: Int, deferActive: Bool = true) -> Task<Void, Never> {
        timer?.cancel()
        let scheduled = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.operation == id else { return }
            if self.micOn && self.recording {
                let recent = self.lastSound.map { $0.duration(to: .now) < .milliseconds(750) } ?? false
                if deferActive && (self.pausePhrase != nil || recent) {
                    self.timeout(id, seconds: 10, deferActive: false)
                } else if self.pausePhrase != nil {
                    self.pause?.cancel()
                    self.recording = false
                    self.timeout(id, seconds: 6)
                    self.speech.finish()
                } else {
                    self.startListening(browser: self.sessionBrowser, outcome: self.status)
                }
            } else if self.micOn && self.listening {
                self.recoverSpeech("Speech timed out.")
            } else {
                self.fail(Failure("Timed out. Try again."))
            }
        }
        timer = scheduled
        return scheduled
    }

    var front: () -> Target? = { Target.front }
    var perform: (Action, Target?, Approval?, @escaping (Error?) -> Void) throws -> Void = Desktop.perform

    func submit(browser: URL? = nil) {
        guard !input.isEmpty else { return }
        let command = input
        if handleBrief(command) || handleDesktop(command) { return }
        brief = nil
        resetOperation()
        input = ""
        let target = front()
        let action: Action
        do {
            guard let parsed = try Commands.parse(command) else {
                offer(command, target: target)
                return
            }
            action = parsed
        } catch {
            // Natural phrases can begin with a local verb without being a
            // complete native command. Do not forward paths or malformed input.
            let checked = command.replacingOccurrences(
                of: #"(?<=\d):(?=\d{2}\b)"#, with: "", options: .regularExpression)
            if useTerra, Commands.safe(command), !checked.contains(where: { "/:@".contains($0) }) {
                offer(command, target: target)
            } else {
                input = command
                fail(error)
            }
            return
        }
        dispatch(action, command: command, browser: browser)
    }

    private func dispatch(_ action: Action, command: String, browser: URL?) {
        let target = front()
        let id = operation
        do {
            if case .browser(let request) = action {
                navigate(request, original: command, browser: browser)
                return
            }
            if case .type = action, let target, try waitForEditor(action, target) { return }
            if micOn || live != nil, case .type = action {
                guard let target else { throw Window.changed }
                try confirm(action, target: target)
                return
            }
            if action == .key(.enter) || action == .key(.closeTab) {
                guard let target else { throw Window.changed }
                try confirm(action, target: target)
                return
            }
            if action == .key(.newTab), target.map(isBrowser) != true {
                throw Failure("Focus a web browser first.")
            }
            if case .switchTab = action {
                guard target.map(isBrowser) == true else { throw Failure("Focus a browser window first.") }
                clearSite()
            }
            if case .key = action { clearSite() }
            endEditing()
            guard operation == id else { return }
            var binding: Approval?
            if case .type = action, let target, BrowserInput.chrome(target) {
                beginInsertion()
                binding = try Approval(
                    id: id, window: currentWindow(target), focus: focused(target),
                    current: { [weak self] in self?.operation == id })
            }
            try perform(action, target, binding) { [weak self] error in
                guard let self, self.operation == id else { return }
                if let error {
                    self.input = command
                    self.fail(error)
                    return
                }
                if case .type = action {
                    self.complete(
                        "Inserted text.", browser: browser)
                    return
                }
                if case .launch(let name) = action {
                    self.status = "Opened " + name
                } else {
                    self.status = "Sent · " + action.description
                    if case .scroll = action { self.status += " · Movement unverified" }
                }
                self.remember(command, action.description, in: self.front())
                if self.micOn || self.live != nil {
                    self.complete(self.status, browser: self.front() == target ? browser : nil)
                }
            }
        } catch is Desktop.AppNotFound {
            guard operation == id else { return }
            if live != nil {
                fail(Failure("Couldn’t find that installed app."))
                return
            }
            showPanel()
            offer(command, target: target)
            if !useTerra {
                status =
                    "App name not found. Ask Terra to interpret it or use the name shown in Applications."
            }
        } catch {
            // Never upload a failed native action, especially literal dictation.
            input = command
            fail(error)
        }
    }

    @Published private(set) var inserting = false

    private func beginInsertion() {
        // A review deadline expires the approval, not a verified edit already in progress.
        timer?.cancel()
        inserting = true
        status = "Typing…"
    }

    @Published var submission: Approval?
    var focused: (Target) throws -> AXUIElement = Desktop.focus

    func enter(_ id: UUID) {
        guard let submission, submission.id == id, operation == id else { return }
        endVoiceReview()
        self.submission = nil
        do { try deliver(pendingInput, boundTo: submission) } catch { fail(error) }
    }

    private func deliver(_ action: Action, boundTo binding: Approval) throws {
        let target = binding.window.target
        guard operation == binding.id, try currentWindow(target) == binding.window,
            try CFEqual(focused(target), binding.focus)
        else { throw Window.changed }
        endEditing()
        guard binding.id == operation else { return }
        if action == .closeWindow {
            timer?.cancel()
            pending = Task { [weak self] in
                guard let self, operation == binding.id, !Task.isCancelled else { return }
                changingApp = true
                let message: String
                do {
                    try await closeWindow(binding.window)
                    message = "Closed the " + target.name + " window."
                } catch { message = error.localizedDescription }
                guard operation == binding.id, !Task.isCancelled else { return }
                changingApp = false
                live?.localResult(message)
                await localReply(message, id: binding.id)
            }
            return
        }
        if case .type = action { beginInsertion() }
        var delivery = binding
        delivery.current = { [weak self] in self?.operation == binding.id }
        try perform(action, target, delivery) { [weak self] error in
            guard let self, binding.id == self.operation else { return }
            if let error {
                self.fail(error)
            } else {
                self.clearSite()
                self.complete(action.contextDescription + " · " + target.name)
            }
        }
    }

    let terra = Terra()
    let planner: Planner

    init(planner: Planner? = nil) {
        self.planner = planner ?? terra
    }

    var currentWindow: (Target) throws -> Window = Window.current
    var capture: (Window) async throws -> Frame = { try await $0.capture() }
    @Published var sharing: Sharing?
    @Published var review: Review?
    @Published var planning = false
    var supervised: Bool {
        micOn || !conversation.isEmpty || busy || (speakReplies && status.hasPrefix("Terra · "))
    }
    var busy: Bool {
        briefing || runningLocal || launchReview != nil || openingBrowser || textOffer != nil
            || browserReview != nil
            || planning
            || submission != nil || inserting
            || sharing != nil || review != nil || listening
    }

    struct TextOffer {
        let id: UUID
        let prompt: String
        let target: Target?
    }

    struct BrowserReview {
        let offer: TextOffer
        let command: BrowserCommand
        let window: Window?
    }

    @Published var textOffer: TextOffer?
    @Published var browserReview: BrowserReview?
    @Published var useTerra = false {
        didSet {
            forget?.cancel()
            conversation = Conversation()
            if live != nil {
                stop()
                return
            }
            if micOn {
                startListening(browser: sessionBrowser)
                return
            }
            stop()
            status =
                useTerra
                ? "Terra conversation · Commands and recent context go to OpenAI. Images require approval."
                : "Local commands ready."
        }
    }

    private let voiceReply = VoiceReply()
    lazy var speak: (String) -> Void = voiceReply.say
    @Published var speakReplies = false {
        didSet { if !speakReplies { voiceReply.stop() } }
    }
    @Published private(set) var conversation = Conversation()
    @Published var launchReview: LaunchReview?
    private var forget: Task<Void, Never>?

    struct LaunchReview {
        let offer: TextOffer
        let name: String
    }

    private func remember(_ command: String, _ outcome: String, in target: Target?) {
        guard useTerra else { return }
        conversation.remember(command, outcome: outcome, in: target)
        forget?.cancel()
        forget = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            self?.conversation = Conversation()
            self?.lastSite = nil
        }
    }

    private func answer(_ text: String, to command: String, in target: Target?) {
        resetOperation()
        remember(command, text, in: target)
        status = "Terra · " + text
        if live != nil {
            complete(status)
            return
        }
        if speakReplies { speak(text) }
        guard micOn else { return }
        if !speakReplies {
            complete(status)
            return
        }
        let id = operation
        pending = Task { [weak self] in
            // Do not transcribe our own spoken answer.
            repeat {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, self?.operation == id else { return }
            } while self?.voiceReply.speaking == true
            guard let self, self.micOn else { return }
            self.complete(self.status)
        }
    }

    func approveLaunch(_ id: UUID) {
        guard let review = launchReview, review.offer.id == id, id == operation else { return }
        guard front() == review.offer.target else {
            fail(Window.changed)
            return
        }
        endVoiceReview()
        launchReview = nil
        if live != nil, let browser = installedBrowser(review.name) {
            navigate(.open, original: review.offer.prompt, browser: browser)
            return
        }
        do {
            endEditing()
            guard operation == id else { return }
            try perform(.launch(review.name), nil, nil) { [weak self] error in
                guard let self, self.operation == id else { return }
                if let error {
                    self.fail(error)
                } else {
                    self.resetOperation()
                    self.status = "Opened " + review.name
                    self.remember(review.offer.prompt, self.status, in: self.front())
                    self.complete(self.status)
                }
            }
        } catch { fail(error) }
    }

    func offer(_ command: String, target: Target?) {
        if micOn && !useTerra {
            complete(
                "Couldn’t match “" + String(command.prefix(90)) + "”. Enable Terra AI for natural language.")
            return
        }
        let offer = TextOffer(id: operation, prompt: command, target: target)
        textOffer = offer
        if let target, let window = try? currentWindow(target) {
            sharing = Sharing(id: operation, prompt: command, window: window, planner: planner)
        }
        status = "Ask OpenAI Terra about this command?"
        timeout(operation, seconds: 60)
        if useTerra { askTerra(offer.id) }
    }

    func askTerra(_ id: UUID) {
        guard let offer = textOffer, offer.id == id, operation == id else { return }
        textOffer = nil
        interpreting = offer
        let screenOption = sharing
        sharing = nil
        planning = true
        status = "Terra is interpreting the command · Text only"
        timeout(id, seconds: 40)
        pending = Task {
            do {
                try Task.checkCancellation()
                let text = useTerra ? try conversation.prompt(offer.prompt, in: offer.target) : offer.prompt
                let request = PlanRequest(prompt: text, png: nil)
                let result = try await planner.plan(request)
                guard operation == id, !Task.isCancelled else { return }
                guard front() == offer.target else { throw Window.changed }
                if let window = screenOption?.window, try currentWindow(window.target) != window {
                    throw Window.changed
                }
                interpreting = nil
                planning = false
                let proposal = try Proposal.decodeText(result, zone: request.zone)
                if interactedDuringRequest {
                    // Answers and new, explicitly reviewed browser requests do not
                    // act on a focus or selection that may have changed.
                    switch proposal {
                    case .answer, .act(.browser): break
                    default: throw Window.changed
                    }
                }
                try present(proposal, offer: offer, screenOption: screenOption)
            } catch {
                if operation == id {
                    input = offer.prompt
                    fail(error)
                }
            }
        }
    }

    private func present(_ proposal: Proposal, offer: TextOffer, screenOption: Sharing?) throws {
        let id = offer.id
        let source = live == nil ? "Terra · " : ""
        switch proposal {
        case .observe:
            guard let screenOption else { throw Failure("Focus a visible window and try again.") }
            sharing = screenOption
            status = "Terra needs to see the current window. Review it before sharing."
            timeout(id, seconds: 60)
            askByVoice(.share, "Share the \(screenOption.window.target.name) window once with OpenAI Terra?")
        case .act(.launch(let name)):
            launchReview = LaunchReview(offer: offer, name: name)
            if let native = try? Commands.parse(offer.prompt), matches(native, .launch(name)) {
                approveLaunch(id)
                return
            }
            status = source + "Open " + name + "?"
            timeout(id, seconds: 30)
            askByVoice(.launch, status)
        case .act(.browser(let command)):
            if case .calendar(let draft) = command { try draft.validateTime() }
            browserReview = BrowserReview(
                offer: offer, command: command, window: screenOption?.window)
            status = source + command.description
            if case .calendar = command {
                status += ". Opening shares these details with Google. Save in Calendar to create."
            }
            timeout(id, seconds: 30)
            askByVoice(.browser, status)
        case .act(let action):
            guard let target = offer.target else { throw Window.changed }
            if case .type = action, try waitForEditor(action, target) { return }
            try confirm(action, target: target)
        case .answer(let text):
            answer(text, to: offer.prompt, in: offer.target)
        default: throw Failure("Unsupported command.")
        }
    }

    func approveBrowser(_ id: UUID) {
        guard let review = browserReview, review.offer.id == id, id == operation else { return }
        guard front() == review.offer.target else {
            fail(Window.changed)
            return
        }
        if let window = review.window, (try? currentWindow(window.target)) != window {
            fail(Window.changed)
            return
        }
        endVoiceReview()
        browserReview = nil
        navigate(review.command, original: review.offer.prompt, browser: sessionBrowser)
    }

    var prepareEditor: (Target) throws -> Bool = BrowserInput.prepareEditor
    var editable: (AXUIElement) -> Bool = Desktop.editable

    private func waitForEditor(_ action: Action, _ target: Target) throws -> Bool {
        guard try prepareEditor(target) else { return false }
        let window = try currentWindow(target)
        let id = operation
        planning = true
        status = "Checking the editor in " + target.name + "…"
        pending = Task { [weak self] in
            guard let self else { return }
            do {
                for _ in 0..<12 {
                    try Task.checkCancellation()
                    guard operation == id, front() == target, try currentWindow(target) == window
                    else { throw Window.changed }
                    if let field = try? focused(target), editable(field) {
                        planning = false
                        try confirm(
                            action, target: target, editor: Approval(id: id, window: window, focus: field))
                        return
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw Failure(
                    "Focus a writable text field in " + target.name + " and try again. No text sent.")
            } catch {
                if operation == id && !Task.isCancelled { fail(error) }
            }
        }
        return true
    }

    private func confirm(_ action: Action, target: Target, editor: Approval? = nil) throws {
        if action == .key(.closeTab) || action == .key(.newTab) {
            guard isBrowser(target) else { throw Failure("Focus a web browser first.") }
        }
        submission =
            try editor ?? Approval(id: operation, window: currentWindow(target), focus: focused(target))
        pendingInput = action
        switch action {
        case .type(let text): status = "Insert “\(text)” in \(target.name)?"
        case .closeWindow: status = "Close the front window of " + target.name + "?"
        case .key(.enter): status = "Press Enter in \(target.name)? This may submit a form or run a command."
        case .key(.closeTab):
            status = "Close the current tab in \(target.name)? The last tab may close the window."
        default: status = "Terra · \(action.description) in \(target.name)?"
        }
        timeout(operation, seconds: micOn ? 30 : 15)
        askByVoice(.input, status)
    }

    var isBrowser: (Target) -> Bool = { target in
        guard let app = NSRunningApplication(processIdentifier: target.pid)?.bundleURL else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
            .contains { $0.standardizedFileURL == app.standardizedFileURL }
    }

    var confirmationTitle: String {
        switch pendingInput {
        case .type: return "Confirm insertion"
        case .key(.enter): return "Confirm Enter"
        case .key(.closeTab): return "Close tab"
        default: return "Confirm " + pendingInput.description
        }
    }

    private(set) var pendingInput = Action.key(.enter)

    func share(_ id: UUID) {
        guard let sharing, id == operation, sharing.id == id else { return }
        endVoiceReview()
        self.sharing = nil
        textOffer = nil
        planning = true
        status = "Checking \(sharing.window.target.name)…"
        timeout(id, seconds: 40)
        pending = Task {
            do {
                try Task.checkCancellation()
                let frame = try await capture(sharing.window)
                guard operation == id, !Task.isCancelled else { return }
                guard frame.window == sharing.window,
                    try currentWindow(sharing.window.target) == frame.window
                else { throw Window.changed }
                if let previous = sharing.previous, previous == frame.snapshot.digest {
                    throw Failure("The window did not change. Stopped to avoid repeating an action.")
                }
                status = "Waiting for \(sharing.planner.destination)…"
                let prompt =
                    useTerra
                    ? try conversation.prompt(sharing.instruction, in: frame.window.target)
                    : sharing.instruction
                let png = try await frame.snapshot.png()
                guard operation == id, !Task.isCancelled else { return }
                guard try currentWindow(frame.window.target) == frame.window else { throw Window.changed }
                let result = try await sharing.planner.plan(
                    PlanRequest(prompt: prompt, png: png))
                guard operation == id, !Task.isCancelled else { return }
                guard try currentWindow(frame.window.target) == frame.window else { throw Window.changed }
                let proposal = try Proposal.decode(result, bounds: frame.window.bounds)
                planning = false
                switch proposal {
                case .act(let action):
                    review = Review(id: id, action: action, frame: frame, request: sharing)
                    status = "\(frame.window.target.name) · \(action.description)"
                    timeout(id, seconds: 30)
                    askByVoice(.visual(review?.canContinue == true), status)
                case .answer(let text):
                    answer(text, to: sharing.prompt, in: frame.window.target)
                case .observe: throw Failure("Unexpected second capture request.")
                case .done:
                    complete("Model reports completion.")
                }
            } catch { if id == operation { fail(error) } }
        }
    }

    func approve(_ id: UUID, continuing: Bool = false) {
        guard let review, id == operation, review.id == id else { return }
        endVoiceReview()
        self.review = nil
        planning = true
        status = "Verifying window…"
        timeout(id, seconds: 6)
        pending = Task {
            do {
                try Task.checkCancellation()
                let window = review.frame.window
                let fresh = try await capture(window)
                guard operation == id, !Task.isCancelled else { return }
                guard review.frame.matches(fresh), try currentWindow(window.target) == window else {
                    throw Window.changed
                }
                endEditing()
                guard operation == id else { return }
                if case .type = review.action { beginInsertion() }
                try perform(
                    review.action, window.target,
                    Approval(
                        id: id, window: window, focus: fresh.focus,
                        current: { [weak self] in self?.operation == id })
                ) { [weak self] error in
                    guard let self, self.operation == id else { return }
                    if let error {
                        self.fail(error)
                    } else if continuing && review.canContinue {
                        self.next(after: review)
                    } else {
                        self.resetOperation()
                        if case .click = review.action {
                            self.remember(
                                review.request.prompt, "Sent " + review.action.description, in: window.target)
                        }
                        self.complete("Sent to " + window.target.name)
                    }
                }
            } catch { if id == operation { fail(error) } }
        }
    }

    private func next(after review: Review) {
        resetOperation()
        let id = operation
        let previous = review.request
        let next = Sharing(
            id: id, prompt: previous.prompt, window: previous.window,
            planner: previous.planner, history: previous.history + [review.action.contextDescription],
            previous: review.frame.snapshot.digest)
        planning = true
        status = "Checking for changes…"
        showPanel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard operation == id, !Task.isCancelled else { return }
            sharing = next
            share(id)
        }
    }

    func fail(_ error: Error) {
        if (micOn || live != nil) && !listening {
            input = ""
            complete(error.localizedDescription)
        } else {
            stop()
            status = error.localizedDescription
        }
        showPanel()
    }
}
