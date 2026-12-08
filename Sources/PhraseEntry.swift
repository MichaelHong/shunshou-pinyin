import Foundation

struct PhraseEntry {
    let input: String
    let text: String

    init(input: String, text: String) throws {
        self.input = try Self.keyboardCode(input)
        self.text = try Self.word(text)
    }

    enum Validation: LocalizedError {
        case code, word

        var errorDescription: String? {
            switch self {
            case .code: "拼音或简码需含英文字母，可用空格或单引号分隔音节，最长 64 个字符。"
            case .word: "词语需为 1–48 个字符，放在同一行。"
            }
        }
    }

    static func keyboardCode(_ input: String) throws -> String {
        let code = input.precomposedStringWithCompatibilityMapping
            .lowercased()
            .map { character -> String in
                let scalars = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
                return scalars.first == "u" && scalars.contains("\u{0308}") ? "v" : String(character)
            }
            .joined()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "’", with: "'")
            .filter { !$0.isWhitespace }
        guard code.count <= 64, code.range(of: "^[a-z]+('[a-z]+)*$", options: .regularExpression) != nil else {
            throw Validation.code
        }
        return code
    }

    static func word(_ text: String) throws -> String {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, phrase.count <= 48,
              !phrase.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw Validation.word
        }
        return phrase
    }
}
