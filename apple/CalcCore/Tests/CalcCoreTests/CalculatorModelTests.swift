import Foundation
import Testing
@testable import CalcCore

@MainActor struct CalculatorModelTests {
    let store: HistoryStore
    let model: CalculatorModel

    init() throws {
        store = try HistoryStore.inMemory()
        model = CalculatorModel(store: store, locale: Locale(identifier: "en_US"))
    }

    func press(_ keys: Key...) { keys.forEach(model.press) }

    @Test func typingBuildsCanonical() {
        press(.digit(1), .digit(2), .multiply, .digit(3))
        #expect(model.expression == "12×3")
    }

    @Test func equalsSavesOnce() throws {
        press(.digit(2), .add, .digit(2), .equals, .equals)
        #expect(model.result == "4")
        #expect(try store.all().count == 1)
    }

    @Test func previewWhileTyping() throws {
        press(.digit(3))
        #expect(model.preview == nil)  // lone number: nothing to show
        press(.add, .digit(3), .digit(2))
        #expect(model.preview == "35")
        press(.add)
        #expect(model.preview == nil)  // incomplete
        press(.backspace, .equals)
        #expect(model.preview == nil)  // result shown instead
        #expect(try store.all().count == 1)
    }

    @Test func incompleteDoesNothing() throws {
        press(.digit(5), .add, .equals)
        #expect(model.error == .syntax)
        #expect(model.expression == "5+")
        #expect(try store.all().isEmpty)
    }

    @Test func divideByZeroNotSaved() throws {
        press(.digit(1), .divide, .digit(0), .equals)
        #expect(model.error == .divideByZero)
        #expect(try store.all().isEmpty)
    }

    @Test func errorClearsOnNextKey() {
        press(.digit(5), .add, .equals, .digit(1))
        #expect(model.error == nil)
        #expect(model.expression == "5+1")
    }

    @Test func digitAfterResultStartsFresh() {
        press(.digit(2), .add, .digit(2), .equals, .digit(5))
        #expect(model.expression == "5")
        #expect(model.result == nil)
    }

    @Test func operatorAfterResultContinues() {
        press(.digit(2), .add, .digit(2), .equals, .add)
        #expect(model.expression == "4+")
    }

    @Test func negativeResultContinuesWithCanonicalMinus() {
        press(.digit(1), .subtract, .digit(4), .equals, .multiply)
        #expect(model.expression == "−3×")
    }

    @Test func negateTogglesLastNumber() {
        press(.digit(5), .negate)
        #expect(model.expression == "−5")
        press(.negate)
        #expect(model.expression == "5")
        press(.add, .digit(3), .negate)
        #expect(model.expression == "5+−3")
    }

    @Test func percentParensAndDecimal() {
        press(.openParen, .digit(1), .decimal, .digit(5), .closeParen, .percent)
        #expect(model.expression == "(1.5)%")
    }

    @Test func backspaceAndClear() {
        press(.digit(1), .digit(2), .backspace)
        #expect(model.expression == "1")
        press(.add, .equals, .clear)
        #expect(model.expression == "")
        #expect(model.result == nil)
        #expect(model.error == nil)
    }

    @Test func pasteNormalizes() throws {
        let de = CalculatorModel(store: store, locale: Locale(identifier: "de_DE"))
        de.paste("1.234,5+1")
        #expect(de.expression == "1234.5+1")
    }

    @Test func reuseAppendsResult() throws {
        press(.digit(2), .add, .digit(2), .equals, .add)
        model.reuse(try #require(model.recent.first))
        #expect(model.expression == "4+4")
    }

    @Test func reuseAfterResultReplaces() throws {
        press(.digit(2), .add, .digit(2), .equals)
        model.reuse(try #require(model.recent.first))
        #expect(model.expression == "4")
    }

    @Test func reuseExpression() throws {
        press(.digit(2), .add, .digit(2), .equals)
        let entry = try #require(model.recent.first)
        model.reuse(entry, expression: true)
        #expect(model.expression == "2+2")
        press(.multiply)
        model.reuse(entry, expression: true)
        #expect(model.expression == "2+2×(2+2)")
    }

    @Test func recentRefreshes() {
        press(.digit(2), .add, .digit(2), .equals)
        #expect(model.recent.first?.result == "4")
    }
}

@Test func typedCharactersMapToKeys() {
    #expect(Key(typed: "7") == .digit(7))
    #expect(Key(typed: "\u{7F}") == .backspace)
    #expect(Key(typed: "\u{8}") == .backspace)
    #expect(Key(typed: ".") == .decimal)
    #expect(Key(typed: "+") == .add)
    #expect(Key(typed: "-") == .subtract)
    #expect(Key(typed: "*") == .multiply)
    #expect(Key(typed: "x") == .multiply)
    #expect(Key(typed: "/") == .divide)
    #expect(Key(typed: "%") == .percent)
    #expect(Key(typed: "(") == .openParen)
    #expect(Key(typed: ")") == .closeParen)
    #expect(Key(typed: "=") == .equals)
    #expect(Key(typed: "\r") == .equals)
    #expect(Key(typed: "a") == nil)
}

@Test func typedCommaFollowsLocale() {
    #expect(Key(typed: ",", locale: Locale(identifier: "en_US")) == nil)
    #expect(Key(typed: ",", locale: Locale(identifier: "de_DE")) == .decimal)
    #expect(Key(typed: ".", locale: Locale(identifier: "de_DE")) == .decimal)
}

extension CalculatorModelTests {
    @Test func reuseAfterNumberMultiplies() throws {
        press(.digit(4), .add, .digit(4), .equals, .digit(1), .digit(2))
        model.reuse(try #require(model.recent.first))
        #expect(model.expression == "12×8")
    }

    @Test func reuseAfterParenMultiplies() throws {
        press(.digit(4), .add, .digit(4), .equals, .openParen, .digit(2), .closeParen)
        model.reuse(try #require(model.recent.first))
        #expect(model.expression == "(2)×8")
    }

    @Test func negateAfterResultNegatesResult() {
        press(.digit(5), .add, .digit(3), .equals, .negate)
        #expect(model.expression == "−8")
        #expect(model.result == nil)
    }

    @Test func leadingDecimalPointEvaluates() {
        press(.decimal, .digit(5), .multiply, .digit(2), .equals)
        #expect(model.result == "1")
    }

    @Test func secondDecimalPointIgnored() {
        press(.digit(1), .decimal, .digit(2), .decimal, .digit(3))
        #expect(model.expression == "1.23")
        press(.add, .digit(4), .decimal)
        #expect(model.expression == "1.23+4.")
    }
}

@Test func typedNativeDigitsMapToKeys() {
    #expect(Key(typed: "৫") == .digit(5))
    #expect(Key(typed: "٧") == .digit(7))
    #expect(Key(typed: "۳") == .digit(3))
}

@Test func numpadEnterIsEquals() {
    #expect(Key(typed: "\u{3}") == .equals)
}

extension CalculatorModelTests {
    @Test func negateWrapsParenGroup() {
        press(.openParen, .digit(2), .add, .digit(3), .closeParen, .negate)
        #expect(model.expression == "−(2+3)")
        press(.negate)
        #expect(model.expression == "(2+3)")
        press(.multiply, .openParen, .digit(1), .closeParen, .negate)
        #expect(model.expression == "(2+3)×−(1)")
    }

    @Test func negateWrapsPercent() {
        press(.digit(2), .digit(0), .digit(0), .add, .digit(1), .digit(0), .percent, .negate)
        #expect(model.expression == "200+−10%")
        press(.equals)
        #expect(model.result == "180")
    }

    @Test func equalsOnEmptyDoesNothing() {
        press(.equals)
        #expect(model.error == nil)
        #expect(model.result == nil)
    }

    @Test func loneNumberNotSaved() throws {
        press(.digit(1), .decimal, .digit(5), .digit(0), .equals)
        #expect(model.result == "1.5")
        press(.clear, .digit(7), .negate, .equals)
        #expect(model.result == "-7")
        #expect(try store.all().isEmpty)
    }
}

extension CalculatorModelTests {
    @Test func windowsShareRecent() {
        let other = CalculatorModel(store: store, locale: Locale(identifier: "en_US"))
        press(.digit(2), .add, .digit(2), .equals)
        #expect(other.recent.first?.result == "4")
        #expect(other.expression == "")  // input stays per window
    }

    @Test func memoryAddSubtractRecallClear() {
        press(.digit(2), .add, .digit(3), .equals, .memoryAdd)  // adds the result: 5
        press(.digit(4), .memoryAdd)  // adds the input so far: 9
        press(.digit(1), .memorySubtract)  // input is now 41: 9 − 41
        #expect(model.memory == "-32")
        press(.clear, .digit(2), .memoryRecall)
        #expect(model.expression == "2×−32")
        press(.memoryClear)
        #expect(model.memory == nil)
        press(.memoryRecall)
        #expect(model.expression == "2×−32")
    }

    @Test func memoryIgnoresIncompleteInput() {
        press(.digit(5), .add, .memoryAdd)
        #expect(model.memory == nil)
        #expect(model.expression == "5+")
    }
}

extension CalculatorModelTests {
    @Test func editsAtCursor() {
        press(.digit(1), .digit(3), .add, .digit(4))
        model.moveCursor(to: 1)
        press(.digit(2))
        #expect(model.expression == "123+4")
        press(.backspace, .backspace)
        #expect(model.expression == "3+4")
        #expect(model.cursor == 0)
        press(.backspace)
        model.deleteForward()
        #expect(model.expression == "+4")
    }

    @Test func movesByCharacterNumberAndLine() {
        model.paste("120+45")
        model.move(.character, forward: false)
        #expect(model.cursor == 5)
        model.move(.token, forward: false)
        #expect(model.cursor == 4)
        model.move(.token, forward: false)
        model.move(.token, forward: false)
        #expect(model.cursor == 0)
        model.move(.character, forward: false)
        #expect(model.cursor == 0)
        model.move(.token, forward: true)
        #expect(model.cursor == 3)
        model.move(.line, forward: true)
        model.move(.character, forward: true)
        #expect(model.cursor == 6)
    }

    @Test func selectionIsCopiedReplacedAndCollapsed() {
        model.paste("120+45")
        model.move(.token, forward: false, extending: true)
        #expect(model.selectedText == "45")
        model.paste("1,000")
        #expect(model.expression == "120+1000")
        #expect(model.selectedText == nil)
        model.selectAll()
        model.move(.character, forward: false)
        #expect(model.cursor == 0)
        model.selectAll()
        press(.digit(7))
        #expect(model.expression == "7")
    }

    @Test func movingAfterResultReopensExpression() throws {
        press(.digit(2), .add, .digit(2), .equals)
        model.selectAll()
        #expect(model.result == "4")  // ⌘A ⌘C copies the result
        model.move(.character, forward: false)
        #expect(model.result == nil)
        press(.digit(1), .equals)
        #expect(model.expression == "2+12")
        #expect(model.result == "14")
    }

    @Test func pasteAfterResultStartsFresh() {
        press(.digit(2), .add, .digit(2), .equals)
        model.paste("9")
        #expect(model.expression == "9")
    }

    @Test func decimalAndNegateUseNumberAtCursor() {
        model.paste("12.5+34")
        model.moveCursor(to: 1)
        press(.decimal)
        #expect(model.expression == "12.5+34")
        press(.negate)
        #expect(model.expression == "−12.5+34")
        #expect(model.cursor == 2)
        press(.negate)
        #expect(model.expression == "12.5+34")
        #expect(model.cursor == 1)
    }

    @Test func recallBeforeNumberMultiplies() {
        press(.digit(5), .memoryAdd)
        model.moveCursor(to: 0)
        press(.memoryRecall)
        #expect(model.expression == "5×5")
        #expect(model.cursor == 2)
    }

    @Test func combiningMarkPasteKeepsCursorInBounds() {
        press(.digit(1))
        model.paste("\u{301}")
        press(.digit(2))
        #expect(model.cursor <= model.expression.count)
    }
}
