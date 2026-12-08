import AppKit
import Carbon

enum InputLanguage: CaseIterable {
    case chinese, english

    var title: String { self == .chinese ? "中文输入" : "英文输入" }
    var other: Self { self == .chinese ? .english : .chinese }
}

struct ShiftTap {
    private static let maximumTapDuration: TimeInterval = 0.6
    private var shiftHeld = false
    private var press: (keyCode: UInt16, timestamp: TimeInterval)?

    mutating func modifiersChanged(keyCode: UInt16, flags: NSEvent.ModifierFlags,
                                   at timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let wasHeld = shiftHeld
        shiftHeld = flags.contains(.shift)
        guard keyCode == kVK_Shift || keyCode == kVK_RightShift,
              flags.isDisjoint(with: [.command, .control, .option, .function]) else {
            cancel()
            return false
        }
        if shiftHeld {
            press = wasHeld ? nil : (keyCode, timestamp)
            return false
        }
        let tapped = press.map {
            $0.keyCode == keyCode && (0...Self.maximumTapDuration).contains(timestamp - $0.timestamp)
        } ?? false
        cancel()
        return tapped
    }

    mutating func cancel() { press = nil }

    mutating func cancel(while flags: NSEvent.ModifierFlags) {
        // Key and mouse events can resynchronize Shift when the host drops a release event.
        shiftHeld = flags.contains(.shift)
        cancel()
    }
}

struct KeyResult {
    let handled: Bool
    var text: String?
    var saved = true

    static let pass = KeyResult(handled: false)
    static let redraw = KeyResult(handled: true)
}

extension Composition {
    func finishForLanguageSwitch() -> KeyResult {
        if isActive { return literal(markedText) }
        cancel(resetContext: true)
        return .redraw
    }

    func handleKey(_ event: NSEvent, fullWidth: Bool, language: InputLanguage = .chinese) -> KeyResult {
        guard language == .chinese else { return .pass }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift, .capsLock])
        let key = event.charactersIgnoringModifiers ?? ""
        if modifiers.contains(.command) || modifiers.contains(.control) {
            if isActive { return passWithPinyin() }
            cancel(resetContext: true)
            return .pass
        }
        if modifiers.contains(.option) {
            if modifiers == .option, let hint = spellingSuggestion,
               event.keyCode == kVK_ANSI_Y || event.keyCode == kVK_ANSI_N {
                return respondToSpelling(hint, accept: event.keyCode == kVK_ANSI_Y)
            }
            if !isActive, modifiers == .option, let index = Int(key), (1...5).contains(index),
               let choice = candidate(index: index - 1) {
                return commit(choice)
            }
            resetTailEdit()
            return .pass
        }

        switch event.keyCode {
        case 53:
            let active = isActive || !candidates.isEmpty
            cancel(resetContext: true, outcome: .cancelled)
            return active ? .redraw : .pass
        case 51 where isActive:
            deleteLast()
            return .redraw
        case 51 where modifiers.isEmpty:
            noteTailBackspace()
            return .pass
        case 48 where isActive && modifiers.isEmpty:
            if choosingCharacters || enterCharacterSelection() { return .redraw }
            return passWithPinyin()
        case 36 where isActive, 76 where isActive:
            return literal(raw)
        case 49 where isActive:
            if let choice = candidate() { return commit(choice) }
            return literal(raw + " ", outcome: .noCandidate)
        case 123 where isActive:
            move(-1)
            return .redraw
        case 124 where isActive:
            move(1)
            return .redraw
        case 125, 121:
            if isActive { movePage(1); return .redraw }
        case 126, 116:
            if isActive { movePage(-1); return .redraw }
        default:
            break
        }

        let actual = event.characters ?? ""
        if modifiers.isDisjoint(with: [.shift, .capsLock]), actual.utf8.count == 1,
           let byte = actual.utf8.first, (97...122).contains(byte) || (byte == 39 && isActive) {
            append(actual)
            return .redraw
        }
        if isActive, modifiers.isEmpty, let index = Int(actual), (1...5).contains(index) {
            if let choice = candidate(index: index - 1) { return commit(choice) }
            if choosingCharacters { return .redraw }
        }
        let punctuation: [String: String] = [",": "，", ".": "。", ";": "；", ":": "：",
                                              "?": "？", "!": "！", "(": "（", ")": "）", "/": "、"]
        if fullWidth, let mark = punctuation[actual] {
            if isActive, !choosingCharacters, let choice = candidate() {
                let result = pick(choice, withPunctuation: true)
                cancel(resetContext: true)
                return KeyResult(handled: true, text: result.text + mark, saved: result.saved)
            }
            return literal(raw + mark, outcome: .punctuation)
        }
        if isActive {
            return passWithPinyin()
        }
        if !actual.isEmpty { cancel(resetContext: true) }
        return .pass
    }

    func commit(_ candidate: Candidate) -> KeyResult {
        if choosingCharacters { return selectCharacter(candidate) }
        let result = pick(candidate)
        return KeyResult(handled: true, text: result.text, saved: result.saved)
    }

    private func literal(_ text: String, outcome: DiagnosticOutcome = .raw) -> KeyResult {
        cancel(resetContext: true, outcome: outcome)
        return KeyResult(handled: true, text: text)
    }

    private func passWithPinyin() -> KeyResult {
        let text = raw
        cancel(resetContext: true)
        return KeyResult(handled: false, text: text)
    }
}
