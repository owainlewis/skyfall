import SwiftUI
import WebKit

/// Local-only renderer. The page receives a phase and volume level, never audio,
/// credentials, transcripts, or a bridge back into the desktop.
private struct VoiceOrb: NSViewRepresentable {
    var phase: Realtime.Phase
    var energy: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    final class Bridge: NSObject, WKNavigationDelegate {
        var update = ""
        var ready = false
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            webView.evaluateJavaScript(update)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            webView.reload()
        }
    }
    func makeCoordinator() -> Bridge { Bridge() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        #if SWIFT_PACKAGE
            let source = Bundle.module
        #else
            let source = Bundle.main
        #endif
        if let url = source.url(forResource: "Orb", withExtension: "html"),
            let html = try? String(contentsOf: url, encoding: .utf8)
        {
            view.loadHTMLString(html, baseURL: nil)
        }
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        let name = phase == .off ? "off" : phase.rawValue.lowercased()
        let script = "update('\(name)',\(energy),\(reduceMotion))"
        guard context.coordinator.update != script else { return }
        context.coordinator.update = script
        if context.coordinator.ready { view.evaluateJavaScript(script) }
    }
}

struct VoiceShelf: View {
    @ObservedObject var state: Controller
    @ObservedObject var session: Realtime
    @State private var history = false
    @State private var keyboard = false
    @FocusState private var typing: Bool

    private func toggleVoice() {
        UserDefaults.standard.set(true, forKey: "startedCloudVoice")
        keyboard = false
        state.voice()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Skyfall").font(.system(size: 15, weight: .semibold))
                    .help("\(Bundle.main.bundlePath) · PID \(getpid())")
                Text("GPT Realtime").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    history.toggle()
                } label: {
                    Image(systemName: history ? "text.bubble.fill" : "text.bubble")
                }.help("Conversation transcript").accessibilityLabel("Transcript")
                Menu {
                    Button("Type a command") {
                        state.stop()
                        keyboard = true
                    }
                    Button("Use on-device dictation") {
                        state.stop()
                        UserDefaults.standard.set(true, forKey: "localVoice")
                        state.realtimeEnabled = false
                    }
                    Button("Hide Skyfall") { state.hide() }
                    Button("Quit Skyfall") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }.buttonStyle(.plain)
            HStack(spacing: 12) {
                ZStack {
                    VoiceOrb(phase: state.micOn ? session.phase : .off, energy: session.level)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    Color.clear.contentShape(Circle()).onTapGesture { toggleVoice() }
                }
                .frame(width: 106, height: 106).clipShape(Circle())
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Circle().fill(state.micOn ? Color.mint : Color.gray).frame(width: 7, height: 7)
                        Text(
                            state.micOn
                                ? (state.busy && !state.planning && !state.openingBrowser
                                    ? "Review request" : session.phase.rawValue) : "Mic off"
                        )
                        .font(.system(size: 17, weight: .medium))
                    }
                    if state.busy
                        || !state.micOn
                            && !["Muted", "Unmute once, then speak. Pause between commands."].contains(
                                state.status)
                    {
                        Text(verbatim: state.status).fixedSize(horizontal: false, vertical: true)
                    } else if state.micOn {
                        Text(verbatim: session.lines.last?.text ?? state.status).lineLimit(3).foregroundStyle(
                            .secondary)
                    }
                    if !state.micOn {
                        Text("Voice streams to OpenAI while on.").foregroundStyle(.secondary)
                    }
                    Button {
                        toggleVoice()
                    } label: {
                        Label(
                            state.micOn ? "Mute" : "Start voice",
                            systemImage: state.micOn ? "mic.slash.fill" : "mic.fill"
                        )
                        .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(height: 30)
                        .foregroundStyle(state.micOn ? Color.white : Color.black)
                        .background(state.micOn ? Color.red.opacity(0.88) : Color.white, in: Capsule())
                    }.buttonStyle(.plain).help("Control + Option + Space")
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if history {
                Divider()
                if session.lines.isEmpty {
                    Text("Your transcript appears here until you mute.").foregroundStyle(.secondary)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(session.lines) { line in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(line.speaker).font(.caption).foregroundStyle(.secondary)
                                        Text(verbatim: line.text).textSelection(.enabled)
                                    }.frame(maxWidth: .infinity, alignment: .leading).id(line.id)
                                }
                            }
                        }.frame(height: 146).onChange(of: session.lines.last?.text, initial: true) {
                            if let id = session.lines.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                        }
                    }
                }
            }
            if keyboard && !state.micOn && !state.busy {
                TextField("Type a command and press Return", text: $state.input).focused($typing)
                    .onAppear { typing = true }.onSubmit { state.submit() }
                if state.useTerra { Text("Unfamiliar typed requests go to OpenAI Terra.").font(.caption) }
            }
        }
    }
}
