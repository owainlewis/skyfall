import AppKit
import Carbon

/// Calculator's display is a scroll area, not a writable AX text field.
/// Limit delivery to an arithmetic expression on the numeric keypad.
enum CalculatorInput {
    private static let pad: [Character: Int] = [
        "0": kVK_ANSI_Keypad0, "1": kVK_ANSI_Keypad1, "2": kVK_ANSI_Keypad2, "3": kVK_ANSI_Keypad3,
        "4": kVK_ANSI_Keypad4, "5": kVK_ANSI_Keypad5, "6": kVK_ANSI_Keypad6, "7": kVK_ANSI_Keypad7,
        "8": kVK_ANSI_Keypad8, "9": kVK_ANSI_Keypad9, "+": kVK_ANSI_KeypadPlus, "-": kVK_ANSI_KeypadMinus,
        "*": kVK_ANSI_KeypadMultiply, "×": kVK_ANSI_KeypadMultiply, "/": kVK_ANSI_KeypadDivide,
        "÷": kVK_ANSI_KeypadDivide, ".": kVK_ANSI_KeypadDecimal,
    ]
    static func keys(_ text: String) -> [CGKeyCode]? {
        guard Commands.safe(text, limit: 64),
            text.range(
                of: #"^ *[0-9]+(?:\.[0-9]+)?(?: *[+*/×÷-] *[0-9]+(?:\.[0-9]+)?)* *$"#,
                options: .regularExpression) != nil
        else { return nil }
        let chars = text.filter { $0 != " " }
        let keys = chars.compactMap { pad[$0].map(CGKeyCode.init) }
        guard keys.count == chars.count, keys.count <= 32 else { return nil }
        return keys
    }

    static func matches(_ expression: String, spoken: String) -> Bool {
        guard let expected = keys(expression) else { return false }
        let number = NumberFormatter()
        number.locale = Locale(identifier: "en_US")
        number.numberStyle = .spellOut
        var phrase = spoken.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .?!"))
        for prefix in ["please ", "can you ", "could you ", "type ", "enter ", "calculate ", "add "]
        where phrase.hasPrefix(prefix) {
            phrase.removeFirst(prefix.count)
        }
        for (word, symbol) in [
            ("multiplied by", "*"), ("divided by", "/"), ("plus", "+"), ("minus", "-"), ("times", "*"),
            ("and", "+"),
        ] {
            phrase = phrase.replacingOccurrences(of: " " + word + " ", with: " " + symbol + " ")
        }
        let normalized = phrase.split(separator: " ").map { term in
            let value = String(term)
            return term.first?.isLetter == true ? number.number(from: value)?.stringValue ?? value : value
        }.joined(separator: " ")
        return keys(normalized) == expected
    }
    @MainActor static func accepts(_ target: Target) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.pid) else { return false }
        return app.bundleIdentifier == "com.apple.calculator"
            && app.bundleURL?.path == "/System/Applications/Calculator.app"
    }

    @MainActor static func send(_ codes: [CGKeyCode], to target: Target) throws {
        guard accepts(target), AXIsProcessTrusted() else { throw Desktop.accessRequired }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let value = Desktop.attribute(app, kAXFocusedWindowAttribute),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { throw Window.changed }
        let window = value as! AXUIElement
        guard Desktop.attribute(window, kAXIdentifierAttribute) as? String == "main",
            Desktop.attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
        else { throw Failure("Focus the main Calculator window.") }
        let events = try codes.map { code in
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
            else { throw Failure("Couldn’t prepare Calculator input.") }
            down.flags = .maskNumericPad
            up.flags = .maskNumericPad
            return (down, up)
        }
        guard !IsSecureEventInputEnabled(), Target.front == target,
            let current = Desktop.attribute(app, kAXFocusedWindowAttribute), CFEqual(window, current)
        else { throw Window.changed }
        for (down, up) in events {
            down.postToPid(target.pid)
            up.postToPid(target.pid)
        }
    }
}
