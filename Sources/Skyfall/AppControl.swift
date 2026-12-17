import AppKit
import Carbon

enum AppControl {
    // Resolve only a complete installed app name. Never infer an app from
    // an instruction that mentions one as part of a larger task.
    static func names(_ name: String) -> [String] {
        var candidates = [name]
        if name.lowercased().hasPrefix("the ") { candidates.append(String(name.dropFirst(4))) }
        if name.lowercased().hasSuffix(" app") { candidates += candidates.map { String($0.dropLast(4)) } }
        return candidates.filter(Commands.validAppName)
    }

    static func launchName(_ words: String) -> String? {
        guard case .launch(let requested) = try? Commands.parse(words) else { return nil }
        for name in names(requested) {
            guard let url = try? Desktop.application(name) else { continue }
            let canonical = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleName") as? String
            if let canonical, canonical.caseInsensitiveCompare(name) == .orderedSame { return canonical }
            return name
        }
        return nil
    }

    static func closeName(_ words: String) -> String? {
        guard words.localizedCaseInsensitiveContains("close"), Commands.safe(words) else { return nil }
        let request = BriefRules.normalized(words)
        let prefix = ["close ", "please close ", "can you close ", "could you close "]
            .first { request.hasPrefix($0) }
        guard let prefix else { return nil }
        let name = String(request.dropFirst(prefix.count))
        guard Commands.validAppName(name), !name.hasSuffix(" tab"), name != "tab" else { return nil }
        return name
    }

    private static func matches(_ element: AXUIElement, window: Window) -> Bool {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard let p = Desktop.attribute(element, kAXPositionAttribute),
            let s = Desktop.attribute(element, kAXSizeAttribute),
            CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
            AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
            CGRect(origin: point, size: size) == window.bounds,
            let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON]
        else { return false }
        let matching = windows.filter { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == window.target.pid,
                row[kCGWindowLayer as String] as? Int == 0,
                let bounds = row[kCGWindowBounds as String] as? NSDictionary
            else { return false }
            return CGRect(dictionaryRepresentation: bounds) == window.bounds
        }
        return matching.count == 1
            && matching.first?[kCGWindowNumber as String] as? CGWindowID == window.number
    }

    @MainActor static func close(_ window: Window) async throws {
        guard AXIsProcessTrusted() else { throw Desktop.accessRequired }
        let target = window.target
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        func focusedWindow() -> AXUIElement? {
            guard let raw = Desktop.attribute(app, kAXFocusedWindowAttribute),
                CFGetTypeID(raw) == AXUIElementGetTypeID()
            else { return nil }
            return (raw as! AXUIElement)
        }
        guard let focused = focusedWindow(),
            Desktop.attribute(focused, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
            Desktop.attribute(focused, kAXEditedAttribute) as? Bool != true,
            let value = Desktop.attribute(focused, kAXCloseButtonAttribute),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            throw Failure("Focus an unedited, closable window in " + target.name + ".")
        }
        let button = value as! AXUIElement
        try Task.checkCancellation()
        guard !IsSecureEventInputEnabled(), try Window.current(target) == window,
            let current = focusedWindow(), CFEqual(focused, current), matches(current, window: window),
            Desktop.attribute(button, kAXEnabledAttribute) as? Bool == true,
            AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        else { throw Window.changed }
        // Never retry a close or interact with a save dialog.
        for _ in 0..<24 {
            try await Task.sleep(for: .milliseconds(50))
            if let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], window.number) as? [JSON],
                info.isEmpty
            {
                return
            }
        }
        throw Failure("Couldn’t verify closure. Check the window for a prompt.")
    }
}
