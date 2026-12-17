import LocalAuthentication
import Security
import SwiftUI

enum BriefKeys {
    private static func query(_ source: BriefSource) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "org.skyfall.widget.briefing",
            kSecAttrAccount as String: source.rawValue,
        ]
    }

    static func available(_ source: BriefSource) -> Bool {
        var q = query(source)
        q[kSecReturnAttributes as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        q[kSecUseAuthenticationContext as String] = context
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    nonisolated static func lookup(_ source: BriefSource) async throws -> String? {
        var q = query(source)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        return try value(status, result as? Data)
    }

    static func value(_ status: OSStatus, _ data: Data?) throws -> String? {
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data, let value = String(data: data, encoding: .utf8),
            !value.isEmpty
        else { throw Failure("Couldn’t read the saved key. Check Keychain access.") }
        return value
    }

    static func save(_ raw: String, for source: BriefSource) throws {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix: String
        switch source {
        case .airtime: prefix = "air_"
        case .linear: prefix = "lin_api_"
        case .posthog: prefix = "phx_"
        }
        guard key.hasPrefix(prefix), key.count > 16, Commands.safe(key, limit: 2048),
            !key.contains(where: \.isWhitespace)
        else { throw Failure("Expected a \(source.rawValue) key starting with \(prefix).") }
        let q = query(source)
        let value = [kSecValueData as String: Data(key.utf8)]
        var insert = q
        insert[kSecValueData as String] = value[kSecValueData as String]
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        if status == errSecSuccess { return }
        guard status == errSecDuplicateItem,
            SecItemUpdate(q as CFDictionary, value as CFDictionary) == errSecSuccess
        else { throw Failure("Couldn’t save the \(source.rawValue) key in Keychain.") }
    }

    static func remove(_ source: BriefSource) throws {
        let status = SecItemDelete(query(source) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure("Couldn’t remove the \(source.rawValue) key.")
        }
    }
}

struct BriefSettings: View {
    @ObservedObject var state: Controller
    @State private var folder = BriefRules.location
    @State private var fields: [BriefSource: String] = [:]
    @State private var saved = Set<BriefSource>()
    @State private var error = ""
    @State private var removing: BriefSource?
    private func refresh() {
        saved = Set(BriefSource.allCases.filter(BriefKeys.available))
    }
    private func save() {
        do {
            _ = try BriefRules.load(at: folder)
            for source in BriefSource.allCases {
                if let value = fields[source], !value.isEmpty {
                    try BriefKeys.save(value, for: source)
                    fields[source] = ""
                }
            }
            UserDefaults.standard.set(folder.path, forKey: "operationsPath")
            state.briefSettings = false
            state.runBrief()
        } catch {
            refresh()
            self.error = error.localizedDescription
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Morning briefing", systemImage: "sunrise.fill").font(.headline)
                Spacer()
                Button("Close") { state.briefSettings = false }
            }
            Text(
                "Say “Run my morning briefing” or type it. Skyfall reads your daily plan and business context locally."
            ).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(folder.path).lineLimit(2).truncationMode(.middle).font(.caption).help(folder.path)
                Spacer()
                Button("Choose repo…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url {
                        folder = url
                        error = ""
                    }
                }
            }
            if let rules = try? BriefRules.load(at: folder) {
                Text(
                    verbatim: rules.name + " · daily-plan · "
                        + (rules.project.map { "EU project " + $0 } ?? "No PostHog dashboard")
                ).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Choose the operations repo with business.md and daily-plan.").foregroundStyle(.orange)
            }
            Divider()
            ForEach(BriefSource.allCases, id: \.self) { source in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Link(source.rawValue + " ↗", destination: source.settings)
                        Spacer()
                        if saved.contains(source) {
                            Text("Saved").font(.caption)
                            Button("Remove") { removing = source }.controlSize(.small)
                        }
                    }
                    SecureField(
                        hint(source),
                        text: Binding(get: { fields[source] ?? "" }, set: { fields[source] = $0 })
                    )
                    .textFieldStyle(.roundedBorder).accessibilityLabel(source.rawValue + " key")
                }
            }
            Text(
                "Keys stay in macOS Keychain. Skyfall only reads data. Airtime agent tokens also allow edits. Blank fields keep saved keys. Without a Linear key, Skyfall reads your issues via Codex."
            ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.orange) }
            Button("Save and check briefing") { save() }.buttonStyle(.borderedProminent)
        }
        .onAppear { refresh() }
        .alert(
            "Remove the saved \(removing?.rawValue ?? "") key from Skyfall?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                if let removing {
                    do {
                        try BriefKeys.remove(removing)
                        refresh()
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }

    func hint(_ source: BriefSource) -> String {
        switch source {
        case .airtime: return "Agent token · air_…"
        case .linear: return "Optional · uses signed-in Codex if blank"
        case .posthog: return "EU personal key · Query Read · phx_…"
        }
    }
}

struct BriefCard: View {
    let brief: MorningBrief
    @ObservedObject var state: Controller
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: brief.name).font(.headline).lineLimit(1)
                Spacer()
                Button("Settings") { state.openBriefSettings() }
                Button("Dismiss") { state.brief = nil }
            }
            if brief.rows.isEmpty {
                Text(verbatim: brief.summary).foregroundStyle(.orange).fixedSize(
                    horizontal: false, vertical: true)
            }
            ForEach(brief.rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    if let link = row.url {
                        Link(row.id.rawValue, destination: link)
                    } else {
                        Text(row.id.rawValue).foregroundStyle(row.problem ? Color.orange : Color.secondary)
                    }
                    Text(verbatim: row.text).fixedSize(horizontal: false, vertical: true).textSelection(
                        .enabled)
                }
            }
        }.font(.callout).padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}
