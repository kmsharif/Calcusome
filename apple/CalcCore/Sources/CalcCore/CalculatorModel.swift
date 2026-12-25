import Foundation
import Observation

public enum Key: Hashable, Sendable {
    case digit(Int), decimal, add, subtract, multiply, divide, percent, openParen, closeParen
    case negate, backspace, clear, equals
    case memoryAdd, memorySubtract, memoryRecall, memoryClear

    var symbol: Character? {
        switch self {
        case .digit(let d): Character(String(d))
        case .decimal: "."
        case .add: "+"
        case .subtract: "−"
        case .multiply: "×"
        case .divide: "÷"
        case .percent: "%"
        case .openParen: "("
        case .closeParen: ")"
        default: nil
        }
    }

    /// Hardware keyboard input. "," is the decimal point only where the locale uses it;
    /// elsewhere it's grouping and ignored, matching how pasted text is read.
    public init?(typed c: Character, locale: Locale = .current) {
        if c.unicodeScalars.count == 1, let scalar = c.unicodeScalars.first,
           case let ascii = InputNormalizer.asciiDigit(scalar), ("0"..."9").contains(ascii) {
            self = .digit(Int(ascii.value) - 0x30)  // Bengali, Arabic-Indic, Persian keyboards too
            return
        }
        switch c {
        case ".": self = .decimal
        case "," where locale.decimalSeparator == ",": self = .decimal
        case "+": self = .add
        case "-", "−": self = .subtract
        case "*", "x", "X", "×": self = .multiply
        case "/", "÷": self = .divide
        case "%": self = .percent
        case "(": self = .openParen
        case ")": self = .closeParen
        case "=", "\r", "\n", "\u{3}": self = .equals  // U+0003 is numpad Enter on Mac
        case "\u{7F}", "\u{8}": self = .backspace  // Mac Backspace sends U+007F; hardware keyboards on iPad send U+0008
        default: return nil
        }
    }

    var isOperator: Bool { [.add, .subtract, .multiply, .divide, .percent].contains(self) }
}

@MainActor @Observable public final class CalculatorModel {
    public private(set) var expression = ""
    /// Insertion point, as a character offset into `expression`.
    public private(set) var cursor = 0
    /// The other end of the selection; equal to `cursor` when nothing is selected.
    private var anchor = 0
    public private(set) var result: String?
    public private(set) var error: CalcError?
    /// Calculator memory (M+, M−, MR, MC), canonical like `result`; nil when empty.
    public private(set) var memory: String?

    @ObservationIgnored private let store: HistoryStore
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private var lastSaved: String?

    public init(store: HistoryStore, locale: Locale = .current) {
        self.store = store
        self.locale = locale
    }

    public func press(_ key: Key) {
        error = nil
        switch key {
        case .equals: if !expression.isEmpty { evaluate() }
        case .clear: setExpression(""); result = nil; lastSaved = nil
        case .backspace: startEditing(); delete(forward: false)
        case .negate:
            if let result { setExpression(Self.asExpression(result)); self.result = nil }  // negate the shown result
            negateOperandAtCursor()
        case .memoryAdd: addToMemory(negated: false)
        case .memorySubtract: addToMemory(negated: true)
        case .memoryRecall: if let memory { insert(Self.asExpression(memory)) }
        case .memoryClear: memory = nil
        case .decimal:
            startEditing()
            replaceSelection(with: "")
            if !numberAtCursor.contains(".") { replaceSelection(with: ".") }
        default:
            guard let symbol = key.symbol else { return }
            if let result, key.isOperator {
                setExpression(Self.asExpression(result))  // continue from the result
                self.result = nil
            } else {
                startEditing()
            }
            replaceSelection(with: String(symbol))
        }
    }

    /// Inserts at the cursor, replacing the selection; after a result it starts a new expression.
    public func paste(_ text: String) {
        let text = InputNormalizer.normalize(text, locale: locale)
        guard !text.isEmpty else { return }
        startEditing()
        replaceSelection(with: text)
        error = nil
    }

    // MARK: Cursor and selection

    public enum Step: Sendable { case character, token, line }

    public var selection: Range<Int> { min(cursor, anchor)..<max(cursor, anchor) }

    /// The selected part of the expression, or nil when nothing is selected or a result is showing.
    public var selectedText: String? {
        guard result == nil, !selection.isEmpty else { return nil }
        return String(Array(expression)[selection])
    }

    /// Moving after a result reopens its expression for editing.
    public func moveCursor(to offset: Int, extending: Bool = false) {
        reopen()
        cursor = max(0, min(offset, expression.count))
        if !extending { anchor = cursor }
    }

    /// A token is a whole number or a single symbol.
    public func move(_ step: Step, forward: Bool, extending: Bool = false) {
        reopen()
        if step == .character, !extending, !selection.isEmpty {
            return moveCursor(to: forward ? selection.upperBound : selection.lowerBound)
        }
        let chars = Array(expression)
        var target = cursor + (forward ? 1 : -1)
        switch step {
        case .character: break
        case .line: target = forward ? chars.count : 0
        case .token:
            func isNumber(_ i: Int) -> Bool { chars.indices.contains(i) && Self.isNumberPart(chars[i]) }
            if forward, isNumber(cursor) {
                while isNumber(target) { target += 1 }
            } else if !forward, isNumber(cursor - 1) {
                while isNumber(target - 1) { target -= 1 }
            }
        }
        moveCursor(to: target, extending: extending)
    }

    /// Does nothing while a result is showing: copy already takes the whole result.
    public func selectAll() {
        guard result == nil else { return }
        anchor = 0
        cursor = expression.count
    }

    public func deleteForward() {
        error = nil
        startEditing()
        delete(forward: true)
    }

    private func reopen() {
        guard result != nil else { return }
        result = nil
        setExpression(expression)
    }

    private func setExpression(_ text: String) {
        expression = text
        cursor = text.count
        anchor = cursor
    }

    private func replaceSelection(with text: String) {
        var chars = Array(expression)
        let start = selection.lowerBound
        chars.replaceSubrange(selection, with: text)
        expression = String(chars)
        cursor = min(start + text.count, expression.count)  // a pasted combining mark can merge into its neighbour
        anchor = cursor
    }

    private func delete(forward: Bool) {
        if selection.isEmpty { move(.character, forward: forward, extending: true) }
        replaceSelection(with: "")
    }

    private static func isNumberPart(_ c: Character) -> Bool { c.isNumber || c == "." }

    /// Chip tap: insert a past result (or its expression), or start from it right after "=".
    /// An expression joining existing input is parenthesised so it keeps its meaning.
    public func reuse(_ entry: HistoryEntry, expression useExpression: Bool = false) {
        if useExpression { insert(entry.expression, group: true) } else { insert(Self.asExpression(entry.result)) }
        error = nil
    }

    private func insert(_ text: String, group: Bool = false) {
        startEditing()
        replaceSelection(with: "")
        let chars = Array(expression)
        let joinsLeft = cursor > 0 && (chars[cursor - 1].isNumber || ".)%".contains(chars[cursor - 1]))
        let joinsRight = cursor < chars.count && (Self.isNumberPart(chars[cursor]) || chars[cursor] == "(")
        replaceSelection(with: (joinsLeft ? "×" : "") + (group && !chars.isEmpty ? "(\(text))" : text))
        if joinsRight {
            replaceSelection(with: "×")
        }
    }

    /// Adds the shown value (the result, or the expression so far) to memory.
    private func addToMemory(negated: Bool) {
        guard let value = result ?? (try? Engine.evaluate(expression)) else { return }
        let operand = "(\(Self.asExpression(value)))"
        do {
            memory = try Engine.evaluate(memory.map { "(\(Self.asExpression($0)))" + (negated ? "−" : "+") + operand }
                                         ?? (negated ? "−" + operand : operand))
        } catch {
            self.error = error
        }
    }

    private func evaluate() {
        do {
            let value = try Engine.evaluate(expression)
            result = value
            guard expression != lastSaved, !isLoneNumber else { return }
            guard (try? store.add(expression: expression, result: value)) != nil else { return }
            lastSaved = expression
        } catch {
            self.error = error
        }
    }

    /// Live result while typing; nil until the expression is complete and does real work.
    public var preview: String? {
        guard result == nil, !isLoneNumber else { return nil }
        return try? Engine.evaluate(expression)
    }

    private var isLoneNumber: Bool {
        expression.drop { $0 == "−" }.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// Typing after a result starts a new expression.
    private func startEditing() {
        if result != nil { setExpression(""); result = nil }
    }

    /// End of the number the cursor touches.
    private var numberEnd: Int {
        let chars = Array(expression)
        return chars[cursor...].firstIndex { !Self.isNumberPart($0) } ?? chars.count
    }

    private var numberAtCursor: String {
        let chars = Array(expression)
        let start = chars[..<cursor].lastIndex { !Self.isNumberPart($0) }.map { $0 + 1 } ?? 0
        return String(chars[start..<numberEnd])
    }

    /// Start of the operand ending at `end`: a number or a parenthesised group, either optionally followed by %.
    private func operandStart(endingAt end: Int) -> Int? {
        let chars = Array(expression)
        var i = end
        if i > 0, chars[i - 1] == "%" { i -= 1 }
        if i > 0, chars[i - 1] == ")" {
            var depth = 0
            repeat {
                i -= 1
                if chars[i] == ")" { depth += 1 } else if chars[i] == "(" { depth -= 1 }
            } while depth > 0 && i > 0
            return depth == 0 ? i : nil
        }
        while i > 0, chars[i - 1].isNumber || chars[i - 1] == "." { i -= 1 }
        return i
    }

    private func negateOperandAtCursor() {
        guard let start = operandStart(endingAt: numberEnd) else { return }
        let chars = Array(expression)
        let unaryMinus = start > 0 && chars[start - 1] == "−"
            && (start == 1 || "+−×÷(".contains(chars[start - 2]))
        if unaryMinus {
            expression = String(chars[..<(start - 1)] + chars[start...])
            cursor = max(0, cursor - 1)
        } else {
            expression = String(chars[..<start]) + "−" + String(chars[start...])
            cursor += 1
        }
        anchor = cursor
    }

    /// Newest results for the chips; reading `revision` keeps every window in step with the store.
    public var recent: [HistoryEntry] {
        _ = store.revision
        return (try? store.recent(limit: 8)) ?? []
    }

    /// Canonical results use ASCII "-"; expressions use "−".
    private static func asExpression(_ result: String) -> String {
        result.replacingOccurrences(of: "-", with: "−")
    }
}
