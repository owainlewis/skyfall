import Carbon
import SwiftUI

#if !CHECKS
    @main
    enum Skyfall {
        @MainActor static func main() {
            if CommandLine.arguments.dropFirst().first == "--codex" {
                do { print(try DesktopChannel.request(Array(CommandLine.arguments.dropFirst(2)))) } catch {
                    print("stop")
                    exit(1)
                }
                return
            }
            let app = NSApplication.shared
            let delegate = WidgetDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }
#endif

final class CommandPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            let editor = firstResponder as? NSTextView
        {
            switch event.charactersIgnoringModifiers {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "v": editor.pasteAsPlainText(nil)
            case "x": editor.cut(nil)
            case "z": editor.undoManager?.undo()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 160),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }
}

@MainActor
final class WidgetDelegate: NSObject, NSApplicationDelegate {
    let state = Controller()
    let panel = CommandPanel()
    private var item: NSStatusItem!
    private var shortcuts: [EventHotKeyRef] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "Skyfall")
        item.button?.target = self
        item.button?.action = #selector(raisePanel)
        item.button?.toolTip = "Skyfall · Control + Option + K"
        let preferences = UserDefaults.standard
        state.realtimeEnabled = Realtime.key() != nil && !preferences.bool(forKey: "localVoice")
        if preferences.bool(forKey: "terraChat") { state.useTerra = true }
        state.speakReplies = preferences.bool(forKey: "speakReplies")
        if state.realtimeEnabled { state.stop() }
        let view = NSHostingView(rootView: Widget(state: state))
        view.safeAreaRegions = []
        view.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        if let visible = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(
                NSPoint(
                    x: visible.maxX - panel.frame.width - 16,
                    y: visible.maxY - 12))
        }
        state.endEditing = { [weak self] in
            guard let panel = self?.panel else { return }
            panel.makeFirstResponder(nil)
        }
        state.showPanel = { [weak self] in self?.show() }
        state.hidePanel = { [weak self] in self?.panel.orderOut(nil) }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel])
        {
            [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) {
                self?.interrupted()
            }
        }
        registerKeys()
        show()
    }

    @objc func activated() {
        state.refreshPermissions()
        // Opening the default browser is an expected focus change. The controller
        // resumes only after matching the process returned by Launch Services.
        if !state.openingBrowser && !state.listeningInFrontApp { interrupted() }
    }

    func interrupted() {
        // A system permission sheet temporarily activates another app.
        // The controller still rechecks the original target before submission.
        state.clearSite()
        state.interrupted()
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.stop()
        state.terra.close()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func show() {
        state.refreshPermissions()
        panel.makeKeyAndOrderFront(nil)
        state.focus = UUID()
    }

    @objc func raisePanel() { show() }

    func toggle() {
        if panel.isVisible { state.hide() } else { show() }
    }

    func registerKeys() {
        var type = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var key = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
                        == noErr,
                    key.signature == 0x534B_5946
                else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated {
                    guard let delegate = NSApp.delegate as? WidgetDelegate else { return }
                    switch key.id {
                    case 1: delegate.toggle()
                    case 2:
                        delegate.show()
                        if delegate.state.browserSession == nil && delegate.state.desktop == nil
                            && delegate.state.realtimeEnabled
                            && !delegate.state.micOn
                            && !UserDefaults.standard.bool(forKey: "startedCloudVoice")
                        {
                            delegate.state.status = "Choose Start voice to stream audio to OpenAI."
                        } else {
                            delegate.state.voice()
                        }
                    case 3: delegate.state.emergencyStop()
                    default: break
                    }
                }
                return noErr
            }, 1, &type, nil, nil)
        for (index, code) in [kVK_ANSI_K, kVK_Space, kVK_Escape].enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x534B_5946, id: UInt32(index + 1))
            if result == noErr,
                RegisterEventHotKey(
                    UInt32(code), UInt32(controlKey | optionKey),
                    id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref
            {
                shortcuts.append(ref)
            } else {
                state.shortcutWarning +=
                    [" Control + Option + K", " Control + Option + Space", " Control + Option + Escape"][
                        index]
            }
        }
    }
}

struct Widget: View {
    @ObservedObject var state: Controller
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var theme
    @StateObject private var standby = Realtime()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.briefSettings {
                BriefSettings(state: state)
            } else if let browser = state.browserSession {
                LiveBrowserShelf(session: browser, close: state.stop)
            } else if let desktop = state.desktop {
                ComputerUseShelf(session: desktop, close: state.stop)
            } else if state.realtimeEnabled {
                VoiceShelf(state: state, session: state.live ?? standby)
            } else {
                HStack {
                    Image(systemName: "waveform")
                        .font(.headline).foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    Text("Skyfall").font(.headline)
                        .help("\(Bundle.main.bundlePath) · PID \(getpid())")
                    Spacer()
                    Toggle("Terra AI", isOn: $state.useTerra)
                        .onChange(of: state.useTerra) {
                            UserDefaults.standard.set(state.useTerra, forKey: "terraChat")
                        }
                        .toggleStyle(.switch).controlSize(.small)
                        .help(
                            "Send unfamiliar commands, the app name and recent context to OpenAI Terra. Window images always require separate permission."
                        )
                    Button {
                        state.speakReplies.toggle()
                        UserDefaults.standard.set(state.speakReplies, forKey: "speakReplies")
                    } label: {
                        Image(systemName: state.speakReplies ? "speaker.wave.2.fill" : "speaker.slash")
                    }.buttonStyle(.plain).help(
                        state.speakReplies ? "Mute spoken answers" : "Speak Terra’s answers"
                    )
                    .accessibilityLabel(state.speakReplies ? "Mute spoken answers" : "Speak Terra’s answers")
                    if state.supervised && !state.micOn {
                        Button("Clear") { state.stop() }.help(
                            "Cancel and clear context · Control + Option + Escape")
                    }
                    Button {
                        state.hide()
                    } label: {
                        Image(systemName: "chevron.down")
                    }.buttonStyle(.plain).accessibilityLabel("Hide Skyfall").help(
                        "Hide · Control + Option + K")
                    Button {
                        NSApp.terminate(nil)
                    } label: {
                        Image(systemName: "power")
                    }.buttonStyle(.plain).accessibilityLabel("Quit Skyfall").help("Quit Skyfall")
                }
                HStack(spacing: 12) {
                    Button {
                        state.voice()
                    } label: {
                        Label(state.talkTitle, systemImage: state.micOn ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 112, height: 40)
                            .background(
                                (state.micOn ? Color.red : .indigo).gradient,
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(state.talkTitle)
                        .help(
                            "Control + Option + Space toggles continuous listening. Mute cancels the current request."
                        )
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if state.recording {
                                Circle().fill(.red).frame(width: 8, height: 8)
                            } else if state.planning || state.listening || state.openingBrowser {
                                ProgressView().controlSize(.small)
                            }
                            Text(state.micStatus).font(.headline)
                            Spacer()
                            if !state.shortcutWarning.contains("Option + Space") {
                                Text("⌃ ⌥ Space").font(.caption).foregroundStyle(.secondary)
                                    .accessibilityLabel("Control plus Option plus Space")
                            }
                        }
                        Text(verbatim: state.status).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !state.micOn && !state.busy {
                    HStack {
                        TextField("Type a command and press Return", text: $state.input)
                            .textFieldStyle(.plain).font(.title3).focused($typing)
                            .onSubmit { state.submit() }
                        Image(systemName: "return").foregroundStyle(.secondary).accessibilityHidden(true)
                    }.padding(9).background(.background, in: RoundedRectangle(cornerRadius: 10))
                }
                if !state.micOn && Realtime.key() != nil {
                    Button("Use GPT Realtime") {
                        state.stop()
                        UserDefaults.standard.set(false, forKey: "localVoice")
                        state.realtimeEnabled = true
                    }
                }
            }
            if let brief = state.brief { BriefCard(brief: brief, state: state) }
            if state.browserSession == nil && state.desktop == nil && !state.briefSettings && !state.micOn
                && !state.busy
                && state.live == nil
            {
                HStack {
                    Button("Morning briefing") { state.runBrief() }
                    Button {
                        state.openBriefSettings()
                    } label: {
                        Image(systemName: "gearshape")
                    }.help("Briefing settings").accessibilityLabel("Briefing settings")
                    Spacer()
                    Menu {
                        Button("Chrome with Codex") { state.pairDesktop() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Other browsers")
                    Button("Live browser") { state.liveBrowser() }.buttonStyle(.borderedProminent)
                }.controlSize(.small)
            }
            if state.browserSession == nil && state.desktop == nil && !state.briefSettings
                && state.brief == nil && state.needsAccessibility
                && (!state.busy || state.recording)
            {
                HStack {
                    Text("Mac control blocked. Allow this copy of Skyfall in Accessibility.").font(.caption)
                    Spacer()
                    Button("Open Settings") {
                        state.stop()
                        if let url = URL(
                            string:
                                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                        ) {
                            NSWorkspace.shared.open(url)
                        }
                    }.help("Allow this Skyfall app in Accessibility, then reopen Skyfall.")
                    Button("Show app") {
                        state.stop()
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }.help("Drag this copy of Skyfall into the Accessibility list.")
                }.controlSize(.small)
            }
            if state.browserSession != nil || state.desktop != nil || state.realtimeEnabled
                || state.briefSettings
            {
                EmptyView()
            } else if state.useTerra {
                Text("While unmuted, unfamiliar speech and recent app context go to OpenAI.").font(.caption)
                    .foregroundStyle(.secondary)
            } else if !state.busy || state.recording {
                Text("Turn on Terra AI for natural language. Sends text and context to OpenAI.").font(
                    .caption
                ).foregroundStyle(.secondary)
            }
            if let pending = state.voiceReview {
                Label(
                    state.reviewListening ? pending.kind.hint : "Wait for the spoken prompt…",
                    systemImage: state.reviewListening ? "mic.fill" : "speaker.wave.2.fill"
                )
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let submission = state.submission {
                Button(
                    state.confirmationTitle
                ) { state.enter(submission.id) }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            if let offer = state.textOffer {
                Text(verbatim: offer.prompt).fixedSize(horizontal: false, vertical: true)
                Button("Ask Terra · text only") { state.askTerra(offer.id) }.buttonStyle(.borderedProminent)
            }
            if let review = state.launchReview {
                Button("Approve launch") { state.approveLaunch(review.offer.id) }.buttonStyle(
                    .borderedProminent)
            }
            if let review = state.browserReview {
                let title =
                    if case .calendar = review.command { "Open Google Calendar draft" } else {
                        "Approve in browser"
                    }
                Button(title) { state.approveBrowser(review.offer.id) }.buttonStyle(
                    .borderedProminent)
            }
            if let sharing = state.sharing, !state.planning {
                if state.textOffer == nil { Text(verbatim: sharing.prompt) }
                Button("Share \(sharing.window.target.name) window once with OpenAI Terra") {
                    state.share(sharing.id)
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
            if let review = state.review {
                Image(decorative: review.frame.snapshot.image, scale: 1).resizable().aspectRatio(
                    contentMode: .fit
                )
                .overlay {
                    if case .click(let point) = review.action {
                        GeometryReader { geo in
                            let box = review.frame.window.bounds
                            Circle().stroke(.red, lineWidth: 3).frame(width: 16, height: 16)
                                .position(
                                    x: geo.size.width * (point.x - box.minX) / box.width,
                                    y: geo.size.height * (point.y - box.minY) / box.height)
                        }
                    }
                }.frame(maxWidth: state.realtimeEnabled ? 360 : 458, maxHeight: 220)
                HStack {
                    Button("Approve once") { state.approve(review.id) }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                    if review.canContinue {
                        Button("Approve & share next window image") {
                            state.approve(review.id, continuing: true)
                        }
                    }
                    Text("\(review.request.history.count + 1)/4").foregroundStyle(.secondary)
                }
                Text(review.request.planner.destination).font(.caption)
            }
            if !state.shortcutWarning.isEmpty {
                Text("Shortcut in use. Use the buttons instead." + state.shortcutWarning).foregroundStyle(
                    .orange)
            }
        }
        .padding(16).frame(width: state.realtimeEnabled ? 400 : 500)
        .background {
            if state.realtimeEnabled {
                Color(red: 0.032, green: 0.033, blue: 0.045)
            } else {
                Rectangle().fill(.regularMaterial)
            }
        }
        .environment(\.colorScheme, state.realtimeEnabled ? .dark : theme)
        .onAppear {
            state.refreshPermissions()
            typing = true
        }
        .onChange(of: state.focus) { typing = true }
        .onExitCommand { state.emergencyStop() }
    }
}
