import Foundation
import KanaKanjiConverterModule

public enum InputState: Sendable, Hashable {
    case none
    case attachDiacritic(String)
    case composing
    case previewing
    case selecting
    case unicodeInput(String)

    // This kind of code can only get complex, so disable the lint
    // swiftlint:disable:next cyclomatic_complexity
    public func event(
        eventCore event: KeyEventCore,
        userAction: UserAction,
        inputLanguage: InputLanguage,
        liveConversionEnabled: Bool,
        keyBindingStyle: Config.KeyBindingStyle.Value = .macOS
    ) -> (ClientAction, ClientActionCallback) {
        if case .continuation = userAction {
            switch self {
            case .none:
                return (.requestContinuation, .fallthrough)
            case .composing, .previewing, .selecting:
                return (.commitMarkedTextAndRequestContinuation, .transition(.none))
            case .attachDiacritic, .unicodeInput:
                return (.fallthrough, .fallthrough)
            }
        }
        if event.modifierFlags.contains(.command) {
            return (.fallthrough, .fallthrough)
        }
        if event.modifierFlags.contains(.option) {
            switch userAction {
            case .input, .deadKey, .backspace, .deleteForward:
                break
            case .enter where self == .composing:
                break
            case .tab where self == .composing || self == .previewing || self == .selecting:
                break
            case .navigation(let direction) where self == .composing || self == .previewing || self == .selecting:
                switch direction {
                case .up, .down, .left, .right:
                    return (.consume, .fallthrough)
                }
            case .escape where self == .composing || self == .previewing || self == .selecting:
                return (.consume, .fallthrough)
            case .英数 where self == .composing || self == .previewing || self == .selecting:
                return (.consume, .fallthrough)
            case .かな where self == .composing || self == .previewing || self == .selecting:
                return (.consume, .fallthrough)
            default:
                return (.fallthrough, .fallthrough)
            }
        }
        if event.modifierFlags.contains(.control), case .input(let pieces) = userAction, UserAction.typedSpace(in: pieces) != nil {
            // Ctrl+Shift+Space types its space into a reading being typed only, where it is shown as marked text. Under
            // this key macOS takes no insertion of a single character from an input method: with nothing typed the key
            // is the app's, and on a conversion shown, whose commit can be a single character, it does nothing
            switch self {
            case .none:
                return (.fallthrough, .fallthrough)
            case .composing:
                break
            case .attachDiacritic, .previewing, .selecting, .unicodeInput:
                return (.consume, .fallthrough)
            }
        }
        if event.modifierFlags.contains(.control) {
            switch userAction {
            case .unknown where self == .composing || self == .previewing || self == .selecting:
                return (.consume, .fallthrough)
            default:
                break
            }
        }
        switch self {
        case .none:
            switch userAction {
            case .input(let string):
                switch inputLanguage {
                case .japanese:
                    if let space = UserAction.typedSpace(in: string) {
                        // Option+Space with nothing typed: the space goes in directly, as Space's does
                        return (.insertWithoutMarkedText(space), .fallthrough)
                    }
                    return (.appendPieceToMarkedText(string), .transition(.composing))
                case .english:
                    // Insert directly
                    return (.insertWithoutMarkedText(string.inputString(preferIntention: true)), .fallthrough)
                }
            case .deadKey(let diacritic):
                if inputLanguage == .english {
                    return (.consume, .transition(.attachDiacritic(diacritic)))
                } else {
                    return (.fallthrough, .fallthrough)
                }
            case .number(let number):
                switch inputLanguage {
                case .japanese:
                    return (.appendPieceToMarkedText([number.inputPiece]), .transition(.composing))
                case .english:
                    return (.insertWithoutMarkedText(number.inputString), .fallthrough)
                }
            case .英数:
                return (.selectInputLanguage(.english), .fallthrough)
            case .かな:
                return (.selectInputLanguage(.japanese), .fallthrough)
            case .space(let isFullSpace):
                if inputLanguage != .english && isFullSpace {
                    return (.insertWithoutMarkedText("　"), .fallthrough)
                } else {
                    return (.insertWithoutMarkedText(" "), .fallthrough)
                }
            case .startUnicodeInput:
                return (.enterUnicodeInputMode, .transition(.unicodeInput("")))
            case .unknown, .navigation, .backspace, .deleteForward, .enter, .escape, .function, .editSegment, .tab, .forget, .continuation:
                return (.fallthrough, .fallthrough)
            }
        case .attachDiacritic(let diacritic):
            switch userAction {
            case .input(let string):
                let string = string.inputString(preferIntention: true)
                if let result = DiacriticAttacher.attach(deadKeyChar: diacritic, with: string, shift: event.modifierFlags.contains(.shift)) {
                    return (.insertWithoutMarkedText(result), .transition(.none))
                } else {
                    return (.insertWithoutMarkedText(diacritic + string), .transition(.none))
                }
            case .deadKey(let newDiacritic):
                return (.insertWithoutMarkedText(diacritic), .transition(.attachDiacritic(newDiacritic)))
            case .number(let number):
                return (.insertWithoutMarkedText(diacritic + number.inputString), .transition(.none))
            case .backspace, .escape:
                return (.stopComposition, .transition(.none))
            case .かな:
                return (.selectInputLanguage(.japanese), .transition(.none))
            case .function:
                return (.consume, .fallthrough)
            case .enter:
                return (.insertWithoutMarkedText(diacritic + "\n"), .transition(.none))
            case .tab:
                return (.insertWithoutMarkedText(diacritic + "\t"), .transition(.none))
            case .startUnicodeInput:
                return (.insertWithoutMarkedText(diacritic), .transition(.unicodeInput("")))
            case .unknown, .space, .英数, .navigation, .editSegment, .forget, .deleteForward, .continuation:
                return (.insertWithoutMarkedText(diacritic), .transition(.none))
            }
        case .composing:
            switch userAction {
            case .input(let string):
                return (.appendPieceToMarkedText(string), .fallthrough)
            case .number(let number):
                return (.appendPieceToMarkedText([number.inputPiece]), .fallthrough)
            case .backspace:
                if event.modifierFlags.contains(.option) {
                    return (.consume, .fallthrough)
                } else {
                    return (.removeLastMarkedText, .basedOnBackspace(ifIsEmpty: .none, ifIsNotEmpty: .composing))
                }
            case .deleteForward:
                // Forward delete during conversion is handled by the IME, not passed through to the app (#355)
                if event.modifierFlags.contains(.option) {
                    return (.consume, .fallthrough)
                } else {
                    return (.removeForwardMarkedText, .basedOnBackspace(ifIsEmpty: .none, ifIsNotEmpty: .composing))
                }
            case .enter:
                if event.modifierFlags.contains(.option) {
                    return (.consume, .fallthrough)
                } else {
                    return (.commitMarkedText, .transition(.none))
                }
            case .escape:
                if liveConversionEnabled {
                    // What live conversion shows goes back to its reading first, as a conversion does (MS-IME, macOS)
                    return (.cancelConversionOrStopComposition, .basedOnRemainingInput(ifIsEmpty: .none, ifIsNotEmpty: .composing))
                }
                return (.stopComposition, .transition(.none))
            case .space:
                if inputLanguage == .english {
                    return (.appendToMarkedText(" "), .fallthrough)
                } else if event.modifierFlags.contains(.shift) {
                    // Shift+Space types a space into the reading, not converted and not committed (a model number, a
                    // phone number, a name written with a space). It is the half-width space whatever Space's width
                    // setting is, here as with nothing typed; the full-width one is Ctrl+Shift+Space and the one of the
                    // setting's width Option+Space, which come as characters typed (see `UserAction`). Space converts.
                    // MS-IME and ATOK convert here with Shift+Space too; their half-width space typed into a composition
                    // is Ctrl+Space, which macOS takes for itself (the previous input source)
                    return (.appendPieceToMarkedText([.character(" ")]), .fallthrough)
                } else if liveConversionEnabled {
                    return (.enterCandidateSelectionMode, .transition(.selecting))
                } else {
                    return (.enterFirstCandidatePreviewMode, .transition(.previewing))
                }
            case let .function(function):
                if keyBindingStyle == .msIME, inputLanguage == .japanese {
                    // MS-IME: the input takes the form without being committed; Enter commits it
                    return (.applyFunction(function), .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                }
                switch function {
                case .six:
                    return (.submitHiraganaCandidate, .transition(.none))
                case .seven:
                    return (.submitKatakanaCandidate, .transition(.none))
                case .eight:
                    return (.submitHankakuKatakanaCandidate, .transition(.none))
                case .nine:
                    return (.submitFullWidthRomanCandidate, .transition(.none))
                case .ten:
                    return (.submitHalfWidthRomanCandidate, .transition(.none))
                }
            case .forget:
                return (.consume, .fallthrough)
            case .tab:
                if event.modifierFlags.contains(.option) {
                    return (.consume, .fallthrough)
                } else {
                    return (.acceptPredictionCandidate, .fallthrough)
                }
            case .英数:
                return (.selectInputLanguage(.english), .fallthrough)
            case .かな:
                return (.selectInputLanguage(.japanese), .fallthrough)
            case .navigation(let direction):
                if direction == .down {
                    return (.enterCandidateSelectionMode, .transition(.selecting))
                } else if direction == .right && event.modifierFlags.contains(.shift) {
                    return (.editSegment(1), .transition(.selecting))
                } else if direction == .left && event.modifierFlags.contains(.shift) {
                    return (.editSegment(-1), .transition(.selecting))
                } else if direction == .left || direction == .right {
                    // The caret moves inside the reading (MS-IME): what live conversion shows goes back to the reading
                    return (.moveCursor(direction == .right ? 1 : -1), .fallthrough)
                } else {
                    // Consume navigation keys
                    return (.consume, .fallthrough)
                }
            case .editSegment(let count):
                return (.editSegment(count), .transition(.selecting))
            case .startUnicodeInput:
                return (.commitMarkedText, .transition(.unicodeInput("")))
            case .unknown, .deadKey, .continuation:
                return (.fallthrough, .fallthrough)
            }
        case .previewing:
            switch userAction {
            case .input(let string):
                return (.commitMarkedTextAndAppendPieceToMarkedText(string), .transition(.composing))
            case .number(let number):
                return (.commitMarkedTextAndAppendPieceToMarkedText([number.inputPiece]), .transition(.composing))
            case .backspace:
                if event.modifierFlags.contains(.option) {
                    return (.consume, .fallthrough)
                } else if keyBindingStyle == .msIME {
                    // MS-IME: BackSpace after conversion does not delete a character. It cancels the conversion and goes back to hiragana
                    return (.cancelConversion, .transition(.composing))
                } else {
                    return (.removeLastMarkedText, .transition(.composing))
                }
            case .deleteForward where keyBindingStyle == .msIME:
                return (.cancelConversion, .transition(.composing))
            case .enter:
                return (.commitMarkedText, .transition(.none))
            case .space:
                return (.enterCandidateSelectionMode, .transition(.selecting))
            case .escape:
                if liveConversionEnabled {
                    // Back to the reading, which live conversion would otherwise show converted again
                    return (.cancelConversion, .transition(.composing))
                }
                return (.hideCandidateWindow, .transition(.composing))
            case let .function(function):
                if keyBindingStyle == .msIME {
                    // MS-IME: the input takes the form without being committed; Enter commits it
                    return (.applyFunction(function), .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                }
                switch function {
                case .six:
                    return (.submitHiraganaCandidate, .transition(.none))
                case .seven:
                    return (.submitKatakanaCandidate, .transition(.none))
                case .eight:
                    return (.submitHankakuKatakanaCandidate, .transition(.none))
                case .nine:
                    return (.submitFullWidthRomanCandidate, .transition(.none))
                case .ten:
                    return (.submitHalfWidthRomanCandidate, .transition(.none))
                }
            case .英数:
                return (.selectInputLanguage(.english), .fallthrough)
            case .かな:
                return (.selectInputLanguage(.japanese), .fallthrough)
            case .forget, .tab, .deleteForward:
                return (.consume, .fallthrough)
            case .navigation(let direction):
                if direction == .down {
                    return (.enterCandidateSelectionMode, .transition(.selecting))
                } else if direction == .right && event.modifierFlags.contains(.shift) {
                    return (.editSegment(1), .transition(.selecting))
                } else if direction == .left && event.modifierFlags.contains(.shift) {
                    return (.editSegment(-1), .transition(.selecting))
                } else if direction == .right && keyBindingStyle == .msIME {
                    // MS-IME: → goes on to the next clause of the conversion shown
                    return (.moveClauseFocus(1), .transition(.selecting))
                } else if direction == .left && keyBindingStyle == .msIME {
                    return (.moveClauseFocus(-1), .transition(.selecting))
                } else {
                    // Consume navigation keys
                    return (.consume, .fallthrough)
                }
            case .editSegment(let count):
                return (.editSegment(count), .transition(.selecting))
            case .startUnicodeInput:
                return (.commitMarkedText, .transition(.unicodeInput("")))
            case .unknown, .deadKey, .continuation:
                return (.fallthrough, .fallthrough)
            }
        case .selecting:
            switch userAction {
            case .input(let string):
                // FIXME: This differs from the macOS standard. In the macOS standard, selecting goes back to composing and input continues.
                return (.commitMarkedTextAndAppendPieceToMarkedText(string), .transition(.composing))
            case .enter:
                if keyBindingStyle == .msIME {
                    // MS-IME: Enter commits the selected candidate and the remaining segments together
                    return (.commitAllCandidates, .transition(.none))
                } else {
                    return (.submitSelectedCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .previewing))
                }
            case .backspace:
                if event.modifierFlags.contains(.option) {
                    return (.consume, .fallthrough)
                } else if keyBindingStyle == .msIME {
                    return (.cancelConversion, .transition(.composing))
                } else {
                    return (.removeLastMarkedText, .basedOnBackspace(ifIsEmpty: .none, ifIsNotEmpty: .composing))
                }
            case .deleteForward where keyBindingStyle == .msIME:
                return (.cancelConversion, .transition(.composing))
            case .escape:
                if liveConversionEnabled {
                    // Back to the reading, with the segments as they were before editing them: closing the candidate
                    // window alone would leave the input shown converted, and the next Esc would clear it
                    return (.cancelConversion, .transition(.composing))
                } else {
                    return (.enterFirstCandidatePreviewMode, .transition(.previewing))
                }
            case .space:
                // If Shift is held, move up
                if event.modifierFlags.contains(.shift) {
                    return (.selectPrevCandidate, .fallthrough)
                } else {
                    return (.selectNextCandidate, .fallthrough)
                }
            case .navigation(let direction):
                if direction == .right {
                    if event.modifierFlags.contains(.shift) {
                        return (.editSegment(1), .fallthrough)
                    } else if keyBindingStyle == .msIME {
                        // MS-IME: → moves to the next clause without committing; Enter commits them all
                        return (.moveClauseFocus(1), .fallthrough)
                    } else {
                        return (.submitSelectedCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                    }
                } else if direction == .left && event.modifierFlags.contains(.shift) {
                    return (.editSegment(-1), .fallthrough)
                } else if direction == .left && keyBindingStyle == .msIME {
                    return (.moveClauseFocus(-1), .fallthrough)
                } else if direction == .down {
                    return (.selectNextCandidate, .fallthrough)
                } else if direction == .up {
                    return (.selectPrevCandidate, .fallthrough)
                } else {
                    return (.consume, .fallthrough)
                }
            case let .function(function):
                if keyBindingStyle == .msIME {
                    // MS-IME: the clause takes the form without being committed; → moves on and Enter commits them all
                    return (.applyFunction(function), .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                }
                switch function {
                case .six:
                    return (.submitHiraganaCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                case .seven:
                    return (.submitKatakanaCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                case .eight:
                    return (.submitHankakuKatakanaCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                case .nine:
                    return (.submitFullWidthRomanCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                case .ten:
                    return (.submitHalfWidthRomanCandidate, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .selecting))
                }
            case .number(let num):
                switch num {
                case .one, .two, .three, .four, .five, .six, .seven, .eight, .nine:
                    if keyBindingStyle == .msIME {
                        // MS-IME: the number chooses the candidate for the clause and moves on to the next one
                        return (.selectNumberCandidateAndMoveToNextClause(num.intValue), .fallthrough)
                    }
                    return (.selectNumberCandidate(num.intValue), .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .previewing))
                case .zero, .shiftZero:
                    return (.commitMarkedTextAndAppendPieceToMarkedText([num.inputPiece]), .transition(.composing))
                }
            case .editSegment(let count):
                return (.editSegment(count), .transition(.selecting))
            case .forget:
                return (.forgetMemory, .fallthrough)
            case .英数:
                // In this case, commit and start alphanumeric input
                // FIXME: This differs from the macOS standard. Specifically, only the equivalent of selectInputLanguage(.english) happens.
                return (.commitMarkedTextAndSelectInputLanguage(.english), .fallthrough)
            case .かな:
                return (.selectInputLanguage(.japanese), .fallthrough)
            case .tab, .deleteForward:
                return (.consume, .fallthrough)
            case .startUnicodeInput:
                return (.submitSelectedCandidateAndEnterUnicodeInputMode, .transition(.unicodeInput("")))
            case .unknown, .deadKey, .continuation:
                return (.fallthrough, .fallthrough)
            }
        case .unicodeInput(let codePoint):
            switch userAction {
            case .input(let pieces):
                let input = pieces.inputString(preferIntention: true).lowercased()
                // Accept hexadecimal digits only
                let hexChars = CharacterSet(charactersIn: "0123456789abcdef")
                let filteredInput = input.unicodeScalars.filter { hexChars.contains($0) }.map { String($0) }.joined()
                if !filteredInput.isEmpty {
                    return (.appendToUnicodeInput(filteredInput), .transition(.unicodeInput(codePoint + filteredInput)))
                } else {
                    return (.consume, .fallthrough)
                }
            case .number(let number):
                let digit = number.inputString
                return (.appendToUnicodeInput(digit), .transition(.unicodeInput(codePoint + digit)))
            case .backspace:
                if codePoint.isEmpty {
                    return (.cancelUnicodeInput, .transition(.none))
                } else {
                    let newCodePoint = String(codePoint.dropLast())
                    return (.removeLastUnicodeInput, .transition(.unicodeInput(newCodePoint)))
                }
            case .enter, .space:
                if codePoint.isEmpty {
                    return (.cancelUnicodeInput, .transition(.none))
                } else {
                    return (.submitUnicodeInput(codePoint), .transition(.none))
                }
            case .escape:
                return (.cancelUnicodeInput, .transition(.none))
            case .英数, .かな, .tab, .forget, .function, .navigation, .editSegment, .deadKey, .startUnicodeInput, .unknown, .deleteForward, .continuation:
                return (.consume, .fallthrough)
            }
        }
    }
}
