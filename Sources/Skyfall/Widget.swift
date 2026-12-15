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
        item.button?.toolTip = "Skyfall  ⌃⌥K"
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
        if state.supervised { state.stop() }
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
                state.shortcutWarning += [" ⌃⌥K", " ⌃⌥Space", " ⌃⌥Esc"][index]
            }
        }
    }
}

struct Widget: View {
    @ObservedObject var state: Controller
    @FocusState private var typing: Bool
    @State private var configuring = false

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
                Picker("Vision", selection: $state.compatible) {
                    Text("Terra · cloud").tag(false)
                    Text("Compatible").tag(true)
                }.labelsHidden().frame(width: 132)
                if state.compatible {
                    Button {
                        configuring.toggle()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Configure model")
                    .buttonStyle(.plain).help("Configure model").disabled(state.supervised)
                }
                Button("Stop  ⌃⌥Esc", role: .destructive) { state.stop() }
                    .disabled(!state.supervised)
                Button {
                    state.hide()
                } label: {
                    Image(systemName: "chevron.down")
                }.buttonStyle(.plain).accessibilityLabel("Hide Skyfall").help("Hide  ⌃⌥K")
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }.buttonStyle(.plain).accessibilityLabel("Quit Skyfall").help("Quit Skyfall")
            }
            if configuring && state.compatible && !state.supervised {
                TextField("Chat completions URL", text: $state.endpoint)
                TextField("Vision model ID", text: $state.model)
            }
            HStack {
                Button {
                    state.voice()
                } label: {
                    Image(systemName: state.listening ? "checkmark" : "mic.fill")
                        .font(.headline).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background((state.listening ? Color.red : .indigo).gradient, in: Circle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(state.listening ? "Finish voice command" : "Start voice command")
                    .help("Start or finish speech  ⌃⌥Space")
                TextField("Try “open Calculator” or “scroll down”", text: $state.input)
                    .textFieldStyle(.plain).font(.title3).focused($typing)
                    .onSubmit { state.submit() }
                Button("Run") { state.submit() }.buttonStyle(.borderedProminent)
                    .disabled(state.input.isEmpty || state.listening)
            }.padding(9).background(.background, in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 7) {
                if state.planning { ProgressView().controlSize(.small) }
                Text(verbatim: state.status).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
                Text("Shortcuts unavailable:" + state.shortcutWarning).foregroundStyle(.orange)
            }
        }
        .padding(16).frame(width: 500)
        .background(.regularMaterial)
        .onAppear { typing = true }
        .onChange(of: state.focus) { typing = true }
        .onExitCommand { state.hide() }
    }
}
