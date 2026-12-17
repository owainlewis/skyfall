import AppKit
import Carbon

enum Key: String, CaseIterable {
    case enter, escape, left, right, up, down, tab
    case closeTab = "close tab"
    case newTab = "new tab"
    case nextTab = "next tab"
    case previousTab = "previous tab"
    case zoomIn = "zoom in"
    case zoomOut = "zoom out"
    case resetZoom = "reset zoom"

    var event: (Int, CGEventFlags) {
        switch self {
        case .enter: return (kVK_Return, [])
        case .escape: return (kVK_Escape, [])
        case .left: return (kVK_LeftArrow, [])
        case .right: return (kVK_RightArrow, [])
        case .up: return (kVK_UpArrow, [])
        case .down: return (kVK_DownArrow, [])
        case .tab: return (kVK_Tab, [])
        case .closeTab: return (kVK_ANSI_W, .maskCommand)
        case .newTab: return (kVK_ANSI_T, .maskCommand)
        case .nextTab: return (kVK_Tab, .maskControl)
        case .previousTab: return (kVK_Tab, [.maskControl, .maskShift])
        case .zoomIn: return (kVK_ANSI_Equal, .maskCommand)
        case .zoomOut: return (kVK_ANSI_Minus, .maskCommand)
        case .resetZoom: return (kVK_ANSI_0, .maskCommand)
        }
    }
}

enum Action: Equatable {
    case browser(BrowserCommand)
    case launch(String)
    case scroll(up: Bool)
    case key(Key)
    case type(String)
    case click(CGPoint)
    case switchTab(String)

    var contextDescription: String {
        if case .type = self { return "Inserted text" }
        return description
    }

    var description: String {
        switch self {
        case .browser(let command): return command.description
        case .launch(let app): return "Open \(app)"
        case .scroll(let up): return up ? "Scroll up" : "Scroll down"
        case .key(let key): return "Press \(key.rawValue)"
        case .type(let text): return "Insert \(text.debugDescription)"
        case .switchTab(let title): return "Switch to tab " + title
        case .click(let p): return "Click at (\(Int(p.x)), \(Int(p.y)))"
        }
    }
}

enum Commands {
    private static let appName = try! NSRegularExpression(pattern: #"^[\p{L}\p{N}][\p{L}\p{N} '+&()-]*$"#)
    private static let conjunction = try! NSRegularExpression(
        pattern: #"\b(and|then|or|except|not)\b"#, options: .caseInsensitive)

    static func validAppName(_ name: String) -> Bool {
        let range = NSRange(name.startIndex..., in: name)
        return name.count <= 80 && safe(name) && appName.firstMatch(in: name, range: range) != nil
            && conjunction.firstMatch(in: name, range: range) == nil
    }

    static func safe(_ text: String, limit: Int = 500) -> Bool {
        guard !text.isEmpty, text.utf8.count <= limit else { return false }
        var visible = false
        for character in text.unicodeScalars {
            switch character.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: if !character.properties.isWhitespace { visible = true }
            }
        }
        return visible
    }

    static func parse(_ input: String) throws -> Action? {
        guard safe(input) else { throw Failure("Use one line of plain text, up to 500 bytes.") }
        var text = input.trimmingCharacters(in: .whitespaces)
        for prefix in ["can you ", "could you ", "would you ", "please "]
        where text.lowercased().hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if text.lowercased().hasPrefix("type ") {
            return .type(String(text.dropFirst(5)))
        }
        // Preserve punctuation in literal dictation. Only normalize control phrases.
        if let last = text.last, ".!?".contains(last) { text.removeLast() }
        if text.lowercased().hasSuffix(" please") {
            text.removeLast(7)
            if text.last == "," { text.removeLast() }
        }
        let words = text.lowercased().split(separator: " ").joined(separator: " ")
        if ["open a new tab", "open new tab", "open a new browser tab", "open new browser tab"].contains(
            words)
        {
            return .key(.newTab)
        }
        for prefix in ["switch to ", "go to ", "select ", "focus ", "activate ", "bring up "]
        where words.hasPrefix(prefix) {
            switch words.dropFirst(prefix.count) {
            case "the next tab", "next tab": return .key(.nextTab)
            case "the previous tab", "previous tab": return .key(.previousTab)
            default: break
            }
        }
        if words.hasPrefix("switch to tab ") {
            return .switchTab(String(words.dropFirst(14)))
        }
        if words.hasPrefix("scroll ") || words.hasPrefix("move ") {
            let request = words.replacingOccurrences(
                of: #"(?: a little| a bit)$"#, with: "", options: .regularExpression)
            switch request {
            case "scroll up", "scroll up the page", "move up the page": return .scroll(up: true)
            case "scroll down", "scroll down the page", "move down the page": return .scroll(up: false)
            default: break
            }
        }
        if words == "close this tab" || words == "close the tab" { return .key(.closeTab) }
        let key = words.hasPrefix("press ") ? String(words.dropFirst(6)) : words
        if let value = Key(rawValue: key) { return .key(value) }
        if let browser = try BrowserCommand.parse(words, original: text) { return .browser(browser) }
        if words.hasPrefix("open ") || words.hasPrefix("launch ") {
            let name = String(text.dropFirst(words.hasPrefix("open ") ? 5 : 7)).trimmingCharacters(
                in: .whitespaces)
            guard validAppName(name)
            else { throw Failure("Try “Open Calculator”. Use one app name without paths or links.") }
            return .launch(name)
        }
        return nil
    }

}

struct Target: Equatable {
    let pid: pid_t
    let name: String

    @MainActor static var front: Target? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            return nil
        }
        return Target(pid: app.processIdentifier, name: app.localizedName ?? "App")
    }
}

enum Desktop {
    static let accessRequired = Failure(
        "Accessibility is blocked. Remove the old Skyfall entry, then add this app with Show app.")
    struct AppNotFound: LocalizedError {
        var errorDescription: String? { "App name not found. Use the name shown in Applications." }
    }
    static func application(_ name: String) throws -> URL {
        guard Commands.validAppName(name) else { throw Failure("Use one installed app name.") }
        let filename = name + ".app"
        let roots = ["/System/Applications", "/Applications", NSHomeDirectory() + "/Applications"]
        for root in roots.flatMap({ [$0, $0 + "/Utilities"] }) {
            let directory = URL(fileURLWithPath: root, isDirectory: true)
            let direct = directory.appendingPathComponent(filename, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: direct.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            {
                return direct
            }
            // On case-sensitive volumes fall back to matching the actual filename.
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: root),
                let match = contents.first(where: { $0.caseInsensitiveCompare(filename) == .orderedSame })
            {
                return directory.appendingPathComponent(match, isDirectory: true)
            }
        }
        throw AppNotFound()
    }

    static func attribute(_ object: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(object, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func focus(_ target: Target) throws -> AXUIElement {
        guard AXIsProcessTrusted() else {
            throw accessRequired
        }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard !IsSecureEventInputEnabled(),
            let field = attribute(app, kAXFocusedUIElementAttribute),
            CFGetTypeID(field) == AXUIElementGetTypeID()
        else {
            throw Failure("No accessible focus, or secure input is active.")
        }
        let element = field as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.2)
        guard let role = attribute(element, kAXRoleAttribute) as? String,
            role != "AXSecureTextField",
            attribute(element, kAXSubroleAttribute) as? String != "AXSecureTextField",
            attribute(element, "AXProtectedContent") as? Bool != true
        else { throw Failure("Cannot control a protected or unknown field.") }
        return element
    }

    @MainActor static func perform(
        _ action: Action, on target: Target?, approval: Approval? = nil,
        completion: @escaping (Error?) -> Void
    ) throws {
        if case .launch(let name) = action {
            let url = try application(name)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
                Task { @MainActor in
                    guard let app, error == nil else {
                        completion(error ?? Failure("Could not open the app."))
                        return
                    }
                    // Launch Services may acknowledge the request before the app is active.
                    for _ in 0..<60 {
                        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
                        {
                            completion(nil)
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    completion(Failure("Launch requested. Couldn’t verify the app came to the front."))
                }
            }
            return
        }
        guard let target, target == Target.front else { throw Failure("The active app changed.") }
        if case .type(let text) = action, approval == nil, CalculatorInput.accepts(target),
            let keys = CalculatorInput.keys(text)
        {
            try CalculatorInput.send(keys, to: target)
            completion(nil)
            return
        }
        if case .switchTab(let title) = action {
            try BrowserTabs.select(title, in: target)
            completion(nil)
            return
        }
        let field = try focus(target)
        guard approval.map({ CFEqual($0.focus, field) }) ?? true, target == Target.front else {
            throw Failure("Focus changed. Try again.")
        }
        switch action {
        case .launch, .browser, .switchTab: throw Failure("Unexpected input action.")
        case .type(let text):
            guard Commands.safe(text),
                ["AXTextField", "AXTextArea", "AXComboBox"].contains(
                    attribute(field, kAXRoleAttribute) as? String ?? "")
            else { throw Failure("Click an editable, non-secure text field first.") }
            if BrowserInput.chrome(target) {
                try BrowserInput.insert(
                    text, in: field, on: target, binding: approval, completion: completion)
                return
            }
            guard approval?.searchOnly != true,
                AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
                    == .success
            else { throw Failure("This field does not support text insertion.") }
        case .key(let key):
            if (key == .closeTab || key == .enter) && approval == nil {
                throw Failure("Confirm before sending this key.")
            }
            let (code, flags) = key.event
            try sendKey(code, flags: flags, to: target)
        case .scroll(let up):
            if BrowserInput.chrome(target) {
                let role = attribute(field, kAXRoleAttribute) as? String
                guard role != "AXTextArea", role != "AXTextField", role != "AXComboBox",
                    attribute(field, kAXExpandedAttribute) as? Bool != true
                else { throw Failure("Click the page outside the input or suggestions, then scroll.") }
                // Chrome can silently drop process-directed scroll wheel events.
                try sendKey(BrowserInput.pageKey(up: up), flags: .maskSecondaryFn, to: target)
                break
            }
            guard
                let event = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: up ? 480 : -480, wheel2: 0, wheel3: 0)
            else { throw Failure("Could not create a scroll event.") }
            let window = try Window.current(target)
            event.location = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
            event.postToPid(target.pid)
        case .click(let point):
            var hit: AXUIElement?
            var pid: pid_t = 0
            guard let approval,
                AXUIElementCopyElementAtPosition(
                    AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
                let hit, AXUIElementGetPid(hit, &pid) == .success, pid == target.pid,
                let role = attribute(hit, kAXRoleAttribute) as? String, role != "AXSecureTextField",
                attribute(hit, kAXSubroleAttribute) as? String != "AXSecureTextField",
                attribute(hit, "AXProtectedContent") as? Bool != true,
                Target.front == target,
                let windows = CGWindowListCopyWindowInfo(
                    [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON],
                approval.window.isExposed(at: point, in: windows)
            else { throw Window.changed }
            guard
                let down = CGEvent(
                    mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point,
                    mouseButton: .left),
                let up = CGEvent(
                    mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point,
                    mouseButton: .left)
            else { throw Failure("Could not create a click.") }
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            down.postToPid(target.pid)
            up.postToPid(target.pid)
        }
        completion(nil)
    }

    @MainActor private static func sendKey(_ code: Int, flags: CGEventFlags, to target: Target) throws {
        guard Target.front == target else { throw Window.changed }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)
        else { throw Failure("Could not create a key event.") }
        down.flags = flags
        up.flags = flags
        down.postToPid(target.pid)
        up.postToPid(target.pid)
    }
}
