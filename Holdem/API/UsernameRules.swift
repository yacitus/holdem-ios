import Foundation

/// A client-side approximation of the server's username rules (API §4.2),
/// used only for the hint under username fields. The server is the authority:
/// it also rejects names that mix scripts (for example a Cyrillic letter in a
/// Latin name), reserved or offensive names, and stacked accent marks.
enum UsernameRules {
    static let hint = "3–20 letters, numbers, and underscores (Chinese, Japanese, and Korean characters count as 2)"

    static func looksValid(_ username: String) -> Bool {
        // The server normalizes to NFKC before checking.
        let name = username.precomposedStringWithCompatibilityMapping
        return name.allSatisfy(isAllowed) && (3...20).contains(width(name))
    }

    /// The length the server checks: Chinese, Japanese, and Korean characters
    /// count as 2, and other characters as 1.
    static func width(_ name: String) -> Int {
        name.reduce(0) { sum, character in sum + (isWide(character) ? 2 : 1) }
    }

    /// A letter (with any accents or joined letters), an ASCII digit, or `_`.
    private static func isAllowed(_ character: Character) -> Bool {
        if character == "_" || ("0"..."9").contains(character) { return true }
        let scalars = character.unicodeScalars
        guard let first = scalars.first, isLetter(first), !hangulFillers.contains(first.value) else {
            return false
        }
        return scalars.dropFirst().allSatisfy { isLetter($0) || isMark($0) }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    // Invisible letters the server rejects.
    private static let hangulFillers: Set<UInt32> = [0x115F, 0x1160, 0x3164, 0xFFA0]

    // Han, Hiragana, Katakana, Hangul, and Bopomofo, plus the marks they share
    // (like the long-vowel mark "ー").
    private static let wideRanges: [ClosedRange<UInt32>] = [
        0x1100...0x11FF,   // Hangul Jamo
        0x2E80...0x2FDF,   // CJK and Kangxi radicals
        0x3005...0x3007,   // 々 〆 〇
        0x3021...0x3029,   // Hangzhou numerals
        0x3038...0x303B,
        0x3041...0x30FF,   // Hiragana, Katakana
        0x3100...0x312F,   // Bopomofo
        0x3131...0x318F,   // Hangul Compatibility Jamo
        0x31A0...0x31BF,   // Bopomofo Extended
        0x31F0...0x31FF,   // Katakana Phonetic Extensions
        0x3400...0x4DBF,   // CJK Extension A
        0x4E00...0x9FFF,   // CJK Unified Ideographs
        0xA960...0xA97F,   // Hangul Jamo Extended-A
        0xAC00...0xD7FF,   // Hangul Syllables, Jamo Extended-B
        0xF900...0xFAFF,   // CJK Compatibility Ideographs
        0x1B000...0x1B16F, // Kana Supplement and Extended
        0x20000...0x3FFFF, // CJK Extensions B and later
    ]

    private static func isWide(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            wideRanges.contains { $0.contains(scalar.value) }
        }
    }
}
