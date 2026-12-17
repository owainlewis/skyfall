import AppKit
import Carbon

/// Chrome acknowledges AXSelectedText writes even when the DOM value stays empty.
/// Keep the readback local. Never send field values, labels or page URLs to the model.
enum BrowserInput {
    static func chrome(_ target: Target) -> Bool {
        NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier == "com.google.Chrome"
    }

    static func electron(_ target: Target) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.pid)?.bundleURL else { return false }
        return FileManager.default.fileExists(
            atPath:
                app.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }

    /// Electron may not publish a focused control until an assistive client asks.
    /// This is per application. It cannot grant macOS privacy permissions.
    @MainActor static func prepareEditor(_ target: Target) throws -> Bool {
        guard electron(target) else { return false }
        guard AXIsProcessTrusted() else { throw Desktop.accessRequired }
        guard Target.front == target, !IsSecureEventInputEnabled() else { throw Window.changed }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let key = "AXManualAccessibility"
        if Desktop.attribute(app, key) as? Bool != true {
            _ = AXUIElementSetAttributeValue(app, key as CFString, kCFBooleanTrue)
        }
        return true
    }

    static func pageKey(up: Bool) -> Int { up ? kVK_PageUp : kVK_PageDown }

    static func explicitInsertion(_ text: String, in words: String) -> Bool {
        guard Commands.safe(text), Commands.safe(words) else { return false }
        let literal = NSRegularExpression.escapedPattern(for: text)
        let pattern =
            #"^(?:(?:can|could|would) you )?(?:please )?(?:type|enter|put|insert) ["“]?"#
            + literal + #"["”]?(?: (?:in|into) (?:the )?(?:google )?search (?:bar|box|field))?[.!?]?$"#
        return words.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func googleSearch(_ url: URL, label: String, role: String) -> Bool {
        url.scheme == "https" && ["google.com", "www.google.com"].contains(url.host?.lowercased())
            && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
            && ["", "/", "/search"].contains(url.path)
            && ["AXComboBox", "AXTextArea", "AXTextField"].contains(role)
            && label.lowercased() == "search"
    }

    static func emptySearch(_ target: Target, _ field: AXUIElement) -> Bool {
        guard chrome(target), fieldValue(field) == "",
            let role = Desktop.attribute(field, kAXRoleAttribute) as? String
        else { return false }
        let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute]
            .compactMap { Desktop.attribute(field, $0) as? String }
        var node = field
        for _ in 0..<20 {
            guard let value = Desktop.attribute(node, kAXParentAttribute),
                CFGetTypeID(value) == AXUIElementGetTypeID()
            else { return false }
            node = value as! AXUIElement
            if Desktop.attribute(node, kAXRoleAttribute) as? String == "AXWebArea" {
                guard let url = Desktop.attribute(node, kAXURLAttribute) as? URL else { return false }
                return labels.contains { googleSearch(url, label: $0, role: role) }
            }
        }
        return false
    }

    static func expectedValue(before: String, range: CFRange?, text: String) -> String? {
        if before.isEmpty {
            guard let range else { return text }
            return range.location == 0 && range.length == 0 ? text : nil
        }
        guard let range, range.location >= 0, range.length >= 0,
            range.location <= before.utf16.count, range.length <= before.utf16.count - range.location,
            let start = String.Index(String.Index(utf16Offset: range.location, in: before), within: before),
            let end = String.Index(
                String.Index(utf16Offset: range.location + range.length, in: before), within: before)
        else { return nil }
        return before.replacingCharacters(in: start..<end, with: text)
    }

    static func selection(_ field: AXUIElement) -> CFRange? {
        guard let raw = Desktop.attribute(field, kAXSelectedTextRangeAttribute),
            CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        return AXValueGetValue(raw as! AXValue, .cfRange, &range) ? range : nil
    }

    private static func fieldValue(_ field: AXUIElement) -> String? {
        if let value = Desktop.attribute(field, kAXValueAttribute) as? String { return value }
        // An unavailable value is not evidence of an empty field.
        return Desktop.attribute(field, kAXNumberOfCharactersAttribute) as? Int == 0 ? "" : nil
    }

    struct Edit {
        let value: String
        let range: CFRange?

        func matches(_ edit: Edit) -> Bool {
            value == edit.value && range?.location == edit.range?.location
                && range?.length == edit.range?.length
        }
    }

    // Wait for each edit to appear in the original field. Never re-send a key.
    // A partially applied operation must not continue into a different control.
    @MainActor static func typeVerified(
        _ text: String, initial: Edit, read: () throws -> Edit, send: (Character) throws -> Void
    ) async throws {
        guard Commands.safe(text), text.allSatisfy({ $0.utf16.count <= 20 }),
            let final = expectedValue(before: initial.value, range: initial.range, text: text)
        else { throw Failure("Focus a writable text field first.") }
        guard final != initial.value else { throw Failure("That text is already selected. Nothing changed.") }
        var prefix = ""
        var previous = initial
        for character in text {
            prefix.append(character)
            guard let expected = expectedValue(before: initial.value, range: initial.range, text: prefix),
                try read().matches(previous)
            else { throw Window.changed }
            try send(character)
            let cursor = (initial.range?.location ?? 0) + prefix.utf16.count
            var applied = false
            for _ in 0..<30 {
                try await Task.sleep(for: .milliseconds(12))
                let current = try read()
                if current.value == expected,
                    current.range.map({ $0.location == cursor && $0.length == 0 }) ?? initial.value.isEmpty,
                    !current.matches(previous)
                {
                    previous = current
                    applied = true
                    break
                }
                guard current.value == previous.value || current.value == expected else {
                    throw Window.changed
                }
            }
            guard applied else {
                throw Failure("The editor didn’t confirm the edit. Check the field before trying again.")
            }
        }
    }

    @MainActor static func insert(
        _ text: String, in field: AXUIElement, on target: Target,
        binding: Approval?, completion: @escaping (Error?) -> Void
    ) throws {
        guard let binding, binding.current(), binding.window == (try Window.current(target)),
            let before = fieldValue(field)
        else { throw Failure("Focus a writable search or text field first.") }
        let initial = Edit(value: before, range: selection(field))
        Task { @MainActor in
            do {
                guard binding.current() else { return }
                if binding.searchOnly {
                    guard before.isEmpty, emptySearch(target, field) else { throw Window.changed }
                }
                try await typeVerified(text, initial: initial) {
                    guard binding.current(), try Window.current(target) == binding.window,
                        try CFEqual(Desktop.focus(target), field),
                        let value = fieldValue(field)
                    else { throw Window.changed }
                    return Edit(value: value, range: selection(field))
                } send: { character in
                    let units = Array(String(character).utf16)
                    guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                        let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false),
                        binding.current(), Target.front == target
                    else { throw Window.changed }
                    for event in [down, up] {
                        event.flags = []
                        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                        event.postToPid(target.pid)
                    }
                }
                completion(nil)
            } catch { completion(error) }
        }
    }
}
