import AppKit
import CryptoKit

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@MainActor
final class Controller: ObservableObject {
    @Published var focus = UUID()
    @Published var input = ""
    @Published var status = "Type a command or press ⌃⌥Space to speak."
    @Published var listening = false
    @Published var shortcutWarning = ""
    var showPanel: () -> Void = {}
    var hidePanel: () -> Void = {}
    private(set) var operation = UUID()
    private var pending: Task<Void, Never>?

    lazy var speech: SpeechInput = systemSpeech()
    private var timer: Task<Void, Never>?
    private var recording = false
    private var earlyResult: String?
    private var speechTarget: Target?

    func stop() {
        operation = UUID()
        planning = false
        review = nil
        submission = nil
        sharing = nil
        pending?.cancel()
        pending = nil
        timer?.cancel()
        timer = nil
        if listening { speech.cancel() }
        recording = false
        earlyResult = nil
        listening = false
        status = "Stopped"
    }

    func hide() {
        stop()
        hidePanel()
    }

    func voice() {
        if listening {
            guard recording else {
                stop()
                return
            }
            recording = false
            if let earlyResult {
                submitSpeech(earlyResult)
                return
            }
            status = "Finishing on-device transcription…"
            timeout(operation, seconds: 6)
            speech.finish()
            return
        }
        stop()
        let id = operation
        speechTarget = front()
        listening = true
        status = "Checking on-device English speech…"
        pending = Task { [weak self] in
            guard let self, self.operation == id else { return }
            do {
                try await self.speech.start { [weak self] event in
                    guard let self, self.operation == id else { return }
                    switch event {
                    case .ready:
                        self.recording = true
                        self.status = "Listening on device · Press ⌃⌥Space to finish"
                        self.timeout(id, seconds: 30)
                    case .partial(let words):
                        if self.recording { self.status = "Listening · " + String(words.prefix(160)) }
                    case .final(let words):
                        if self.recording {
                            self.earlyResult = words
                            self.status = "Heard “" + String(words.prefix(140)) + "” · Press ⌃⌥Space to run"
                            self.speech.cancel()
                        } else {
                            self.submitSpeech(words)
                        }
                    case .failed(let message): self.fail(Failure(message))
                    }
                }
            } catch { if self.operation == id { self.fail(error) } }
        }
    }

    private func submitSpeech(_ words: String) {
        guard front() == speechTarget else {
            fail(Failure("The active app changed."))
            return
        }
        input = words
        submit()
    }

    func timeout(_ id: UUID, seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.operation == id else { return }
            self.fail(Failure("Timed out. Try again."))
        }
    }

    var front: () -> Target? = { Target.front }
    var perform: (Action, Target?, Approval?, @escaping (Error?) -> Void) throws -> Void = Desktop.perform

    func submit() {
        let command = input
        stop()
        input = ""
        let id = operation
        let target = front()
        do {
            guard
                try Commands.dispatch(
                    command,
                    perform: { action in
                        if action == .key(.enter) {
                            guard let target else { throw Window.changed }
                            submission = try Approval(
                                id: id, window: currentWindow(target), focus: focused(target))
                            status = "Press Enter in \(target.name)? This may submit a form or run a command."
                            timeout(id, seconds: 15)
                            return
                        }
                        hidePanel()
                        guard operation == id else { return }
                        try perform(action, target, nil) { [weak self] error in
                            guard let self, self.operation == id else { return }
                            if let error {
                                self.fail(error)
                            } else {
                                self.status = "Sent · " + action.description
                            }
                        }
                    })
            else {
                try offer(command, target: target)
                return
            }
        } catch { fail(error) }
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
            hidePanel()
            guard id == operation else { return }
            try perform(.key(.enter), target, submission) { [weak self] error in
                guard let self, id == self.operation else { return }
                if let error {
                    self.fail(error)
                } else {
                    self.stop()
                    self.status = "Sent Enter to " + target.name
                }
            }
        } catch { fail(error) }
    }

    let terra = Terra()
    var planner: Planner?
    @Published var compatible = UserDefaults.standard.bool(forKey: "compatible") {
        didSet {
            stop()
            UserDefaults.standard.set(compatible, forKey: "compatible")
        }
    }
    @Published var endpoint =
        ProcessInfo.processInfo.environment["SKYFALL_ENDPOINT"] ?? UserDefaults.standard.string(
            forKey: "endpoint") ?? Compatible.local
    @Published var model =
        ProcessInfo.processInfo.environment["SKYFALL_MODEL"] ?? UserDefaults.standard.string(forKey: "model")
        ?? Compatible.example

    func selected() throws -> Planner {
        if let planner { return planner }
        guard compatible else { return terra }
        let server = try Compatible(endpoint: endpoint, model: model)
        UserDefaults.standard.set(endpoint, forKey: "endpoint")
        UserDefaults.standard.set(model, forKey: "model")
        return server
    }
    var currentWindow: (Target) throws -> Window = Window.current
    var capture: (Window) async throws -> Frame = { try await $0.capture() }
    @Published var sharing: Sharing?
    @Published var review: Review?
    @Published var planning = false
    var supervised: Bool { planning || submission != nil || sharing != nil || review != nil || listening }

    func offer(_ command: String, target: Target?) throws {
        guard let target else { throw Failure("Choose a window in another app first.") }
        let window = try currentWindow(target)
        let provider = try selected()
        sharing = Sharing(id: operation, prompt: command, window: window, planner: provider)
        status =
            "Send this command and a screenshot of \(target.name)’s front window to \(provider.destination)?"
        timeout(operation, seconds: 60)
    }

    func share(_ id: UUID) {
        guard let sharing, id == operation, sharing.id == id else { return }
        self.sharing = nil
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
                if let previous = sharing.previous, previous == SHA256.hash(data: frame.png) {
                    throw Failure("The window did not change. Stopped to avoid repeating an action.")
                }
                status = "Waiting for \(sharing.planner.destination)…"
                let result = try await sharing.planner.plan(
                    PlanRequest(prompt: sharing.instruction, png: frame.png))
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
                    stop()
                    status = "Model · " + text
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
                hidePanel()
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
                        self.stop()
                        self.status = "Sent to " + window.target.name
                    }
                }
            } catch { if id == operation { fail(error) } }
        }
    }

    private func next(after review: Review) {
        stop()
        let id = operation
        let previous = review.request
        let next = Sharing(
            id: id, prompt: previous.prompt, window: previous.window,
            planner: previous.planner, history: previous.history + [review.action.description],
            previous: SHA256.hash(data: review.frame.png))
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
