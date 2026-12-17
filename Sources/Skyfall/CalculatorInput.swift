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

    enum Command: Equatable {
        case expression(String, evaluate: Bool)
        case equals
    }

    // Only an explicit arithmetic request in Apple Calculator may bypass the
    // generic text and Return reviews. Never interpret prose as keypad input.
    private static let targetSuffix = #" (?:in|into|on) (?:the )?(?:apple )?calculator(?: app)?$"#

    private static func normalized(_ words: String) -> String {
        var phrase = words.lowercased().trimmingCharacters(in: .whitespaces)
        if let last = phrase.last, ".!?".contains(last) { phrase.removeLast() }
        if phrase.hasSuffix(" please") {
            phrase.removeLast(7)
            if phrase.last == "," { phrase.removeLast() }
        }
        return phrase.split(separator: " ").joined(separator: " ")
    }

    static func explicitlyTargeted(_ words: String) -> Bool {
        words.localizedCaseInsensitiveContains("calculator")
            && normalized(words).range(of: targetSuffix, options: .regularExpression) != nil
    }

    static func parse(_ words: String) -> Command? {
        guard Commands.safe(words, limit: 180) else { return nil }
        var phrase = normalized(words)
        for prefix in ["can you ", "could you ", "would you ", "please "] where phrase.hasPrefix(prefix) {
            phrase.removeFirst(prefix.count)
        }
        if ["enter", "press enter", "equals", "press equals", "equal", "press equal", "="].contains(phrase) {
            return .equals
        }
        let verb = ["type ", "insert ", "enter ", "put ", "calculate ", "add "].first { phrase.hasPrefix($0) }
        if let verb { phrase.removeFirst(verb.count) }
        if verb != nil {
            phrase = phrase.replacingOccurrences(of: targetSuffix, with: "", options: .regularExpression)
        }
        var evaluate = verb == "calculate " || verb == "add "
        for suffix in [" and press enter", " and press equals", " equals"] where phrase.hasSuffix(suffix) {
            phrase.removeLast(suffix.count)
            evaluate = true
            break
        }
        let number = NumberFormatter()
        number.locale = Locale(identifier: "en_US")
        number.numberStyle = .spellOut
        for (word, symbol) in [
            ("multiplied by", "*"), ("divided by", "/"), ("plus", "+"), ("minus", "-"), ("times", "*"),
            ("and", "+"),
        ] {
            if word == "and" && verb != "add " { continue }
            phrase = phrase.replacingOccurrences(of: " " + word + " ", with: " " + symbol + " ")
        }
        let normalized = phrase.split(separator: " ").map { term in
            let value = String(term)
            if term.first?.isLetter == true, let n = number.number(from: value),
                number.string(from: n) == value
            {
                return n.stringValue
            }
            return value
        }.joined(separator: " ")
        guard keys(normalized) != nil, verb != nil || normalized.contains(where: { "+-*/×÷".contains($0) })
        else { return nil }
        return .expression(normalized.replacingOccurrences(of: " ", with: ""), evaluate: evaluate)
    }
    struct Display: Equatable {
        let input: String
        var previous: String? = nil
        static func normalize(_ raw: String) -> String {
            raw.filter { !$0.isWhitespace && $0 != "\u{200e}" && $0 != "\u{200f}" }
                .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "×", with: "*")
                .replacingOccurrences(of: "÷", with: "/")
        }
    }
    struct Driver {
        var read: @MainActor (Target) throws -> Display = CalculatorInput.display
        var type: @MainActor ([CGKeyCode], Target) throws -> Void = CalculatorInput.send
        var equals: @MainActor (Target, Display) throws -> Void = CalculatorInput.equals
        var wait: Duration = .milliseconds(1200)

        @MainActor func run(_ command: Command, on app: Target, current: () -> Bool) async throws -> String {
            func check() throws {
                try Task.checkCancellation()
                guard current() else { throw Window.changed }
            }
            func observe(_ expected: (Display) -> Bool) async throws -> Display {
                let deadline = ContinuousClock.now.advanced(by: wait)
                repeat {
                    try await Task.sleep(for: .milliseconds(40))
                    try check()
                    let value = try read(app)
                    if expected(value) { return value }
                } while ContinuousClock.now < deadline
                throw Failure("Calculator didn’t confirm the change. Check its display before retrying.")
            }
            try check()
            var before = try read(app)
            if case .expression(let text, let evaluate) = command {
                let expected = Display.normalize(text)
                guard let codes = CalculatorInput.keys(text) else { throw Failure("Unsupported expression.") }
                if before.input != expected || before.previous != nil {
                    guard before.input == "0" || before.previous != nil else {
                        throw Failure("Calculator has unfinished input. Clear it first.")
                    }
                    try check()
                    try type(codes, app)
                    before = try await observe { $0.input == expected && $0.previous == nil }
                }
                if !evaluate { return "Calculator shows " + expected + "." }
            }
            guard before.previous == nil, CalculatorInput.keys(before.input) != nil,
                before.input.contains(where: { "+-*/".contains($0) })
            else {
                throw Failure("Enter an expression in Calculator first.")
            }
            try check()
            try equals(app, before)
            let expression = before.input
            let result = try await observe { value in
                value.previous == expression
                    && value.input.range(of: #"^-?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil
            }
            return "Calculator shows " + result.input + "."
        }
    }

    @MainActor private static func controls(_ target: Target) throws -> (Display, AXUIElement?) {
        guard accepts(target), Target.front == target, !IsSecureEventInputEnabled() else {
            throw Window.changed
        }
        guard AXIsProcessTrusted() else { throw Desktop.accessRequired }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let focused = Desktop.attribute(app, kAXFocusedWindowAttribute),
            CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { throw Window.changed }
        let window = focused as! AXUIElement
        guard Desktop.attribute(window, kAXIdentifierAttribute) as? String == "main",
            Desktop.attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
        else { throw Window.changed }
        var stack = [window]
        var fields = [String: String]()
        var equals: AXUIElement?
        let invalid = Failure("Can’t verify Calculator. Use its basic keypad and close the sidebar.")
        let end = ContinuousClock.now.advanced(by: .milliseconds(450))
        for _ in 0..<100 {
            guard let node = stack.popLast() else { break }
            guard ContinuousClock.now < end else { throw invalid }
            let role = Desktop.attribute(node, kAXRoleAttribute) as? String
            if role == "AXButton" {
                let name = (Desktop.attribute(node, kAXTitleAttribute) as? String) ?? ""
                let label = (Desktop.attribute(node, kAXDescriptionAttribute) as? String) ?? ""
                let identifier = Desktop.attribute(node, kAXIdentifierAttribute) as? String ?? ""
                if [name, label, identifier].contains(where: { ["Equals", "="].contains($0) }) {
                    guard equals == nil else { throw invalid }
                    equals = node
                }
                continue
            }
            let children = Desktop.attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
            if role == "AXScrollArea" {
                guard let id = Desktop.attribute(node, kAXIdentifierAttribute) as? String,
                    ["StandardInputView", "StandardResultView"].contains(id)
                else { continue }
                let values = children.compactMap { child -> String? in
                    guard Desktop.attribute(child, kAXRoleAttribute) as? String == "AXStaticText" else {
                        return nil
                    }
                    return Desktop.attribute(child, kAXValueAttribute) as? String ?? Desktop.attribute(
                        child, kAXDescriptionAttribute) as? String
                }
                guard fields[id] == nil, values.count == 1 else { throw invalid }
                fields[id] = Display.normalize(values[0])
            } else if ["AXWindow", "AXGroup", "AXSplitGroup"].contains(role ?? "") {
                stack.append(contentsOf: children)
            }
        }
        guard stack.isEmpty, let value = fields["StandardInputView"], !value.isEmpty, Target.front == target,
            let current = Desktop.attribute(app, kAXFocusedWindowAttribute), CFEqual(window, current)
        else { throw invalid }
        return (Display(input: value, previous: fields["StandardResultView"]), equals)
    }
    @MainActor static func display(_ target: Target) throws -> Display { try controls(target).0 }
    @MainActor static func equals(_ target: Target, _ expected: Display) throws {
        let (value, button) = try controls(target)
        guard value == expected, let button, !IsSecureEventInputEnabled(), Target.front == target,
            AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        else {
            throw Failure("Couldn’t press Equals in Calculator.")
        }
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
