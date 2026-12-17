import SwiftUI

@MainActor final class LiveBrowser: ObservableObject {
    @Published private(set) var page: BrowserSurface?
    @Published private(set) var voice: Realtime?
    @Published private(set) var status = "Choose a site to share with OpenAI."
    @Published private(set) var ready = false
    @Published private(set) var busy = false
    @Published var input = ""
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
        status = "Loading…"
        paint = !reading
        page = tab
        tab.closed = { [weak self] in self?.stop() }
        tab.failed = { [weak self] message in
            self?.stop()
            self?.status = message
        }
        tab.open()
        work = Task { [weak self] in
            for _ in 0..<200 {
                guard self?.page === tab, !Task.isCancelled else { return }
                if tab.latest != nil {
                    self?.ready = true
                    self?.status =
                        reading
                        ? "Ask about the page or open a visible article." : "Try “Draw a dog in the browser”."
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard self?.page === tab, !Task.isCancelled else { return }
            self?.stop()
            self?.status = "Browser didn’t load. Check the site and retry."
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
        status = "Sharing ended."
    }

    func mute() {
        speechID = nil
        voice?.stop()
        voice = nil
    }

    func halt() {
        guard ready else { return }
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
        guard ready, voice == nil else { return }
        optedIntoVoice = true
        voice = session
        session.onFailure = { [weak self, weak session] message in
            guard let self, let session, self.voice === session else { return }
            self.cancel()
            self.mute()
            self.status = message
        }
        session.onSpeech = { [weak self] in
            guard let self else { return }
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
            } else if !self.spokenWhileBusy {
                guard let target = self.page?.latest, self.spokenRevision == target.revision,
                    self.spokenURL == target.url
                else {
                    self.status = "The browser changed while listening. Ask again."
                    return
                }
                self.submit(text)
            }
        }
        if let key { session.start(key: key) }
    }

    func submit(_ words: String) {
        guard ready, !busy, Commands.safe(words), let page else { return }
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
        status = "Working on “" + words + "”"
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
                    let applying = ContinuousClock.now
                    planningTime = start.duration(to: applying)
                    result = try await page.apply(plan, to: target)
                    guard generation == id, !Task.isCancelled else { return }
                    if case .draw = plan {
                        drawings += 1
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
                Label("Live browser", systemImage: "globe").font(.headline)
                Spacer()
                if session.busy {
                    ProgressView().controlSize(.small)
                    Button("Stop") { session.halt() }
                } else if session.ready && session.paint {
                    Button("Save PNG") { Task { await session.save() } }
                }
                Button(session.page == nil ? "Back" : "End & close", action: close)
            }
            Text(verbatim: session.status).lineLimit(5).fixedSize(horizontal: false, vertical: true)
            if session.page == nil {
                Text(
                    "Skyfall samples only this private browser. Each visual request sends your words and a current view to OpenAI via Codex. Closing discards the session."
                ).font(.callout)
                HStack {
                    Button("Share JS Paint") { session.open(reading: false) }.buttonStyle(.borderedProminent)
                    Button("Share Wikipedia") { session.open(reading: true) }
                }
            } else if session.ready {
                TextField("Ask about this page…", text: $session.input)
                    .focused($typing).onSubmit { session.submit(session.input) }
                    .disabled(session.busy).onAppear { typing = true }
                HStack {
                    if session.voice != nil || Realtime.key() != nil {
                        Button(session.voice == nil ? "Start voice" : "Mute") { session.toggleVoice() }
                        if let voice = session.voice {
                            DesktopVoiceStatus(voice: voice)
                        } else {
                            Text("Voice streams to OpenAI when on.").font(.caption)
                        }
                    }
                    Spacer()
                    Button("Show browser") { session.page?.show() }
                }
                Label("Browser views shared on request · Closing discards edits", systemImage: "eye").font(
                    .caption)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }
}
