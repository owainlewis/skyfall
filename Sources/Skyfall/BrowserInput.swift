import AppKit
import Carbon

/// Chrome acknowledges AXSelectedText writes even when the DOM value stays empty.
/// Keep the readback local. Never send field values, labels or page URLs to the model.
enum BrowserInput {
    static func chrome(_ target: Target) -> Bool {
        NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier == "com.google.Chrome"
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
        guard chrome(target), Desktop.attribute(field, kAXValueAttribute) as? String == "",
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
        if before.isEmpty { return text }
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

    @MainActor static func insert(
        _ text: String, in field: AXUIElement, on target: Target,
        binding: Approval?, completion: @escaping (Error?) -> Void
    ) throws {
        let window = try Window.current(target)
        let range = selection(field)
        guard binding == nil || binding?.window == window,
            let before = Desktop.attribute(field, kAXValueAttribute) as? String,
            let expected = expectedValue(before: before, range: range, text: text)
        else { throw Failure("Click an editable search or text field in Chrome first.") }
        guard before != expected else { throw Failure("That text is already selected. Nothing changed.") }
        // Use one field-directed write. A sequence of keystrokes could leak the
        // remainder to a new field if the page moves focus during the edit.
        let wholeField = before.isEmpty || (range?.location == 0 && range?.length == before.utf16.count)
        let attribute = wholeField ? kAXValueAttribute : kAXSelectedTextAttribute
        if binding?.searchOnly == true {
            guard before.isEmpty, emptySearch(target, field) else { throw Window.changed }
        }
        let currentRange = selection(field)
        guard try Window.current(target) == window, try CFEqual(Desktop.focus(target), field),
            currentRange?.location == range?.location, currentRange?.length == range?.length,
            Desktop.attribute(field, kAXValueAttribute) as? String == before,
            Target.front == target
        else { throw Window.changed }
        guard AXUIElementSetAttributeValue(field, attribute as CFString, text as CFString) == .success
        else {
            throw Failure("Chrome refused this edit. Focus an editable field or say “Search Google for…”")
        }
        // No retry after delivery. A late update must never duplicate a request.
        Task { @MainActor in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(50))
                guard binding?.current() != false else { return }
                guard (try? Window.current(target)) == window,
                    let current = try? Desktop.focus(target), CFEqual(current, field)
                else { return completion(Window.changed) }
                if Desktop.attribute(field, kAXValueAttribute) as? String == expected {
                    return completion(nil)
                }
            }
            completion(Failure("Chrome didn’t confirm the text. Check the field before trying again."))
        }
    }
}
