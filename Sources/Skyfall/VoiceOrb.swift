import AVFoundation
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
    @AppStorage("realtimeMic") private var mic = ""
    @State private var history = false
    @FocusState private var typing: Bool

    private func toggleVoice() {
        guard !session.textOnly else { return }
        UserDefaults.standard.set(true, forKey: "startedCloudVoice")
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
                    Button("Browser demos…") { state.liveBrowser() }
                    Menu("Microphone") {
                        Button {
                            state.stop()
                            mic = ""
                        } label: {
                            Label("System default", systemImage: mic.isEmpty ? "checkmark" : "mic")
                        }
                        ForEach(DirectMicrophone.devices, id: \.uniqueID) { device in
                            Button {
                                state.stop()
                                mic = device.uniqueID
                            } label: {
                                Label(
                                    device.localizedName,
                                    systemImage: device.uniqueID == mic ? "checkmark" : "mic")
                            }
                        }
                    }
                    Button("Test microphone locally") { state.testMicrophone() }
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
                Button("Quit") {
                    state.stop()
                    NSApp.terminate(nil)
                }.keyboardShortcut("q", modifiers: .command)
                    .help("Quit Skyfall")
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
                                ? (state.busy && !state.briefing && !state.runningLocal && !state.planning
                                    && !state.openingBrowser
                                    && !state.inserting
                                    ? (state.reviewListening ? "Listening for approval" : "Review request")
                                    : session.phase.rawValue)
                                : (session.textOnly
                                    ? (session.phase == .listening
                                        ? "Text · Mic off" : session.phase.rawValue) : "Mic off")
                        )
                        .font(.system(size: 17, weight: .medium))
                    }
                    if state.micOn && !session.inputName.isEmpty {
                        HStack(spacing: 6) {
                            HStack(alignment: .center, spacing: 2) {
                                ForEach(0..<10, id: \.self) { i in
                                    Capsule().fill(
                                        Double(i) < session.micLevel * 10
                                            ? Color.mint : Color.white.opacity(0.18)
                                    ).frame(width: 3, height: 10)
                                }
                            }.accessibilityLabel("Input level").accessibilityValue(
                                "\(Int(session.micLevel*100)) percent")
                            Text(verbatim: session.inputName).lineLimit(1).font(.caption).foregroundStyle(
                                .secondary)
                        }
                        if session.playbackUnavailable {
                            Text("Speaker unavailable. Replies are shown here.").font(.caption)
                                .foregroundStyle(.orange)
                        } else if session.silent {
                            Text("No signal yet. Choose … → Microphone.").font(.caption).foregroundStyle(
                                .orange)
                        }
                    }
                    if state.brief != nil {
                        Text("Morning briefing").font(.callout)
                    } else if state.busy
                        || !state.micOn && !session.textOnly
                            && !["Muted", "Unmute once, then speak. Pause between commands."].contains(
                                state.status)
                    {
                        Text(verbatim: state.status).fixedSize(horizontal: false, vertical: true)
                    } else if state.micOn || session.textOnly {
                        Text(verbatim: session.lines.last?.text ?? state.status).lineLimit(3).foregroundStyle(
                            .secondary)
                    }
                    if !state.micOn && !session.textOnly {
                        if !mic.isEmpty {
                            Text(
                                DirectMicrophone.devices.first(where: { $0.uniqueID == mic })?.localizedName
                                    ?? "Mic unavailable"
                            ).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Voice streams to OpenAI while on.").foregroundStyle(.secondary)
                    }
                    if session.textOnly {
                        Button("End chat") { state.stop() }
                    } else {
                        Button {
                            toggleVoice()
                        } label: {
                            Label(
                                state.micOn ? "Mute" : "Start voice",
                                systemImage: state.micOn ? "mic.slash.fill" : "mic.fill"
                            )
                            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 14).frame(
                                height: 30
                            )
                            .foregroundStyle(state.micOn ? Color.white : Color.black)
                            .background(state.micOn ? Color.red.opacity(0.88) : Color.white, in: Capsule())
                        }.buttonStyle(.plain).help("Control + Option + Space")
                    }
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
            if !state.micOn && !state.busy {
                HStack {
                    TextField("Message GPT Realtime…", text: $state.input)
                        .textFieldStyle(.plain).focused($typing).onSubmit { state.sendText() }
                    if session.textOnly && session.phase != .listening {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "return").foregroundStyle(.secondary)
                    }
                }.padding(10).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    .help("Press Return to send to OpenAI. The microphone stays off.")
            }
        }
    }
}
