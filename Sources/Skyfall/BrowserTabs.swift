import AppKit

enum BrowserTabs {
    // Require the requested title, including every word, in an explicit tab request.
    static func requested(_ title: String, in words: String) -> Bool {
        if let command = try? Commands.parse(words) {
            guard case .switchTab(let requested) = command else { return false }
            return requested.caseInsensitiveCompare(title) == .orderedSame
        }
        let literal = NSRegularExpression.escapedPattern(for: title)
        let pattern =
            #"^(?:(?:can|could|would) you )?(?:please )?(?:switch to|select|focus|activate|go to|bring up) (?:the )?(?:tab \#(literal)|\#(literal) tab)(?:,? please)?[.!?]?$"#
        return words.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func index(_ title: String, in names: [String]) throws -> Int {
        guard Commands.safe(title, limit: 150) else { throw Failure("Name the tab to switch to.") }
        let matches = names.indices.filter { names[$0].localizedCaseInsensitiveContains(title) }
        guard matches.count == 1, let index = matches.first else {
            throw Failure(
                matches.isEmpty
                    ? "No matching tab in the active browser window."
                    : "Several tabs match. Give a longer title.")
        }
        return index
    }

    // Only search native browser controls. Never treat an in-page tab as browser chrome.
    @MainActor static func select(_ title: String, in target: Target) throws {
        let focus = try Desktop.focus(target)
        func name(_ node: AXUIElement) -> String {
            let title = Desktop.attribute(node, kAXTitleAttribute) as? String ?? ""
            if !title.isEmpty { return title }
            return Desktop.attribute(node, kAXDescriptionAttribute) as? String ?? ""
        }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let value = Desktop.attribute(app, kAXFocusedWindowAttribute),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { throw Window.changed }
        let window = value as! AXUIElement
        var tabs = [(String, AXUIElement)]()
        var stack = [(window, false)]
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        for _ in 0..<600 {
            guard let (node, group) = stack.popLast() else { break }
            guard ContinuousClock.now < deadline else { throw Failure("Browser tab lookup timed out.") }
            guard let role = Desktop.attribute(node, kAXRoleAttribute) as? String else { continue }
            if ["AXWebArea", "AXDocument", "AXScrollArea", "AXTable", "AXOutline", "AXMenu", "AXTextArea"]
                .contains(role)
            {
                continue
            }
            if role == "AXRadioButton" || role == "AXTab" {
                let kind = Desktop.attribute(node, kAXRoleDescriptionAttribute) as? String
                if group || role == "AXTab" || kind?.lowercased() == "tab" {
                    tabs.append((name(node), node))
                }
                continue
            }
            if let children = Desktop.attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf: children.map { ($0, group || role == "AXTabGroup") })
            }
        }
        guard stack.isEmpty else { throw Failure("Couldn’t safely identify the browser tab.") }
        let (label, selected) = tabs[try index(title, in: tabs.map { $0.0 })]
        guard name(selected) == label, try CFEqual(Desktop.focus(target), focus), Target.front == target,
            let current = Desktop.attribute(app, kAXFocusedWindowAttribute),
            CFEqual(current, window),
            AXUIElementPerformAction(selected, kAXPressAction as CFString) == .success
        else { throw Window.changed }
    }
}
