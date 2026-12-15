import Carbon
import SwiftUI

#if !CHECKS
    @main
    enum Skyfall {
        @MainActor static func main() {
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
        item.button?.action = #selector(toggle)
        item.button?.toolTip = "Skyfall · Control + Option + K"
        let view = NSHostingView(rootView: Widget(state: state))
        view.safeAreaRegions = []
        view.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        panel.center()
        state.showPanel = { [weak self] in self?.show() }
        state.hidePanel = { [weak self] in self?.panel.orderOut(nil) }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(interrupted),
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

    @objc func interrupted() {
        // A system permission sheet temporarily activates another app.
        // The controller still rechecks the original target before submission.
        if state.supervised && !state.preparing { state.stop() }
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
        panel.makeKeyAndOrderFront(nil)
        state.focus = UUID()
    }

    @objc func toggle() {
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
                        delegate.state.voice()
                    case 3: delegate.state.stop()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "waveform")
                    .font(.headline).foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                Text("Skyfall").font(.headline)
                Spacer()
                Label("Terra · cloud", systemImage: "cloud")
                    .font(.callout).foregroundStyle(.secondary)
                    .help("OpenAI GPT-6.1 Terra for approved window requests only")
                Button("Stop", role: .destructive) { state.stop() }.help("Stop · Control + Option + Escape")
                    .disabled(!state.supervised)
                Button {
                    state.hide()
                } label: {
                    Image(systemName: "chevron.down")
                }.buttonStyle(.plain).accessibilityLabel("Hide Skyfall").help("Hide · Control + Option + K")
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
                    Label(state.talkTitle, systemImage: state.recording ? "checkmark" : "mic.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 130, height: 40)
                        .background(
                            (state.recording ? Color.red : .indigo).gradient,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .disabled(state.listening && !state.recording)
                    .accessibilityLabel(state.talkTitle)
                    .help("Click once to talk, then click Finish. No need to hold.")
                if !state.shortcutWarning.contains("Option + Space") {
                    Text("or").foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(["Control", "Option", "Space"], id: \.self) { key in
                            if key != "Control" { Text("+").foregroundStyle(.secondary) }
                            Text(key).font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }.accessibilityElement(children: .ignore)
                        .accessibilityLabel("Control plus Option plus Space")
                }
                Spacer()
            }
            HStack(spacing: 7) {
                if state.planning || (state.listening && !state.recording) {
                    ProgressView().controlSize(.small)
                }
                if state.recording { Circle().fill(.red).frame(width: 8, height: 8) }
                Text(verbatim: state.status).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                TextField("Or type a command…", text: $state.input)
                    .textFieldStyle(.plain).font(.title3).focused($typing)
                    .disabled(state.listening)
                    .onSubmit { state.submit() }
                Button("Run") { state.submit() }.buttonStyle(.borderedProminent)
                    .disabled(state.input.isEmpty || state.listening)
            }.padding(9).background(.background, in: RoundedRectangle(cornerRadius: 10))
            if let submission = state.submission {
                Button("Confirm Enter") { state.enter(submission.id) }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            if let sharing = state.sharing {
                Text(verbatim: sharing.prompt).fixedSize(horizontal: false, vertical: true)
                Button("Share window once") { state.share(sharing.id) }.buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            if let review = state.review, let image = NSImage(data: review.frame.png) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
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
                    }.frame(maxWidth: 458, maxHeight: 220)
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
        .padding(16).frame(width: 500)
        .background(.regularMaterial)
        .onAppear { typing = true }
        .onChange(of: state.focus) { typing = true }
        .onExitCommand { state.hide() }
    }
}
