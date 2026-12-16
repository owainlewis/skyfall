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
    @Published var status = "Click Talk and say “Open browser”. Pause to run. Stop ends listening."
    @Published var listening = false
    @Published var shortcutWarning = ""
    @Published private(set) var needsAccessibility = false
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
    var talkTitle: String {
        if preparing { return "Starting…" }
        if recording { return "Listening" }
        return listening ? "Finishing…" : "Talk"
    }
    private var speechTarget: Target?
    var listeningInFrontApp: Bool { listening && speechTarget == front() }
    private var pause: Task<Void, Never>?
    private var pausePhrase: String?
    private var heardDictation = false
    private var lastSound: ContinuousClock.Instant?
    private var autoFinishing = false
    private var followUp = false
    private var lastSite: (Target, BrowserCommand.Site, ContinuousClock.Instant)?
    func clearSite() { lastSite = nil }
    var pauseDelay: Duration = .milliseconds(850)
    var openBrowser: (URL?, URL?) async throws -> Target = BrowserCommand.openDefault
    var installedBrowser: (String) -> URL? = BrowserCommand.installedBrowser
    private var sessionBrowser: URL?
    @Published private(set) var openingBrowser = false

    func stop() {
        forget?.cancel()
        conversation = Conversation()
        lastSite = nil
        resetOperation()
        status = "Stopped"
    }

    private func resetOperation() {
        voiceReply.stop()
        if launchReview != nil { launchReview = nil }
        operation = UUID()
        if planning { planning = false }
        if review != nil { review = nil }
        if textOffer != nil { textOffer = nil }
        if browserReview != nil { browserReview = nil }
        if submission != nil { submission = nil }
        if sharing != nil { sharing = nil }
        if openingBrowser { openingBrowser = false }
        autoFinishing = false
        followUp = false
        sessionBrowser = nil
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

    func hide() {
        stop()
        hidePanel()
    }

    func voice() {
        if listening {
            guard recording else { return }
            pause?.cancel()
            recording = false
            status = "Finishing on-device transcription…"
            timeout(operation, seconds: 6)
            speech.finish()
            return
        }
        startListening()
    }

    private func startListening(followUp: Bool = false, browser: URL? = nil) {
        resetOperation()
        self.followUp = followUp
        sessionBrowser = browser
        let id = operation
        speechTarget = front()
        preparing = true
        listening = true
        status = "Checking on-device English speech…"
        pending = Task { [weak self] in
            guard let self, self.operation == id else { return }
            do {
                try await self.speech.start { [weak self] event in
                    guard let self, self.operation == id else { return }
                    switch event {
                    case .ready:
                        self.preparing = false
                        self.recording = true
                        self.status =
                            followUp
                            ? "Listening for another browser command · Stop to end"
                            : "Listening… Speak, then pause to run."
                        self.timeout(id, seconds: followUp ? 15 : 30)
                    case .sound:
                        if self.recording { self.lastSound = .now }
                    case .partial(let words):
                        if self.recording { self.heard(words, id: id) }
                    case .final(let words):
                        self.submitSpeech(words, automatic: self.recording || self.autoFinishing)
                    case .failed(let message): self.fail(Failure(message))
                    }
                }
            } catch { if self.operation == id { self.fail(error) } }
        }
    }

    // A stable partial can request finalization. Only the final result can navigate.
    private func heard(_ words: String, id: UUID) {
        let message = "Hearing “" + String(words.prefix(160)) + "” · Pause to run"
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
            self.autoFinishing = true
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

    private func submitSpeech(_ words: String, automatic: Bool) {
        guard front() == speechTarget else {
            fail(Window.changed)
            return
        }
        let action = try? Commands.parse(words)
        input = words
        // Browser playback can be picked up by the automatically reopened mic.
        // It must not start an app, type text, submit a form or initiate a model call.
        if automatic && followUp && !browserFollowUp(action) {
            resetOperation()
            status = "Browser listening ended. Review this other request before pressing Run."
            return
        }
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
        if automatic, case .launch(let name) = action, let browser = installedBrowser(name) {
            input = ""
            resetOperation()
            navigate(.open, original: words, resume: true, browser: browser)
            return
        }
        let resume: Bool
        if case .browser = action { resume = true } else { resume = followUp }
        submit(resume: automatic && resume, browser: sessionBrowser)
    }

    private func navigate(_ command: BrowserCommand, original: String, resume: Bool, browser: URL? = nil) {
        let id = operation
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
                let app = try await openBrowser(destination.url, browser)
                guard operation == id, !Task.isCancelled else { return }
                // Launch Services may complete just before the browser becomes active.
                if resume {
                    for _ in 0..<60 where front() != app {
                        try await Task.sleep(for: .milliseconds(50))
                        guard operation == id, !Task.isCancelled else { return }
                    }
                }
                remember(original, "Sent to " + app.name + ": " + command.description, in: app)
                lastSite = destination.site.map { (app, $0, .now.advanced(by: .seconds(120))) }
                if resume && front() == app {
                    startListening(followUp: true, browser: browser)
                } else {
                    resetOperation()
                    status = "Sent to " + app.name + " · " + command.description
                }
            } catch {
                if operation == id {
                    input = original
                    fail(error)
                }
            }
        }
    }

    func timeout(_ id: UUID, seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.operation == id else { return }
            if self.followUp && self.recording {
                self.stop()
                self.status = "Browser voice session ended. Click Talk to start again."
            } else {
                self.fail(Failure("Timed out. Try again."))
            }
        }
    }

    var front: () -> Target? = { Target.front }
    var perform: (Action, Target?, Approval?, @escaping (Error?) -> Void) throws -> Void = Desktop.perform

    func submit(resume: Bool = false, browser: URL? = nil) {
        guard !input.isEmpty else { return }
        let command = input
        resetOperation()
        input = ""
        let id = operation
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
            if useTerra, Commands.safe(command), !command.contains(where: { "/:@".contains($0) }) {
                offer(command, target: target)
            } else {
                input = command
                fail(error)
            }
            return
        }
        do {
            if case .browser(let request) = action {
                navigate(request, original: command, resume: resume, browser: browser)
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
            if case .key = action { clearSite() }
            endEditing()
            guard operation == id else { return }
            try perform(action, target, nil) { [weak self] error in
                guard let self, self.operation == id else { return }
                if let error {
                    self.input = command
                    self.fail(error)
                    return
                }
                if case .type = action {
                    self.status = "Inserted text."
                    return
                }
                if case .launch(let name) = action {
                    self.status = "Opened " + name + " · Click Talk for another command."
                } else {
                    self.status = "Sent · " + action.description
                }
                self.remember(command, action.description, in: self.front())
                if resume && self.front() == target {
                    self.startListening(followUp: true, browser: browser)
                }
            }
        } catch is Desktop.AppNotFound {
            guard operation == id else { return }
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

    @Published var submission: Approval?
    var focused: (Target) throws -> AXUIElement = Desktop.focus

    func enter(_ id: UUID) {
        guard let submission, submission.id == id, operation == id else { return }
        self.submission = nil
        do {
            let target = submission.window.target
            guard try currentWindow(target) == submission.window,
                try CFEqual(focused(target), submission.focus)
            else { throw Window.changed }
            endEditing()
            guard id == operation else { return }
            try perform(pendingInput, target, submission) { [weak self] error in
                guard let self, id == self.operation else { return }
                if let error {
                    self.fail(error)
                } else {
                    self.stop()
                    self.status = "Sent to " + target.name
                }
            }
        } catch { fail(error) }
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
    var supervised: Bool { !conversation.isEmpty || busy || (speakReplies && status.hasPrefix("Terra · ")) }
    var busy: Bool {
        launchReview != nil || openingBrowser || textOffer != nil || browserReview != nil || planning
            || submission != nil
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
    }

    @Published var textOffer: TextOffer?
    @Published var browserReview: BrowserReview?
    @Published var useTerra = false {
        didSet {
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
        if speakReplies { speak(text) }
    }

    func approveLaunch(_ id: UUID) {
        guard let review = launchReview, review.offer.id == id, id == operation else { return }
        guard front() == review.offer.target else {
            fail(Window.changed)
            return
        }
        launchReview = nil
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
                }
            }
        } catch { fail(error) }
    }

    func offer(_ command: String, target: Target?) {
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
        let screenOption = sharing
        sharing = nil
        planning = true
        status = "Terra is interpreting the command · Text only"
        timeout(id, seconds: 40)
        pending = Task {
            do {
                try Task.checkCancellation()
                let text = useTerra ? try conversation.prompt(offer.prompt, in: offer.target) : offer.prompt
                let result = try await planner.plan(PlanRequest(prompt: text, png: nil))
                guard operation == id, !Task.isCancelled else { return }
                guard front() == offer.target else { throw Window.changed }
                if let window = screenOption?.window, try currentWindow(window.target) != window {
                    throw Window.changed
                }
                planning = false
                switch try Proposal.decodeText(result) {
                case .observe:
                    guard let screenOption else { throw Failure("Focus a visible window and try again.") }
                    sharing = screenOption
                    status = "Terra needs to see the current window. Review it before sharing."
                    timeout(id, seconds: 60)
                case .act(.launch(let name)):
                    launchReview = LaunchReview(offer: offer, name: name)
                    status = "Terra · Open " + name + "?"
                    timeout(id, seconds: 30)
                case .act(.browser(let command)):
                    browserReview = BrowserReview(offer: offer, command: command)
                    status = "Terra · " + command.description
                    timeout(id, seconds: 30)
                case .act(let action):
                    guard let target = offer.target else { throw Window.changed }
                    try confirm(action, target: target)
                case .answer(let text):
                    answer(text, to: offer.prompt, in: offer.target)
                default: throw Failure("Unsupported command.")
                }
            } catch {
                if operation == id {
                    input = offer.prompt
                    fail(error)
                }
            }
        }
    }

    func approveBrowser(_ id: UUID) {
        guard let review = browserReview, review.offer.id == id, id == operation else { return }
        guard front() == review.offer.target else {
            fail(Window.changed)
            return
        }
        browserReview = nil
        navigate(review.command, original: review.offer.prompt, resume: false)
    }

    private func confirm(_ action: Action, target: Target) throws {
        if action == .key(.closeTab) || action == .key(.newTab) {
            guard isBrowser(target) else { throw Failure("Focus a web browser first.") }
        }
        submission = try Approval(id: operation, window: currentWindow(target), focus: focused(target))
        pendingInput = action
        switch action {
        case .key(.enter): status = "Press Enter in \(target.name)? This may submit a form or run a command."
        case .key(.closeTab):
            status = "Close the current tab in \(target.name)? The last tab may close the window."
        default: status = "Terra · \(action.description) in \(target.name)?"
        }
        timeout(operation, seconds: 15)
    }

    var isBrowser: (Target) -> Bool = { target in
        guard let app = NSRunningApplication(processIdentifier: target.pid)?.bundleURL else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
            .contains { $0.standardizedFileURL == app.standardizedFileURL }
    }

    private(set) var pendingInput = Action.key(.enter)

    func share(_ id: UUID) {
        guard let sharing, id == operation, sharing.id == id else { return }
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
                case .answer(let text):
                    answer(text, to: sharing.prompt, in: frame.window.target)
                case .observe: throw Failure("Unexpected second capture request.")
                case .done:
                    stop()
                    status = "Model reports completion."
                }
            } catch { if id == operation { fail(error) } }
        }
    }

    func approve(_ id: UUID, continuing: Bool = false) {
        guard let review, id == operation, review.id == id else { return }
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
                try perform(
                    review.action, window.target, Approval(id: id, window: window, focus: fresh.focus)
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
                        self.status = "Sent to " + window.target.name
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
        stop()
        status = error.localizedDescription
        showPanel()
    }
}
