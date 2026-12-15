import AppKit
import Carbon

enum Key: String, CaseIterable {
    case enter, escape, left, right, up, down, tab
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
        case .nextTab: return (kVK_Tab, .maskControl)
        case .previousTab: return (kVK_Tab, [.maskControl, .maskShift])
        case .zoomIn: return (kVK_ANSI_Equal, .maskCommand)
        case .zoomOut: return (kVK_ANSI_Minus, .maskCommand)
        case .resetZoom: return (kVK_ANSI_0, .maskCommand)
        }
    }
}

enum Action: Equatable {
    case launch(String)
    case scroll(up: Bool)
    case key(Key)
    case type(String)
    case click(CGPoint)

    var description: String {
        switch self {
        case .launch(let app): return "Open \(app)"
        case .scroll(let up): return up ? "Scroll up" : "Scroll down"
        case .key(let key): return "Press \(key.rawValue)"
        case .type(let text): return "Insert \(text.debugDescription)"
        case .click(let p): return "Click at (\(Int(p.x)), \(Int(p.y)))"
        }
    }
}

enum Commands {
    static func safe(_ text: String, limit: Int = 500) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= limit
            && !text.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
                    || $0.properties.generalCategory == .format
            }
    }

    static func parse(_ input: String) throws -> Action? {
        guard safe(input) else { throw Failure("Use one line of plain text, up to 500 bytes.") }
        var text = input.trimmingCharacters(in: .whitespaces)
        for prefix in ["can you ", "could you ", "please "] where text.lowercased().hasPrefix(prefix) {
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
        if words == "scroll up" || words == "scroll down" { return .scroll(up: words == "scroll up") }
        let key = words.hasPrefix("press ") ? String(words.dropFirst(6)) : words
        if let value = Key(rawValue: key) { return .key(value) }
        if words.hasPrefix("open ") || words.hasPrefix("launch ") {
            let name = String(text.dropFirst(words.hasPrefix("open ") ? 5 : 7)).trimmingCharacters(
                in: .whitespaces)
            guard name.count <= 80,
                name.range(of: #"^[\p{L}\p{N}][\p{L}\p{N} '+&()-]*$"#, options: .regularExpression) != nil,
                words.range(of: #"\b(and|then|or|except|not)\b"#, options: .regularExpression) == nil
            else { throw Failure("Try “Open Calculator”. Use one app name without paths or links.") }
            return .launch(name)
        }
        return nil
    }

    @MainActor static func dispatch(_ text: String, perform: (Action) throws -> Void) throws -> Bool {
        guard let action = try parse(text) else { return false }
        try perform(action)
        return true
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
    static func application(_ name: String) throws -> URL {
        let roots = ["/System/Applications", "/Applications", NSHomeDirectory() + "/Applications"]
        for root in roots.flatMap({ [$0, $0 + "/Utilities"] }) {
            guard
                let contents = try? FileManager.default.contentsOfDirectory(
                    at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil,
                    options: .skipsHiddenFiles)
            else { continue }
            if let app = contents.first(where: {
                $0.pathExtension == "app"
                    && $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(name)
                        == .orderedSame
            }) {
                return app
            }
        }
        throw Failure("Could not find “\(name)”. Try the name shown in Applications or Utilities.")
    }

    static func attribute(_ object: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(object, name as CFString, &value) == .success else { return nil }
        return value
    }

    static func focus(_ target: Target) throws -> AXUIElement {
        guard AXIsProcessTrusted() else {
            throw Failure(
                "Allow Skyfall in System Settings → Privacy & Security → Accessibility, then reopen.")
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
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                DispatchQueue.main.async { completion(error) }
            }
            return
        }
        guard let target, target == Target.front else { throw Failure("The active app changed.") }
        let field = try focus(target)
        guard approval.map({ CFEqual($0.focus, field) }) ?? true, target == Target.front else {
            throw Failure("Focus changed. Try again.")
        }
        switch action {
        case .launch: break
        case .type(let text):
            guard Commands.safe(text),
                ["AXTextField", "AXTextArea", "AXComboBox"].contains(
                    attribute(field, kAXRoleAttribute) as? String ?? ""),
                AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
                    == .success
            else { throw Failure("Focus an editable, non-secure text field that supports text insertion.") }
        case .key(let key):
            let (code, flags) = key.event
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
                let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false)
            else { throw Failure("Could not create a key event.") }
            down.flags = flags
            up.flags = flags
            down.postToPid(target.pid)
            up.postToPid(target.pid)
        case .scroll(let up):
            guard
                let event = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: up ? 480 : -480, wheel2: 0, wheel3: 0)
            else { throw Failure("Could not create a scroll event.") }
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
}
