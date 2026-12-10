import Foundation
import NaturalLanguage
import TranslatorTypeContracts

struct IncrementalSplitResult: Equatable, Sendable {
    let preservedPrefix: String
    let precedingContext: String?
    let segmentToTranslate: String

    var isAlreadyInTargetLanguage: Bool {
        segmentToTranslate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum IncrementalTextSplitter: Sendable {
    static func split(_ text: String, targetLanguage: TargetLanguage, maxContextLength: Int = 500) -> IncrementalSplitResult {
        var start = text.startIndex
        while start < text.endIndex {
            let end = segmentEnd(in: text, from: start)
            guard isCompatible(text[start..<end], with: targetLanguage) else { break }
            start = end
        }
        let prefix = String(text[..<start])
        return IncrementalSplitResult(preservedPrefix: prefix, precedingContext: context(from: prefix, limit: maxContextLength),
                                      segmentToTranslate: String(text[start...]))
    }

    private enum Script {
        case latin, han, kana, hangul, other

        var isHanOrKana: Bool { self == .han || self == .kana }

        init?(_ character: Character) {
            guard character.isLetter, let scalar = character.unicodeScalars.first else { return nil }
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF65...0xFF9F, 0x1AFF0...0x1AFFF, 0x1B000...0x1B16F:
                self = .kana
            case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xFFA0...0xFFDC:
                self = .hangul
            case 0x41...0x5A, 0x61...0x7A:
                self = .latin
            default:
                if String(scalar).wholeMatch(of: /\p{Han}/) != nil { self = .han }
                else if String(scalar).wholeMatch(of: /\p{Latin}/) != nil { self = .latin }
                else { self = .other }
            }
        }
    }

    private static let sentenceEnds = ".!?。！？"
    private static let closingPunctuation = ".,!?;:)]}。，！？"
    private static let tokenWrappers = CharacterSet.punctuationCharacters.union(CharacterSet(charactersIn: "`<>"))

    // Return indices into the original string. The first incompatible range owns the entire remaining tail.
    private static func segmentEnd(in text: String, from start: String.Index) -> String.Index {
        var index = start
        while index < text.endIndex, text[index].isWhitespace, !text[index].isNewline {
            text.formIndex(after: &index)
        }
        let firstWordStart = index
        var lastScript: Script?
        var firstWord = true
        var lookaheadEnd = index
        while index < text.endIndex {
            let char = text[index]
            if let script = Script(char) { lastScript = script }
            let charIndex = index
            text.formIndex(after: &index)
            let sentenceEnd = sentenceEnds.contains(char)
            guard sentenceEnd || char.isWhitespace else { continue }

            let beforeSpaces = index
            if !char.isNewline {
                while index < text.endIndex, text[index].isWhitespace, !text[index].isNewline {
                    text.formIndex(after: &index)
                }
            }
            if char.isNewline || (index < text.endIndex && text[index].isNewline) {
                while index < text.endIndex, text[index].isNewline { text.formIndex(after: &index) }
                return index
            }
            if sentenceEnd && index != beforeSpaces { return index }
            if char.isWhitespace && firstWord {
                firstWord = false
                if isNeutralToken(text[firstWordStart..<charIndex]) { return index }
            }
            // A quote, parenthesis or issue number can precede the first letter of the next word.
            // Keep those characters in that word's range when the script changes.
            var nextLetter = index
            if char.isWhitespace || (sentenceEnd && index < text.endIndex && !text[index].isNumber) {
                // Consecutive sentence marks can share the same lookahead.
                nextLetter = max(index, lookaheadEnd)
                while nextLetter < text.endIndex, !text[nextLetter].isLetter, !text[nextLetter].isWhitespace {
                    // After a space, leave a dotted number or a following sentence end for the main scan.
                    if char.isWhitespace && sentenceEnds.contains(text[nextLetter]) { break }
                    text.formIndex(after: &nextLetter)
                }
                lookaheadEnd = nextLetter
            }
            if nextLetter < text.endIndex, let nextScript = Script(text[nextLetter]), let lastScript,
               nextScript != lastScript, sentenceEnd || !nextScript.isHanOrKana || !lastScript.isHanOrKana {
                return index
            }
        }
        return index
    }

    private static func isCompatible(_ segment: Substring, with target: TargetLanguage) -> Bool {
        let words = segment.split(whereSeparator: \.isWhitespace).filter { !isNeutralToken($0) }
        let sample = words.joined(separator: " ")
        let scripts = sample.compactMap(Script.init)
        guard !scripts.isEmpty else { return true }
        switch target {
        case .korean:
            return scripts.contains(.hangul)
        case .japanese:
            if scripts.contains(.kana) { return true }
            guard scripts.contains(.han), !scripts.contains(.hangul) else { return false }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(sample)
            return recognizer.dominantLanguage == .japanese &&
                recognizer.languageHypotheses(withMaximum: 1)[.japanese, default: 0] >= 0.75
        case .simplifiedChinese, .traditionalChinese:
            return scripts.contains(.han) && !scripts.contains(.kana) && !scripts.contains(.hangul)
        case .english, .french, .german, .spanish:
            guard scripts.allSatisfy({ $0 == .latin }) else { return false }
            if target == .english && (scripts.count < 16 || words.count < 3) { return true }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(sample)
            let probabilities = recognizer.languageHypotheses(withMaximum: 8)
            let dominant = recognizer.dominantLanguage
            if target == .english {
                guard let dominant, dominant != .english else { return true }
                return probabilities[dominant, default: 0] < 0.70 || probabilities[.english, default: 0] >= 0.25
            }
            let language: NLLanguage = switch target {
            case .french: .french
            case .german: .german
            default: .spanish
            }
            return dominant == language || probabilities[language, default: 0] >= 0.50
        }
    }

    private static func isNeutralToken(_ token: Substring) -> Bool {
        guard token.contains(where: \.isLetter) else { return true }
        let value = token.trimmingCharacters(in: tokenWrappers)
        let scheme = value.prefix(8).lowercased()
        if scheme.hasPrefix("https://") || scheme.hasPrefix("http://") { return true }
        // Version numbers, issue/technical abbreviations, dotted names and code identifiers.
        return value.wholeMatch(of: /(?:[vV]\d+(?:\.\d+)*|PR|API|OK|[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+|[a-zA-Z0-9]+(?:_[a-zA-Z0-9]+)+)/) != nil
    }

    private static func context(from prefix: String, limit: Int) -> String? {
        guard limit > 0 else { return nil }
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tail = trimmed.suffix(limit)
        guard tail.startIndex != trimmed.startIndex else { return trimmed }
        let previous = trimmed[trimmed.index(before: tail.startIndex)]
        if !previous.isWhitespace, !sentenceEnds.contains(previous),
           let boundary = tail.prefix(80).firstIndex(where: { $0.isWhitespace || sentenceEnds.contains($0) }) {
            let clean = trimmed[trimmed.index(after: boundary)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { return clean }
        }
        return tail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stitch(preservedPrefix: String, precedingContext: String?, translatedSegment: String,
                       targetLanguage: TargetLanguage) -> String {
        guard let last = preservedPrefix.last else { return translatedSegment }
        var segment = translatedSegment[...]
        var strippedEcho = false
        let candidates = [preservedPrefix, precedingContext].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        let unindented = segment.drop(while: \.isWhitespace)
        for candidate in candidates.sorted(by: { $0.count > $1.count }) where !candidate.isEmpty {
            let options: String.CompareOptions = candidate.count >= 4 ? [.anchored, .caseInsensitive] : [.anchored]
            if let match = unindented.range(of: candidate, options: options) {
                let remainder = unindented[match.upperBound...]
                if let lastChar = candidate.last, let nextChar = remainder.first,
                   (lastChar.isNumber && nextChar.isNumber) ||
                   (Script(lastChar)?.isHanOrKana == false && Script(nextChar) != nil) {
                    continue
                }
                if remainder.contains(where: { !$0.isWhitespace }) {
                    segment = remainder
                    strippedEcho = true
                    break
                }
            }
        }
        if last.isWhitespace {
            if strippedEcho { return preservedPrefix + segment.drop(while: \.isWhitespace) }
            return preservedPrefix + segment.drop(while: { $0 == " " || $0 == "\t" })
        }
        switch targetLanguage {
        case .japanese, .simplifiedChinese, .traditionalChinese:
            if strippedEcho { segment = segment.drop(while: { $0 == " " || $0 == "\t" }) }
            return preservedPrefix + segment
        case .english, .french, .german, .spanish, .korean:
            guard let first = segment.first, !first.isWhitespace, !closingPunctuation.contains(first) else {
                return preservedPrefix + segment
            }
            return preservedPrefix + " " + segment
        }
    }
}
