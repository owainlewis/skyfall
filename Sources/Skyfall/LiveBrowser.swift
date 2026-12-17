import SwiftUI

@MainActor final class LiveBrowser: ObservableObject {
    @Published private(set) var page: BrowserSurface?
    @Published private(set) var voice: Realtime?
    @Published private(set) var status = "Choose a site to share with OpenAI."
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published var input = ""
    var onReady: () -> Void = {}
    @Published private(set) var lastRequest = ""
    @Published private(set) var lastDrawing = ""
    @Published private(set) var notice = ""
    @Published private(set) var started = Date()
    private var waitingForSite = false
    private var queuedSpeech: String?
    private let planner: Planner
    private var work: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var generation = UUID()
    private var speechID: UUID?
    private var spokenWhileBusy = false
    private var spokenRevision: Int?
    private var spokenURL: URL?
    private var optedIntoVoice = false
    private(set) var planningTime = Duration.zero
    private(set) var actionTime = Duration.zero
    private(set) var frameAge = Duration.zero
    private(set) var committed = 0
    private(set) var drawings = 0
    private(set) var lastAnswer: String?

    init(planner: Planner? = nil) { self.planner = planner ?? Terra() }

    func open(reading: Bool) {
        share(BrowserPage(reading: reading), reading: reading)
    }

    func share(_ tab: BrowserSurface, reading: Bool) {
        guard page == nil else { return }
        notice = ""
        status = "Loading…"
        paint = !reading
        page = tab
        tab.closed = { [weak self] in self?.stop() }
        tab.failed = { [weak self] message in
            self?.stop()
            self?.notice = message
        }
        tab.open()
        work = Task { [weak self] in
            for _ in 0..<200 {
                guard self?.page === tab, !Task.isCancelled else { return }
                if tab.latest != nil {
                    guard let self else { return }
                    ready = true
                    status =
                        reading
                        ? "Ask about the page or open a visible article." : "Try “Draw a dog in the browser”."
                    onReady()
                    if let queuedSpeech, voice != nil {
                        self.queuedSpeech = nil
                        self.submit(queuedSpeech)
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard self?.page === tab, !Task.isCancelled else { return }
            self?.stop()
            self?.notice = "Browser didn’t load. Check the site and retry."
        }
    }

    private(set) var paint = false
    func save() async {
        guard let tab = page as? BrowserPage, !busy else { return }
        do { try await tab.exportCanvas() } catch {
            if page === tab { status = error.localizedDescription }
        }
    }

    func cancel() {
        generation = UUID()
        speechID = nil
        queuedSpeech = nil
        work?.cancel()
        work = nil
        deadline?.cancel()
        deadline = nil
        if busy { status = "Stopped. Check the page before retrying." }
        busy = false
    }

    func stop() {
        cancel()
        mute()
        (planner as? Terra)?.close()
        page?.close()
        page = nil
        optedIntoVoice = false
        paint = false
        ready = false
        input = ""
        lastAnswer = nil
        lastDrawing = ""
        lastRequest = ""
        notice = ""
        status = "Sharing ended."
    }

    func mute() {
        speechID = nil
        if queuedSpeech != nil {
            input = ""
            queuedSpeech = nil
        }
        voice?.stop()
        voice = nil
    }

    func halt() {
        guard ready else {
            stop()
            return
        }
        cancel()
        mute()
        status =
            (page as? BrowserPage)?.pendingPaste == true ? BrowserPage.recovery : "Stopped. Microphone muted."
    }

    func voiceShortcut() {
        if voice != nil || optedIntoVoice {
            toggleVoice()
        } else if ready {
            status = "Choose Start voice first. Audio streams to OpenAI."
        }
    }

    func toggleVoice() {
        if voice != nil {
            if busy { cancel() }
            mute()
            return
        }
        guard ready, let key = Realtime.key() else { return }
        startVoice(Realtime(), key: key)
    }

    func startVoice(_ session: Realtime, key: String?) {
        guard voice == nil, ready || key == nil else { return }
        optedIntoVoice = true
        voice = session
        session.onFailure = { [weak self, weak session] message in
            guard let self, let session, self.voice === session else { return }
            if self.busy { self.cancel() }
            self.mute()
            self.notice = message
        }
        session.onSpeech = { [weak self] in
            guard let self else { return }
            // A newer utterance might be Stop. Never dispatch an older queued request over it.
            if self.queuedSpeech != nil {
                self.queuedSpeech = nil
                self.input = ""
                self.status = "Listening…"
            }
            self.waitingForSite = self.page != nil && !self.ready
            let frame = self.page?.latest
            self.spokenRevision = frame?.revision
            self.spokenURL = frame?.url
            self.spokenWhileBusy = self.busy
            self.speechID = self.generation
        }
        session.onTranscript = { [weak self, weak session] text in
            guard let self, let session, self.voice === session, self.speechID == self.generation else {
                return
            }
            self.speechID = nil
            if ["stop", "cancel", "stop browser"].contains(
                text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)))
            {
                self.halt()
            } else if self.spokenWhileBusy {
                self.notice = "I missed that while working. Repeat it when ready."
            } else if self.waitingForSite {
                guard Commands.safe(text), self.queuedSpeech == nil else { return }
                if self.ready {
                    self.submit(text)
                } else {
                    self.queuedSpeech = text
                    self.input = text
                    self.status = "Opening the demo for “" + text + "”…"
                }
            } else if self.page == nil {
                self.notice = "Choose a demo before speaking."
            } else {
                guard let target = self.page?.latest, self.spokenRevision == target.revision,
                    self.spokenURL == target.url
                else {
                    self.status = "The browser changed while listening. Ask again."
                    return
                }
                self.submit(text)
            }
        }
        if let key { session.start(key: key) } else { session.switchToTranscription() }
    }

    func submit(_ words: String) {
        guard ready, !busy, let page else { return }
        guard Commands.safe(words) else {
            notice = "Use one short request on a single line."
            return
        }
        guard let target = page.latest else {
            status = "Waiting for a fresh view. Try again in a moment."
            return
        }
        input = ""
        lastAnswer = nil
        committed += 1
        busy = true
        speechID = nil
        generation = UUID()
        let id = generation
        lastRequest = words
        started = Date()
        notice = ""
        status = "Planning…"
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard self?.generation == id else { return }
            self?.cancel()
            self?.status = "Timed out. Check the page before retrying."
        }
        work = Task { [weak self] in
            guard let self, self.generation == id else { return }
            do {
                guard let current = page.latest, current.revision == target.revision,
                    current.url == target.url
                else {
                    throw Failure("The browser changed. Ask again.")
                }
                let start = ContinuousClock.now
                frameAge = target.time.duration(to: start)
                let result: String
                if case .scroll(let up) = try? Commands.parse(words) {
                    result = try await page.scroll(up: up, target: target)
                } else {
                    let request = PlanRequest(prompt: words, png: target.png, browser: true)
                    let raw = try await planner.plan(request)
                    guard generation == id, !Task.isCancelled else { return }
                    let plan = try BrowserPlan.decode(raw, for: words)
                    if case .draw = plan { status = "Applying and checking the drawing…" }
                    let applying = ContinuousClock.now
                    planningTime = start.duration(to: applying)
                    result = try await page.apply(plan, to: target)
                    guard generation == id, !Task.isCancelled else { return }
                    if case .draw = plan {
                        drawings += 1
                        lastDrawing = words
                        _ = try await page.fresh(after: .now)
                    }
                    guard generation == id, !Task.isCancelled else { return }
                    if case .answer = plan { lastAnswer = result }
                    actionTime = applying.duration(to: .now)
                }
                guard generation == id, !Task.isCancelled else { return }
                status = result
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                status = error.localizedDescription
                if input.isEmpty { input = words }
            }
            deadline?.cancel()
            busy = false
        }
    }
}

struct LiveBrowserShelf: View {
    @ObservedObject var session: LiveBrowser
    let close: () -> Void
    @FocusState private var typing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    session.page == nil
                        ? "Browser demos" : (session.paint ? "JS Paint demo" : "Wikipedia demo"),
                    systemImage: "globe"
                ).font(.headline)
                Spacer()
                if session.busy {
                    Button("Stop") { session.halt() }
                } else if session.ready && session.paint {
                    Button("Save PNG") { Task { await session.save() } }
                }
                Button(session.page == nil ? "Back" : "End & close", action: close)
            }
            if session.page == nil {
                Text("These demos open in Skyfall. For Google Chrome, go back and choose Chrome.").font(
                    .callout)
                Text("Each request shares your words and the current demo view with OpenAI through Codex.")
                    .font(.caption)
                HStack {
                    Button("Share JS Paint") { session.open(reading: false) }.buttonStyle(.borderedProminent)
                    Button("Share Wikipedia") { session.open(reading: true) }
                }
            } else {
                if session.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(session.status)
                        Spacer()
                        Text(session.started, style: .timer).monospacedDigit()
                    }
                    Text(verbatim: "“" + session.lastRequest + "”").lineLimit(2)
                    if session.paint {
                        Text("A drawing can take about 30 seconds. Keep the canvas still.").font(.caption)
                    }
                } else {
                    if !session.lastRequest.isEmpty && !session.status.contains(session.lastRequest) {
                        Text(verbatim: "“" + session.lastRequest + "”").lineLimit(2).foregroundStyle(
                            .secondary)
                    }
                    Text(verbatim: session.status).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                }
                if session.ready && !session.busy {
                    TextField("Type a request and press Return", text: $session.input)
                        .focused($typing).onSubmit { session.submit(session.input) }
                        .onAppear { typing = true }
                }
            }
            if !session.lastDrawing.isEmpty && session.lastDrawing != session.lastRequest {
                Label("Last drawing · " + session.lastDrawing, systemImage: "checkmark.circle")
                    .font(.caption).lineLimit(2)
            }
            if !session.notice.isEmpty {
                Text(verbatim: session.notice).font(.caption).foregroundStyle(.orange)
            }
            if session.ready || session.voice != nil {
                HStack {
                    if let voice = session.voice {
                        Button("Mute") { session.toggleVoice() }
                        DesktopVoiceStatus(voice: voice)
                    } else if Realtime.key() != nil {
                        Button("Start voice") { session.toggleVoice() }
                        Text("Mic off · Audio goes to OpenAI when on.").font(.caption)
                    } else {
                        Text("Voice needs an OpenAI key. Use text here.").font(.caption)
                    }
                    Spacer()
                    if session.ready {
                        Button {
                            session.page?.show()
                        } label: {
                            Image(systemName: "macwindow")
                        }
                        .help("Show demo window").accessibilityLabel("Show demo window")
                    }
                }
            }
            if session.page != nil {
                Text("Demo view shared on request · Closing discards edits").font(.caption).foregroundStyle(
                    .secondary)
            }
        }
    }
}
